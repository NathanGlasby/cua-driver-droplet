import Foundation
import Testing
@testable import Cuadriver

@Suite struct RosterTests {
    @Test func rowsOfOneConnectionAreOneAgent() {
        var roster = Roster()
        roster.update(with: [
            WireSession(session: nil, ownerShortID: "aaaa", startedSecondsAgo: 10, idleSeconds: 5),
            WireSession(session: "live-actor-1a2b3c4d", ownerShortID: "aaaa", startedSecondsAgo: 9, idleSeconds: 0),
            WireSession(session: "research", ownerShortID: "aaaa", startedSecondsAgo: 8, idleSeconds: 40)
        ], at: 1000)
        let agents = roster.agents(at: 1000, grace: 30)
        #expect(agents.count == 1)
        #expect(agents[0].name == "research")
        #expect(agents[0].isWorking)
    }

    @Test func aLaneNameIsNeverShown() {
        #expect(Roster.publicLabel("live-actor-1a2b3c4d") == nil)
        #expect(Roster.publicLabel("live-lookup-ffffffff") == nil)
        #expect(Roster.publicLabel("live-actor-model") == "live-actor-model")
        #expect(Roster.publicLabel("  ") == nil)
    }

    @Test func commandLineSessionsShareAnOwnerButNotAnIdentity() {
        var roster = Roster()
        roster.update(with: [
            WireSession(session: "one", clientKind: "cli", ownerShortID: "explicit", idleSeconds: 0),
            WireSession(session: "two", clientKind: "cli", ownerShortID: "explicit", idleSeconds: 0)
        ], at: 1000)
        #expect(roster.agents(at: 1000, grace: 30).map(\.name).sorted() == ["one", "two"])
    }

    @Test func aSecondOfRoundingChangesNothing() {
        var roster = Roster()
        func row(_ started: Double, _ idle: Double) -> [WireSession] {
            [WireSession(ownerShortID: "aaaa", startedSecondsAgo: started, idleSeconds: idle)]
        }
        roster.update(with: row(100, 50), at: 1000)
        let first = roster.agents(at: 1000, grace: 30)
        roster.update(with: row(100, 51), at: 1000.6)
        #expect(roster.agents(at: 1000.6, grace: 30) == first)
        roster.update(with: row(103, 53), at: 1003.2)
        #expect(roster.agents(at: 1003.2, grace: 30) == first)
    }

    @Test func unnamedAgentsKeepTheirNumbers() {
        var roster = Roster()
        let a = WireSession(ownerShortID: "aaaa", startedSecondsAgo: 60, idleSeconds: 0)
        let b = WireSession(ownerShortID: "bbbb", startedSecondsAgo: 30, idleSeconds: 0)
        roster.update(with: [b, a], at: 1000)
        #expect(roster.agents(at: 1000, grace: 30).map(\.name) == ["Agent 1", "Agent 2"])
        roster.update(with: [b], at: 1001)
        #expect(roster.agents(at: 1001, grace: 30).map(\.name) == ["Agent"])
    }

    @Test func aRowThatNeverSaidWhenItActedIsNotWorking() {
        var roster = Roster()
        roster.update(with: [WireSession(ownerShortID: "aaaa", startedSecondsAgo: 500, idleSeconds: nil)], at: 1000)
        #expect(roster.agents(at: 1000, grace: 30).first?.isWorking == false)
    }

    @Test func anEndingSessionIsGone() {
        var roster = Roster()
        roster.update(with: [WireSession(state: "ending", ownerShortID: "aaaa", idleSeconds: 0)], at: 1000)
        #expect(roster.isEmpty)
    }
}
