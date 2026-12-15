import Foundation
import SQLite3
import XCTest
@testable import PoSQLite

final class SQLiteExecutionScopeTests: XCTestCase {
    func testPoolRegistrationReleasesPoolAtEndOfScope() {
        weak var pool: SQLiteHandlePool?
        do {
            let registration = SQLiteHandlePool.Registration(path: ":memory:", configuration: .mobile)
            pool = registration.pool
            XCTAssertNotNil(pool)
        }
        XCTAssertNil(pool)
    }

    func testManualStatementsHoldBindingUntilLastFinalize() throws {
        let database = SQLiteDatabase(path: ":memory:")
        var first = try database.unsafePrepare("SELECT 1")
        var second = try database.unsafePrepare("SELECT 2")
        try first.finalize()
        try first.finalize()
        XCTAssertEqual(try database.scalar("SELECT 3"), .integer(3))
        XCTAssertThrowsError(try database.close()) { error in
            XCTAssertEqual((error as? SQLiteError)?.code, SQLITE_BUSY)
        }
        XCTAssertEqual(try second.step(), .row)
        try second.finalize()
        try database.close()
    }

    func testManualStatementReleasesBindingOnPrepareAndBindFailures() throws {
        let database = SQLiteDatabase(path: ":memory:")
        do {
            _ = try database.unsafePrepare("SELECT * FROM missing_table")
            XCTFail("Expected prepare failure")
        } catch {
            XCTAssertEqual((error as? SQLiteError)?.operation, "prepare")
        }
        do {
            _ = try database.unsafePrepare(SQL("SELECT ?", parameters: [.integer(1), .integer(2)]))
            XCTFail("Expected bind failure")
        } catch {
            XCTAssertEqual((error as? SQLiteError)?.operation, "bind_parameter_count")
        }
        try database.close()
    }

    func testIdlePurgePreservesInMemoryDataUntilClose() throws {
        let database = SQLiteDatabase(path: ":memory:")
        try database.execute("CREATE TABLE items AS SELECT 42 AS value")
        database.purgeIdleConnections()
        XCTAssertTrue(database.isOpen)
        XCTAssertEqual(try database.scalar("SELECT value FROM items"), .integer(42))

        SQLiteDatabase.purgeAllIdleConnections()
        XCTAssertTrue(database.isOpen)
        XCTAssertEqual(try database.scalar("SELECT value FROM items"), .integer(42))
        try database.close()
        XCTAssertFalse(database.isOpen)
    }

    func testMemoryURIsShareTheSingleConnectionPolicy() throws {
        let configuration = SQLiteConfiguration(usesURI: true, maximumConnectionCount: 4, maximumIdleConnectionCount: 0)
        for path in ["file::memory:?cache=private", "file:items?mode=memory&cache=private"] {
            let database = SQLiteDatabase(path: path, configuration: configuration)
            XCTAssertEqual(database.maximumConnectionCount, 1)
            try database.execute("CREATE TABLE items AS SELECT 42 AS value")
            database.purgeIdleConnections()
            XCTAssertEqual(try database.scalar("SELECT value FROM items"), .integer(42))
            try database.close()
        }
    }

    func testConcurrentOpenWaitsForSuccessfulInitialization() throws {
        let configuration = SQLiteConfiguration(additionalPragmas: ["CREATE TABLE items AS SELECT 42 AS value"])
        let database = SQLiteDatabase(path: ":memory:", configuration: configuration)
        DispatchQueue.concurrentPerform(iterations: 16) { _ in
            do {
                try database.open()
                XCTAssertTrue(database.isOpen)
            } catch {
                XCTFail("Concurrent open failed: \(error)")
            }
        }
        XCTAssertEqual(try database.scalar("SELECT value FROM items"), .integer(42))
        try database.close()
    }

    func testFailedOpenReleasesCapacityAndNeverReportsSuccess() throws {
        let configuration = SQLiteConfiguration(additionalPragmas: ["SELECT * FROM missing_table"])
        let database = SQLiteDatabase(path: ":memory:", configuration: configuration)
        DispatchQueue.concurrentPerform(iterations: 16) { _ in
            do {
                try database.open()
                XCTFail("Open succeeded despite invalid connection setup")
            } catch {
                XCTAssertEqual((error as? SQLiteError)?.code, SQLITE_ERROR)
            }
            XCTAssertFalse(database.isOpen)
        }
        try database.close()
    }

