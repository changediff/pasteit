import AppKit
import PasteItCore
import os
import SwiftUI

/// The panel: a long bar docked at the bottom of the screen that hosts the history browser.
///
/// `.nonactivatingPanel` lets it take keyboard focus while the application underneath
/// stays frontmost, so a paste goes straight back into that application.
@MainActor
final class PanelController: NSObject, NSWindowDelegate {
    let panel: Panel
    private let model: PanelModel
    private var keyMonitor: Any?
    /// Bumped whenever the panel is shown, so a stale hide animation cannot close it.
    private var generation = 0
    /// While rendering a debug snapshot the panel must not animate or auto-hide.
    var isTakingSnapshot = false
    /// Tries so far to hand a typed character to the search field once it has focus.
    private var replayAttempts = 0

    /// Key codes of the number row, for the ⌘1 … ⌘9 "paste the Nth card" shortcuts.
    private static let digitKeyCodes: [UInt16: Int] = [18: 1, 19: 2, 20: 3, 21: 4, 23: 5, 22: 6, 26: 7, 28: 8, 25: 9]
    private static let log = Logger(subsystem: "com.pasteit.mac", category: "panel")

    var isVisible: Bool { panel.isVisible }

    /// True once the panel is off screen and no longer the key window.
    var hasReleasedFocus: Bool { !panel.isVisible && !panel.isKeyWindow }

    /// State of the panel and of the app, for the log.
    private var focusState: String {
        "active=\(NSApp.isActive) key=\(panel.isKeyWindow) visible=\(panel.isVisible) first=\(panel.firstResponder.map { String(describing: type(of: $0)) } ?? "nil") front=\(NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "nil")"
    }

    init(model: PanelModel) {
        self.model = model
        panel = Panel(
            contentRect: NSRect(x: 0, y: 0, width: 960, height: 300),
            styleMask: [.nonactivatingPanel, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        super.init()

        panel.onEscape = { [weak model] in model?.escape() }
        panel.delegate = self
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.animationBehavior = .none
        panel.collectionBehavior = [.fullScreenAuxiliary, .moveToActiveSpace, .stationary, .transient, .ignoresCycle]
        panel.isMovable = false
        panel.isMovableByWindowBackground = false
        panel.becomesKeyOnlyIfNeeded = false
        panel.isReleasedWhenClosed = false
        panel.contentView = NSHostingView(rootView: PanelRootView(model: model))

        // All panel shortcuts are handled here, before SwiftUI or the responder chain see
        // them. That keeps the view free of focus plumbing and works regardless of which
        // view happens to be first responder.
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, self.handleKey(event) else { return event }
            return nil
        }
    }

    deinit {
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
        }
    }

    // MARK: - Presentation

