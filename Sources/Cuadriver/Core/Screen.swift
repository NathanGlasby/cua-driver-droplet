//
//  Screen.swift
//  Cuadriver
//
//  Works out whether an agent is working behind your windows or in front of
//  you. The driver does not say, so this puts together what macOS shows any
//  app: which app is in front, which app the agent's own pointer is drawn
//  over, which apps just opened or came forward, and how long ago a hand last
//  touched the mouse or keyboard.
//
//  It is careful in one direction. An app that comes forward while you are
//  clicking is taken to be your doing, so an agent is never blamed for a
//  switch you made. Pure: every instant and every fact is handed in.
//

import Foundation

public struct AppRef: Equatable, Hashable, Sendable {
    public var pid: Int32
    public var name: String
    public var bundleID: String?

    public init(pid: Int32, name: String, bundleID: String? = nil) {
        self.pid = pid
        self.name = name
        self.bundleID = bundleID
    }
}

/// Seconds since real input last arrived. Large when nobody is at the Mac.
public struct Hands: Equatable, Sendable {
    /// A click, a modifier key or a trackpad gesture: how people switch apps.
    public var pointing: TimeInterval
    /// Any other key.
    public var typing: TimeInterval

    public init(pointing: TimeInterval, typing: TimeInterval) {
        self.pointing = pointing
        self.typing = typing
    }

    public static let still = Hands(pointing: 3600, typing: 3600)
}

/// What is on screen right now.
public struct ScreenReading: Equatable, Sendable {
    public var front: AppRef?
    /// The apps whose windows sit right under an agent's own pointer, one per
    /// pointer. Empty while they are hidden, which they are after some idle
    /// seconds.
    public var underPointers: [AppRef]
    public var hands: Hands

    public init(front: AppRef?, underPointers: [AppRef] = [], hands: Hands = .still) {
        self.front = front
        self.underPointers = underPointers
        self.hands = hands
    }
}

/// Where the agents are working.
public enum Reach: Equatable, Sendable {
    /// Nobody is working.
    case none
    /// Working, with no sign yet of where.
    case unknown
    /// Working in an app that is not in front.
    case behind(AppRef)
    /// Working in the app in front of you.
    case front(AppRef)

    public var app: AppRef? {
        switch self {
        case .none, .unknown: return nil
        case .behind(let app), .front(let app): return app
        }
    }

    public var isFront: Bool { if case .front = self { return true } else { return false } }
}

/// Something that just changed on screen while an agent was working.
public struct ScreenChange: Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        /// Opened without coming forward.
        case openedBehind
        /// Opened and came forward.
        case openedInFront
        /// Was already open, and came forward with nobody's hand on the Mac.
        case cameForward
        /// Came forward and left again by itself within a second or two.
        case glimpsed
        /// Gave the front back to the app you were in.
        case wentBack
        /// The agent works in another app now, behind your windows.
        case movedTo
        /// The agent works in the app you already had in front.
        case joinedYou
    }

    public var kind: Kind
    public var app: AppRef

    public init(_ kind: Kind, _ app: AppRef) {
        self.kind = kind
        self.app = app
    }
}

struct ScreenWatch: Equatable, Sendable {
    enum Tuning {
        /// Input this recent means a person switched apps.
        static let handsOn: TimeInterval = 1.0
        /// A hotkey this long before a switch made by typing means a launcher
        /// did it: open it, type a few letters, press Return.
        static let launcher: TimeInterval = 3
        /// How long an app has to stay in front before it counts. The driver
        /// hands the front back within this when it only borrowed it, and
        /// macOS bounces an app forward for a moment after some clicks.
        static let settle: TimeInterval = 0.8
        /// Shorter than this was a bounce, not something you saw.
        static let blink: TimeInterval = 0.4
        /// How long the agent's pointer can take to follow a window that
        /// changed places. Before that it can sit over the wrong app.
        static let pointerLag: TimeInterval = 1.3
        /// How long a new app gets to come forward by itself.
        static let launchSettle: TimeInterval = 1.0
        /// An app that opened this recently and comes forward "opened in front".
        static let justOpened: TimeInterval = 8
    }

