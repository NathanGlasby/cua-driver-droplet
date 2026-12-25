//
//  Model.swift
//  Cuadriver
//
//  Every fact the droplet learns goes through here, and a snapshot comes out.
//  No clock, no socket, no AppKit: the engine hands in what it read and when,
//  so each rule can be tested by itself.
//
//  Rules worth knowing:
//  - A driver that answers late is silent, not gone. Its agents stay on
//    screen and Stop keeps working.
//  - Blocked ends when the driver says so, or when a new driver process takes
//    over. A check that failed proves nothing.
//  - The first look after launch, sleep or a reconnect is the starting point,
//    not news: nothing is announced for it.
//

import Foundation

/// News worth telling on the notch.
enum Announcement: Equatable, Sendable {
    case screen(ScreenChange, agent: String?)
}

struct Model: Equatable, Sendable {
    enum Tuning {
        /// How long the notch shows a change on screen.
        static let momentLength: TimeInterval = 5
        static let storyLength = 12
        /// The same line again within this is one event, not two.
        static let storyRepeat: TimeInterval = 60
    }

    private(set) var snapshot = Snapshot()
    private var roster = Roster()
    private var watch = ScreenWatch()
    private var grace: TimeInterval
    private var known: Set<String> = []
    private var hasBaseline = false
    private var nextStoryID = 0

    init(grace: TimeInterval) { self.grace = grace }

    /// When the model wants to be asked again, besides the next poll.
    var nextDecision: Uptime? {
        [watch.nextDecision, snapshot.moment?.until].compactMap { $0 }.min()
    }

    /// Without it, the first app an agent brings forward has nothing to be
    /// compared with.
    var needsFront: Bool { watch.needsFront }

    // MARK: The driver

    mutating func read(_ result: Result<DriverReading, DriverFailure>, at now: Uptime, date: Date) {
        switch result {
        case .success(let reading):
            if let old = snapshot.identity?.pid, let new = reading.identity.pid, old != new { forgetDriver() }
            snapshot.identity = reading.identity
            if snapshot.driver != .blocked || reading.identity.isWaitingForAccess {
                snapshot.driver = reading.identity.isWaitingForAccess ? .waitingForAccess : .running
            }
            roster.update(with: reading.sessions, at: now)
            noteNewAgents(at: now, date: date)
        case .failure(.absent):
            forgetDriver()
            snapshot.identity = nil
            snapshot.driver = .off
        case .failure:
            // Still there. Keep what was true a moment ago.
            watch.forgetUndecided(before: now - 5)
            if snapshot.driver == .checking || snapshot.driver == .running { snapshot.driver = .silent }
        }
        refresh(at: now)
    }

    mutating func read(_ details: DriverDetails, at now: Uptime) {
        if let isBlocked = details.isBlocked {
            if isBlocked {
                snapshot.driver = .blocked
            } else if snapshot.driver == .blocked {
                snapshot.driver = .running
            }
        }
        // A blocked driver refuses the question, so keep the last answer.
        if let value = details.access.accessibility { snapshot.access.accessibility = value }
        if let value = details.access.screenRecording { snapshot.access.screenRecording = value }
        snapshot.mode = details.mode ?? snapshot.mode
        refresh(at: now)
    }

    /// The next poll is a fresh start: after sleep, or when watching resumes.
    mutating func startOver(at now: Uptime) {
        hasBaseline = false
        watch = ScreenWatch()
        snapshot.moment = nil
        refresh(at: now)
    }

    mutating func setGrace(_ value: TimeInterval, at now: Uptime) {
        grace = value
        refresh(at: now)
    }

    mutating func setInstalled(_ value: Bool) { snapshot.isInstalled = value }

    // MARK: Errands

    mutating func begin(_ errand: Snapshot.Errand) { snapshot.errand = errand }

    mutating func endErrand() { snapshot.errand = nil }

    /// The driver itself confirmed that it refuses every agent.
    mutating func confirmBlocked(at now: Uptime, date: Date) {
        snapshot.driver = .blocked
        roster.removeAll()
        known = []
        tell(.stoppedAll, date: date)
        refresh(at: now)
    }

