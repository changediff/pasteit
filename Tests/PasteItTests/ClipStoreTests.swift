import AppKit
import Testing
@testable import PasteItCore

@Suite final class ClipStoreTests {
    /// Every test gets its own instance, and with it a database of its own.
    private let directory: URL
    private let store: ClipStore

    init() throws {
        directory = FileManager.default.temporaryDirectory.appending(path: "PasteItTests-\(UUID().uuidString)")
        store = try ClipStore(directory: directory)
    }

    deinit {
        try? FileManager.default.removeItem(at: directory)
    }

    private func date(_ seconds: TimeInterval) -> Date {
        Date(timeIntervalSince1970: seconds)
    }

    private func add(_ text: String, at seconds: TimeInterval, source: String? = "Finder") throws -> ClipItem {
        try store.upsert(
            ClipDraft(kind: .text, text: text),
            sourceBundleID: source.map { "com.example.\($0)" },
            sourceName: source,
            at: date(seconds)
        )
    }

    // MARK: - Upsert & de-duplication

    @Test
    func upsertStoresSourceAndTimestamps() throws {
        let item = try add("hello", at: 1000, source: "Finder")

        let page = try store.fetchPage(ClipQuery())
        #expect(page.count == 1)
        #expect(page[0].id == item.id)
        #expect(page[0].text == "hello")
        #expect(page[0].sourceBundleID == "com.example.Finder")
        #expect(page[0].sourceName == "Finder")
        #expect(abs(page[0].firstCopied.timeIntervalSince1970 - 1000) < 0.001)
        #expect(abs(page[0].lastCopied.timeIntervalSince1970 - 1000) < 0.001)
        #expect(!page[0].isPinned)
    }

    @Test
    func recopyingSameTextMovesItToTheTopWithoutDuplicating() throws {
        let hello = try add("hello", at: 1000)
        let other = try add("other", at: 2000)
        let bumped = try add("hello", at: 3000, source: "Terminal")

        let page = try store.fetchPage(ClipQuery())
        #expect(page.map(\.id) == [hello.id, other.id])
        #expect(bumped.id == hello.id)
        #expect(bumped.sourceName == "Terminal")
        #expect(abs(bumped.firstCopied.timeIntervalSince1970 - 1000) < 0.001)
        #expect(abs(bumped.lastCopied.timeIntervalSince1970 - 3000) < 0.001)
        #expect(try store.historyCount() == 2)
    }

    @Test
    func plainAndRichCopiesOfTheSameTextShareOneEntry() throws {
        let rtf = try NSAttributedString(string: "title").data(
            from: NSRange(location: 0, length: 5), documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf]
        )
        _ = try store.upsert(ClipDraft(kind: .richText, text: "title", rtf: rtf), sourceBundleID: nil, sourceName: nil, at: date(1000))
        let plain = try store.upsert(ClipDraft(kind: .text, text: "title"), sourceBundleID: nil, sourceName: nil, at: date(2000))