    private struct Pending: Equatable, Sendable {
        var app: AppRef
        var at: Uptime
        var from: AppRef?
        var hands: Hands
        /// A launch that has not come forward (yet).
        var isLaunch: Bool
    }

    /// The app the agent was last known to be working in.
    private(set) var target: AppRef?
    private(set) var front: AppRef?
    /// The app a hand was last seen putting in front: the one to give back.
    private var home: AppRef?
    private var lastSwitchAt: Uptime = -.infinity
    private var pending: [Pending] = []
    private var launches: [Int32: Launch] = [:]
    private var pointers: [AppRef] = []

    private struct Launch: Equatable, Sendable {
        var at: Uptime
        /// Hands as they were when the launch began, not when it finished: a
        /// slow app comes forward long after the click that opened it.
        var hands: Hands
        /// It was already reported as opened.
        var isTold = false
    }

    /// The app that is opening right now, not yet known to be in front or not.
    var opening: AppRef? { pending.last { $0.isLaunch }?.app }

    /// Nothing is known yet about what the user has in front.
    var needsFront: Bool { front == nil }

    /// When something has to be decided next.
    var nextDecision: Uptime? { pending.map(Self.due).min() }

    func reach(isWorking: Bool) -> Reach {
        guard isWorking else { return .none }
        guard let target else { return .unknown }
        return target.pid == front?.pid ? .front(target) : .behind(target)
    }

    // MARK: What happened

    mutating func see(_ reading: ScreenReading, at now: Uptime) -> [ScreenChange] {
        if let seen = reading.front, seen.pid != front?.pid {
            if front == nil, home == nil {
                front = seen
                home = seen
            } else {
                // The driver can swap the front app without macOS telling anyone.
                appCameForward(seen, hands: reading.hands, at: now)
            }
        }
        pointers = reading.underPointers
        // Right after a switch the pointer can still sit over the wrong app.
        guard !pointers.isEmpty, now - lastSwitchAt >= Tuning.pointerLag else { return [] }
        let isTargetStill = pointers.contains { $0.pid == target?.pid }
        let inFront = pointers.first { $0.pid == front?.pid }
        guard let next = inFront ?? (isTargetStill ? target : pointers.first), next.pid != target?.pid else { return [] }
        target = next
        return [ScreenChange(inFront == nil ? .movedTo : .joinedYou, next)]
    }

    /// An app started opening. Only the start says who asked for it.
    mutating func appIsOpening(_ app: AppRef, hands: Hands, at now: Uptime) {
        launches = launches.filter { now - $0.value.at < 60 }
        launches[app.pid] = Launch(at: now, hands: hands)
    }

    mutating func appOpened(_ app: AppRef, hands: Hands, at now: Uptime) {
        if launches[app.pid] == nil { appIsOpening(app, hands: hands, at: now) }
        guard let launch = launches[app.pid], launch.hands.pointing >= Tuning.handsOn, !launch.isTold,
              !pending.contains(where: { $0.app.pid == app.pid }) else { return }
        pending.append(Pending(app: app, at: now, from: front, hands: launch.hands, isLaunch: true))
    }

    mutating func appCameForward(_ app: AppRef, hands: Hands, at now: Uptime) {
        guard front?.pid != app.pid else {
            // Already known: a poll noticed it first, or it never left.
            if hands.pointing < Tuning.handsOn { home = app }
            return
        }
        let previous = front
        front = app
        lastSwitchAt = now
        var hands = hands
        if let launch = launches[app.pid], !launch.isTold, now - launch.at < Tuning.justOpened {
            hands.pointing = min(hands.pointing, launch.hands.pointing)
            hands.typing = min(hands.typing, launch.hands.typing)
        }
        if hands.pointing < Tuning.handsOn {
            // A person did this. It ends whatever was being weighed up, and
            // this is the app they want to come back to.
            home = app
            pending.removeAll { !$0.isLaunch || $0.app.pid == app.pid }
            return
        }
        if home == nil { home = previous }
        pending.removeAll { $0.app.pid == app.pid }
        pending.append(Pending(app: app, at: now, from: previous, hands: hands, isLaunch: false))
    }

