//
//  DownloadStorageConventionsTests.swift
//  AstridTests
//
//  Default Application Support storage, Reset to Default, unavailable external
//  volumes, permission failures, insufficient migration space, interrupted
//  migrations and Finder reveal in download settings.
//

import Foundation
import SwiftData
import Testing

@testable import Astrid

private struct ConventionCapabilityReader: DownloadCapabilityReading, Sendable {
    let capability: DownloadCapability
    func downloadCapability(_ scope: ProfileScope) async throws -> DownloadCapability { capability }
}

private struct ConventionHomeReading: HomeReading {
    func layout(
        _ scope: ProfileScope, includeCards: Int, itemLimit: Int, posterWidth: Int?
    ) async throws -> HomeLayout {
        HomeLayout(sections: [], includedSections: [])
    }
    func sectionItems(sectionID: String, _ scope: ProfileScope, itemLimit: Int?) async throws -> HomeSection {
        throw SiloAPIError.network(URLError(.unsupportedURL))
    }
    func libraries(_ scope: ProfileScope) async throws -> [Library] { [] }
    func dismissCard(surface: String, itemID: String, body: HomeDismissal, _ scope: ProfileScope) async throws {}
    func setFavorite(_ favorite: Bool, itemID: String, _ scope: ProfileScope) async throws {}
    func setWatchlist(_ inWatchlist: Bool, itemID: String, _ scope: ProfileScope) async throws {}
}

@MainActor
struct DownloadStorageConventionsTests {
    private let base = URL(string: "http://a.test:8090")!
    private let media = Data("0123456789ab".utf8)

    private func tempRoot(_ label: String) -> URL {
        FileManager.default.temporaryDirectory.appending(path: "astrid-\(label)-\(UUID().uuidString)")
    }

