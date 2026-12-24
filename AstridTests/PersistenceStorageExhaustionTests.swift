import Darwin
import Foundation
import SwiftData
import Testing

@testable import Astrid

@MainActor
struct PersistenceStorageExhaustionTests {
    private struct IsolatedVolume {
        let root: URL
        let mountPoint: URL

        static func create() throws -> IsolatedVolume {
            let root = FileManager.default.temporaryDirectory
                .appending(path: "astrid-exhaustion-\(UUID().uuidString)", directoryHint: .isDirectory)
            let mountPoint = root.appending(path: "volume", directoryHint: .isDirectory)
            let image = root.appending(path: "volume.dmg")
            try FileManager.default.createDirectory(
                at: mountPoint, withIntermediateDirectories: true)
            do {
                try runHdiutil([
                    "create", "-size", "4m", "-fs", "HFS+",
                    "-volname", "AstridExhaustionTest", image.path
                ])
                try runHdiutil([
                    "attach", "-nobrowse", "-noverify",
                    "-mountpoint", mountPoint.path, image.path
                ])
            } catch {
                try? FileManager.default.removeItem(at: root)
                throw error
            }
            return IsolatedVolume(root: root, mountPoint: mountPoint)
        }

        func cleanup() {
            _ = try? Self.runHdiutil(["detach", "-force", mountPoint.path])
            try? FileManager.default.removeItem(at: root)
        }

        static func runHdiutil(_ arguments: [String]) throws {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/hdiutil")
            process.arguments = arguments
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            try process.run()
            process.waitUntilExit()
            guard process.terminationStatus == 0 else {
                throw NSError(
                    domain: "PersistenceStorageExhaustionTests", code: Int(process.terminationStatus),
                    userInfo: [NSLocalizedDescriptionKey: "hdiutil failed: \(arguments.first ?? "")"])
            }
        }
    }

    private func fillVolume(_ volume: IsolatedVolume, leavingBytes: Int64) throws {
        var stats = statfs()
        guard statfs(volume.mountPoint.path, &stats) == 0 else {
            throw NSError(
                domain: "PersistenceStorageExhaustionTests", code: 1,
                userInfo: [NSLocalizedDescriptionKey: "Could not read volume capacity"])
        }
        let free = Int64(stats.f_bavail) * Int64(stats.f_bsize)
        let target = max(0, free - leavingBytes)
        guard target > 0 else { return }
        let filler = volume.mountPoint.appending(path: "fill.bin")
        FileManager.default.createFile(atPath: filler.path, contents: nil)
        let handle = try FileHandle(forWritingTo: filler)
        defer { try? handle.close() }
        let chunkSize = 64 * 1024
        let chunk = Data(repeating: 0, count: chunkSize)
        var remaining = target
        while remaining > 0 {
            let count = Int(min(Int64(chunkSize), remaining))
            do {
                try handle.write(contentsOf: count == chunkSize ? chunk : Data(repeating: 0, count: count))
            } catch {
                break
            }
            remaining -= Int64(count)
        }
        guard statfs(volume.mountPoint.path, &stats) == 0 else { return }
        let remainingBytes = Int64(stats.f_bavail) * Int64(stats.f_bsize)
        guard remainingBytes <= leavingBytes * 2 else {
            throw NSError(
                domain: "PersistenceStorageExhaustionTests", code: 2,
                userInfo: [NSLocalizedDescriptionKey: "Could not fill isolated volume"])
        }
    }

