//
//  DownloadManager+Transfers.swift
//  Astrid
//
//  Manifest + asset retrieval, resumable media transfer and status reporting
//  for one managed download row.
//

import Foundation

/// Internal signal that a transfer already recorded a terminal local failure
/// (for example insufficient disk space) and should stop without retrying.
private struct DownloadTransferHalt: Error {}

@MainActor
extension DownloadManager {
    func runTransfer(_ downloadID: String) async {
        guard !Task.isCancelled, let current = storedRecord(downloadID),
              current.phase == .waiting, current.serverStatus != "preparing" else { return }
        if !current.isPlayable, current.phase != .revoked, current.phase != .orphaned,
           let scope = await scope() {
            await reportStatus(current, status: "downloading", scope: scope)
        }
        var attempts = 0
        while !Task.isCancelled && !isRetired {
            do {
                try await transferOnce(downloadID)
                return
            } catch is DownloadTransferHalt {
                return
            } catch is CancellationError {
                return
            } catch {
                guard let record = storedRecord(downloadID) else { return }
                if attempts < 2, Self.isTransient(error) {
                    attempts += 1
                    if case DownloadFileTransferError.invalidRange = error {
                        let partial = store.partialURL(
                            serverURL: serverURL, profileID: profileID, downloadID: downloadID)
                        try? FileManager.default.removeItem(at: partial)
                    }
                    do {
                        try await self.sleep(.seconds(attempts == 1 ? 2 : 5))
                    } catch {
                        return
                    }
                    continue
                }
                await applyTransferFailure(error, to: record)
                return
            }
        }
    }

    private func transferOnce(_ downloadID: String) async throws {
        guard let record = storedRecord(downloadID), !isRetired else { return }
        if record.isPlayable {
            if !record.hasReportedCompletion {
                await reportStatus(record, status: "completed", scope: await scope())
            }
            return
        }
        guard let scope = await scope() else {
            record.phase = .failed
            record.errorMessage = L10n.string("Sign in again to download.")
            saveContext()
            notify()
            return
        }
        let manifest = try await ensureManifest(record, scope: scope)
        guard !Task.isCancelled, let live = storedRecord(downloadID),
              live.phase != .paused, live.phase != .revoked,
              live.phase != .orphaned, live.phase != .missing else { return }
        let partial = store.partialURL(
            serverURL: serverURL, profileID: profileID, downloadID: downloadID)
        try requireDiskSpace(for: live, manifest: manifest)
        live.phase = .downloading
        live.errorMessage = nil
        saveContext()
        notify()
        try store.ensureDirectory(serverURL: serverURL, profileID: profileID, downloadID: downloadID)
        let result = try await fileTransfer.transfer(
            downloadID: downloadID, scope: scope, partialURL: partial
        ) { [weak self] written, total in
            Task { @MainActor [weak self] in
                self?.progressReported(downloadID: downloadID, written: written, total: total)
            }
        }
        guard !Task.isCancelled else { return }
        try verifyTransfer(result, manifest: manifest, partial: partial)
        guard let finished = try completeLocalTransfer(downloadID, manifest: manifest, result: result)
        else { return }
        await reportStatus(finished, status: "completed", scope: scope)
        saveContext()
        notify()
    }

    /// A short file keeps its bytes for a range resume; an oversized or
    /// corrupted one starts again.
    private func verifyTransfer(
        _ result: DownloadFileResult, manifest: DownloadManifest, partial: URL
    ) throws {
        if let expected = manifest.integrity.expectedBytes, expected > 0, result.totalBytes != expected {
            if result.totalBytes > expected { try? FileManager.default.removeItem(at: partial) }
            throw DownloadFileTransferError.incomplete(
                expected: expected, written: result.totalBytes)
        }
        if let expectedHash = store.normalizedSHA256(manifest.integrity.mediaFileHash),
           store.sha256Hex(of: partial) != expectedHash {
            try? FileManager.default.removeItem(at: partial)
            throw DownloadFileTransferError.corrupted
        }
    }

