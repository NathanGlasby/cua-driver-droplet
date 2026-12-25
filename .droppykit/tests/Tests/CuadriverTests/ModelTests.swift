import Foundation
import Testing
@testable import Cuadriver

private let editor = AppRef(pid: 1, name: "Editor")
private let safari = AppRef(pid: 2, name: "Safari")
private let day = Date(timeIntervalSince1970: 1_800_000_000)

private func reading(pid: Int32 = 10, idle: Double? = 0, name: String? = "research") -> Result<DriverReading, DriverFailure> {
    .success(DriverReading(
        identity: DriverIdentity(pid: pid, version: "0.85.0"),
        sessions: idle.map { [WireSession(session: name, ownerShortID: "aaaa", startedSecondsAgo: 60, idleSeconds: $0)] } ?? []
    ))
}

private extension Announcement {
    var isFrontCard: Bool {
        guard case .screen(let change, _) = self else { return false }
        return change == ScreenChange(.cameForward, safari)
    }
}

@Suite struct ModelTests {
    @Test func aLateAnswerHidesNothing() {
        var model = Model(grace: 30)
        model.read(reading(), at: 100, date: day)
        model.read(.failure(.timedOut), at: 102, date: day)
        #expect(model.snapshot.driver == .silent)
        #expect(model.snapshot.isWorking)
        #expect(model.snapshot.canStop)
        model.read(.failure(.absent), at: 103, date: day)
        #expect(model.snapshot.driver == .off)
        #expect(model.snapshot.agents.isEmpty)
    }

    @Test func blockedLastsUntilTheDriverSaysOtherwise() {
        var model = Model(grace: 30)
        model.read(reading(), at: 100, date: day)
        model.read(DriverDetails(isBlocked: true), at: 101)
        #expect(model.snapshot.isBlocked)
        #expect(model.snapshot.agents.isEmpty)
        model.read(DriverDetails(isBlocked: nil), at: 102)
        model.read(.failure(.timedOut), at: 103, date: day)
        model.read(reading(), at: 104, date: day)
        #expect(model.snapshot.isBlocked)
        model.read(DriverDetails(isBlocked: false), at: 105)
        #expect(model.snapshot.driver == .running)
    }

    @Test func aNewDriverIsNotBlocked() {
        var model = Model(grace: 30)
        model.read(reading(), at: 100, date: day)
        model.confirmBlocked(at: 101, date: day)
        model.read(reading(pid: 11, idle: nil), at: 105, date: day)
        #expect(model.snapshot.driver == .running)
    }

    @Test func missingAnswersStayUnknown() {
        var model = Model(grace: 30)
        model.read(reading(), at: 100, date: day)
        model.read(DriverDetails(isBlocked: false), at: 100)
        #expect(model.snapshot.access == DriverAccess())
        #expect(!model.snapshot.access.isMissingSomething)
    }

    @Test func theFirstLookIsNotNews() {
        var model = Model(grace: 30)
        model.read(reading(), at: 100, date: day)
        #expect(model.snapshot.story.isEmpty)
        model.read(.success(DriverReading(
            identity: DriverIdentity(pid: 10),
            sessions: [
                WireSession(session: "research", ownerShortID: "aaaa", startedSecondsAgo: 61, idleSeconds: 0),
                WireSession(session: "tests", ownerShortID: "bbbb", startedSecondsAgo: 0, idleSeconds: 0)
            ]
        )), at: 101, date: day)
        #expect(model.snapshot.story.map(\.event) == [.started(name: "tests")])
    }

    @Test func anotherPollIsNotAnotherPicture() {
        var model = Model(grace: 30)
        model.read(reading(idle: 0), at: 100, date: day)
        let first = model.snapshot
        model.read(reading(idle: 1), at: 101, date: day.addingTimeInterval(1))
        model.read(reading(idle: 5), at: 105, date: day.addingTimeInterval(5))
        // `startedSecondsAgo` stays 60 here, so allow for that one change.
        #expect(model.snapshot.agents.map(\.isWorking) == first.agents.map(\.isWorking))
        #expect(model.snapshot.reach == first.reach)
    }

