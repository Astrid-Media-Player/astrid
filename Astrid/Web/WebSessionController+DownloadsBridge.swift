//
//  WebSessionController+DownloadsBridge.swift
//  Astrid
//
//  The downloads bridge commands beyond capability and eligibility: library
//  reads, creation, deletion, retry, offline playback and series monitors.
//  React names identifiers and options; every fact about an item comes from
//  the loaded native title model and every decision from `DownloadPolicy`.
//

import AppKit
import Foundation

extension WebSessionController {
    func handleDownloadsLibrary(_ payload: [String: WebJSON]?) throws -> WebDownloadsLibraryState {
        let fields = try Self.validateObject(payload ?? [:], allowed: ["refresh"])
        guard let manager = makeDownloadsManagerIfNeeded() else {
            throw WebBridgeError(.internalError, "not on the home screen")
        }
        if fields["refresh"]?.boolValue() ?? true {
            manager.refreshAll()
        } else {
            manager.reloadLocal()
        }
        return downloadsLibraryState(manager)
    }

    func handleDownloadsCreate(_ payload: [String: WebJSON]?) async throws -> WebDownloadCreateResult {
        let fields = try Self.requireObject(
            payload, allowed: ["itemID", "quality", "episodeID", "seasonNumber"])
        let itemID = try Self.stringField(fields, "itemID")
        let quality = try Self.stringField(fields, "quality")
        let episodeID = try optionalString(fields, "episodeID")
        let seasonNumber = try optionalInt(fields, "seasonNumber")
        guard episodeID == nil || seasonNumber == nil else {
            throw WebBridgeError.invalidPayload("Name an episode or a season, not both")
        }
        let command = try await validatedCreateCommand(
            itemID: itemID, quality: quality, episodeID: episodeID, seasonNumber: seasonNumber)
        guard let manager = makeDownloadsManagerIfNeeded() else {
            throw WebBridgeError(.internalError, "not on the home screen")
        }
        do {
            let outcome = try await manager.createDownload(command)
            return WebDownloadCreateResult(created: outcome.items.count, skipped: outcome.skipped.count)
        } catch let failure as DownloadActionFailure {
            throw WebBridgeError(.internalError, failure.message)
        } catch {
            throw WebBridgeError(.internalError, DownloadManager.message(for: error, context: .create))
        }
    }

    private func validatedCreateCommand(
        itemID: String, quality: String, episodeID: String?, seasonNumber: Int?
    ) async throws -> DownloadCreateCommand {
        guard let title = titleModels[itemID] else {
            throw WebBridgeError.invalidPayload("title not loaded")
        }
        guard title.loading == .loaded, let detail = title.detail else {
            throw WebBridgeError.invalidPayload("title not loaded")
        }
        let subject = try downloadSubject(title, episodeID: episodeID, seasonNumber: seasonNumber)
        try await validateOffer(subject, quality: quality)
        return Self.createCommand(subject: subject, quality: quality, detail: detail, title: title)
    }

    private func downloadSubject(
        _ title: TitleDetailModel, episodeID: String?, seasonNumber: Int?
    ) throws -> DownloadSubject {
        switch title.downloadSubject(episodeID: episodeID, seasonNumber: seasonNumber) {
        case .success(let value): return value
        case .failure(let error):
            throw WebBridgeError(.internalError, Self.downloadRefusalMessage(error.refusal))
        }
    }

    private func validateOffer(_ subject: DownloadSubject, quality: String) async throws {
        guard let model = makeDownloadsModelIfNeeded(), let policy = await model.currentPolicy() else {
            throw WebBridgeError(.internalError, L10n.string("Downloads are not available right now."))
        }
        let eligibility = policy.eligibility(for: subject)
        guard eligibility.isEligible else {
            throw WebBridgeError(
                .internalError, Self.downloadRefusalMessage(eligibility.refusal ?? .unknown))
        }
        guard eligibility.qualities.contains(where: { $0.preset == quality }) else {
            throw WebBridgeError.invalidPayload("That download quality is not offered for this item.")
        }
    }

    func handleDownloadsDelete(_ payload: [String: WebJSON]?) async throws -> WebDownloadsLibraryState {
        let fields = try Self.requireObject(payload, allowed: ["downloadID"])
        let downloadID = try Self.stringField(fields, "downloadID")
        guard let manager = makeDownloadsManagerIfNeeded() else {
            throw WebBridgeError(.internalError, "not on the home screen")
        }
        await manager.deleteDownload(downloadID)
        return downloadsLibraryState(manager)
    }

