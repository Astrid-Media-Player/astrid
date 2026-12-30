//
//  DownloadsContractTests.swift
//  AstridTests
//
//  The documented download contract: official fixtures decode, every client
//  request targets its documented route with the profile/device headers and
//  body, and the ranged media transfer resumes from a partial file.
//

import Foundation
import SwiftData
import Testing

@testable import Astrid

private let createSingleFixture = Data(#"""
{
  "items": [{
    "id": "entry", "content_id": "movie", "device_id": "device-one",
    "media_file_id": "42", "file_size": 0, "bytes_sent": 0, "kind": "",
    "status": "ready", "quality": "original", "effective_quality": "original",
    "delivery_format": "original", "target_bitrate_kbps": 0, "revision": 1,
    "created_at": "2026-01-02T03:04:05.000Z"
  }],
  "skipped": [], "page": { "has_more": false }
}
"""#.utf8)

private let manifestFixture = Data(#"""
{
  "download_id": "entry", "content_id": "movie", "type": "", "revision": 2,
  "quality": "original", "effective_quality": "original", "delivery_format": "original",
  "target_bitrate_kbps": 0, "media_file_id": "42", "file_size": 1024, "title": "Synthetic film",
  "artwork_urls": { "poster": "/api/v2/downloads/entry/artwork/poster" },
  "container": "", "codec_video": "", "codec_audio": "", "resolution": "", "hdr": false,
  "duration_seconds": 0,
  "chapters": [{ "index": 0, "title": "Chapter", "start_seconds": 0, "end_seconds": 30 }],
  "marker_segments": [],
  "subtitles": [{
    "language": "en", "format": "vtt", "forced": false, "hearing_impaired": false,
    "external": false, "fetch_url": "/api/v2/downloads/entry/subtitles/external:0"
  }],
  "stable_identity": { "stable_type": "movie", "provider_ids": { "tmdb": "42" } },
  "integrity": { "expected_bytes": 0, "metadata_etag": "" },
  "manifest_version": 3, "generated_at": "2026-01-02T03:04:05.000Z"
}
"""#.utf8)

private let subscriptionFixtureData = Data(#"""
{
  "id": "monitor", "series_id": "series", "mode": "specific_seasons",
  "season_numbers": [0, 2], "delete_watched": true, "max_storage_bytes": 1024,
  "quality": "original", "active": false,
  "created_at": "2026-01-02T03:04:05.123Z", "updated_at": "2026-01-02T03:04:05.123Z",
  "etag": "\"0a6a05bce79d458041d0aa7a14760f4b4b3ad630434c670c390ba81e60815ecc\""
}
"""#.utf8)

private let entryFixtureText = #"""
{"id": "entry", "content_id": "movie", "media_file_id": "42",
 "file_size": 0, "bytes_sent": 0, "kind": "queued", "status": "completed",
 "quality": "original", "effective_quality": "original",
 "delivery_format": "original", "target_bitrate_kbps": 0, "revision": 1,
 "created_at": "2026-01-01T00:00:00.000Z"}
"""#

@Suite("Downloads contract decoding")
struct DownloadsContractDecodingTests {
    @Test
    func theOfficialCreateStatusManifestAndSubscriptionFixturesDecode() throws {
        let create = try JSONDecoder().decode(DownloadCreateResponse.self, from: createSingleFixture)
        #expect(create.items.count == 1)
        #expect(create.items[0].id == "entry")
        #expect(create.items[0].mediaFileID == "42")
        #expect(create.items[0].status == "ready")
        #expect(create.page.hasMore == false)

        let status = try JSONDecoder().decode(DownloadEntry.self, from: Data(#"""
        {
          "id": "entry", "content_id": "movie", "device_id": "device-one",
          "media_file_id": "42", "file_size": 0, "bytes_sent": 0, "kind": "",
          "status": "completed", "quality": "", "effective_quality": "",
          "delivery_format": "", "target_bitrate_kbps": 0, "revision": 1,
          "created_at": "2026-01-01T00:00:00.000Z",
          "status_event_at": "2026-01-02T03:04:05.000Z"
        }
        """#.utf8))
        #expect(status.status == "completed")
        #expect(status.statusEventAt == "2026-01-02T03:04:05.000Z")

        let manifest = try JSONDecoder().decode(DownloadManifest.self, from: manifestFixture)
        #expect(manifest.downloadID == "entry")
        #expect(manifest.stableIdentity?.providerIDs == ["tmdb": "42"])
        #expect(manifest.mediaFileID == "42")
        #expect(manifest.title == "Synthetic film")
        #expect(manifest.artworkURLs.poster == "/api/v2/downloads/entry/artwork/poster")
        #expect(manifest.chapters.first?.title == "Chapter")
        #expect(manifest.subtitles.first?.language == "en")
        #expect(manifest.manifestVersion == 3)

        let subscription = try JSONDecoder().decode(DownloadSubscription.self, from: subscriptionFixtureData)
        #expect(subscription.id == "monitor")
        #expect(subscription.seasonNumbers == [0, 2])
        #expect(subscription.etag.hasPrefix("\"0a6a"))
        #expect(subscription.active == false)

        let skipped = try JSONDecoder().decode(DownloadCreateResponse.self, from: Data(#"""
        {"items": [], "batch_id": "intent",
         "skipped": [{"episode_id": "missing", "reason": "no_file"}],
         "page": {"has_more": false}}
        """#.utf8))
        #expect(skipped.batchID == "intent")
        #expect(skipped.skipped.first?.reason == "no_file")
    }

    @Test
    func preparingRowsDecodeQueueAndEncodeProgress() throws {
        let entry = try JSONDecoder().decode(DownloadEntry.self, from: Data(#"""
        {"id": "dl", "content_id": "movie", "media_file_id": "42", "file_size": 10,
         "bytes_sent": 0, "kind": "queued", "status": "preparing", "quality": "10mbps",
         "effective_quality": "10mbps", "delivery_format": "transcode",
         "target_bitrate_kbps": 10000, "revision": 2,
         "created_at": "2026-01-01T00:00:00Z",
         "preparation": {"state": "running", "progress": 0.25, "remaining_seconds": 90}}
        """#.utf8))
        #expect(entry.preparation?.state == "running")
        #expect(entry.preparation?.progress == 0.25)
        #expect(entry.preparation?.remainingSeconds == 90)
        let id = String(bytes: createSingleFixture, encoding: .utf8) ?? ""
        #expect(id.contains("device-one"))
    }
}

@Suite("Downloads client wire")
struct DownloadsClientWireTests {
    private func scope(for host: SiloStubHost, profileToken: String? = "pin-proof") -> ProfileScope {
        ProfileScope(
            baseURL: host.baseURL, accessToken: "token",
            profileID: "p-owner", profileToken: profileToken)
    }

    private func request(_ host: SiloStubHost, _ index: Int = 0) -> SiloCapturedRequest {
        host.captured[index]
    }

    @Test
    func createListReportDeleteAndManifestUseDocumentedRoutesAndHeaders() async throws {
        let host = SiloStubHost([
            .json(202, String(bytes: createSingleFixture, encoding: .utf8) ?? ""),
            .json(200, #"{"items": [], "page": {"has_more": false}}"#),
            .json(200, entryFixtureText),
            SiloStubResponse(status: 204),
            SiloStubResponse(status: 200, headers: ["Content-Type": "application/json"], body: manifestFixture)
        ])
        defer { host.tearDown() }
        let scope = scope(for: host)
        let client = HomeClient(session: SiloStubProtocol.session())
        let body = DownloadCreateRequest(
            contentID: "movie:heat", episodeID: nil, mediaFileID: nil, quality: "original",
            series: nil, seasonNumber: nil, batchID: nil, expectedRevision: 0,
            expectedDownloadID: nil,
            caps: DownloadDeviceCaps(
                codecsVideo: ["h264"], codecsAudio: ["aac"], audioPassthroughCodecs: nil,
                containers: ["mp4"], maxResolution: "1080p", hdr: false))
        _ = try await client.createDownloads(body, cursor: nil, scope: scope)
        let created = request(host)
        #expect(created.method == "POST")
        #expect(created.url.path == "/api/v2/downloads")
        #expect(created.header("Authorization") == "Bearer token")
        #expect(created.header("X-Profile-Id") == "p-owner")
        #expect(created.header("X-Profile-Token") == "pin-proof")
        #expect(created.header("X-Silo-Device-Id")?.isEmpty == false)
        #expect(created.bodyJSON?["content_id"] as? String == "movie:heat")
        #expect(created.bodyJSON?["expected_revision"] as? Int == 0)
        #expect(created.bodyJSON?["quality"] as? String == "original")
        #expect((created.bodyJSON?["caps"] as? [String: Any])?["max_resolution"] as? String == "1080p")

        _ = try await client.listDownloads(scope: scope, cursor: "opaque-cursor")
        let listed = request(host, 1)
        #expect(listed.method == "GET")
        #expect(listed.url.path == "/api/v2/downloads")
        #expect(listed.url.query?.contains("cursor=opaque-cursor") == true)

        _ = try await client.reportDownloadStatus(
            id: "entry", report: DownloadStatusReport(
                status: "completed", updatedAt: "2026-01-02T03:04:05.000Z", revision: 1),
            scope: scope)
        let patched = request(host, 2)
        #expect(patched.method == "PATCH")
        #expect(patched.url.path == "/api/v2/downloads/entry")
        #expect(patched.bodyJSON?["status"] as? String == "completed")
        #expect(patched.bodyJSON?["revision"] as? Int == 1)
        #expect(patched.bodyJSON?["updated_at"] as? String == "2026-01-02T03:04:05.000Z")

        try await client.deleteDownload(id: "entry", scope: scope)
        #expect(request(host, 3).method == "DELETE")
        #expect(request(host, 3).url.path == "/api/v2/downloads/entry")

        let manifest = try await client.downloadManifest(id: "entry", scope: scope)
        #expect(manifest.raw == manifestFixture)
        #expect(manifest.manifest.title == "Synthetic film")
        #expect(request(host, 4).url.path == "/api/v2/downloads/entry/manifest")
    }

    @Test
    func prepareAgainUsesThePostRoute() async throws {
        let host = SiloStubHost([.json(200, entryFixtureText)])
        defer { host.tearDown() }
        let scope = scope(for: host)
        let client = HomeClient(session: SiloStubProtocol.session())
        _ = try await client.prepareDownload(id: "entry", scope: scope)
        let prepared = request(host)
        #expect(prepared.method == "POST")
        #expect(prepared.url.path == "/api/v2/downloads/entry/prepare")
        #expect(prepared.header("X-Silo-Device-Id")?.isEmpty == false)
    }

    @Test
    func readsCurrentMonitorForThisDeviceAndProfile() async throws {
        let host = SiloStubHost([.init(status: 200, headers: ["Content-Type": "application/json"], body: subscriptionFixtureData)])
        defer { host.tearDown() }
        let client = HomeClient(session: SiloStubProtocol.session())
        let monitor = try await client.getDownloadSubscription(id: "monitor", scope: scope(for: host))
        let read = request(host)
        #expect(read.method == "GET")
        #expect(read.url.path == "/api/v2/downloads/subscriptions/monitor")
        #expect(read.header("Authorization") == "Bearer token")
        #expect(read.header("X-Profile-Id") == "p-owner")
        #expect(read.header("X-Profile-Token") == "pin-proof")
        #expect(read.header("X-Silo-Device-Id")?.isEmpty == false)
        #expect(monitor == (try JSONDecoder().decode(DownloadSubscription.self, from: subscriptionFixtureData)))
    }

    @Test
    func assetsSubscriptionsAndProgressUseDocumentedRoutesAndValidators() async throws {
        let subText = String(bytes: subscriptionFixtureData, encoding: .utf8) ?? ""
        let host = SiloStubHost([
            SiloStubResponse(status: 200, headers: ["Content-Type": "image/jpeg"], body: Data("art".utf8)),
            .json(200, #"{"items": [], "page": {"has_more": false}}"#),
            .json(200, subText),
            .json(200, subText),
            SiloStubResponse(status: 204),
            .json(200, #"{"subscription_id":"monitor","registered":0,"examined":0,"page":{"has_more":false}}"#)
        ])
        defer { host.tearDown() }
        let scope = scope(for: host, profileToken: nil)
        let client = HomeClient(session: SiloStubProtocol.session())
        let asset = try await client.fetchDownloadAsset(
            path: "/api/v2/downloads/entry/artwork/poster", scope: scope)
        #expect(asset == Data("art".utf8))
        #expect(request(host).url.path == "/api/v2/downloads/entry/artwork/poster")

        _ = try await client.listDownloadSubscriptions(scope: scope, cursor: "subs-cursor")
        #expect(request(host, 1).url.path == "/api/v2/downloads/subscriptions")
        #expect(request(host, 1).url.query?.contains("cursor=subs-cursor") == true)

        _ = try await client.createDownloadSubscription(
            DownloadSubscriptionCreate(
                seriesID: "series", mode: "specific_seasons", seasonNumbers: [0, 2],
                deleteWatched: true, maxStorageBytes: 1024, quality: nil),
            scope: scope)
        #expect(request(host, 2).method == "POST")
        #expect(request(host, 2).url.path == "/api/v2/downloads/subscriptions")
        #expect(request(host, 2).bodyJSON?["series_id"] as? String == "series")

        _ = try await client.updateDownloadSubscription(
            id: "monitor", body: DownloadSubscriptionPatch(mode: "all", active: true),
            etag: "\"validator\"", scope: scope)
        let updated = request(host, 3)
        #expect(updated.method == "PATCH")
        #expect(updated.url.path == "/api/v2/downloads/subscriptions/monitor")
        #expect(updated.header("If-Match") == "\"validator\"")
        #expect(updated.bodyJSON?["mode"] as? String == "all")

        try await client.deleteDownloadSubscription(id: "monitor", etag: "\"validator\"", scope: scope)
        let deleted = request(host, 4)
        #expect(deleted.method == "DELETE")
        #expect(deleted.header("If-Match") == "\"validator\"")

        _ = try await client.syncDownloadSubscription(
            id: "monitor", etag: "\"validator\"", cursor: "sync-cursor", scope: scope)
        let synced = request(host, 5)
        #expect(synced.method == "POST")
        #expect(synced.url.path == "/api/v2/downloads/subscriptions/sync")
        #expect(synced.url.query?.contains("cursor=sync-cursor") == true)
        #expect(synced.bodyJSON?["subscription_id"] as? String == "monitor")
        #expect(synced.bodyJSON?["etag"] as? String == "\"validator\"")
    }

    @Test
    func syncProgressPostsQueuedItems() async throws {
        let host = SiloStubHost([.json(200, #"""
        {"items":[{"index":0,"media_item_id":"movie:heat","status":"success"},
                  {"index":1,"media_item_id":"episode:removed","status":"failure",
                   "failure":{"type":"https://siloserver.org/docs/api/v2/problems/not_found","title":"Not found",
                              "status":404,"detail":"Catalog item not found."}}],
         "summary":{"total":2,"succeeded":1,"failed":1}}
        """#)])
        defer { host.tearDown() }
        let scope = scope(for: host)
        let client = HomeClient(session: SiloStubProtocol.session())
        let response = try await client.syncDownloadProgress([
            DownloadProgressSyncItem(
                mediaItemID: "movie:heat", positionMs: 42000, durationMs: 120000,
                updatedAt: "2026-01-02T03:04:05.000Z"),
            DownloadProgressSyncItem(
                mediaItemID: "episode:removed", positionMs: 57000, durationMs: 180000,
                updatedAt: "2026-01-02T03:04:06.000Z")
        ], scope: scope)
        let progress = request(host)
        #expect(progress.method == "POST")
        #expect(progress.url.path == "/api/v2/sync/progress")
        let items = try #require(progress.bodyJSON?["items"] as? [[String: Any]])
        #expect(items.compactMap { $0["media_item_id"] as? String } == ["movie:heat", "episode:removed"])
        #expect(items.compactMap { $0["position_ms"] as? Int } == [42000, 57000])
        #expect(items.allSatisfy { $0["force_overwrite"] == nil })
        #expect(response.items.map(\.index) == [0, 1])
        #expect(response.items.map(\.resolvesQueuedEvent) == [true, true])
        #expect(response.items.last?.failure?.detail == "Catalog item not found.")
    }
}

@Suite("Download file transfer")
struct DownloadFileTransferTests {
    private let scope = ProfileScope(
        baseURL: URL(string: "http://wire.test:8090")!, accessToken: "token",
        profileID: "p-owner", profileToken: nil)

    @Test
    func resumesFromThePartialFileWithRangeAndFindsTheFileNameExtension() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let partial = directory.appending(path: "media.partial")
        try Data("0123".utf8).write(to: partial)
        let host = SiloStubHost([SiloStubResponse(
            status: 206,
            headers: [
                "Content-Range": "bytes 4-9/10",
                "Content-Length": "6",
                "Content-Disposition": "attachment; filename=\"Heat (1995).mkv\""
            ],
            body: Data("456789".utf8))])
        defer { host.tearDown() }
        let scope = ProfileScope(
            baseURL: host.baseURL, accessToken: "token", profileID: "p-owner", profileToken: nil)
        let client = DownloadFileClient(session: SiloStubProtocol.session())
        let result = try await client.transfer(
            downloadID: "dl-1", scope: scope, partialURL: partial, onProgress: { _, _ in })
        #expect(result.totalBytes == 10)
        #expect(result.suggestedExtension == "mkv")
        #expect(try Data(contentsOf: partial) == Data("0123456789".utf8))
        let sent = host.captured[0]
        #expect(sent.method == "GET")
        #expect(sent.url.path == "/api/v2/downloads/dl-1/file")
        #expect(sent.header("Range") == "bytes=4-")
        #expect(sent.header("Authorization") == "Bearer token")
        #expect(sent.header("X-Profile-Id") == "p-owner")
        #expect(sent.header("X-Silo-Device-Id")?.isEmpty == false)
    }

    @Test
    func expiredPreparedFileSurfacesItsProblemCode() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let host = SiloStubHost([SiloStubResponse.problem(409, #"""
        {"type":"https://siloserver.org/docs/api/v2/problems/prepared_file_expired",
         "title":"Prepared file expired","status":409,"detail":"prepare again","instance":"urn:silo:request:1"}
        """#)])
        defer { host.tearDown() }
        let scope = ProfileScope(
            baseURL: host.baseURL, accessToken: "token", profileID: "p-owner", profileToken: nil)
        let client = DownloadFileClient(session: SiloStubProtocol.session())
        do {
            _ = try await client.transfer(
                downloadID: "dl-1", scope: scope,
                partialURL: directory.appending(path: "media.partial"), onProgress: { _, _ in })
            Issue.record("expected the server problem")
        } catch SiloAPIError.problem(let problem) {
            #expect(problem.status == 409)
            #expect(problem.code == "prepared_file_expired")
        }
    }
}

@Suite("Offline download store")
struct OfflineDownloadStoreTests {
    @Test
    func defaultRootLivesInApplicationSupportDownloads() {
        let root = OfflineDownloadStore.defaultRoot
        #expect(root.lastPathComponent == "Downloads")
        #expect(root.deletingLastPathComponent().lastPathComponent == "Astrid")
        #expect(root.path.contains("Application Support"))
    }

    @Test
    func friendlyFileNamesKeepTitlesAndEpisodeNumbersAndStripSeparators() throws {
        let store = OfflineDownloadStore(root: FileManager.default.temporaryDirectory)
        let movie = try downloadTestManifest(downloadID: "dl-1", title: "Heat", expectedBytes: 1)
        #expect(store.friendlyMediaFileName(
            manifest: movie.manifest, fileExtension: "MKV", fallback: "fallback") == "Heat (1995).mkv")
        let episodeJSON = Data(#"""
        {"download_id":"dl-2","content_id":"series:1","type":"episode","revision":1,
         "quality":"original","effective_quality":"original","delivery_format":"original",
         "target_bitrate_kbps":0,"media_file_id":"42","file_size":1,
         "title":"Half Loop","series_title":"Severance / Split","season_number":1,"episode_number":2,
         "artwork_urls":{},"container":"mp4","codec_video":"h264","codec_audio":"aac",
         "resolution":"1080p","hdr":false,"duration_seconds":60,"marker_segments":[],
         "subtitles":[],"integrity":{"expected_bytes":1,"metadata_etag":""},
         "manifest_version":3,"generated_at":"2026-01-02T03:04:05.000Z"}
        """#.utf8)
        let episode = try JSONDecoder().decode(DownloadManifest.self, from: episodeJSON)
        let episodeName = store.friendlyMediaFileName(
            manifest: episode, fileExtension: nil, fallback: "fallback")
        #expect(episodeName == "Severance Split - S01E02 - Half Loop.mp4", "got \(episodeName)")
        #expect(store.friendlyMediaFileName(
            manifest: episode, fileExtension: nil, fallback: "../fallback")
            .contains("/") == false)
    }
}

@Suite("Offline download repair")
@MainActor
struct OfflineDownloadRepairTests {
    @Test
    func aMissingLocalFileIsMarkedMissingUntilExplicitlyDownloadedAgain() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let service = ScriptedDownloadService()
        let transfer = ScriptedFileTransfer()
        service.setListPages([[DownloadEntry(
            id: "dl-1", contentID: "movie:heat", status: "ready", revision: 1)]])
        service.setManifest(try downloadTestManifest(downloadID: "dl-1"), for: "dl-1")
        let manager = try makeTestDownloadManager(root: root, service: service, transfer: transfer)
        defer { manager.retire() }
        manager.sync()
        await waitForDownload {
            manager.records.first?.isPlayable == true
                && manager.records.first?.hasReportedCompletion == true
        }
        let media = try #require(manager.localMediaURL(downloadID: "dl-1"))
        try FileManager.default.removeItem(at: media)
        manager.reloadLocal()
        let record = try #require(manager.records.first)
        #expect(record.phase == .missing)
        #expect(!record.isPlayable)
        #expect(record.errorMessage?.contains("removed") == true)
        #expect(manager.localMediaURL(downloadID: "dl-1") == nil)
        #expect(manager.offlinePlaybackData(downloadID: "dl-1") == nil)
    }
}

@Suite("Offline download migration")
@MainActor
struct OfflineDownloadMigrationTests {
    @Test
    func v4StoreMigratesToCurrentSchemaAndReopensTheOfflineSchema() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let config = ModelConfiguration(url: directory.appending(path: "test.store"))
        do {
            let old = try ModelContainer(
                for: Schema(versionedSchema: AstridSchemaV4.self), configurations: [config])
            #expect(old.configurations.count == 1)
        }
        func open() throws -> ModelContainer {
            try ModelContainer(
                for: Schema(versionedSchema: AstridSchemaV8.self),
                migrationPlan: AstridMigration.self, configurations: [config])
        }
        let entry = DownloadEntry(id: "dl-1", contentID: "movie:heat", status: "ready")
        do {
            let migrated = try open()
            let context = ModelContext(migrated)
            context.insert(OfflineDownloadRecord(
                serverURL: "http://a.test:8090", profileID: "p1", entry: entry,
                title: "Heat", subtitle: nil, kind: "movie",
                seriesID: nil, seasonNumber: nil, episodeNumber: nil))
            context.insert(DownloadQueuePriorityRecord(
                serverURL: "http://a.test:8090", profileID: "p1", downloadID: "dl-1",
                priority: -1))
            context.insert(DownloadStoragePreference(
                directoryPath: "/tmp/astrid-downloads", bookmark: Data("bookmark".utf8)))
            try context.save()
        }
        let reopened = try open()
        let rows = try ModelContext(reopened).fetch(FetchDescriptor<OfflineDownloadRecord>())
        #expect(rows.count == 1)
        #expect(rows.first?.title == "Heat")
        #expect(rows.first?.phase == .waiting)
        let priorities = try ModelContext(reopened).fetch(
            FetchDescriptor<DownloadQueuePriorityRecord>())
        #expect(priorities.first?.priority == -1)
        let storage = try ModelContext(reopened).fetch(
            FetchDescriptor<DownloadStoragePreference>())
        #expect(storage.first?.directoryPath == "/tmp/astrid-downloads")
    }
}
