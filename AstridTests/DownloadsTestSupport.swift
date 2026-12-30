//
//  DownloadsTestSupport.swift
//  AstridTests
//
//  Scripted server, transfer and fixture helpers for the managed download
//  tests: no network, no real user files, official contract shapes.
//

import Foundation
import SwiftData
import Testing

@testable import Astrid

nonisolated struct SubscriptionSyncCall: Equatable, Sendable {
    let id: String
    let etag: String
    let cursor: String?
}

nonisolated struct SubscriptionUpdateCall: Equatable, Sendable {
    let id: String
    let body: DownloadSubscriptionPatch
    let etag: String
}

@MainActor
func makeTestDownloadManager(
    root: URL,
    service: ScriptedDownloadService,
    transfer: any DownloadFileTransferring = ScriptedFileTransfer(),
    capability: DownloadCapability = managerCapability(),
    isReachable: @escaping @MainActor () -> Bool = { true },
    autoRetry: Bool = false,
    maxConcurrentTransfers: Int = 2,
    availableDiskBytesProvider: (@MainActor () -> Int64?)? = nil
) throws -> DownloadManager {
    let container = try ModelContainer(
        for: OfflineDownloadRecord.self, OfflineProgressRecord.self, DownloadSubscriptionRecord.self,
            DownloadQueuePriorityRecord.self, DownloadReplacementRecord.self, DownloadWaitRecord.self,
        configurations: ModelConfiguration(isStoredInMemoryOnly: true))
    let scope = ProfileScope(
        baseURL: URL(string: "http://a.test:8090")!, accessToken: "token",
        profileID: "p1", profileToken: nil)
    return DownloadManager(
        serverURL: scope.baseURL.absoluteString, profileID: "p1",
        modelContext: ModelContext(container),
        scope: { scope },
        capability: { isReachable() ? DownloadPolicy(capability: capability) : nil },
        service: service,
        fileTransfer: transfer,
        store: OfflineDownloadStore(root: root),
        sleep: { _ in try await Task.sleep(for: .milliseconds(5)) },
        autoRetry: autoRetry,
        maxConcurrentTransfers: maxConcurrentTransfers,
        availableDiskBytesProvider: availableDiskBytesProvider)
}