    private func container() throws -> ModelContainer {
        try ModelContainer(
            for: SavedServer.self, OfflineDownloadRecord.self, OfflineProgressRecord.self,
            DownloadSubscriptionRecord.self, DownloadQueuePriorityRecord.self, DownloadReplacementRecord.self,
            DownloadWaitRecord.self,
            DownloadStoragePreference.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true))
    }

    private func controller(
        context: ModelContext, store: OfflineDownloadStore?, defaultRoot: URL? = nil
    ) -> WebSessionController {
        let controller = WebSessionController(modelContext: context, openExternal: { _ in })
        controller.downloadsCapabilityReader = ConventionCapabilityReader(
            capability: managerCapability())
        controller.downloadsService = ScriptedDownloadService()
        controller.downloadsFileTransfer = ScriptedFileTransfer()
        if let store { controller.downloadsStore = store }
        if let defaultRoot { controller.downloadsDefaultDirectoryOverride = defaultRoot }
        controller.homeModel = HomeModel(
            client: ConventionHomeReading(), baseURL: base,
            profile: AccountProfile(
                id: "p1", name: "Laura", avatarURL: nil, hasPIN: false, isChild: false,
                isPrimary: true),
            accountName: "laura",
            scope: { [base] in
                ProfileScope(baseURL: base, accessToken: "token", profileID: "p1", profileToken: nil)
            },
            posterWidth: { nil })
        return controller
    }

    @discardableResult
    private func seedDownload(
        controller: WebSessionController
    ) throws -> (record: OfflineDownloadRecord, mediaURL: URL) {
        let manager = try #require(controller.makeDownloadsManagerIfNeeded())
        let entry = DownloadEntry(id: "dl-1", contentID: "movie:heat", status: "ready")
        let record = OfflineDownloadRecord(
            serverURL: base.absoluteString, profileID: "p1", entry: entry,
            title: "Heat", subtitle: nil, kind: "movie",
            seriesID: nil, seasonNumber: nil, episodeNumber: nil, phase: .ready)
        record.hasManifest = true
        record.mediaFileName = "Heat (1995).mp4"
        record.fileSize = Int64(media.count)
        record.bytesDownloaded = Int64(media.count)
        record.completedAt = "2026-01-02T03:04:05.000Z"
        controller.modelContext.insert(record)
        try controller.modelContext.save()
        let store = manager.store
        let mediaURL = store.mediaURL(
            serverURL: manager.serverURL, profileID: "p1", downloadID: "dl-1",
            fileName: "Heat (1995).mp4")
        try FileManager.default.createDirectory(
            at: mediaURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try media.write(to: mediaURL)
        manager.reloadLocal()
        #expect(manager.records.first?.isPlayable == true)
        return (record, mediaURL)
    }

    @Test
    func resetToDefaultMigratesDownloadsClearsPreferenceAndSurvivesRestart() async throws {
        let oldRoot = tempRoot("custom")
        let defaultRoot = tempRoot("default")
        try FileManager.default.createDirectory(at: oldRoot, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: defaultRoot, withIntermediateDirectories: true)
        defer {
            try? FileManager.default.removeItem(at: oldRoot)
            try? FileManager.default.removeItem(at: defaultRoot)
        }
        let modelContainer = try container()
        let context = ModelContext(modelContainer)
        let first = controller(
            context: context, store: OfflineDownloadStore(root: oldRoot), defaultRoot: defaultRoot)
        let seeded = try seedDownload(controller: first)
        #expect(first.downloadsLibraryState(try #require(first.downloadsManager))
            .downloadDirectoryIsDefault == false)

        let choice = try await first.handleDownloadsResetDirectory(nil)
        #expect(choice.path == defaultRoot.path)
        #expect(choice.isDefault)
        #expect(choice.existingDownloadCount == 1)
        let state = try await first.handleDownloadsSetDirectory(["migrate": .bool(true)])
        #expect(state.downloadDirectory == defaultRoot.path)
        #expect(state.downloadDirectoryIsDefault == true)
        #expect(state.migration?.state == "completed")
        #expect(first.downloadsManager?.store.root.path == defaultRoot.path)
        #expect(first.downloadsManager?.records.first?.isPlayable == true)
        #expect(!FileManager.default.fileExists(atPath: seeded.mediaURL.path))
        let preferences = try context.fetch(FetchDescriptor<DownloadStoragePreference>())
        #expect(preferences.first?.directoryPath == nil)
        #expect(preferences.first?.bookmark == nil)

        let restarted = controller(
            context: ModelContext(modelContainer), store: nil, defaultRoot: defaultRoot)
        let manager = try #require(restarted.makeDownloadsManagerIfNeeded())
        #expect(manager.store.root.path == defaultRoot.path)
        #expect(manager.records.first?.isPlayable == true)
        restarted.retireDownloadsModel()
        first.retireDownloadsModel()
    }

    @Test
    func unavailableExternalFolderPreservesRecordsAndRecoversWhenItReturns() async throws {
        let customRoot = tempRoot("external")
        let parkedRoot = tempRoot("parked")
        try FileManager.default.createDirectory(at: customRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: parkedRoot) }
        let modelContainer = try container()
        let context = ModelContext(modelContainer)
        let controller = controller(
            context: context, store: OfflineDownloadStore(root: customRoot),
            defaultRoot: tempRoot("unused-default"))
        let seeded = try seedDownload(controller: controller)
        let manager = try #require(controller.downloadsManager)

        try FileManager.default.moveItem(at: customRoot, to: parkedRoot)
        manager.reloadLocal()
        #expect(!manager.isStorageAvailable)
        #expect(manager.storageIssue != nil)
        #expect(manager.records.first?.phase == .ready)
        #expect(manager.records.first?.isPlayable == true)
        let unavailableState = controller.downloadsLibraryState(manager)
        #expect(unavailableState.storageAvailable == false)
        #expect(unavailableState.storageIssue == manager.storageIssue)
        #expect(manager.offlinePlaybackData(downloadID: "dl-1") == nil)
        controller.downloadsDirectoryPicker = { tempRoot("pick") }
        do {
            _ = try await controller.handleDownloadsChooseDirectory(nil)
            Issue.record("expected unavailable storage to block a folder move")
        } catch let error as WebBridgeError {
            #expect(error.message.contains("unavailable"))
        }

        try FileManager.default.moveItem(at: parkedRoot, to: customRoot)
        manager.reloadLocal()
        #expect(manager.isStorageAvailable)
        #expect(manager.storageIssue == nil)
        #expect(manager.records.first?.isPlayable == true)
        #expect(FileManager.default.fileExists(atPath: seeded.mediaURL.path))
        controller.retireDownloadsModel()
        try? FileManager.default.removeItem(at: customRoot)
    }

    @Test
    func permissionFailureIsReportedWithoutDamagingRecords() throws {
        let customRoot = tempRoot("permissions")
        try FileManager.default.createDirectory(at: customRoot, withIntermediateDirectories: true)
        defer {
            try? FileManager.default.setAttributes(
                [.posixPermissions: 0o700], ofItemAtPath: customRoot.path)
            try? FileManager.default.removeItem(at: customRoot)
        }
        let modelContainer = try container()
        let controller = controller(
            context: ModelContext(modelContainer),
            store: OfflineDownloadStore(root: customRoot), defaultRoot: tempRoot("unused-default"))
        try seedDownload(controller: controller)
        let manager = try #require(controller.downloadsManager)
        try FileManager.default.setAttributes(
            [.posixPermissions: 0o500], ofItemAtPath: customRoot.path)
        manager.reloadLocal()
        #expect(!manager.isStorageAvailable)
        #expect(manager.storageIssue?.contains("permissions") == true)
        #expect(manager.records.first?.phase == .ready)
        #expect(manager.records.first?.isPlayable == true)

        try FileManager.default.setAttributes(
            [.posixPermissions: 0o700], ofItemAtPath: customRoot.path)
        manager.reloadLocal()
        #expect(manager.isStorageAvailable)
        #expect(manager.storageIssue == nil)
        controller.retireDownloadsModel()
    }

    @Test
    func interruptedMigrationCleansStagingAndResumesFromVerifiedCopies() async throws {
        let oldRoot = tempRoot("interrupted-old")
        let newRoot = tempRoot("interrupted-new")
        try FileManager.default.createDirectory(at: oldRoot, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: newRoot, withIntermediateDirectories: true)
        defer {
            try? FileManager.default.removeItem(at: oldRoot)
            try? FileManager.default.removeItem(at: newRoot)
        }
        let modelContainer = try container()
        let context = ModelContext(modelContainer)
        let first = controller(
            context: context, store: OfflineDownloadStore(root: oldRoot))
        _ = try seedDownload(controller: first)
        let relativeDirectories = try DownloadDirectoryMigrator.managedDownloadDirectories(in: oldRoot)
        #expect(relativeDirectories.count == 1)
        for relative in relativeDirectories {
            let source = oldRoot.appendingPathComponent(relative, isDirectory: true)
            let destination = newRoot.appendingPathComponent(relative, isDirectory: true)
            try FileManager.default.createDirectory(
                at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
            try FileManager.default.copyItem(at: source, to: destination)
        }
        let stale = newRoot.appendingPathComponent(".astrid-migration-interrupted", isDirectory: true)
        try FileManager.default.createDirectory(at: stale, withIntermediateDirectories: true)
        try Data("partial".utf8).write(to: stale.appendingPathComponent("partial.bin"))

        first.downloadsDirectoryPicker = { newRoot }
        _ = try await first.handleDownloadsChooseDirectory(nil)
        let state = try await first.handleDownloadsSetDirectory(["migrate": .bool(true)])
        #expect(state.migration?.state == "completed")
        #expect(!FileManager.default.fileExists(atPath: stale.path))
        #expect(first.downloadsManager?.records.first?.isPlayable == true)
        #expect(try DownloadDirectoryMigrator.managedDownloadDirectories(in: oldRoot).isEmpty)
        let movedMedia = try #require(first.downloadsManager?.localMediaURL(downloadID: "dl-1"))
        #expect(movedMedia.path.hasPrefix(newRoot.path))
        first.retireDownloadsModel()
    }

    @Test
    func migrationPreflightRejectsInsufficientSpaceAndPermissionFailuresWithoutLosingFiles() async throws {
        let oldRoot = tempRoot("migration-old")
        let newRoot = tempRoot("migration-new")
        try FileManager.default.createDirectory(at: oldRoot, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: newRoot, withIntermediateDirectories: true)
        defer {
            try? FileManager.default.setAttributes(
                [.posixPermissions: 0o700], ofItemAtPath: newRoot.path)
            try? FileManager.default.removeItem(at: oldRoot)
            try? FileManager.default.removeItem(at: newRoot)
        }
        let oldStore = OfflineDownloadStore(root: oldRoot)
        let directory = oldStore.directory(
            serverURL: base.absoluteString, profileID: "p1", downloadID: "dl-1")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try media.write(to: directory.appendingPathComponent("Heat (1995).mp4"))

        do {
            _ = try await DownloadDirectoryMigrator.migrate(
                from: oldRoot, to: newRoot, availableCapacityProvider: { _ in 0 },
                progress: { _ in })
            Issue.record("expected insufficient space")
        } catch let error as DownloadDirectoryMigrator.MigrationError {
            #expect(error == .insufficientSpace)
            #expect(error.errorDescription?.contains("enough space") == true)
        }
        #expect(FileManager.default.fileExists(atPath: directory.appendingPathComponent("Heat (1995).mp4").path))
        #expect(try DownloadDirectoryMigrator.managedDownloadDirectories(in: newRoot).isEmpty)

        try FileManager.default.setAttributes(
            [.posixPermissions: 0o500], ofItemAtPath: newRoot.path)
        do {
            _ = try await DownloadDirectoryMigrator.migrate(
                from: oldRoot, to: newRoot, progress: { _ in })
            Issue.record("expected permission failure")
        } catch let error as DownloadDirectoryMigrator.MigrationError {
            #expect(error == .copyFailed("staging"))
        }
        #expect(FileManager.default.fileExists(atPath: directory.appendingPathComponent("Heat (1995).mp4").path))
    }

    @Test
    func finderRevealTargetsTheFolderAndDownloadedFileAndReportsUnavailableStorage() throws {
        let root = tempRoot("reveal")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let modelContainer = try container()
        let controller = controller(
            context: ModelContext(modelContainer),
            store: OfflineDownloadStore(root: root), defaultRoot: tempRoot("unused-default"))
        let seeded = try seedDownload(controller: controller)
        var revealed: [[URL]] = []
        controller.downloadsRevealHandler = { urls in revealed.append(urls) }
        try controller.handleDownloadsRevealDirectory(nil)
        #expect(revealed.last?.first?.standardizedFileURL.path == root.standardizedFileURL.path)
        try controller.handleDownloadsReveal(["downloadID": .string("dl-1")])
        #expect(revealed.last?.first?.standardizedFileURL.path == seeded.mediaURL.standardizedFileURL.path)

        try FileManager.default.removeItem(at: root)
        controller.downloadsManager?.reloadLocal()
        #expect(throws: WebBridgeError.self) {
            try controller.handleDownloadsRevealDirectory(nil)
        }
        #expect(revealed.count == 2)
        controller.retireDownloadsModel()
    }

    @Test
    func legacyManagedDownloadMovesIntoCurrentStoreWithoutTouchingOtherFiles() throws {
        let base = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        let legacy = base.appending(path: "legacy")
        let current = base.appending(path: "current")
        try FileManager.default.createDirectory(at: legacy, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: current, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }
        let destinationStore = OfflineDownloadStore(root: current)
        let legacyStore = OfflineDownloadStore(root: legacy)
        let directory = legacyStore.directory(
            serverURL: "http://a.test:8090", profileID: "p1", downloadID: "dl-1")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try Data("legacy".utf8).write(to: directory.appendingPathComponent("Heat.mp4"))
        let unknown = legacyStore.profileDirectory(
            serverURL: "http://a.test:8090", profileID: "p1")
            .appendingPathComponent("keep.txt")
        try Data("keep".utf8).write(to: unknown)

        #expect(OfflineDownloadStore.migrateDownloadIfNeeded(
            from: legacy, to: destinationStore, serverURL: "http://a.test:8090",
            profileID: "p1", downloadID: "dl-1"))
        let moved = destinationStore.mediaURL(
            serverURL: "http://a.test:8090", profileID: "p1", downloadID: "dl-1",
            fileName: "Heat.mp4")
        #expect(FileManager.default.fileExists(atPath: moved.path))
        #expect(!FileManager.default.fileExists(atPath: directory.path))
        #expect(FileManager.default.fileExists(atPath: unknown.path))
    }
}

