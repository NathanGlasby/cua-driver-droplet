//
//  ScreenObserver.swift
//  Cuadriver
//
//  What macOS shows any app about the screen: which app is in front, which
//  apps open and quit, the stacking order of windows, and how long ago real
//  input arrived. It never watches what is typed or clicked, only how long
//  ago, and it never reads a window's title or contents.
//

import AppKit
import CoreGraphics

public enum ScreenEvent: Equatable, Sendable {
    case opening(AppRef, Hands)
    case opened(AppRef, Hands)
    case cameForward(AppRef, Hands)
    case quit(Int32)
    /// The Mac went to sleep, locked, or switched to another user.
    case left
    case returned
}

@MainActor
public protocol ScreenObserving: AnyObject {
    func start(_ handler: @escaping @MainActor (ScreenEvent) -> Void)
    func stop()
    /// `driver` is the process that draws the agents' own pointers.
    func read(driver: Int32?) async -> ScreenReading
}

@MainActor
public final class ScreenObserver: NSObject, ScreenObserving {
    private var handler: (@MainActor (ScreenEvent) -> Void)?
    private var away: Set<String> = []

    /// They take the front for a moment without anybody working in them.
    private static let ignored: Set<String> = [
        "com.apple.loginwindow", "com.apple.SecurityAgent", "com.apple.UserNotificationCenter",
        "com.apple.CoreServicesUIAgent", "com.apple.ScreenSaver.Engine", "com.trycua.driver"
    ]

    public override init() { super.init() }

    public func start(_ handler: @escaping @MainActor (ScreenEvent) -> Void) {
        stop()
        self.handler = handler
        let workspace = NSWorkspace.shared.notificationCenter
        let pairs: [(NSNotification.Name, Selector)] = [
            (NSWorkspace.willLaunchApplicationNotification, #selector(willLaunch(_:))),
            (NSWorkspace.didLaunchApplicationNotification, #selector(didLaunch(_:))),
            (NSWorkspace.didActivateApplicationNotification, #selector(didActivate(_:))),
            (NSWorkspace.didTerminateApplicationNotification, #selector(didTerminate(_:))),
            (NSWorkspace.willSleepNotification, #selector(willSleep)),
            (NSWorkspace.didWakeNotification, #selector(didWake)),
            (NSWorkspace.screensDidSleepNotification, #selector(screensDidSleep)),
            (NSWorkspace.screensDidWakeNotification, #selector(screensDidWake)),
            (NSWorkspace.sessionDidResignActiveNotification, #selector(userDidLeave)),
            (NSWorkspace.sessionDidBecomeActiveNotification, #selector(userDidReturn))
        ]
        for (name, selector) in pairs {
            workspace.addObserver(self, selector: selector, name: name, object: nil)
        }
        let system = DistributedNotificationCenter.default()
        system.addObserver(self, selector: #selector(didLock), name: .init("com.apple.screenIsLocked"), object: nil)
        system.addObserver(self, selector: #selector(didUnlock), name: .init("com.apple.screenIsUnlocked"), object: nil)
    }

    public func stop() {
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        DistributedNotificationCenter.default().removeObserver(self)
        handler = nil
        away = []
    }

    public func read(driver: Int32?) async -> ScreenReading {
        let hands = Self.hands()
        var pids: [Int32] = []
        if let driver {
            let own = getpid()
            pids = await Task.detached(priority: .utility) { Self.appsUnderPointers(of: driver, ignoring: own) }.value
        }
        let front = NSWorkspace.shared.frontmostApplication.flatMap(Self.reference)
        let under = pids.compactMap { NSRunningApplication(processIdentifier: $0) }.compactMap(Self.reference)
        return ScreenReading(front: front, underPointers: under, hands: hands)
    }

    // MARK: Windows

    /// The driver draws each agent's pointer in a window of its own, stacked
    /// right above the window that agent works in.
    nonisolated private static func appsUnderPointers(of driver: Int32, ignoring own: Int32) -> [Int32] {
        let options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
        guard let list = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[CFString: Any]] else { return [] }
        let stack: [Int32] = list.compactMap { window in
            guard (window[kCGWindowLayer] as? NSNumber)?.intValue == 0,
                  let owner = (window[kCGWindowOwnerPID] as? NSNumber)?.int32Value, owner != own,
                  (window[kCGWindowAlpha] as? NSNumber)?.doubleValue ?? 1 > 0.01 else { return nil }
            return owner
        }
        return WindowStack.owners(under: driver, in: stack)
    }

    // MARK: Hands

    private static func hands() -> Hands {
        func since(_ raw: [UInt32]) -> TimeInterval {
            raw.compactMap(CGEventType.init(rawValue:))
                .map { CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: $0) }
                .filter { $0 >= 0 }
                .min() ?? .greatestFiniteMagnitude
        }
        // Mouse downs, modifier keys, and the trackpad's gestures and swipes.
        return Hands(pointing: since([1, 3, 25, 12, 30]), typing: since([10]))
    }

    // MARK: Events

    private static func reference(_ app: NSRunningApplication) -> AppRef? {
        // Droppy itself is where this shows, not somewhere an agent went.
        guard app.processIdentifier > 0, app.processIdentifier != getpid() else { return nil }
        if let id = app.bundleIdentifier, ignored.contains(id) { return nil }
        let name = app.localizedName ?? app.bundleURL?.deletingPathExtension().lastPathComponent
        guard let name, !name.isEmpty else { return nil }
        return AppRef(pid: app.processIdentifier, name: name, bundleID: app.bundleIdentifier)
    }

    private func app(in note: Notification) -> NSRunningApplication? {
        note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
    }

    @objc private func willLaunch(_ note: Notification) {
        guard let app = app(in: note).flatMap(Self.reference) else { return }
        handler?(.opening(app, Self.hands()))
    }

    @objc private func didLaunch(_ note: Notification) {
        // Menu bar helpers and agents open all the time, with nothing to see.
        guard let running = app(in: note), running.activationPolicy == .regular,
              let app = Self.reference(running) else { return }
        handler?(.opened(app, Self.hands()))
    }

    @objc private func didActivate(_ note: Notification) {
        guard let app = app(in: note).flatMap(Self.reference) else { return }
        handler?(.cameForward(app, Self.hands()))
    }

    @objc private func didTerminate(_ note: Notification) {
        guard let pid = app(in: note)?.processIdentifier else { return }
        handler?(.quit(pid))
    }

    @objc private func willSleep() { leave("sleep") }
    @objc private func didWake() { comeBack("sleep") }
    @objc private func screensDidSleep() { leave("display") }
    @objc private func screensDidWake() { comeBack("display") }
    @objc private func userDidLeave() { leave("user") }
    @objc private func userDidReturn() { comeBack("user") }
    @objc private func didLock() { leave("lock") }
    @objc private func didUnlock() { comeBack("lock") }

    private func leave(_ reason: String) {
        let wasHere = away.isEmpty
        away.insert(reason)
        if wasHere { handler?(.left) }
    }

    private func comeBack(_ reason: String) {
        guard away.remove(reason) != nil, away.isEmpty else { return }
        handler?(.returned)
    }
}

enum WindowStack {
    /// The first window under each of the driver's, front to back, once each.
    static func owners(under driver: Int32, in stack: [Int32]) -> [Int32] {
        var found: [Int32] = []
        for (index, owner) in stack.enumerated() where owner == driver {
            guard let next = stack[(index + 1)...].first(where: { $0 != driver }), !found.contains(next) else { continue }
            found.append(next)
        }
        return found
    }
}
