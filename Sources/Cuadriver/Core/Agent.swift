//
//  Agent.swift
//  Cuadriver
//
//  Turns the daemon's session rows into agents. One agent can own three or
//  four rows (its own, plus the lanes the driver opens for it), so rows are
//  grouped by the connection that owns them.
//

import Foundation

public enum AgentKind: Equatable, Sendable {
    case agent
    case commandLine
    case script

    init(wire: String?) {
        switch wire {
        case "cli": self = .commandLine
        case "direct", "python_sdk", "typescript_sdk": self = .script
        default: self = .agent
        }
    }
}

/// One agent using the driver, ready to show. Its ages are instants that hold
/// still between polls, so nothing redraws because a second passed.
public struct Agent: Identifiable, Equatable, Sendable {
    public let id: String
    /// What to call it: its own label, or "Agent" when it never gave one.
    public var name: String
    /// It chose its name; otherwise `name` is ours.
    public var isNamed: Bool
    public var kind: AgentKind
    public var startedAt: Uptime
    /// Acted within the grace period the user chose.
    public var isWorking: Bool
    /// When it last acted. Only set while it is not working.
    public var quietSince: Uptime?
    public var isRecording: Bool
}

/// Folds each poll into a steady list of agents.
struct Roster: Equatable, Sendable {
    private struct Facts: Equatable, Sendable {
        var name: String?
        var kind: AgentKind
        var startedAt: Uptime
        var lastActedAt: Uptime
        var isRecording: Bool
        var ordinal: Int
    }

    private var facts: [String: Facts] = [:]
    private var nextOrdinal = 1

    var isEmpty: Bool { facts.isEmpty }

    /// The daemon reports whole seconds, so the same instant can read a second
    /// apart in two polls.
    private static let jitter: TimeInterval = 1.6

    mutating func update(with rows: [WireSession], at now: Uptime) {
        var seen: [String: Facts] = [:]
        for row in rows where row.state != "ending" {
            let key = Self.key(for: row)
            let started = now - max(0, row.startedSecondsAgo ?? 0)
            // A row that does not say when it last acted has not been seen acting.
            let acted = row.idleSeconds.map { now - max(0, $0) } ?? started
            let label = Self.publicLabel(row.session)
            if var known = seen[key] {
                if acted > known.lastActedAt {
                    known.lastActedAt = acted
                    known.name = label ?? known.name
                } else {
                    known.name = known.name ?? label
                }
                known.startedAt = min(known.startedAt, started)
                known.isRecording = known.isRecording || row.recordingActive == true
                seen[key] = known
            } else {
                seen[key] = Facts(
                    name: label,
                    kind: AgentKind(wire: row.clientKind),
                    startedAt: started,
                    lastActedAt: acted,
                    isRecording: row.recordingActive == true,
                    ordinal: 0
                )
            }
        }
        for (key, var fresh) in seen {
            if let old = facts[key] {
                if abs(fresh.startedAt - old.startedAt) < Self.jitter { fresh.startedAt = old.startedAt }
                if abs(fresh.lastActedAt - old.lastActedAt) < Self.jitter { fresh.lastActedAt = old.lastActedAt }
                fresh.name = fresh.name ?? old.name
                fresh.ordinal = old.ordinal
                seen[key] = fresh
            }
        }
        // Number newcomers oldest first, so "Agent 2" stays Agent 2.
        let newcomers = seen.filter { $0.value.ordinal == 0 }
            .sorted { ($0.value.startedAt, $0.key) < ($1.value.startedAt, $1.key) }
        if facts.isEmpty { nextOrdinal = 1 }
        for (key, _) in newcomers {
            seen[key]?.ordinal = nextOrdinal
            nextOrdinal += 1
        }
        facts = seen
    }

    mutating func removeAll() {
        facts = [:]
        nextOrdinal = 1
    }

    /// Oldest first among the working, then the same among the quiet.
    func agents(at now: Uptime, grace: TimeInterval) -> [Agent] {
        let all = everyone(at: now, grace: grace)
        return all.filter(\.isWorking) + all.filter { !$0.isWorking }
    }

    private func everyone(at now: Uptime, grace: TimeInterval) -> [Agent] {
        let unnamed = facts.values.filter { $0.name == nil && $0.kind == .agent }.count
        return facts
            .sorted { ($0.value.ordinal, $0.key) < ($1.value.ordinal, $1.key) }
            .map { key, fact in
                let working = now - fact.lastActedAt <= grace
                return Agent(
                    id: key,
                    name: fact.name ?? Self.fallbackName(fact.kind, ordinal: fact.ordinal, alone: unnamed < 2),
                    isNamed: fact.name != nil,
                    kind: fact.kind,
                    startedAt: fact.startedAt,
                    isWorking: working,
                    quietSince: working ? nil : fact.lastActedAt,
                    isRecording: fact.isRecording
                )
            }
    }

    /// Did any agent call the driver around `instant`? The daemon rounds to
    /// whole seconds and a call can take a few to finish, hence the slack.
    func someoneActed(near instant: Uptime, slack: TimeInterval = 3) -> Bool {
        facts.values.contains { $0.lastActedAt >= instant - slack }
    }

    /// The one agent that can have acted at `instant`, or nil when two could.
    func onlyActor(near instant: Uptime, slack: TimeInterval = 3) -> String? {
        let candidates = facts.filter { $0.value.lastActedAt >= instant - slack }
        return candidates.count == 1 ? candidates.first?.key : nil
    }

    // MARK: Rows

    /// Rows with the same owner are one agent. Named command line sessions all
    /// share one owner, so there the name is what tells them apart.
    static func key(for row: WireSession) -> String {
        let owner = row.ownerShortID ?? ""
        if owner.isEmpty || owner == "explicit" {
            return "label/\(row.session ?? "")"
        }
        return owner
    }

    /// The label an agent chose, or nil for one the driver made up for its own
    /// lanes ("live-actor-1a2b3c4d").
    static func publicLabel(_ raw: String?) -> String? {
        guard let label = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !label.isEmpty else { return nil }
        for lane in ["live-actor-", "live-lookup-", "live-preview-"] where label.hasPrefix(lane) {
            let rest = label.dropFirst(lane.count)
            if rest.count >= 6, rest.allSatisfy(\.isHexDigit) { return nil }
        }
        return label
    }

    private static func fallbackName(_ kind: AgentKind, ordinal: Int, alone: Bool) -> String {
        switch kind {
        case .agent: return alone ? "Agent" : "Agent \(ordinal)"
        case .commandLine: return "Command line"
        case .script: return "Script"
        }
    }
}
