//
//  WebSessionControllerDownloadStorageTests.swift
//  AstridTests
//
//  Choosing a download folder, moving existing downloads and surviving a
//  controller restart through the persisted storage bookmark.
//

import Foundation
import SwiftData
import Testing

@testable import Astrid

private struct StorageCapabilityReader: DownloadCapabilityReading, Sendable {
    let capability: DownloadCapability
    func downloadCapability(_ scope: ProfileScope) async throws -> DownloadCapability { capability }
}

private struct StorageHomeReading: HomeReading {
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
struct WebSessionControllerDownloadStorageTests {
    private let base = URL(string: "http://a.test:8090")!
    private let media = Data("0123456789ab".utf8)

    private func container() throws -> ModelContainer {
        try ModelContainer(
            for: SavedServer.self, OfflineDownloadRecord.self, OfflineProgressRecord.self,
            DownloadSubscriptionRecord.self, DownloadQueuePriorityRecord.self, DownloadReplacementRecord.self,
            DownloadWaitRecord.self,
            DownloadStoragePreference.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true))
    }

    private func controller(
        context: ModelContext, store: OfflineDownloadStore?
    ) -> WebSessionController {
        let controller = WebSessionController(modelContext: context, openExternal: { _ in })
        controller.downloadsCapabilityReader = StorageCapabilityReader(
            capability: managerCapability())
        controller.downloadsService = ScriptedDownloadService()
        controller.downloadsFileTransfer = ScriptedFileTransfer()
        if let store { controller.downloadsStore = store }
        controller.homeModel = HomeModel(
            client: StorageHomeReading(), baseURL: base,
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

    private func seedDownload(
        controller: WebSessionController, root: URL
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
    func chooseAndMigrateMovesManagedDownloadsAndPersistsTheNewFolder() async throws {
        let oldRoot = FileManager.default.temporaryDirectory.appending(path: "astrid-old-\(UUID().uuidString)")
        let newRoot = FileManager.default.temporaryDirectory.appending(path: "astrid-new-\(UUID().uuidString)")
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
        let seeded = try seedDownload(controller: first, root: oldRoot)
        let unknownFile = oldRoot.appendingPathComponent("keep-me.txt")
        try media.write(to: unknownFile)
        first.downloadsDirectoryPicker = { newRoot }

        let choice = try await first.handleDownloadsChooseDirectory(nil)
        #expect(!choice.cancelled)
        #expect(choice.path == newRoot.path)
        #expect(choice.existingDownloadCount == 1)
        #expect(choice.existingBytes == Int64(media.count))

        let state = try await first.handleDownloadsSetDirectory(["migrate": .bool(true)])
        #expect(state.downloadDirectory == newRoot.path)
        #expect(state.migration?.state == "completed")
        #expect(state.migration?.progress == 1)
        #expect(first.downloadsManager?.store.root.path == newRoot.path)
        #expect(first.downloadsManager?.records.first?.isPlayable == true)
        let movedMedia = try #require(first.downloadsManager?.localMediaURL(downloadID: "dl-1"))
        #expect(movedMedia.path.hasPrefix(newRoot.path))
        #expect(FileManager.default.fileExists(atPath: movedMedia.path))
        #expect(!FileManager.default.fileExists(atPath: seeded.mediaURL.path))
        #expect(FileManager.default.fileExists(atPath: unknownFile.path))
        let preferences = try context.fetch(FetchDescriptor<DownloadStoragePreference>())
        #expect(preferences.first?.directoryPath == newRoot.path)
        #expect(preferences.first?.bookmark != nil)

        // A fresh controller with no injected store resolves the saved folder
        // and sees the migrated download as playable.
        let restarted = controller(context: ModelContext(modelContainer), store: nil)
        let restartedManager = try #require(restarted.makeDownloadsManagerIfNeeded())
        #expect(restartedManager.store.root.path == newRoot.path)
        #expect(restartedManager.records.first?.isPlayable == true)
        restarted.retireDownloadsModel()
        first.retireDownloadsModel()
    }

    @Test
    func migrationConflictKeepsTheOldDownloadsAndLocation() async throws {
        let oldRoot = FileManager.default.temporaryDirectory.appending(path: "astrid-old-\(UUID().uuidString)")
        let newRoot = FileManager.default.temporaryDirectory.appending(path: "astrid-new-\(UUID().uuidString)")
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
        let seeded = try seedDownload(controller: first, root: oldRoot)
        let oldStore = OfflineDownloadStore(root: oldRoot)
        let conflicting = newRoot.appendingPathComponent(
            oldStore.directory(serverURL: base.absoluteString, profileID: "p1", downloadID: "dl-1")
                .pathComponents.suffix(2).joined(separator: "/"), isDirectory: true)
        try FileManager.default.createDirectory(at: conflicting, withIntermediateDirectories: true)
        try Data("different".utf8).write(to: conflicting.appendingPathComponent("other.txt"))
        first.downloadsDirectoryPicker = { newRoot }
        _ = try await first.handleDownloadsChooseDirectory(nil)

        await #expect(throws: WebBridgeError.self) {
            _ = try await first.handleDownloadsSetDirectory(["migrate": .bool(true)])
        }
        #expect(first.downloadsManager?.store.root.path == oldRoot.path)
        #expect(first.downloadsManager?.records.first?.isPlayable == true)
        #expect(FileManager.default.fileExists(atPath: seeded.mediaURL.path))
        #expect(try context.fetch(FetchDescriptor<DownloadStoragePreference>()).isEmpty)
        let migration = first.downloadsLibraryState(try #require(first.downloadsManager)).migration
        #expect(migration?.state == "failed")
        #expect(migration?.error?.isEmpty == false)
        #expect(try context.fetch(FetchDescriptor<OfflineDownloadRecord>()).count == 1)
        first.retireDownloadsModel()
    }

    @Test
    func cancellingTheFolderPickerLeavesEverythingUntouched() async throws {
        let oldRoot = FileManager.default.temporaryDirectory.appending(path: "astrid-old-\(UUID().uuidString)")
        let newRoot = FileManager.default.temporaryDirectory.appending(path: "astrid-new-\(UUID().uuidString)")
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
        _ = try seedDownload(controller: first, root: oldRoot)
        first.downloadsDirectoryPicker = { newRoot }
        _ = try await first.handleDownloadsChooseDirectory(nil)
        let state = try await first.handleDownloadsCancelDirectoryChoice(nil)
        #expect(state.downloadDirectory == oldRoot.path)
        #expect(first.pendingDownloadDirectory == nil)
        #expect(try context.fetch(FetchDescriptor<DownloadStoragePreference>()).isEmpty)
        #expect(first.downloadsManager?.records.first?.isPlayable == true)
        first.retireDownloadsModel()
    }
}
