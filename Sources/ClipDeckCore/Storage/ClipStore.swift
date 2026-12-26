import Foundation

/// Persists clipboard entries, pinboards and the Paste Stack in SQLite, with large
/// payloads (images) stored as files next to the database.
///
/// All methods are synchronous and safe to call from any thread; work is serialized on
/// a private queue, so callers that care about latency should dispatch off the main thread.
public final class ClipStore: @unchecked Sendable {
    public let directory: URL
    public let attachmentsDirectory: URL

    private let database: SQLiteDatabase
    private let queue = DispatchQueue(label: "com.clipdeck.store", qos: .userInitiated)

    public static func defaultDirectory() -> URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appending(path: "ClipDeck", directoryHint: .isDirectory)
    }

    /// Opens the store in `directory`. If the existing database is unreadable it is moved
    /// into a `backup-<timestamp>` subfolder and a fresh one is created, so a corrupt
    /// file never prevents the app from launching.
    public static func open(in directory: URL) throws -> ClipStore {
        do {
            return try ClipStore(directory: directory)
        } catch {
            let fileManager = FileManager.default
            let backup = directory.appending(path: "backup-\(Int(Date.now.timeIntervalSince1970))", directoryHint: .isDirectory)
            try? fileManager.createDirectory(at: backup, withIntermediateDirectories: true)
            if let contents = try? fileManager.contentsOfDirectory(atPath: directory.path) {
                for name in contents where name.hasPrefix("clipboard.sqlite") {
                    try? fileManager.moveItem(at: directory.appending(path: name), to: backup.appending(path: name))
                }
            }
            return try ClipStore(directory: directory)
        }
    }

    public init(directory: URL) throws {
        self.directory = directory
        let fileManager = FileManager.default
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        attachmentsDirectory = directory.appending(path: "Attachments", directoryHint: .isDirectory)
        try fileManager.createDirectory(at: attachmentsDirectory, withIntermediateDirectories: true)
        database = try SQLiteDatabase(path: directory.appending(path: "clipboard.sqlite").path)
        try database.execute(Self.schema)
        try addColumnIfMissing("color", on: "pinboards", definition: "INTEGER NOT NULL DEFAULT 0")
    }

    /// Brings a database created by an older build up to date. No-op on a fresh one.
    private func addColumnIfMissing(_ column: String, on table: String, definition: String) throws {
        let existing = try database.query("PRAGMA table_info(\(table))") { $0.string(1) ?? "" }
        guard !existing.contains(column) else { return }
        try database.execute("ALTER TABLE \(table) ADD COLUMN \(column) \(definition);")
    }

    private static let schema = """
        CREATE TABLE IF NOT EXISTS items (
            id            INTEGER PRIMARY KEY AUTOINCREMENT,
            content_hash  TEXT NOT NULL UNIQUE,
            kind          TEXT NOT NULL,
            text          TEXT NOT NULL,
            link          TEXT,
            rtf           BLOB,
            html          BLOB,
            image_file    TEXT,
            file_paths    TEXT,
            color_hex     TEXT,
            source_bundle TEXT,
            source_name   TEXT,
            first_copied  REAL NOT NULL,
            last_copied   REAL NOT NULL
        );
        CREATE INDEX IF NOT EXISTS items_last_copied ON items(last_copied DESC);
        CREATE TABLE IF NOT EXISTS pinboards (
            id         INTEGER PRIMARY KEY AUTOINCREMENT,
            name       TEXT NOT NULL,
            created_at REAL NOT NULL,
            color      INTEGER NOT NULL DEFAULT 0
        );
        CREATE TABLE IF NOT EXISTS pins (
            pinboard_id INTEGER NOT NULL REFERENCES pinboards(id) ON DELETE CASCADE,
            item_id     INTEGER NOT NULL REFERENCES items(id) ON DELETE CASCADE,
            added_at    REAL NOT NULL,
            PRIMARY KEY (pinboard_id, item_id)
        );
        CREATE INDEX IF NOT EXISTS pins_item ON pins(item_id);
        CREATE TABLE IF NOT EXISTS stack (
            item_id   INTEGER PRIMARY KEY REFERENCES items(id) ON DELETE CASCADE,
            sequence  INTEGER NOT NULL,
            added_at  REAL NOT NULL
        );
        """

    /// Entries are excluded from history lists once they are pinned, and survive pruning
    /// and "erase history" while pinned or queued in the stack.
    private static let removableCondition = """
        NOT EXISTS (SELECT 1 FROM pins WHERE pins.item_id = items.id)
        AND NOT EXISTS (SELECT 1 FROM stack WHERE stack.item_id = items.id)
        """

    // MARK: - Mapping

    /// Columns selected for list queries (everything except the potentially large rtf/html blobs).
    private static let lightColumns = """
        items.id, items.kind, items.text, items.link, items.image_file, items.file_paths, items.color_hex,
        items.source_bundle, items.source_name, items.first_copied, items.last_copied,
        EXISTS(SELECT 1 FROM pins WHERE pins.item_id = items.id),
        EXISTS(SELECT 1 FROM stack WHERE stack.item_id = items.id)
        """

    /// Full row in table order (`items.*`) followed by the pinned / in-stack flags.
    private static let fullSelect = """
        items.*,
        EXISTS(SELECT 1 FROM pins WHERE pins.item_id = items.id),
        EXISTS(SELECT 1 FROM stack WHERE stack.item_id = items.id)
        """

    private func lightItem(_ row: SQLiteRow) -> ClipItem {
        ClipItem(
            id: row.int(0),
            kind: ClipKind(rawValue: row.string(1) ?? "") ?? .text,
            text: row.string(2) ?? "",
            link: row.string(3),
            imageFile: row.string(4),
            filePaths: Self.decodePaths(row.string(5)),
            colorHex: row.string(6),
            sourceBundleID: row.string(7),
            sourceName: row.string(8),
            firstCopied: Date(timeIntervalSince1970: row.double(9)),
            lastCopied: Date(timeIntervalSince1970: row.double(10)),
            isPinned: row.int(11) != 0,
            isInStack: row.int(12) != 0
        )
    }

    private func fullItem(_ row: SQLiteRow) -> ClipItem {
        ClipItem(
            id: row.int(0),
            kind: ClipKind(rawValue: row.string(2) ?? "") ?? .text,
            text: row.string(3) ?? "",
            link: row.string(4),
            rtf: row.blob(5),
            html: row.blob(6),
            imageFile: row.string(7),
            filePaths: Self.decodePaths(row.string(8)),
            colorHex: row.string(9),
            sourceBundleID: row.string(10),
            sourceName: row.string(11),
            firstCopied: Date(timeIntervalSince1970: row.double(12)),
            lastCopied: Date(timeIntervalSince1970: row.double(13)),
            isPinned: row.int(14) != 0,
            isInStack: row.int(15) != 0
        )
    }

    private static func decodePaths(_ json: String?) -> [String] {
        json.flatMap { try? JSONDecoder().decode([String].self, from: Data($0.utf8)) } ?? []
    }

    private static func encodePaths(_ paths: [String]) -> String {
        String(decoding: (try? JSONEncoder().encode(paths)) ?? Data("[]".utf8), as: UTF8.self)
    }

    private func text(_ value: String?) -> SQLiteValue { value.map { .text($0) } ?? .null }
    private func blob(_ value: Data?) -> SQLiteValue { value.map { .blob($0) } ?? .null }

    private static func placeholders(_ count: Int) -> String {
        Array(repeating: "?", count: count).joined(separator: ", ")
    }

    // MARK: - Reading

    /// Loads one page of entries matching `query`, newest first.
    public func fetchPage(_ query: ClipQuery, limit: Int = 200, offset: Int = 0) throws -> [ClipItem] {
        try queue.sync {
            let statement = Self.selectStatement(for: query, limit: limit, offset: offset)
            return try database.query(statement.sql, statement.bindings) { lightItem($0) }
        }
    }

    /// Entries currently in the Paste Stack, in paste order.
    public func stackItems() throws -> [ClipItem] {
        try queue.sync {
            try database.query(
                "SELECT \(Self.lightColumns) FROM stack JOIN items ON items.id = stack.item_id ORDER BY stack.sequence ASC",
                []
            ) { lightItem($0) }
        }
    }

    /// The entry with `id` including its rich-text payloads.
    public func fullItem(id: Int64) throws -> ClipItem? {
        try queue.sync {
            try database.query("SELECT \(Self.fullSelect) FROM items WHERE items.id = ?", [.integer(id)]) { fullItem($0) }.first
        }
    }

    /// Full entries for several ids, preserving the order of `ids` and dropping missing ones.
    public func fullItems(ids: [Int64]) throws -> [ClipItem] {
        guard !ids.isEmpty else { return [] }
        return try queue.sync {
            let rows = try database.query(
                "SELECT \(Self.fullSelect) FROM items WHERE items.id IN (\(Self.placeholders(ids.count)))",
                ids.map { .integer($0) }
            ) { fullItem($0) }
            let byID = Dictionary(uniqueKeysWithValues: rows.map { ($0.id, $0) })
            return ids.compactMap { byID[$0] }
        }
    }

    public func imageURL(for item: ClipItem) -> URL? {
        item.imageFile.map { attachmentsDirectory.appending(path: $0) }
    }

    /// Number of entries in the plain (unpinned) history.
    public func historyCount() throws -> Int {
        Int(try queue.sync {
            try database.scalarInt("SELECT COUNT(*) FROM items WHERE NOT EXISTS (SELECT 1 FROM pins WHERE pins.item_id = items.id)")
        })
    }

    public func stackCount() throws -> Int {
        Int(try queue.sync { try database.scalarInt("SELECT COUNT(*) FROM stack") })
    }

    /// Distinct source applications, most prolific first.
    public func sources() throws -> [ClipSource] {
        try queue.sync {
            try database.query(
                "SELECT source_bundle, source_name, COUNT(*) FROM items WHERE source_bundle IS NOT NULL GROUP BY source_bundle ORDER BY COUNT(*) DESC"
            ) { row in
                ClipSource(bundleID: row.string(0) ?? "", name: row.string(1) ?? "", itemCount: Int(row.int(2)))
            }
        }
    }

    /// Total bytes used by the database and attachments.
    public func storageSize() -> Int64 {
        guard let enumerator = FileManager.default.enumerator(at: directory, includingPropertiesForKeys: [.fileSizeKey]) else { return 0 }
        var total: Int64 = 0
        for case let url as URL in enumerator {
            total += Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        }
        return total
    }

    private static func selectStatement(for query: ClipQuery, limit: Int, offset: Int) -> (sql: String, bindings: [SQLiteValue]) {
        var conditions: [String] = []
        var bindings: [SQLiteValue] = []
        var join = ""

        if let pinboardID = query.pinboardID {
            join = " JOIN pins ON pins.item_id = items.id"
            conditions.append("pins.pinboard_id = ?")
            bindings.append(.integer(pinboardID))
        } else {
            conditions.append("NOT EXISTS (SELECT 1 FROM pins WHERE pins.item_id = items.id)")
        }
        if let kind = query.kind {
            conditions.append("items.kind = ?")
            bindings.append(.text(kind.rawValue))
        }
        if let bundle = query.sourceBundleID {
            conditions.append("items.source_bundle = ?")
            bindings.append(.text(bundle))
        }
        if let minDate = query.minDate {
            conditions.append("items.last_copied >= ?")
            bindings.append(.real(minDate.timeIntervalSince1970))
        }
        let search = query.search.trimmingCharacters(in: .whitespacesAndNewlines)
        if !search.isEmpty {
            conditions.append("(items.text LIKE ? ESCAPE '\\' OR items.source_name LIKE ? ESCAPE '\\' OR items.link LIKE ? ESCAPE '\\')")
            let pattern = SQLiteValue.text("%\(escapeLike(search))%")
            bindings += [pattern, pattern, pattern]
        }

        let order = query.pinboardID == nil
            ? " ORDER BY items.last_copied DESC"
            : " ORDER BY pins.added_at DESC"
        var sql = "SELECT \(lightColumns) FROM items" + join
        sql += " WHERE " + conditions.joined(separator: " AND ")
        sql += order + " LIMIT ? OFFSET ?"
        bindings += [.integer(Int64(limit)), .integer(Int64(offset))]
        return (sql, bindings)
    }

    static func escapeLike(_ text: String) -> String {
        text.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "%", with: "\\%")
            .replacingOccurrences(of: "_", with: "\\_")
    }

    // MARK: - Writing

    /// Inserts a new entry, or if the same content was copied before, moves that entry to
    /// the top and refreshes its payload and source.
    @discardableResult
    public func upsert(_ draft: ClipDraft, sourceBundleID: String?, sourceName: String?, at date: Date = .now) throws -> ClipItem {
        try queue.sync {
            try database.transaction {
                var imageFile: String?
                if let data = draft.imageData {
                    // Deterministic name: re-copying identical bytes simply overwrites the same file.
                    let name = "img-" + draft.contentHash.dropFirst(2) + ".png"
                    try data.write(to: attachmentsDirectory.appending(path: name), options: .atomic)
                    imageFile = name
                }

                let stamp = date.timeIntervalSince1970
                let existing = try database.query(
                    "SELECT id, image_file FROM items WHERE content_hash = ?",
                    [.text(draft.contentHash)]
                ) { ($0.int(0), $0.string(1)) }.first

                let values: [SQLiteValue] = [
                    .text(draft.kind.rawValue), .text(draft.text), text(draft.link), blob(draft.rtf), blob(draft.html),
                    text(imageFile ?? existing?.1), .text(Self.encodePaths(draft.filePaths)), text(draft.colorHex),
                    text(sourceBundleID), text(sourceName),
                ]

                if let (id, _) = existing {
                    try database.run(
                        """
                        UPDATE items SET kind = ?, text = ?, link = ?, rtf = ?, html = ?, image_file = ?,
                            file_paths = ?, color_hex = ?, source_bundle = ?, source_name = ?, last_copied = ?
                        WHERE id = ?
                        """,
                        values + [.real(stamp), .integer(id)]
                    )
                    return try database.query("SELECT \(Self.fullSelect) FROM items WHERE items.id = ?", [.integer(id)]) { fullItem($0) }.first!
                }

                try database.run(
                    """
                    INSERT INTO items (content_hash, kind, text, link, rtf, html, image_file, file_paths, color_hex,
                        source_bundle, source_name, first_copied, last_copied)
                    VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                    """,
                    [.text(draft.contentHash)] + values + [.real(stamp), .real(stamp)]
                )
                let id = database.lastInsertRowID
                return try database.query("SELECT \(Self.fullSelect) FROM items WHERE items.id = ?", [.integer(id)]) { fullItem($0) }.first!
            }
        }
    }

    /// Replaces an entry's content with plain text. Any other entry that already holds the
    /// same text is merged away so the uniqueness constraint holds.
    public func updateText(id: Int64, text: String) throws {
        try queue.sync {
            try database.transaction {
                let hash = ClipDraft(kind: .text, text: text).contentHash
                try database.run("DELETE FROM items WHERE content_hash = ? AND id != ?", [.text(hash), .integer(id)])
                try database.run(
                    "UPDATE items SET kind = ?, text = ?, link = NULL, rtf = NULL, html = NULL, content_hash = ?, last_copied = ? WHERE id = ?",
                    [.text(ClipKind.text.rawValue), .text(text), .text(hash), .real(Date.now.timeIntervalSince1970), .integer(id)]
                )
                try removeOrphanAttachments()
            }
        }
    }

    /// Creates a plain-text entry, optionally pinned straight onto a pinboard.
    @discardableResult
    public func createTextItem(_ text: String, pinboardID: Int64? = nil) throws -> ClipItem {
        let draft = ClipDraft(kind: .text, text: text)
        let item = try upsert(draft, sourceBundleID: Bundle.main.bundleIdentifier, sourceName: "ClipDeck")
        if let pinboardID {
            try pin(itemIDs: [item.id], to: pinboardID)
        }
        return try fullItem(id: item.id) ?? item
    }

    public func delete(ids: [Int64]) throws {
        guard !ids.isEmpty else { return }
        try queue.sync {
            try database.transaction {
                try database.run("DELETE FROM items WHERE id IN (\(Self.placeholders(ids.count)))", ids.map { .integer($0) })
                try removeOrphanAttachments()
            }
        }
    }

    /// Removes every unpinned entry that is not queued in the stack. Returns the number deleted.
    @discardableResult
    public func eraseHistory() throws -> Int {
        try queue.sync {
            try database.transaction {
                try database.run("DELETE FROM items WHERE \(Self.removableCondition)")
                try removeOrphanAttachments()
                return database.changes
            }
        }
    }

    /// Applies the retention policy: drop unpinned entries older than `cutoff` and, when
    /// `maxCount` is set, everything beyond the newest `maxCount`. Returns the number deleted.
    public func applyRetention(cutoff: Date?, maxCount: Int?) throws -> Int {
        try queue.sync {
            try database.transaction {
                var removed = 0
                if let cutoff {
                    try database.run(
                        "DELETE FROM items WHERE items.last_copied < ? AND \(Self.removableCondition)",
                        [.real(cutoff.timeIntervalSince1970)]
                    )
                    removed += database.changes
                }
                if let maxCount, maxCount > 0 {
                    try database.run(
                        """
                        DELETE FROM items WHERE items.id IN (
                            SELECT items.id FROM items WHERE \(Self.removableCondition)
                            ORDER BY items.last_copied DESC LIMIT -1 OFFSET ?)
                        """,
                        [.integer(Int64(maxCount))]
                    )
                    removed += database.changes
                }
                if removed > 0 {
                    try removeOrphanAttachments()
                }
                return removed
            }
        }
    }

    /// Deletes attachment files no longer referenced by any entry. Must run on `queue`.
    private func removeOrphanAttachments() throws {
        let referenced = Set(try database.query("SELECT image_file FROM items WHERE image_file IS NOT NULL") { $0.string(0) ?? "" })
        let files = (try? FileManager.default.contentsOfDirectory(atPath: attachmentsDirectory.path)) ?? []
        for file in files where !referenced.contains(file) {
            try? FileManager.default.removeItem(at: attachmentsDirectory.appending(path: file))
        }
    }

    // MARK: - Pinboards

    public func pinboards() throws -> [Pinboard] {
        try queue.sync {
            try database.query(
                "SELECT p.id, p.name, p.created_at, (SELECT COUNT(*) FROM pins WHERE pinboard_id = p.id), p.color FROM pinboards p ORDER BY p.id"
            ) { row in
                Pinboard(
                    id: row.int(0), name: row.string(1) ?? "", createdAt: Date(timeIntervalSince1970: row.double(2)),
                    itemCount: Int(row.int(3)), colorIndex: Int(row.int(4))
                )
            }
        }
    }

    @discardableResult
    public func createPinboard(name: String) throws -> Pinboard {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw ClipStoreError.emptyName }
        return try queue.sync {
            // New boards take the next color in the palette after the highest one in use.
            let color = Int(try database.scalarInt("SELECT COALESCE(MAX(color), -1) + 1 FROM pinboards")) % Pinboard.colorCount
            try database.run(
                "INSERT INTO pinboards (name, created_at, color) VALUES (?, ?, ?)",
                [.text(trimmed), .real(Date.now.timeIntervalSince1970), .integer(Int64(color))]
            )
            let id = database.lastInsertRowID
            return Pinboard(id: id, name: trimmed, createdAt: .now, itemCount: 0, colorIndex: color)
        }
    }

    public func renamePinboard(id: Int64, name: String) throws {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw ClipStoreError.emptyName }
        try queue.sync {
            try database.run("UPDATE pinboards SET name = ? WHERE id = ?", [.text(trimmed), .integer(id)])
        }
    }

    /// Deleting a pinboard only unpins its entries; the entries themselves stay in the history.
    public func deletePinboard(id: Int64) throws {
        try queue.sync {
            try database.run("DELETE FROM pinboards WHERE id = ?", [.integer(id)])
        }
    }

    /// Pins entries onto a board. Already-pinned entries are left untouched, so an
    /// earlier pin keeps its position.
    public func pin(itemIDs: [Int64], to pinboardID: Int64) throws {
        guard !itemIDs.isEmpty else { return }
        try queue.sync {
            try database.transaction {
                let stamp = Date.now.timeIntervalSince1970
                for itemID in itemIDs {
                    try database.run(
                        "INSERT OR IGNORE INTO pins (pinboard_id, item_id, added_at) VALUES (?, ?, ?)",
                        [.integer(pinboardID), .integer(itemID), .real(stamp)]
                    )
                }
            }
        }
    }

    /// Unpins entries from one board, or from every board when `pinboardID` is nil.
    public func unpin(itemIDs: [Int64], from pinboardID: Int64? = nil) throws {
        guard !itemIDs.isEmpty else { return }
        try queue.sync {
            var sql = "DELETE FROM pins WHERE item_id IN (\(Self.placeholders(itemIDs.count)))"
            var bindings = itemIDs.map { SQLiteValue.integer($0) }
            if let pinboardID {
                sql += " AND pinboard_id = ?"
                bindings.append(.integer(pinboardID))
            }
            try database.run(sql, bindings)
        }
    }

    public func pinboardIDs(containing itemID: Int64) throws -> [Int64] {
        try queue.sync {
            try database.query("SELECT pinboard_id FROM pins WHERE item_id = ?", [.integer(itemID)]) { $0.int(0) }
        }
    }

    // MARK: - Paste Stack

    public func pushToStack(itemIDs: [Int64]) throws {
        guard !itemIDs.isEmpty else { return }
        try queue.sync {
            try database.transaction {
                for itemID in itemIDs {
                    try database.run(
                        "INSERT OR IGNORE INTO stack (item_id, sequence, added_at) VALUES (?, (SELECT COALESCE(MAX(sequence), 0) + 1 FROM stack), ?)",
                        [.integer(itemID), .real(Date.now.timeIntervalSince1970)]
                    )
                }
            }
        }
    }

    public func removeFromStack(itemIDs: [Int64]) throws {
        guard !itemIDs.isEmpty else { return }
        try queue.sync {
            try database.run("DELETE FROM stack WHERE item_id IN (\(Self.placeholders(itemIDs.count)))", itemIDs.map { .integer($0) })
        }
    }

    public func clearStack() throws {
        try queue.sync { try database.run("DELETE FROM stack") }
    }

    /// Replaces the stack with exactly `ids`, in the given order.
    public func setStack(itemIDs: [Int64]) throws {
        try queue.sync {
            try database.transaction {
                try database.run("DELETE FROM stack")
                for (index, itemID) in itemIDs.enumerated() {
                    try database.run(
                        "INSERT INTO stack (item_id, sequence, added_at) VALUES (?, ?, ?)",
                        [.integer(itemID), .integer(Int64(index)), .real(Date.now.timeIntervalSince1970)]
                    )
                }
            }
        }
    }
}

public enum ClipStoreError: Error, Equatable {
    case emptyName
}
