//
//  CuadriverDroplet.swift
//  Cuadriver
//
//  Says when an agent uses this Mac through Cua Driver, whether it works
//  behind your windows or in front of you, and stops it.
//
//  This file joins the pieces to Droppy and holds no logic of its own. What
//  is true lives in Core, reading it lives in IO, and the Engine runs both.
//

import AppKit
import Combine
import DroppyKit
import SwiftUI

/// The class Droppy's loader instantiates, named in the bundle's
/// `NSPrincipalClass`. Keep it empty: it runs before the host is ready.
@objc(CuadriverPrincipal)
public final class CuadriverPrincipal: NSObject, DropletPrincipal {
    public override init() { super.init() }

    @MainActor public func makeDroplet() -> AnyObject { CuadriverDroplet() }
}

@MainActor
public final class CuadriverDroplet: ObservableObject, Droplet, HUDPresenting {
    public nonisolated static let id: DropletID = "cuadriver"
    static let widgetID: ShelfWidgetID = "sessions"
    static let tileID: DropletCommandCenterTileID = "agents"

    private enum Key {
        static let settings = "settings"
        static let stopShortcut = "stop-all"
    }

    @Published private(set) var settings = CuadriverSettings()
    /// The stop shortcut as the user reads it, or nil when none is set.
    @Published private(set) var shortcutLabel: String?
    /// The last thing that did not work. Droppy shows no card while the shelf
    /// is open, so the shelf has to be able to say it.
    @Published private(set) var failure: ErrandResult?
    private var failureTimer: Task<Void, Never>?

    let engine: Engine
    private(set) var host: DropletHost?
    private let cards = Cards()
    private var subscriptions: Set<AnyCancellable> = []

    /// Tests against a driver on another socket set this variable.
    public convenience init() {
        let path = ProcessInfo.processInfo.environment["CUADRIVER_SOCKET"] ?? DriverClient.defaultSocketPath
        self.init(
            client: DriverClient(socketPath: path),
            screen: ScreenObserver(),
            launcher: DriverApp(),
            socketFolder: (path as NSString).deletingLastPathComponent
        )
    }

    public init(
        client: any DriverServing,
        screen: any ScreenObserving,
        launcher: any DriverLaunching,
        socketFolder: String? = nil
    ) {
        engine = Engine(
            client: client, screen: screen, launcher: launcher,
            folderPath: socketFolder, grace: CuadriverSettings().grace.seconds
        )
    }

    // MARK: Life

    public func activate(host: DropletHost) throws {
        self.host = host
        settings = host.preferences.value(forKey: Key.settings, default: CuadriverSettings())
        engine.setGrace(settings.grace.seconds)

        host.shortcuts.register(
            id: Key.stopShortcut,
            title: "Stop every agent",
            defaultShortcut: DropletKeyboardShortcut(
                keyCode: 53,
                modifiers: NSEvent.ModifierFlags([.control, .option, .command]).rawValue
            )
        ) { [weak self] in
            self?.stopEveryone(tellingOnNotch: true)
        }
        refreshShortcut()

        cards.connect(to: host, droplet: self)
        engine.onNews = { [weak self] news in
            guard let self else { return }
            self.cards.show(news, settings: self.settings)
        }
        engine.$snapshot
            .removeDuplicates()
            .sink { [weak self] state in self?.snapshotDidChange(to: state) }
            .store(in: &subscriptions)
        engine.start()
    }

    public func deactivate() {
        engine.onNews = nil
        subscriptions.removeAll()
        engine.stop(grace: settings.grace.seconds)
        setFailure(nil)
        cards.disconnect()
        host?.shortcuts.unregister(id: Key.stopShortcut)
        host = nil
    }

