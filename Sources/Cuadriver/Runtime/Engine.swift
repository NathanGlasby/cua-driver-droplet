//
//  Engine.swift
//  Cuadriver
//
//  Runs the model: polls the driver, listens to the screen, carries out what
//  the user asks for, and publishes a snapshot when the picture changes.
//
//  One loop, one sleep. How long it sleeps depends on what there is to see:
//  a second while an agent works, a few when none does, and not at all while
//  the Mac is locked or the driver is off and its folder can be watched.
//

import Combine
import Foundation

/// How an errand ended, for whoever has to say so.
enum ErrandResult: Equatable, Sendable {
    case stopped
    case nothingToStop
    case stopUnclear
    case letBackIn
    case started
    case didNotStart
    /// Something the user asked for later took its place, and answers instead.
    case superseded
}

@MainActor
final class Engine: ObservableObject {
    @Published private(set) var snapshot = Snapshot()

    /// News for the notch.
    var onNews: (([Announcement]) -> Void)?

    private let client: any DriverServing
    private let screen: any ScreenObserving
    private let launcher: any DriverLaunching
    private let folder: FolderWatcher?
    private let clock: @MainActor () -> Uptime

    private var model: Model
    private var loop: Task<Void, Never>?
    private var sleeper: Task<Void, Never>?
    private var errand: Task<ErrandResult, Never>?
    private var isKicked = false
    private var isAway = false
    private var isRunning = false
    private var watchers = 0
    private var detailsAt: Uptime = -.infinity
    private var detailsPID: Int32?
    private var isAnswering = false
    /// A driver that was told to quit, to make room for a new one.
    private var leavingPID: Int32?

    init(
        client: any DriverServing,
        screen: any ScreenObserving,
        launcher: any DriverLaunching,
        folderPath: String?,
        grace: TimeInterval,
        clock: @escaping @MainActor () -> Uptime = { ProcessInfo.processInfo.systemUptime }
    ) {
        self.client = client
        self.screen = screen
        self.launcher = launcher
        self.folder = folderPath.map(FolderWatcher.init(path:))
        self.clock = clock
        model = Model(grace: grace)
    }

    // MARK: Life

    func start() {
        guard !isRunning else { return }
        isRunning = true
        model.setInstalled(launcher.isInstalled)
        screen.start { [weak self] in self?.handle($0) }
        loop = Task { [weak self, client] in
            while !Task.isCancelled {
                guard let delay = await self?.tick(), !Task.isCancelled else { break }
                await self?.rest(for: delay)
            }
            // A question still under way when it stopped may have reconnected.
            if self?.isRunning != true { client.close() }
        }
    }

    func stop(grace: TimeInterval) {
        isRunning = false
        loop?.cancel()
        sleeper?.cancel()
        errand?.cancel()
        loop = nil
        sleeper = nil
        errand = nil
        screen.stop()
        folder?.stop()
        client.close()
        isAnswering = false
        leavingPID = nil
        watchers = 0
        isKicked = false
        isAway = false
        detailsAt = -.infinity
        detailsPID = nil
        model = Model(grace: grace)
        publish()
    }

    // MARK: Watching

    /// A surface that shows the driver appeared or left.
    func watch() {
        watchers += 1
        if watchers == 1 { kick() }
    }

    func unwatch() { watchers = max(0, watchers - 1) }

    func setGrace(_ value: TimeInterval) {
        model.setGrace(value, at: clock())
        publish()
    }

    func kick() {
        isKicked = true
        sleeper?.cancel()
    }

    private func handle(_ event: ScreenEvent) {
        guard isRunning else { return }
        let now = clock()
        switch event {
        case .opening(let app, let hands): model.appIsOpening(app, hands: hands, at: now)
        case .opened(let app, let hands): model.appOpened(app, hands: hands, at: now)
        case .cameForward(let app, let hands): model.appCameForward(app, hands: hands, at: now)
        case .quit(let pid): model.appQuit(pid, at: now)
        case .left:
            isAway = true
        case .returned:
            isAway = false
            model.startOver(at: now)
        }
        publish()
        kick()
    }

