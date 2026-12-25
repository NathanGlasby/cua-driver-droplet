//
//  Launcher.swift
//  Cuadriver
//
//  Stop, let back in and look, from Droppy's Thunderstorm. None of it is
//  offered to Droppy's AI: an agent should not be able to stop its rivals,
//  or let itself back in.
//

import DroppyKit
import Foundation
import SwiftUI

extension CuadriverDroplet: ThunderstormProviding {
    private enum Command {
        static let stop = "stop-every-agent"
        static let allow = "let-agents-back-in"
        static let settings = "agent-settings"
    }

    public var thunderstormCommands: [DropletThunderstormCommand] {
        var commands = [
            DropletThunderstormCommand(
                id: Command.stop,
                title: "Stop every agent",
                subtitle: "Blocks them until you let them back in",
                keywords: ["cua", "agent", "halt", "block", "kill"],
                alias: "stop agents",
                systemImage: "stop.fill",
                section: "Agents",
                shortcutHint: shortcutLabel
            ),
            DropletThunderstormCommand(
                id: Command.settings,
                title: "Agent settings",
                subtitle: "What shows on the notch, and the stop shortcut",
                keywords: ["cua", "agent", "driver"],
                systemImage: "gearshape.fill",
                section: "Agents"
            )
        ]
        if engine.snapshot.isBlocked, engine.snapshot.canRestart {
            commands.insert(
                DropletThunderstormCommand(
                    id: Command.allow,
                    title: "Let agents back in",
                    subtitle: "Restarts Cua Driver",
                    keywords: ["cua", "agent", "unblock", "resume"],
                    alias: "resume agents",
                    systemImage: "arrow.clockwise",
                    section: "Agents"
                ),
                at: 0
            )
        }
        return commands
    }

    public func searchThunderstorm(
        query: String, context: DropletThunderstormSearchContext
    ) async -> [DropletThunderstormResult] {
        guard !context.isEmptyQuery else { return [] }
        let state = engine.snapshot
        let words = context.normalizedQuery
        let now = ProcessInfo.processInfo.systemUptime
        return state.agents
            .filter { $0.name.lowercased().contains(words) || "agents".hasPrefix(words) }
            .prefix(context.maxResults)
            .map { agent in
                DropletThunderstormResult(
                    id: "agent/\(agent.id)",
                    title: agent.name,
                    subtitle: Copy.status(of: agent, in: state, now: now),
                    section: "Agents",
                    icon: .symbol(agent.id == state.frontAgentID ? Copy.Symbol.front : Copy.Symbol.behind),
                    relevance: 0.6
                )
            }
    }

    public func performThunderstormAction(
        resultID: String, actionID: String?, context: DropletThunderstormActionContext
    ) async -> DropletThunderstormOutcome {
        switch resultID {
        case Command.stop:
            stopEveryone(tellingOnNotch: true)
            return .dismiss
        case Command.allow:
            letAgentsBackIn(tellingOnNotch: true)
            return .dismiss
        case Command.settings:
            return .openSettings(pageID: nil)
        default:
            // An agent itself: show where it is, with Stop beside it.
            return .presentDetail(AnyView(
                AgentsDetail(droplet: self, engine: engine, width: 360).modifier(Watching(engine: engine))
            ))
        }
    }
}
