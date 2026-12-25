//
//  LineSocket.swift
//  Cuadriver
//
//  A Unix socket that speaks in lines, with one deadline for each exchange.
//  Blocking by design: it only ever runs on the client's own queues.
//

import Darwin
import Foundation

final class LineSocket {
    private let descriptor: Int32
    private var buffer = Data()

    private static let limit = 4 * 1024 * 1024

    init(path: String, timeout: TimeInterval) throws(DriverFailure) {
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8)
        guard bytes.count < MemoryLayout.size(ofValue: address.sun_path) else { throw .absent }
        withUnsafeMutableBytes(of: &address.sun_path) { raw in
            raw.copyBytes(from: bytes)
            raw[bytes.count] = 0
        }

        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw .broken }
        var on: Int32 = 1
        // Without this a driver that quits mid-write would take Droppy with it.
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        _ = fcntl(fd, F_SETFD, FD_CLOEXEC)
        _ = fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) | O_NONBLOCK)

        let status = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        if status != 0 {
            let code = errno
            switch code {
            case EINPROGRESS, EINTR:
                do {
                    try Self.wait(fd, for: Int16(POLLOUT), until: Self.now + timeout)
                } catch {
                    close(fd)
                    throw error
                }
                var problem: Int32 = 0
                var size = socklen_t(MemoryLayout<Int32>.size)
                getsockopt(fd, SOL_SOCKET, SO_ERROR, &problem, &size)
                if problem != 0 {
                    close(fd)
                    throw Self.failure(problem)
                }
            default:
                close(fd)
                throw Self.failure(code)
            }
        }
        descriptor = fd
    }

    deinit { close(descriptor) }

    /// Sends one line and waits for one back.
    func ask(_ line: Data, timeout: TimeInterval) throws(DriverFailure) -> Data {
        let deadline = Self.now + timeout
        try send(line, until: deadline)
        return try receive(until: deadline)
    }

    private func send(_ line: Data, until deadline: TimeInterval) throws(DriverFailure) {
        var rest = line
        while !rest.isEmpty {
            let sent = rest.withUnsafeBytes { Darwin.send(descriptor, $0.baseAddress, $0.count, 0) }
            if sent > 0 {
                rest.removeFirst(sent)
            } else if sent < 0, errno == EINTR {
                continue
            } else if sent < 0, errno == EAGAIN || errno == EWOULDBLOCK || errno == ENOBUFS {
                try Self.wait(descriptor, for: Int16(POLLOUT), until: deadline)
            } else {
                throw .broken
            }
        }
    }

    private func receive(until deadline: TimeInterval) throws(DriverFailure) -> Data {
        var chunk = [UInt8](repeating: 0, count: 16_384)
        while true {
            if let end = buffer.firstIndex(of: 0x0A) {
                let line = Data(buffer[buffer.startIndex..<end])
                buffer = Data(buffer[buffer.index(after: end)...])
                return line
            }
            guard buffer.count < Self.limit else { throw .broken }
            let count = recv(descriptor, &chunk, chunk.count, 0)
            if count > 0 {
                buffer.append(contentsOf: chunk[0..<count])
            } else if count == 0 {
                throw .broken
            } else if errno == EINTR {
                continue
            } else if errno == EAGAIN || errno == EWOULDBLOCK {
                try Self.wait(descriptor, for: Int16(POLLIN), until: deadline)
            } else {
                throw .broken
            }
        }
    }

    private static var now: TimeInterval { ProcessInfo.processInfo.systemUptime }

    private static func wait(_ fd: Int32, for events: Int16, until deadline: TimeInterval) throws(DriverFailure) {
        while true {
            let left = deadline - now
            guard left > 0 else { throw .timedOut }
            var item = pollfd(fd: fd, events: events, revents: 0)
            let status = poll(&item, 1, Int32((left * 1000).rounded(.up)))
            if status > 0 { return }
            if status == 0 { throw .timedOut }
            if errno != EINTR { throw .broken }
        }
    }

    private static func failure(_ code: Int32) -> DriverFailure {
        switch code {
        case ENOENT, ECONNREFUSED, ENOTSOCK: return .absent
        case EAGAIN, ETIMEDOUT: return .timedOut
        default: return .broken
        }
    }
}