    @Test(
        .disabled(
            if: PersistenceTestEnvironment.isAppSandboxed,
            "Creates a disk image with hdiutil; run Scripts/check-persistence.sh --tests outside the App Sandbox."
        )
    )
    func sqliteExhaustionRollsBackAndRecoversAfterSpaceIsFreed() throws {
        let volume = try IsolatedVolume.create()
        defer { volume.cleanup() }
        let storeURL = volume.mountPoint.appending(path: "exhausted.store")
        let addressURL = try #require(URL(string: "https://baseline.test"))
        let address = try #require(ServerAddress(addressURL))
        do {
            let startup = AstridPersistence.open(storeURL: storeURL)
            let container = try #require(
                startup.container, "\(startup.failure?.diagnosticDetails ?? "")")
            let context = ModelContext(container)
            context.autosaveEnabled = false
            context.insert(SavedServer(
                verified: VerifiedServer(
                    address: address, needsSetup: false, serverID: "baseline")))
            try context.save()

            try fillVolume(volume, leavingBytes: 64 * 1024)
            context.insert(EpisodeAudio(
                server: "s", profile: "p", episode: "ep", file: 1, ordinal: 1,
                track: Data(count: 1_000_000)))
            context.insert(SubtitleDelay(
                server: "s", profile: "p", item: "partial", seconds: 2))
            let saved = context.saveReportingFailure(
                operation: "storageExhaustionTest", storeURL: storeURL)
            #expect(saved == false)
            #expect(try context.fetch(FetchDescriptor<EpisodeAudio>()).isEmpty)
            #expect(try context.fetch(FetchDescriptor<SubtitleDelay>()).isEmpty)
            #expect(try context.fetch(FetchDescriptor<SavedServer>()).count == 1)

            try? FileManager.default.removeItem(
                at: volume.mountPoint.appending(path: "fill.bin"))
            context.insert(SubtitleDelay(
                server: "s", profile: "p", item: "recovered", seconds: 2))
            try context.save()
            #expect(try context.fetch(FetchDescriptor<SubtitleDelay>()).count == 1)
        }

        let reopened = AstridPersistence.open(storeURL: storeURL)
        let container = try #require(
            reopened.container, "\(reopened.failure?.diagnosticDetails ?? "")")
        let context = ModelContext(container)
        #expect(try context.fetch(FetchDescriptor<SavedServer>()).count == 1)
        #expect(try context.fetch(FetchDescriptor<EpisodeAudio>()).isEmpty)
        #expect(try context.fetch(FetchDescriptor<SubtitleDelay>()).count == 1)
        #expect(try context.fetch(FetchDescriptor<SubtitleDelay>()).first?.item == "recovered")
    }

    @Test(
        .disabled(
            if: PersistenceTestEnvironment.isAppSandboxed,
            "Creates a disk image with hdiutil; run Scripts/check-persistence.sh --tests outside the App Sandbox."
        )
    )
    func backupUnderExhaustionFailsControlledAndRetriesAfterSpaceIsFreed() throws {
        let volume = try IsolatedVolume.create()
        defer { volume.cleanup() }
        let storeURL = volume.mountPoint.appending(path: "legacy.store")
        try autoreleasepool {
            let schema = Schema(versionedSchema: AstridSchemaV4.self)
            let container = try ModelContainer(
                for: schema,
                configurations: [ModelConfiguration(schema: schema, url: storeURL)])
            try PersistenceTestSupport.insertFixtures(for: 4, into: ModelContext(container))
        }
        try fillVolume(volume, leavingBytes: 32 * 1024)

        let failed = AstridPersistence.open(storeURL: storeURL)
        #expect(failed.container == nil)
        let failure = try #require(failed.failure)
        #expect(failure.kind == .backupFailed)
        #expect(FileManager.default.fileExists(atPath: storeURL.path))
        #expect(AstridPersistenceBackup.validBackups(for: storeURL).isEmpty)

        try? FileManager.default.removeItem(
            at: volume.mountPoint.appending(path: "fill.bin"))
        let retried = AstridPersistence.open(storeURL: storeURL)
        let container = try #require(
            retried.container, "\(retried.failure?.diagnosticDetails ?? "")")
        try PersistenceTestSupport.verifyFixtures(for: 4, in: ModelContext(container))
        let backups = AstridPersistenceBackup.validBackups(for: storeURL)
        #expect(backups.count == 1)
        try AstridPersistenceBackup.validateBackup(at: try #require(backups.first))
    }
}
