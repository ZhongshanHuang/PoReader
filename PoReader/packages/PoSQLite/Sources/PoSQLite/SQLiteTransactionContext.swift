import Foundation

public struct SQLiteTransactionContext: SQLiteExecutor, ~Copyable {
    private let handleLease: SQLitePooledHandleLease

    init(handleLease: SQLitePooledHandleLease) {
        self.handleLease = handleLease
    }

    public var path: String {
        handleLease.handle.path
    }

    public func execute(_ sql: borrowing SQL) throws {
        try handleLease.execute(sql)
    }

    public func executeResult(_ sql: borrowing SQL) throws -> SQLiteExecutionResult {
        try handleLease.executeResult(sql)
    }

    public func withPreparedStatement<T>(
        _ sql: borrowing SQL,
        _ body: (_ statement: borrowing SQLiteStmt) throws -> T
    ) throws -> T {
        try handleLease.withPreparedStatement(sql, body)
    }

    @discardableResult
    public func withTransaction<T>(
        _ mode: SQLiteTransactionMode = .immediate,
        _ body: (_ transaction: borrowing SQLiteTransactionContext) throws -> T
    ) throws -> T {
        try handleLease.withTransaction(mode, body)
    }
}
