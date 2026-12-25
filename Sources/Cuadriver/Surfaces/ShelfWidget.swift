//
//  ShelfWidget.swift
//  Cuadriver
//
//  On the shelf: where the agent is working, who is working, what happened
//  lately, and one Stop. Beside another widget only the first and the last.
//

import DroppyKit
import SwiftUI

extension CuadriverDroplet: ShelfWidgetCompositionProviding {
    public var widgetDescriptors: [ShelfWidgetDescriptor] {
        [
            ShelfWidgetDescriptor(
                id: Self.widgetID,
                title: "Agents",
                systemImage: Copy.Symbol.behind,
                layoutTraits: ShelfWidgetLayoutTraits(
                    single: ShelfWidgetModeSize(
                        width: 440, height: .fitting(range: WidgetShape(engine.snapshot).height...320)
                    ),
                    split: ShelfWidgetModeSize(width: 232, height: .fitting(range: 84...200)),
                    splitMinimumWidth: 172,
                    header: ShelfWidgetHeaderTraits(height: DroppyWashSize.header, besideExtent: 112)
                ),
                activityPriority: 1,
                searchKeywords: ["cua", "agent", "computer use", "stop", "background", "foreground"]
            )
        ]
    }

    public func makeWidgetContent(_ id: ShelfWidgetID, layout: ShelfWidgetLayout) -> AnyView {
        AnyView(AgentsWidget(droplet: self, engine: engine, layout: layout).modifier(Watching(engine: engine)))
    }
}

/// Which parts the widget shows, and about how tall that makes it. Droppy
/// measures the real height; starting close to it means the shelf opens at
/// the right size instead of growing into it.
struct WidgetShape: Equatable {
    var showsPlace: Bool
    var agentRows: Int
    var story: [StoryEntry]
    var isEmpty: Bool

    init(_ state: Snapshot) {
        isEmpty = state.agents.isEmpty
        showsPlace = state.isWorking
        // One working agent is already named in the card above the rows.
        agentRows = state.agents.count > 1 || !state.isWorking ? min(state.agents.count, 5) : 0
        // The card already says where the agent is.
        let news = state.story.drop { entry in
            guard case .screen(let change) = entry.event else { return false }
            return change.app == state.reach.app && [.movedTo, .joinedYou].contains(change.kind)
        }
        story = isEmpty ? [] : Array(news.prefix(agentRows > 0 ? 2 : 3))
    }

    var height: CGFloat {
        guard !isEmpty else { return 150 }
        let metrics = DroppyWidgetMetrics.single
        func rows(_ count: Int, _ line: CGFloat) -> CGFloat {
            count == 0 ? 0 : metrics.sectionSpacing + CGFloat(count) * line + CGFloat(count - 1) * metrics.rowSpacing
        }
        return metrics.headerHeight + (showsPlace ? metrics.sectionSpacing + 60 : 0)
            + rows(agentRows, 16) + rows(story.count, 14)
    }
}

private struct AgentsWidget: View {
    @ObservedObject var droplet: CuadriverDroplet
    @ObservedObject var engine: Engine
    let layout: ShelfWidgetLayout

    private var state: Snapshot { engine.snapshot }

    var body: some View {
        // With nobody here the card below says why, so the header does not.
        let isShort = layout.isSplit || layout.isWrapped
        let headline = droplet.failure == .stopUnclear && state.canStop
            ? Copy.notStopped(short: isShort)
            : state.agents.isEmpty && state.errand == nil
                ? Copy.Headline(title: "Agents", symbol: Copy.Symbol.behind)
                : Copy.headline(state, short: isShort)
        ShelfWidgetScaffold(headline.title, systemImage: headline.symbol) {
            HStack(spacing: layout.metrics.controlSpacing) {
                if state.canStop || state.errand == .stopping { stopButton(isFront: headline.isFront) }
                DropletOptionsButton { menu }
            }
        } content: {
            content
        }
    }

    // MARK: Content

    @ViewBuilder private var content: some View {
        if state.agents.isEmpty {
            EmptyPlace(droplet: droplet, state: state, isShort: layout.isSplit)
        } else if layout.isSplit {
            PlaceRow(state: state, layout: layout)
        } else {
            let shape = WidgetShape(state)
            VStack(alignment: .leading, spacing: layout.metrics.sectionSpacing) {
                if shape.showsPlace {
                    ShelfWidgetRecessedCard { PlaceRow(state: state, layout: layout) }
                }
                if shape.agentRows > 0 { agents }
                if !shape.story.isEmpty { StoryRows(entries: shape.story, layout: layout) }
            }
        }
    }

    private var agents: some View {
        DroppyWidgetTimeline(every: 30) { _ in
            ShelfWidgetRows(state.agents, id: \.id, maximumRows: 4) { agent in
                AgentRow(agent: agent, state: state, layout: layout)
            }
        }
    }

