import Foundation
import Testing
@testable import PasteItCore

/// Direct paste is driven by two decisions: when ⌘V may be typed (`PasteSequence`) and
/// what to do about keyboard focus first (`FocusHandoff`). The keystroke itself cannot
/// be checked here — it goes wherever the system sends it — so these pin down that it
/// is never typed while pasteit's panel is still in the way or focus is elsewhere,
/// which is what made pasting silently do nothing.
@Suite final class PasteSequenceTests {
    // MARK: - PasteSequence

    @Test
    func handsOffFocusWhenEverythingIsReady() {
        #expect(step(released: true, frontmost: true, keysReleased: true, elapsed: 0) == .handOffFocus)
        #expect(step(released: true, frontmost: true, keysReleased: true, elapsed: PasteSequence.timeout + 1) == .handOffFocus)
    }

    @Test
    func waitsWhileThePanelIsStillUp() {
        #expect(step(released: false, frontmost: true, keysReleased: true, elapsed: 0) == .retry(after: PasteSequence.pollInterval))
    }

    @Test
    func waitsWhileTheTargetIsNotFrontmost() {
        #expect(step(released: true, frontmost: false, keysReleased: true, elapsed: 0.3) == .retry(after: PasteSequence.pollInterval))
    }

    /// ⌃⌘V is the quick-paste shortcut: V is still down the moment it fires, and ⌘V
    /// cannot be typed until it is released.
    @Test
    func waitsForTheKeysOfTheShortcutToBeReleased() {
        #expect(step(released: true, frontmost: true, keysReleased: false, elapsed: 0) == .retry(after: PasteSequence.pollInterval))
        #expect(step(released: true, frontmost: true, keysReleased: false, elapsed: PasteSequence.releaseWait - 0.01) == .retry(after: PasteSequence.pollInterval))
        #expect(step(released: true, frontmost: true, keysReleased: true, elapsed: PasteSequence.releaseWait - 0.01) == .handOffFocus)
    }

    /// Keys that never come up are the leftovers of another tool's simulated keystroke,
    /// not a finger; refusing to paste would be worse than a keystroke that is dropped.
    @Test
    func stopsWaitingForKeysThatStayDownForTooLong() {
        #expect(step(released: true, frontmost: true, keysReleased: false, elapsed: PasteSequence.releaseWait) == .handOffFocus)
    }

    @Test
    func givesUpWhenItNeverBecomesPossible() {
        #expect(step(released: false, frontmost: true, keysReleased: true, elapsed: PasteSequence.timeout) == .giveUp)
        #expect(step(released: true, frontmost: false, keysReleased: true, elapsed: PasteSequence.timeout) == .giveUp)
    }

    private func step(released: Bool, frontmost: Bool, keysReleased: Bool, elapsed: TimeInterval) -> PasteSequence.Step {
        PasteSequence.nextStep(
            panelHasReleasedFocus: released, targetIsFrontmost: frontmost, shortcutKeysAreReleased: keysReleased, elapsed: elapsed
        )
    }

    // MARK: - FocusHandoff

    @Test
    func doesNothingWhenTheTargetAlreadyHasFocus() {
        var handoff = FocusHandoff()
        #expect(handoff.nextAction(targetHasFocus: true, focusIsReadable: true, now: 0) == .done)
    }

    @Test
    func givesTheSystemAMomentBeforeSteppingIn() {
        var handoff = FocusHandoff()
        #expect(handoff.nextAction(targetHasFocus: false, focusIsReadable: true, now: 100) == .retry(after: FocusHandoff.settleDelay))
        // Focus came back by itself in the meantime.
        #expect(handoff.nextAction(targetHasFocus: true, focusIsReadable: true, now: 100.005) == .done)
    }

    @Test
    func stepsInWhenFocusStaysWithAnotherApplication() {
        var handoff = FocusHandoff()
        _ = handoff.nextAction(targetHasFocus: false, focusIsReadable: true, now: 0)
        #expect(handoff.nextAction(targetHasFocus: false, focusIsReadable: true, now: FocusHandoff.settleDelay) == .recover)
        // Nothing is decided until the system has settled after stepping in.
        #expect(handoff.nextAction(targetHasFocus: false, focusIsReadable: true, now: FocusHandoff.settleDelay + 0.01) == .retry(after: FocusHandoff.pollInterval))
        #expect(handoff.nextAction(targetHasFocus: true, focusIsReadable: true, now: FocusHandoff.settleDelay + FocusHandoff.recoverySettle) == .done)
    }

    @Test
    func stepsInAgainIfFocusIsStillElsewhereAfterSettling() {
        var handoff = FocusHandoff()
        let first = FocusHandoff.settleDelay
        _ = handoff.nextAction(targetHasFocus: false, focusIsReadable: true, now: 0)
        #expect(handoff.nextAction(targetHasFocus: false, focusIsReadable: true, now: first) == .recover)
        #expect(handoff.nextAction(targetHasFocus: false, focusIsReadable: true, now: first + FocusHandoff.recoverySettle) == .recover)
    }

    @Test
    func givesUpWhenFocusNeverReachesTheTarget() {
        var handoff = FocusHandoff()
        let first = FocusHandoff.settleDelay
        _ = handoff.nextAction(targetHasFocus: false, focusIsReadable: true, now: 0)
        _ = handoff.nextAction(targetHasFocus: false, focusIsReadable: true, now: first)
        #expect(handoff.nextAction(targetHasFocus: false, focusIsReadable: true, now: FocusHandoff.timeout) == .giveUp)
    }

    /// Some applications cannot say where keyboard focus is. Stepping in is all pasteit
    /// can do for them; refusing to go on would mean they never receive a paste.
    @Test
    func unreadableFocusIsSteppedInForOnceAndThenTakenAsFine() {
        var handoff = FocusHandoff()
        let first = FocusHandoff.settleDelay
        #expect(handoff.nextAction(targetHasFocus: false, focusIsReadable: false, now: 0) == .retry(after: first))
        #expect(handoff.nextAction(targetHasFocus: false, focusIsReadable: false, now: first) == .recover)
        #expect(handoff.nextAction(targetHasFocus: false, focusIsReadable: false, now: first + 0.01) == .retry(after: FocusHandoff.pollInterval))
        #expect(handoff.nextAction(targetHasFocus: false, focusIsReadable: false, now: first + FocusHandoff.recoverySettle) == .done)
    }

    @Test
    func clockStartsAtTheFirstCheckNotAtCreation() {
        var handoff = FocusHandoff()
        let muchLater: TimeInterval = 5_000
        #expect(handoff.nextAction(targetHasFocus: false, focusIsReadable: true, now: muchLater) == .retry(after: FocusHandoff.settleDelay))
        #expect(handoff.nextAction(targetHasFocus: false, focusIsReadable: true, now: muchLater + FocusHandoff.settleDelay) == .recover)
    }
}