    mutating func appQuit(_ pid: Int32, at now: Uptime) {
        launches[pid] = nil
        if target?.pid == pid { target = nil }
        if home?.pid == pid { home = nil }
        // Something has to come forward when the front app quits, and macOS
        // may say so before or after it says the app is gone.
        for item in pending where !item.isLaunch && item.from?.pid == pid { home = item.app }
        pending.removeAll { $0.app.pid == pid || (!$0.isLaunch && $0.from?.pid == pid) }
        if front?.pid == pid {
            front = nil
            lastSwitchAt = now
        }
    }

    /// Decides whatever has had time to settle. `agentActed` says whether an
    /// agent called the driver around an instant: without that, an app that
    /// comes forward is none of the droplet's business.
    mutating func settle(at now: Uptime, agentActed: (Uptime) -> Bool) -> [ScreenChange] {
        var changes: [ScreenChange] = []
        let due = pending.filter { Self.due($0) <= now }
        pending.removeAll { Self.due($0) <= now }
        var returned: Set<Int32> = []
        for item in due.sorted(by: { $0.at < $1.at }) where !returned.contains(item.app.pid) {
            guard agentActed(item.at) else {
                if front?.pid == item.app.pid { home = item.app }
                continue
            }
            if item.isLaunch {
                guard front?.pid != item.app.pid else { continue }
                target = item.app
                launches[item.app.pid]?.isTold = true
                changes.append(ScreenChange(.openedBehind, item.app))
                continue
            }
            if front?.pid == item.app.pid {
                if let change = judge(item, at: now) { changes.append(change) }
            } else if let back = front?.pid, back == item.from?.pid {
                // Handing the front back is part of the same moment.
                returned.insert(back)
                pending.removeAll { $0.app.pid == back }
                guard item.app.pid != home?.pid else { continue }
                let isNew = isNew(item)
                launches[item.app.pid]?.isTold = true
                if lastSwitchAt - item.at >= Tuning.blink {
                    target = item.app
                    changes.append(ScreenChange(.glimpsed, item.app))
                } else if isNew {
                    // Too short to see, so what is left is that it opened.
                    target = item.app
                    changes.append(ScreenChange(.openedBehind, item.app))
                }
            }
        }
        return changes
    }

    /// Nobody is working any more: forget where they were.
    mutating func rest() {
        target = nil
        pending = []
        pointers = []
        home = front
    }

    /// Lets go of what never got decided because the driver stopped answering.
    mutating func forgetUndecided(before then: Uptime) {
        pending.removeAll { $0.at < then }
    }

    // MARK: Judging

    /// It opened just before this, and nobody has been told.
    private func isNew(_ item: Pending) -> Bool {
        launches[item.app.pid].map { !$0.isTold && item.at - $0.at < Tuning.justOpened } ?? false
    }

    private mutating func judge(_ item: Pending, at now: Uptime) -> ScreenChange? {
        // Back to where you were.
        if let home, item.app.pid == home.pid {
            guard let left = target, left.pid != item.app.pid else { return nil }
            return ScreenChange(.wentBack, left)
        }
        // The app before it quit, so something had to come forward.
        guard item.from != nil else {
            home = item.app
            return nil
        }
        // Someone is typing. A launcher switches apps by keyboard too, so ask
        // for a second sign: the agent's own pointer has moved to this app.
        let isAgents = target?.pid == item.app.pid || pointers.contains { $0.pid == item.app.pid }
        if item.hands.typing < Tuning.handsOn, !isAgents || item.hands.pointing < Tuning.launcher {
            home = item.app
            return nil
        }
        target = item.app
        let isNew = isNew(item)
        launches[item.app.pid]?.isTold = true
        return ScreenChange(isNew ? .openedInFront : .cameForward, item.app)
    }

    private static func due(_ item: Pending) -> Uptime {
        if item.isLaunch { return item.at + Tuning.launchSettle }
        let isUnsure = item.hands.typing < Tuning.handsOn
        return item.at + (isUnsure ? Tuning.pointerLag + 0.2 : Tuning.settle)
    }
}