// MARK: - Moving the library

extension DownloadStorageConventionsTests {
    @Test
    func aProfileOpenedDuringAMoveFollowsTheFiles() async throws {
        let oldRoot = tempRoot("move-old")
        let newRoot = tempRoot("move-new")
        try FileManager.default.createDirectory(at: oldRoot, withIntermediateDirectories: true)
        defer {
            try? FileManager.default.removeItem(at: oldRoot)
            try? FileManager.default.removeItem(at: newRoot)
        }
        let controller = controller(
            context: ModelContext(try container()), store: OfflineDownloadStore(root: oldRoot), defaultRoot: newRoot)
        let seeded = try seedDownload(controller: controller)
        _ = try await controller.handleDownloadsResetDirectory(nil)
        var reopened: DownloadManager?
        controller.emit = { [weak controller] _, _ in
            guard let controller, reopened == nil, controller.isMovingDownloads else { return }
            #expect(throws: WebBridgeError.self) { try controller.requireDownloadsSettled() }
            controller.retireDownloadsModel()
            reopened = controller.makeDownloadsManagerIfNeeded()
            #expect(reopened?.canChangeFiles == false)
        }
        _ = try await controller.handleDownloadsSetDirectory(["migrate": .bool(true)])

        let manager = try #require(reopened)
        #expect(manager.canChangeFiles)
        #expect(manager.store.root.path == newRoot.path)
        #expect(manager.localMediaURL(downloadID: "dl-1") != nil)
        #expect(!FileManager.default.fileExists(atPath: seeded.mediaURL.path))
        controller.retireDownloadsModel()
    }

