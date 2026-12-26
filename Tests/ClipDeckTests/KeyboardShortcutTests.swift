import AppKit
import XCTest
@testable import ClipDeckCore

final class KeyboardShortcutTests: XCTestCase {
    func testSymbols() {
        XCTAssertEqual(KeyboardShortcut.defaultActivate.symbol, "⇧⌘V")
        XCTAssertEqual(KeyboardShortcut.defaultQuickPaste.symbol, "⌃⌘V")
        XCTAssertEqual(KeyboardShortcut.defaultStack.symbol, "⌃⌥⌘V")
        XCTAssertEqual(KeyboardShortcut(keyCode: 49, modifiers: KeyboardShortcut.control | KeyboardShortcut.option).symbol, "⌃⌥␣")
    }

    func testModifierConversionIgnoresCapsLockAndFunction() {
        let shortcut = KeyboardShortcut(keyCode: VirtualKey.v, eventModifiers: [.command, .shift, .capsLock, .function])
        XCTAssertEqual(shortcut.modifiers, KeyboardShortcut.command | KeyboardShortcut.shift)
        XCTAssertEqual(shortcut.eventModifiers, [.command, .shift])
        XCTAssertEqual(KeyboardShortcut.carbonModifiers(from: [.control, .option, .numericPad]), KeyboardShortcut.control | KeyboardShortcut.option)
    }

    func testValidation() {
        XCTAssertEqual(KeyboardShortcut(keyCode: VirtualKey.c, modifiers: KeyboardShortcut.command).validate(), .needsMoreModifiers)
        XCTAssertEqual(KeyboardShortcut(keyCode: VirtualKey.c, modifiers: KeyboardShortcut.option).validate(), .needsCommandOrControl)
        XCTAssertEqual(KeyboardShortcut(keyCode: VirtualKey.c, modifiers: KeyboardShortcut.shift).validate(), .needsCommandOrControl)
        XCTAssertEqual(
            KeyboardShortcut.defaultActivate.validate(against: [.activatePanel: .defaultActivate]),
            .usedByClipDeck(.activatePanel)
        )
        XCTAssertNil(KeyboardShortcut.defaultActivate.validate(against: [.activatePanel: .defaultActivate], excluding: .activatePanel))
        XCTAssertNil(KeyboardShortcut(keyCode: VirtualKey.c, modifiers: KeyboardShortcut.control | KeyboardShortcut.option).validate())
    }

    func testDefaultsAreDistinctAndValid() {
        let shortcuts = [KeyboardShortcut.defaultActivate, .defaultQuickPaste, .defaultStack]
        XCTAssertEqual(Set(shortcuts).count, shortcuts.count)
        for shortcut in shortcuts {
            XCTAssertNil(shortcut.validate(against: [:]), "\(shortcut.symbol) should be acceptable")
        }
    }

    func testCodableRoundTrip() throws {
        let original = KeyboardShortcut(keyCode: 18, modifiers: KeyboardShortcut.command | KeyboardShortcut.option)
        let data = try JSONEncoder().encode(original)
        XCTAssertEqual(try JSONDecoder().decode(KeyboardShortcut.self, from: data), original)
    }

    func testSettingsPersistShortcutsAndPause() throws {
        let defaults = InMemoryDefaults()

        let settings = AppSettings(defaults: defaults)
        XCTAssertEqual(settings.activateShortcut, .defaultActivate)
        XCTAssertEqual(settings.historyRetention, .oneYear)
        XCTAssertEqual(settings.historyLimit, ._2000)
        XCTAssertTrue(settings.skipConfidentialContent)

        settings.activateShortcut = KeyboardShortcut.defaultStack
        settings.historyRetention = .forever
        settings.historyLimit = .unlimited
        settings.pause(for: .thirtyMinutes)

        let reloaded = AppSettings(defaults: defaults)
        XCTAssertEqual(reloaded.activateShortcut, .defaultStack)
        XCTAssertEqual(reloaded.historyRetention, .forever)
        XCTAssertEqual(reloaded.historyLimit, .unlimited)
        XCTAssertTrue(reloaded.isPaused)

        reloaded.pausedUntil = Date.now.addingTimeInterval(-1)
        XCTAssertTrue(reloaded.refreshPause(), "an expired timed pause clears itself")
        XCTAssertNil(reloaded.pausedUntil)
    }

