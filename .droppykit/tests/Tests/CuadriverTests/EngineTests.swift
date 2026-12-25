import Foundation
import Testing
@testable import Cuadriver

private final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var value = 0
    func add() { lock.withLock { value += 1 } }
    var count: Int { lock.withLock { value } }
}

private actor FakeDriver: DriverServing {
    var pid: Int32? = 10
    var isBlockedNow = false
    var lies = false
    var stops = 0
    var sessions = [WireSession(session: "research", ownerShortID: "aaaa", startedSecondsAgo: 5, idleSeconds: 0)]

    var isRefusing = false
    var reads = 0
    nonisolated let closes = Counter()

    nonisolated func close() { closes.add() }
    func refuse() { isRefusing = true }
    func set(pid: Int32?) { self.pid = pid; if pid != nil { isBlockedNow = false } }
    func lie() { lies = true }

    func read() async throws(DriverFailure) -> DriverReading {
        reads += 1
        guard let pid else { throw .absent }
        if isRefusing { throw .refused("Unknown method") }
        return DriverReading(identity: DriverIdentity(pid: pid), sessions: isBlockedNow ? [] : sessions)
    }
    func details() async -> DriverDetails { DriverDetails(isBlocked: isBlockedNow) }
    func stopEveryone() async throws(DriverFailure) {
        guard pid != nil else { throw .absent }
        stops += 1
        try? await Task.sleep(for: .milliseconds(50))
        if !lies { isBlockedNow = true }
    }
    func isBlocked() async -> Bool? { isBlockedNow }
    func shutDown(pid: Int32) async throws(DriverFailure) { self.pid = nil }
}

@MainActor private final class FakeScreen: ScreenObserving {
    var handler: (@MainActor (ScreenEvent) -> Void)?
    var reading = ScreenReading(front: AppRef(pid: 1, name: "Editor"))
    func start(_ handler: @escaping @MainActor (ScreenEvent) -> Void) { self.handler = handler }
    func stop() { handler = nil }
    func read(driver: Int32?) async -> ScreenReading { reading }
}

@MainActor private final class FakeApp: DriverLaunching {
    let driver: FakeDriver
    var launches = 0
    var takes: Duration = .zero
    init(_ driver: FakeDriver) { self.driver = driver }
    var isInstalled: Bool { true }
    func launch() async -> Bool {
        launches += 1
        let driver = driver, takes = takes
        // Once asked, macOS opens the app whether or not anybody still waits.
        Task.detached {
            try? await Task.sleep(for: takes)
            await driver.set(pid: 11)
        }
        return true
    }
}

@MainActor @Suite struct EngineTests {
    private func make() -> (Engine, FakeDriver, FakeScreen, FakeApp) {
        let driver = FakeDriver(), screen = FakeScreen(), app = FakeApp(driver)
        return (Engine(client: driver, screen: screen, launcher: app, folderPath: nil, grace: 30), driver, screen, app)
    }

    private func wait(_ seconds: Double = 5, until test: () -> Bool) async {
        let end = Date().addingTimeInterval(seconds)
        while !test(), Date() < end { try? await Task.sleep(for: .milliseconds(10)) }
    }

    @Test func stopsThenLetsBackIn() async {
        let (engine, _, _, app) = make()
        engine.start()
        await wait { engine.snapshot.isWorking }
        #expect(await engine.stopEveryone() == .stopped)
        #expect(engine.snapshot.isBlocked)
        #expect(engine.snapshot.errand == nil)
        #expect(await engine.letAgentsBackIn() == .letBackIn)
        #expect(app.launches == 1)
        await wait { engine.snapshot.isWorking }
        #expect(engine.snapshot.driver == .running)
        #expect(engine.snapshot.identity?.pid == 11)
        engine.stop(grace: 30)
    }

    @Test func aDriverThatOnlySaysItStoppedIsNotBelieved() async {
        let (engine, driver, _, _) = make()
        await driver.lie()
        engine.start()
        await wait { engine.snapshot.isWorking }
        #expect(await engine.stopEveryone() == .stopUnclear)
        #expect(!engine.snapshot.isBlocked)
        #expect(engine.snapshot.canStop)
        engine.stop(grace: 30)
    }

