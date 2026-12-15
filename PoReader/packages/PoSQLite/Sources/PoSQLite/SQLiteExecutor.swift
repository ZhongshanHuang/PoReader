import Foundation

public protocol SQLiteExecutor: ~Copyable {
    var path: String { get }

    /// Executes one statement that does not return rows.
    func execute(_ sql: borrowing SQL) throws

    /// Executes one statement that does not return rows and returns its connection-local result.
    func executeResult(_ sql: borrowing SQL) throws -> SQLiteExecutionResult

    func withPreparedStatement<T>(
        _ sql: borrowing SQL,
        _ body: (_ statement: borrowing SQLiteStmt) throws -> T
    ) throws -> T
}

public extension SQLiteExecutor where Self: ~Copyable {
    func fetch<T>(_ sql: borrowing SQL, map: (SQLiteRow) throws -> T) throws -> [T] {
        var rows: [T] = []
        try forEachRow(sql) { row in
            rows.append(try map(row))
        }
        return rows
    }

    func fetch(_ sql: borrowing SQL) throws -> [SQLiteRow] {
        try fetch(sql) { $0 }
    }

    func forEachRow(_ sql: borrowing SQL, _ body: (SQLiteRow) throws -> Void) throws {
        try forEachResult(sql) { statement, metadata in
            try body(try SQLiteRow(statement: statement, metadata: metadata))
        }
    }

    func forEachBorrowedRow(_ sql: borrowing SQL, _ body: (_ row: borrowing SQLiteBorrowedRow) throws -> Void) throws {
        try forEachResult(sql) { statement, metadata in
            try statement.withBorrowedRow(metadata: metadata, body)
        }
    }

    func fetchBorrowed<T>(_ sql: borrowing SQL, map: (_ row: borrowing SQLiteBorrowedRow) throws -> T) throws -> [T] {
        var rows: [T] = []
        try forEachBorrowedRow(sql) { row in
            rows.append(try map(row))
        }
        return rows
    }

    func fetchOneBorrowed<T>(_ sql: borrowing SQL, map: (_ row: borrowing SQLiteBorrowedRow) throws -> T) throws -> T? {
        try withFirstRow(sql) { statement in
            try statement.withBorrowedRow(metadata: SQLiteRowMetadata(statement: statement), map)
        }
    }

    func fetchOne(_ sql: borrowing SQL) throws -> SQLiteRow? {
        try withFirstRow(sql) { statement in
            try SQLiteRow(statement: statement, metadata: SQLiteRowMetadata(statement: statement))
        }
    }

    func scalar(_ sql: borrowing SQL) throws -> SQLiteValue? {
        try withFirstRow(sql) { statement in
            try statement.columnValue(position: 0)
        }
    }
}

private extension SQLiteExecutor where Self: ~Copyable {
    func withFirstRow<T>(
        _ sql: borrowing SQL,
        _ body: (borrowing SQLiteStmt) throws -> T
    ) throws -> T? {
        try withPreparedStatement(SQL(sql.statement)) { statement in
            try sql.bind(to: statement)
            guard try statement.step() == .row else { return nil }
            return try body(statement)
        }
    }

    func forEachResult(
        _ sql: borrowing SQL,
        _ body: (borrowing SQLiteStmt, SQLiteRowMetadata) throws -> Void
    ) throws {
        try withPreparedStatement(SQL(sql.statement)) { statement in
            try sql.bind(to: statement)
            guard try statement.step() == .row else { return }
            let metadata = SQLiteRowMetadata(statement: statement)
            repeat {
                try body(statement, metadata)
            } while try statement.step() == .row
        }
    }
}