    func handleDownloadsRetry(_ payload: [String: WebJSON]?) async throws -> WebDownloadsLibraryState {
        let fields = try Self.requireObject(payload, allowed: ["downloadID"])
        let downloadID = try Self.stringField(fields, "downloadID")
        guard let manager = makeDownloadsManagerIfNeeded() else {
            throw WebBridgeError(.internalError, "not on the home screen")
        }
        guard manager.isStorageAvailable else {
            throw WebBridgeError(
                .internalError,
                manager.storageIssue ?? L10n.string("The download folder isn't available."))
        }
        await manager.retryTransfer(downloadID)
        return downloadsLibraryState(manager)
    }

    func handleDownloadsPause(_ payload: [String: WebJSON]?) async throws -> WebDownloadsLibraryState {
        let fields = try Self.requireObject(payload, allowed: ["downloadID"])
        let downloadID = try Self.stringField(fields, "downloadID")
        guard let manager = makeDownloadsManagerIfNeeded() else {
            throw WebBridgeError(.internalError, "not on the home screen")
        }
        await manager.pauseTransfer(downloadID)
        return downloadsLibraryState(manager)
    }

    func handleDownloadsResume(_ payload: [String: WebJSON]?) async throws -> WebDownloadsLibraryState {
        let fields = try Self.requireObject(payload, allowed: ["downloadID"])
        let downloadID = try Self.stringField(fields, "downloadID")
        guard let manager = makeDownloadsManagerIfNeeded() else {
            throw WebBridgeError(.internalError, "not on the home screen")
        }
        await manager.resumeTransfer(downloadID)
        return downloadsLibraryState(manager)
    }

    func handleDownloadsPauseAll(_ payload: [String: WebJSON]?) async throws -> WebDownloadsLibraryState {
        _ = try Self.validateObject(payload ?? [:], allowed: [])
        guard let manager = makeDownloadsManagerIfNeeded() else {
            throw WebBridgeError(.internalError, "not on the home screen")
        }
        await manager.pauseAllDownloads()
        return downloadsLibraryState(manager)
    }

    func handleDownloadsResumeAll(_ payload: [String: WebJSON]?) async throws -> WebDownloadsLibraryState {
        _ = try Self.validateObject(payload ?? [:], allowed: [])
        guard let manager = makeDownloadsManagerIfNeeded() else {
            throw WebBridgeError(.internalError, "not on the home screen")
        }
        await manager.resumeAllDownloads()
        return downloadsLibraryState(manager)
    }

    func handleDownloadsPrioritize(_ payload: [String: WebJSON]?) async throws -> WebDownloadsLibraryState {
        let fields = try Self.requireObject(payload, allowed: ["downloadID"])
        let downloadID = try Self.stringField(fields, "downloadID")
        guard let manager = makeDownloadsManagerIfNeeded() else {
            throw WebBridgeError(.internalError, "not on the home screen")
        }
        manager.prioritizeTransfer(downloadID)
        return downloadsLibraryState(manager)
    }

    func handleDownloadsDeleteAll(_ payload: [String: WebJSON]?) async throws -> WebDownloadsLibraryState {
        _ = try Self.validateObject(payload ?? [:], allowed: [])
        guard let manager = makeDownloadsManagerIfNeeded() else {
            throw WebBridgeError(.internalError, "not on the home screen")
        }
        await manager.deleteAllDownloads()
        return downloadsLibraryState(manager)
    }

    func handleDownloadsPlay(_ payload: [String: WebJSON]?) async throws {
        let fields = try Self.requireObject(payload, allowed: ["downloadID"])
        let downloadID = try Self.stringField(fields, "downloadID")
        await playOfflineDownload(downloadID)
    }

    func handleDownloadsReveal(_ payload: [String: WebJSON]?) throws {
        let fields = try Self.requireObject(payload, allowed: ["downloadID"])
        let downloadID = try Self.stringField(fields, "downloadID")
        guard let manager = makeDownloadsManagerIfNeeded() else {
            throw WebBridgeError(.internalError, "not on the home screen")
        }
        guard manager.isStorageAvailable else {
            throw WebBridgeError(
                .internalError,
                manager.storageIssue ?? L10n.string("The download folder isn't available."))
        }
        guard let url = manager.localMediaURL(downloadID: downloadID) else {
            throw WebBridgeError(.internalError, L10n.string("The downloaded file is not on this Mac."))
        }
        revealInFinder([url])
    }

