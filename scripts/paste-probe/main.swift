// A target application for exercising ClipDeck's direct paste.
//
// It shows a window with a text view, brings itself to the front and writes to a log
// what happens to it: when it gets and loses keyboard focus, when it receives ⌘V (and
// from which process), and when text is pasted. Together with ClipDeck's `--paste-probe`
// mode it checks the whole paste sequence without touching the mouse or keyboard:
//
//   ./scripts/paste-probe/build.sh
//   open -n build/PasteProbe.app --args --log /tmp/paste-probe.log --copy probe --life 30
//   ClipDeck.app/Contents/MacOS/ClipDeck --paste-probe --paste-probe-shortcut &
//   grep -E "⌘V|pasted" /tmp/paste-probe.log      # both must show up
//
// `--paste-probe-shortcut` opens the panel with the real shortcut, so it also wakes
// every other tool that listens for it. ClipDeck only pastes into this app, and its
// probe mode keeps its history in a temporary directory.
//
// The log never contains typed or pasted text — only whether a paste happened — because
// whatever the user types while this window is in front ends up here.
import AppKit

func argument(_ name: String) -> String? {
    let arguments = CommandLine.arguments
    guard let index = arguments.firstIndex(of: name), arguments.indices.contains(index + 1) else { return nil }
    return arguments[index + 1]
}

final class Log {
    private let handle: FileHandle
    private let start = CACurrentMediaTime()

    init(path: String) {
        FileManager.default.createFile(atPath: path, contents: nil)
        handle = FileHandle(forWritingAtPath: path)!
    }

    func write(_ message: String) {
        let line = String(format: "+%7.3fs  %@\n", CACurrentMediaTime() - start, message)
        handle.write(Data(line.utf8))
    }
}

final class Probe: NSObject, NSApplicationDelegate, NSWindowDelegate, NSTextViewDelegate {
    private let log: Log
    private var window: NSWindow!
    private var textView: NSTextView!
    private var wasEmpty = true

    init(log: Log) {
        self.log = log
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // AppKit routes ⌘V through the menu's key equivalents; without an Edit menu a
        // target never pastes, unlike every real application.
        let edit = NSMenu(title: "Edit")
        for (title, action, key) in [
            ("Cut", "cut:", "x"), ("Copy", "copy:", "c"), ("Paste", "paste:", "v"), ("Select All", "selectAll:", "a"),
        ] as [(String, String, String)] {
            let item = NSMenuItem(title: title, action: Selector((action)), keyEquivalent: key)
            item.keyEquivalentModifierMask = [.command]
            edit.addItem(item)
        }
        let menu = NSMenu(title: "Main")
        menu.addItem(NSMenuItem(title: "PasteProbe", action: nil, keyEquivalent: "").then { $0.submenu = edit })
        NSApp.mainMenu = menu

        let rect = NSRect(x: 300, y: 300, width: 420, height: 160)
        window = NSWindow(contentRect: rect, styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.title = "PasteProbe"
        window.delegate = self
        let scroll = NSScrollView(frame: rect)
        textView = NSTextView(frame: rect)
        textView.delegate = self
        textView.isRichText = false
        scroll.documentView = textView
        window.contentView = scroll
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(textView)

        // Only ⌘V is relevant here; anything else typed while this window is in front
        // is the user's own input.
        NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp]) { [log, window] event in
            guard event.keyCode == 9, event.modifierFlags.contains(.command), event.window === window else { return event }
            var source = "an unknown process"
            if let cg = event.cgEvent {
                source = "pid \(cg.getIntegerValueField(.eventSourceUnixProcessID))"
            }
            log.write("\(event.type == .keyDown ? "⌘V down" : "⌘V up") from \(source)")
            return event
        }

        if let text = argument("--copy") {
            let item = NSPasteboardItem()
            item.setString(text, forType: .string)
            NSPasteboard.general.clearContents()
            NSPasteboard.general.writeObjects([item])
        }
        NSApp.activate(ignoringOtherApps: true)
        log.write("launched pid=\(ProcessInfo.processInfo.processIdentifier)")

        if let life = argument("--life"), let seconds = TimeInterval(life) {
            DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { NSApp.terminate(nil) }
        }
    }

    func windowDidBecomeKey(_ notification: Notification) { log.write("got keyboard focus") }
    func windowDidResignKey(_ notification: Notification) { log.write("lost keyboard focus") }
    func applicationDidResignActive(_ notification: Notification) { log.write("resigned active") }
    func applicationDidBecomeActive(_ notification: Notification) { log.write("became active") }

    func textDidChange(_ notification: Notification) {
        let empty = textView.string.isEmpty
        // One change from empty to non-empty is a paste; deletions back to empty reset it.
        if empty { wasEmpty = true } else if wasEmpty { log.write("pasted \(textView.string.count) characters"); wasEmpty = false }
    }
}

extension NSMenuItem {
    func then(_ configure: (NSMenuItem) -> Void) -> NSMenuItem {
        configure(self)
        return self
    }
}

let application = NSApplication.shared
let delegate = Probe(log: Log(path: argument("--log") ?? "/tmp/paste-probe.log"))
application.delegate = delegate
application.run()