    // MARK: The loop

    /// One look at everything, and how long to wait for the next.
    private func tick() async -> TimeInterval {
        isKicked = false
        guard !isAway else { return 3600 }

        let result: Result<DriverReading, DriverFailure>
        do throws(DriverFailure) { result = .success(try await client.read()) } catch { result = .failure(error) }
        guard isCurrent else { return 0 }
        let hadAgents = !snapshot.agents.isEmpty
        model.read(result, at: clock(), date: Date())
        if model.needsFront {
            let seen = await screen.read(driver: nil)
            guard isCurrent else { return 0 }
            model.see(seen, at: clock(), date: Date())
        }

        if case .success(let reading) = result {
            isAnswering = true
            if snapshot.isWorking || model.snapshot.isWorking {
                let seen = await screen.read(driver: reading.identity.pid)
                guard isCurrent else { return 0 }
                model.see(seen, at: clock(), date: Date())
            }
            let news = model.settle(at: clock(), date: Date())
            publish()
            if !news.isEmpty { onNews?(news) }
            // Every agent gone at once can mean somebody blocked them.
            let vanished = hadAgents && reading.sessions.isEmpty
            if vanished || needsDetails(of: reading.identity.pid) {
                await readDetails(pid: reading.identity.pid)
                guard isCurrent else { return 0 }
            }
        } else {
            isAnswering = false
            detailsPID = nil
        }
        model.setInstalled(launcher.isInstalled)
        publish()
        return delay()
    }

    private var isCurrent: Bool { isRunning && !Task.isCancelled }

    private func rest(for delay: TimeInterval) async {
        guard !isKicked, isRunning else { return }
        let nap = Task { _ = try? await Task.sleep(for: .seconds(delay), tolerance: .seconds(delay * 0.1)) }
        sleeper = nap
        await nap.value
        sleeper = nil
    }

    private func delay() -> TimeInterval {
        let regular = Cadence.delay(
            for: model.snapshot,
            isWatched: watchers > 0,
            hearsFolder: model.snapshot.driver == .off && folder?.start { [weak self] in self?.kick() } == true
        )
        if model.snapshot.driver != .off { folder?.stop() }
        // Nothing gets decided without an answer, so do not hurry for it.
        guard isAnswering, let next = model.nextDecision else { return regular }
        return min(regular, max(0.02, next - clock()))
    }

    private func needsDetails(of pid: Int32?) -> Bool {
        if detailsPID != pid { return true }
        return clock() - detailsAt >= (watchers > 0 ? 10 : 60)
    }

    private func readDetails(pid: Int32?) async {
        let details = await client.details()
        guard isRunning else { return }
        detailsAt = clock()
        detailsPID = pid
        model.read(details, at: clock())
        publish()
    }

    private func publish() {
        if snapshot != model.snapshot { snapshot = model.snapshot }
    }

    // MARK: Errands

    /// Stops every agent. Pressing it again while it runs changes nothing and
    /// gets the same answer.
    func stopEveryone() async -> ErrandResult {
        let isComingUp = snapshot.errand == .unblocking || snapshot.errand == .starting
        return await run(.stopping) { engine in
            if isComingUp { await engine.waitForArrival() }
            return await engine.stopAndConfirm()
        }
    }

    /// Restarts the driver, which is the only way it lets agents back in.
    func letAgentsBackIn() async -> ErrandResult {
        await run(.unblocking) { engine in await engine.restart() }
    }

    func startDriver() async -> ErrandResult {
        await run(.starting) { engine in
            guard await engine.launcher.launch() else { return .didNotStart }
            return await engine.waitForDriver(otherThan: nil, launching: false) ? .started : .didNotStart
        }
    }