    func testRetentionCutoffs() {
        let now = Date(timeIntervalSince1970: 100_000)
        XCTAssertEqual(HistoryRetention.oneDay.cutoff(now: now), now.addingTimeInterval(-86_400))
        XCTAssertNil(HistoryRetention.forever.cutoff(now: now))
        XCTAssertEqual(HistoryLimit._500.maxCount, 500)
        XCTAssertNil(HistoryLimit.unlimited.maxCount)
        XCTAssertEqual(PauseDuration.oneHour.interval, 3600)
        XCTAssertNil(PauseDuration.untilResumed.interval)
    }
}

/// A `UserDefaults` that never touches disk, so tests leave nothing in ~/Library/Preferences.
final class InMemoryDefaults: UserDefaults {
    private var storage: [String: Any] = [:]

    init() {
        super.init(suiteName: nil)!
    }

    override func object(forKey defaultName: String) -> Any? { storage[defaultName] }
    override func set(_ value: Any?, forKey defaultName: String) { storage[defaultName] = value }
    override func set(_ value: Bool, forKey defaultName: String) { storage[defaultName] = value }
    override func set(_ value: Int, forKey defaultName: String) { storage[defaultName] = value }
    override func removeObject(forKey defaultName: String) { storage[defaultName] = nil }
    override func string(forKey defaultName: String) -> String? { object(forKey: defaultName) as? String }
    override func stringArray(forKey defaultName: String) -> [String]? { object(forKey: defaultName) as? [String] }
    override func integer(forKey defaultName: String) -> Int { (object(forKey: defaultName) as? NSNumber)?.intValue ?? 0 }
    override func bool(forKey defaultName: String) -> Bool { (object(forKey: defaultName) as? NSNumber)?.boolValue ?? false }
}

final class PrivacyPolicyTests: XCTestCase {
    private let text = ClipDraft(kind: .text, text: "secret")

    func testOrdinaryCopyIsAllowed() {
        XCTAssertNil(ClipboardPrivacyPolicy().skipReason(for: text, pasteboardTypes: [.string], sourceBundleID: "com.apple.finder", isSecureInputActive: false))
    }

    func testConfidentialContent() {
        let reason = ClipboardPrivacyPolicy().skipReason(
            for: text, pasteboardTypes: [.string, ClipboardPrivacyPolicy.concealedType], sourceBundleID: nil, isSecureInputActive: false
        )
        XCTAssertEqual(reason, .confidential)
        XCTAssertNil(ClipboardPrivacyPolicy(skipConfidentialContent: false).skipReason(
            for: text, pasteboardTypes: [.string, ClipboardPrivacyPolicy.concealedType], sourceBundleID: nil, isSecureInputActive: false
        ))
    }

    func testTransientContent() {
        let reason = ClipboardPrivacyPolicy().skipReason(
            for: text, pasteboardTypes: [.string, .init("org.nspasteboard.AutoGeneratedType")], sourceBundleID: nil, isSecureInputActive: false
        )
        XCTAssertEqual(reason, .transient)
    }

    func testSecureInputOnlyBlocksText() {
        let policy = ClipboardPrivacyPolicy()
        XCTAssertEqual(policy.skipReason(for: text, pasteboardTypes: [.string], sourceBundleID: nil, isSecureInputActive: true), .secureInput)
        let image = ClipDraft(kind: .image, text: "", imageData: TestFixtures.png())
        XCTAssertNil(policy.skipReason(for: image, pasteboardTypes: [.png], sourceBundleID: nil, isSecureInputActive: true))
        XCTAssertNil(ClipboardPrivacyPolicy(skipTextInSecureInput: false).skipReason(for: text, pasteboardTypes: [.string], sourceBundleID: nil, isSecureInputActive: true))
    }

    func testIgnoredApplicationsAndKinds() {
        let policy = ClipboardPrivacyPolicy(ignoredBundleIDs: ["com.1password.7password"], skippedKinds: [.color])
        XCTAssertEqual(policy.skipReason(for: text, pasteboardTypes: [.string], sourceBundleID: "com.1password.7password", isSecureInputActive: false), .ignoredApp)
        let color = ClipDraft(kind: .color, text: "#FFFFFF", colorHex: "#FFFFFF")
        XCTAssertEqual(policy.skipReason(for: color, pasteboardTypes: [.color], sourceBundleID: nil, isSecureInputActive: false), .ignoredKind)
    }
}
