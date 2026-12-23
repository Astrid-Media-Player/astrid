//
//  WebSessionController+DownloadQuality.swift
//  Astrid
//
//  Bridge handlers for explicit download quality changes. Every offered
//  quality comes from Silo's capability + catalog facts through DownloadPolicy;
//  React only displays the returned choices and names the chosen preset.
//

import Foundation

extension WebSessionController {
    func handleDownloadsQualityOptions(
        _ payload: [String: WebJSON]?
    ) async throws -> WebDownloadQualityOptions {
        let fields = try Self.requireObject(payload, allowed: ["downloadID"])
        let downloadID = try Self.stringField(fields, "downloadID")
        guard let manager = makeDownloadsManagerIfNeeded(),
              let record = manager.storedRecord(downloadID) else {
            throw WebBridgeError(.internalError, L10n.string("That download is not on this Mac."))
        }
        guard record.isPlayable else {
            throw WebBridgeError(
                .internalError,
                L10n.string("Only completed downloads can change quality."))
        }
        guard manager.replacementRecords[downloadID]?.phase.isActive != true else {
            throw WebBridgeError(
                .internalError,
                L10n.string("A quality change is already in progress for this download."))
        }
        let subject = try await downloadSubject(for: record)
        guard let model = makeDownloadsModelIfNeeded(), let policy = await model.currentPolicy()
        else {
            throw WebBridgeError(
                .internalError, L10n.string("Downloads are not available right now."))
        }
        let eligibility = policy.eligibility(for: subject)
        let current = policy.qualities.first { $0.preset == record.quality }
            ?? DownloadQualityOption(preset: record.quality)
        let choices = eligibility.qualityOffers.map(WebDownloadQualityChoice.init)
        let canChange = eligibility.isEligible
            && eligibility.qualities.contains { $0.preset != record.quality }
        return WebDownloadQualityOptions(
            schema: WebDownloadQualityOptions.schemaVersion,
            downloadID: downloadID,
            currentQuality: WebDownloadQuality(current),
            currentEffectiveQuality: record.effectiveQuality,
            runtimeSeconds: downloadRuntimeSeconds(for: record),
            qualityChoices: choices,
            playbackCeiling: eligibility.playbackCeiling,
            maxSourceHeight: eligibility.maxSourceHeight,
            canChange: canChange)
    }

    func handleDownloadsChangeQuality(
        _ payload: [String: WebJSON]?
    ) async throws -> WebDownloadsLibraryState {
        let fields = try Self.requireObject(payload, allowed: ["downloadID", "quality"])
        let downloadID = try Self.stringField(fields, "downloadID")
        let quality = try Self.stringField(fields, "quality")
        guard let manager = makeDownloadsManagerIfNeeded(),
              let record = manager.storedRecord(downloadID) else {
            throw WebBridgeError(.internalError, L10n.string("That download is not on this Mac."))
        }
        guard record.isPlayable else {
            throw WebBridgeError(
                .internalError,
                L10n.string("Only completed downloads can change quality."))
        }
        guard manager.replacementRecords[downloadID]?.phase.isActive != true else {
            throw WebBridgeError(
                .internalError,
                L10n.string("A quality change is already in progress for this download."))
        }
        guard quality != record.quality else {
            throw WebBridgeError(
                .internalError, L10n.string("This download is already at that quality."))
        }
        let subject = try await downloadSubject(for: record)
        guard let model = makeDownloadsModelIfNeeded(), let policy = await model.currentPolicy()
        else {
            throw WebBridgeError(
                .internalError, L10n.string("Downloads are not available right now."))
        }
        let eligibility = policy.eligibility(for: subject)
        guard eligibility.isEligible else {
            throw WebBridgeError(
                .internalError,
                Self.downloadRefusalMessage(eligibility.refusal ?? .unknown))
        }
        guard eligibility.qualities.contains(where: { $0.preset == quality }) else {
            throw WebBridgeError(
                .internalError, L10n.string("That quality is not offered for this download."))
        }
        do {
            try await manager.changeQuality(downloadID: downloadID, to: quality)
            return downloadsLibraryState(manager)
        } catch let failure as DownloadActionFailure {
            throw WebBridgeError(.internalError, failure.message)
        }
    }

    func handleDownloadsCancelQualityChange(
        _ payload: [String: WebJSON]?
    ) async throws -> WebDownloadsLibraryState {
        let fields = try Self.requireObject(payload, allowed: ["downloadID"])
        let downloadID = try Self.stringField(fields, "downloadID")
        guard let manager = makeDownloadsManagerIfNeeded() else {
            throw WebBridgeError(.internalError, "not on the home screen")
        }
        await manager.cancelQualityChange(downloadID)
        return downloadsLibraryState(manager)
    }

    private func downloadSubject(
        for record: OfflineDownloadRecord
    ) async throws -> DownloadSubject {
        if let loaded = loadedDownloadSubject(for: record) { return loaded }
        let itemID: String
        if record.episodeID != nil {
            itemID = record.seriesID ?? record.contentID
        } else {
            itemID = record.contentID
        }
        let model = TitleDetailModel(
            client: HomeClient(),
            itemID: itemID,
            scope: { [weak self] in await self?.homeModel?.scope() },
            artworkWidths: { .init(poster: nil, backdrop: nil) })
        await model.load()
        guard model.loading == .loaded else {
            throw WebBridgeError(
                .internalError,
                L10n.string(
                    "Couldn't check the available qualities right now. Try again when the server is reachable."))
        }
        let result = record.episodeID.map { model.downloadSubject(episodeID: $0) }
            ?? model.downloadSubject()
        switch result {
        case .success(let subject): return subject
        case .failure(let error):
            throw WebBridgeError(
                .internalError, Self.downloadRefusalMessage(error.refusal))
        }
    }

    private func loadedDownloadSubject(for record: OfflineDownloadRecord) -> DownloadSubject? {
        for model in titleModels.values where model.loading == .loaded {
            let result: Result<DownloadSubject, DownloadRefusalError>
            if let episodeID = record.episodeID {
                result = model.downloadSubject(episodeID: episodeID)
            } else if model.detail?.id == record.contentID {
                result = model.downloadSubject()
            } else {
                continue
            }
            if case .success(let subject) = result { return subject }
        }
        return nil
    }

    private func downloadRuntimeSeconds(for record: OfflineDownloadRecord) -> Double? {
        if record.durationSeconds > 0 { return record.durationSeconds }
        let store = activeDownloadStore()
        guard let raw = store.readManifest(
            serverURL: record.serverURL, profileID: record.profileID,
            downloadID: record.downloadID),
            let manifest = try? JSONDecoder().decode(DownloadManifest.self, from: raw),
            manifest.durationSeconds > 0 else { return nil }
        return manifest.durationSeconds
    }
}
