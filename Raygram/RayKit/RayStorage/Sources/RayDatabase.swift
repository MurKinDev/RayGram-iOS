import Foundation
import sqlcipher

/// A small wrapper around the SQLCipher C API. One instance is one connection. The caller keeps a
/// single writer (RayStorage serializes through an actor/queue); read-only opens are allowed for
/// export/diagnostics that do not exist yet.
public enum RayDatabaseError: Error, Equatable, Sendable {
    case openFailed(code: Int32, message: String)
    case keyRejected
    case executeFailed(code: Int32, message: String)
    case prepareFailed(code: Int32, message: String)
    case stepFailed(code: Int32, message: String)
    case notOpen

    public var safeMessage: String {
        switch self {
        case let .openFailed(_, message): return message
        case .keyRejected: return "the database key is not valid for this file"
        case let .executeFailed(_, message): return message
        case let .prepareFailed(_, message): return message
        case let .stepFailed(_, message): return message
        case .notOpen: return "database is not open"
        }
    }
}

public final class RayDatabase {
    private var handle: OpaquePointer?

    public init(path: String, hexKey: String, readOnly: Bool = false) throws {
        var database: OpaquePointer?
        let flags = readOnly ? (SQLITE_OPEN_READONLY | SQLITE_OPEN_FULLMUTEX) : (SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX)
        let result = sqlite3_open_v2(path, &database, flags, nil)
        guard result == SQLITE_OK, let database else {
            let message = database.map { String(cString: sqlite3_errmsg($0)) } ?? "sqlite3_open_v2 failed"
            if let database {
                sqlite3_close(database)
            }
            throw RayDatabaseError.openFailed(code: result, message: message)
        }
        self.handle = database

        do {
            try self.execute("PRAGMA key=\"x'\(hexKey)'\"")
            try? self.execute("PRAGMA cipher_memory_security = ON")
            try self.execute("PRAGMA foreign_keys = ON")
            try? self.execute("PRAGMA busy_timeout = 5000")
            try? self.execute("PRAGMA journal_mode = WAL")
            try? self.execute("PRAGMA synchronous = NORMAL")
            // A wrong key opens the file but the first read fails with SQLITE_NOTADB. Probe now so
            // the caller gets a clear error instead of a half-opened database.
            _ = try self.query("SELECT count(*) FROM sqlite_master")
        } catch {
            sqlite3_close(database)
            self.handle = nil
            if let databaseError = error as? RayDatabaseError, case let .executeFailed(code, _) = databaseError, code == SQLITE_NOTADB {
                throw RayDatabaseError.keyRejected
            }
            throw error
        }
    }

    deinit {
        if let handle {
            sqlite3_close(handle)
        }
    }

    public func close() {
        if let handle {
            sqlite3_close(handle)
            self.handle = nil
        }
    }

    public func execute(_ sql: String) throws {
        guard let handle else { throw RayDatabaseError.notOpen }
        var errorMessage: UnsafeMutablePointer<CChar>?
        let result = sqlite3_exec(handle, sql, nil, nil, &errorMessage)
        if result != SQLITE_OK {
            let message = errorMessage.map { String(cString: $0) } ?? String(cString: sqlite3_errmsg(handle))
            if let errorMessage {
                sqlite3_free(errorMessage)
            }
            throw RayDatabaseError.executeFailed(code: result, message: message)
        }
    }

    public func execute(_ sql: String, _ bindings: [RaySQLValue]) throws {
        let statement = try self.prepare(sql)
        defer { sqlite3_finalize(statement) }
        try self.bind(bindings, to: statement)
        let result = sqlite3_step(statement)
        guard result == SQLITE_DONE || result == SQLITE_ROW else {
            throw RayDatabaseError.stepFailed(code: result, message: String(cString: sqlite3_errmsg(handle)))
        }
    }

