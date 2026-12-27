import Foundation
import SwiftData
import Testing

@testable import Astrid

/// Correcting a saved server's address keeps what this Mac stored for it.
@MainActor
struct ServerAddressEditTests {
    private let old = "http://10.0.0.5:8090"
    private let new = "http://10.0.0.6:8090"
    private let context: ModelContext
    private let defaults: UserDefaults
    private let suite = "astrid-address-\(UUID().uuidString)"

    init() throws {
        let memory = ModelConfiguration(schema: AstridPersistence.schema, isStoredInMemoryOnly: true)
        let startup = AstridPersistence.open(configurations: [memory], storeURL: nil)
        context = AstridPersistence.makeContext(for: try #require(startup.container))
        defaults = try #require(UserDefaults(suiteName: suite))
    }

    @discardableResult
    private func addServer(_ address: String, id: String?) throws -> SavedServer {
        let url = try #require(URL(string: address))
        let server = SavedServer(verified: VerifiedServer(
            address: try #require(ServerAddress(url)), needsSetup: false, serverID: id))
        context.insert(server)
        try context.save()
        return server
    }

    private func edit(
        identity: String = "home", retire: @escaping (String) -> Void = { _ in },
        save: @escaping (ModelContext) throws -> Void = { try $0.save() }
    ) async -> ServerConnectionModel {
        let model = ServerConnectionModel(
            connector: ServerConnector(probe: StubSiloProbe(identity: identity)), retireAddress: retire)
        model.input.address = new
        model.editedAddress = old
        model.addressHistory = ServerAddressHistory(defaults: defaults)
        model.saveHandler = save
        model.connect(modelContext: context)
        await model.waitForResult()
        return model
    }

    private func addRows(server: String) throws {
        context.insert(OfflineDownloadRecord(
            serverURL: server, profileID: "p1",
            entry: DownloadEntry(id: "dl-1", contentID: "movie:heat", status: "ready"),
            title: "Heat", subtitle: nil, kind: "movie",
            seriesID: nil, seasonNumber: nil, episodeNumber: nil, phase: .ready))
        context.insert(OfflineProgressRecord(
            serverURL: server, profileID: "p1", mediaItemID: "movie:heat",
            positionMs: 42_000, durationMs: 120_000, updatedAt: "2026-01-02T03:04:05.000Z"))
        context.insert(SubtitleDelay(server: server, profile: "p1", item: "movie:heat", seconds: 1.5))
        context.insert(EpisodeAudio(
            server: server, profile: "p1", episode: "e1", file: 1, ordinal: 1, track: Data()))
        context.insert(DownloadQueuePriorityRecord(
            serverURL: server, profileID: "p1", downloadID: "dl-1", priority: 1))
        context.insert(DownloadWaitRecord(serverURL: server, profileID: "p1", key: "k", retryAt: .now))
        try context.save()
    }

    @Test
    func localDataFollowsTheServerAndTheSessionDoesNot() async throws {
        defer { defaults.removePersistentDomain(forName: suite) }
        let server = try addServer(old, id: "home")
        let other = try addServer("https://other.test", id: "other")
        other.isLastUsed = true
        try addRows(server: old)
        var retired: [String] = []
        let model = await edit(retire: { retired.append($0) })

        #expect(model.connectedServer != nil)
        #expect(server.baseURL == new)
        #expect(server.addressKey == new)
        // Correcting a server does not switch to it.
        #expect(other.isLastUsed && !server.isLastUsed)
        #expect(retired == [old])
        #expect(try context.fetch(FetchDescriptor<OfflineDownloadRecord>()).map(\.serverURL) == [new])
        #expect(try context.fetch(FetchDescriptor<OfflineProgressRecord>()).map(\.serverURL) == [new])
        #expect(try context.fetch(FetchDescriptor<SubtitleDelay>()).map(\.server) == [new])
        #expect(try context.fetch(FetchDescriptor<EpisodeAudio>()).map(\.server) == [new])
        #expect(try context.fetch(FetchDescriptor<DownloadQueuePriorityRecord>()).map(\.serverURL) == [new])
        #expect(try context.fetch(FetchDescriptor<DownloadWaitRecord>()).map(\.serverURL) == [new])
        #expect(ServerAddressHistory(defaults: defaults).previousAddresses(of: new) == [old])
    }

    @Test
    func aDifferentServerAtTheNewAddressIsRefused() async throws {
        let server = try addServer(old, id: "home")
        try addRows(server: old)
        let model = await edit(identity: "someone-else")
        #expect(model.connectedServer == nil)
        #expect(model.errorMessage?.contains("same Silo server") == true)
        #expect(server.baseURL == old)
        #expect(try context.fetch(FetchDescriptor<OfflineDownloadRecord>()).map(\.serverURL) == [old])
    }

    @Test
    func anAddressHeldByAnotherSavedServerIsRefused() async throws {
        let server = try addServer(old, id: nil)
        try addServer(new, id: "home")
        let model = await edit()
        #expect(model.showsAddressConflict)
        #expect(server.baseURL == old)
    }

    @Test
    func aFailedSaveChangesNothing() async throws {
        defer { defaults.removePersistentDomain(forName: suite) }
        let server = try addServer(old, id: "home")
        try addRows(server: old)
        var retired: [String] = []
        let model = await edit(
            retire: { retired.append($0) }, save: { _ in throw CocoaError(.fileWriteOutOfSpace) })
        #expect(model.connectedServer == nil)
        #expect(retired.isEmpty)
        #expect(server.baseURL == old)
        #expect(try context.fetch(FetchDescriptor<OfflineDownloadRecord>()).map(\.serverURL) == [old])
    }

    @Test
    func theNewerOfflinePositionWinsWhenBothAddressesHaveOne() throws {
        for (server, position, queued) in [(new, 1_000, 10.0), (old, 9_000, 20)] {
            let row = OfflineProgressRecord(
                serverURL: server, profileID: "p1", mediaItemID: "m", positionMs: position,
                durationMs: 60_000, updatedAt: "")
            row.queuedAt = Date(timeIntervalSince1970: queued)
            row.overtakenPositionMs = position * 2
            row.overtakenDurationMs = 60_000
            row.overtakenUpdatedAt = server
            context.insert(row)
        }
        try context.save()
        try ServerAddressMove.carryLocalData(from: old, to: new, in: context)
        try context.save()
        let rows = try context.fetch(FetchDescriptor<OfflineProgressRecord>())
        let moved = try #require(rows.first { $0.serverURL == new })
        #expect(moved.positionMs == 9_000)
        #expect(moved.overtakenPositionMs == 18_000)
        #expect(moved.overtakenDurationMs == 60_000)
        #expect(moved.overtakenUpdatedAt == old)
    }

    @Test
    func earlierAddressesAreRememberedAcrossSeveralEdits() {
        defer { defaults.removePersistentDomain(forName: suite) }
        let history = ServerAddressHistory(defaults: defaults)
        history.record("a", replacedBy: "b")
        history.record("b", replacedBy: "c")
        #expect(history.previousAddresses(of: "c") == ["b", "a"])
        history.record("c", replacedBy: "a")
        #expect(history.previousAddresses(of: "a") == ["c", "b"])
    }

    /// The drive may be away during the edit, so files are found when the
    /// library loads rather than moved with the rows.
    @Test
    func downloadedFilesAreFoundUnderAnEarlierAddress() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = OfflineDownloadStore(root: root)
        let media = Data("0123456789ab".utf8)
        let source = store.mediaURL(serverURL: old, profileID: "p1", downloadID: "dl-1", fileName: "Heat.mp4")
        try FileManager.default.createDirectory(
            at: source.deletingLastPathComponent(), withIntermediateDirectories: true)
        try media.write(to: source)
        try addRows(server: new)
        let record = try #require(try context.fetch(FetchDescriptor<OfflineDownloadRecord>()).first)
        record.hasManifest = true
        record.mediaFileName = "Heat.mp4"
        try context.save()

        let manager = DownloadManager(
            serverURL: new, profileID: "p1", modelContext: context, scope: { nil }, capability: { nil },
            service: ScriptedDownloadService(), store: store, previousServerURLs: [old])
        defer { manager.retire() }
        #expect(manager.storedRecord("dl-1")?.isPlayable == true)
        #expect(try Data(contentsOf: try #require(manager.localMediaURL(downloadID: "dl-1"))) == media)
        #expect(!FileManager.default.fileExists(atPath: source.path))
    }
}
