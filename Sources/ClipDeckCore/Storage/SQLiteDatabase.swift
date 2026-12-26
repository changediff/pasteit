import Foundation
import SQLite3

/// A value bound to a prepared statement.
public enum SQLiteValue: Sendable {
    case null
    case integer(Int64)
    case real(Double)
    case text(String)
    case blob(Data)
}

public struct SQLiteError: Error, CustomStringConvertible, Sendable {
    public let code: Int32
    public let message: String

    public var description: String { "SQLite error \(code): \(message)" }
}

private let sqliteTransient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

/// Cursor over the current row of a prepared statement. Column indices are 0-based.
public struct SQLiteRow {
    private let statement: OpaquePointer

    init(statement: OpaquePointer) {
        self.statement = statement
    }

    public func isNull(_ index: Int32) -> Bool { sqlite3_column_type(statement, index) == SQLITE_NULL }

    public func int(_ index: Int32) -> Int64 { sqlite3_column_int64(statement, index) }

    public func optionalInt(_ index: Int32) -> Int64? { isNull(index) ? nil : int(index) }

    public func double(_ index: Int32) -> Double { sqlite3_column_double(statement, index) }

    public func string(_ index: Int32) -> String? {
        guard let pointer = sqlite3_column_text(statement, index) else { return nil }
        let count = Int(sqlite3_column_bytes(statement, index))
        return String(decoding: UnsafeBufferPointer(start: pointer, count: count), as: UTF8.self)
    }

    public func blob(_ index: Int32) -> Data? {
        if isNull(index) { return nil }
        guard let pointer = sqlite3_column_blob(statement, index) else { return Data() }
        let count = Int(sqlite3_column_bytes(statement, index))
        return Data(bytes: pointer, count: count)
    }
}

/// Minimal wrapper over the system SQLite C API. Not thread-safe on its own: callers
/// serialize access (see `ClipStore`).
public final class SQLiteDatabase {
    private let handle: OpaquePointer

    public init(path: String) throws {
        var pointer: OpaquePointer?
        let flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX
        let status = sqlite3_open_v2(path, &pointer, flags, nil)
        guard status == SQLITE_OK, let pointer else {
            let message = pointer.map { String(cString: sqlite3_errmsg($0)) } ?? "unable to open database"
            if let pointer { sqlite3_close(pointer) }
            throw SQLiteError(code: status, message: message)
        }
        handle = pointer
        do {
            try execute("PRAGMA journal_mode = WAL;")
            try execute("PRAGMA foreign_keys = ON;")
            try execute("PRAGMA busy_timeout = 5000;")
        } catch {
            sqlite3_close_v2(pointer)
            throw error
        }
    }

    deinit {
        sqlite3_close_v2(handle)
    }

    public func execute(_ sql: String) throws {
        let status = sqlite3_exec(handle, sql, nil, nil, nil)
        guard status == SQLITE_OK else { throw self.error(status) }
    }

    /// Runs a statement that returns no rows.
    public func run(_ sql: String, _ bindings: [SQLiteValue] = []) throws {
        let statement = try prepare(sql, bindings)
        defer { sqlite3_finalize(statement) }
        let status = sqlite3_step(statement)
        guard status == SQLITE_DONE || status == SQLITE_ROW else { throw error(status) }
    }

    public func query<T>(_ sql: String, _ bindings: [SQLiteValue] = [], _ row: (SQLiteRow) throws -> T) throws -> [T] {
        let statement = try prepare(sql, bindings)
        defer { sqlite3_finalize(statement) }
        var rows: [T] = []
        while true {
            let status = sqlite3_step(statement)
            if status == SQLITE_ROW {
                rows.append(try row(SQLiteRow(statement: statement)))
            } else if status == SQLITE_DONE {
                return rows
            } else {
                throw error(status)
            }
        }
    }

    public func scalarInt(_ sql: String, _ bindings: [SQLiteValue] = []) throws -> Int64 {
        try query(sql, bindings) { $0.int(0) }.first ?? 0
    }

    public var lastInsertRowID: Int64 { sqlite3_last_insert_rowid(handle) }

    public var changes: Int { Int(sqlite3_changes(handle)) }

    public func transaction<T>(_ body: () throws -> T) throws -> T {
        try execute("BEGIN IMMEDIATE;")
        do {
            let value = try body()
            try execute("COMMIT;")
            return value
        } catch {
            try? execute("ROLLBACK;")
            throw error
        }
    }

    private func error(_ status: Int32) -> SQLiteError {
        SQLiteError(code: status, message: String(cString: sqlite3_errmsg(handle)))
    }

    private func prepare(_ sql: String, _ bindings: [SQLiteValue]) throws -> OpaquePointer {
        var pointer: OpaquePointer?
        let status = sqlite3_prepare_v2(handle, sql, -1, &pointer, nil)
        guard status == SQLITE_OK, let pointer else { throw error(status) }
        for (offset, value) in bindings.enumerated() {
            let index = Int32(offset + 1)
            let result: Int32
            switch value {
            case .null:
                result = sqlite3_bind_null(pointer, index)
            case .integer(let number):
                result = sqlite3_bind_int64(pointer, index, number)
            case .real(let number):
                result = sqlite3_bind_double(pointer, index, number)
            case .text(let string):
                result = sqlite3_bind_text(pointer, index, string, -1, sqliteTransient)
            case .blob(let data):
                if data.isEmpty {
                    result = sqlite3_bind_zeroblob(pointer, index, 0)
                } else {
                    result = data.withUnsafeBytes { buffer in
                        sqlite3_bind_blob(pointer, index, buffer.baseAddress, Int32(data.count), sqliteTransient)
                    }
                }
            }
            guard result == SQLITE_OK else {
                sqlite3_finalize(pointer)
                throw error(result)
            }
        }
        return pointer
    }
}