    @Test func aTakenFrontIsAnnouncedWithTheOnlyAgentThatCouldHave() {
        var model = Model(grace: 30)
        model.read(reading(idle: 0), at: 100, date: day)
        model.see(ScreenReading(front: editor), at: 100, date: day)
        model.appCameForward(safari, hands: .still, at: 101)
        model.read(reading(idle: 0), at: 101.9, date: day)
        #expect(model.settle(at: 101.9, date: day) == [.screen(ScreenChange(.cameForward, safari), agent: "research")])
        #expect(model.snapshot.reach == .front(safari))
        #expect(model.snapshot.frontAgentID == "aaaa")
        #expect(model.snapshot.moment != nil)
        // It passes by itself.
        model.read(reading(idle: 0), at: 108, date: day)
        #expect(model.snapshot.moment == nil)
    }

    @Test func theVeryFirstThingAnAgentDoesCounts() {
        var model = Model(grace: 30)
        model.read(reading(idle: nil), at: 100, date: day)
        model.see(ScreenReading(front: editor), at: 100, date: day)
        // No poll has seen an agent when the app opens.
        model.appIsOpening(safari, hands: .still, at: 101)
        model.appOpened(safari, hands: .still, at: 101.1)
        model.read(reading(idle: 0), at: 102.2, date: day)
        #expect(model.settle(at: 102.2, date: day).count == 1)
        #expect(model.snapshot.reach == .behind(safari))
    }

    @Test func theWingNeverSaysOpenedOnceTheAppIsInFront() {
        var state = Snapshot()
        state.agents = [Agent(id: "a", name: "a", isNamed: true, kind: .agent, startedAt: 0, isWorking: true, isRecording: false)]
        state.reach = .front(safari)
        state.moment = Moment(change: ScreenChange(.openedBehind, safari), until: 200)
        #expect(Copy.wing(state) == "In front")
        state.reach = .behind(safari)
        #expect(Copy.wing(state) == "Opened")
    }

    @Test func aDriverThatGoesAwayDoesNotChangeWhatIsInFront() {
        var model = Model(grace: 30)
        model.see(ScreenReading(front: editor), at: 90, date: day)
        model.read(.failure(.absent), at: 95, date: day)
        #expect(!model.needsFront)
        model.read(reading(idle: 0), at: 100, date: day)
        model.appCameForward(safari, hands: .still, at: 101)
        model.read(reading(idle: 0), at: 101.9, date: day)
        #expect(model.settle(at: 101.9, date: day).map(\.isFrontCard) == [true])
        model.startOver(at: 200)
        #expect(model.needsFront)
    }

    @Test func restingForgetsThePlace() {
        var model = Model(grace: 30)
        model.read(reading(idle: 0), at: 100, date: day)
        model.see(ScreenReading(front: safari, underPointers: [safari]), at: 100, date: day)
        #expect(model.snapshot.reach == .front(safari))
        model.read(reading(idle: 40), at: 140, date: day)
        #expect(model.snapshot.reach == .none)
    }

    @Test func settingsFromVersionOneCarryOver() throws {
        let old = #"{"showsInNotch":false,"announcesAgents":false,"drivingWindow":60}"#
        let settings = try JSONDecoder().decode(CuadriverSettings.self, from: Data(old.utf8))
        #expect(!settings.showsInNotch && !settings.announcesFront && !settings.announcesBackground)
        #expect(settings.grace == .oneMinute)
        let again = try JSONDecoder().decode(CuadriverSettings.self, from: JSONEncoder().encode(settings))
        #expect(again == settings)
        #expect(try JSONDecoder().decode(CuadriverSettings.self, from: Data("{}".utf8)) == CuadriverSettings())
    }
}
