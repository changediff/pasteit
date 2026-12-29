import AppKit
import PasteItCore
import ImageIO
import os
import Quartz
import ServiceManagement
import UniformTypeIdentifiers

func L(_ key: String) -> String {
    NSLocalizedString(key, comment: "")
}

func LF(_ key: String, _ arguments: CVarArg...) -> String {
    String(format: NSLocalizedString(key, comment: ""), arguments: arguments)
}

enum RelativeTime {
    static func string(from date: Date, now: Date = .now) -> String {
        if now.timeIntervalSince(date) < 60 {
            return L("time.justNow")
        }
        return date.formatted(.relative(presentation: .numeric, unitsStyle: .abbreviated))
    }
}

/// Icons of the applications entries were copied from, cached by bundle identifier.
final class AppIconProvider: @unchecked Sendable {
    static let shared = AppIconProvider()

    private let cache = NSCache<NSString, NSImage>()
    private let tintCache = NSCache<NSString, NSColor>()
    private let fallback = NSWorkspace.shared.icon(for: .application)
    private static let neutralTint = NSColor(white: 0.13, alpha: 1)

    func icon(forBundleID bundleID: String?) -> NSImage {
        guard let bundleID, !bundleID.isEmpty else { return fallback }
        if let cached = cache.object(forKey: bundleID as NSString) {
            return cached
        }
        var icon = fallback
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            icon = NSWorkspace.shared.icon(forFile: url.path)
        }
        cache.setObject(icon, forKey: bundleID as NSString)
        return icon
    }

    /// The card header tint: a saturated color taken from the source app's icon.
    func headerColor(forBundleID bundleID: String?) -> NSColor {
        guard let bundleID, !bundleID.isEmpty else { return Self.neutralTint }
        if let cached = tintCache.object(forKey: bundleID as NSString) {
            return cached
        }
        let tint = Self.dominantColor(of: icon(forBundleID: bundleID))
        tintCache.setObject(tint, forKey: bundleID as NSString)
        return tint
    }

    /// Averages the icon's opaque pixels, weighted toward saturated ones so a colorful
    /// detail wins over a plain background. Icons with little color stay dark.
    static func dominantColor(of image: NSImage) -> NSColor {
        let side = 24
        guard let bitmap = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side, bitsPerSample: 8, samplesPerPixel: 4,
            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ), let context = NSGraphicsContext(bitmapImageRep: bitmap) else { return neutralTint }

        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        image.draw(in: NSRect(x: 0, y: 0, width: side, height: side), from: .zero, operation: .copy, fraction: 1)
        NSGraphicsContext.restoreGraphicsState()

        var red = 0.0, green = 0.0, blue = 0.0, total = 0.0
        for y in 0..<side {
            for x in 0..<side {
                guard let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB), color.alphaComponent > 0.5 else { continue }
                let r = Double(color.redComponent), g = Double(color.greenComponent), b = Double(color.blueComponent)
                let weight = 0.3 + (max(r, g, b) - min(r, g, b))
                red += r * weight
                green += g * weight
                blue += b * weight
                total += weight
            }
        }
        guard total > 0 else { return neutralTint }
        let average = NSColor(srgbRed: CGFloat(red / total), green: CGFloat(green / total), blue: CGFloat(blue / total), alpha: 1)
        var hue: CGFloat = 0, saturation: CGFloat = 0, brightness: CGFloat = 0, alpha: CGFloat = 0
        guard let srgb = average.usingColorSpace(.sRGB) else { return neutralTint }
        srgb.getHue(&hue, saturation: &saturation, brightness: &brightness, alpha: &alpha)
        guard brightness >= 0.25 else { return NSColor(white: 0.11, alpha: 1) }
        return NSColor(hue: hue, saturation: max(saturation, 0.72), brightness: min(max(brightness, 0.55), 0.90), alpha: 1)
    }

    /// True when text on top of `color` reads better in black.
    static func isLight(_ color: NSColor) -> Bool {
        guard let srgb = color.usingColorSpace(.sRGB) else { return false }
        let luminance = 0.299 * srgb.redComponent + 0.587 * srgb.greenComponent + 0.114 * srgb.blueComponent
        return luminance > 0.7
    }
}

/// Downsampled images for cards, so scrolling never decodes full-resolution pictures.
final class ThumbnailProvider: @unchecked Sendable {
    static let shared = ThumbnailProvider()

    private let cache = NSCache<NSString, NSImage>()
    private let fileIconCache = NSCache<NSString, NSImage>()
    private let sizeCache = NSCache<NSString, NSString>()

