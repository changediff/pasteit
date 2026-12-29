import AppKit
import Testing
@testable import PasteItCore

@Suite final class KeyboardShortcutTests {
    @Test
    func symbols() {
        #expect(KeyboardShortcut.defaultActivate.symbol == "⇧⌘V")
        #expect(KeyboardShortcut.defaultQuickPaste.symbol == "⌃⌘V")
        #expect(KeyboardShortcut.defaultStack.symbol == "⌃⌥⌘V")
        #expect(KeyboardShortcut(keyCode: 49, modifiers: KeyboardShortcut.control | KeyboardShortcut.option).symbol == "⌃⌥␣")
    }

    @Test
    func modifierConversionIgnoresCapsLockAndFunction() {
        let shortcut = KeyboardShortcut(keyCode: VirtualKey.v, eventModifiers: [.command, .shift, .capsLock, .function])
        #expect(shortcut.modifiers == (KeyboardShortcut.command | KeyboardShortcut.shift))
        #expect(shortcut.eventModifiers == [.command, .shift])
        #expect(KeyboardShortcut.carbonModifiers(from: [.control, .option, .numericPad]) == (KeyboardShortcut.control | KeyboardShortcut.option))
    }

    @Test
    func validation() {
        #expect(KeyboardShortcut(keyCode: VirtualKey.c, modifiers: KeyboardShortcut.command).validate() == .needsMoreModifiers)
        #expect(KeyboardShortcut(keyCode: VirtualKey.c, modifiers: KeyboardShortcut.option).validate() == .needsCommandOrControl)
        #expect(KeyboardShortcut(keyCode: VirtualKey.c, modifiers: KeyboardShortcut.shift).validate() == .needsCommandOrControl)
        #expect(KeyboardShortcut.defaultActivate.validate(against: [.activatePanel: .defaultActivate]) == .usedByPasteIt(.activatePanel))
        #expect(KeyboardShortcut.defaultActivate.validate(against: [.activatePanel: .defaultActivate], excluding: .activatePanel) == nil)
        #expect(KeyboardShortcut(keyCode: VirtualKey.c, modifiers: KeyboardShortcut.control | KeyboardShortcut.option).validate() == nil)
    }

    @Test
    func defaultsAreDistinctAndValid() {
        let shortcuts = [KeyboardShortcut.defaultActivate, .defaultQuickPaste, .defaultStack]
        #expect(Set(shortcuts).count == shortcuts.count)
        for shortcut in shortcuts {
            #expect(shortcut.validate(against: [:]) == nil, Comment(rawValue: "\(shortcut.symbol) should be acceptable"))
        }
    }

    @Test
    func codableRoundTrip() throws {
        let original = KeyboardShortcut(keyCode: 18, modifiers: KeyboardShortcut.command | KeyboardShortcut.option)
        let data = try JSONEncoder().encode(original)
        #expect(try JSONDecoder().decode(KeyboardShortcut.self, from: data) == original)
    }

    @Test
    func settingsPersistShortcutsAndPause() throws {
        let defaults = InMemoryDefaults()

        let settings = AppSettings(defaults: defaults)
        #expect(settings.activateShortcut == .defaultActivate)
        #expect(settings.historyRetention == .oneYear)
        #expect(settings.historyLimit == ._2000)
        #expect(settings.skipConfidentialContent)

        settings.activateShortcut = KeyboardShortcut.defaultStack
        settings.historyRetention = .forever
        settings.historyLimit = .unlimited
        settings.pause(for: .thirtyMinutes)

        let reloaded = AppSettings(defaults: defaults)
        #expect(reloaded.activateShortcut == .defaultStack)
        #expect(reloaded.historyRetention == .forever)
        #expect(reloaded.historyLimit == .unlimited)
        #expect(reloaded.isPaused)

        reloaded.pausedUntil = Date.now.addingTimeInterval(-1)
        #expect(reloaded.refreshPause(), "an expired timed pause clears itself")
        #expect(reloaded.pausedUntil == nil)
    }

    @Test
    func retentionCutoffs() {
        let now = Date(timeIntervalSince1970: 100_000)
        #expect(HistoryRetention.oneDay.cutoff(now: now) == now.addingTimeInterval(-86_400))
        #expect(HistoryRetention.forever.cutoff(now: now) == nil)
        #expect(HistoryLimit._500.maxCount == 500)
        #expect(HistoryLimit.unlimited.maxCount == nil)
        #expect(PauseDuration.oneHour.interval == 3600)
        #expect(PauseDuration.untilResumed.interval == nil)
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

@Suite final class PrivacyPolicyTests {
    private let text = ClipDraft(kind: .text, text: "secret")

    @Test
    func ordinaryCopyIsAllowed() {
        #expect(ClipboardPrivacyPolicy().skipReason(for: text, pasteboardTypes: [.string], sourceBundleID: "com.apple.finder", isSecureInputActive: false) == nil)
    }

    @Test
    func confidentialContent() {
        let reason = ClipboardPrivacyPolicy().skipReason(
            for: text, pasteboardTypes: [.string, ClipboardPrivacyPolicy.concealedType], sourceBundleID: nil, isSecureInputActive: false
        )
        #expect(reason == .confidential)
        #expect(ClipboardPrivacyPolicy(skipConfidentialContent: false).skipReason(
            for: text, pasteboardTypes: [.string, ClipboardPrivacyPolicy.concealedType], sourceBundleID: nil, isSecureInputActive: false
        ) == nil)
    }

    @Test
    func transientContent() {
        let reason = ClipboardPrivacyPolicy().skipReason(
            for: text, pasteboardTypes: [.string, .init("org.nspasteboard.AutoGeneratedType")], sourceBundleID: nil, isSecureInputActive: false
        )
        #expect(reason == .transient)
    }

    @Test
    func secureInputOnlyBlocksText() {
        let policy = ClipboardPrivacyPolicy()
        #expect(policy.skipReason(for: text, pasteboardTypes: [.string], sourceBundleID: nil, isSecureInputActive: true) == .secureInput)
        let image = ClipDraft(kind: .image, text: "", imageData: TestFixtures.png())
        #expect(policy.skipReason(for: image, pasteboardTypes: [.png], sourceBundleID: nil, isSecureInputActive: true) == nil)
        #expect(ClipboardPrivacyPolicy(skipTextInSecureInput: false).skipReason(for: text, pasteboardTypes: [.string], sourceBundleID: nil, isSecureInputActive: true) == nil)
    }

    @Test
    func ignoredApplicationsAndKinds() {
        let policy = ClipboardPrivacyPolicy(ignoredBundleIDs: ["com.1password.7password"], skippedKinds: [.color])
        #expect(policy.skipReason(for: text, pasteboardTypes: [.string], sourceBundleID: "com.1password.7password", isSecureInputActive: false) == .ignoredApp)
        let color = ClipDraft(kind: .color, text: "#FFFFFF", colorHex: "#FFFFFF")
        #expect(policy.skipReason(for: color, pasteboardTypes: [.color], sourceBundleID: nil, isSecureInputActive: false) == .ignoredKind)
    }
}
