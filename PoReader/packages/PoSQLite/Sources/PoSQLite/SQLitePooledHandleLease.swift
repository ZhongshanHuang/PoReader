import Foundation
import SQLite3

/// A single checkout, confined to the thread executing the synchronous operation.
/// Nested callbacks reuse this lease, including its write lock and transaction state.
final class SQLitePooledHandleLease {
    let handle: SQLiteHandle
    private let pool: SQLiteHandlePool
    var bindingCount = 0
    private var holdsWriteLock = false
    private var inTransaction = false

    init(_ handle: SQLiteHandle, pool: SQLiteHandlePool) {
        self.handle = handle
        self.pool = pool
    }

    deinit {
        pool.checkin(handle)
    }

    // Always check out a connection before taking the pool's non-recursive write lock.
    private func withWriteLock<T>(_ body: () throws -> T) rethrows -> T {
        if holdsWriteLock {
            return try body()
        }
        return try pool.withWriteLock {
            holdsWriteLock = true
            defer { holdsWriteLock = false }
            return try body()
        }
    }

    func executeRawScript(_ sql: String) throws {
        try withWriteLock { try handle.execute(sql: sql) }
    }

    func execute(_ sql: borrowing SQL) throws {
        try executeStatement(sql) {}
    }

    func executeResult(_ sql: borrowing SQL) throws -> SQLiteExecutionResult {
        try executeStatement(sql) {
            SQLiteExecutionResult(changes: handle.changes(), lastInsertRowID: handle.lastInsertRowID())
        }
    }

    private func executeStatement<T>(_ sql: borrowing SQL, result: () -> T) throws -> T {
        try withPreparedStatement(sql, allowManualBinding: false) { statement in
            guard statement.columnCount() == 0, try statement.step() == .done else {
                throw SQLiteError(
                    code: SQLITE_MISUSE,
                    description: "Use fetch APIs for statements that return rows.",
                    operation: "execute",
                    sql: sql.statement
                )
            }
            return result()
        }
    }

    func withPreparedStatement<T>(
        _ sql: borrowing SQL,
        allowManualBinding: Bool = true,
        _ body: (_ statement: borrowing SQLiteStmt) throws -> T
    ) throws -> T {
        var statement = try handle.prepareCached(statement: sql.statement)
        if !allowManualBinding || sql.hasBoundParameters {
            try sql.bind(to: statement)
        }

        func run() throws -> T {
            let result: T
            do {
                result = try body(statement)
            } catch {
                try? statement.finalize()
                throw error
            }
            // An unfinished RETURNING statement can still fail to commit on reset.
            try statement.finalize()
            return result
        }

        if try holdsWriteLock || statement.isReadOnly() {
            return try run()
        }
        return try withWriteLock(run)
    }

    func withTransaction<T>(
        _ mode: SQLiteTransactionMode,
        _ body: (_ transaction: borrowing SQLiteTransactionContext) throws -> T
    ) throws -> T {
        if inTransaction {
            let name = "posqlite_savepoint_\(UUID().uuidString)"
            try handle.savepoint(name)
            return try finishTransaction(body, commit: {
                try handle.releaseSavepoint(name)
            }, rollback: {
                try handle.rollbackToSavepoint(name)
                try handle.releaseSavepoint(name)
            })
        }

        return try withWriteLock {
            try handle.begin(mode)
            inTransaction = true
            defer { inTransaction = false }
            return try finishTransaction(body, commit: handle.commit, rollback: handle.rollback)
        }
    }

    private func finishTransaction<T>(
        _ body: (_ transaction: borrowing SQLiteTransactionContext) throws -> T,
        commit: () throws -> Void,
        rollback: () throws -> Void
    ) throws -> T {
        do {
            let result = try body(SQLiteTransactionContext(handleLease: self))
            try commit()
            return result
        } catch let primaryError {
            do {
                try rollback()
            } catch {
                throw SQLiteTransactionError(primaryError: primaryError, rollbackError: error)
            }
            throw primaryError
        }
    }
}