    func handleDownloadsArtwork(_ payload: [String: WebJSON]?) throws -> WebDownloadArtwork {
        let fields = try Self.requireObject(payload, allowed: ["downloadID", "kind"])
        let downloadID = try Self.stringField(fields, "downloadID")
        let kind = try Self.stringField(fields, "kind")
        guard let manager = makeDownloadsManagerIfNeeded(),
              let artwork = manager.artwork(downloadID: downloadID, kind: kind) else {
            throw WebBridgeError(.internalError, L10n.string("Artwork is not available for this download."))
        }
        return WebDownloadArtwork(data: artwork.data, mimeType: artwork.mimeType)
    }

    func handleDownloadsSubscriptionCreate(
        _ payload: [String: WebJSON]?
    ) async throws -> WebDownloadsLibraryState {
        let fields = try Self.requireObject(
            payload, allowed: ["seriesID", "mode", "seasonNumbers", "deleteWatched", "maxStorageBytes", "quality"])
        let seriesID = try Self.stringField(fields, "seriesID")
        let mode = try Self.stringField(fields, "mode")
        let seasonNumbers = try intArrayField(fields, "seasonNumbers") ?? []
        let deleteWatched = try Self.boolField(fields, "deleteWatched")
        let maxStorageBytes = try int64Field(fields, "maxStorageBytes")
        let quality = try optionalString(fields, "quality")
        guard let manager = makeDownloadsManagerIfNeeded() else {
            throw WebBridgeError(.internalError, "not on the home screen")
        }
        let title = titleModels[seriesID]?.detail?.title
        do {
            try await manager.createSubscription(DownloadSubscriptionCreateCommand(
                seriesID: seriesID, seriesTitle: title, mode: mode, seasonNumbers: seasonNumbers,
                deleteWatched: deleteWatched, maxStorageBytes: maxStorageBytes, quality: quality))
        } catch let failure as DownloadActionFailure {
            throw WebBridgeError(.internalError, failure.message)
        } catch {
            throw WebBridgeError(.internalError, DownloadManager.message(for: error, context: .subscription))
        }
        return downloadsLibraryState(manager)
    }

    func handleDownloadsSubscriptionUpdate(
        _ payload: [String: WebJSON]?
    ) async throws -> WebDownloadsLibraryState {
        let fields = try Self.requireObject(
            payload, allowed: [
                "subscriptionID", "mode", "seasonNumbers", "deleteWatched",
                "maxStorageBytes", "quality", "active"
            ])
        let subscriptionID = try Self.stringField(fields, "subscriptionID")
        let mode = try optionalString(fields, "mode")
        let seasonNumbers = try intArrayField(fields, "seasonNumbers")
        let deleteWatched = try optionalBool(fields, "deleteWatched")
        let maxStorageBytes = try optionalInt64(fields, "maxStorageBytes")
        let quality = try optionalString(fields, "quality")
        let active = try optionalBool(fields, "active")
        guard let manager = makeDownloadsManagerIfNeeded() else {
            throw WebBridgeError(.internalError, "not on the home screen")
        }
        do {
            try await manager.updateSubscription(DownloadSubscriptionUpdateCommand(
                subscriptionID: subscriptionID, mode: mode, seasonNumbers: seasonNumbers,
                deleteWatched: deleteWatched, maxStorageBytes: maxStorageBytes,
                quality: quality, active: active))
        } catch let failure as DownloadActionFailure {
            throw WebBridgeError(.internalError, failure.message)
        } catch {
            throw WebBridgeError(.internalError, DownloadManager.message(for: error, context: .subscription))
        }
        return downloadsLibraryState(manager)
    }

    func handleDownloadsSubscriptionDelete(
        _ payload: [String: WebJSON]?
    ) async throws -> WebDownloadsLibraryState {
        let fields = try Self.requireObject(payload, allowed: ["subscriptionID"])
        let subscriptionID = try Self.stringField(fields, "subscriptionID")
        guard let manager = makeDownloadsManagerIfNeeded() else {
            throw WebBridgeError(.internalError, "not on the home screen")
        }
        do {
            try await manager.deleteSubscription(id: subscriptionID)
        } catch let failure as DownloadActionFailure {
            throw WebBridgeError(.internalError, failure.message)
        } catch {
            throw WebBridgeError(.internalError, DownloadManager.message(for: error, context: .subscription))
        }
        return downloadsLibraryState(manager)
    }

