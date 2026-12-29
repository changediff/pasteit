import AppKit
import Testing
@testable import PasteItCore

/// End-to-end tests for the capture path: pasteboard → snapshot → policy → store.
@Suite final class ClipboardCaptureTests {
    /// Every test gets its own instance, and with it a database of its own.
    private let directory: URL
    private let store: ClipStore
    private let pipeline: ClipboardCapturePipeline
    private let reader = PasteboardReader()
    private let source = ClipboardSource(bundleID: "com.example.Notes", name: "Notes")

    init() throws {
        directory = FileManager.default.temporaryDirectory.appending(path: "PasteItTests-\(UUID().uuidString)")
        store = try ClipStore(directory: directory)
        pipeline = ClipboardCapturePipeline(store: store)
    }

    deinit {
        try? FileManager.default.removeItem(at: directory)
    }

    private func makePasteboard() -> NSPasteboard {
        NSPasteboard(name: .init("PasteItTests-\(UUID().uuidString)"))
    }

    private func process(_ pasteboard: NSPasteboard, policy: ClipboardPrivacyPolicy = ClipboardPrivacyPolicy(),
                         source: ClipboardSource? = nil, addToStack: Bool = false, secureInput: Bool = false) -> ClipboardCapturePipeline.Outcome {
        pipeline.process(reader.snapshot(pasteboard), policy: policy, source: source, addToStack: addToStack, isSecureInputActive: secureInput)
    }

    @Test
    func storesCopiedTextWithItsSource() throws {
        let pasteboard = makePasteboard()
        pasteboard.setString("hello from Notes", forType: .string)

        guard case .stored(let id) = process(pasteboard, source: source) else {
            Issue.record("expected the copy to be stored")
            return
        }
        let stored = try store.fullItem(id: id)
        let item = try #require(stored)
        #expect(item.text == "hello from Notes")
        #expect(item.kind == .text)
        #expect(item.sourceBundleID == "com.example.Notes")
        #expect(item.sourceName == "Notes")
    }

    @Test
    func snapshotSurvivesUntilResolvedOffTheMainThread() throws {
        let pasteboard = makePasteboard()
        let tiff = try #require(NSImage(data: TestFixtures.png(width: 6, height: 4))?.tiffRepresentation)
        pasteboard.setData(tiff, forType: .tiff)

        // Take the snapshot, then wipe the pasteboard before resolving: a later copy must
        // never leak into an earlier one.
        let snapshot = try #require(reader.snapshot(pasteboard))
        pasteboard.clearContents()
        pasteboard.setString("a later copy", forType: .string)

        let outcome = pipeline.process(snapshot, policy: ClipboardPrivacyPolicy(), source: nil, addToStack: false, isSecureInputActive: false)
        guard case .stored(let id) = outcome else { Issue.record("expected the snapshot to be stored"); return }
        let stored = try store.fullItem(id: id)
        let item = try #require(stored)
        #expect(item.kind == .image)
        let file = try #require(store.imageURL(for: item))
        let png = try #require(try? Data(contentsOf: file))
        #expect(png.prefix(4) == Data([0x89, 0x50, 0x4E, 0x47]), "TIFF was converted to PNG in the background")
    }

    @Test
    func privacyPolicySkipsConfidentialContent() throws {
        let pasteboard = makePasteboard()
        pasteboard.declareTypes([.string, ClipboardPrivacyPolicy.concealedType], owner: nil)
        pasteboard.setString("s3cret", forType: .string)

        #expect(process(pasteboard, source: source) == .skipped(.confidential))
        #expect(try store.historyCount() == 0, "skipped content is never written")
    }

    @Test
    func skipsIgnoredApplicationsAndSkippedKinds() {
        let pasteboard = makePasteboard()
        pasteboard.setString("hello", forType: .string)
        let policy = ClipboardPrivacyPolicy(ignoredBundleIDs: ["com.example.Notes"], skippedKinds: [.text])
        #expect(process(pasteboard, policy: policy, source: source) == .skipped(.ignoredApp))

        let otherSource = ClipboardSource(bundleID: "com.example.Terminal", name: "Terminal")
        #expect(process(pasteboard, policy: policy, source: otherSource) == .skipped(.ignoredKind))
        #expect(process(pasteboard, policy: policy, source: nil) == .skipped(.ignoredKind), "unknown sources still obey the kind filter")
    }

    @Test
    func secureInputOnlyBlocksText() {
        let text = makePasteboard()
        text.setString("typed into a password field", forType: .string)
        #expect(process(text, secureInput: true) == .skipped(.secureInput))

        let image = makePasteboard()
        image.setData(TestFixtures.png(), forType: .png)
        guard case .stored = process(image, secureInput: true) else { Issue.record("images are fine while secure input is on"); return }
    }

    @Test
    func unreadableContentIsReportedNotStored() throws {
        #expect(process(makePasteboard()) == .unreadable)
        #expect(pipeline.process(nil, policy: ClipboardPrivacyPolicy(), source: nil, addToStack: false, isSecureInputActive: false) == .unreadable)

        let unknown = makePasteboard()
        unknown.setData(Data([0x00, 0x01, 0x02]), forType: .init("com.example.opaque"))
        #expect(process(unknown) == .unreadable)
        #expect(try store.historyCount() == 0)
    }

    @Test
    func stackModeAlsoQueuesTheEntry() throws {
        let pasteboard = makePasteboard()
        pasteboard.setString("queued", forType: .string)
        guard case .stored(let id) = process(pasteboard, source: source, addToStack: true) else {
            Issue.record("expected the copy to be stored")
            return
        }
        #expect(try store.stackItems().map(\.id) == [id])
    }

    @Test
    func repeatedCopiesDoNotDuplicateEntries() throws {
        let pasteboard = makePasteboard()
        for _ in 0..<3 {
            pasteboard.setString("same text", forType: .string)
            _ = process(pasteboard, source: source)
        }
        #expect(try store.historyCount() == 1)
    }

    // MARK: - Monitor

    /// Real applications start a new pasteboard generation with `clearContents()`,
    /// `declareTypes` or `writeObjects`; only then does `changeCount` advance.
    @Test
    func monitorReportsEachPasteboardChangeOnce() {
        let pasteboard = makePasteboard()
        let monitor = ClipboardMonitor(pasteboard: pasteboard)
        var changes = 0
        monitor.onChange = { _ in changes += 1 }

        #expect(!monitor.checkNow(), "nothing has changed yet")

        pasteboard.clearContents()
        pasteboard.setString("first", forType: .string)
        #expect(monitor.checkNow())
        #expect(!monitor.checkNow(), "the same change is not reported twice")

        pasteboard.clearContents()
        pasteboard.setString("ours", forType: .string)
        monitor.markSynced()
        #expect(!monitor.checkNow(), "our own writes are ignored")

        pasteboard.declareTypes([.string], owner: nil)
        pasteboard.setString("second", forType: .string)
        #expect(monitor.checkNow())
        #expect(changes == 2)
    }
}
