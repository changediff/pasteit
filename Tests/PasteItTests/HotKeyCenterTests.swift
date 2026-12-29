import AppKit
import Testing
@testable import PasteItCore

/// Real Carbon registrations: proves that a free combination can be claimed, that one
/// owned by another registration is reported as `.occupied`, and that releasing it
/// makes it available again.
@MainActor
@Suite final class HotKeyCenterTests {
    /// F19 with every modifier: nothing else on a Mac is likely to hold this.
    private let spare = KeyboardShortcut(
        keyCode: 80, modifiers: KeyboardShortcut.command | KeyboardShortcut.option | KeyboardShortcut.control | KeyboardShortcut.shift
    )

    @Test
    func registerDetectsConflictsAndReleases() throws {
        let first = HotKeyCenter()
        var fired = false
        try first.register(spare, for: .activatePanel) { fired = true }
        #expect(first.registeredShortcut(for: .activatePanel) == spare)
        #expect(first.registeredActions == [.activatePanel])

        let second = HotKeyCenter()
        #expect {
            try second.register(spare, for: .quickPaste) {}
        } throws: { error in
            error as? HotKeyError == .occupied
        }
        #expect(second.registeredShortcut(for: .quickPaste) == nil, "a failed registration leaves nothing behind")

        first.remove(.activatePanel)
        #expect(first.registeredShortcut(for: .activatePanel) == nil)
        try second.register(spare, for: .quickPaste) {}
        #expect(second.registeredShortcut(for: .quickPaste) == spare)
        second.remove(.quickPaste)

        #expect(!fired, "registering never fires the handler by itself")
    }

    @Test
    func reRegisteringAnActionReplacesTheOldShortcut() throws {
        let other = KeyboardShortcut(keyCode: 81, modifiers: spare.modifiers)
        let center = HotKeyCenter()
        try center.register(spare, for: .showStack) {}
        try center.register(other, for: .showStack) {}
        #expect(center.registeredShortcut(for: .showStack) == other)

        // The first combination was released by the re-registration, so another
        // process-like center can claim it.
        let otherCenter = HotKeyCenter()
        try otherCenter.register(spare, for: .showStack) {}
        otherCenter.remove(.showStack)
    }
}
