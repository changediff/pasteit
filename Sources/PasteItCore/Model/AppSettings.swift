import AppKit
import Combine

/// Where a chosen entry is delivered.
public enum PasteDestination: String, Codable, CaseIterable, Identifiable, Sendable {
    /// Simulate ⌘V into the application that was frontmost when the panel opened.
    case activeApp
    /// Only put the entry on the clipboard; the user pastes manually.
    case clipboard

    public var id: String { rawValue }
    public var localizationKey: String { "pasteDestination.\(rawValue)" }
}

/// How long unpinned entries stay in the history.
public enum HistoryRetention: String, Codable, CaseIterable, Identifiable, Sendable {
    case oneDay
    case oneWeek
    case oneMonth
    case threeMonths
    case oneYear
    case forever

    public var id: String { rawValue }
    public var localizationKey: String { "retention.\(rawValue)" }

    /// Entries copied before this moment are pruned; nil means never prune.
    public func cutoff(now: Date = .now) -> Date? {
        let days: Int?
        switch self {
        case .oneDay: days = 1
        case .oneWeek: days = 7
        case .oneMonth: days = 30
        case .threeMonths: days = 90
        case .oneYear: days = 365
        case .forever: days = nil
        }
        return days.map { now.addingTimeInterval(-Double($0) * 86_400) }
    }
}

/// Cap on the number of unpinned entries.
public enum HistoryLimit: Int, Codable, CaseIterable, Identifiable, Sendable {
    case _500 = 500
    case _1000 = 1000
    case _2000 = 2000
    case _5000 = 5000
    case unlimited = 0

    public var id: Int { rawValue }
    public var maxCount: Int? { rawValue == 0 ? nil : rawValue }
    public var localizationKey: String { rawValue == 0 ? "limit.unlimited" : "limit.\(rawValue)" }
}

/// Timed pause options offered in the menu bar menu (in minutes).
public enum PauseDuration: Int, CaseIterable, Identifiable, Sendable {
    case fiveMinutes = 5
    case fifteenMinutes = 15
    case thirtyMinutes = 30
    case oneHour = 60
    case untilResumed = 0

    public var id: Int { rawValue }
    public var localizationKey: String { "pause.\(rawValue)" }
    public var interval: TimeInterval? { rawValue == 0 ? nil : TimeInterval(rawValue) * 60 }
}

/// User preferences backed by `UserDefaults`. Every property is observable, so
/// SwiftUI views that read it refresh automatically.
public final class AppSettings: ObservableObject {
    private enum Key {
        static let launchAtLogin = "launchAtLogin"
        static let showInMenuBar = "showInMenuBar"
        static let soundEffects = "soundEffects"
        static let historyRetention = "historyRetention"
        static let historyLimit = "historyLimit"
        static let pasteDestination = "pasteDestination"
        static let alwaysPlainText = "alwaysPlainText"
        static let ignoredBundleIDs = "ignoredBundleIDs"
        static let skipConfidentialContent = "skipConfidentialContent"
        static let skipTransientContent = "skipTransientContent"
        static let skippedKinds = "skippedKinds"
        static let skipTextInSecureInput = "skipTextInSecureInput"
        static let stackModeEnabled = "stackModeEnabled"
        static let pausedUntil = "pausedUntil"
        static let showedFocusConflictHint = "showedFocusConflictHint"
        static let activateKeyCode = "activateShortcut.keyCode"
        static let activateModifiers = "activateShortcut.modifiers"
        static let quickPasteKeyCode = "quickPasteShortcut.keyCode"
        static let quickPasteModifiers = "quickPasteShortcut.modifiers"
        static let stackKeyCode = "stackShortcut.keyCode"
        static let stackModifiers = "stackShortcut.modifiers"
    }

    private let defaults: UserDefaults

    // MARK: General
    @Published public var launchAtLogin: Bool { didSet { defaults.set(launchAtLogin, forKey: Key.launchAtLogin) } }
    @Published public var showInMenuBar: Bool { didSet { defaults.set(showInMenuBar, forKey: Key.showInMenuBar) } }
    @Published public var soundEffects: Bool { didSet { defaults.set(soundEffects, forKey: Key.soundEffects) } }
    @Published public var historyRetention: HistoryRetention {
        didSet { defaults.set(historyRetention.rawValue, forKey: Key.historyRetention) }
    }
    @Published public var historyLimit: HistoryLimit { didSet { defaults.set(historyLimit.rawValue, forKey: Key.historyLimit) } }

    // MARK: Paste
    @Published public var pasteDestination: PasteDestination {
        didSet { defaults.set(pasteDestination.rawValue, forKey: Key.pasteDestination) }
    }
    @Published public var alwaysPlainText: Bool { didSet { defaults.set(alwaysPlainText, forKey: Key.alwaysPlainText) } }

    // MARK: Privacy
    @Published public var ignoredBundleIDs: [String] { didSet { defaults.set(ignoredBundleIDs, forKey: Key.ignoredBundleIDs) } }
    @Published public var skipConfidentialContent: Bool { didSet { defaults.set(skipConfidentialContent, forKey: Key.skipConfidentialContent) } }
    @Published public var skipTransientContent: Bool { didSet { defaults.set(skipTransientContent, forKey: Key.skipTransientContent) } }
    @Published public var skippedKinds: Set<ClipKind> {
        didSet { defaults.set(skippedKinds.map(\.rawValue).sorted(), forKey: Key.skippedKinds) }
    }
    @Published public var skipTextInSecureInput: Bool { didSet { defaults.set(skipTextInSecureInput, forKey: Key.skipTextInSecureInput) } }

