import Foundation
import Testing
@testable import Cuadriver

private let editor = AppRef(pid: 1, name: "Editor")
private let safari = AppRef(pid: 2, name: "Safari")
private let calculator = AppRef(pid: 3, name: "Calculator")
private let clicking = Hands(pointing: 0.1, typing: 60)
private let typing = Hands(pointing: 60, typing: 0.1)

@Suite struct ScreenWatchTests {
    private func watch() -> ScreenWatch {
        var watch = ScreenWatch()
        _ = watch.see(ScreenReading(front: editor), at: 100)
        return watch
    }

    private func settle(_ watch: inout ScreenWatch, at now: Uptime, acted: Bool = true) -> [ScreenChange] {
        watch.settle(at: now) { _ in acted }
    }

    @Test func anAppThatOpensBehindIsSaidToOpenBehind() {
        var watch = watch()
        watch.appIsOpening(calculator, hands: .still, at: 110)
        watch.appOpened(calculator, hands: .still, at: 110.2)
        #expect(watch.opening == calculator)
        #expect(settle(&watch, at: 110.5).isEmpty)
        #expect(settle(&watch, at: 111.3) == [ScreenChange(.openedBehind, calculator)])
        #expect(watch.reach(isWorking: true) == .behind(calculator))
        #expect(watch.opening == nil)
    }

    @Test func oneThatOpensAndTakesTheFrontIsOneEventNotTwo() {
        var watch = watch()
        watch.appIsOpening(safari, hands: .still, at: 110)
        watch.appOpened(safari, hands: .still, at: 110.2)
        watch.appCameForward(safari, hands: .still, at: 110.4)
        #expect(settle(&watch, at: 111.3) == [ScreenChange(.openedInFront, safari)])
        #expect(settle(&watch, at: 113).isEmpty)
        #expect(watch.reach(isWorking: true) == .front(safari))
    }

    @Test func openedBehindThenBroughtForwardIsTwoEvents() {
        var watch = watch()
        watch.appOpened(calculator, hands: .still, at: 110)
        #expect(settle(&watch, at: 111.1) == [ScreenChange(.openedBehind, calculator)])
        watch.appCameForward(calculator, hands: .still, at: 114.3)
        #expect(settle(&watch, at: 115.2) == [ScreenChange(.cameForward, calculator)])
    }

    @Test func aClickMeansAPersonDidIt() {
        var watch = watch()
        watch.appCameForward(safari, hands: clicking, at: 110)
        #expect(settle(&watch, at: 112).isEmpty)
        #expect(watch.reach(isWorking: true) == .unknown)
    }

    @Test func aSlowAppOpenedFromTheDockIsStillAPersonsDoing() {
        var watch = watch()
        watch.appIsOpening(safari, hands: clicking, at: 110)
        watch.appOpened(safari, hands: Hands(pointing: 4, typing: 60), at: 114)
        watch.appCameForward(safari, hands: Hands(pointing: 4.1, typing: 60), at: 114.1)
        #expect(settle(&watch, at: 117).isEmpty)
    }

    @Test func nothingIsBlamedOnAgentsThatDidNothing() {
        var watch = watch()
        watch.appCameForward(safari, hands: .still, at: 110)
        #expect(settle(&watch, at: 112, acted: false).isEmpty)
        #expect(watch.reach(isWorking: true) == .unknown)
    }

    @Test func aBounceIsNotNews() {
        var watch = watch()
        watch.appCameForward(safari, hands: .still, at: 110)
        watch.appCameForward(editor, hands: .still, at: 110.2)
        #expect(settle(&watch, at: 113).isEmpty)
    }

    @Test func aBorrowedFrontIsAGlimpseAndNothingElse() {
        var watch = watch()
        watch.appCameForward(safari, hands: .still, at: 110)
        watch.appCameForward(editor, hands: .still, at: 110.6)
        #expect(settle(&watch, at: 110.9) == [ScreenChange(.glimpsed, safari)])
        #expect(settle(&watch, at: 113).isEmpty)
        #expect(watch.reach(isWorking: true) == .behind(safari))
    }

    @Test func givingTheFrontBackIsReported() {
        var watch = watch()
        watch.appCameForward(safari, hands: .still, at: 110)
        #expect(settle(&watch, at: 110.9) == [ScreenChange(.cameForward, safari)])
        watch.appCameForward(editor, hands: .still, at: 115)
        #expect(settle(&watch, at: 115.9) == [ScreenChange(.wentBack, safari)])
        #expect(watch.reach(isWorking: true) == .behind(safari))
    }

    @Test func switchingAwayYourselfOnlyMovesTheReach() {
        var watch = watch()
        watch.appCameForward(safari, hands: .still, at: 110)
        _ = settle(&watch, at: 110.9)
        watch.appCameForward(editor, hands: clicking, at: 115)
        #expect(watch.reach(isWorking: true) == .behind(safari))
        #expect(settle(&watch, at: 117).isEmpty)
    }

