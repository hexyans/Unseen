import Foundation
import SQLite3

/// A prepared statement lives entirely inside one Database queue operation.
final class SQLiteStatement {
    enum Value {
        case integer(Int64)
        case real(Double)
        case text(String?)
        case blob(Data?)
    }

    private let pointer: OpaquePointer
    private let connection: OpaquePointer

    init(_ connection: OpaquePointer, sql: String, values: [Value]) throws {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(connection, sql, -1, &statement, nil) == SQLITE_OK, let statement else {
            throw DatabaseError.prepare(String(cString: sqlite3_errmsg(connection)))
        }
        self.pointer = statement
        self.connection = connection
        guard sqlite3_bind_parameter_count(statement) == values.count else {
            throw DatabaseError.prepare("SQL 参数数量不匹配")
        }
        for (offset, value) in values.enumerated() {
            try bind(value, at: Int32(offset + 1))
        }
    }

    deinit { sqlite3_finalize(pointer) }

    private func bind(_ value: Value, at index: Int32) throws {
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        let result: Int32
        switch value {
        case .integer(let number):
            result = sqlite3_bind_int64(pointer, index, number)
        case .real(let number):
            result = sqlite3_bind_double(pointer, index, number)
        case .text(let text?):
            // Explicit byte lengths preserve embedded NULs in clipboard strings.
            result = sqlite3_bind_text64(pointer, index, text, UInt64(text.utf8.count),
                                         transient, UInt8(SQLITE_UTF8))
        case .blob(let data?) where !data.isEmpty:
            result = data.withUnsafeBytes {
                sqlite3_bind_blob64(pointer, index, $0.baseAddress, UInt64($0.count), transient)
            }
        default:
            result = sqlite3_bind_null(pointer, index)
        }
        guard result == SQLITE_OK else { throw error }
    }

    private var error: DatabaseError {
        .step(String(cString: sqlite3_errmsg(connection)))
    }

    /// Only SQLITE_DONE is end-of-results. A failed read must not look like an empty list.
    func next() throws -> Bool {
        switch sqlite3_step(pointer) {
        case SQLITE_ROW: return true
        case SQLITE_DONE: return false
        default: throw error
        }
    }

    func finish() throws {
        guard try !next() else { throw DatabaseError.step("SQL 返回了多余的结果") }
    }

    func integer(_ column: Int32) -> Int64 { sqlite3_column_int64(pointer, column) }
    func real(_ column: Int32) -> Double { sqlite3_column_double(pointer, column) }

    func text(_ column: Int32) -> String? {
        guard let bytes = sqlite3_column_text(pointer, column) else { return nil }
        let length = Int(sqlite3_column_bytes(pointer, column))
        return String(decoding: UnsafeBufferPointer(start: bytes, count: length), as: UTF8.self)
    }

    func data(_ column: Int32) -> Data? {
        guard let bytes = sqlite3_column_blob(pointer, column) else { return nil }
        let length = Int(sqlite3_column_bytes(pointer, column))
        return length > 0 ? Data(bytes: bytes, count: length) : nil
    }
}