    // MARK: - Offline playback

    func playOfflineDownload(_ downloadID: String) async {
        guard let manager = makeDownloadsManagerIfNeeded() else {
            emitPlaybackFailure(L10n.string("The downloaded file is missing. Download it again."))
            return
        }
        guard manager.isStorageAvailable else {
            emitPlaybackFailure(
                manager.storageIssue ?? L10n.string("The download folder isn't available."))
            return
        }
        guard let data = manager.offlinePlaybackData(downloadID: downloadID) else {
            let message = manager.storedRecord(downloadID)?.phase == .missing
                ? L10n.string("The downloaded file was removed from this Mac. Download it again to watch offline.")
                : L10n.string("The downloaded file is missing. Download it again.")
            emitPlaybackFailure(message)
            return
        }
        let base = URL(string: manager.serverURL) ?? URL(fileURLWithPath: "/")
        let scope = await self.scope()
            ?? ProfileScope(baseURL: base, accessToken: "", profileID: manager.profileID, profileToken: nil)
        let request = OfflinePlaybackBuilder.makeRequest(data: data, manager: manager, scope: scope)
        let loading = playback.prepare(watch: request.watch, itemID: request.itemID, scope: scope)
        do {
            await playback.start(request, relativeTo: NSApp.keyWindow)
        } catch {
            guard playback.model === loading else { return }
            playback.stop()
            emitPlaybackFailure(L10n.string("The downloaded file could not be played."))
        }
    }

    // MARK: - Helpers

    private static func createCommand(
        subject: DownloadSubject, quality: String, detail: TitleDetail, title: TitleDetailModel
    ) -> DownloadCreateCommand {
        let episode = subject.target.episodeIDForLookup.flatMap { episodeID in
            title.episodesBySeason.values.flatMap { $0 }.first { $0.id == episodeID }
        }
        let facts: DownloadItemFacts
        switch subject.target {
        case .movie:
            facts = DownloadItemFacts(
                title: detail.title, subtitle: nil, kind: "movie",
                seriesID: nil, seasonNumber: nil, episodeNumber: nil)
        case .episode(_, let episodeID):
            let seriesTitle = !detail.seriesTitle.isEmpty
                ? detail.seriesTitle
                : (episode?.seriesTitle ?? title.detail?.title ?? "")
            let season = episode?.seasonNumber ?? detail.seasonNumber
            let number = episode?.episodeNumber ?? detail.episodeNumber
            let line: String? = {
                var parts: [String] = []
                if !seriesTitle.isEmpty { parts.append(seriesTitle) }
                if let season, let number { parts.append("S\(season) E\(number)") }
                return parts.isEmpty ? nil : parts.joined(separator: " · ")
            }()
            facts = DownloadItemFacts(
                title: episode?.title ?? detail.title,
                subtitle: line,
                kind: "episode",
                seriesID: subject.target.seriesIDForCreate,
                seasonNumber: season,
                episodeNumber: number)
        case .season(_, let seasonNumber):
            facts = DownloadItemFacts(
                title: detail.isSeries ? detail.title : (detail.seriesTitle.isEmpty ? detail.title : detail.seriesTitle),
                subtitle: L10n.string("Season {number}", arguments: ["number": String(seasonNumber)]),
                kind: "season",
                seriesID: subject.target.seriesIDForCreate,
                seasonNumber: seasonNumber,
                episodeNumber: nil)
        case .series:
            facts = DownloadItemFacts(
                title: detail.title, subtitle: nil, kind: "series",
                seriesID: subject.target.seriesIDForCreate,
                seasonNumber: nil, episodeNumber: nil)
        }
        return DownloadCreateCommand(
            contentID: subject.target.contentIDForCreate,
            episodeID: subject.target.episodeIDForLookup,
            mediaFileID: nil,
            quality: quality,
            series: subject.target.isBatch,
            seasonNumber: subject.target.seasonNumberForCreate,
            facts: facts)
    }