    private func snapshotDidChange(to state: Snapshot) {
        refreshShortcut()
        cards.follow(state)
        guard host != nil, state != engine.snapshot else { return }
        let old = engine.snapshot
        let isRenamed = state.agents.map(\.id) != old.agents.map(\.id)
            || state.isBlocked != old.isBlocked || state.canRestart != old.canRestart
        let isReshaped = WidgetShape(state).height != WidgetShape(old).height
        if state.isBlocked, failure == .stopUnclear { setFailure(nil) }
        // The published value lands right after this, and both read it.
        Task { @MainActor [weak self] in
            self?.host?.commandCenter.reloadTiles()
            if isRenamed { self?.host?.thunderstorm.invalidateResults() }
            if isReshaped { self?.host?.shelf.invalidateLayout(for: Self.widgetID) }
        }
    }

    // MARK: Choices

    func binding<Value>(_ key: WritableKeyPath<CuadriverSettings, Value>) -> Binding<Value> {
        Binding(
            get: { [weak self] in self?.settings[keyPath: key] ?? CuadriverSettings()[keyPath: key] },
            set: { [weak self] value in self?.update { $0[keyPath: key] = value } }
        )
    }

    func update(_ change: (inout CuadriverSettings) -> Void) {
        var next = settings
        change(&next)
        guard next != settings else { return }
        settings = next
        host?.preferences.setValue(next, forKey: Key.settings)
        engine.setGrace(next.grace.seconds)
    }

    func refreshShortcut() {
        let label = host?.shortcuts.currentShortcut(id: Key.stopShortcut).map(ShortcutName.describe)
        if label != shortcutLabel { shortcutLabel = label }
    }

    // MARK: Actions

    /// Stop is one press everywhere, and so is undoing it. What the shelf
    /// shows it says itself; a shortcut or a link answers on the notch.
    func stopEveryone(tellingOnNotch: Bool) {
        Task { @MainActor in
            setFailure(nil)
            let result = await engine.stopEveryone()
            finish(result, tellingOnNotch: tellingOnNotch)
        }
    }

    func letAgentsBackIn(tellingOnNotch: Bool) {
        Task { @MainActor in
            setFailure(nil)
            let result = await engine.letAgentsBackIn()
            finish(result, tellingOnNotch: tellingOnNotch)
        }
    }

    func startDriver() {
        Task { @MainActor in
            setFailure(nil)
            let result = await engine.startDriver()
            finish(result, tellingOnNotch: false)
        }
    }

    private func finish(_ result: ErrandResult, tellingOnNotch: Bool) {
        guard let host, result != .superseded else { return }
        let isGood = [.stopped, .letBackIn, .started, .nothingToStop].contains(result)
        setFailure(isGood ? nil : result)
        host.feedback.play(isGood ? .success : .failure)
        // A failure always gets a card too, for when the shelf is closed.
        if tellingOnNotch || !isGood { cards.show(result, canRestart: engine.snapshot.canRestart) }
    }

    private func setFailure(_ value: ErrandResult?) {
        failureTimer?.cancel()
        failureTimer = nil
        if failure != value { failure = value }
        guard value != nil else { return }
        failureTimer = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(20))
            if !Task.isCancelled { self?.failure = nil }
        }
    }

    func openDriverHelp() { open("https://cua.ai/docs/cua-driver") }

    func openAccessSettings(_ pane: String) {
        open("x-apple.systempreferences:com.apple.preference.security?\(pane)")
    }

    private func open(_ address: String) {
        guard let url = URL(string: address) else { return }
        NSWorkspace.shared.open(url)
    }
}

// MARK: - Links

extension CuadriverDroplet: DropletURLHandling {
    /// Any web page can open a link, so unless the user said links may stop
    /// agents, one only offers to.
    public func handle(_ request: DropletURLRequest) {
        guard ["stop", "stop-all"].contains(request.path) else { return }
        if settings.stopsFromLinks {
            stopEveryone(tellingOnNotch: true)
        } else {
            cards.offerToStop()
        }
    }
}

/// Lets a view keep the driver fresh for as long as it is on screen.
struct Watching: ViewModifier {
    let engine: Engine

    func body(content: Content) -> some View {
        content
            .onAppear { engine.watch() }
            .onDisappear { engine.unwatch() }
    }
}
