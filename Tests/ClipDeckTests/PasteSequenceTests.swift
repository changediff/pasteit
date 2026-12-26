import XCTest
@testable import ClipDeckCore

/// Direct paste is driven by two decisions: when ⌘V may be typed (`PasteSequence`) and
/// what to do about keyboard focus first (`FocusHandoff`). The keystroke itself cannot
/// be checked here — it goes wherever the system sends it — so these pin down that it
/// is never typed while ClipDeck's panel is still in the way or focus is elsewhere,
/// which is what made pasting silently do nothing.
final class PasteSequenceTests: XCTestCase {
    // MARK: - PasteSequence

    func testHandsOffFocusWhenEverythingIsReady() {
        XCTAssertEqual(step(released: true, frontmost: true, keysReleased: true, elapsed: 0), .handOffFocus)
        XCTAssertEqual(step(released: true, frontmost: true, keysReleased: true, elapsed: PasteSequence.timeout + 1), .handOffFocus)
    }

    func testWaitsWhileThePanelIsStillUp() {
        XCTAssertEqual(step(released: false, frontmost: true, keysReleased: true, elapsed: 0), .retry(after: PasteSequence.pollInterval))
    }

    func testWaitsWhileTheTargetIsNotFrontmost() {
        XCTAssertEqual(step(released: true, frontmost: false, keysReleased: true, elapsed: 0.3), .retry(after: PasteSequence.pollInterval))
    }

    /// ⌃⌘V is the quick-paste shortcut: V is still down the moment it fires, and ⌘V
    /// cannot be typed until it is released.
    func testWaitsForTheKeysOfTheShortcutToBeReleased() {
        XCTAssertEqual(step(released: true, frontmost: true, keysReleased: false, elapsed: 0), .retry(after: PasteSequence.pollInterval))
        XCTAssertEqual(
            step(released: true, frontmost: true, keysReleased: false, elapsed: PasteSequence.releaseWait - 0.01),
            .retry(after: PasteSequence.pollInterval)
        )
        XCTAssertEqual(step(released: true, frontmost: true, keysReleased: true, elapsed: PasteSequence.releaseWait - 0.01), .handOffFocus)
    }

    /// Keys that never come up are the leftovers of another tool's simulated keystroke,
    /// not a finger; refusing to paste would be worse than a keystroke that is dropped.
    func testStopsWaitingForKeysThatStayDownForTooLong() {
        XCTAssertEqual(step(released: true, frontmost: true, keysReleased: false, elapsed: PasteSequence.releaseWait), .handOffFocus)
    }

    func testGivesUpWhenItNeverBecomesPossible() {
        XCTAssertEqual(step(released: false, frontmost: true, keysReleased: true, elapsed: PasteSequence.timeout), .giveUp)
        XCTAssertEqual(step(released: true, frontmost: false, keysReleased: true, elapsed: PasteSequence.timeout), .giveUp)
    }

    private func step(released: Bool, frontmost: Bool, keysReleased: Bool, elapsed: TimeInterval) -> PasteSequence.Step {
        PasteSequence.nextStep(
            panelHasReleasedFocus: released, targetIsFrontmost: frontmost, shortcutKeysAreReleased: keysReleased, elapsed: elapsed
        )
    }

    // MARK: - FocusHandoff

    func testDoesNothingWhenTheTargetAlreadyHasFocus() {
        var handoff = FocusHandoff()
        XCTAssertEqual(handoff.nextAction(targetHasFocus: true, focusIsReadable: true, now: 0), .done)
    }

    func testGivesTheSystemAMomentBeforeSteppingIn() {
        var handoff = FocusHandoff()
        XCTAssertEqual(
            handoff.nextAction(targetHasFocus: false, focusIsReadable: true, now: 100),
            .retry(after: FocusHandoff.settleDelay)
        )
        // Focus came back by itself in the meantime.
        XCTAssertEqual(handoff.nextAction(targetHasFocus: true, focusIsReadable: true, now: 100.005), .done)
    }

    func testStepsInWhenFocusStaysWithAnotherApplication() {
        var handoff = FocusHandoff()
        _ = handoff.nextAction(targetHasFocus: false, focusIsReadable: true, now: 0)
        XCTAssertEqual(handoff.nextAction(targetHasFocus: false, focusIsReadable: true, now: FocusHandoff.settleDelay), .recover)
        // Nothing is decided until the system has settled after stepping in.
        XCTAssertEqual(
            handoff.nextAction(targetHasFocus: false, focusIsReadable: true, now: FocusHandoff.settleDelay + 0.01),
            .retry(after: FocusHandoff.pollInterval)
        )
        XCTAssertEqual(
            handoff.nextAction(targetHasFocus: true, focusIsReadable: true, now: FocusHandoff.settleDelay + FocusHandoff.recoverySettle),
            .done
        )
    }

    func testStepsInAgainIfFocusIsStillElsewhereAfterSettling() {
        var handoff = FocusHandoff()
        let first = FocusHandoff.settleDelay
        _ = handoff.nextAction(targetHasFocus: false, focusIsReadable: true, now: 0)
        XCTAssertEqual(handoff.nextAction(targetHasFocus: false, focusIsReadable: true, now: first), .recover)
        XCTAssertEqual(handoff.nextAction(targetHasFocus: false, focusIsReadable: true, now: first + FocusHandoff.recoverySettle), .recover)
    }

    func testGivesUpWhenFocusNeverReachesTheTarget() {
        var handoff = FocusHandoff()
        let first = FocusHandoff.settleDelay
        _ = handoff.nextAction(targetHasFocus: false, focusIsReadable: true, now: 0)
        _ = handoff.nextAction(targetHasFocus: false, focusIsReadable: true, now: first)
        XCTAssertEqual(handoff.nextAction(targetHasFocus: false, focusIsReadable: true, now: FocusHandoff.timeout), .giveUp)
    }

    /// Some applications cannot say where keyboard focus is. Stepping in is all ClipDeck
    /// can do for them; refusing to go on would mean they never receive a paste.
    func testUnreadableFocusIsSteppedInForOnceAndThenTakenAsFine() {
        var handoff = FocusHandoff()
        let first = FocusHandoff.settleDelay
        XCTAssertEqual(handoff.nextAction(targetHasFocus: false, focusIsReadable: false, now: 0), .retry(after: first))
        XCTAssertEqual(handoff.nextAction(targetHasFocus: false, focusIsReadable: false, now: first), .recover)
        XCTAssertEqual(
            handoff.nextAction(targetHasFocus: false, focusIsReadable: false, now: first + 0.01),
            .retry(after: FocusHandoff.pollInterval)
        )
        XCTAssertEqual(handoff.nextAction(targetHasFocus: false, focusIsReadable: false, now: first + FocusHandoff.recoverySettle), .done)
    }

    func testClockStartsAtTheFirstCheckNotAtCreation() {
        var handoff = FocusHandoff()
        let muchLater: TimeInterval = 5_000
        XCTAssertEqual(
            handoff.nextAction(targetHasFocus: false, focusIsReadable: true, now: muchLater),
            .retry(after: FocusHandoff.settleDelay)
        )
        XCTAssertEqual(handoff.nextAction(targetHasFocus: false, focusIsReadable: true, now: muchLater + FocusHandoff.settleDelay), .recover)
    }
}
