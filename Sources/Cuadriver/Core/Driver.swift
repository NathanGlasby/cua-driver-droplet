//
//  Driver.swift
//  Cuadriver
//
//  The daemon as the droplet understands it.
//

import Foundation

/// Seconds since the Mac started, not counting sleep. The daemon counts its
/// ages the same way, so a session does not seem to have acted after a nap.
public typealias Uptime = TimeInterval

/// Accessibility and Screen Recording, as the daemon's own identity has them.
/// Nil means the daemon did not say.
public struct DriverAccess: Equatable, Sendable {
    public var accessibility: Bool?
    public var screenRecording: Bool?

    public init(accessibility: Bool? = nil, screenRecording: Bool? = nil) {
        self.accessibility = accessibility
        self.screenRecording = screenRecording
    }

    /// Something agents need is known to be off.
    public var isMissingSomething: Bool { accessibility == false || screenRecording == false }
}

/// How much the driver lets agents do, as it was started.
public enum PermissionMode: String, Sendable {
    case standard, bounded, unrestricted
}

/// Who the daemon is. A new `pid` is a new daemon: whatever was true of the
/// old one, being blocked included, no longer holds.
public struct DriverIdentity: Equatable, Sendable {
    public var pid: Int32?
    public var version: String?
    /// It runs inside another app, which owns its lifetime.
    public var isEmbedded: Bool
    /// It is waiting for macOS permissions and refuses agents until it has them.
    public var isWaitingForAccess: Bool

    public init(pid: Int32?, version: String? = nil, isEmbedded: Bool = false, isWaitingForAccess: Bool = false) {
        self.pid = pid
        self.version = version
        self.isEmbedded = isEmbedded
        self.isWaitingForAccess = isWaitingForAccess
    }
}

/// One poll: who the daemon is, and every session it is running.
public struct DriverReading: Equatable, Sendable {
    public var identity: DriverIdentity
    public var sessions: [WireSession]

    public init(identity: DriverIdentity, sessions: [WireSession]) {
        self.identity = identity
        self.sessions = sessions
    }
}

/// The slower questions, asked now and then.
public struct DriverDetails: Equatable, Sendable {
    /// Nil when the check failed, which says nothing about being blocked.
    public var isBlocked: Bool?
    public var access: DriverAccess
    public var mode: PermissionMode?

    public init(isBlocked: Bool?, access: DriverAccess = DriverAccess(), mode: PermissionMode? = nil) {
        self.isBlocked = isBlocked
        self.access = access
        self.mode = mode
    }
}

public enum DriverFailure: Error, Equatable, Sendable {
    /// Nobody is listening: no socket, or a stale one.
    case absent
    /// Someone is listening but did not answer in time.
    case timedOut
    /// It answered with something unreadable, or the connection broke.
    case broken
    /// It answered no, in its own words.
    case refused(String)
}
