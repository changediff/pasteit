import AppKit

/// Carbon virtual key codes used by the default shortcuts. The values are the same
/// virtual key codes `NSEvent.keyCode` reports.
public enum VirtualKey {
    public static let a: UInt16 = 0
    public static let c: UInt16 = 8
    public static let f: UInt16 = 3
    public static let n: UInt16 = 14
    public static let o: UInt16 = 15
    public static let q: UInt16 = 12
    public static let comma: UInt16 = 43
    public static let v: UInt16 = 9
    public static let returnKey: UInt16 = 36
    public static let space: UInt16 = 49
    public static let backspace: UInt16 = 51
    public static let escape: UInt16 = 53
    public static let forwardDelete: UInt16 = 117
    public static let leftArrow: UInt16 = 123
    public static let rightArrow: UInt16 = 124
    public static let downArrow: UInt16 = 125
    public static let upArrow: UInt16 = 126
}

public enum ShortcutValidationError: Error, Equatable, Sendable {
    /// The shortcut has neither ⌘ nor ⌃.
    case needsCommandOrControl
    /// Single-modifier shortcuts like plain ⌘C would shadow standard app commands everywhere.
    case needsMoreModifiers
    /// Another ClipDeck shortcut already uses this combination.
    case usedByClipDeck(HotKeyAction)
}

/// A global keyboard shortcut, stored as a virtual key code plus Carbon modifier bits.
public struct KeyboardShortcut: Codable, Hashable, Sendable {
    public var keyCode: UInt16
    public var modifiers: UInt32

    // Carbon modifier bits from Events.h.
    public static let command: UInt32 = 0x0100
    public static let shift: UInt32 = 0x0200
    public static let option: UInt32 = 0x0800
    public static let control: UInt32 = 0x1000

    public static let defaultActivate = KeyboardShortcut(keyCode: VirtualKey.v, modifiers: command | shift)
    public static let defaultQuickPaste = KeyboardShortcut(keyCode: VirtualKey.v, modifiers: command | control)
    public static let defaultStack = KeyboardShortcut(keyCode: VirtualKey.v, modifiers: command | option | control)

    public init(keyCode: UInt16, modifiers: UInt32) {
        self.keyCode = keyCode
        self.modifiers = modifiers
    }

    public init(keyCode: UInt16, eventModifiers: NSEvent.ModifierFlags) {
        self.keyCode = keyCode
        self.modifiers = Self.carbonModifiers(from: eventModifiers)
    }

    public static func carbonModifiers(from flags: NSEvent.ModifierFlags) -> UInt32 {
        let relevant = flags.intersection(.deviceIndependentFlagsMask)
        var result: UInt32 = 0
        if relevant.contains(.command) { result |= command }
        if relevant.contains(.shift) { result |= shift }
        if relevant.contains(.option) { result |= option }
        if relevant.contains(.control) { result |= control }
        return result
    }

    public var eventModifiers: NSEvent.ModifierFlags {
        var flags: NSEvent.ModifierFlags = []
        if modifiers & Self.command != 0 { flags.insert(.command) }
        if modifiers & Self.shift != 0 { flags.insert(.shift) }
        if modifiers & Self.option != 0 { flags.insert(.option) }
        if modifiers & Self.control != 0 { flags.insert(.control) }
        return flags
    }

    public var usesCommand: Bool { modifiers & Self.command != 0 }
    public var usesControl: Bool { modifiers & Self.control != 0 }

    /// Checks the combination against ClipDeck's rules; `excluding` is the action being edited,
    /// so re-saving an unchanged shortcut is not reported as a conflict with itself.
    public func validate(against others: [HotKeyAction: KeyboardShortcut] = [:], excluding action: HotKeyAction? = nil) -> ShortcutValidationError? {
        let modifierCount = [Self.command, Self.shift, Self.option, Self.control].filter { modifiers & $0 != 0 }.count
        guard usesCommand || usesControl else { return .needsCommandOrControl }
        guard modifierCount >= 2 else { return .needsMoreModifiers }
        for (other, shortcut) in others where other != action && shortcut == self {
            return .usedByClipDeck(other)
        }
        return nil
    }

    /// Glyph form such as "⇧⌘V".
    public var symbol: String {
        var result = ""
        if usesControl { result += "⌃" }
        if modifiers & Self.option != 0 { result += "⌥" }
        if modifiers & Self.shift != 0 { result += "⇧" }
        if usesCommand { result += "⌘" }
        return result + Self.label(for: keyCode)
    }

    private static let labels: [UInt16: String] = [
        0: "A", 1: "S", 2: "D", 3: "F", 4: "H", 5: "G", 6: "Z", 7: "X", 8: "C", 9: "V", 10: "§", 11: "B",
        12: "Q", 13: "W", 14: "E", 15: "R", 16: "Y", 17: "T", 18: "1", 19: "2", 20: "3", 21: "4",
        22: "6", 23: "5", 24: "=", 25: "9", 26: "7", 27: "-", 28: "8", 29: "0", 30: "]", 31: "O",
        32: "U", 33: "[", 34: "I", 35: "P", 36: "↩", 37: "L", 38: "J", 39: "'", 40: "K", 41: ";",
        42: "\\", 43: ",", 44: "/", 45: "N", 46: "M", 47: ".", 48: "⇥", 49: "␣", 50: "`",
        51: "⌫", 53: "⎋", 96: "F5", 97: "F6", 98: "F7", 99: "F3", 100: "F8", 101: "F9", 103: "F11",
        105: "F13", 106: "F16", 107: "F14", 109: "F10", 111: "F12", 113: "F15", 115: "↖", 119: "↘",
        123: "←", 124: "→", 125: "↓", 126: "↑",
    ]

    static func label(for keyCode: UInt16) -> String {
        labels[keyCode] ?? "Key\(keyCode)"
    }
}
