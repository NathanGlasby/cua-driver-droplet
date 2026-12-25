import Darwin
import Foundation
import Testing
@testable import Cuadriver

/// A daemon that says whatever a test needs it to.
final class FakeDaemon: @unchecked Sendable {
    let path: String
    private let descriptor: Int32
    private let reply: @Sendable (String) -> Answer

    enum Answer {
        case line(String)
        case slowly(String)
        case hangUp
        case nothing
    }

    init(_ reply: @escaping @Sendable (String) -> Answer) {
        self.reply = reply
        var template = Array("/tmp/cua.XXXXXX".utf8CString)
        path = String(cString: mkdtemp(&template)) + "/s"
        descriptor = socket(AF_UNIX, SOCK_STREAM, 0)
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: Array(path.utf8) + [0]) }
        _ = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(descriptor, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        listen(descriptor, 8)
        Thread.detachNewThread { [descriptor, reply] in
            while true {
                let client = accept(descriptor, nil, nil)
                guard client >= 0 else { return }
                Thread.detachNewThread { Self.serve(client, reply) }
            }
        }
    }

    func stop() {
        close(descriptor)
        unlink(path)
        rmdir((path as NSString).deletingLastPathComponent)
    }

    private static func serve(_ client: Int32, _ reply: (String) -> Answer) {
        var on: Int32 = 1
        setsockopt(client, SOL_SOCKET, SO_NOSIGPIPE, &on, 4)
        defer { close(client) }
        var pending = Data()
        var chunk = [UInt8](repeating: 0, count: 4096)
        while true {
            let count = recv(client, &chunk, chunk.count, 0)
            guard count > 0 else { return }
            pending.append(contentsOf: chunk[0..<count])
            while let end = pending.firstIndex(of: 10) {
                let request = String(decoding: pending[pending.startIndex..<end], as: UTF8.self)
                pending = Data(pending[pending.index(after: end)...])
                switch reply(request) {
                case .line(let text): _ = Array((text + "\n").utf8).withUnsafeBytes { send(client, $0.baseAddress, $0.count, 0) }
                case .slowly(let text):
                    for byte in Array((text + "\n").utf8) {
                        _ = withUnsafeBytes(of: byte) { send(client, $0.baseAddress, 1, 0) }
                        usleep(200)
                    }
                case .hangUp: return
                case .nothing: break
                }
            }
        }
    }
}

private let metadata = #"{"ok":true,"result":{"driver_version":"0.85.0","pid":77,"embedded":false,"permissions_pending":false,"new_field":[1]}}"#
private let sessions = #"{"ok":true,"result":{"count":2,"sessions":[{"client_kind":"mcp","cursor_visible":true,"expires_in_seconds":299,"idle_seconds":0,"implicit":true,"owner_short_id":"55556666","recording_active":false,"session":null,"started_seconds_ago":3,"state":"active","transport":"mcp_stdio"},{"idle_seconds":"odd"}]}}"#
private let suspended = #"{"ok":true,"result":{"isError":true,"structuredContent":{"refusal":{"code":"authorization_suspended"}}}}"#
private let allowed = #"{"ok":true,"result":{"structuredContent":{"accessibility":true,"screen_recording":false}}}"#

private func standard(_ request: String) -> FakeDaemon.Answer {
    if request.contains("metadata") { return .line(metadata) }
    if request.contains("sessions_list") { return .slowly(sessions) }
    if request.contains("authorization_status") { return .line(#"{"ok":true,"result":{"permission_mode":"standard"}}"#) }
    if request.contains("check_permissions") { return .line(allowed) }
    return .line(#"{"ok":true,"result":{"revoked":1,"scope":"all"}}"#)
}

@Suite struct ClientTests {
    @Test func readsWhoIsThere() async throws {
        let daemon = FakeDaemon(standard)
        defer { daemon.stop() }
        let client = DriverClient(socketPath: daemon.path)
        for _ in 0..<3 {
            let reading = try await client.read()
            #expect(reading.identity == DriverIdentity(pid: 77, version: "0.85.0"))
            // One odd row does not take the others with it.
            #expect(reading.sessions.count == 1)
            #expect(reading.sessions.first?.ownerShortID == "55556666")
        }
        let details = await client.details()
        #expect(details.isBlocked == false)
        #expect(details.access == DriverAccess(accessibility: true, screenRecording: false))
        #expect(details.mode == .standard)
    }

    @Test func onlyTheRefusalMeansBlocked() async {
        let blocked = FakeDaemon { $0.contains("check_permissions") ? .line(suspended) : standard($0) }
        defer { blocked.stop() }
        #expect(await DriverClient(socketPath: blocked.path).isBlocked() == true)
        let other = FakeDaemon { _ in .line(#"{"ok":false,"error":"later","exit_code":75}"#) }
        defer { other.stop() }
        #expect(await DriverClient(socketPath: other.path).isBlocked() == nil)
    }

    @Test func tellsGoneFromSlowFromBroken() async {
        await #expect(throws: DriverFailure.absent) { try await DriverClient(socketPath: "/tmp/nobody.here").read() }
        let mute = FakeDaemon { _ in .nothing }
        defer { mute.stop() }
        let began = Date()
        await #expect(throws: DriverFailure.timedOut) { try await DriverClient(socketPath: mute.path, timeout: 0.3).read() }
        #expect(Date().timeIntervalSince(began) < 0.8)
        let rude = FakeDaemon { _ in .hangUp }
        defer { rude.stop() }
        await #expect(throws: DriverFailure.broken) { try await DriverClient(socketPath: rude.path).read() }
        let garbled = FakeDaemon { _ in .line("not json") }
        defer { garbled.stop() }
        await #expect(throws: DriverFailure.broken) { try await DriverClient(socketPath: garbled.path).read() }
    }

    @Test func stopDoesNotWaitBehindASlowPoll() async throws {
        let daemon = FakeDaemon { $0.contains("revoke") ? .line(#"{"ok":true,"result":{"revoked":1}}"#) : .nothing }
        defer { daemon.stop() }
        let client = DriverClient(socketPath: daemon.path, timeout: 2)
        let poll = Task { try? await client.read() }
        try await Task.sleep(for: .milliseconds(100))
        let began = Date()
        try await client.stopEveryone()
        #expect(Date().timeIntervalSince(began) < 0.5)
        poll.cancel()
    }
}