    private func requireDiskSpace(
        for record: OfflineDownloadRecord, manifest: DownloadManifest
    ) throws {
        let expectedBytes = manifest.integrity.expectedBytes ?? (record.fileSize > 0 ? record.fileSize : nil)
        guard let expectedBytes, expectedBytes > 0, let available = availableDiskBytes() else {
            return
        }
        let held = store.partialByteCount(
            serverURL: serverURL, profileID: profileID, downloadID: record.downloadID)
        let remaining = max(0, expectedBytes - held)
        let margin = min(64 * 1024 * 1024, max(1024 * 1024, remaining / 20))
        guard available < remaining + margin else { return }
        record.phase = .failed
        record.errorMessage = L10n.string(
            "Not enough disk space to download this item. Free up some space and try again.")
        record.updatedAt = Date()
        transferMetrics.removeValue(forKey: record.downloadID)
        saveContext()
        notify()
        throw DownloadTransferHalt()
    }

    private func completeLocalTransfer(
        _ downloadID: String, manifest: DownloadManifest, result: DownloadFileResult
    ) throws -> OfflineDownloadRecord? {
        guard let finished = storedRecord(downloadID),
              finished.phase != .paused, finished.phase != .revoked,
              finished.phase != .orphaned, finished.phase != .missing else { return nil }
        let fileName = store.friendlyMediaFileName(
            manifest: manifest, fileExtension: result.suggestedExtension,
            fallback: finished.title.isEmpty ? finished.downloadID : finished.title)
        try store.finalizeMedia(
            serverURL: serverURL, profileID: profileID, downloadID: downloadID, fileName: fileName)
        finished.mediaFileName = fileName
        finished.bytesDownloaded = result.totalBytes
        if result.totalBytes > 0 { finished.fileSize = result.totalBytes }
        finished.manifestVersion = manifest.manifestVersion
        finished.hasManifest = true
        finished.phase = .ready
        finished.errorMessage = nil
        finished.hasReportedCompletion = false
        mediaVerificationStamps.removeValue(forKey: downloadID)
        if finished.completedAt == nil || finished.completedAt?.isEmpty == true {
            finished.completedAt = Self.timestamp(Date())
        }
        finished.updatedAt = Date()
        retryAttempts.removeValue(forKey: downloadID)
        retryTasks.removeValue(forKey: downloadID)?.cancel()
        transferMetrics.removeValue(forKey: downloadID)
        setQueuePriority(nil, downloadID: downloadID)
        guard saveContext() else {
            notify()
            return nil
        }
        notify()
        return finished
    }

    private func ensureManifest(
        _ record: OfflineDownloadRecord, scope: ProfileScope
    ) async throws -> DownloadManifest {
        if record.hasManifest, let raw = store.readManifest(
            serverURL: serverURL, profileID: profileID, downloadID: record.downloadID),
            let manifest = try? JSONDecoder().decode(DownloadManifest.self, from: raw) {
            return manifest
        }
        let response = try await service.downloadManifest(id: record.downloadID, scope: scope)
        try store.ensureDirectory(serverURL: serverURL, profileID: profileID, downloadID: record.downloadID)
        try store.writeManifest(
            response.raw, serverURL: serverURL, profileID: profileID, downloadID: record.downloadID)
        let manifest = response.manifest
        try await fetchAssets(manifest, record: record, scope: scope, store: store)
        applyManifest(manifest, to: record)
        record.hasManifest = true
        record.manifestVersion = manifest.manifestVersion
        if !saveContext() {
            notify()
            return manifest
        }
        notify()
        return manifest
    }

    func fetchAssets(
        _ manifest: DownloadManifest, record: OfflineDownloadRecord, scope: ProfileScope,
        store: OfflineDownloadStore
    ) async throws {
        let downloads = [
            ("poster", manifest.artworkURLs.poster),
            ("backdrop", manifest.artworkURLs.backdrop),
            ("logo", manifest.artworkURLs.logo),
            ("series_poster", manifest.artworkURLs.seriesPoster)
        ]
        for (kind, path) in downloads {
            guard let path else { continue }
            do {
                let data = try await fetchAssetWithRetries(path, scope: scope)
                try store.writeAsset(
                    kind: kind, data: data, serverURL: serverURL,
                    profileID: profileID, downloadID: record.downloadID)
            } catch {
                // Artwork is presentation, never a reason to fail the media.
                continue
            }
        }
        for subtitle in manifest.subtitles {
            do {
                let data = try await fetchAssetWithRetries(subtitle.fetchURL, scope: scope)
                try store.writeSubtitle(
                    subtitle, data: data, serverURL: serverURL,
                    profileID: profileID, downloadID: record.downloadID)
            } catch {
                // A subtitle that cannot be cached is simply omitted: playback
                // still works from the local media and other cached tracks.
                continue
            }
        }
    }

