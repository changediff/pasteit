import AppKit
import XCTest
@testable import ClipDeckCore

/// Real Carbon registrations: proves that a free combination can be claimed, that one
/// owned by another registration is reported as `.occupied`, and that releasing it
/// makes it available again.
@MainActor
final class HotKeyCenterTests: XCTestCase {
    /// F19 with every modifier: nothing else on a Mac is likely to hold this.
    private let spare = KeyboardShortcut(
        keyCode: 80, modifiers: KeyboardShortcut.command | KeyboardShortcut.option | KeyboardShortcut.control | KeyboardShortcut.shift
    )

    func testRegisterDetectsConflictsAndReleases() throws {
        let first = HotKeyCenter()
        var fired = false
        try first.register(spare, for: .activatePanel) { fired = true }
        XCTAssertEqual(first.registeredShortcut(for: .activatePanel), spare)
        XCTAssertEqual(first.registeredActions, [.activatePanel])

        let second = HotKeyCenter()
        XCTAssertThrowsError(try second.register(spare, for: .quickPaste) {}) { error in
            XCTAssertEqual(error as? HotKeyError, .occupied)
        }
        XCTAssertNil(second.registeredShortcut(for: .quickPaste), "a failed registration leaves nothing behind")

        first.remove(.activatePanel)
        XCTAssertNil(first.registeredShortcut(for: .activatePanel))
        try second.register(spare, for: .quickPaste) {}
        XCTAssertEqual(second.registeredShortcut(for: .quickPaste), spare)
        second.remove(.quickPaste)

        XCTAssertFalse(fired, "registering never fires the handler by itself")
    }

    func testReRegisteringAnActionReplacesTheOldShortcut() throws {
        let other = KeyboardShortcut(keyCode: 81, modifiers: spare.modifiers)
        let center = HotKeyCenter()
        try center.register(spare, for: .showStack) {}
        try center.register(other, for: .showStack) {}
        XCTAssertEqual(center.registeredShortcut(for: .showStack), other)

        // The first combination was released by the re-registration, so another
        // process-like center can claim it.
        let otherCenter = HotKeyCenter()
        try otherCenter.register(spare, for: .showStack) {}
        otherCenter.remove(.showStack)
    }
}