    init() {
        cache.countLimit = 400
        fileIconCache.countLimit = 400
        sizeCache.countLimit = 400
    }

    /// "W × H" of an image file, cached; empty when the file cannot be read.
    func dimensions(for url: URL) -> String {
        let key = url.path as NSString
        if let cached = sizeCache.object(forKey: key) {
            return cached as String
        }
        var result = ""
        if let source = CGImageSourceCreateWithURL(url as CFURL, nil),
           let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
           let width = properties[kCGImagePropertyPixelWidth] as? Int,
           let height = properties[kCGImagePropertyPixelHeight] as? Int {
            result = LF("card.dimensions", width, height)
        }
        sizeCache.setObject(result as NSString, forKey: key)
        return result
    }

    func thumbnail(for url: URL, maxPixelSize: CGFloat = 480) -> NSImage? {
        let key = "\(url.path)@\(Int(maxPixelSize))" as NSString
        if let cached = cache.object(forKey: key) {
            return cached
        }
        let options = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
        ] as CFDictionary
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options)
        else { return nil }
        let thumbnail = NSImage(cgImage: image, size: NSSize(width: image.width, height: image.height))
        cache.setObject(thumbnail, forKey: key)
        return thumbnail
    }

    func fileIcon(for path: String) -> NSImage {
        let key = (path as NSString).pathExtension as NSString
        if let cached = fileIconCache.object(forKey: key) {
            return cached
        }
        let icon = NSWorkspace.shared.icon(forFile: path)
        fileIconCache.setObject(icon, forKey: key)
        return icon
    }
}

enum SoundPlayer {
    enum Effect {
        case copy
        case paste
    }

    static func play(_ effect: Effect) {
        let name: NSSound.Name = effect == .copy ? "Tink" : "Pop"
        NSSound(named: name)?.play()
    }
}

/// Where a chosen entry is typed when it is pasted directly.
enum PasteTarget {
    /// The application that was frontmost when the panel opened.
    case appUnderPanel
    /// Whatever is frontmost right now, as for the quick-paste shortcut.
    case frontmost
}

/// Hands keyboard focus back to the application pasteit's panel opened over.
///
/// The panel takes keyboard focus without activating pasteit, and when it leaves the
/// screen the system normally hands focus straight back to the application underneath.
/// It does not when something else took keyboard focus in between and never gave it
/// back — a second clipboard manager that reacts to the same shortcut leaves exactly
/// that behind. The accessibility API says which application has keyboard focus; if
/// that is not the target, taking the front briefly for real and handing it to the
/// target makes the system restore the target's focus. See `FocusHandoff` for when.
@MainActor
final class FocusReturn {
    private static let log = Logger(subsystem: "com.pasteit.mac", category: "focus")

    /// True when the last hand-off had to step in, because keyboard focus had been left
    /// with another application.
    private(set) var didRecover = false

    /// Hands keyboard focus to `application` — or to the frontmost application when it
    /// is nil — and only then runs `completion`. Without focus the completion is not run:
    /// a keystroke would go to whichever application does have it.
    func returnFocus(to application: NSRunningApplication?, then completion: (() -> Void)? = nil) {
        didRecover = false
        // A named target has to be frontmost; if the user has moved on to another
        // application, focus is already where it should be.
        guard let target = Self.target(application), Self.isFrontmost(target) else {
            Self.log.debug("Nothing to hand back: the target is not frontmost.")
            return
        }
        var handoff = FocusHandoff()
        step(&handoff, target: target, application: application, then: completion)
    }

    private func step(_ handoff: inout FocusHandoff, target: NSRunningApplication, application: NSRunningApplication?, then completion: (() -> Void)?) {
        let focused = Self.keyboardFocusPID()
        switch handoff.nextAction(
            targetHasFocus: focused == target.processIdentifier,
            focusIsReadable: focused != nil,
            now: ProcessInfo.processInfo.systemUptime
        ) {
        case .done:
            completion?()
        case .recover:
            Self.log.info("Keyboard focus was left with another application; taking the front briefly to hand it back.")
            didRecover = true
            recover(application)
            retry(&handoff, target: target, application: application, after: FocusHandoff.pollInterval, then: completion)
        case .retry(let delay):
            retry(&handoff, target: target, application: application, after: delay, then: completion)
        case .giveUp:
            Self.log.error("Keyboard focus could not be handed back to \(target.bundleIdentifier ?? "?", privacy: .public).")
        }
    }

