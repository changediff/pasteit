import AppKit
import Carbon.HIToolbox

/// The global shortcuts ClipDeck registers. Raw values double as Carbon hot key IDs.
public enum HotKeyAction: UInt32, CaseIterable, Identifiable, Sendable {
    case activatePanel
    case quickPaste
    case showStack

    public var id: UInt32 { rawValue }
    public var localizationKey: String {
        switch self {
        case .activatePanel: "hotkey.activatePanel"
        case .quickPaste: "hotkey.quickPaste"
        case .showStack: "hotkey.showStack"
        }
    }
}

public enum HotKeyError: Error, LocalizedError, Equatable {
    /// Another running application already owns the combination (Carbon `-9878`).
    case occupied
    case registrationFailed(OSStatus)

    public var errorDescription: String? {
        switch self {
        case .occupied:
            String(localized: "hotkey.error.occupied", bundle: .main)
        case .registrationFailed(let status):
            String(format: String(localized: "hotkey.error.failed", bundle: .main), status)
        }
    }
}

/// Registers system-wide shortcuts with Carbon `RegisterEventHotKey`, which works
/// without Accessibility permission.
///
/// Carbon delivers hot key events on the main thread, so every public method is
/// main-actor isolated; the class itself stays nonisolated because the C callback has
/// no isolation and needs to reach the dispatch table directly.
public final class HotKeyCenter {
    private static let signature: OSType = 0x434C_444B // 'CLDK'

    private struct Registration {
        let reference: EventHotKeyRef
        let shortcut: KeyboardShortcut
    }

    private var registrations: [HotKeyAction: Registration] = [:]
    private var handlers: [HotKeyAction: () -> Void] = [:]
    private var eventHandler: EventHandlerRef?

    /// The C callback has no context pointer, so route through the single active center.
    private static weak var active: HotKeyCenter?

    public init() {
        Self.active = self
        installHandler()
    }

    deinit {
        for registration in registrations.values {
            UnregisterEventHotKey(registration.reference)
        }
        if let eventHandler {
            RemoveEventHandler(eventHandler)
        }
    }

    private func installHandler() {
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let status = InstallEventHandler(
            GetEventDispatcherTarget(),
            { _, event, _ in
                guard let event else { return OSStatus(eventNotHandledErr) }
                var identifier = EventHotKeyID()
                let result = GetEventParameter(
                    event,
                    EventParamName(kEventParamDirectObject),
                    EventParamType(typeEventHotKeyID),
                    nil,
                    MemoryLayout<EventHotKeyID>.size,
                    nil,
                    &identifier
                )
                guard result == noErr else { return result }
                if let action = HotKeyAction(rawValue: identifier.id) {
                    HotKeyCenter.active?.dispatch(action)
                }
                return noErr
            },
            1,
            &spec,
            nil,
            &eventHandler
        )
        if status != noErr {
            eventHandler = nil
        }
    }

    private func dispatch(_ action: HotKeyAction) {
        handlers[action]?()
    }

    @MainActor public func registeredShortcut(for action: HotKeyAction) -> KeyboardShortcut? {
        // Written as `if let` on purpose: a single-expression `registrations[action]?.shortcut`
        // miscompiles in debug builds with this toolchain (returns garbage for absent keys).
        if let registration = registrations[action] {
            return registration.shortcut
        }
        return nil
    }

    /// Replaces any previous registration for `action`. On failure nothing stays registered
    /// for the action, so the caller can report the problem instead of silently keeping a stale one.
    @MainActor
    public func register(_ shortcut: KeyboardShortcut, for action: HotKeyAction, handler: @escaping () -> Void) throws {
        remove(action)
        handlers[action] = handler

        let identifier = EventHotKeyID(signature: Self.signature, id: action.rawValue)
        var reference: EventHotKeyRef?
        let status = RegisterEventHotKey(
            UInt32(shortcut.keyCode),
            shortcut.modifiers,
            identifier,
            GetEventDispatcherTarget(),
            0,
            &reference
        )
        guard status == noErr, let reference else {
            handlers[action] = nil
            if status == eventHotKeyExistsErr {
                throw HotKeyError.occupied
            }
            throw HotKeyError.registrationFailed(status)
        }
        registrations[action] = Registration(reference: reference, shortcut: shortcut)
    }

    @MainActor public func remove(_ action: HotKeyAction) {
        if let existing = registrations.removeValue(forKey: action) {
            UnregisterEventHotKey(existing.reference)
        }
        handlers[action] = nil
    }

    @MainActor public var registeredActions: [HotKeyAction] {
        Array(registrations.keys)
    }
}
