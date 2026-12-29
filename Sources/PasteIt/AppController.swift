import AppKit
import Combine
import PasteItCore
import os

/// Which list the panel is showing.
enum PanelList: Hashable {
    case history
    case stack
    case pinboard(Int64)
}

/// The application an entry was copied from.
struct SourceApp: Equatable {
    let bundleID: String
    let name: String

    /// Frontmost application, unless it is pasteit itself.
    @MainActor
    static var frontmost: NSRunningApplication? {
        guard let app = NSWorkspace.shared.frontmostApplication,
              app.processIdentifier != ProcessInfo.processInfo.processIdentifier
        else { return nil }
        return app
    }

    @MainActor
    static var current: SourceApp? {
        guard let app = NSWorkspace.shared.frontmostApplication,
              app.processIdentifier != ProcessInfo.processInfo.processIdentifier
        else { return nil }
        return SourceApp(bundleID: app.bundleIdentifier ?? "", name: app.localizedName ?? "")
    }
}

/// Central coordinator: owns the store, the clipboard monitor, global shortcuts, the
/// panel and the status item, and implements every action the UI can trigger.
@MainActor
final class AppController: ObservableObject {
    let settings: AppSettings
    let store: ClipStore
    let monitor = ClipboardMonitor()
    let hotKeys = HotKeyCenter()
    let focusReturn = FocusReturn()
    @Published private(set) var directPaste: DirectPaste
    let quickLook = QuickLookController()

    /// Set when the store had to fall back to a temporary directory.
    let storeWarning: String?

    private let reader = PasteboardReader()
    private let capturePipeline: ClipboardCapturePipeline
    private var writer: PasteboardWriter { PasteboardWriter(attachmentsDirectory: store.attachmentsDirectory) }
    private static let log = Logger(subsystem: "com.pasteit.mac", category: "app")

    @Published private(set) var panelModel: PanelModel?
    @Published private(set) var panelController: PanelController?
    @Published private(set) var statusItemController: StatusItemController?

    /// Incremented after every history mutation; views compare it to know when to reload.
    @Published private(set) var historyVersion = 0
    /// Failed registrations keyed by action, as user-facing explanations.
    @Published private(set) var hotKeyIssues: [HotKeyAction: String] = [:]

    private var previousApp: NSRunningApplication?
    private var pauseTimer: Timer?
    private var retentionTimer: Timer?
    private var flashTimer: Timer?
    /// True when `--defaults-suite` was given: the run must then leave the user's real
    /// preferences alone, which AppKit does not do by default (window frames are saved
    /// to the standard domain whatever settings uses).
    let isolatesPreferences: Bool
    private let snapshotURL: URL?
    private let snapshotState: String
    private let snapshotHold: TimeInterval?
    private let arguments: [String]

    enum SystemSettingsPane {
        static let accessibility = "com.apple.preference.security?Privacy_Accessibility"
        static let pasteboard = "com.apple.preference.security?Privacy_Pasteboard"
    }

