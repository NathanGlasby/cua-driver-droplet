//
//  Cards.swift
//  Cuadriver
//
//  What gets said on the notch, and how loudly. An app that comes to the
//  front gets a card with a Stop button. Something opening behind your
//  windows gets a small one that leaves by itself. Everything else is left to
//  the notch and the shelf.
//

import DroppyKit
import Foundation
import SwiftUI

@MainActor
final class Cards {
    private enum ID {
        static let front = "cuadriver.front"
        static let behind = "cuadriver.background"
        static let result = "cuadriver.result"
        static let offer = "cuadriver.offer"
        static let all = [front, behind, result, offer]
    }

    /// An agent can go back and forth between two apps many times a minute.
    private static let repeatAfter: TimeInterval = 60

    private var host: DropletHost?
    private weak var droplet: CuadriverDroplet?
    private var lastTold: [String: Uptime] = [:]
    /// The app whose card is up, so it can leave when the app does.
    private var frontApp: AppRef?

    func connect(to host: DropletHost, droplet: CuadriverDroplet) {
        self.host = host
        self.droplet = droplet
    }

    func disconnect() {
        for id in ID.all { host?.hud.dismiss(id: id) }
        host = nil
        droplet = nil
        lastTold = [:]
        frontApp = nil
    }

    // MARK: News

    func show(_ news: [Announcement], settings: CuadriverSettings) {
        for case .screen(let change, let agent) in news {
            switch change.kind {
            case .cameForward, .openedInFront:
                guard settings.announcesFront else { continue }
                showFront(change, agent: agent)
            case .openedBehind, .wentBack, .glimpsed:
                guard settings.announcesBackground else { continue }
                showBehind(change)
            case .movedTo, .joinedYou:
                continue
            }
        }
    }

    /// The card is about right now, so it goes when right now does.
    func follow(_ state: Snapshot) {
        guard let app = frontApp, state.reach.app != app || !state.reach.isFront else { return }
        frontApp = nil
        host?.hud.dismiss(id: ID.front)
    }

    private func showFront(_ change: ScreenChange, agent: String?) {
        guard let host, isNew("front/\(change.app.pid)") else { return }
        let app = change.app
        let title = Copy.line(change)
        let message = Copy.cardMessage(agent: agent)
        host.hud.dismiss(id: ID.behind)
        let isShown = host.hud.present(DropletHUDRequest(
            id: ID.front,
            duration: 6,
            priority: .normal,
            accessibilityLabel: "\(title). \(message)",
            card: DropletHUDCard(
                title: title,
                message: message,
                art: DropletHUDArt {
                    AppIcon(app: app)
                } badge: {
                    Image(systemName: Copy.Symbol.front)
                        .resizable()
                        .scaledToFit()
                        .fontWeight(.bold)
                        .foregroundStyle(Look.front)
                },
                systemImage: Copy.Symbol.front,
                tint: Look.front,
                trailingText: nil,
                actions: [stopAction]
            ),
            isExpanded: true
        ) {
            AppIcon(app: app, size: DroppyLiveActivityMetrics.iconSize + 5)
        } trailing: {
            StripText("In front", tint: Look.front)
        })
        if isShown { frontApp = app } else { forget("front/\(app.pid)") }
    }

    private func showBehind(_ change: ScreenChange) {
        guard let host, isNew("\(change.kind)/\(change.app.pid)") else { return }
        let app = change.app
        host.hud.present(DropletHUDRequest(
            id: ID.behind,
            duration: 3,
            priority: .normal,
            accessibilityLabel: Copy.line(change),
            card: DropletHUDCard(
                title: app.name,
                message: Copy.quietMessage(change.kind),
                art: DropletHUDArt {
                    AppIcon(app: app)
                },
                systemImage: PlaceSymbol.behind,
                tint: AdaptiveColors.notchSurfaceSecondaryText,
                trailingText: nil
            ),
            isExpanded: true
        ) {
            AppIcon(app: app, size: DroppyLiveActivityMetrics.iconSize + 5)
        } trailing: {
            Image(systemName: PlaceSymbol.behind)
                .font(.system(size: DroppyLiveActivityMetrics.iconSize, weight: .medium))
                .foregroundStyle(AdaptiveColors.notchSurfaceSecondaryText)
        })
    }

