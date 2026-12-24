import Foundation
import SwiftData
import Testing

@testable import Astrid

@MainActor
struct PersistencePreflightTests {
    @Test(
        .disabled(
            if: PersistenceTestEnvironment.isAppSandboxed,
            "Spawns python3 to hold a read-only SQLite connection; run Scripts/check-persistence.sh --tests outside the App Sandbox."
        )
    )
    func readOnlySQLiteConnectionDoesNotProduceAFalseLockFailure() throws {
        let directory = try PersistenceTestSupport.makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let storeURL = directory.appending(path: "shared-reader.store")
        let schemaNumber = AstridCurrentSchema.versionIdentifier.major
        try PersistenceTestSupport.seedClosedCurrentStore(
            at: storeURL, schemaNumber: schemaNumber)

        let markerURL = directory.appending(path: "reader-ready.marker")
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        process.arguments = [
            "-c",
            """
            import sqlite3, sys, time
            connection = sqlite3.connect(sys.argv[1], isolation_level=None)
            connection.execute("BEGIN")
            connection.execute("SELECT COUNT(*) FROM Z_METADATA").fetchone()
            open(sys.argv[2], "w").close()
            time.sleep(30)
            """,
            storeURL.path,
            markerURL.path
        ]
        process.standardOutput = Pipe()
        process.standardError = Pipe()
        try process.run()
        defer {
            if process.isRunning { process.terminate() }
            process.waitUntilExit()
        }
        let deadline = Date().addingTimeInterval(10)
        while !FileManager.default.fileExists(atPath: markerURL.path), Date() < deadline {
            Thread.sleep(forTimeInterval: 0.05)
        }
        #expect(FileManager.default.fileExists(atPath: markerURL.path))

        let startup = AstridPersistence.open(storeURL: storeURL)
        let container = try #require(
            startup.container, "\(startup.failure?.diagnosticDetails ?? "")")
        try PersistenceTestSupport.verifyFixtures(
            for: schemaNumber, in: ModelContext(container))
    }
}