    private func run(
        _ kind: Snapshot.Errand, _ work: @escaping @MainActor (Engine) async -> ErrandResult
    ) async -> ErrandResult {
        // Stop comes first: it does not wait for a restart, it replaces it.
        if let errand {
            guard kind == .stopping, snapshot.errand != .stopping else { return await errand.value }
            errand.cancel()
        }
        model.begin(kind)
        publish()
        let task = Task { [weak self] () -> ErrandResult in
            guard let self else { return .superseded }
            let result = await work(self)
            return Task.isCancelled ? .superseded : result
        }
        errand = task
        let result = await task.value
        if errand == task {
            errand = nil
            model.endErrand()
            publish()
            kick()
        }
        return result
    }

    /// The driver's own "done" is not proof, so ask it something afterwards
    /// and see whether it refuses.
    private func stopAndConfirm() async -> ErrandResult {
        var isAccepted = false
        do throws(DriverFailure) {
            try await client.stopEveryone()
            isAccepted = true
        } catch {
            if error == .absent { return .nothingToStop }
        }
        for attempt in 0..<4 {
            if Task.isCancelled { return .stopUnclear }
            switch await client.isBlocked() {
            case true?:
                guard isRunning else { return .stopped }
                model.confirmBlocked(at: clock(), date: Date())
                return .stopped
            case false? where attempt > 0 && !isAccepted:
                return .stopUnclear
            default:
                try? await Task.sleep(for: .milliseconds(250 * (attempt + 1)))
            }
        }
        return .stopUnclear
    }

    /// Stop, pressed while a driver is on its way up. Stopping the one that is
    /// leaving, or nobody, would let the new one in unblocked.
    private func waitForArrival() async {
        let began = clock()
        while clock() - began < 8, !Task.isCancelled, isRunning {
            if let reading = try? await client.read(), reading.identity.pid != leavingPID { return }
            try? await Task.sleep(for: .milliseconds(200))
        }
    }

    private func restart() async -> ErrandResult {
        let old = model.snapshot.identity?.pid
        if let old {
            leavingPID = old
            do throws(DriverFailure) { try await client.shutDown(pid: old) } catch {
                // Already gone is as good. Anything else, look before giving up.
                if case .refused = error { return .didNotStart }
            }
        }
        guard await waitForDriver(otherThan: old, launching: true) else { return .didNotStart }
        leavingPID = nil
        guard isRunning, !Task.isCancelled else { return .superseded }
        await readDetails(pid: model.snapshot.identity?.pid)
        guard isRunning, !Task.isCancelled else { return .superseded }
        model.confirmLetBackIn(at: clock(), date: Date())
        return .letBackIn
    }

    /// Waits for a new driver to answer. An agent's own connection often
    /// brings it back, so it gets a moment before the app is opened.
    private func waitForDriver(otherThan old: Int32?, launching: Bool) async -> Bool {
        let began = clock()
        var hasLaunched = !launching
        var goneAt: Uptime?
        while clock() - began < 12, !Task.isCancelled, isRunning {
            do throws(DriverFailure) {
                let reading = try await client.read()
                guard !Task.isCancelled else { return false }
                if old == nil || reading.identity.pid != old {
                    model.read(.success(reading), at: clock(), date: Date())
                    publish()
                    return true
                }
            } catch {
                if error == .absent, !hasLaunched {
                    let gone = goneAt ?? clock()
                    goneAt = gone
                    if clock() - gone > 1.8 {
                        hasLaunched = true
                        guard await launcher.launch() else { return false }
                    }
                }
            }
            try? await Task.sleep(for: .milliseconds(200))
        }
        return false
    }
}

/// How often to look, from what there is to see.
enum Cadence {
    static func delay(for state: Snapshot, isWatched: Bool, hearsFolder: Bool) -> TimeInterval {
        switch state.driver {
        case .off:
            // The folder says when it is back; this is only the safety net.
            return hearsFolder ? 60 : (isWatched ? 3 : 10)
        case .silent, .checking: return 2
        case .waitingForAccess: return 3
        case .blocked: return isWatched ? 2 : 5
        case .running:
            if state.isWorking { return 1 }
            return isWatched || !state.agents.isEmpty ? 2 : 3
        }
    }
}
