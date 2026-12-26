import Foundation
import SwiftData
import Testing

@testable import Astrid

private struct IsolationCapabilityReader: DownloadCapabilityReading, Sendable {
    let capability: DownloadCapability
    func downloadCapability(_ scope: ProfileScope) async throws -> DownloadCapability { capability }
}

private struct IsolationHomeReading: HomeReading {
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
struct PersistenceIsolationTests {
    private let base = URL(string: "http://a.test:8090")!

    private func container() throws -> ModelContainer {
        try ModelContainer(
            for: SavedServer.self, OfflineDownloadRecord.self, OfflineProgressRecord.self,
            DownloadSubscriptionRecord.self, DownloadQueuePriorityRecord.self,
            DownloadReplacementRecord.self, DownloadWaitRecord.self, DownloadStoragePreference.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true))
    }

    private func controller(
        context: ModelContext, root: URL
    ) -> WebSessionController {
        let controller = WebSessionController(modelContext: context, openExternal: { _ in })
        controller.downloadsCapabilityReader = IsolationCapabilityReader(
            capability: managerCapability())
        controller.downloadsService = ScriptedDownloadService()
        controller.downloadsFileTransfer = ScriptedFileTransfer()
        controller.downloadsStore = OfflineDownloadStore(root: root)
        controller.homeModel = HomeModel(
            client: IsolationHomeReading(), baseURL: base,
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

    @Test
    func downloadManagerContextIsolationPreventsCrossOwnerRollback() async throws {
        let root = FileManager.default.temporaryDirectory
            .appending(path: "astrid-isolation-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let modelContainer = try container()
        let context = ModelContext(modelContainer)
        let controller = controller(
            context: context, root: root)
        defer { controller.retireDownloadsModel() }
        let manager = try #require(controller.makeDownloadsManagerIfNeeded())
        #expect(manager.modelContext !== context)
        #expect(context.autosaveEnabled == false)
        #expect(manager.modelContext.autosaveEnabled == false)

        let addressURL = try #require(URL(string: "https://pending.test"))
        let address = try #require(ServerAddress(addressURL))
        context.insert(SavedServer(
            verified: VerifiedServer(address: address, needsSetup: false, serverID: "pending")))
        #expect(context.hasChanges)
        #expect(try manager.modelContext.fetch(FetchDescriptor<SavedServer>()).isEmpty)

        manager.saveHandler = { _ in throw NSError(domain: "test", code: 1) }
        manager.queueProgress(
            mediaItemID: "movie:heat", positionSeconds: 30, durationSeconds: 120,
            immediate: true)
        await waitForDownload { manager.progressTask == nil }
        #expect(manager.lastError != nil)
        #expect(context.hasChanges)

        try context.save()
        #expect(try manager.modelContext.fetch(FetchDescriptor<SavedServer>()).count == 1)
        #expect(try manager.modelContext.fetch(FetchDescriptor<OfflineProgressRecord>()).isEmpty)

        manager.saveHandler = { try $0.save() }
        manager.queueProgress(
            mediaItemID: "movie:heat", positionSeconds: 31, durationSeconds: 120,
            immediate: true)
        await waitForDownload {
            manager.progressTask == nil && manager.pendingProgressCount == 0
        }
        let progress = try context.fetch(FetchDescriptor<OfflineProgressRecord>())
        #expect(progress.count == 1)
        #expect(progress.first?.positionMs == 31_000)
    }
}
