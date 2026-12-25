//
//  Copy.swift
//  Cuadriver
//
//  Every sentence that depends on state, in one place.
//
//  The wording states what was seen. "Safari came to the front" is a fact;
//  "Claude took over Safari" would be a guess, because the driver does not
//  say which agent did what.
//

import Foundation

enum Copy {
    // MARK: Header

    struct Headline: Equatable {
        var title: String
        var symbol: String
        /// An agent is working in the app in front of you.
        var isFront = false
    }

    enum Symbol {
        static let behind = "cursorarrow"
        static let front = "cursorarrow.motionlines"
        static let blocked = "hand.raised.fill"
        static let off = "powersleep"
        static let silent = "exclamationmark.triangle.fill"
        static let access = "lock.fill"
        static let recording = "record.circle"
        static let opening = "arrow.up.forward.app"
    }

    /// Stop was pressed and the driver did not confirm it.
    static func notStopped(short: Bool) -> Headline {
        Headline(title: short ? "Not stopped" : "Agents may still be working", symbol: Symbol.silent)
    }

    static func headline(_ state: Snapshot, short: Bool = false) -> Headline {
        switch state.errand {
        case .stopping: return Headline(title: short ? "Stopping" : "Stopping every agent", symbol: Symbol.blocked)
        case .unblocking: return Headline(title: short ? "Restarting" : "Restarting the driver", symbol: Symbol.off)
        case .starting: return Headline(title: short ? "Starting" : "Starting the driver", symbol: Symbol.off)
        case nil: break
        }
        switch state.driver {
        case .checking: return Headline(title: short ? "Checking" : "Looking for the driver", symbol: Symbol.behind)
        case .off: return Headline(title: short ? "Driver off" : "Driver not running", symbol: Symbol.off)
        case .waitingForAccess: return Headline(title: "Needs access", symbol: Symbol.access)
        case .blocked: return Headline(title: short ? "Blocked" : "Agents blocked", symbol: Symbol.blocked)
        case .silent where state.agents.isEmpty:
            return Headline(title: short ? "No answer" : "Driver not answering", symbol: Symbol.silent)
        case .silent, .running: break
        }
        guard state.isWorking else {
            if state.agents.isEmpty { return Headline(title: short ? "No agents" : "No agents working", symbol: Symbol.behind) }
            return Headline(title: short ? "Idle" : count(state.agents.count, "agent idle", "agents idle"), symbol: Symbol.behind)
        }
        if let app = state.opening {
            return Headline(title: short ? "Opening" : "Opening \(app.name)", symbol: Symbol.opening)
        }
        switch state.reach {
        case .front:
            return Headline(title: short ? "In front" : "Working in front of you", symbol: Symbol.front, isFront: true)
        case .behind:
            return Headline(title: short ? "Background" : "Working in the background", symbol: Symbol.behind)
        case .unknown, .none:
            return Headline(title: "Working", symbol: Symbol.behind)
        }
    }

    // MARK: Notch

    /// The word in the notch's trailing wing: as short as it can be.
    static func wing(_ state: Snapshot) -> String? {
        if state.opening != nil { return "Opening" }
        // Being in front of you outranks whatever happened a moment ago.
        if state.reach.isFront { return "In front" }
        if let moment = state.moment {
            switch moment.change.kind {
            case .openedBehind: return "Opened"
            case .glimpsed: return "Flashed"
            case .wentBack, .movedTo, .openedInFront, .cameForward, .joinedYou: break
            }
        }
        if state.reach == .unknown { return "Working" }
        return state.working.count > 1 ? "\(state.working.count)" : nil
    }

    static func wingAccessibility(_ state: Snapshot) -> String {
        var parts = [headline(state).title]
        if state.opening == nil, let app = state.reach.app { parts.append("in \(app.name)") }
        if state.isRecording { parts.append("recording the screen") }
        return parts.joined(separator: ", ")
    }

    // MARK: Agents

    static func status(of agent: Agent, in state: Snapshot, now: Uptime) -> String {
        guard agent.isWorking else {
            return "Idle \(age(now - (agent.quietSince ?? now)))"
        }
        // The driver does not say which agent is in which app, so an app is
        // only pinned on one when it is the only one it can be.
        let isKnown = state.working.count == 1 || state.frontAgentID == agent.id
        guard isKnown else { return "Working" }
        switch state.reach {
        case .front(let app): return "In front, \(app.name)"
        case .behind(let app): return "Behind, \(app.name)"
        case .unknown, .none: return "Working"
        }
    }

    // MARK: Story

    static func line(_ event: StoryEntry.Event) -> String {
        switch event {
        case .started(let name): return "\(name) connected"
        case .stoppedAll: return "Stopped every agent"
        case .letBackIn: return "Let agents back in"
        case .screen(let change): return line(change)
        }
    }

    static func line(_ change: ScreenChange) -> String {
        let app = change.app.name
        switch change.kind {
        case .openedBehind: return "\(app) opened in the background"
        case .openedInFront: return "\(app) opened in front"
        case .cameForward: return "\(app) came to the front"
        case .glimpsed: return "\(app) came forward for a moment"
        case .wentBack: return "\(app) went to the background"
        case .movedTo: return "Working in \(app)"
        case .joinedYou: return "Working in \(app), in front of you"
        }
    }

    static func symbol(_ event: StoryEntry.Event) -> String {
        switch event {
        case .started: return "link"
        case .stoppedAll: return Symbol.blocked
        case .letBackIn: return "arrow.clockwise"
        case .screen(let change): return isFront(change.kind) ? Symbol.front : Symbol.behind
        }
    }

    static func isFront(_ kind: ScreenChange.Kind) -> Bool {
        switch kind {
        case .openedInFront, .cameForward, .joinedYou, .glimpsed: return true
        case .openedBehind, .wentBack, .movedTo: return false
        }
    }

    // MARK: Cards

    static func quietMessage(_ kind: ScreenChange.Kind) -> String {
        switch kind {
        case .wentBack: return "Back behind your windows"
        case .glimpsed: return "Came forward for a moment"
        default: return "Opened in the background"
        }
    }

    static func cardMessage(agent: String?) -> String {
        "\(agent ?? "An agent") is working in it"
    }

    // MARK: Numbers

    static func age(_ seconds: TimeInterval) -> String {
        switch max(0, seconds) {
        case ..<60: return "now"
        case ..<3600: return "\(Int(seconds / 60)) min"
        case ..<86_400: return "\(Int(seconds / 3600)) hr"
        default: return "\(Int(seconds / 86_400)) d"
        }
    }

    static func count(_ number: Int, _ one: String, _ many: String) -> String {
        "\(number) \(number == 1 ? one : many)"
    }
}