    func testTransactionChecksOutBeforeWaitingForWriteLock() throws {
        let configuration = SQLiteConfiguration(connectionCheckoutTimeoutMilliseconds: nil)
        let database = SQLiteDatabase(path: ":memory:", configuration: configuration)
        try database.withTransaction { _ in
            let finished = DispatchSemaphore(value: 0)
            DispatchQueue.global().async {
                defer { finished.signal() }
                do {
                    try database.withTransaction { _ in XCTFail("Expected pool exhaustion") }
                } catch {
                    XCTAssertEqual((error as? SQLiteError)?.code, SQLITE_BUSY)
                }
            }
            XCTAssertEqual(finished.wait(timeout: .now() + .seconds(2)), .success)
        }
        try database.close()
    }

    func testFilePurgeStillReleasesIdleConnection() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let database = SQLiteDatabase(fileURL: url)
        defer {
            try? database.close()
            try? FileManager.default.removeItem(at: url)
        }
        try database.execute("CREATE TABLE items AS SELECT 42 AS value")
        database.purgeIdleConnections()
        XCTAssertFalse(database.isOpen)
        XCTAssertEqual(try database.scalar("SELECT value FROM items"), .integer(42))
    }

    func testWriteCallbackCanReenterDatabaseOnSameConnection() throws {
        let database = SQLiteDatabase(path: ":memory:")
        try database.execute("CREATE TABLE items (value INTEGER)")
        try database.withPreparedStatement("INSERT INTO items VALUES (?)") { statement in
            try database.execute("INSERT INTO items VALUES (1)")
            try database.executeRawScript("INSERT INTO items VALUES (2)")
            try database.withTransaction { transaction in
                try transaction.execute("INSERT INTO items VALUES (3)")
            }
            try statement.bind(position: 1, 4)
            try statement.step()
        }
        XCTAssertEqual(try database.scalar("SELECT SUM(value) FROM items"), .integer(10))
        try database.close()
    }

    func testDatabaseAndTransactionShareSavepointsAndUnwindAfterFailure() throws {
        let database = SQLiteDatabase(path: ":memory:")
        try database.execute("CREATE TABLE items (value INTEGER UNIQUE)")
        try database.withTransaction { outer in
            try database.execute("INSERT INTO items VALUES (1)")
            XCTAssertThrowsError(try database.withTransaction { inner in
                try inner.execute("INSERT INTO items VALUES (2)")
                try outer.execute("INSERT INTO items VALUES (1)")
            }) { error in
                XCTAssertEqual((error as? SQLiteError)?.code, SQLITE_CONSTRAINT)
            }
            try outer.execute("INSERT INTO items VALUES (3)")
        }
        XCTAssertEqual(try database.scalar("SELECT SUM(value) FROM items"), .integer(4))
        try database.close()
    }

    func testReturningReportsCommitFailureWhenStatementIsReset() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let configuration = SQLiteConfiguration(busyTimeoutMilliseconds: 0, journalMode: .delete)
        let writer = SQLiteDatabase(fileURL: url, configuration: configuration)
        let reader = SQLiteDatabase(fileURL: url, configuration: configuration)
        defer {
            try? reader.close()
            try? writer.close()
            try? FileManager.default.removeItem(at: url)
        }
        try writer.execute("CREATE TABLE items AS SELECT 1 AS value")
        try reader.withPreparedStatement("SELECT value FROM items") { statement in
            XCTAssertEqual(try statement.step(), .row)
            // The reader prevents commit when the unfinished RETURNING statement is reset.
            XCTAssertThrowsError(try writer.scalar("INSERT INTO items VALUES (2) RETURNING value")) { error in
                XCTAssertEqual((error as? SQLiteError)?.code, SQLITE_BUSY)
            }
        }
        XCTAssertEqual(try writer.scalar("SELECT COUNT(*) FROM items"), .integer(1))
    }
}