    private func retry(_ handoff: inout FocusHandoff, target: NSRunningApplication, application: NSRunningApplication?, after delay: TimeInterval, then completion: (() -> Void)?) {
        let handoff = handoff
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self else { return }
            var handoff = handoff
            self.step(&handoff, target: target, application: application, then: completion)
        }
    }

    /// The application to hand focus to: the one named, unless it has quit since, or
    /// else whichever is frontmost.
    private static func target(_ application: NSRunningApplication?) -> NSRunningApplication? {
        if let application, !application.isTerminated { return application }
        return NSWorkspace.shared.frontmostApplication
    }

    private static func isFrontmost(_ application: NSRunningApplication) -> Bool {
        NSWorkspace.shared.frontmostApplication?.processIdentifier == application.processIdentifier
    }

    /// Which process has keyboard focus, according to the accessibility API. nil when it
    /// cannot tell.
    private static func keyboardFocusPID() -> pid_t? {
        let systemWide = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(systemWide, 0.1)
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(systemWide, kAXFocusedApplicationAttribute as CFString, &value) == .success,
              let value, CFGetTypeID(value) == AXUIElementGetTypeID()
        else { return nil }
        var pid: pid_t = 0
        guard AXUIElementGetPid((value as! AXUIElement), &pid) == .success else { return nil }
        return pid
    }

    /// Unlike the panel, which only borrows keyboard focus, a real activation of pasteit
    /// resets the system's focus chain: when pasteit steps aside again, the target is
    /// activated properly and gets its keyboard focus back.
    ///
    /// `activate(options:)` activates from the calling application, which is what
    /// `activate(from: .current, …)` says explicitly on macOS 14; that spelling needs a
    /// macOS 14 SDK and does not exist on macOS 13.
    private func recover(_ application: NSRunningApplication?) {
        NSApp.activate(ignoringOtherApps: true)
        NSApp.deactivate()
        application?.activate(options: [])
    }
}

/// Simulates ⌘V in another application. Posting keyboard events requires
/// Accessibility access for this app.
@MainActor
final class DirectPaste {
    private static let log = Logger(subsystem: "com.pasteit.mac", category: "paste")

    /// One paste in progress.
    private struct Attempt {
        let application: NSRunningApplication?
        let panelHasReleasedFocus: @MainActor () -> Bool
        let started = ProcessInfo.processInfo.systemUptime
        var lastActivation: TimeInterval = -.infinity
    }

    private let focus: FocusReturn

    /// Called when a paste found keyboard focus left with another application and had
    /// to take it back.
    var onFocusConflict: (() -> Void)?

    init(focus: FocusReturn) {
        self.focus = focus
    }

    var isTrusted: Bool { AXIsProcessTrusted() }

    /// Asks the system to show its Accessibility prompt once, if access has not been granted.
    @discardableResult
    func requestAccess() -> Bool {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        return AXIsProcessTrustedWithOptions(options)
    }

    /// Simulates ⌘V in `application`, or in whichever application is frontmost when
    /// it is nil.
    ///
    /// The keystroke goes to whichever window has keyboard focus, so it is sent only once
    /// `panelHasReleasedFocus` reports that pasteit's panel is off screen and no longer
    /// key, the target is the frontmost application — it is activated if it is not — the
    /// keys that triggered the paste have been released, and the target has been given
    /// keyboard focus. `PasteSequence` sets the timing, and what happens if the target
    /// never becomes ready.
    func paste(into application: NSRunningApplication?, panelHasReleasedFocus: @escaping @MainActor () -> Bool) {
        guard AXIsProcessTrusted() else { return }
        step(Attempt(application: application, panelHasReleasedFocus: panelHasReleasedFocus))
    }