    mutating func confirmLetBackIn(at now: Uptime, date: Date) {
        tell(.letBackIn, date: date)
        refresh(at: now)
    }

    // MARK: The screen

    // Switches count even while nobody seems to be working: the first thing an
    // agent does may be to open an app, before a poll has noticed the agent.

    mutating func see(_ reading: ScreenReading, at now: Uptime, date: Date) {
        note(watch.see(reading, at: now), at: now, date: date)
        refresh(at: now)
    }

    mutating func appIsOpening(_ app: AppRef, hands: Hands, at now: Uptime) {
        watch.appIsOpening(app, hands: hands, at: now)
    }

    mutating func appOpened(_ app: AppRef, hands: Hands, at now: Uptime) {
        watch.appOpened(app, hands: hands, at: now)
        refresh(at: now)
    }

    mutating func appCameForward(_ app: AppRef, hands: Hands, at now: Uptime) {
        watch.appCameForward(app, hands: hands, at: now)
        refresh(at: now)
    }

    mutating func appQuit(_ pid: Int32, at now: Uptime) {
        watch.appQuit(pid, at: now)
        refresh(at: now)
    }

    /// Call after a fresh poll, so "did an agent just act" has an answer.
    mutating func settle(at now: Uptime, date: Date) -> [Announcement] {
        let roster = roster
        let changes = watch.settle(at: now) { roster.someoneActed(near: $0) }
        let actor = roster.onlyActor(near: now - ScreenWatch.Tuning.settle)
        for change in changes {
            switch change.kind {
            case .cameForward, .openedInFront: snapshot.frontAgentID = actor
            default: break
            }
        }
        note(changes, at: now, date: date)
        refresh(at: now)
        let name = snapshot.agents.first { $0.id == actor && $0.isNamed }?.name
        return changes.map { .screen($0, agent: name) }
    }

    // MARK: Inside

    private mutating func refresh(at now: Uptime) {
        let wasWorking = snapshot.isWorking
        snapshot.agents = roster.agents(at: now, grace: grace)
        // A blocked driver lets nobody do anything, whatever its list says.
        if snapshot.driver == .blocked { snapshot.agents = [] }
        if wasWorking, !snapshot.isWorking { watch.rest() }
        snapshot.reach = watch.reach(isWorking: snapshot.isWorking)
        snapshot.opening = snapshot.isWorking ? watch.opening : nil
        if !snapshot.reach.isFront { snapshot.frontAgentID = nil }
        if let moment = snapshot.moment, moment.until <= now || !snapshot.isWorking { snapshot.moment = nil }
    }

    private mutating func forgetDriver() {
        roster.removeAll()
        known = []
        hasBaseline = false
        // What the user has in front does not depend on the driver.
        watch.rest()
        snapshot.driver = .running
        snapshot.access = DriverAccess()
        snapshot.mode = nil
        snapshot.moment = nil
    }

    private mutating func noteNewAgents(at now: Uptime, date: Date) {
        let agents = roster.agents(at: now, grace: grace)
        for agent in agents where hasBaseline && !known.contains(agent.id) {
            tell(.started(name: agent.name), date: date)
        }
        known = Set(agents.map(\.id))
        hasBaseline = true
    }

    private mutating func note(_ changes: [ScreenChange], at now: Uptime, date: Date) {
        for change in changes {
            tell(.screen(change), date: date)
            snapshot.moment = Moment(change: change, until: now + Tuning.momentLength)
        }
    }

    private mutating func tell(_ event: StoryEntry.Event, date: Date) {
        if let last = snapshot.story.first, last.event == event,
           date.timeIntervalSince(last.date) < Tuning.storyRepeat { return }
        snapshot.story.insert(StoryEntry(id: nextStoryID, event: event, date: date), at: 0)
        snapshot.story = Array(snapshot.story.prefix(Tuning.storyLength))
        nextStoryID += 1
    }
}
