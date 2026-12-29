import AppKit
import PasteItCore
import SwiftUI

/// Pure AppKit lifecycle: the app is a menu bar agent, so there is no main window and
/// the Settings window is created on demand.
@main
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let controller = AppController()
    private var settingsWindow: NSWindow?

    static func main() {
        let application = NSApplication.shared
        let delegate = AppDelegate()
        application.delegate = delegate
        application.setActivationPolicy(.accessory)
        application.run()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        controller.start()
    }

    func applicationWillTerminate(_ notification: Notification) {
        controller.shutdown()
    }

    @discardableResult
    func showSettings(initialTab tab: SettingsView.Tab = .general) -> NSWindow {
        let window: NSWindow
        if let settingsWindow {
            window = settingsWindow
        } else {
            let root = SettingsView(initialTab: tab)
                .environmentObject(controller)
                .environmentObject(controller.settings)
            window = NSWindow(contentViewController: NSHostingController(rootView: root))
            window.title = L("settings.title")
            window.styleMask = [.titled, .closable]
            window.isReleasedWhenClosed = false
            // The frame goes to the standard defaults whatever `--defaults-suite` says.
            if !controller.isolatesPreferences {
                window.setFrameAutosaveName("PasteItSettingsWindow")
            }
            window.center()
            settingsWindow = window
        }
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        return window
    }
}

/// Example entries for the `--ui-snapshot` debug mode.
enum SampleData {
    @MainActor
    static func seed(store: ClipStore) {
        let now = Date.now
        let finder = ("com.apple.finder", "Finder")
        let terminal = ("com.apple.Terminal", "Terminal")
        let notes = ("com.apple.Notes", "备忘录")
        let safari = ("com.apple.Safari", "Safari")
        let xcode = ("com.apple.dt.Xcode", "Xcode")

        func add(_ draft: ClipDraft, from app: (String, String), secondsAgo: TimeInterval) {
            _ = try? store.upsert(draft, sourceBundleID: app.0, sourceName: app.1, at: now.addingTimeInterval(-secondsAgo))
        }

        add(ClipDraft(kind: .text, text: "swift build -c release --product PasteIt"), from: terminal, secondsAgo: 42)
        add(ClipDraft(kind: .richText, text: "会议纪要：下周一 10:00 评审剪贴板工具的交互稿，请提前准备可点击的原型。", rtf: rtf("会议纪要：下周一 10:00 评审剪贴板工具的交互稿，请提前准备可点击的原型。")), from: notes, secondsAgo: 95)
        add(ClipDraft(kind: .link, text: "https://developer.apple.com/documentation/appkit/nspasteboard", link: "https://developer.apple.com/documentation/appkit/nspasteboard"), from: safari, secondsAgo: 180)
        add(ClipDraft(kind: .color, text: "#5B6CFF", colorHex: "#5B6CFF"), from: xcode, secondsAgo: 260)
        add(ClipDraft(kind: .text, text: """
        The quick brown fox jumps over the lazy dog.
        Pack my box with five dozen liquor jugs.
        How vexingly quick daft zebras jump!
        Sphinx of black quartz, judge my vow.
        """), from: safari, secondsAgo: 420)
        add(ClipDraft(kind: .image, text: "", imageData: gradientPNG), from: ("com.apple.Preview", "预览"), secondsAgo: 600)
        add(ClipDraft(kind: .text, text: "git rebase -i HEAD~3"), from: terminal, secondsAgo: 900)
        add(ClipDraft(kind: .richText, text: "感谢你的Review，我已经按意见改好了，可以再看看吗？", rtf: rtf("感谢你的Review，我已经按意见改好了，可以再看看吗？")), from: ("com.tencent.xinWeChat", "微信"), secondsAgo: 1500)
        add(ClipDraft(kind: .file, text: "季度报告.pdf", filePaths: [samplePDF.path]), from: finder, secondsAgo: 2400)
        add(ClipDraft(kind: .text, text: "let recorder = ShortcutRecorderControl()\nrecorder.onChange = { shortcut in\n    settings.activateShortcut = shortcut\n}"), from: xcode, secondsAgo: 3600)
        add(ClipDraft(kind: .text, text: "⌥⌘← / ⌥⌘→"), from: notes, secondsAgo: 7200)

        if let snippet = try? store.createTextItem("npm run build && npm test"),
           let link = try? store.fetchPage(ClipQuery(kind: .link), limit: 1, offset: 0).first,
           let board = try? store.createPinboard(name: "常用命令") {
            try? store.pin(itemIDs: [snippet.id, link.id], to: board.id)
        }
        if let first = try? store.fetchPage(ClipQuery(), limit: 2, offset: 0) {
            try? store.pushToStack(itemIDs: first.map(\.id))
        }
    }

    private static func rtf(_ string: String) -> Data? {
        try? NSAttributedString(string: string, attributes: [.font: NSFont.systemFont(ofSize: 13)]).data(
            from: NSRange(location: 0, length: string.count),
            documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf]
        )
    }

    private static var gradientPNG: Data {
        let size = NSSize(width: 640, height: 400)
        let image = NSImage(size: size)
        image.lockFocus()
        NSGradient(colors: [NSColor(srgbRed: 0.20, green: 0.30, blue: 0.88, alpha: 1), NSColor(srgbRed: 0.58, green: 0.30, blue: 0.94, alpha: 1)])?
            .draw(in: NSRect(origin: .zero, size: size), angle: -60)
        NSColor.white.withAlphaComponent(0.85).setFill()
        NSBezierPath(roundedRect: NSRect(x: 70, y: 110, width: 500, height: 180), xRadius: 24, yRadius: 24).fill()
        image.unlockFocus()
        guard let tiff = image.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff) else { return Data() }
        return rep.representation(using: .png, properties: [:]) ?? Data()
    }

    private static var samplePDF: URL {
        let url = FileManager.default.temporaryDirectory.appending(path: "pasteit-sample.pdf")
        if !FileManager.default.fileExists(atPath: url.path) {
            var mediaBox = CGRect(x: 0, y: 0, width: 300, height: 400)
            if let context = CGContext(url as CFURL, mediaBox: &mediaBox, nil) {
                context.beginPDFPage(nil)
                context.setFillColor(NSColor.white.cgColor)
                context.fill(mediaBox)
                context.setFillColor(NSColor.systemIndigo.cgColor)
                context.fill(CGRect(x: 40, y: 300, width: 220, height: 60))
                context.fill(CGRect(x: 40, y: 60, width: 220, height: 200))
                context.endPDFPage()
                context.closePDF()
            }
        }
        return url
    }
}