    private func fetchAssetWithRetries(_ path: String, scope: ProfileScope) async throws -> Data {
        var attempt = 0
        while true {
            do {
                return try await service.fetchDownloadAsset(path: path, scope: scope)
            } catch SiloAPIError.problem(let problem) where problem.status == 503 || problem.status == 429 {
                guard attempt < 2 else { throw SiloAPIError.problem(problem) }
                try await self.sleep(.seconds(attempt == 0 ? 2 : 5))
                attempt += 1
            }
        }
    }

    private func applyManifest(_ manifest: DownloadManifest, to record: OfflineDownloadRecord) {
        applyManifestMetadata(manifest, to: record)
        if manifest.fileSize > 0 { record.fileSize = manifest.fileSize }
        if manifest.durationSeconds > 0 { record.durationSeconds = manifest.durationSeconds }
        if manifest.revision > record.revision { record.revision = manifest.revision }
        record.manifestVersion = manifest.manifestVersion
        record.updatedAt = Date()
    }

    private func progressReported(downloadID: String, written: Int64, total: Int64?) {
        guard let record = storedRecord(downloadID) else { return }
        record.bytesDownloaded = written
        if let total, total > 0 { record.fileSize = total }
        updateTransferMetrics(
            downloadID: downloadID, written: written, total: total ?? (record.fileSize > 0 ? record.fileSize : nil))
        let now = Date()
        let last = lastProgressNotify[downloadID] ?? .distantPast
        if now.timeIntervalSince(last) >= 0.5 || written == total {
            lastProgressNotify[downloadID] = now
            _ = saveContext()
            notify()
        }
    }

    @discardableResult
    func reportStatus(
        _ record: OfflineDownloadRecord, status: String, scope: ProfileScope?
    ) async -> Bool {
        guard let scope else { return false }
        let report = DownloadStatusReport(
            status: status, updatedAt: Self.timestamp(Date()), revision: record.revision)
        do {
            let entry = try await service.reportDownloadStatus(
                id: record.downloadID, report: report, scope: scope)
            record.serverStatus = entry.status
            if entry.status == "completed" || status == "completed" {
                record.hasReportedCompletion = true
            }
            if let completedAt = entry.completedAt { record.completedAt = completedAt }
            return saveContext()
        } catch SiloAPIError.problem(let problem) where problem.status == 409 || problem.status == 404 {
            // The registry moved underneath the report: reconcile it rather
            // than retrying with a stale revision.
            sync()
            return false
        } catch {
            return false
        }
    }

    func prepareAgain(_ record: OfflineDownloadRecord) async {
        guard let scope = await scope() else {
            record.phase = .failed
            record.errorMessage = L10n.string("The server needs to prepare this download again.")
            saveContext()
            notify()
            return
        }
        do {
            let entry = try await service.prepareDownload(id: record.downloadID, scope: scope)
            record.apply(entry)
            record.phase = entry.status == "preparing" ? .preparing : .waiting
            record.errorMessage = nil
            startPreparingPollIfNeeded()
            _ = saveContext()
            notify()
        } catch let limit as DownloadRateLimit {
            waitForLimit(limit, record: record, prepare: true)
        } catch {
            record.phase = .failed
            record.errorMessage = Self.message(for: error, context: .transfer)
            saveContext()
            notify()
            if Self.isAutoRetryable(error) {
                scheduleAutomaticRetry(record.downloadID)
            }
        }
    }

    private func waitForLimit(_ limit: DownloadRateLimit, record: OfflineDownloadRecord, prepare: Bool) {
        guard !Task.isCancelled, !isRetired, !record.pendingDelete, record.phase != .paused else { return }
        record.phase = .waiting
        record.errorMessage = nil
        if !enqueueWait(.file(prepare: prepare), limit: limit, key: record.downloadID) {
            record.phase = .failed
            record.errorMessage = lastError
            notify()
        }
    }

    private func applyTransferFailure(_ error: Error, to record: OfflineDownloadRecord) async {
        if let limit = error as? DownloadRateLimit {
            waitForLimit(limit, record: record, prepare: false)
            return
        }
        if case SiloAPIError.problem(let problem) = error,
           problem.status == 409, problem.code == "prepared_file_expired" {
            await prepareAgain(record)
            return
        }
        if case SiloAPIError.problem(let problem) = error, problem.status == 409 {
            record.phase = .waiting
            record.errorMessage = nil
            saveContext()
            sync()
            notify()
            return
        }
        if !record.isPlayable {
            record.phase = .failed
            record.errorMessage = Self.message(for: error, context: .transfer)
            record.updatedAt = Date()
            saveContext()
            notify()
            if Self.isAutoRetryable(error) {
                scheduleAutomaticRetry(record.downloadID)
            }
        }
    }

