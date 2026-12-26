import Foundation

/// Decides when a simulated paste may move on to typing ⌘V.
public enum PasteSequence {
    /// How often the conditions are rechecked while waiting.
    public static let pollInterval: TimeInterval = 0.01
    /// How long the paste waits for the keys that triggered it to be released.
    public static let releaseWait: TimeInterval = 0.5
    /// How long the paste gets to become possible before it is abandoned.
    public static let timeout: TimeInterval = 1.5
    /// Asks a target that is not frontmost to activate at most this often.
    public static let activationInterval: TimeInterval = 0.2

    public enum Step: Equatable, Sendable {
        /// Keyboard focus may be handed to the target now; see `FocusHandoff`.
        case handOffFocus
        /// Not yet; check again after this many seconds.
        case retry(after: TimeInterval)
        /// It did not become possible. Nothing is sent, so the entry is not typed into an
        /// unexpected application; it stays on the clipboard.
        case giveUp
    }

    /// Decides what to do `elapsed` seconds into a paste.
    ///
    /// - Parameters:
    ///   - panelHasReleasedFocus: ClipDeck's panel is off screen and no longer key.
    ///   - targetIsFrontmost: The application that should receive the entry is frontmost.
    ///   - shortcutKeysAreReleased: The keys that can trigger a paste — its own key, and
    ///     every modifier except ⌘ — are no longer held down.
    public static func nextStep(
        panelHasReleasedFocus: Bool, targetIsFrontmost: Bool, shortcutKeysAreReleased: Bool, elapsed: TimeInterval
    ) -> Step {
        // ⌘V cannot be typed while V is down: the system drops the key down of a key that
        // is already down. Keys that stay down for longer than anyone holds a shortcut are
        // not really down — the leftovers of another tool's simulated keystroke look the
        // same — so after `releaseWait` the paste goes ahead regardless.
        if !shortcutKeysAreReleased, elapsed < releaseWait {
            return .retry(after: pollInterval)
        }
        guard panelHasReleasedFocus, targetIsFrontmost else {
            return elapsed < timeout ? .retry(after: pollInterval) : .giveUp
        }
        return .handOffFocus
    }
}

/// Hands keyboard focus back to the application ClipDeck's panel opened over.
///
/// The panel takes keyboard focus without activating ClipDeck. When it leaves the
/// screen, the system normally hands focus straight back to the application underneath.
/// It does not when something else took keyboard focus in between and never gave it
/// back — a second clipboard manager that reacts to the same shortcut leaves exactly
/// that behind — and keys then vanish into that other process instead.
public struct FocusHandoff {
    /// How long the system gets to hand keyboard focus back before ClipDeck steps in.
    public static let settleDelay: TimeInterval = 0.02
    /// How often focus is rechecked while waiting.
    public static let pollInterval: TimeInterval = 0.01
    /// How long the hand-off gets to succeed.
    public static let timeout: TimeInterval = 0.5
    /// How long the system gets after ClipDeck stepped in before anything else is decided.
    public static let recoverySettle: TimeInterval = 0.15

    public enum Action: Equatable, Sendable {
        /// The target has keyboard focus; nothing is left to do.
        case done
        /// Keyboard focus did not come back by itself. Take the front briefly and hand
        /// it to the target, so that the system restores the target's focus for real.
        case recover
        /// Check again after this many seconds.
        case retry(after: TimeInterval)
        /// It did not work; stop trying.
        case giveUp
    }

    private var startedAt: TimeInterval?
    private var lastRecovery: TimeInterval?

    public init() {}

    /// Decides what to do about keyboard focus.
    ///
    /// - Parameters:
    ///   - targetHasFocus: The accessibility API says the target has keyboard focus.
    ///     Meaningful only when `focusIsReadable` is true.
    ///   - focusIsReadable: The accessibility API could tell which application has
    ///     keyboard focus.
    ///   - now: A monotonic clock, in seconds.
    public mutating func nextAction(targetHasFocus: Bool, focusIsReadable: Bool, now: TimeInterval) -> Action {
        if targetHasFocus { return .done }
        guard let startedAt else {
            self.startedAt = now
            return .retry(after: Self.settleDelay)
        }
        let elapsed = now - startedAt
        guard elapsed < Self.timeout else { return .giveUp }
        if let lastRecovery, now - lastRecovery < Self.recoverySettle {
            return .retry(after: Self.pollInterval)
        }
        // Stepping in is all ClipDeck can do, so when focus still cannot be read after
        // it, going on is better than refusing every paste.
        if lastRecovery != nil, !focusIsReadable { return .done }
        lastRecovery = now
        return .recover
    }
}