    private func step(_ current: Attempt) {
        var attempt = current
        let now = ProcessInfo.processInfo.systemUptime
        let started = attempt.started
        let elapsed = now - started
        let isFrontmost = attempt.application.map(Self.isFrontmost) ?? true
        let keysAreReleased = Self.shortcutKeysAreReleased
        switch PasteSequence.nextStep(
            panelHasReleasedFocus: attempt.panelHasReleasedFocus(),
            targetIsFrontmost: isFrontmost,
            shortcutKeysAreReleased: keysAreReleased,
            elapsed: elapsed
        ) {
        case .handOffFocus:
            let application = attempt.application
            focus.returnFocus(to: application) { [weak self] in
                guard let self else { return }
                Self.log.debug("Typing ⌘V \(ProcessInfo.processInfo.systemUptime - started)s after the paste began.")
                self.postKey(VirtualKey.v, flags: .maskCommand)
                // The keystroke needs a moment to land before anything else takes focus.
                if self.focus.didRecover {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { self.onFocusConflict?() }
                }
            }
        case .retry(let delay):
            if !isFrontmost, elapsed - attempt.lastActivation >= PasteSequence.activationInterval {
                attempt.lastActivation = elapsed
                Self.log.debug("Asking the target application to activate.")
                attempt.application?.activate(options: [])
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                self?.step(attempt)
            }
        case .giveUp:
            Self.log.error("Not pasting: the target application was not ready after \(elapsed)s. The entry is still on the clipboard.")
        }
    }

    private static func isFrontmost(_ application: NSRunningApplication) -> Bool {
        !application.isTerminated
            && NSWorkspace.shared.frontmostApplication?.processIdentifier == application.processIdentifier
    }

    /// Whether the keys that can trigger a paste are no longer physically held down:
    /// its own key, and every modifier ⌘V does not need. ⌘ may stay down, since ⌘V
    /// needs it. The HID state is used on purpose: a simulated key press does not count
    /// as a pressed key. Its modifier flags do carry over on macOS 13 — after a posted
    /// ⇧⌘V the ⇧ flag stays set for about two seconds — which is one more reason for
    /// `PasteSequence.releaseWait` to bound the wait.
    private static var shortcutKeysAreReleased: Bool {
        let held = CGEventSource.flagsState(.hidSystemState)
        let unwanted: CGEventFlags = [.maskControl, .maskAlternate, .maskShift]
        let vIsDown = CGEventSource.keyState(.hidSystemState, key: CGKeyCode(VirtualKey.v))
        return held.intersection(unwanted).isEmpty && !vIsDown
    }

    /// Types `key` with `flags`, as if pressed on the keyboard.
    func postKey(_ key: UInt16, flags: CGEventFlags) {
        let source = CGEventSource(stateID: .combinedSessionState)
        source?.localEventsSuppressionInterval = 0
        guard let keyDown = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(key), keyDown: true),
              let keyUp = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(key), keyDown: false)
        else { return }
        keyDown.flags = flags
        keyUp.flags = flags
        keyDown.post(tap: .cghidEventTap)
        keyUp.post(tap: .cghidEventTap)
    }
}

enum LaunchAtLogin {
    static var isEnabled: Bool {
        SMAppService.mainApp.status == .enabled
    }

    static func setEnabled(_ enabled: Bool) throws {
        if enabled {
            try SMAppService.mainApp.register()
        } else {
            try SMAppService.mainApp.unregister()
        }
    }
}

/// Quick Look previews for entries. Text is previewed through temporary files.
@MainActor
final class QuickLookController: NSObject, @preconcurrency QLPreviewPanelDataSource, QLPreviewPanelDelegate {
    private var previewURL: URL?

    nonisolated static func previewURL(for item: ClipItem, full: ClipItem?, store: ClipStore) -> URL? {
        switch item.kind {
        case .image:
            return store.imageURL(for: item)
        case .file:
            guard let path = item.filePaths.first, FileManager.default.fileExists(atPath: path) else { return nil }
            return URL(fileURLWithPath: path)
        case .link:
            return nil
        case .text, .richText, .color:
            let directory = FileManager.default.temporaryDirectory.appending(path: "pasteit-preview", directoryHint: .isDirectory)
            try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            if let rtf = full?.rtf {
                let url = directory.appending(path: UUID().uuidString).appendingPathExtension("rtf")
                if (try? rtf.write(to: url)) != nil { return url }
            }
            let url = directory.appending(path: UUID().uuidString).appendingPathExtension("txt")
            return (try? Data(item.text.utf8).write(to: url)) == nil ? nil : url
        }
    }

    func show(_ url: URL) {
        previewURL = url
        guard let panel = QLPreviewPanel.shared() else { return }
        panel.dataSource = self
        panel.delegate = self
        NSApp.activate(ignoringOtherApps: true)
        panel.reloadData()
        panel.makeKeyAndOrderFront(nil)
    }

    func numberOfPreviewItems(in panel: QLPreviewPanel) -> Int {
        previewURL == nil ? 0 : 1
    }

    func previewPanel(_ panel: QLPreviewPanel, previewItemAt index: Int) -> QLPreviewItem? {
        previewURL as NSURL?
    }
}
