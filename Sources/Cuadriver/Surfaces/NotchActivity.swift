//
//  NotchActivity.swift
//  Cuadriver
//
//  Beside the notch while agents work: the app they are in on one side, and
//  where that app is on the other. Quiet while they work behind your windows,
//  orange once one works in front of you.
//

import Combine
import DroppyKit
import SwiftUI

extension CuadriverDroplet: LiveActivityProviding {
    public var liveActivityState: AnyPublisher<LiveActivityState?, Never> {
        engine.$snapshot
            .combineLatest($settings)
            .map { state, settings in Self.activity(for: state, settings: settings) }
            .removeDuplicates()
            .eraseToAnyPublisher()
    }

    private static func activity(for state: Snapshot, settings: CuadriverSettings) -> LiveActivityState? {
        guard settings.showsInNotch, state.isWorking, state.driver == .running || state.driver == .silent else {
            return nil
        }
        let title = Copy.wingAccessibility(state)
        let since = state.working.map(\.startedAt).min()
        return LiveActivityState(
            priority: state.reach.isFront ? .progress : .ambient,
            kind: .custom,
            accessibilityTitle: title,
            // Changes every minute, which is how the host knows that work in
            // front of you is still going on and not a row someone forgot.
            accessibilityValue: {
                let minutes = since.map { Int((ProcessInfo.processInfo.systemUptime - $0) / 60) } ?? 0
                return "connected for \(Copy.count(max(0, minutes), "minute", "minutes"))"
            },
            joinsPersistentActivitySet: true,
            compactPresentation: CompactLiveActivityPresentationMetadata(
                id: "cuadriver.agents",
                accessibilityLabel: title,
                accessibilityValue: "",
                preferredWidth: wingWidth(state)
            ),
            expandedWidgetID: widgetID.rawValue
        )
    }

    private static func wingWidth(_ state: Snapshot) -> CGFloat {
        let word = Copy.wing(state).map { $0.count > 3 ? 34 : CGFloat(14) } ?? 0
        return 44 + word + (state.isRecording ? 18 : 0)
    }

    public func makeCompactLeading(context: CompactLiveActivityContext) -> AnyView {
        AnyView(WingLeading(engine: engine))
    }

    public func makeCompactTrailing(context: CompactLiveActivityContext) -> AnyView {
        AnyView(WingTrailing(engine: engine))
    }

    public func makeCompanionCompact(context: CompactLiveActivityContext) -> AnyView {
        AnyView(CompanionMark(engine: engine, size: min(context.slotSize.width, context.slotSize.height) * 0.62))
    }

    // Older entry points, for hosts that do not pass a context.
    public func makeCompactLeading() -> AnyView { AnyView(WingLeading(engine: engine)) }
    public func makeCompactTrailing() -> AnyView { AnyView(WingTrailing(engine: engine)) }
}

/// The app the agent is in, or its pointer while the app is not known.
private struct WingLeading: View {
    @ObservedObject var engine: Engine

    var body: some View {
        let state = engine.snapshot
        let app = state.opening ?? state.reach.app
        ZStack {
            if let app {
                AppIcon(app: app, size: DroppyLiveActivityMetrics.iconSize + 5)
                    .id(app)
                    .transition(DroppyTransition.compactContent)
            } else {
                Image(systemName: Copy.Symbol.behind)
                    .font(.system(size: DroppyLiveActivityMetrics.iconSize, weight: .medium))
                    .foregroundStyle(AdaptiveColors.notchSurfaceSecondaryText)
                    .transition(DroppyTransition.compactContent)
            }
        }
        .accessibilityHidden(true)
    }
}

private struct WingTrailing: View {
    @ObservedObject var engine: Engine

    var body: some View {
        let state = engine.snapshot
        let isFront = state.reach.isFront && state.opening == nil
        HStack(spacing: 4) {
            if state.isRecording {
                Image(systemName: Copy.Symbol.recording)
                    .font(.system(size: DroppyLiveActivityMetrics.iconSize - 1, weight: .medium))
                    .foregroundStyle(AdaptiveColors.notchSurfaceSecondaryText)
                    .transition(DroppyTransition.compactContent)
            }
            if let word = Copy.wing(state) {
                Text(verbatim: word)
                    .font(.system(size: DroppyLiveActivityMetrics.labelFontSize, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(isFront ? Look.front : AdaptiveColors.notchSurfaceSecondaryText)
                    .lineLimit(1)
                    .id(word)
                    .transition(DroppyTransition.compactContent)
            }
            if !isFront, state.opening == nil, Copy.wing(state).map({ $0.count < 4 }) ?? true {
                Image(systemName: PlaceSymbol.behind)
                    .font(.system(size: DroppyLiveActivityMetrics.iconSize, weight: .medium))
                    .foregroundStyle(AdaptiveColors.notchSurfaceSecondaryText)
                    .transition(DroppyTransition.compactContent)
            }
        }
        .accessibilityHidden(true)
    }
}

/// The small mark next to one of Droppy's own activities.
private struct CompanionMark: View {
    @ObservedObject var engine: Engine
    let size: CGFloat

    var body: some View {
        let isFront = engine.snapshot.reach.isFront
        Image(systemName: isFront ? Copy.Symbol.front : Copy.Symbol.behind)
            .font(.system(size: size * 0.8, weight: .semibold))
            .foregroundStyle(isFront ? Look.front : AdaptiveColors.notchSurfacePrimaryText)
            .id(isFront)
            .transition(DroppyTransition.compactContent)
            .accessibilityHidden(true)
    }
}