    func show() {
        generation += 1
        let frame = targetFrame()
        if panel.isVisible {
            present(at: frame)
            return
        }

        if isTakingSnapshot {
            present(at: frame)
            return
        }

        // Rise from just below the bottom edge of the screen.
        var start = frame
        start.origin.y = frame.minY - frame.height
        panel.setFrame(start, display: false)
        makeKey()
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.22
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel.animator().setFrame(frame, display: true)
        }
    }

    private func present(at frame: NSRect) {
        panel.setFrame(frame, display: false)
        makeKey()
    }

    /// Gives keyboard focus to the panel itself rather than to its first text field.
    private func makeKey() {
        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(nil)
        Self.log.debug("Panel shown: \(self.focusState, privacy: .public)")
    }

    /// Slides the panel off screen. `completion` runs once it is gone — unless a newer
    /// `show()` cancels the hide.
    func hide(completion: (() -> Void)? = nil) {
        model.didHide()
        generation += 1
        let ticket = generation
        guard panel.isVisible, !isTakingSnapshot else {
            panel.orderOut(nil)
            completion?()
            return
        }
        var frame = panel.frame
        frame.origin.y -= frame.height
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.14
            context.timingFunction = CAMediaTimingFunction(name: .easeIn)
            panel.animator().setFrame(frame, display: true)
        }, completionHandler: { [weak self] in
            MainActor.assumeIsolated {
                // A newer show() cancelled this hide.
                guard let self, self.generation == ticket else { return }
                self.panel.orderOut(nil)
                completion?()
            }
        })
    }

    /// Takes the panel off screen at once, without the slide-out animation. Pasting uses
    /// this: the ⌘V goes to whichever window has keyboard focus, and that must not be
    /// the panel, not even while it slides away.
    func hideImmediately() {
        model.didHide()
        generation += 1
        panel.orderOut(nil)
    }

    /// Spans the screen with the pointer, a small margin in from each side, just above
    /// the bottom edge (or the Dock).
    private func targetFrame() -> NSRect {
        let pointer = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(pointer, $0.frame, false) } ?? NSScreen.main
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1280, height: 720)
        let card = PanelLayout.fittedCardSize(forScreenHeight: visible.height)
        model.cardSize = card
        let width = max(560, visible.width - PanelLayout.panelMargin * 2)
        return NSRect(
            x: visible.midX - width / 2,
            y: visible.minY + PanelLayout.panelBottomGap,
            width: width,
            height: PanelLayout.panelHeight(cardSize: card)
        )
    }

    // MARK: - Keyboard

    /// Returns true when the event was consumed.
    private func handleKey(_ event: NSEvent) -> Bool {
        guard event.window === panel, !isTakingSnapshot else { return false }
        // While the panel slides away it is still the key window. Keys that arrive then
        // must not reopen the search or start another action in a panel that is closing.
        guard model.isPresented else { return true }
        // Overlays carry their own text fields and shortcut-backed buttons.
        guard !model.isShowingOverlay else { return false }

        let flags = event.modifierFlags.intersection([.command, .shift, .option, .control])

        // ⌘1 … ⌘9 paste the Nth card, also while a search is in progress.
        if flags == .command, let digit = Self.digitKeyCodes[event.keyCode] {
            model.pasteItem(at: digit - 1)
            return true
        }
        if event.keyCode == VirtualKey.q, flags == .command {
            model.quit()
            return true
        }
        if event.keyCode == VirtualKey.comma, flags == .command {
            model.openSettings()
            return true
        }

        // A text view is first responder: the search field, or the inline editor.
        if panel.firstResponder is NSTextView {
            // Esc first leaves the search, and only closes the panel when the search is empty.
            if model.editor == nil, event.keyCode == VirtualKey.escape, flags.isEmpty, !model.searchText.isEmpty {
                model.searchText = ""
                return true
            }
            if model.editor == nil, event.keyCode == VirtualKey.downArrow, flags.isEmpty {
                panel.makeFirstResponder(nil) // ↓ leaves the search field for the cards
                return true
            }
            if event.keyCode == VirtualKey.n, flags == .command {
                model.createNewItem()
                return true
            }
            if model.editor != nil, event.keyCode == VirtualKey.returnKey, flags == .command {
                model.saveEditor()
                return true
            }
            return false
        }

        switch event.keyCode {
        case VirtualKey.leftArrow:
            if flags == [.command, .option] {
                model.showAdjacentList(offset: -1)
            } else {
                model.move(.left, extend: flags == .shift)
            }
        case VirtualKey.rightArrow:
            if flags == [.command, .option] {
                model.showAdjacentList(offset: 1)
            } else {
                model.move(.right, extend: flags == .shift)
            }
        // One row of cards: the vertical arrows behave like the horizontal ones.
        case VirtualKey.upArrow where flags.isEmpty || flags == .shift:
            model.move(.left, extend: flags == .shift)
        case VirtualKey.downArrow where flags.isEmpty || flags == .shift:
            model.move(.right, extend: flags == .shift)
        case VirtualKey.returnKey:
            switch flags {
            case []: model.primaryAction()
            case .shift: model.copySelection()
            case .command: model.pasteAsPlainText()
            default: return false
            }
        case VirtualKey.space where flags.isEmpty:
            model.quickLookCurrent()
        case VirtualKey.backspace, VirtualKey.forwardDelete:
            guard flags.isEmpty else { return false }
            model.deleteSelection()
        case VirtualKey.escape where flags.isEmpty:
            model.escape()
        case VirtualKey.c where flags == .command:
            model.copySelection()
        case VirtualKey.a where flags == .command:
            model.selectAll()
        case VirtualKey.n where flags == .command:
            model.createNewItem()
        case VirtualKey.f where flags == .command:
            model.focusSearch()
        case VirtualKey.o where flags == .command:
            model.openCurrent()
        case VirtualKey.v where flags == [.command, .shift]:
            model.pasteAsPlainText()
        default:
            guard flags.isEmpty, let characters = event.characters, let first = characters.first,
                  !characters.contains(where: \.isNewline), first != "\t"
            else { return false }
            startSearch(with: event)
        }
        return true
    }

    /// Moves focus into the search field and replays the keystroke there, so input
    /// methods and the field editor see the original key exactly once.
    private func startSearch(with event: NSEvent) {
        model.focusSearch()
        replayAttempts = 0
        replaySearch(event)
    }

    private func replaySearch(_ event: NSEvent) {
        if panel.firstResponder is NSTextView {
            panel.sendEvent(event)
        } else if replayAttempts < 20 {
            replayAttempts += 1
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.01) { [weak self] in
                MainActor.assumeIsolated { self?.replaySearch(event) }
            }
        }
    }

    // MARK: - NSWindowDelegate

    func windowDidBecomeKey(_ notification: Notification) {
        Self.log.debug("Panel became key: \(self.focusState, privacy: .public)")
    }

    func windowDidResignKey(_ notification: Notification) {
        Self.log.debug("Panel resigned key: \(self.focusState, privacy: .public)")
        // Clicking anywhere else dismisses the panel, unless an overlay inside it is in use.
        guard !model.isShowingOverlay, panel.attachedSheet == nil, !isTakingSnapshot else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { [weak self, weak model] in
            guard let self, let model else { return }
            guard self.panel.isVisible, !self.panel.isKeyWindow, !model.isShowingOverlay, self.panel.attachedSheet == nil else { return }
            self.hide()
        }
    }

    // MARK: - Debug snapshot

    /// Renders a view hierarchy to a PNG: what the window server shows for the window it
    /// is in, material and all, or else the views drawn directly, which needs no Screen
    /// Recording permission either but leaves out a window's blurred material.
    static func write(_ view: NSView?, to url: URL) throws {
        guard let view, let image = capture(view) ?? render(view),
              let tiff = image.tiffRepresentation,
              let bitmap = NSBitmapImageRep(data: tiff),
              let png = bitmap.representation(using: .png, properties: [:])
        else { throw SnapshotError.renderFailed }
        try png.write(to: url)
    }

    /// The window as composited by the window server, while it is on screen. A process
    /// may capture its own windows without Screen Recording permission.
    private static func capture(_ view: NSView) -> NSImage? {
        guard let window = view.window, window.isVisible,
              let image = CGWindowListCreateImage(
                .null, .optionIncludingWindow, CGWindowID(window.windowNumber), [.boundsIgnoreFraming]
              )
        else { return nil }
        return NSImage(cgImage: image, size: view.bounds.size)
    }

    private static func render(_ view: NSView) -> NSImage? {
        let bounds = view.bounds
        guard let representation = view.bitmapImageRepForCachingDisplay(in: bounds) else { return nil }
        view.cacheDisplay(in: bounds, to: representation)

        // The blurred material belongs to the window, so composite over a plain backdrop.
        guard let bitmap = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: representation.pixelsWide, pixelsHigh: representation.pixelsHigh,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ), let context = NSGraphicsContext(bitmapImageRep: bitmap) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        NSColor.windowBackgroundColor.setFill()
        NSRect(origin: .zero, size: bitmap.size).fill()
        representation.draw(in: NSRect(origin: .zero, size: bitmap.size))
        NSGraphicsContext.restoreGraphicsState()
        guard let cgImage = bitmap.cgImage else { return nil }
        return NSImage(cgImage: cgImage, size: bitmap.size)
    }

    private enum SnapshotError: Error {
        case renderFailed
    }
}

final class Panel: NSPanel {
    var onEscape: (() -> Void)?

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    /// Esc, arriving through the responder chain from whichever text view has focus.
    override func cancelOperation(_ sender: Any?) {
        onEscape?()
    }
}
