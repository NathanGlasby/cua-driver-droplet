//
//  Scenes.swift
//
//  A pretend driver and a pretend screen, one for each thing the droplet has
//  to be able to show. They go in through the same doors as the real ones, so
//  the droplet itself knows nothing of them.
//

import Cuadriver
import Foundation

enum Scene: String, CaseIterable {
    /// One agent, working in an app behind the others.
    case behind
    /// One agent, in the app in front.
    case front
    /// An app that comes to the front by itself.
    case card
    /// An app that opens in the background.
    case launching
    /// Several agents at once.
    case many
    /// Connected, but resting.
    case idle
    case recording
    case none
    case blocked
    case off
    case missing
    case silent
    case access
    /// Working, with no sign of where.
    case unknown
}

private enum Apps {
    static let editor = AppRef(pid: 901, name: "Xcode", bundleID: "com.apple.dt.Xcode")
    static let safari = AppRef(pid: 902, name: "Safari", bundleID: "com.apple.Safari")
    static let calculator = AppRef(pid: 903, name: "Calculator", bundleID: "com.apple.calculator")
    static let notes = AppRef(pid: 904, name: "Notes", bundleID: "com.apple.Notes")
}

/// The driver's side, safe to ask from anywhere.
actor PretendDriver: DriverServing {
    private let scene: Scene
    private var isBlockedNow: Bool
    private var pid: Int32 = 4100

    init(scene: Scene) {
        self.scene = scene
        isBlockedNow = scene == .blocked
    }

    func read() async throws(DriverFailure) -> DriverReading {
        switch scene {
        case .off, .missing: throw .absent
        case .silent: throw .timedOut
        default: break
        }
        return DriverReading(
            identity: DriverIdentity(pid: pid, version: "0.85.0", isWaitingForAccess: scene == .access),
            sessions: isBlockedNow ? [] : sessions
        )
    }

    private var sessions: [WireSession] {
        func row(_ name: String?, _ owner: String, started: Double, idle: Double, recording: Bool = false) -> WireSession {
            WireSession(
                session: name, ownerShortID: owner, recordingActive: recording,
                startedSecondsAgo: started, idleSeconds: idle
            )
        }
        switch scene {
        case .none, .blocked, .access, .off, .missing, .silent:
            return []
        case .behind, .front, .card, .launching, .unknown:
            return [row("claude-code", "aaaa1111", started: 340, idle: 0)]
        case .recording:
            return [row("claude-code", "aaaa1111", started: 340, idle: 0, recording: true)]
        case .idle:
            return [
                row("claude-code", "aaaa1111", started: 900, idle: 200),
                row(nil, "bbbb2222", started: 300, idle: 130)
            ]
        case .many:
            return [
                row("claude-code", "aaaa1111", started: 900, idle: 0),
                row(nil, "aaaa1111", started: 900, idle: 4),
                row("codex-checkout-flow", "bbbb2222", started: 420, idle: 6),
                row(nil, "cccc3333", started: 300, idle: 9, recording: true),
                row("nightly-smoke-test", "dddd4444", started: 280, idle: 190)
            ]
        }
    }

    func details() async -> DriverDetails {
        DriverDetails(
            isBlocked: isBlockedNow,
            // While it waits, the real driver refuses to say what is missing.
            access: scene == .access ? DriverAccess() : DriverAccess(accessibility: true, screenRecording: true),
            mode: .standard
        )
    }

    func stopEveryone() async throws(DriverFailure) { isBlockedNow = true }
    func isBlocked() async -> Bool? { isBlockedNow }
    func shutDown(pid: Int32) async throws(DriverFailure) {
        self.pid += 1
        isBlockedNow = false
    }
}

@MainActor
final class Stage: ScreenObserving, DriverLaunching {
    let client: PretendDriver
    private let scene: Scene
    private var play: Task<Void, Never>?
    private var front: AppRef
    private var under: [AppRef]

    init(scene: Scene) {
        self.scene = scene
        client = PretendDriver(scene: scene)
        front = scene == .front ? Apps.safari : Apps.editor
        switch scene {
        case .unknown, .launching: under = []
        case .many: under = [Apps.notes]
        case .front: under = [Apps.safari]
        default: under = [Apps.calculator]
        }
    }

    var isInstalled: Bool { scene != .missing }
    func launch() async -> Bool { true }

    func read(driver: Int32?) async -> ScreenReading { ScreenReading(front: front, underPointers: under) }

    func start(_ handler: @escaping @MainActor (ScreenEvent) -> Void) {
        play = Task { [weak self] in
            // After the droplet has seen where things stand.
            try? await Task.sleep(for: .milliseconds(20))
            guard let self, !Task.isCancelled else { return }
            switch scene {
            case .card:
                // Again and again, so a picture always catches one.
                var pid: Int32 = 960
                while !Task.isCancelled {
                    pid += 1
                    let app = AppRef(pid: pid, name: "Safari", bundleID: "com.apple.Safari")
                    front = app
                    under = [app]
                    handler(.cameForward(app, .still))
                    try? await Task.sleep(for: .seconds(4))
                    front = Apps.editor
                    handler(.cameForward(Apps.editor, Hands(pointing: 0, typing: 60)))
                    try? await Task.sleep(for: .milliseconds(100))
                }
            case .launching:
                // Opens again and again, so a picture always catches one.
                var pid: Int32 = 950
                while !Task.isCancelled {
                    pid += 1
                    let app = AppRef(pid: pid, name: "Calculator", bundleID: "com.apple.calculator")
                    handler(.opening(app, .still))
                    handler(.opened(app, .still))
                    try? await Task.sleep(for: .milliseconds(700))
                }
            default:
                break
            }
        }
    }

    func stop() {
        play?.cancel()
        play = nil
    }
}