    init(arguments: [String] = CommandLine.arguments) {
        self.arguments = arguments
        // `--defaults-suite` isolates preferences for automated runs.
        isolatesPreferences = arguments.contains("--defaults-suite")
        if let index = arguments.firstIndex(of: "--defaults-suite"), arguments.indices.contains(index + 1),
           let defaults = UserDefaults(suiteName: arguments[index + 1]) {
            settings = AppSettings(defaults: defaults)
        } else {
            settings = AppSettings()
        }
        var directory = ClipStore.defaultDirectory()
        if let index = arguments.firstIndex(of: "--data-dir"), arguments.indices.contains(index + 1) {
            directory = URL(fileURLWithPath: arguments[index + 1], isDirectory: true)
        } else if arguments.contains("--paste-probe") {
            // The probe pastes the newest entry; that must never be one of the user's.
            directory = FileManager.default.temporaryDirectory.appending(path: "pasteit-paste-probe", directoryHint: .isDirectory)
        }
        if let index = arguments.firstIndex(of: "--ui-snapshot"), arguments.indices.contains(index + 1) {
            snapshotURL = URL(fileURLWithPath: arguments[index + 1])
        } else {
            snapshotURL = nil
        }
        snapshotState = arguments.firstIndex(of: "--ui-snapshot-state")
            .flatMap { arguments.indices.contains($0 + 1) ? arguments[$0 + 1] : nil } ?? "history"
        if let index = arguments.firstIndex(of: "--ui-snapshot-hold"), arguments.indices.contains(index + 1) {
            snapshotHold = TimeInterval(arguments[index + 1])
        } else {
            snapshotHold = nil
        }
        if let index = arguments.firstIndex(of: "--ui-appearance"), arguments.indices.contains(index + 1) {
            NSApp.appearance = NSAppearance(named: arguments[index + 1] == "light" ? .aqua : .darkAqua)
        }

        var opened: ClipStore
        var warning: String?
        do {
            opened = try ClipStore.open(in: directory)
        } catch {
            let fallback = FileManager.default.temporaryDirectory.appending(path: "pasteit-recovered", directoryHint: .isDirectory)
            opened = try! ClipStore(directory: fallback)
            warning = LF("alert.storeUnavailable.text", error.localizedDescription)
        }
        store = opened
        storeWarning = warning
        capturePipeline = ClipboardCapturePipeline(store: opened)
        directPaste = DirectPaste(focus: focusReturn)
        directPaste.onFocusConflict = { [weak self] in self?.presentFocusConflictHintIfNeeded() }
    }

    // MARK: - Lifecycle

    func start() {
        settings.refreshPause()
        ensureDefaultPinboard()

        let model = PanelModel(controller: self)
        panelModel = model
        panelController = PanelController(model: model)
        statusItemController = StatusItemController(controller: self)
        registerHotKeys()

        // Debug mode: render a populated panel (or the Settings window) to a PNG and quit.
        //   pasteit --ui-snapshot out.png --data-dir /tmp/x
        //     --ui-snapshot-state history|stack|pinboard|search|multi|editor|prompt|settings[-general|-shortcuts|-paste|-privacy]
        //     |alert-accessibility[-clipboard]|alert-focusconflict
        //     [--ui-appearance light|dark] [--ui-snapshot-hold seconds]
        if let snapshotURL {
            if let alert = snapshotAlert {
                // Shown as it is when it comes up, except that nothing waits for a button.
                alert.layout()
                NSApp.activate(ignoringOtherApps: true)
                alert.window.makeKeyAndOrderFront(nil)
                DispatchQueue.main.asyncAfter(deadline: .now() + (snapshotHold ?? 1.2)) {
                    self.writeSnapshot(alert.window.contentView, to: snapshotURL)
                }
                return
            }
            SampleData.seed(store: store)
            if snapshotState.hasPrefix("settings") {
                let tab = SettingsView.Tab(rawValue: snapshotState.dropFirst("settings-".count).description) ?? .general
                let window = (NSApp.delegate as? AppDelegate)?.showSettings(initialTab: tab)
                DispatchQueue.main.asyncAfter(deadline: .now() + (snapshotHold ?? 1.2)) {
                    self.writeSnapshot(window?.contentView, to: snapshotURL)
                }
                return
            }
            panelController?.isTakingSnapshot = true
            model.prepare(list: snapshotList)
            if snapshotState == "editor" { model.createNewItem() }
            if snapshotState == "prompt" { model.beginCreatePinboard() }
            if snapshotState == "search" { model.searchText = "会议" }
            if snapshotState == "focussearch" {
                // Ask for search focus only once the panel is on screen and key.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { model.focusSearch() }
            }
            if snapshotState == "far" {
                // Move the selection to the 9th card to see how the row scrolls to reveal it.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                    guard model.items.count > 8 else { return }
                    model.currentID = model.items[8].id
                    model.selectedIDs = [model.items[8].id]
                }
            }
            if snapshotState == "multi" {
                // Select everything once the first page has loaded.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { model.selectAll() }
            }
            historyDidChange()
            panelController?.show()
            DispatchQueue.main.asyncAfter(deadline: .now() + (snapshotHold ?? 1.6)) {
                self.writeSnapshot(self.panelController?.panel.contentView, to: snapshotURL)
            }
            return
        }

