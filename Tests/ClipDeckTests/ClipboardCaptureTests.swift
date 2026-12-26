import AppKit
import XCTest
@testable import ClipDeckCore

/// End-to-end tests for the capture path: pasteboard → snapshot → policy → store.
final class ClipboardCaptureTests: XCTestCase {
    private var directory: URL!
    private var store: ClipStore!
    private var pipeline: ClipboardCapturePipeline!
    private let reader = PasteboardReader()
    private let source = ClipboardSource(bundleID: "com.example.Notes", name: "Notes")

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appending(path: "ClipDeckTests-\(UUID().uuidString)")
        store = try ClipStore(directory: directory)
        pipeline = ClipboardCapturePipeline(store: store)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    private func makePasteboard() -> NSPasteboard {
        NSPasteboard(name: .init("ClipDeckTests-\(UUID().uuidString)"))
    }

    private func process(_ pasteboard: NSPasteboard, policy: ClipboardPrivacyPolicy = ClipboardPrivacyPolicy(),
                         source: ClipboardSource? = nil, addToStack: Bool = false, secureInput: Bool = false) -> ClipboardCapturePipeline.Outcome {
        pipeline.process(reader.snapshot(pasteboard), policy: policy, source: source, addToStack: addToStack, isSecureInputActive: secureInput)
    }

    func testStoresCopiedTextWithItsSource() throws {
        let pasteboard = makePasteboard()
        pasteboard.setString("hello from Notes", forType: .string)

        guard case .stored(let id) = process(pasteboard, source: source) else {
            return XCTFail("expected the copy to be stored")
        }
        let item = try XCTUnwrap(store.fullItem(id: id))
        XCTAssertEqual(item.text, "hello from Notes")
        XCTAssertEqual(item.kind, .text)
        XCTAssertEqual(item.sourceBundleID, "com.example.Notes")
        XCTAssertEqual(item.sourceName, "Notes")
    }

    func testSnapshotSurvivesUntilResolvedOffTheMainThread() throws {
        let pasteboard = makePasteboard()
        let tiff = try XCTUnwrap(NSImage(data: TestFixtures.png(width: 6, height: 4))?.tiffRepresentation)
        pasteboard.setData(tiff, forType: .tiff)

        // Take the snapshot, then wipe the pasteboard before resolving: a later copy must
        // never leak into an earlier one.
        let snapshot = try XCTUnwrap(reader.snapshot(pasteboard))
        pasteboard.clearContents()
        pasteboard.setString("a later copy", forType: .string)

        let outcome = pipeline.process(snapshot, policy: ClipboardPrivacyPolicy(), source: nil, addToStack: false, isSecureInputActive: false)
        guard case .stored(let id) = outcome else { return XCTFail("expected the snapshot to be stored") }
        let item = try XCTUnwrap(store.fullItem(id: id))
        XCTAssertEqual(item.kind, .image)
        XCTAssertEqual(try XCTUnwrap(store.imageURL(for: item).flatMap { try? Data(contentsOf: $0) }).prefix(4),
                       Data([0x89, 0x50, 0x4E, 0x47]), "TIFF was converted to PNG in the background")
    }

    func testPrivacyPolicySkipsConfidentialContent() {
        let pasteboard = makePasteboard()
        pasteboard.declareTypes([.string, ClipboardPrivacyPolicy.concealedType], owner: nil)
        pasteboard.setString("s3cret", forType: .string)

        XCTAssertEqual(process(pasteboard, source: source), .skipped(.confidential))
        XCTAssertEqual(try store.historyCount(), 0, "skipped content is never written")
    }

    func testSkipsIgnoredApplicationsAndSkippedKinds() {
        let pasteboard = makePasteboard()
        pasteboard.setString("hello", forType: .string)
        let policy = ClipboardPrivacyPolicy(ignoredBundleIDs: ["com.example.Notes"], skippedKinds: [.text])
        XCTAssertEqual(process(pasteboard, policy: policy, source: source), .skipped(.ignoredApp))

        let otherSource = ClipboardSource(bundleID: "com.example.Terminal", name: "Terminal")
        XCTAssertEqual(process(pasteboard, policy: policy, source: otherSource), .skipped(.ignoredKind))
        XCTAssertEqual(process(pasteboard, policy: policy, source: nil), .skipped(.ignoredKind), "unknown sources still obey the kind filter")
    }

    func testSecureInputOnlyBlocksText() {
        let text = makePasteboard()
        text.setString("typed into a password field", forType: .string)
        XCTAssertEqual(process(text, secureInput: true), .skipped(.secureInput))

        let image = makePasteboard()
        image.setData(TestFixtures.png(), forType: .png)
        guard case .stored = process(image, secureInput: true) else { return XCTFail("images are fine while secure input is on") }
    }

    func testUnreadableContentIsReportedNotStored() throws {
        XCTAssertEqual(process(makePasteboard()), .unreadable)
        XCTAssertEqual(pipeline.process(nil, policy: ClipboardPrivacyPolicy(), source: nil, addToStack: false, isSecureInputActive: false), .unreadable)

        let unknown = makePasteboard()
        unknown.setData(Data([0x00, 0x01, 0x02]), forType: .init("com.example.opaque"))
        XCTAssertEqual(process(unknown), .unreadable)
        XCTAssertEqual(try store.historyCount(), 0)
    }

    func testStackModeAlsoQueuesTheEntry() throws {
        let pasteboard = makePasteboard()
        pasteboard.setString("queued", forType: .string)
        guard case .stored(let id) = process(pasteboard, source: source, addToStack: true) else {
            return XCTFail("expected the copy to be stored")
        }
        XCTAssertEqual(try store.stackItems().map(\.id), [id])
    }

    func testRepeatedCopiesDoNotDuplicateEntries() throws {
        let pasteboard = makePasteboard()
        for _ in 0..<3 {
            pasteboard.setString("same text", forType: .string)
            _ = process(pasteboard, source: source)
        }
        XCTAssertEqual(try store.historyCount(), 1)
    }

    // MARK: - Monitor

    /// Real applications start a new pasteboard generation with `clearContents()`,
    /// `declareTypes` or `writeObjects`; only then does `changeCount` advance.
    func testMonitorReportsEachPasteboardChangeOnce() {
        let pasteboard = makePasteboard()
        let monitor = ClipboardMonitor(pasteboard: pasteboard)
        var changes = 0
        monitor.onChange = { _ in changes += 1 }

        XCTAssertFalse(monitor.checkNow(), "nothing has changed yet")

        pasteboard.clearContents()
        pasteboard.setString("first", forType: .string)
        XCTAssertTrue(monitor.checkNow())
        XCTAssertFalse(monitor.checkNow(), "the same change is not reported twice")

        pasteboard.clearContents()
        pasteboard.setString("ours", forType: .string)
        monitor.markSynced()
        XCTAssertFalse(monitor.checkNow(), "our own writes are ignored")

        pasteboard.declareTypes([.string], owner: nil)
        pasteboard.setString("second", forType: .string)
        XCTAssertTrue(monitor.checkNow())
        XCTAssertEqual(changes, 2)
    }
}