    // MARK: Controls

    private func stopButton(isFront: Bool) -> some View {
        Button { droplet.stopEveryone(tellingOnNotch: false) } label: {
            Image(systemName: "stop.fill")
        }
        .buttonStyle(DroppyWashCircleButtonStyle(
            diameter: layout.metrics.headerControlSize,
            tone: isFront ? .accent(Look.front) : .neutral
        ))
        .disabled(!state.canStop)
        .help(droplet.shortcutLabel.map { "Stop every agent (\($0))" } ?? "Stop every agent")
        .accessibilityLabel("Stop every agent")
        .accessibilityHint("Blocks every agent until you let them back in")
    }

    private var menu: [DropletLiquidMenuItem] {
        var items: [DropletLiquidMenuItem] = []
        if state.canStop {
            items.append(DropletLiquidMenuItem(
                id: "stop", title: "Stop every agent", systemImage: "stop.fill", isDestructive: true
            ) { droplet.stopEveryone(tellingOnNotch: false) })
        }
        if state.isBlocked, state.canRestart {
            items.append(DropletLiquidMenuItem(
                id: "allow", title: "Let agents back in", systemImage: "arrow.clockwise"
            ) { droplet.letAgentsBackIn(tellingOnNotch: false) })
        }
        items.append(DropletLiquidMenuItem(
            id: "settings", title: "Settings", systemImage: "gearshape.fill", beginsGroup: !items.isEmpty
        ) { _ = droplet.host?.workspace.openSettings() })
        return items
    }
}

// MARK: - Where

/// The app the agent is in, and whether that is behind your windows or in
/// front of you.
struct PlaceRow: View {
    let state: Snapshot
    let layout: ShelfWidgetLayout

    private var app: AppRef? { state.opening ?? state.reach.app }
    private var isFront: Bool { state.opening == nil && state.reach.isFront }

    var body: some View {
        HStack(spacing: layout.metrics.controlSpacing) {
            if let app {
                AppIcon(app: app, size: layout.isSplit ? 28 : 34)
                    .id(app)
                    .transition(DroppyTransition.element)
            } else {
                Image(systemName: Copy.Symbol.front)
                    .font(.system(size: layout.isSplit ? 17 : 20, weight: .medium))
                    .foregroundStyle(layout.secondaryForeground)
                    .frame(width: layout.isSplit ? 28 : 34, height: layout.isSplit ? 28 : 34)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: title)
                    .droppyWidgetText(.title)
                    .foregroundStyle(layout.foreground)
                Text(verbatim: detail)
                    .droppyWidgetText(.secondary)
                    .foregroundStyle(isFront ? Look.front : layout.secondaryForeground)
            }
            .lineLimit(1)
            Spacer(minLength: 0)
            if state.isRecording {
                Image(systemName: Copy.Symbol.recording)
                    .droppyWidgetText(.title)
                    .foregroundStyle(layout.secondaryForeground)
                    .help("Recording the screen")
                    .accessibilityLabel("Recording the screen")
            }
            if app != nil, state.opening == nil {
                Image(systemName: isFront ? PlaceSymbol.front : PlaceSymbol.behind)
                    .font(.system(size: layout.isSplit ? 15 : 18, weight: .medium))
                    .foregroundStyle(isFront ? Look.front : layout.secondaryForeground)
                    .id(isFront)
                    .transition(DroppyTransition.element)
                    .accessibilityHidden(true)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var title: String {
        if let app { return app.name }
        return workers
    }

    private var workers: String {
        let working = state.working
        if working.count > 1 { return "\(working.count) agents" }
        return working.first?.name ?? state.agents.first?.name ?? "Agent"
    }

    private var detail: String {
        guard state.isWorking else { return Copy.count(state.agents.count, "agent idle", "agents idle") }
        if state.opening != nil { return "Opening" }
        let place: String
        switch state.reach {
        case .front: place = "in front of you"
        case .behind: place = "behind your windows"
        case .unknown, .none: return "Working"
        }
        // Beside another widget the header already says which it is.
        guard layout.isSingle else { return isFront ? "In front of you" : workers }
        // The pointer over this app belongs to one of them, no telling which.
        let who = state.working.count > 1 ? "One of \(workers)" : workers
        return "\(who), \(place)"
    }
}

// MARK: - Who

private struct AgentRow: View {
    let agent: Agent
    let state: Snapshot
    let layout: ShelfWidgetLayout

    var body: some View {
        let isFront = state.reach.isFront && agent.isWorking
            && (state.working.count == 1 || state.frontAgentID == agent.id)
        HStack(spacing: layout.metrics.controlSpacing) {
            Text(verbatim: agent.name)
                .droppyWidgetText(.body)
                .foregroundStyle(agent.isWorking ? layout.foreground : layout.secondaryForeground)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 0)
            if agent.isRecording {
                Image(systemName: Copy.Symbol.recording)
                    .droppyWidgetText(.secondary)
                    .foregroundStyle(layout.secondaryForeground)
                    .accessibilityLabel("Recording the screen")
            }
            Text(verbatim: Copy.status(of: agent, in: state, now: ProcessInfo.processInfo.systemUptime))
                .droppyWidgetText(.secondary)
                .monospacedDigit()
                .foregroundStyle(isFront ? Look.front : agent.isWorking ? layout.secondaryForeground : layout.tertiaryForeground)
                .lineLimit(1)
                .layoutPriority(1)
        }
        .accessibilityElement(children: .combine)
    }
}

// MARK: - What happened

private struct StoryRows: View {
    let entries: [StoryEntry]
    let layout: ShelfWidgetLayout

