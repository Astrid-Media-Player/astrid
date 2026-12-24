import Darwin
import Foundation
import SwiftData
import Testing

@testable import Astrid

@MainActor
struct PersistenceProcessTerminationTests {
    private let transactionScript = """
        import sqlite3
        import sys
        import time

        store, mode, marker = sys.argv[1:4]
        connection = sqlite3.connect(store, isolation_level=None, timeout=10)
        connection.execute("PRAGMA busy_timeout = 10000")
        connection.execute("BEGIN IMMEDIATE")
        connection.execute(
            "UPDATE ZSAVEDSERVER SET ZSERVERID = ?, ZBASEURL = ?",
            (mode, "https://" + mode + ".test"),
        )
        tables = [
            row[0]
            for row in connection.execute(
                "SELECT name FROM sqlite_master WHERE type = 'table'"
            )
        ]
        delay_table = next(
            (
                name
                for name in tables
                if any(
                    column[1] == "ZSECONDS"
                    for column in connection.execute(f"PRAGMA table_info({name})")
                )
            ),
            None,
        )
        if delay_table is not None:
            connection.execute(
                f"UPDATE {delay_table} SET ZSECONDS = ?",
                (9.5 if mode == "committed" else 8.5,),
            )
        if mode == "committed":
            connection.execute("COMMIT")
        with open(marker, "w", encoding="utf-8") as handle:
            handle.write("ready")
        time.sleep(60)
        """

    private func startTransactionProcess(
        storeURL: URL, mode: String, marker: URL
    ) throws -> Process {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        process.arguments = [
            "-c", transactionScript, storeURL.path, mode, marker.path
        ]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        return process
    }

    private func waitForReadyMarker(_ marker: URL, process: Process) async throws {
        for _ in 0..<500 {
            if FileManager.default.fileExists(atPath: marker.path) { return }
            if !process.isRunning {
                throw NSError(
                    domain: "PersistenceProcessTerminationTests", code: Int(process.terminationStatus),
                    userInfo: [NSLocalizedDescriptionKey: "Child transaction exited before ready"])
            }
            try await Task.sleep(for: .milliseconds(10))
        }
        throw NSError(
            domain: "PersistenceProcessTerminationTests", code: 1,
            userInfo: [NSLocalizedDescriptionKey: "Timed out waiting for child transaction"])
    }

    private func verifyStore(
        at storeURL: URL, serverID: String, baseURL: String, delay: Double
    ) throws {
        let startup = AstridPersistence.open(storeURL: storeURL)
        let container = try #require(
            startup.container, "\(startup.failure?.diagnosticDetails ?? "")")
        let context = ModelContext(container)
        let server = try context.fetch(FetchDescriptor<SavedServer>()).first
        #expect(server?.serverID == serverID)
        #expect(server?.baseURL == baseURL)
        let subtitleDelay = try context.fetch(FetchDescriptor<SubtitleDelay>()).first
        #expect(subtitleDelay?.seconds == delay)
    }

    @Test(
        .disabled(
            if: PersistenceTestEnvironment.isAppSandboxed,
            "Spawns a child transaction process; run Scripts/check-persistence.sh --tests outside the App Sandbox."
        )
    )
    func sigkillBeforeCommitRollsBackAndAfterCommitKeepsAtomicChanges() async throws {
        let directory = try PersistenceTestSupport.makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let storeURL = directory.appending(path: "process.store")
        let schemaNumber = AstridCurrentSchema.versionIdentifier.major
        try PersistenceTestSupport.seedClosedCurrentStore(
            at: storeURL, schemaNumber: schemaNumber)

        let uncommittedMarker = directory.appending(path: "uncommitted.ready")
        let uncommitted = try startTransactionProcess(
            storeURL: storeURL, mode: "uncommitted", marker: uncommittedMarker)
        defer {
            if uncommitted.isRunning {
                kill(uncommitted.processIdentifier, SIGKILL)
                uncommitted.waitUntilExit()
            }
        }
        try await waitForReadyMarker(uncommittedMarker, process: uncommitted)
        kill(uncommitted.processIdentifier, SIGKILL)
        uncommitted.waitUntilExit()
        #expect(uncommitted.terminationReason == .uncaughtSignal)
        try verifyStore(
            at: storeURL, serverID: "server-\(schemaNumber)",
            baseURL: "https://silo.test", delay: 1.5)

        let committedMarker = directory.appending(path: "committed.ready")
        let committed = try startTransactionProcess(
            storeURL: storeURL, mode: "committed", marker: committedMarker)
        defer {
            if committed.isRunning {
                kill(committed.processIdentifier, SIGKILL)
                committed.waitUntilExit()
            }
        }
        try await waitForReadyMarker(committedMarker, process: committed)
        kill(committed.processIdentifier, SIGKILL)
        committed.waitUntilExit()
        #expect(committed.terminationReason == .uncaughtSignal)
        try verifyStore(
            at: storeURL, serverID: "committed",
            baseURL: "https://committed.test", delay: 9.5)
    }
}
