//
//  DriverClient.swift
//  Cuadriver
//
//  Asks the daemon, on two lanes. Polls share one kept connection. Stop has
//  its own, at a higher priority, so it never waits behind a poll the driver
//  is slow to answer.
//

import Foundation

/// What the engine needs from the driver. The harness answers with scenes.
public protocol DriverServing: Sendable {
    func read() async throws(DriverFailure) -> DriverReading
    func details() async -> DriverDetails
    /// Ends every session and blocks every agent until the driver restarts.
    func stopEveryone() async throws(DriverFailure)
    /// Nil when the question itself failed.
    func isBlocked() async -> Bool?
    /// Asks the driver to quit, if it still is the process we think it is.
    func shutDown(pid: Int32) async throws(DriverFailure)
    /// Lets go of any connection kept open. The next question opens a new one.
    func close()
}

extension DriverServing {
    public func close() {}
}

public final class DriverClient: DriverServing {
    public let socketPath: String
    private let polls: Lane
    private let urgent: Lane

    public init(socketPath: String = DriverClient.defaultSocketPath, timeout: TimeInterval = 1.5) {
        self.socketPath = socketPath
        polls = Lane(name: "cuadriver.polls", qos: .utility, path: socketPath, timeout: timeout, keepsConnection: true)
        urgent = Lane(name: "cuadriver.stop", qos: .userInitiated, path: socketPath, timeout: 4, keepsConnection: false)
    }

    /// The folder the daemon keeps its socket in. Uses the account's real
    /// home, because the host process may have a container for one.
    public static var defaultSocketDirectory: String {
        let home = getpwuid(getuid()).flatMap { $0.pointee.pw_dir }.map { String(cString: $0) }
        return (home ?? NSHomeDirectory()) + "/Library/Caches/cua-driver"
    }

    public static var defaultSocketPath: String { defaultSocketDirectory + "/cua-driver.sock" }

    public func read() async throws(DriverFailure) -> DriverReading {
        try await polls.run { connection throws(DriverFailure) in
            let metadata = try connection.askIfKnown(.metadata, as: WireMetadata.self) ?? WireMetadata()
            // While it waits for access it may refuse to list anything.
            let list = metadata.permissionsPending == true
                ? try connection.askIfKnown(.sessions, as: WireSessionList.self)
                : try connection.ask(.sessions, as: WireSessionList.self)
            return DriverReading(
                identity: DriverIdentity(
                    pid: metadata.pid,
                    version: metadata.driverVersion,
                    isEmbedded: metadata.embedded ?? false,
                    isWaitingForAccess: metadata.permissionsPending ?? false
                ),
                sessions: list?.rows ?? []
            )
        }
    }

    public func details() async -> DriverDetails {
        let mode = try? await polls.run { connection throws(DriverFailure) in
            try connection.ask(.authorization, as: WireAuthorization.self).permissionMode
        }
        let check = try? await polls.run { connection throws(DriverFailure) in
            try connection.ask(.checkPermissions, as: WirePermissionCheck.self)
        }
        return DriverDetails(
            isBlocked: check.flatMap(Self.isBlocked),
            access: DriverAccess(
                accessibility: check?.structuredContent?.accessibility,
                screenRecording: check?.structuredContent?.screenRecording
            ),
            mode: mode.flatMap(PermissionMode.init(rawValue:))
        )
    }

    public func close() {
        polls.close()
        urgent.close()
    }

    public func stopEveryone() async throws(DriverFailure) {
        try await urgent.run { connection throws(DriverFailure) in
            try connection.tell(.revokeAll)
        }
    }

    public func isBlocked() async -> Bool? {
        let check = try? await urgent.run { connection throws(DriverFailure) in
            try connection.ask(.checkPermissions, as: WirePermissionCheck.self)
        }
        return check.flatMap(Self.isBlocked)
    }

    public func shutDown(pid: Int32) async throws(DriverFailure) {
        try await urgent.run { connection throws(DriverFailure) in
            try connection.tell(.shutdown(pid: pid))
        }
    }

    /// Only a clear answer counts: another refusal says nothing about it.
    private static func isBlocked(_ check: WirePermissionCheck) -> Bool? {
        guard let content = check.structuredContent else { return nil }
        if let refusal = content.refusal { return refusal.code == "authorization_suspended" ? true : nil }
        return content.accessibility == nil && content.screenRecording == nil ? nil : false
    }
}

/// One queue and its connection to the daemon.
private final class Lane: @unchecked Sendable {
    // `kept` is only touched on `queue`.
    private let queue: DispatchQueue
    private let path: String
    private let timeout: TimeInterval
    private let keepsConnection: Bool
    private var kept: LineSocket?

    init(name: String, qos: DispatchQoS, path: String, timeout: TimeInterval, keepsConnection: Bool) {
        queue = DispatchQueue(label: name, qos: qos)
        self.path = path
        self.timeout = timeout
        self.keepsConnection = keepsConnection
    }

    func run<Value: Sendable>(
        _ work: @escaping @Sendable (Connection) throws(DriverFailure) -> Value
    ) async throws(DriverFailure) -> Value {
        let result: Result<Value, DriverFailure> = await withCheckedContinuation { continuation in
            queue.async { continuation.resume(returning: self.perform(work)) }
        }
        return try result.get()
    }

    private func perform<Value>(_ work: (Connection) throws(DriverFailure) -> Value) -> Result<Value, DriverFailure> {
        // A kept connection can be stale: the driver restarted since. That is
        // worth one fresh try, a timeout is not.
        if let socket = kept {
            do throws(DriverFailure) {
                return .success(try work(Connection(socket: socket, timeout: timeout)))
            } catch {
                if error != .broken { return finish(error) }
                kept = nil
            }
        }
        do throws(DriverFailure) {
            let socket = try LineSocket(path: path, timeout: timeout)
            let value = try work(Connection(socket: socket, timeout: timeout))
            if keepsConnection { kept = socket }
            return .success(value)
        } catch {
            return finish(error)
        }
    }

    func close() { queue.async { self.kept = nil } }

    private func finish<Value>(_ failure: DriverFailure) -> Result<Value, DriverFailure> {
        // A refusal leaves the connection in step; anything else does not.
        if case .refused = failure {} else { kept = nil }
        return .failure(failure)
    }
}

/// An open line to the daemon, for the length of one piece of work.
struct Connection {
    let socket: LineSocket
    let timeout: TimeInterval

    func ask<Value: Decodable>(_ request: WireRequest, as type: Value.Type) throws(DriverFailure) -> Value {
        guard let result = try reply(to: request, as: type).result else { throw .broken }
        return result
    }

    /// Nil when this version of the driver does not answer that question.
    func askIfKnown<Value: Decodable>(_ request: WireRequest, as type: Value.Type) throws(DriverFailure) -> Value? {
        do {
            return try ask(request, as: type)
        } catch {
            if case .refused = error { return nil }
            throw error
        }
    }

    /// For requests where only the yes or no matters.
    func tell(_ request: WireRequest) throws(DriverFailure) {
        _ = try reply(to: request, as: WireAny.self)
    }

    private func reply<Value: Decodable>(
        to request: WireRequest, as type: Value.Type
    ) throws(DriverFailure) -> WireReply<Value> {
        let line = try socket.ask(request.line, timeout: timeout)
        guard let reply = try? JSONDecoder().decode(WireReply<Value>.self, from: line) else { throw .broken }
        guard reply.ok else { throw .refused(reply.error ?? "") }
        return reply
    }
}