    @Test func pressingStopTwiceStopsOnce() async {
        let (engine, driver, _, _) = make()
        engine.start()
        await wait { engine.snapshot.isWorking }
        async let first = engine.stopEveryone()
        async let second = engine.stopEveryone()
        #expect(await [first, second] == [.stopped, .stopped])
        #expect(await driver.stops == 1)
        engine.stop(grace: 30)
    }

    @Test func stopWinsFromARestartThatIsUnderWay() async {
        let (engine, _, _, app) = make()
        app.takes = .milliseconds(600)
        engine.start()
        await wait { engine.snapshot.isWorking }
        #expect(await engine.stopEveryone() == .stopped)
        let restart = Task { await engine.letAgentsBackIn() }
        await wait { app.launches == 1 }
        // The old driver is gone and the new one is not here yet.
        #expect(await engine.stopEveryone() == .stopped)
        #expect(await restart.value == .superseded)
        #expect(engine.snapshot.isBlocked)
        #expect(engine.snapshot.story.first?.event == .stoppedAll)
        engine.stop(grace: 30)
    }

    @Test func aDriverThatRefusesIsNotHurried() async {
        let (engine, driver, screen, _) = make()
        await driver.refuse()
        engine.start()
        await wait { engine.snapshot.driver == .silent }
        screen.handler?(.cameForward(AppRef(pid: 2, name: "Safari"), .still))
        try? await Task.sleep(for: .milliseconds(1500))
        #expect(await driver.reads < 5)
        engine.stop(grace: 30)
    }

    @Test func theFirstSwitchAfterUnlockIsNoticed() async {
        let (engine, _, screen, _) = make()
        var news: [Announcement] = []
        engine.onNews = { news += $0 }
        engine.start()
        await wait { engine.snapshot.isWorking }
        screen.handler?(.left)
        screen.handler?(.returned)
        try? await Task.sleep(for: .milliseconds(200))
        let safari = AppRef(pid: 2, name: "Safari")
        screen.reading.front = safari
        screen.handler?(.cameForward(safari, .still))
        await wait(3) { !news.isEmpty }
        #expect(news == [.screen(ScreenChange(.cameForward, safari), agent: "research")])
        engine.stop(grace: 30)
    }

    @Test func stoppingLetsGoOfTheConnection() async {
        let (engine, driver, _, _) = make()
        engine.start()
        await wait { engine.snapshot.isWorking }
        engine.stop(grace: 30)
        #expect(driver.closes.count >= 1)
    }

    @Test func stoppingNothingSaysSo() async {
        let (engine, driver, _, _) = make()
        await driver.set(pid: nil)
        engine.start()
        await wait { engine.snapshot.driver == .off }
        #expect(await engine.stopEveryone() == .nothingToStop)
        engine.stop(grace: 30)
    }

    @Test func anAppThatTakesTheFrontIsNewsWithinASecond() async {
        let (engine, _, screen, _) = make()
        var news: [Announcement] = []
        engine.onNews = { news += $0 }
        engine.start()
        await wait { engine.snapshot.isWorking }
        let safari = AppRef(pid: 2, name: "Safari")
        screen.reading.front = safari
        screen.handler?(.cameForward(safari, .still))
        let began = Date()
        await wait { !news.isEmpty }
        #expect(Date().timeIntervalSince(began) < 1.3)
        #expect(news == [.screen(ScreenChange(.cameForward, safari), agent: "research")])
        #expect(engine.snapshot.reach == .front(safari))
        engine.stop(grace: 30)
    }

    @Test func aStoppedEngineRemembersNothing() async {
        let (engine, _, _, _) = make()
        engine.start()
        await wait { engine.snapshot.isWorking }
        engine.stop(grace: 30)
        try? await Task.sleep(for: .milliseconds(100))
        #expect(engine.snapshot == Snapshot())
        engine.start()
        await wait { engine.snapshot.isWorking }
        #expect(engine.snapshot.isWorking)
        engine.stop(grace: 30)
    }

    @Test func nothingIsAskedWhileTheMacIsAway() {
        var state = Snapshot()
        state.driver = .off
        #expect(Cadence.delay(for: state, isWatched: false, hearsFolder: true) == 60)
        state.driver = .running
        #expect(Cadence.delay(for: state, isWatched: false, hearsFolder: false) == 3)
    }
}
