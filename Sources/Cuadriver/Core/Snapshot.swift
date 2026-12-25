//
//  Snapshot.swift
//  Cuadriver
//
//  Everything the surfaces draw, in one value. It changes only when the
//  picture would, so nothing redraws because a poll came back.
//

import Foundation

public struct Snapshot: Equatable, Sendable {
    /// Where the driver stands.
    public enum Driver: Equatable, Sendable {
        /// Not asked yet.
        case checking
        /// Nothing is listening.
        case off
        /// It is there but does not answer.
        case silent
        /// It waits for macOS permissions and refuses agents until then.
        case waitingForAccess
        case running
        /// Every agent is refused until the driver restarts.
        case blocked
    }

    /// Something the user asked for that is still under way.
    public enum Errand: Equatable, Sendable {
        case stopping
        /// Restarting the driver to let agents back in.
        case unblocking
        case starting
    }

    public var driver: Driver = .checking
    public var errand: Errand?
    public var agents: [Agent] = []
    public var reach: Reach = .none
    /// The agent known to have put its app in front, when only one could have.
    public var frontAgentID: String?
    /// An app that is opening right now, not yet settled in front or behind.
    public var opening: AppRef?
    /// The last change on screen, shown for a few seconds beside the notch.
    public var moment: Moment?
    public var story: [StoryEntry] = []
    public var identity: DriverIdentity?
    public var access = DriverAccess()
    public var mode: PermissionMode?
    /// Cua Driver is on this Mac, so it can be started.
    public var isInstalled = true

    public init() {}

    public var working: [Agent] { agents.filter(\.isWorking) }
    public var isWorking: Bool { agents.contains(where: \.isWorking) }
    public var isRecording: Bool { agents.contains { $0.isWorking && $0.isRecording } }
    public var isBlocked: Bool { driver == .blocked }

    /// There is something for Stop to stop.
    public var canStop: Bool {
        guard errand == nil else { return false }
        switch driver {
        case .running, .silent: return !agents.isEmpty
        case .checking, .off, .waitingForAccess, .blocked: return false
        }
    }

    /// The app that owns an embedded driver has to restart it.
    public var canRestart: Bool { identity?.isEmbedded != true }
}

/// The last thing that changed on screen.
public struct Moment: Equatable, Sendable {
    public var change: ScreenChange
    public var until: Uptime
}

/// One line of what happened lately. Kept in memory only.
public struct StoryEntry: Identifiable, Equatable, Sendable {
    public enum Event: Equatable, Sendable {
        case started(name: String)
        case screen(ScreenChange)
        case stoppedAll
        case letBackIn
    }

    public let id: Int
    public var event: Event
    public var date: Date

    public init(id: Int, event: Event, date: Date) {
        self.id = id
        self.event = event
        self.date = date
    }
}