    private func scheduleAutomaticRetry(_ downloadID: String) {
        guard autoRetry, !isRetired, retryTasks[downloadID] == nil else { return }
        let attempt = (retryAttempts[downloadID] ?? 0) + 1
        retryAttempts[downloadID] = attempt
        let delay = Self.retryDelay(attempt: attempt)
        retryTasks[downloadID] = Task { [weak self] in
            guard let self else { return }
            do {
                try await self.sleep(.seconds(delay))
            } catch {
                return
            }
            guard !self.isRetired else { return }
            self.retryTasks[downloadID] = nil
            guard let record = self.storedRecord(downloadID),
                  record.phase == .failed, !record.isPlayable,
                  record.serverStatus != "revoked", !record.pendingDelete else { return }
            record.phase = .waiting
            record.errorMessage = nil
            record.updatedAt = Date()
            self.saveContext()
            self.notify()
            self.startPendingTransfers()
        }
    }

    nonisolated static func retryDelay(attempt: Int) -> Int {
        let exponent = min(max(attempt - 1, 0), 4)
        return min(5 * (1 << exponent), 60)
    }

    nonisolated static func isAutoRetryable(_ error: Error) -> Bool {
        switch error {
        case SiloAPIError.network:
            return true
        case SiloAPIError.problem(let problem):
            if problem.status == 408 || problem.status == 429 { return true }
            return (500...599).contains(problem.status) && problem.status != 501
        case DownloadFileTransferError.incomplete, DownloadFileTransferError.invalidRange:
            return true
        default:
            return false
        }
    }

    private static func isTransient(_ error: Error) -> Bool {
        switch error {
        case SiloAPIError.network:
            return true
        case SiloAPIError.problem(let problem):
            return problem.status == 503
        case DownloadFileTransferError.incomplete, DownloadFileTransferError.invalidRange:
            return true
        default:
            return false
        }
    }

    /// Retries a failed local download from its partial state when the server
    /// still has the row ready, or re-reads the registry for a server failure.
    /// A `.missing` completed row is only re-fetched through this explicit
    /// user action (or an explicit create), never through sync.
    func retryTransfer(_ downloadID: String) async {
        guard let record = storedRecord(downloadID), !isRetired else { return }
        if record.isPlayable {
            if !record.hasReportedCompletion {
                await reportStatus(record, status: "completed", scope: await scope())
            }
            notify()
            return
        }
        guard isStorageAvailable else {
            lastError = storageIssue
                ?? L10n.string("The download folder isn't available. Reconnect the drive or choose another folder in Settings.")
            notify()
            return
        }
        if record.phase == .missing {
            prepareRecordForRedownload(record)
            return
        }
        if record.serverStatus == "preparing" {
            record.phase = .preparing
            guard saveContext() else {
                notify()
                return
            }
            startPreparingPollIfNeeded()
            notify()
            return
        }
        retryTasks.removeValue(forKey: downloadID)?.cancel()
        retryAttempts.removeValue(forKey: downloadID)
        record.phase = .waiting
        record.errorMessage = nil
        guard saveContext() else {
            notify()
            return
        }
        notify()
        startTransfer(downloadID)
    }

    /// Clears stale local artifacts and queues an explicit re-download of a
    /// missing completed file using the existing server row.
    func prepareRecordForRedownload(_ record: OfflineDownloadRecord) {
        let downloadID = record.downloadID
        cancelTransfer(downloadID)
        retryTasks.removeValue(forKey: downloadID)?.cancel()
        retryAttempts.removeValue(forKey: downloadID)
        store.removeDownload(serverURL: serverURL, profileID: profileID, downloadID: downloadID)
        mediaVerificationStamps.removeValue(forKey: downloadID)
        record.bytesDownloaded = 0
        record.mediaFileName = nil
        record.hasManifest = false
        record.manifestVersion = 0
        record.hasReportedCompletion = false
        record.completedAt = nil
        record.phase = record.serverStatus == "preparing" ? .preparing : .waiting
        record.errorMessage = nil
        record.updatedAt = Date()
        setQueuePriority(nil, downloadID: downloadID)
        guard saveContext() else {
            notify()
            return
        }
        notify()
        if record.phase == .preparing {
            startPreparingPollIfNeeded()
        } else {
            startTransfer(downloadID)
        }
    }
}