    var body: some View {
        DroppyWidgetTimeline(every: 30) { now in
            VStack(alignment: .leading, spacing: layout.metrics.rowSpacing) {
                ForEach(entries) { entry in
                    HStack(spacing: DroppySpacing.xsm) {
                        Image(systemName: Copy.symbol(entry.event))
                            .droppyWidgetText(.caption)
                            .frame(width: 16)
                        Text(verbatim: Copy.line(entry.event))
                            .droppyWidgetText(.secondary)
                            .lineLimit(1)
                        Spacer(minLength: 0)
                        Text(verbatim: Copy.age(now.timeIntervalSince(entry.date)))
                            .droppyWidgetText(.secondary)
                            .monospacedDigit()
                            .foregroundStyle(layout.tertiaryForeground)
                    }
                    .foregroundStyle(layout.secondaryForeground)
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }
}

// MARK: - Nobody

/// What the shelf and the Command Center show when no agent is connected.
struct EmptyPlace: View {
    @ObservedObject var droplet: CuadriverDroplet
    let state: Snapshot
    var isShort = false

    var body: some View {
        switch state.driver {
        case _ where state.errand == .unblocking:
            ShelfWidgetEmptyState("One moment", systemImage: "arrow.clockwise", message: "Restarting so agents can work again.")
        case _ where state.errand == .starting:
            ShelfWidgetEmptyState("One moment", systemImage: "arrow.clockwise", message: "Starting Cua Driver.")
        case .blocked where droplet.failure == .didNotStart && state.canRestart:
            ShelfWidgetEmptyState(
                "The driver did not restart",
                systemImage: Copy.Symbol.silent,
                message: isShort ? nil : "Agents are still blocked.",
                action: .init("Try again", systemImage: "arrow.clockwise") { droplet.letAgentsBackIn(tellingOnNotch: false) }
            )
        case .off where droplet.failure == .didNotStart && state.isInstalled:
            ShelfWidgetEmptyState(
                "The driver did not start",
                systemImage: Copy.Symbol.silent,
                message: isShort ? nil : "Try opening Cua Driver yourself.",
                action: .init("Try again", systemImage: "arrow.clockwise") { droplet.startDriver() }
            )
        case .blocked:
            ShelfWidgetEmptyState(
                "Every agent is stopped",
                systemImage: Copy.Symbol.blocked,
                message: isShort ? nil : state.canRestart
                    ? "They stay blocked until you let them back in."
                    : "They stay blocked until the app that runs the driver restarts it.",
                action: state.canRestart ? .init("Let back in", systemImage: "arrow.clockwise", tone: .accent(.accentColor)) {
                    droplet.letAgentsBackIn(tellingOnNotch: false)
                } : nil
            )
        case .off where state.isInstalled:
            ShelfWidgetEmptyState(
                "Driver not running",
                systemImage: Copy.Symbol.off,
                message: isShort ? nil : "Agents that need it usually start it themselves.",
                action: .init("Start", systemImage: "play.fill") { droplet.startDriver() }
            )
        case .off:
            ShelfWidgetEmptyState(
                "Cua Driver is not installed",
                systemImage: Copy.Symbol.off,
                message: isShort ? nil : "Agents use it to work in the apps on this Mac.",
                action: .init("Get it", systemImage: "arrow.up.right") { droplet.openDriverHelp() }
            )
        case .waitingForAccess:
            ShelfWidgetEmptyState(
                "Cua Driver needs access",
                systemImage: Copy.Symbol.access,
                message: isShort ? nil : "It waits for Accessibility and Screen Recording.",
                action: .init("Open settings") { _ = droplet.host?.workspace.openSettings() }
            )
        case .silent:
            ShelfWidgetEmptyState(
                "Driver not answering",
                systemImage: Copy.Symbol.silent,
                message: isShort ? nil : "Trying again every few seconds."
            )
        case .checking, .running:
            ShelfWidgetEmptyState(
                "No agents",
                systemImage: Copy.Symbol.behind,
                message: isShort ? nil : "When one works on your Mac, this shows the app it is in, and if that is behind your windows."
            )
        }
    }
}