func downloadTestManifest(
    downloadID: String, contentID: String = "movie:heat", title: String = "Heat",
    revision: Int = 1, expectedBytes: Int64 = 0, subtitleURL: String? = nil,
    posterURL: String? = nil, movieProviderIDs: [String: String]? = nil,
    type: String = "movie", episodeID: String? = nil,
    seriesTitle: String? = nil, seasonNumber: Int? = nil, episodeNumber: Int? = nil
) throws -> DownloadManifestResponse {
    let subtitle = subtitleURL.map {
        #"{"language":"en","format":"vtt","forced":false,"hearing_impaired":false,"external":true,"fetch_url":"\#($0)"}"#
    } ?? ""
    let episode = episodeID.map { #","episode_id":"\#($0)""# } ?? ""
    var extra: [String] = []
    if let movieProviderIDs {
        let data = try JSONEncoder().encode(movieProviderIDs)
        let ids = try #require(String(bytes: data, encoding: .utf8))
        extra.append(#""stable_identity":{"stable_type":"movie","provider_ids":\#(ids)}"#)
    }
    if let seriesTitle { extra.append("\"series_title\":\"\(seriesTitle)\"") }
    if let seasonNumber { extra.append("\"season_number\":\(seasonNumber)") }
    if let episodeNumber { extra.append("\"episode_number\":\(episodeNumber)") }
    let extraJSON = extra.isEmpty ? "" : extra.joined(separator: ",") + ","
    let posterPath = posterURL ?? "/api/v2/downloads/\(downloadID)/artwork/poster"
    let poster = #""poster":"\#(posterPath)""#
    let text = """
    {"download_id":"\(downloadID)","content_id":"\(contentID)"\(episode),"type":"\(type)","revision":\(revision),
     "quality":"original","effective_quality":"original","delivery_format":"original","target_bitrate_kbps":0,
     "media_file_id":"42","file_size":12,"title":"\(title)","year":1995,\(extraJSON)
     "artwork_urls":{\(poster)},"container":"mp4","codec_video":"h264","codec_audio":"aac",
     "resolution":"1080p","hdr":false,"duration_seconds":60,"marker_segments":[],
     "subtitles":[\(subtitle)],
     "integrity":{"expected_bytes":\(expectedBytes),"metadata_etag":"etag"},
     "manifest_version":3,"generated_at":"2026-01-02T03:04:05.000Z"}
    """
    let data = Data(text.utf8)
    return DownloadManifestResponse(manifest: try JSONDecoder().decode(DownloadManifest.self, from: data), raw: data)
}

final class ScriptedDownloadService: DownloadService, @unchecked Sendable {
    var listPages: [[DownloadEntry]] = []
    var listSnapshot: [DownloadEntry]?
    var createPages: [DownloadCreateResponse] = []
    var manifestResponses: [String: DownloadManifestResponse] = [:]
    var assetBodies: [String: Data] = [:]
    var preparedEntries: [String: DownloadEntry] = [:]
    var listError: SiloAPIError?
    var listErrorsByRequest: [Int: SiloAPIError] = [:]
    /// Runs between the listing being read and its answer arriving.
    var duringList: (@MainActor () async -> Void)?
    var listPage: DownloadPageInfo?
    var createError: SiloAPIError?
    var createLimitAtRequest: Int?
    var prepareLimit: DownloadRateLimit?
    var deleteError: SiloAPIError?
    var manifestError: SiloAPIError?
    var assetError: SiloAPIError?
    var reportError: SiloAPIError?
    var progressResults: [String] = []
    var progressSync: (@Sendable ([DownloadProgressSyncItem], ProfileScope) async throws
        -> DownloadProgressSyncResponse)?
    var progressError: SiloAPIError?
    var createDelay: Duration?
    var subscriptionReads: [DownloadSubscription] = []
    var subscriptionMutationError: SiloAPIError?
    var subscriptionSyncError: SiloAPIError?
    var onSubscriptionSync: (@MainActor @Sendable () -> Void)?
    private(set) var subscriptionReadIDs: [String] = []
    var subscriptionPages: [[DownloadSubscription]] = []
    var subscriptionSyncResponses: [DownloadSubscriptionSyncResponse] = []
    var createdSubscription: DownloadSubscription?
    var updatedSubscription: DownloadSubscription?

    private(set) var listCursors: [String?] = []
    private(set) var createRequests: [(DownloadCreateRequest, String?)] = []
    private(set) var reported: [(String, DownloadStatusReport)] = []
    private(set) var deleted: [String] = []
    private(set) var manifestsRead: [String] = []
    private(set) var assetsFetched: [String] = []
    private(set) var prepared: [String] = []
    private(set) var progressBatches: [[DownloadProgressSyncItem]] = []
    private(set) var subscriptionListCursors: [String?] = []
    private(set) var subscriptionSyncCalls: [SubscriptionSyncCall] = []
    private(set) var subscriptionCreates: [DownloadSubscriptionCreate] = []
    private(set) var subscriptionUpdates: [SubscriptionUpdateCall] = []
    private(set) var subscriptionDeletes: [(String, String)] = []

    func setListPages(_ pages: [[DownloadEntry]]) { listPages = pages; listSnapshot = nil }
    func setListSnapshot(_ items: [DownloadEntry]) { listSnapshot = items }
    func setCreatePages(_ pages: [DownloadCreateResponse]) { createPages = pages }
    func setManifest(_ response: DownloadManifestResponse, for id: String) { manifestResponses[id] = response }
    func setAsset(_ data: Data, for path: String) { assetBodies[path] = data }
    func setPreparedEntry(_ entry: DownloadEntry, for id: String) { preparedEntries[id] = entry }
    func setListError(_ error: SiloAPIError?) { listError = error }
    func setCreateError(_ error: SiloAPIError?) { createError = error }
    func setDeleteError(_ error: SiloAPIError?) { deleteError = error }
    func setManifestError(_ error: SiloAPIError?) { manifestError = error }
    func setAssetError(_ error: SiloAPIError?) { assetError = error }
    func setReportError(_ error: SiloAPIError?) { reportError = error }
    func setProgressResults(_ results: [String]) { progressResults = results }
    func setSubscriptionPages(_ pages: [[DownloadSubscription]]) { subscriptionPages = pages }
    func setSubscriptionSyncResponses(_ responses: [DownloadSubscriptionSyncResponse]) { subscriptionSyncResponses = responses }
    func setCreatedSubscription(_ subscription: DownloadSubscription) { createdSubscription = subscription }
    func setUpdatedSubscription(_ subscription: DownloadSubscription) { updatedSubscription = subscription }

    func listDownloads(scope: ProfileScope, cursor: String?) async throws -> DownloadListResponse {
        listCursors.append(cursor)
        if let error = listErrorsByRequest[listCursors.count] ?? listError { throw error }
        if let listSnapshot {
            if let duringList {
                self.duringList = nil
                await duringList()
            }
            return DownloadListResponse(
                items: listSnapshot,
                page: listPage ?? DownloadPageInfo(hasMore: false, nextCursor: nil))
        }
        let items = listPages.isEmpty ? [] : listPages.removeFirst()
        let hasMore = !listPages.isEmpty
        return DownloadListResponse(
            items: items,
            page: DownloadPageInfo(hasMore: hasMore, nextCursor: hasMore ? "list-\(listCursors.count)" : nil))
    }

    func createDownloads(
        _ body: DownloadCreateRequest, cursor: String?, scope: ProfileScope
    ) async throws -> DownloadCreateResponse {
        createRequests.append((body, cursor))
        if let createDelay { try await Task.sleep(for: createDelay) }
        if createRequests.count == createLimitAtRequest { throw DownloadRateLimit(seconds: 3600) }
        if let createError { throw createError }
        guard !createPages.isEmpty else { return DownloadCreateResponse(items: []) }
        return createPages.removeFirst()
    }

    func reportDownloadStatus(
        id: String, report: DownloadStatusReport, scope: ProfileScope
    ) async throws -> DownloadEntry {
        reported.append((id, report))
        if let reportError { throw reportError }
        return DownloadEntry(
            id: id, contentID: "movie:heat", status: report.status,
            revision: report.revision)
    }

    func deleteDownload(id: String, scope: ProfileScope) async throws {
        deleted.append(id)
        if let deleteError { throw deleteError }
    }

    func downloadManifest(id: String, scope: ProfileScope) async throws -> DownloadManifestResponse {
        manifestsRead.append(id)
        if let manifestError { throw manifestError }
        guard let response = manifestResponses[id] else {
            throw SiloAPIError.problem(SiloProblem(
                type: "https://siloserver.org/docs/api/v2/problems/not_found",
                title: "Not found", status: 404, detail: "", instance: ""))
        }
        return response
    }

    func prepareDownload(id: String, scope: ProfileScope) async throws -> DownloadEntry {
        prepared.append(id)
        if let prepareLimit { throw prepareLimit }
        if let entry = preparedEntries[id] { return entry }
        throw SiloAPIError.problem(SiloProblem(
            type: "https://siloserver.org/docs/api/v2/problems/conflict",
            title: "Conflict", status: 409, detail: "", instance: ""))
    }

    func fetchDownloadAsset(path: String, scope: ProfileScope) async throws -> Data {
        assetsFetched.append(path)
        if let assetError { throw assetError }
        return assetBodies[path] ?? Data("asset".utf8)
    }

    func listDownloadSubscriptions(scope: ProfileScope, cursor: String?) async throws -> DownloadSubscriptionList {
        subscriptionListCursors.append(cursor)
        let items = subscriptionPages.isEmpty ? [] : subscriptionPages.removeFirst()
        let hasMore = !subscriptionPages.isEmpty
        return DownloadSubscriptionList(
            items: items,
            page: DownloadPageInfo(
                hasMore: hasMore, nextCursor: hasMore ? "subs-\(subscriptionListCursors.count)" : nil))
    }

    func getDownloadSubscription(id: String, scope: ProfileScope) async throws -> DownloadSubscription {
        subscriptionReadIDs.append(id)
        guard !subscriptionReads.isEmpty else { throw URLError(.badServerResponse) }
        return subscriptionReads.removeFirst()
    }

    func createDownloadSubscription(
        _ body: DownloadSubscriptionCreate, scope: ProfileScope
    ) async throws -> DownloadSubscription {
        subscriptionCreates.append(body)
        guard let createdSubscription else {
            throw SiloAPIError.problem(SiloProblem(
                type: "https://siloserver.org/docs/api/v2/problems/internal_error",
                title: "Error", status: 500, detail: "", instance: ""))
        }
        return createdSubscription
    }

    func updateDownloadSubscription(
        id: String, body: DownloadSubscriptionPatch, etag: String, scope: ProfileScope
    ) async throws -> DownloadSubscription {
        subscriptionUpdates.append(SubscriptionUpdateCall(id: id, body: body, etag: etag))
        if let subscriptionMutationError { throw subscriptionMutationError }
        guard let updatedSubscription else {
            throw SiloAPIError.problem(SiloProblem(
                type: "https://siloserver.org/docs/api/v2/problems/internal_error",
                title: "Error", status: 500, detail: "", instance: ""))
        }
        return updatedSubscription
    }

    func deleteDownloadSubscription(id: String, etag: String, scope: ProfileScope) async throws {
        subscriptionDeletes.append((id, etag))
        if let subscriptionMutationError { throw subscriptionMutationError }
    }

    func syncDownloadSubscription(
        id: String, etag: String, cursor: String?, scope: ProfileScope
    ) async throws -> DownloadSubscriptionSyncResponse {
        subscriptionSyncCalls.append(SubscriptionSyncCall(id: id, etag: etag, cursor: cursor))
        if let subscriptionSyncError { throw subscriptionSyncError }
        await onSubscriptionSync?()
        guard !subscriptionSyncResponses.isEmpty else {
            return DownloadSubscriptionSyncResponse(
                subscriptionID: id, registered: 0, examined: 0,
                page: DownloadPageInfo(hasMore: false, nextCursor: nil))
        }
        return subscriptionSyncResponses.removeFirst()
    }

    func syncDownloadProgress(
        _ items: [DownloadProgressSyncItem], scope: ProfileScope
    ) async throws -> DownloadProgressSyncResponse {
        progressBatches.append(items)
        if let progressError { throw progressError }
        if let progressSync {
            return try await progressSync(items, scope)
        }
        let statuses = progressResults.isEmpty ? Array(repeating: "success", count: items.count) : progressResults
        return DownloadProgressSyncResponse(items: items.enumerated().map { index, item in
            DownloadProgressSyncResult(
                index: index, mediaItemID: item.mediaItemID,
                status: statuses.indices.contains(index) ? statuses[index] : "success")
        })
    }
}

final class ScriptedFileTransfer: DownloadFileTransferring, @unchecked Sendable {
    var limits: [String: DownloadRateLimit] = [:]
    private var bodies: [String: Data] = [:]
    private var errors: [String: [SiloAPIError]] = [:]
    private var extensionName: String? = "mp4"
    private var callLog: [(String, Int64)] = []

    var calls: [(String, Int64)] {
        return callLog
    }

    func setBody(_ data: Data, for id: String) {
        bodies[id] = data
    }
    func setErrors(_ errors: [SiloAPIError], for id: String) {
        self.errors[id] = errors
    }
    func setExtension(_ value: String?) {
        extensionName = value
    }

    func transfer(
        downloadID: String, scope: ProfileScope, partialURL: URL,
        onProgress: @escaping @Sendable (Int64, Int64?) -> Void
    ) async throws -> DownloadFileResult {
        let manager = FileManager.default
        let existing = Int64((try? partialURL.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        callLog.append((downloadID, existing))
        if let refusal = limits.removeValue(forKey: downloadID) { throw refusal }
        var queued = errors[downloadID] ?? []
        let nextError = queued.isEmpty ? nil : queued.removeFirst()
        if !queued.isEmpty || nextError != nil { errors[downloadID] = queued }
        if nextError != nil, queued.isEmpty { errors[downloadID] = [] }
        let body = bodies[downloadID] ?? Data("0123456789ab".utf8)
        let ext = extensionName
        if let nextError { throw nextError }
        try manager.createDirectory(
            at: partialURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        if !manager.fileExists(atPath: partialURL.path) {
            manager.createFile(atPath: partialURL.path, contents: nil)
        }
        let handle = try FileHandle(forWritingTo: partialURL)
        if existing > 0 { try handle.seekToEnd() } else { try handle.truncate(atOffset: 0) }
        try handle.write(contentsOf: body.dropFirst(Int(existing)))
        try handle.close()
        let total = Int64(body.count)
        onProgress(total, total)
        return DownloadFileResult(totalBytes: total, contentType: "video/mp4", suggestedExtension: ext)
    }
}

@MainActor
func waitForDownload(_ timeout: Duration = .seconds(3), _ condition: @MainActor () async -> Bool) async {
    let deadline = ContinuousClock.now + timeout
    while ContinuousClock.now < deadline {
        if await condition() { return }
        try? await Task.sleep(for: .milliseconds(10))
    }
}

func downloadPolicy(capability: DownloadCapability) -> DownloadPolicy {
    DownloadPolicy(capability: capability)
}

func managerCapability(_ change: (inout DownloadCapability) -> Void = { _ in }) -> DownloadCapability {
    var capability = DownloadCapability(
        state: "available", enabled: true, downloadAllowed: true, allowed: true,
        qualityPresets: ["original", "10mbps"],
        qualityOptions: [
            DownloadQualityOption(preset: "original"),
            DownloadQualityOption(preset: "10mbps", bitrateKbps: 10000, maxHeight: 1080)
        ],
        seasonDownload: true, bulkQuality: true, batchVersion: true,
        seriesMonitoring: true, monitoringModes: ["all", "latest_season", "specific_seasons"],
        monitorQuality: true, subscriptionReads: true, subscriptionMutations: true,
        boundedSubscriptionSync: true, boundedCreation: true, fileDelivery: true,
        boundedManifests: true, orderedStatus: true, preparationProgress: true,
        prepareAgain: true, revokedRemovesLocal: true)
    change(&capability)
    return capability
}
