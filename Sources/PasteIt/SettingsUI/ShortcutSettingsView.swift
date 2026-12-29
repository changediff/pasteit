import AppKit
import PasteItCore
import SwiftUI

/// SwiftUI declares its own `KeyboardShortcut`; always mean ours here.
typealias KeyCombo = PasteItCore.KeyboardShortcut

@MainActor
struct ShortcutSettingsTab: View {
    @EnvironmentObject private var controller: AppController
    @EnvironmentObject private var settings: AppSettings

    var body: some View {
        Form {
            Section {
                ForEach(HotKeyAction.allCases) { action in
                    row(for: action)
                }
            } footer: {
                Text("settings.shortcuts.hint")
            }
            Section {
                Button("settings.resetShortcuts") { controller.resetShortcuts() }
            }
        }
        .formStyle(.grouped)
    }

    private func row(for action: HotKeyAction) -> some View {
        ShortcutRow(
            action: action,
            shortcut: shortcut(for: action),
            issue: controller.hotKeyIssues[action],
            validate: validate
        ) { recorded in controller.applyShortcut(recorded, for: action) }
    }

    private func shortcut(for action: HotKeyAction) -> KeyCombo {
        switch action {
        case .activatePanel: settings.activateShortcut
        case .quickPaste: settings.quickPasteShortcut
        case .showStack: settings.stackShortcut
        }
    }

    /// Returns a localized reason to reject `candidate`, or nil to accept it.
    private func validate(_ candidate: KeyCombo, for action: HotKeyAction) -> String? {
        let others = Dictionary(uniqueKeysWithValues: HotKeyAction.allCases.map { ($0, shortcut(for: $0)) })
        guard let error = candidate.validate(against: others, excluding: action) else { return nil }
        return switch error {
        case .needsCommandOrControl: L("shortcut.error.needsCommandOrControl")
        case .needsMoreModifiers: L("shortcut.error.needsMoreModifiers")
        case .usedByPasteIt(let other): LF("shortcut.error.usedByPasteIt", L(other.localizationKey))
        }
    }
}

private struct ShortcutRow: View {
    let action: HotKeyAction
    let shortcut: KeyCombo
    let issue: String?
    let validate: (KeyCombo, HotKeyAction) -> String?
    let onRecord: (KeyCombo) -> Void

    @State private var rejection: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(LocalizedStringKey(action.localizationKey))
                Spacer()
                ShortcutRecorder(shortcut: shortcut) { recorded in
                    if let reason = validate(recorded, action) {
                        rejection = reason
                    } else {
                        rejection = nil
                        onRecord(recorded)
                    }
                }
            }
            if let rejection {
                Text(rejection).font(.caption).foregroundStyle(.orange)
            } else if let issue {
                Text(issue).font(.caption).foregroundStyle(.red)
            }
        }
    }
}

fileprivate struct ShortcutRecorder: NSViewRepresentable {
    fileprivate let shortcut: KeyCombo
    fileprivate let onRecord: (KeyCombo) -> Void

    fileprivate func makeNSView(context: Context) -> ShortcutRecorderControl {
        let control = ShortcutRecorderControl()
        control.onRecord = onRecord
        control.shortcut = shortcut
        return control
    }

    fileprivate func updateNSView(_ control: ShortcutRecorderControl, context: Context) {
        control.shortcut = shortcut
    }

    /// Keeps the capsule compact instead of letting the form row stretch it.
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: ShortcutRecorderControl, context: Context) -> CGSize? {
        CGSize(width: 110, height: 24)
    }
}

/// A small clickable key-capsule. Click to arm it, then press the new combination.
@MainActor
final class ShortcutRecorderControl: NSView {
    var shortcut: KeyCombo? {
        didSet { refresh() }
    }
    var onRecord: ((KeyCombo) -> Void)?

    private let label = NSTextField(labelWithString: "")
    private var isRecording = false {
        didSet { refresh() }
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        addSubview(label)
        label.alignment = .center
        label.font = .systemFont(ofSize: 13, weight: .medium)
        wantsLayer = true
        refresh()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override var acceptsFirstResponder: Bool { true }
    override var intrinsicContentSize: NSSize { NSSize(width: 110, height: 24) }

    override func layout() {
        super.layout()
        label.frame = bounds
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        isRecording = true
    }

    override func resignFirstResponder() -> Bool {
        isRecording = false
        return super.resignFirstResponder()
    }

    override func keyDown(with event: NSEvent) {
        guard isRecording else {
            super.keyDown(with: event)
            return
        }
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if event.keyCode == VirtualKey.escape, flags.isEmpty {
            isRecording = false
            return
        }
        isRecording = false
        onRecord?(KeyCombo(keyCode: event.keyCode, eventModifiers: flags))
    }

    private func refresh() {
        label.stringValue = isRecording ? L("shortcut.recording") : (shortcut?.symbol ?? "—")
        label.textColor = isRecording ? .white : .labelColor
        layer?.cornerRadius = 6
        layer?.backgroundColor = (isRecording ? NSColor.controlAccentColor : NSColor.controlBackgroundColor).cgColor
    }
}