    // MARK: Answers

    /// The answer to something the user just did, so it may interrupt.
    func show(_ result: ErrandResult, canRestart: Bool) {
        switch result {
        case .stopped:
            present(
                ID.result, title: "Every agent is stopped",
                message: canRestart
                    ? "They stay blocked until you let them back in."
                    : "Restart the app that runs the driver.",
                symbol: Copy.Symbol.blocked,
                actions: canRestart ? [DropletHUDAction(id: "allow", title: "Let back in") { [weak self] in
                    self?.droplet?.letAgentsBackIn(tellingOnNotch: true)
                }] : []
            )
        case .nothingToStop:
            present(ID.result, title: "Nothing to stop", message: "The driver is not running.", symbol: Copy.Symbol.off)
        case .stopUnclear:
            present(
                ID.result, title: "Agents may still be working",
                message: "The driver did not confirm the stop. Try again, or quit Cua Driver.",
                symbol: Copy.Symbol.silent, actions: [stopAction]
            )
        case .letBackIn:
            present(ID.result, title: "Agents can work again", message: "The driver restarted.", symbol: "checkmark.circle.fill")
        case .started:
            present(ID.result, title: "Driver started", message: nil, symbol: "checkmark.circle.fill")
        case .superseded:
            break
        case .didNotStart:
            present(
                ID.result, title: "The driver did not start",
                message: "Try opening Cua Driver yourself.", symbol: Copy.Symbol.silent
            )
        }
    }

    func offerToStop() {
        present(
            ID.offer, title: "Stop every agent?",
            message: "A link asked for this. Agents stay blocked until you let them back in.",
            symbol: Copy.Symbol.blocked, duration: 12, isAnswer: false, actions: [stopAction]
        )
    }

    private var stopAction: DropletHUDAction {
        DropletHUDAction(id: "stop", title: "Stop every agent", isPrimary: true) { [weak self] in
            self?.host?.hud.dismiss(id: ID.front)
            self?.host?.hud.dismiss(id: ID.offer)
            self?.droplet?.stopEveryone(tellingOnNotch: true)
        }
    }

    private func present(
        _ id: String, title: String, message: String?, symbol: String,
        duration: TimeInterval = 5, isAnswer: Bool = true, actions: [DropletHUDAction] = []
    ) {
        let request = DropletHUDRequest(
            id: id,
            duration: duration,
            priority: isAnswer ? .high : .normal,
            accessibilityLabel: [title, message].compactMap { $0 }.joined(separator: ". "),
            card: DropletHUDCard(
                title: title, message: message, systemImage: symbol,
                tint: AdaptiveColors.notchSurfacePrimaryText, actions: actions
            ),
            isExpanded: true
        ) {
            Image(systemName: symbol)
                .font(.system(size: DroppyLiveActivityMetrics.iconSize, weight: .semibold))
                .foregroundStyle(AdaptiveColors.notchSurfacePrimaryText)
        } trailing: {
            StripText(title)
        }
        host?.hud.present(request)
    }

    // MARK: Not too often

    private var now: Uptime { ProcessInfo.processInfo.systemUptime }

    private func isNew(_ what: String) -> Bool {
        lastTold = lastTold.filter { now - $0.value < Self.repeatAfter }
        guard lastTold[what] == nil else { return false }
        lastTold[what] = now
        return true
    }

    private func forget(_ what: String) { lastTold[what] = nil }
}

private struct StripText: View {
    let text: String
    let tint: Color

    init(_ text: String, tint: Color = AdaptiveColors.notchSurfacePrimaryText) {
        self.text = text
        self.tint = tint
    }

    var body: some View {
        Text(verbatim: text)
            .font(.system(size: DroppyLiveActivityMetrics.labelFontSize, weight: .semibold))
            .foregroundStyle(tint)
            .lineLimit(1)
    }
}