        // Debug mode: run a direct paste the way the user triggers it, without mouse or
        // keyboard, and quit. Each step is reported through the "panel" and "paste" log
        // categories; whether the keystroke arrived has to be observed in the target app.
        //   pasteit --paste-probe [--paste-probe-shortcut] [--paste-probe-dismiss]
        // Put the probe target from scripts/paste-probe/ in front first: the probe
        // refuses to paste into anything else. The panel opens after 3 s and the newest
        // entry is pasted 1.5 s later, or the panel is closed the way Esc closes it.
        // With --paste-probe-shortcut it is opened by posting the real shortcut, which
        // also wakes every other tool that listens for it. History goes to a temporary
        // directory unless --data-dir says otherwise.
        if arguments.contains("--paste-probe") {
            startPasteProbe()
            return
        }

        monitor.onChange = { [weak self] pasteboard in self?.capture(from: pasteboard) }
        monitor.start()
        applyRetention()
        retentionTimer = Timer.scheduledTimer(withTimeInterval: 3600, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.applyRetention() }
        }
        refreshPause()

        if storeWarning != nil {
            presentStoreWarning()
        } else if !hotKeyIssues.isEmpty {
            presentHotKeyIssues()
        }
        // Direct paste is on but cannot work. Say so now, rather than do nothing when
        // the user first picks an entry: this is the state after every reinstall.
        if settings.pasteDestination == .activeApp, !directPaste.isTrusted {
            promptForAccessibility(itemIsOnClipboard: false)
        }
    }

    func shutdown() {
        monitor.stop()
    }

    private static let pasteProbeBundleID = "local.pasteit.paste-probe"
    /// Paste, the app pasteit was modelled on, listens for shortcuts on its own instead
    /// of registering them, so it never shows up as a taken shortcut. It is the usual
    /// cause of a focus conflict, so it gets named.
    private static let pasteBundleID = "com.wiheads.paste"

    private func startPasteProbe() {
        monitor.onChange = { [weak self] pasteboard in self?.capture(from: pasteboard) }
        monitor.start()
        let viaShortcut = arguments.contains("--paste-probe-shortcut")
        let dismisses = arguments.contains("--paste-probe-dismiss")
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.0) { [directPaste] in
            // Nothing may be typed into whatever application happens to be in front.
            guard SourceApp.frontmost?.bundleIdentifier == Self.pasteProbeBundleID else {
                Self.log.error("Probe: the application in front is not the paste probe, so nothing is pasted.")
                NSApp.terminate(nil)
                return
            }
            Self.log.notice("Probe: opening the panel \(viaShortcut ? "with the real shortcut" : "directly", privacy: .public).")
            if viaShortcut {
                directPaste.postKey(VirtualKey.v, flags: [.maskCommand, .maskShift])
            } else {
                self.showPanel(list: .history)
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 4.5) {
            Self.log.notice("Probe: \(dismisses ? "closing the panel as Esc does" : "choosing the newest entry", privacy: .public).")
            if dismisses {
                self.closePanel()
            } else {
                self.panelModel?.primaryAction()
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 7.0) { NSApp.terminate(nil) }
    }

    // MARK: - Capture

    private func capture(from pasteboard: NSPasteboard) {
        guard !settings.isPaused else { return }

        // Copy the bytes right now, on the main thread, before the pasteboard can change;
        // decoding, image conversion and storage all happen in the background.
        let snapshot = reader.snapshot(pasteboard)
        let policy = settings.privacyPolicy
        let source = SourceApp.current.map { ClipboardSource(bundleID: $0.bundleID, name: $0.name) }
        let addToStack = settings.stackModeEnabled
        let secureInput = ClipboardPrivacyPolicy.isSecureInputActive
        let pipeline = capturePipeline

        Task.detached(priority: .userInitiated) { [log = Self.log] in
            let outcome = pipeline.process(
                snapshot, policy: policy, source: source, addToStack: addToStack, isSecureInputActive: secureInput
            )
            await MainActor.run { [weak self] in
                switch outcome {
                case .stored(let id):
                    self?.historyDidChange(capturedID: id)
                case .skipped(let reason):
                    log.debug("Skipped pasteboard content: \(reason.rawValue, privacy: .public)")
                case .unreadable:
                    break
                case .failed(let message):
                    log.error("Failed to store clipboard content: \(message, privacy: .public)")
                }
            }
        }
    }

    /// Called after any history mutation. Pass the entry when it is a fresh capture so
    /// the status item flashes and the copy sound plays.
    func historyDidChange(capturedID: Int64? = nil) {
        historyVersion += 1
        panelModel?.historyDidChange()
        guard capturedID != nil else { return }
        flashStatusItem()
        if settings.soundEffects {
            SoundPlayer.play(.copy)
        }
    }

    // MARK: - Panel

    var isPanelVisible: Bool { panelController?.isVisible == true }

    func togglePanel() {
        if isPanelVisible { closePanel() } else { showPanel(list: .history) }
    }

    func showPanel(list: PanelList) {
        if !isPanelVisible {
            previousApp = SourceApp.frontmost
        }
        panelModel?.prepare(list: list)
        panelController?.show()
    }

    func showStack() {
        showPanel(list: .stack)
    }

    func closePanel() {
        panelController?.hide { [focusReturn, appUnderPanel] in
            // The system hands keyboard focus back by itself, unless something else
            // took it while the panel was up.
            focusReturn.returnFocus(to: appUnderPanel)
        }
    }

    /// Puts `items` on the clipboard and, when `paste` is on and the settings allow it,
    /// types ⌘V into `target`.
    func deliver(_ items: [ClipItem], plainText: Bool, paste: Bool, into target: PasteTarget = .appUnderPanel) {
        guard !items.isEmpty else { return }
        let wantsPlainText = plainText || settings.alwaysPlainText
        guard writer.write(items, plainText: wantsPlainText, to: .general) else {
            panelModel?.showToast(L("panel.toast.nothingToPaste"))
            return
        }
        monitor.markSynced()
        // Straight off screen, without the animation: the keystroke below goes to
        // whichever window has keyboard focus, and that must not be the panel.
        panelController?.hideImmediately()
        if settings.soundEffects {
            SoundPlayer.play(.paste)
        }

        guard paste, settings.pasteDestination == .activeApp else { return }
        guard directPaste.isTrusted else {
            promptForAccessibility(itemIsOnClipboard: true)
            return
        }
        let application = target == .appUnderPanel ? appUnderPanel : nil
        directPaste.paste(into: application) { [weak panelController] in
            panelController?.hasReleasedFocus ?? true
        }
    }

    /// Keyboard focus had been left with another application — typically a second
    /// clipboard manager that reacts to the same shortcut. Say so once: pasting keeps
    /// working, but only one of the two should own the shortcut.
    private func presentFocusConflictHintIfNeeded() {
        guard !settings.showedFocusConflictHint else { return }
        settings.showedFocusConflictHint = true
        NSApp.activate(ignoringOtherApps: true)
        focusConflictAlert().runModal()
    }

    private func focusConflictAlert() -> NSAlert {
        let competitor = NSRunningApplication.runningApplications(withBundleIdentifier: Self.pasteBundleID).first
        let name = competitor?.localizedName ?? L("alert.focusConflict.someOtherApp")
        let alert = NSAlert()
        alert.messageText = L("alert.focusConflict.title")
        alert.informativeText = LF("alert.focusConflict.text", name, settings.activateShortcut.symbol)
        alert.addButton(withTitle: L("action.ok"))
        return alert
    }

    /// The application the panel was opened over, if it is still running.
    private var appUnderPanel: NSRunningApplication? {
        guard let previousApp, !previousApp.isTerminated else { return nil }
        return previousApp
    }

    /// Pastes the newest history entry without opening the panel — into whatever is
    /// frontmost now, which may differ from the app the panel was last opened over.
    func quickPaste() {
        Task.detached(priority: .userInitiated) { [store] in
            guard let latest = try? store.fetchPage(ClipQuery(), limit: 1, offset: 0).first,
                  let full = try? store.fullItem(id: latest.id)
            else { return }
            await MainActor.run { self.deliver([full], plainText: false, paste: true, into: .frontmost) }
        }
    }

    func openQuickLook(for item: ClipItem) {
        Task.detached(priority: .userInitiated) { [store] in
            let full = try? store.fullItem(id: item.id)
            let url = QuickLookController.previewURL(for: item, full: full, store: store)
            await MainActor.run {
                guard let url else {
                    self.panelModel?.showToast(L("panel.toast.noPreview"))
                    return
                }
                self.panelController?.hide()
                self.quickLook.show(url)
            }
        }
    }

    // MARK: - Pause

    func pause(for duration: PauseDuration) {
        settings.pause(for: duration)
        refreshPause()
    }

    func resume() {
        settings.resume()
        refreshPause()
    }

    private func refreshPause() {
        pauseTimer?.invalidate()
        pauseTimer = nil
        statusItemController?.update(paused: settings.isPaused)
        if let deadline = settings.pausedUntil, deadline < .distantFuture {
            pauseTimer = Timer.scheduledTimer(withTimeInterval: max(0.5, deadline.timeIntervalSinceNow), repeats: false) { [weak self] _ in
                MainActor.assumeIsolated { self?.pauseTimerFired() }
            }
        }
    }

    private func pauseTimerFired() {
        if settings.refreshPause() {
            refreshPause()
        }
    }

    // MARK: - History maintenance

    func eraseHistory() {
        Task.detached(priority: .userInitiated) { [store, log = Self.log] in
            do {
                try store.eraseHistory()
                await MainActor.run { self.historyDidChange() }
            } catch {
                log.error("Failed to erase history: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    func applyRetention() {
        let cutoff = settings.historyRetention.cutoff()
        let limit = settings.historyLimit.maxCount
        Task.detached(priority: .utility) { [store] in
            let removed = (try? store.applyRetention(cutoff: cutoff, maxCount: limit)) ?? 0
            if removed > 0 {
                await MainActor.run { self.historyDidChange() }
            }
        }
    }

    private func ensureDefaultPinboard() {
        guard (try? store.pinboards().isEmpty) == true else { return }
        _ = try? store.createPinboard(name: L("pinboard.defaultName"))
    }

    // MARK: - Status item

    func setStatusItemVisible(_ visible: Bool) {
        statusItemController?.setVisible(visible)
    }

    private func flashStatusItem() {
        statusItemController?.setCapturing(true)
        flashTimer?.invalidate()
        flashTimer = Timer.scheduledTimer(withTimeInterval: 0.35, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.statusItemController?.setCapturing(false) }
        }
    }

    // MARK: - Preferences

    func setLaunchAtLogin(_ enabled: Bool) {
        do {
            try LaunchAtLogin.setEnabled(enabled)
        } catch {
            settings.launchAtLogin = !enabled
            presentError(LF("alert.loginItem.text", error.localizedDescription))
        }
    }

    func openSettings() {
        (NSApp.delegate as? AppDelegate)?.showSettings()
    }

    func showAbout() {
        panelController?.hide()
        NSApp.activate(ignoringOtherApps: true)
        NSApp.orderFrontStandardAboutPanel(options: [:])
    }

    static func openSystemSettings(_ pane: String) {
        guard let url = URL(string: "x-apple.systempreferences:\(pane)") else { return }
        NSWorkspace.shared.open(url)
    }

    // MARK: - Shortcuts

    func registerHotKeys() {
        hotKeyIssues = [:]
        try? install(settings.activateShortcut, for: .activatePanel) { [weak self] in self?.togglePanel() }
        try? install(settings.quickPasteShortcut, for: .quickPaste) { [weak self] in self?.quickPaste() }
        try? install(settings.stackShortcut, for: .showStack) { [weak self] in self?.showStack() }
    }

    func applyShortcut(_ shortcut: KeyboardShortcut, for action: HotKeyAction) {
        switch action {
        case .activatePanel: settings.activateShortcut = shortcut
        case .quickPaste: settings.quickPasteShortcut = shortcut
        case .showStack: settings.stackShortcut = shortcut
        }
        registerHotKeys()
    }

    func resetShortcuts() {
        settings.activateShortcut = .defaultActivate
        settings.quickPasteShortcut = .defaultQuickPaste
        settings.stackShortcut = .defaultStack
        registerHotKeys()
    }

    private func install(_ shortcut: KeyboardShortcut, for action: HotKeyAction, handler: @escaping () -> Void) throws {
        do {
            try hotKeys.register(shortcut, for: action, handler: handler)
        } catch let error as HotKeyError {
            hotKeyIssues[action] = LF("hotkey.issue.format", L(action.localizationKey), shortcut.symbol, error.localizedDescription)
        }
    }

    // MARK: - Alerts

    private func presentHotKeyIssues() {
        let alert = NSAlert()
        alert.messageText = L("alert.hotkey.title")
        alert.informativeText = HotKeyAction.allCases.compactMap { hotKeyIssues[$0] }.joined(separator: "\n\n")
            + "\n\n" + L("alert.hotkey.hint")
        alert.alertStyle = .warning
        alert.addButton(withTitle: L("action.openSettings"))
        alert.addButton(withTitle: L("action.later"))
        NSApp.activate(ignoringOtherApps: true)
        if alert.runModal() == .alertFirstButtonReturn {
            openSettings()
        }
    }

    private func presentStoreWarning() {
        let alert = NSAlert()
        alert.messageText = L("alert.storeUnavailable.title")
        alert.informativeText = storeWarning ?? ""
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
    }

    /// Direct paste is selected but pasteit lacks Accessibility access. Shown every
    /// time, not once: the alternative is a paste that silently does nothing.
    /// `itemIsOnClipboard`: an entry was just chosen, so a manual ⌘V still works.
    private func promptForAccessibility(itemIsOnClipboard: Bool) {
        // The system prompt and the entry on the clipboard are there whatever the user decides.
        directPaste.requestAccess()
        let alert = accessibilityAlert(itemIsOnClipboard: itemIsOnClipboard)
        NSApp.activate(ignoringOtherApps: true)
        switch alert.runModal() {
        case .alertFirstButtonReturn:
            Self.openSystemSettings(SystemSettingsPane.accessibility)
        case .alertSecondButtonReturn:
            settings.pasteDestination = .clipboard
        default:
            break
        }
    }

    private func accessibilityAlert(itemIsOnClipboard: Bool) -> NSAlert {
        let alert = NSAlert()
        alert.messageText = L("alert.accessibility.title")
        alert.informativeText = (itemIsOnClipboard ? L("alert.accessibility.onClipboard") + "\n\n" : "") + L("alert.accessibility.text")
        alert.alertStyle = .warning
        alert.addButton(withTitle: L("alert.accessibility.openSettings"))
        alert.addButton(withTitle: L("alert.accessibility.copyInstead"))
        alert.addButton(withTitle: L("action.later"))
        return alert
    }

    private func presentError(_ message: String) {
        let alert = NSAlert()
        alert.messageText = L("alert.error.title")
        alert.informativeText = message
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
    }

    // MARK: - Debug snapshot

    /// The alert that a `--ui-snapshot-state alert-…` run shows: the one about missing
    /// Accessibility access as it appears at startup or after an entry was chosen, or the
    /// one about another tool answering the same shortcut.
    private var snapshotAlert: NSAlert? {
        switch snapshotState {
        case "alert-accessibility": accessibilityAlert(itemIsOnClipboard: false)
        case "alert-accessibility-clipboard": accessibilityAlert(itemIsOnClipboard: true)
        case "alert-focusconflict": focusConflictAlert()
        default: nil
        }
    }

    private var snapshotList: PanelList {
        switch snapshotState {
        case "stack": .stack
        case "pinboard": .pinboard((try? store.pinboards().first?.id) ?? 0)
        default: .history
        }
    }

    private func writeSnapshot(_ view: NSView?, to url: URL) {
        do {
            try PanelController.write(view, to: url)
            print("snapshot written to \(url.path)")
        } catch {
            print("snapshot failed: \(error)")
        }
        NSApp.terminate(nil)
    }
}

/// Menu bar presence: left click toggles the panel, right click opens the menu.
@MainActor
final class StatusItemController {
    private weak var controller: AppController?
    private var statusItem: NSStatusItem?
    private var paused = false
    private var capturing = false

    init(controller: AppController) {
        self.controller = controller
        if controller.settings.showInMenuBar {
            install()
        }
    }

    func setVisible(_ visible: Bool) {
        if visible {
            install()
        } else if let statusItem {
            NSStatusBar.system.removeStatusItem(statusItem)
            self.statusItem = nil
        }
    }

    func update(paused: Bool) {
        self.paused = paused
        refreshAppearance()
    }

    func setCapturing(_ capturing: Bool) {
        self.capturing = capturing
        refreshAppearance()
    }

    private func install() {
        guard statusItem == nil else { return }
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.target = self
        item.button?.action = #selector(handleClick(_:))
        item.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
        statusItem = item
        refreshAppearance()
    }

    private func refreshAppearance() {
        guard let button = statusItem?.button else { return }
        let symbol = paused ? "pause.circle" : (capturing ? "list.clipboard.fill" : "list.clipboard")
        let configuration = NSImage.SymbolConfiguration(pointSize: 14.5, weight: .medium)
        button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: "pasteit")?
            .withSymbolConfiguration(configuration)
        if paused, let deadline = controller?.settings.pausedUntil, deadline < .distantFuture {
            button.toolTip = LF("status.pausedUntil", deadline.formatted(date: .omitted, time: .shortened))
        } else {
            button.toolTip = paused ? L("status.paused") : "pasteit"
        }
    }

    @objc private func handleClick(_ sender: Any?) {
        if NSApp.currentEvent?.type == .rightMouseUp, let button = statusItem?.button {
            let menu = makeMenu()
            menu.popUp(positioning: nil, at: NSPoint(x: 0, y: button.bounds.maxY + 4), in: button)
        } else {
            controller?.togglePanel()
        }
    }

    private func makeMenu() -> NSMenu {
        let menu = NSMenu()

        menu.addItem(menuItem("menu.showHistory", #selector(showHistory)))
        menu.addItem(menuItem("menu.showStack", #selector(showStack)))
        menu.addItem(.separator())

        let pauseItem = menuItem(paused ? "menu.resume" : "menu.pause", #selector(togglePause))
        menu.addItem(pauseItem)
        if !paused {
            let durations = NSMenu()
            for duration in PauseDuration.allCases {
                let item = menuItem(duration.localizationKey, #selector(pause(_:)))
                item.representedObject = duration.rawValue
                item.target = self
                durations.addItem(item)
            }
            pauseItem.submenu = durations
        } else if let deadline = controller?.settings.pausedUntil, deadline < .distantFuture {
            let state = NSMenuItem(title: LF("status.pausedUntil", deadline.formatted(date: .omitted, time: .shortened)), action: nil, keyEquivalent: "")
            state.isEnabled = false
            menu.addItem(state)
        }
        menu.addItem(.separator())

        menu.addItem(menuItem("menu.settings", #selector(openSettings)))
        menu.addItem(.separator())
        let quit = menuItem("menu.quit", #selector(quit))
        quit.keyEquivalent = "q"
        quit.keyEquivalentModifierMask = [.command]
        menu.addItem(quit)
        return menu
    }

    private func menuItem(_ key: String, _ action: Selector) -> NSMenuItem {
        let item = NSMenuItem(title: L(key), action: action, keyEquivalent: "")
        item.target = self
        return item
    }

    @objc private func showHistory() { controller?.showPanel(list: .history) }
    @objc private func showStack() { controller?.showPanel(list: .stack) }
    @objc private func togglePause() {
        if paused { controller?.resume() } else { controller?.pause(for: .untilResumed) }
    }
    @objc private func pause(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? Int, let duration = PauseDuration(rawValue: raw) else { return }
        controller?.pause(for: duration)
    }
    @objc private func openSettings() { controller?.openSettings() }
    @objc private func quit() { NSApp.terminate(nil) }
}
