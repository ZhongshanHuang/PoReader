import Foundation
import SQLite3

final class SQLiteHandlePool: @unchecked Sendable {
    private static let pools = SQLiteMutex<[ObjectIdentifier: SQLiteHandlePool]>([:])
    private static let maxHardwareConcurrency = ProcessInfo.processInfo.processorCount

    /// Each database owns exactly one registration in the global purge list.
    struct Registration: ~Copyable, Sendable {
        let pool: SQLiteHandlePool

        init(path: String, configuration: SQLiteConfiguration) {
            let pool = SQLiteHandlePool(path: path, configuration: configuration)
            self.pool = pool
            pools.withLock { $0[ObjectIdentifier(pool)] = pool }
        }

        deinit {
            let identity = ObjectIdentifier(pool)
            _ = pools.withLock { $0.removeValue(forKey: identity) }
        }
    }

    let path: String
    let configuration: SQLiteConfiguration
    let maximumConnectionCount: Int
    private let maximumIdleConnectionCount: Int
    private let isInMemory: Bool
    private let writeLock = SQLiteMutex<Void>(())

    func withWriteLock<T>(_ body: () throws -> T) rethrows -> T {
        try writeLock.withLock { _ in
            try body()
        }
    }

    // All mutable pool state is protected by stateLock. Opening connections count
    // against the limit but cannot satisfy open() until SQLite setup succeeds.
    private let stateLock = ConditionLock()
    private var idleHandles: [SQLiteHandle] = []
    private var checkedOutCount = 0
    private var openingCount = 0
    private var closed = false

    private var openCount: Int { checkedOutCount + idleHandles.count }

    private init(path: String, configuration: SQLiteConfiguration) {
        self.path = path
        self.configuration = configuration
        isInMemory = configuration.isInMemoryDatabase(path)
        maximumConnectionCount = isInMemory ? 1 : max(1, configuration.maximumConnectionCount)
        maximumIdleConnectionCount = isInMemory ? 1 : min(maximumConnectionCount, max(0, configuration.maximumIdleConnectionCount))
    }

    var isOpen: Bool {
        stateLock.lock()
        defer { stateLock.unlock() }
        return !closed && openCount > 0
    }

    func open() throws {
        stateLock.lock()
        while !closed && openCount == 0 && openingCount > 0 {
            stateLock.wait()
        }
        guard !closed else {
            stateLock.unlock()
            throw databaseClosedError()
        }
        guard openCount == 0 else {
            stateLock.unlock()
            return
        }
        _ = try openLeaseAndUnlock()
    }

    func checkout() throws -> SQLitePooledHandleLease {
        var deadline: UInt64?
        stateLock.lock()
        while !closed {
            if let handle = idleHandles.popLast() {
                checkedOutCount += 1
                stateLock.unlock()
                return SQLitePooledHandleLease(handle, pool: self)
            }
            if openCount + openingCount < maximumConnectionCount {
                return try openLeaseAndUnlock()
            }

            if deadline == nil { deadline = checkoutDeadline() }
            let now = DispatchTime.now().uptimeNanoseconds
            guard let deadline, deadline > now else {
                stateLock.unlock()
                throw maximumConnectionCountError()
            }
            stateLock.wait(timeout: TimeInterval(deadline - now) / 1_000_000_000)
        }
        stateLock.unlock()
        throw databaseClosedError()
    }

    // Called with stateLock held. Reserve capacity before doing filesystem I/O outside the lock.
    private func openLeaseAndUnlock() throws -> SQLitePooledHandleLease {
        openingCount += 1
        let count = openCount + openingCount
        stateLock.unlock()
        warnIfNeeded(aliveHandleCount: count)

        let handle = SQLiteHandle(withPath: path, configuration: configuration)
        do {
            try handle.open()
        } catch {
            stateLock.lock()
            openingCount -= 1
            stateLock.broadcast()
            stateLock.unlock()
            throw error
        }

        stateLock.lock()
        openingCount -= 1
        checkedOutCount += 1
        stateLock.broadcast()
        stateLock.unlock()
        return SQLitePooledHandleLease(handle, pool: self)
    }

    func checkin(_ handle: SQLiteHandle) {
        stateLock.lock()
        assert(checkedOutCount > 0)
        checkedOutCount -= 1
        if !closed && idleHandles.count < maximumIdleConnectionCount {
            idleHandles.append(handle)
        }
        stateLock.broadcast()
        stateLock.unlock()
    }

    func close() {
        stateLock.lock()
        closed = true
        var discarded: [SQLiteHandle] = []
        swap(&discarded, &idleHandles)
        stateLock.broadcast()
        while checkedOutCount > 0 || openingCount > 0 {
            stateLock.wait()
        }
        stateLock.unlock()
        discarded.removeAll()
    }

    func purgeFreeHandles() {
        // Dropping the last in-memory connection would destroy the database.
        if isInMemory {
            purgeStatementCaches()
            return
        }
        var discarded: [SQLiteHandle] = []
        stateLock.lock()
        swap(&discarded, &idleHandles)
        stateLock.unlock()
        discarded.removeAll()
    }

    func purgeStatementCaches() {
        stateLock.lock()
        defer { stateLock.unlock() }
        for handle in idleHandles {
            handle.purgeStatementCache()
        }
    }

    var cachedStatementCount: Int {
        stateLock.lock()
        defer { stateLock.unlock() }
        var total = 0
        for handle in idleHandles {
            total += handle.cachedStatementCount
        }
        return total
    }

    static func purgeFreeHandlesInAllPools() {
        let handlePools = pools.withLock { pools in
            Array(pools.values)
        }
        handlePools.forEach { $0.purgeFreeHandles() }
    }

    static func purgeStatementCachesInAllPools() {
        let handlePools = pools.withLock { pools in
            Array(pools.values)
        }
        handlePools.forEach { $0.purgeStatementCaches() }
    }
}

private extension SQLiteHandlePool {
    func checkoutDeadline() -> UInt64? {
        guard let milliseconds = configuration.connectionCheckoutTimeoutMilliseconds else {
            return nil
        }
        let now = DispatchTime.now().uptimeNanoseconds
        let (nanoseconds, multiplicationOverflow) = UInt64(max(0, milliseconds)).multipliedReportingOverflow(by: 1_000_000)
        guard !multiplicationOverflow else { return UInt64.max }
        let (deadline, additionOverflow) = now.addingReportingOverflow(nanoseconds)
        return additionOverflow ? UInt64.max : deadline
    }

    func warnIfNeeded(aliveHandleCount count: Int) {
        if count > SQLiteHandlePool.maxHardwareConcurrency {
            var warning = "The concurrency of database: \(path) with \(count)"
            warning.append(" exceeds the concurrency of hardware: \(SQLiteHandlePool.maxHardwareConcurrency)")
            SQLiteError.warning(warning)
        }
    }

    func maximumConnectionCountError() -> SQLiteError {
        SQLiteError(
            code: SQLITE_BUSY,
            description: "Timed out waiting for an available database connection. The configured maximum connection count is \(maximumConnectionCount).",
            operation: "open_handle"
        )
    }

    func databaseClosedError() -> SQLiteError {
        SQLiteError(
            code: SQLITE_MISUSE,
            description: "Database is closed.",
            operation: "open_handle"
        )
    }
}