    @Test
    func deletionsAreRefusedWhileTheLibraryIsBeingCopied() async throws {
        let root = tempRoot("move-delete")
        defer { try? FileManager.default.removeItem(at: root) }
        let controller = controller(
            context: ModelContext(try container()), store: OfflineDownloadStore(root: root))
        let seeded = try seedDownload(controller: controller)
        let manager = try #require(controller.downloadsManager)
        await manager.beginStorageMove()
        await manager.deleteDownload("dl-1")
        manager.sync()
        #expect(manager.syncTask == nil)
        #expect(FileManager.default.fileExists(atPath: seeded.mediaURL.path))
        manager.endStorageMove(root: nil)
        await manager.deleteDownload("dl-1")
        #expect(!FileManager.default.fileExists(atPath: seeded.mediaURL.path))
        controller.retireDownloadsModel()
    }

    @Test
    func anUnreadableLibraryIsNotMistakenForAnEmptyOne() async throws {
        let oldRoot = tempRoot("unreadable-old")
        let newRoot = tempRoot("unreadable-new")
        defer {
            try? FileManager.default.removeItem(at: oldRoot)
            try? FileManager.default.removeItem(at: newRoot)
        }
        let controller = controller(
            context: ModelContext(try container()), store: OfflineDownloadStore(root: oldRoot))
        let profile = try seedDownload(controller: controller).mediaURL
            .deletingLastPathComponent().deletingLastPathComponent()
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: profile.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: profile.path) }
        #expect(throws: (any Error).self) { try DownloadDirectoryMigrator.snapshot(in: oldRoot) }
        await #expect(throws: DownloadDirectoryMigrator.MigrationError.copyFailed("source")) {
            try await DownloadDirectoryMigrator.migrate(from: oldRoot, to: newRoot) { _ in }
        }
        controller.retireDownloadsModel()
    }

    @Test
    func aMovedFolderIsFollowedAndItsBookmarkRenewed() throws {
        let original = tempRoot("bookmark-a")
        let moved = tempRoot("bookmark-b")
        try FileManager.default.createDirectory(at: original, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: moved) }
        let context = ModelContext(try container())
        let bookmark = try original.bookmarkData(options: [.withSecurityScope])
        context.insert(DownloadStoragePreference(directoryPath: original.path, bookmark: bookmark))
        try context.save()
        try FileManager.default.moveItem(at: original, to: moved)

        let controller = controller(context: context, store: nil)
        #expect(controller.resolveStoredDownloadRoot()?.lastPathComponent == moved.lastPathComponent)
        let preference = try #require(try context.fetch(FetchDescriptor<DownloadStoragePreference>()).first)
        #expect(preference.directoryPath?.hasSuffix(moved.lastPathComponent) == true)
        #expect(preference.bookmark != bookmark)
        controller.stopDownloadStorageAccess()
    }

    @Test
    func aCopiedPartialFileKeepsItsResumeValidator() async throws {
        let source = tempRoot("xattr-a")
        let copy = tempRoot("xattr-b")
        defer {
            try? FileManager.default.removeItem(at: source)
            try? FileManager.default.removeItem(at: copy)
        }
        try media.write(to: source)
        let name = "lewislarsen.Astrid.download-validator"
        #expect(setxattr(source.path, name, "etag", 4, 0, 0) == 0)
        var completed: Int64 = 0
        try await DownloadDirectoryMigrator.copyFile(
            from: source, to: copy, completed: &completed, totalBytes: 12) { _ in }
        #expect(try Data(contentsOf: copy) == media)
        #expect(getxattr(copy.path, name, nil, 0, 0, 0) == 4)
    }
}