    // MARK: Stack
    /// While on, every new copy is appended to the Paste Stack as well as to the history.
    @Published public var stackModeEnabled: Bool { didSet { defaults.set(stackModeEnabled, forKey: Key.stackModeEnabled) } }

    // MARK: Runtime state (persisted so a pause survives a relaunch)
    @Published public var pausedUntil: Date? {
        didSet {
            if let pausedUntil { defaults.set(pausedUntil.timeIntervalSince1970, forKey: Key.pausedUntil) }
            else { defaults.removeObject(forKey: Key.pausedUntil) }
        }
    }
    /// The one-off explanation of why another tool competes for the shortcut was shown.
    @Published public var showedFocusConflictHint: Bool { didSet { defaults.set(showedFocusConflictHint, forKey: Key.showedFocusConflictHint) } }

    // MARK: Shortcuts
    @Published public var activateShortcut: KeyboardShortcut { didSet { store(activateShortcut, keyCodeKey: Key.activateKeyCode, modifiersKey: Key.activateModifiers) } }
    @Published public var quickPasteShortcut: KeyboardShortcut { didSet { store(quickPasteShortcut, keyCodeKey: Key.quickPasteKeyCode, modifiersKey: Key.quickPasteModifiers) } }
    @Published public var stackShortcut: KeyboardShortcut { didSet { store(stackShortcut, keyCodeKey: Key.stackKeyCode, modifiersKey: Key.stackModifiers) } }

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults

        launchAtLogin = defaults.bool(forKey: Key.launchAtLogin)
        showInMenuBar = defaults.object(forKey: Key.showInMenuBar) as? Bool ?? true
        soundEffects = defaults.bool(forKey: Key.soundEffects)
        historyRetention = HistoryRetention(rawValue: defaults.string(forKey: Key.historyRetention) ?? "") ?? .oneYear
        historyLimit = defaults.object(forKey: Key.historyLimit) == nil
            ? ._2000
            : (HistoryLimit(rawValue: defaults.integer(forKey: Key.historyLimit)) ?? ._2000)
        pasteDestination = PasteDestination(rawValue: defaults.string(forKey: Key.pasteDestination) ?? "") ?? .activeApp
        alwaysPlainText = defaults.bool(forKey: Key.alwaysPlainText)
        ignoredBundleIDs = defaults.stringArray(forKey: Key.ignoredBundleIDs) ?? []
        skipConfidentialContent = defaults.object(forKey: Key.skipConfidentialContent) as? Bool ?? true
        skipTransientContent = defaults.object(forKey: Key.skipTransientContent) as? Bool ?? true
        skippedKinds = Set((defaults.stringArray(forKey: Key.skippedKinds) ?? []).compactMap(ClipKind.init(rawValue:)))
        skipTextInSecureInput = defaults.object(forKey: Key.skipTextInSecureInput) as? Bool ?? true
        stackModeEnabled = defaults.bool(forKey: Key.stackModeEnabled)
        pausedUntil = defaults.object(forKey: Key.pausedUntil).map { Date(timeIntervalSince1970: ($0 as? NSNumber)?.doubleValue ?? 0) }
        showedFocusConflictHint = defaults.bool(forKey: Key.showedFocusConflictHint)

        activateShortcut = Self.load(defaults, keyCodeKey: Key.activateKeyCode, modifiersKey: Key.activateModifiers)
            ?? .defaultActivate
        quickPasteShortcut = Self.load(defaults, keyCodeKey: Key.quickPasteKeyCode, modifiersKey: Key.quickPasteModifiers)
            ?? .defaultQuickPaste
        stackShortcut = Self.load(defaults, keyCodeKey: Key.stackKeyCode, modifiersKey: Key.stackModifiers)
            ?? .defaultStack
    }

    /// True while paused, whether manually or until a deadline. A manual pause is stored as `.distantFuture`.
    public var isPaused: Bool {
        guard let pausedUntil else { return false }
        return pausedUntil > .now
    }

    public func pause(for duration: PauseDuration) {
        pausedUntil = duration.interval.map { Date.now.addingTimeInterval($0) } ?? .distantFuture
    }

    public func resume() {
        pausedUntil = nil
    }

    /// Clears a timed pause once its deadline has passed. Returns true if a pause just ended.
    @discardableResult
    public func refreshPause(now: Date = .now) -> Bool {
        guard let deadline = pausedUntil, deadline < .distantFuture, deadline <= now else { return false }
        pausedUntil = nil
        return true
    }

    private func store(_ shortcut: KeyboardShortcut, keyCodeKey: String, modifiersKey: String) {
        defaults.set(Int(shortcut.keyCode), forKey: keyCodeKey)
        defaults.set(Int(shortcut.modifiers), forKey: modifiersKey)
    }

    private static func load(_ defaults: UserDefaults, keyCodeKey: String, modifiersKey: String) -> KeyboardShortcut? {
        guard defaults.object(forKey: keyCodeKey) != nil, defaults.object(forKey: modifiersKey) != nil else { return nil }
        return KeyboardShortcut(keyCode: UInt16(defaults.integer(forKey: keyCodeKey)), modifiers: UInt32(defaults.integer(forKey: modifiersKey)))
    }

    public var privacyPolicy: ClipboardPrivacyPolicy {
        ClipboardPrivacyPolicy(
            ignoredBundleIDs: Set(ignoredBundleIDs),
            skipConfidentialContent: skipConfidentialContent,
            skipTransientContent: skipTransientContent,
            skippedKinds: skippedKinds,
            skipTextInSecureInput: skipTextInSecureInput
        )
    }
}