    public func query(_ sql: String, _ bindings: [RaySQLValue] = []) throws -> [[String: RaySQLValue]] {
        guard let handle else { throw RayDatabaseError.notOpen }
        let statement = try self.prepare(sql)
        defer { sqlite3_finalize(statement) }
        try self.bind(bindings, to: statement)
        var rows: [[String: RaySQLValue]] = []
        while true {
            let result = sqlite3_step(statement)
            if result == SQLITE_ROW {
                var row: [String: RaySQLValue] = [:]
                let count = sqlite3_column_count(statement)
                for index in 0 ..< count {
                    let name = String(cString: sqlite3_column_name(statement, index))
                    row[name] = self.value(statement: statement, index: index)
                }
                rows.append(row)
                continue
            }
            if result == SQLITE_DONE {
                break
            }
            throw RayDatabaseError.stepFailed(code: result, message: String(cString: sqlite3_errmsg(handle)))
        }
        return rows
    }

    public func transaction(_ body: () throws -> Void) throws {
        try self.execute("BEGIN IMMEDIATE")
        do {
            try body()
            try self.execute("COMMIT")
        } catch {
            try? self.execute("ROLLBACK")
            throw error
        }
    }

    public func readUserVersion() throws -> Int {
        let rows = try self.query("PRAGMA user_version")
        guard let int = rows.first?["user_version"]?.intValue else {
            throw RayDatabaseError.executeFailed(code: SQLITE_ERROR, message: "missing schema version")
        }
        return Int(int)
    }

    public func setUserVersion(_ version: Int) throws {
        try self.execute("PRAGMA user_version = \(version)")
    }

    private func prepare(_ sql: String) throws -> OpaquePointer {
        guard let handle else { throw RayDatabaseError.notOpen }
        var statement: OpaquePointer?
        let result = sqlite3_prepare_v2(handle, sql, -1, &statement, nil)
        guard result == SQLITE_OK, let statement else {
            throw RayDatabaseError.prepareFailed(code: result, message: String(cString: sqlite3_errmsg(handle)))
        }
        return statement
    }

    private func bind(_ values: [RaySQLValue], to statement: OpaquePointer) throws {
        for (index, value) in values.enumerated() {
            let position = Int32(index + 1)
            let status: Int32
            switch value {
            case .null:
                status = sqlite3_bind_null(statement, position)
            case let .int(number):
                status = sqlite3_bind_int64(statement, position, number)
            case let .double(number):
                status = sqlite3_bind_double(statement, position, number)
            case let .text(string):
                status = sqlite3_bind_text(statement, position, string, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
            case let .blob(data):
                status = data.withUnsafeBytes { bytes in
                    sqlite3_bind_blob(statement, position, bytes.baseAddress, Int32(bytes.count), unsafeBitCast(-1, to: sqlite3_destructor_type.self))
                }
            }
            guard status == SQLITE_OK else {
                throw RayDatabaseError.executeFailed(code: status, message: "database parameter binding failed")
            }
        }
    }

    private func value(statement: OpaquePointer, index: Int32) -> RaySQLValue {
        switch sqlite3_column_type(statement, index) {
        case SQLITE_INTEGER:
            return .int(sqlite3_column_int64(statement, index))
        case SQLITE_FLOAT:
            return .double(sqlite3_column_double(statement, index))
        case SQLITE_TEXT:
            guard let pointer = sqlite3_column_text(statement, index) else { return .null }
            return .text(String(cString: pointer))
        case SQLITE_BLOB:
            let count = sqlite3_column_bytes(statement, index)
            guard let pointer = sqlite3_column_blob(statement, index), count > 0 else { return .blob(Data()) }
            return .blob(Data(bytes: pointer, count: Int(count)))
        default:
            return .null
        }
    }
}

public enum RaySQLValue: Equatable, Sendable {
    case null
    case int(Int64)
    case double(Double)
    case text(String)
    case blob(Data)

    public var intValue: Int64? {
        switch self {
        case let .int(value): return value
        case let .double(value): return Int64(exactly: value)
        default: return nil
        }
    }

    public var doubleValue: Double? {
        switch self {
        case let .int(value): return Double(value)
        case let .double(value): return value
        default: return nil
        }
    }

    public var stringValue: String? {
        if case let .text(value) = self { return value }
        return nil
    }
}