    static func downloadRefusalMessage(_ refusal: DownloadRefusal) -> String {
        switch refusal {
        case .serverDisabled:
            L10n.string("Downloads are turned off on this server.")
        case .accountNotAllowed:
            L10n.string("This profile isn't allowed to download.")
        case .unsupported:
            L10n.string("This server doesn't offer downloads.")
        case .operationUnavailable:
            L10n.string("This server cannot create that kind of download.")
        case .mediaNotSupported:
            L10n.string("This kind of item cannot be downloaded.")
        case .noFile:
            L10n.string("This item has no file this profile can open.")
        case .unknown:
            L10n.string("Downloads for this item are not known yet.")
        case .error:
            L10n.string("Astrid couldn't check whether downloads are available.")
        case .qualityUnavailable:
            L10n.string("This profile's quality limit is below the available download quality.")
        }
    }

    private func optionalString(_ fields: [String: WebJSON], _ name: String) throws -> String? {
        guard let value = fields[name], value != .null else { return nil }
        guard let string = value.stringValue, !string.isEmpty else {
            throw WebBridgeError.invalidPayload("\"\(name)\" must be a non-empty string")
        }
        return string
    }

    private func optionalInt(_ fields: [String: WebJSON], _ name: String) throws -> Int? {
        guard let value = fields[name], value != .null else { return nil }
        switch value {
        case .number(let number):
            guard number.isFinite, number.rounded() == number else {
                throw WebBridgeError.invalidPayload("\"\(name)\" must be an integer")
            }
            return Int(number)
        case .string(let string):
            guard let number = Int(string) else {
                throw WebBridgeError.invalidPayload("\"\(name)\" must be an integer")
            }
            return number
        default:
            throw WebBridgeError.invalidPayload("\"\(name)\" must be an integer")
        }
    }

    private func optionalBool(_ fields: [String: WebJSON], _ name: String) throws -> Bool? {
        guard let value = fields[name], value != .null else { return nil }
        guard let bool = value.boolValue() else {
            throw WebBridgeError.invalidPayload("\"\(name)\" must be a boolean")
        }
        return bool
    }

    private func optionalInt64(_ fields: [String: WebJSON], _ name: String) throws -> Int64? {
        guard let value = fields[name], value != .null else { return nil }
        switch value {
        case .number(let number):
            guard number.isFinite, number.rounded() == number, number >= 0,
                  number <= Double(Int64.max) else {
                throw WebBridgeError.invalidPayload("\"\(name)\" must be a non-negative integer")
            }
            return Int64(number)
        case .string(let string):
            guard let parsed = Int64(string), parsed >= 0 else {
                throw WebBridgeError.invalidPayload("\"\(name)\" must be a non-negative integer")
            }
            return parsed
        default:
            throw WebBridgeError.invalidPayload("\"\(name)\" must be a non-negative integer")
        }
    }

    private func int64Field(_ fields: [String: WebJSON], _ name: String) throws -> Int64 {
        guard let value = try optionalInt64(fields, name) else {
            throw WebBridgeError.invalidPayload("missing \"\(name)\"")
        }
        return value
    }

    private func intArrayField(_ fields: [String: WebJSON], _ name: String) throws -> [Int]? {
        guard let value = fields[name], value != .null else { return nil }
        guard case .array(let items) = value else {
            throw WebBridgeError.invalidPayload("\"\(name)\" must be an array of integers")
        }
        return try items.map { item in
            switch item {
            case .number(let number) where number.isFinite && number.rounded() == number:
                return Int(number)
            default:
                throw WebBridgeError.invalidPayload("\"\(name)\" must be an array of integers")
            }
        }
    }
}

private extension DownloadTarget {
    var contentIDForCreate: String {
        switch self {
        case .movie(let contentID): return contentID
        case .episode(let seriesID, _): return seriesID
        case .series(let seriesID), .season(let seriesID, _):
            return seriesID
        }
    }

    var seriesIDForCreate: String {
        switch self {
        case .movie(let contentID): return contentID
        case .episode(let seriesID, _): return seriesID
        case .season(let seriesID, _): return seriesID
        case .series(let seriesID): return seriesID
        }
    }

    var episodeIDForLookup: String? {
        if case .episode(_, let episodeID) = self { return episodeID }
        return nil
    }

    var seasonNumberForCreate: Int? {
        if case .season(_, let number) = self { return number }
        return nil
    }
}