    @Test func whileYouTypeASecondSignIsNeeded() {
        var alone = watch()
        alone.appCameForward(safari, hands: typing, at: 110)
        #expect(settle(&alone, at: 112).isEmpty)

        var pointed = watch()
        pointed.appCameForward(safari, hands: typing, at: 110)
        _ = pointed.see(ScreenReading(front: safari, underPointers: [safari]), at: 111.35)
        #expect(settle(&pointed, at: 111.6) == [ScreenChange(.cameForward, safari)])
    }

    @Test func thePointerSaysWhichAppTheAgentIsIn() {
        var watch = watch()
        #expect(watch.see(ScreenReading(front: editor, underPointers: [calculator]), at: 110)
            == [ScreenChange(.movedTo, calculator)])
        #expect(watch.see(ScreenReading(front: editor, underPointers: [calculator]), at: 111).isEmpty)
        #expect(watch.see(ScreenReading(front: editor, underPointers: [editor]), at: 112)
            == [ScreenChange(.joinedYou, editor)])
        // It fades after a while; the agent did not leave.
        #expect(watch.see(ScreenReading(front: editor), at: 130).isEmpty)
        #expect(watch.reach(isWorking: true) == .front(editor))
    }

    @Test func thePointerIsNotTrustedRightAfterASwitch() {
        var watch = watch()
        _ = watch.see(ScreenReading(front: editor, underPointers: [calculator]), at: 110)
        watch.appCameForward(safari, hands: clicking, at: 120)
        #expect(watch.see(ScreenReading(front: safari, underPointers: [safari]), at: 120.5).isEmpty)
        #expect(watch.reach(isWorking: true) == .behind(calculator))
    }

    @Test func twoPointersDoNotFlicker() {
        var watch = watch()
        _ = watch.see(ScreenReading(front: editor, underPointers: [calculator, safari]), at: 110)
        #expect(watch.see(ScreenReading(front: editor, underPointers: [safari, calculator]), at: 111).isEmpty)
    }

    @Test(arguments: [true, false]) func anAppThatQuitsHandsOnTheFront(isAnnouncedFirst: Bool) {
        var watch = watch()
        watch.appCameForward(safari, hands: .still, at: 110)
        _ = settle(&watch, at: 111)
        if isAnnouncedFirst {
            watch.appQuit(safari.pid, at: 120)
            watch.appCameForward(calculator, hands: .still, at: 120.02)
        } else {
            watch.appCameForward(calculator, hands: .still, at: 120)
            watch.appQuit(safari.pid, at: 120.02)
        }
        #expect(settle(&watch, at: 122).isEmpty)
    }

    @Test func aSwitchMacOSNeverAnnouncedIsNoticedByThePoll() {
        var watch = watch()
        _ = watch.see(ScreenReading(front: safari), at: 110)
        #expect(settle(&watch, at: 111) == [ScreenChange(.cameForward, safari)])
    }

    @Test func aBounceOfTheAgentsAppIsNotReportedAsGoingBack() {
        var watch = watch()
        _ = watch.see(ScreenReading(front: editor, underPointers: [safari]), at: 105)
        watch.appCameForward(safari, hands: .still, at: 110)
        watch.appCameForward(editor, hands: .still, at: 110.25)
        #expect(settle(&watch, at: 110.9).isEmpty)
        #expect(settle(&watch, at: 113).isEmpty)
        #expect(watch.reach(isWorking: true) == .behind(safari))
    }

    @Test(arguments: [true, false]) func anAppThatFlashesWhileLaunchingStillOpenedBehind(isToldLate: Bool) {
        var watch = watch()
        watch.appIsOpening(calculator, hands: .still, at: 110)
        if !isToldLate { watch.appOpened(calculator, hands: .still, at: 110.1) }
        watch.appCameForward(calculator, hands: .still, at: 110.2)
        watch.appCameForward(editor, hands: .still, at: 110.45)
        #expect(settle(&watch, at: 111.2) == [ScreenChange(.openedBehind, calculator)])
        if isToldLate { watch.appOpened(calculator, hands: .still, at: 111.3) }
        #expect(settle(&watch, at: 114).isEmpty)
        #expect(watch.reach(isWorking: true) == .behind(calculator))
    }

    @Test func aLauncherIsAPersonAndPlainTypingIsNot() {
        for (hotkey, isNews) in [(1.8, false), (20.0, true)] {
            var watch = watch()
            _ = watch.see(ScreenReading(front: editor, underPointers: [safari]), at: 105)
            watch.appCameForward(safari, hands: Hands(pointing: hotkey, typing: 0.1), at: 110)
            #expect(settle(&watch, at: 112) == (isNews ? [ScreenChange(.cameForward, safari)] : []))
            #expect(watch.reach(isWorking: true) == .front(safari))
        }
    }

    @Test func windowsUnderThePointers() {
        #expect(WindowStack.owners(under: 9, in: [5, 9, 3, 1]) == [3])
        #expect(WindowStack.owners(under: 9, in: [9, 9, 3, 9, 1]) == [3, 1])
        #expect(WindowStack.owners(under: 9, in: [5, 3, 9]) == [])
        #expect(WindowStack.owners(under: 9, in: [5, 3]) == [])
    }
}
