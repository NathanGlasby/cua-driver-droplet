//
//  CommandCenter.swift
//  Cuadriver
//
//  A tile that says where agents are working. Pressing it opens the details;
//  only the button in there stops anything, so a stray click never does.
//

import Combine
import DroppyKit
import SwiftUI

extension CuadriverDroplet: CommandCenterTileProviding {
    public var commandCenterTiles: [DropletCommandCenterTileDescriptor] {
        [
            DropletCommandCenterTileDescriptor(
                id: Self.tileID,
                title: "Agents",
                subtitle: "Where agents are working on this Mac",
                systemImage: Copy.Symbol.behind,
                supportedSizes: [.small, .wide, .large],
                defaultSize: .wide,
                supportsDetailPopover: true
            )
        ]
    }

    public func makeCommandCenterTileView(
        _ tileID: DropletCommandCenterTileID, context: DropletCommandCenterTileContext
    ) -> AnyView {
        AnyView(AgentsTile(engine: engine, context: context))
    }

    public func makeCommandCenterDetailPopover(
        _ tileID: DropletCommandCenterTileID, context: DropletCommandCenterDetailContext
    ) -> AnyView? {
        AnyView(AgentsDetail(droplet: self, engine: engine, width: context.width).modifier(Watching(engine: engine)))
    }

    /// Only while an agent works in front of you, so the menu bar stays quiet.
    public var commandCenterLiveStatus: AnyPublisher<DropletCommandCenterLiveStatus?, Never> {
        engine.$snapshot
            .map { state in
                guard case .front(let app) = state.reach else { return nil }
                return DropletCommandCenterLiveStatus(
                    text: "In front",
                    systemImage: Copy.Symbol.front,
                    accessibilityLabel: "An agent is working in \(app.name), in front of you",
                    tintHex: Look.frontHex
                )
            }
            .removeDuplicates()
            .eraseToAnyPublisher()
    }
}

private struct AgentsTile: View {
    @ObservedObject var engine: Engine
    let context: DropletCommandCenterTileContext

    var body: some View {
        let state = engine.snapshot
        let headline = Copy.headline(state, short: true)
        if context.size == .large, !state.agents.isEmpty {
            DropletCommandCenterListTile(
                title: headline.title,
                systemImage: headline.symbol,
                items: state.agents.map { agent in
                    DropletCommandCenterListItem(
                        id: agent.id,
                        title: agent.name,
                        trailingText: agent.isWorking ? "Working" : "Idle",
                        systemImage: agent.isRecording ? Copy.Symbol.recording : nil,
                        isSelected: agent.id == state.frontAgentID
                    )
                },
                emptyText: "No agents",
                accentColor: headline.isFront ? Look.front : AdaptiveColors.primaryTextAuto,
                isEditing: context.isEditing
            ) { _ in open() }
        } else {
            DropletCommandCenterActionTile(
                title: "Agents",
                subtitle: subtitle(state, headline),
                systemImage: headline.symbol,
                accentColor: headline.isFront ? Look.front : nil,
                target: context.target,
                isEditing: context.isEditing
            ) { open() }
        }
    }

    private func subtitle(_ state: Snapshot, _ headline: Copy.Headline) -> String {
        if state.errand == nil, let app = state.opening { return "Opening \(app.name)" }
        return state.reach.app.map { "\(headline.title), \($0.name)" } ?? headline.title
    }

    private func open() {
        guard context.isLive, !context.isPreview, !context.isEditing else { return }
        context.openDetail()
    }
}

/// Who is working and where, with Stop. Also what Thunderstorm shows for an agent.
struct AgentsDetail: View {
    @ObservedObject var droplet: CuadriverDroplet
    @ObservedObject var engine: Engine
    let width: CGFloat

    var body: some View {
        let state = engine.snapshot
        let headline = droplet.failure == .stopUnclear && state.canStop
            ? Copy.notStopped(short: false) : Copy.headline(state)
        VStack(alignment: .leading, spacing: DroppySpacing.md) {
            Label(headline.title, systemImage: headline.symbol)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(headline.isFront ? Look.front : AdaptiveColors.primaryTextAuto)
            if state.agents.isEmpty {
                EmptyPlace(droplet: droplet, state: state)
            } else {
                VStack(alignment: .leading, spacing: DroppySpacing.sm) {
                    ForEach(state.agents.prefix(6)) { agent in
                        HStack {
                            Text(verbatim: agent.name).lineLimit(1).truncationMode(.middle)
                            Spacer(minLength: DroppySpacing.sm)
                            Text(verbatim: Copy.status(of: agent, in: state, now: ProcessInfo.processInfo.systemUptime))
                                .foregroundStyle(AdaptiveColors.secondaryTextAuto)
                                .monospacedDigit()
                                .lineLimit(1)
                        }
                        .font(.system(size: 12))
                        .accessibilityElement(children: .combine)
                    }
                }
                Button { droplet.stopEveryone(tellingOnNotch: false) } label: {
                    Label("Stop every agent", systemImage: "stop.fill").frame(maxWidth: .infinity)
                }
                .buttonStyle(DroppyWashPillButtonStyle(
                    tone: headline.isFront ? .accent(Look.front) : .neutral, usesAdaptiveForegrounds: true
                ))
                .disabled(!state.canStop)
            }
        }
        .frame(width: max(0, width - DroppySpacing.lg * 2), alignment: .leading)
        .padding(DroppySpacing.lg)
    }
}
