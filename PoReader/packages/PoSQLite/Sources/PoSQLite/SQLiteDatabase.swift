#if canImport(UIKit)
import UIKit
#endif
import Foundation
import SQLite3

public final class SQLiteDatabase: SQLiteExecutor, Sendable {
    private let registration: SQLiteHandlePool.Registration

    private var handlePool: SQLiteHandlePool {
        borrow { registration.pool }
    }

    public var path: String {
        handlePool.path
    }

    public var configuration: SQLiteConfiguration {
        handlePool.configuration
    }

    var maximumConnectionCount: Int {
        handlePool.maximumConnectionCount
    }

    private var identity: ObjectIdentifier {
        ObjectIdentifier(handlePool)
    }

    public convenience init(path: String, configuration: SQLiteConfiguration = .mobile) {
        self.init(resolvedPath: Self.resolvePath(path, configuration: configuration), configuration: configuration)
    }

    public convenience init(fileURL: URL, configuration: SQLiteConfiguration = .mobile) {
        self.init(resolvedPath: fileURL.standardizedFileURL.path, configuration: configuration)
    }

    private init(resolvedPath path: String, configuration: SQLiteConfiguration) {
        self.registration = SQLiteHandlePool.Registration(path: path, configuration: configuration)

#if canImport(UIKit)
        DispatchQueue.once(name: "com.potato.sqlite.swift.purge", {
            _ = NotificationCenter.default.addObserver(
                forName: UIApplication.didReceiveMemoryWarningNotification,
                object: nil,
                queue: nil,
                using: { (_) in
                    DispatchQueue.global(qos: .userInteractive).async {
                        SQLiteDatabase.purgeAllIdleConnections()
                    }
                })
        })
#endif
    }

    private static let threadedHandles = ThreadLocal<[ObjectIdentifier: SQLitePooledHandleLease]>(defaultValue: [:])

    // Every managed operation and manual statement owns one binding. Nested
    // calls reuse the same lease until the last binding leaves scope.
    struct ThreadBinding: ~Copyable {
        private let database: SQLiteDatabase
        let lease: SQLitePooledHandleLease

        fileprivate init(_ database: SQLiteDatabase) throws {
            let id = database.identity
            let lease: SQLitePooledHandleLease
            if let current = threadedHandles.value[id] {
                lease = current
            } else {
                lease = try database.handlePool.checkout()
                threadedHandles.value[id] = lease
            }
            lease.bindingCount += 1
            self.database = database
            self.lease = lease
        }

        deinit {
            lease.bindingCount -= 1
            if lease.bindingCount == 0 {
                threadedHandles.value.removeValue(forKey: database.identity)
            }
        }
    }

    private func withLease<T>(_ body: (SQLitePooledHandleLease) throws -> T) throws -> T {
        let binding = try ThreadBinding(self)
        return try body(binding.lease)
    }

    /// Check whether the database currently has at least one opened connection.
    public var isOpen: Bool {
        handlePool.isOpen
    }

    /// Force lazy connection initialization and surface the underlying SQLite error if opening fails.
    public func open() throws {
        try handlePool.open()
    }

    /// Permanently close this database instance.
    public func close() throws {
        if Self.threadedHandles.value[identity] != nil {
            throw SQLiteError(
                code: SQLITE_BUSY,
                description: "Cannot close database while the current thread holds active statements or a transaction.",
                operation: "close"
            )
        }
        handlePool.close()
    }

    /// Release idle connections, preserving the connection that owns an in-memory database.
    public func purgeIdleConnections() {
        handlePool.purgeFreeHandles()
    }

    /// Purge cached prepared statements held by idle connections of this database.
    public func purgeStatementCache() {
        handlePool.purgeStatementCaches()
    }

    /// Release idle connections across all databases. iOS memory warnings trigger this automatically.
    /// In-memory databases keep their connection and clear idle statement caches.
    public static func purgeAllIdleConnections() {
        SQLiteHandlePool.purgeFreeHandlesInAllPools()
    }

    /// Purge cached prepared statements held by idle connections of all databases.
    public static func purgeAllStatementCaches() {
        SQLiteHandlePool.purgeStatementCachesInAllPools()
    }
}

private extension SQLiteDatabase {
    static func resolvePath(_ path: String, configuration: SQLiteConfiguration) -> String {
        if path == ":memory:" || configuration.usesURI {
            return path
        }
        return URL(fileURLWithPath: path).standardizedFileURL.path
    }
}

// MARK: - Execution
extension SQLiteDatabase {
    /// Prepare an uncached statement without write serialization.
    /// Use and finalize the statement on the calling thread.
    public func unsafePrepare(_ sql: borrowing SQL) throws -> SQLiteStmt {
        let binding = try ThreadBinding(self)
        var statement = try binding.lease.handle.prepare(statement: sql.statement)
        statement.binding = consume binding
        if sql.hasBoundParameters {
            try sql.bind(to: statement)
        }
        return statement
    }

    public func withPreparedStatement<T>(
        _ sql: borrowing SQL,
        _ body: (_ statement: borrowing SQLiteStmt) throws -> T
    ) throws -> T {
        try withLease { try $0.withPreparedStatement(sql, body) }
    }

    public func executeRawScript(_ sql: String) throws {
        try withLease { try $0.executeRawScript(sql) }
    }

    public func execute(_ sql: borrowing SQL) throws {
        try withLease { try $0.execute(sql) }
    }

    public func executeResult(_ sql: borrowing SQL) throws -> SQLiteExecutionResult {
        try withLease { try $0.executeResult(sql) }
    }

    @discardableResult
    public func withTransaction<T>(
        _ mode: SQLiteTransactionMode = .immediate,
        _ body: (_ transaction: borrowing SQLiteTransactionContext) throws -> T
    ) throws -> T {
        try withLease { try $0.withTransaction(mode, body) }
    }

    var cachedStatementCount: Int {
        handlePool.cachedStatementCount
    }
}