        #expect(try store.historyCount() == 1)
        #expect(plain.kind == .text)
        #expect(try store.fullItem(id: plain.id)?.rtf == nil, "latest copy replaces the stored flavors")
    }

    @Test
    func listQueriesSkipRichPayloadsButFullItemLoadsThem() throws {
        let rtf = try NSAttributedString(string: "title").data(
            from: NSRange(location: 0, length: 5), documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf]
        )
        let item = try store.upsert(ClipDraft(kind: .richText, text: "title", rtf: rtf, html: Data("<b>title</b>".utf8)), sourceBundleID: nil, sourceName: nil)

        #expect(try store.fetchPage(ClipQuery())[0].rtf == nil)
        #expect(try store.fullItem(id: item.id)?.rtf == rtf)
        #expect(try store.fullItem(id: item.id)?.html == Data("<b>title</b>".utf8))
        #expect(try store.fullItems(ids: [item.id, 999, item.id]).count == 2, "missing ids are dropped, order preserved")
    }

    // MARK: - Search & filters

    @Test
    func searchMatchesContentIncludingCJKAndSourceApplication() throws {
        _ = try add("Quarterly report", at: 1000, source: "Notes")
        _ = try add("会议纪要 第三季度", at: 2000, source: "Mail")
        _ = try add("unrelated", at: 3000, source: "Safari")

        #expect(try store.fetchPage(ClipQuery(search: "quarter")).map(\.text) == ["Quarterly report"])
        #expect(try store.fetchPage(ClipQuery(search: "会议")).map(\.text) == ["会议纪要 第三季度"])
        #expect(try store.fetchPage(ClipQuery(search: "mail")).map(\.text) == ["会议纪要 第三季度"])
        #expect(try store.fetchPage(ClipQuery(search: "   ")).count == 3, "blank search matches everything")
    }

    @Test
    func searchTreatsPercentAndUnderscoreLiterally() throws {
        _ = try add("progress 100%", at: 1000)
        _ = try add("progress 100x", at: 2000)
        _ = try add("snake_case", at: 3000)

        #expect(try store.fetchPage(ClipQuery(search: "100%")).map(\.text) == ["progress 100%"])
        #expect(try store.fetchPage(ClipQuery(search: "snake_case")).map(\.text) == ["snake_case"])
    }

    @Test
    func filtersByKindSourceAndDate() throws {
        let text = try add("text", at: 1000, source: "Notes")
        let link = try store.upsert(ClipDraft(kind: .link, text: "https://example.com", link: "https://example.com"), sourceBundleID: "com.example.Safari", sourceName: "Safari", at: date(2000))
        _ = try store.upsert(ClipDraft(kind: .color, text: "#FF0000", colorHex: "#FF0000"), sourceBundleID: "com.example.Xcode", sourceName: "Xcode", at: date(3000))

        #expect(try store.fetchPage(ClipQuery(kind: .link)).map(\.id) == [link.id])
        #expect(try store.fetchPage(ClipQuery(sourceBundleID: "com.example.Notes")).map(\.id) == [text.id])
        #expect(try store.fetchPage(ClipQuery(minDate: date(2500))).count == 1)
    }

    @Test
    func pagingReturnsDisjointPages() throws {
        for index in 0..<25 {
            _ = try add("item \(index)", at: TimeInterval(1000 + index))
        }
        let first = try store.fetchPage(ClipQuery(), limit: 10, offset: 0)
        let second = try store.fetchPage(ClipQuery(), limit: 10, offset: 10)
        #expect(first.first?.text == "item 24", "newest first")
        #expect(first.count == 10)
        #expect(second.count == 10)
        #expect(Set(first.map(\.id)).isDisjoint(with: second.map(\.id)))
    }

    // MARK: - Pinboards

    @Test
    func pinningRemovesFromHistoryAndUnpinningRestores() throws {
        let item = try add("keep me", at: 1000)
        let board = try store.createPinboard(name: "Work")
        try store.pin(itemIDs: [item.id], to: board.id)

        #expect(try store.fullItem(id: item.id)?.isPinned == true)
        #expect(try store.historyCount() == 0)
        #expect(try store.fetchPage(ClipQuery()).count == 0)
        #expect(try store.fetchPage(ClipQuery(pinboardID: board.id)).map(\.id) == [item.id])
        #expect((try store.pinboards().first { $0.id == board.id }?.itemCount) == 1)

        try store.unpin(itemIDs: [item.id], from: board.id)
        #expect(try store.fetchPage(ClipQuery()).map(\.id) == [item.id])
    }

    @Test
    func deletingPinboardKeepsEntriesInHistory() throws {
        let item = try add("keep me", at: 1000)
        let board = try store.createPinboard(name: "Work")
        try store.pin(itemIDs: [item.id], to: board.id)
        try store.deletePinboard(id: board.id)

        #expect(try store.pinboards().isEmpty)
        #expect(try store.fetchPage(ClipQuery()).map(\.id) == [item.id])
    }

    @Test
    func pinboardRejectsBlankNames() throws {
        #expect(throws: (any Error).self) { try store.createPinboard(name: "   ") }
        let board = try store.createPinboard(name: "  Work  ")
        #expect(board.name == "Work")
    }

    @Test
    func entriesCanBePinnedToSeveralBoards() throws {
        let item = try add("shared", at: 1000)
        let a = try store.createPinboard(name: "A")
        let b = try store.createPinboard(name: "B")
        try store.pin(itemIDs: [item.id], to: a.id)
        try store.pin(itemIDs: [item.id], to: b.id)
        #expect(Set(try store.pinboardIDs(containing: item.id)) == [a.id, b.id])

        try store.unpin(itemIDs: [item.id], from: a.id)
        try store.unpin(itemIDs: [item.id], from: b.id)
        #expect(try store.historyCount() == 1)
    }

    @Test
    func pinboardsTakeTurnsOnThePalette() throws {
        let first = try store.createPinboard(name: "A")
        let second = try store.createPinboard(name: "B")
        #expect([first.colorIndex, second.colorIndex] == [0, 1] as [Int])
        #expect(try store.pinboards().map(\.colorIndex) == [0, 1], "the color survives a reload")

        try store.deletePinboard(id: second.id)
        #expect(try store.createPinboard(name: "C").colorIndex == 1, "takes the color after the highest one still in use")
        for index in 0..<7 {
            let color = try store.createPinboard(name: "P\(index)").colorIndex
            #expect((0..<Pinboard.colorCount).contains(color), Comment(rawValue: "color \(color) is outside the palette"))
        }
    }

    @Test
    func databaseFromAnOlderBuildGainsTheColorColumn() throws {
        // Recreate, the way the previous build left it, a database without the color column.
        try FileManager.default.removeItem(at: directory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let legacy = try SQLiteDatabase(path: directory.appending(path: "clipboard.sqlite").path)
        try legacy.execute("""
            CREATE TABLE items (
                id INTEGER PRIMARY KEY AUTOINCREMENT, content_hash TEXT NOT NULL UNIQUE, kind TEXT NOT NULL,
                text TEXT NOT NULL, link TEXT, rtf BLOB, html BLOB, image_file TEXT, file_paths TEXT, color_hex TEXT,
                source_bundle TEXT, source_name TEXT, first_copied REAL NOT NULL, last_copied REAL NOT NULL);
            CREATE TABLE pinboards (id INTEGER PRIMARY KEY AUTOINCREMENT, name TEXT NOT NULL, created_at REAL NOT NULL);
            CREATE TABLE pins (
                pinboard_id INTEGER NOT NULL REFERENCES pinboards(id) ON DELETE CASCADE,
                item_id INTEGER NOT NULL REFERENCES items(id) ON DELETE CASCADE,
                added_at REAL NOT NULL, PRIMARY KEY (pinboard_id, item_id));
            CREATE TABLE stack (
                item_id INTEGER PRIMARY KEY REFERENCES items(id) ON DELETE CASCADE,
                sequence INTEGER NOT NULL, added_at REAL NOT NULL);
            INSERT INTO items (content_hash, kind, text, first_copied, last_copied) VALUES ('x', 'text', 'old entry', 1, 1);
            INSERT INTO pinboards (name, created_at) VALUES ('Work', 1);
            INSERT INTO pins (pinboard_id, item_id, added_at) VALUES (1, 1, 1);
            """)

        let upgraded = try ClipStore(directory: directory)

        let board = try #require(upgraded.pinboards().first)
        #expect(board.name == "Work")
        #expect(board.colorIndex == 0, "existing boards default to the first color")
        #expect(board.itemCount == 1)
        #expect(try upgraded.fullItem(id: 1) != nil, "existing entries survive the upgrade")
        #expect(try upgraded.createPinboard(name: "New").colorIndex == 1)
    }

    // MARK: - Stack

    @Test
    func stackKeepsInsertionOrderAndSupportsReordering() throws {
        let a = try add("a", at: 1000)
        let b = try add("b", at: 2000)
        let c = try add("c", at: 3000)
        try store.pushToStack(itemIDs: [b.id, a.id, c.id])
        try store.pushToStack(itemIDs: [a.id]) // duplicate push is ignored

        #expect(try store.stackItems().map(\.text) == ["b", "a", "c"])
        #expect(try store.stackCount() == 3)
        #expect(try store.fetchPage(ClipQuery()).allSatisfy(\.isInStack), "queued entries stay in the history")

        try store.setStack(itemIDs: [c.id, b.id, a.id])
        #expect(try store.stackItems().map(\.text) == ["c", "b", "a"])

        try store.removeFromStack(itemIDs: [b.id])
        #expect(try store.stackItems().map(\.text) == ["c", "a"])
        try store.clearStack()
        #expect(try store.stackCount() == 0)
    }

    // MARK: - Editing & deleting

    @Test
    func updateTextReplacesRichContentAndMergesDuplicates() throws {
        let rtf = try NSAttributedString(string: "old").data(
            from: NSRange(location: 0, length: 3), documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf]
        )
        let rich = try store.upsert(ClipDraft(kind: .richText, text: "old", rtf: rtf), sourceBundleID: nil, sourceName: nil)
        let existing = try add("new", at: 5000)

        try store.updateText(id: rich.id, text: "new")

        let updated = try store.fullItem(id: rich.id)
        #expect(updated?.kind == .text)
        #expect(updated?.text == "new")
        #expect(updated?.rtf == nil)
        #expect(try store.fullItem(id: existing.id) == nil, "the duplicate is merged away")
        #expect(try store.historyCount() == 1)
    }

    @Test
    func createTextItemCanPinDirectly() throws {
        let board = try store.createPinboard(name: "Snippets")
        let item = try store.createTextItem("git rebase -i HEAD~3", pinboardID: board.id)
        #expect(try store.fullItem(id: item.id)?.isPinned == true)
        #expect(try store.fetchPage(ClipQuery()).count == 0)
    }

    @Test
    func deleteRemovesEntryAndItsPinsAndStackSlot() throws {
        let item = try add("gone", at: 1000)
        let board = try store.createPinboard(name: "Work")
        try store.pin(itemIDs: [item.id], to: board.id)
        try store.pushToStack(itemIDs: [item.id])

        try store.delete(ids: [item.id])

        #expect(try store.fullItem(id: item.id) == nil)
        #expect(try store.pinboardIDs(containing: item.id) == [])
        #expect(try store.stackCount() == 0)
    }

    // MARK: - Retention

    @Test
    func eraseHistoryKeepsPinnedAndStackedEntries() throws {
        let plain = try add("plain", at: 1000)
        let pinned = try add("pinned", at: 2000)
        let stacked = try add("stacked", at: 3000)
        let board = try store.createPinboard(name: "Work")
        try store.pin(itemIDs: [pinned.id], to: board.id)
        try store.pushToStack(itemIDs: [stacked.id])

        #expect(try store.eraseHistory() == 1)
        #expect(try store.fullItem(id: plain.id) == nil)
        #expect(try store.fullItem(id: pinned.id) != nil)
        #expect(try store.fullItem(id: stacked.id) != nil)
    }

    @Test
    func retentionDropsOnlyOldUnpinnedEntries() throws {
        let old = try add("old", at: 1000)
        let oldPinned = try add("old pinned", at: 2000)
        let fresh = try add("fresh", at: 10_000)
        let board = try store.createPinboard(name: "Work")
        try store.pin(itemIDs: [oldPinned.id], to: board.id)

        let removed = try store.applyRetention(cutoff: date(5000), maxCount: nil)

        #expect(removed == 1)
        #expect(try store.fullItem(id: old.id) == nil)
        #expect(try store.fullItem(id: oldPinned.id) != nil)
        #expect(try store.fullItem(id: fresh.id) != nil)
    }

    @Test
    func retentionKeepsNewestEntriesWithinLimit() throws {
        for index in 0..<10 {
            _ = try add("item \(index)", at: TimeInterval(1000 + index))
        }
        let removed = try store.applyRetention(cutoff: nil, maxCount: 3)
        #expect(removed == 7)
        #expect(try store.fetchPage(ClipQuery()).map(\.text) == ["item 9", "item 8", "item 7"])
        #expect(try store.applyRetention(cutoff: nil, maxCount: nil) == 0, "no policy is a no-op")
    }

    // MARK: - Attachments

    @Test
    func imageAttachmentsFollowTheirEntries() throws {
        let png = TestFixtures.png()
        let image = try store.upsert(ClipDraft(kind: .image, text: "", imageData: png), sourceBundleID: nil, sourceName: nil)
        let file = try #require(store.imageURL(for: image))
        #expect(try Data(contentsOf: file) == png)

        // Re-copying identical bytes does not create a second entry or file.
        _ = try store.upsert(ClipDraft(kind: .image, text: "", imageData: png), sourceBundleID: nil, sourceName: nil)
        #expect(try store.historyCount() == 1)
        #expect(try FileManager.default.contentsOfDirectory(atPath: store.attachmentsDirectory.path).count == 1)

        try store.delete(ids: [image.id])
        #expect(try FileManager.default.contentsOfDirectory(atPath: store.attachmentsDirectory.path).count == 0)
    }

    // MARK: - Recovery

    @Test
    func corruptDatabaseIsMovedAsideAndReplaced() throws {
        try FileManager.default.removeItem(at: directory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try Data("this is not a database".utf8).write(to: directory.appending(path: "clipboard.sqlite"))

        let recovered = try ClipStore.open(in: directory)

        _ = try recovered.upsert(ClipDraft(kind: .text, text: "works"), sourceBundleID: nil, sourceName: nil)
        #expect(try recovered.historyCount() == 1)
        let backups = try FileManager.default.contentsOfDirectory(atPath: directory.path).filter { $0.hasPrefix("backup-") }
        #expect(backups.count == 1)
    }
}

enum TestFixtures {
    static func png(width: Int = 2, height: Int = 2) -> Data {
        let bitmap = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height, bitsPerSample: 8, samplesPerPixel: 4,
            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        )!
        bitmap.setColor(NSColor.red, atX: 0, y: 0)
        return bitmap.representation(using: .png, properties: [:])!
    }
}
