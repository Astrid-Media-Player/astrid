//
//  DownloadManager+Queue.swift
//  Astrid
//
//  Controlled concurrent transfers, pause/resume, transfer speed and ETA
//  sampling, and the aggregate progress used by the Dock indicator.
//

import Foundation

/// A smoothed transfer rate for one active download. Native-only state; the
/// bridge exposes the rounded numbers, never the sampler.
nonisolated struct DownloadTransferMetrics: Equatable, Sendable {
    var bytesPerSecond: Double
    var estimatedSecondsRemaining: Double?
    var lastSampleAt: Date
    var lastSampleBytes: Int64
}

@MainActor
extension DownloadManager {
    /// Starts waiting transfers up to the concurrency limit, oldest queued
    /// first. A cancellation, failure or completion calls this again to fill
    /// the freed slot.
    func startPendingTransfers() {
        guard !isRetired else { return }
        let waiting = records
            .filter { $0.phase == .waiting && $0.serverStatus != "preparing" }
            .sorted { $0.createdAt < $1.createdAt }
        for record in waiting {
            guard transferTasks.count < maxConcurrentTransfers else { break }
            startTransferTask(record.downloadID)
        }
    }

    func cancelTransfer(_ downloadID: String) {
        transferTasks[downloadID]?.cancel()
        retryTasks.removeValue(forKey: downloadID)?.cancel()
        retryAttempts.removeValue(forKey: downloadID)
        transferMetrics.removeValue(forKey: downloadID)
        lastProgressNotify.removeValue(forKey: downloadID)
    }

    /// Queues a waiting download; it starts now when a slot is free.
    func startTransfer(_ downloadID: String) {
        retryTasks.removeValue(forKey: downloadID)?.cancel()
        retryAttempts.removeValue(forKey: downloadID)
        startPendingTransfers()
    }

    /// Starts one transfer directly. Callers only pass a waiting row; the
    /// concurrency limit is enforced by `startPendingTransfers`.
    func startTransferTask(_ downloadID: String) {
        guard !isRetired, transferTasks[downloadID] == nil else { return }
        guard let record = storedRecord(downloadID),
              record.phase == .waiting, record.serverStatus != "preparing" else { return }
        transferTasks[downloadID] = Task { [weak self] in
            await self?.runTransfer(downloadID)
            guard let self else { return }
            self.transferTasks[downloadID] = nil
            self.transferMetrics.removeValue(forKey: downloadID)
            self.lastProgressNotify.removeValue(forKey: downloadID)
            self.startPendingTransfers()
        }
    }

    /// Pauses an active or queued transfer, keeping partial bytes and the
    /// server entry. A paused row is not restarted by reconciliation.
    func pauseTransfer(_ downloadID: String) async {
        guard let record = storedRecord(downloadID), !isRetired else { return }
        guard !record.isPlayable, !record.pendingDelete,
              record.phase == .waiting || record.phase == .preparing || record.phase == .downloading
        else { return }
        cancelTransfer(downloadID)
        record.phase = .paused
        record.errorMessage = nil
        record.updatedAt = Date()
        saveContext()
        notify()
        startPendingTransfers()
    }

    /// Resumes a paused download from its partial file (or the preparation
    /// poll when the server was still preparing it).
    func resumeTransfer(_ downloadID: String) async {
        guard let record = storedRecord(downloadID), !isRetired else { return }
        guard record.phase == .paused, !record.isPlayable, !record.pendingDelete else { return }
        retryTasks.removeValue(forKey: downloadID)?.cancel()
        retryAttempts.removeValue(forKey: downloadID)
        record.phase = record.serverStatus == "preparing" ? .preparing : .waiting
        record.errorMessage = nil
        record.updatedAt = Date()
        saveContext()
        notify()
        if record.phase == .preparing {
            startPreparingPollIfNeeded()
        } else {
            startPendingTransfers()
        }
    }

    /// Updates the speed sampler from transfer progress. Only samples at
    /// least 0.2s apart change the rate, and the rate is smoothed so the UI
    /// does not jump between callbacks.
    func updateTransferMetrics(downloadID: String, written: Int64, total: Int64?) {
        let now = Date()
        let totalSize = total ?? storedRecord(downloadID)?.fileSize ?? 0
        guard var metrics = transferMetrics[downloadID] else {
            transferMetrics[downloadID] = DownloadTransferMetrics(
                bytesPerSecond: 0, estimatedSecondsRemaining: nil,
                lastSampleAt: now, lastSampleBytes: written)
            return
        }
        let elapsed = now.timeIntervalSince(metrics.lastSampleAt)
        let delta = written - metrics.lastSampleBytes
        if delta >= 0, elapsed >= 0.2 || (metrics.bytesPerSecond == 0 && elapsed >= 0.05) {
            let instantaneous = Double(delta) / elapsed
            metrics.bytesPerSecond = metrics.bytesPerSecond > 0
                ? metrics.bytesPerSecond * 0.65 + instantaneous * 0.35
                : instantaneous
            metrics.lastSampleAt = now
            metrics.lastSampleBytes = written
        } else if delta < 0 {
            metrics.lastSampleAt = now
            metrics.lastSampleBytes = written
        }
        if metrics.bytesPerSecond > 0, totalSize > written {
            metrics.estimatedSecondsRemaining = Double(totalSize - written) / metrics.bytesPerSecond
        } else {
            metrics.estimatedSecondsRemaining = nil
        }
        transferMetrics[downloadID] = metrics
    }

    func transferMetrics(for downloadID: String) -> DownloadTransferMetrics? {
        transferMetrics[downloadID]
    }

    /// Whole-percent aggregate for the Dock icon: active transfers only, with
    /// unknown sizes (preparing/queued) treated as indeterminate.
    func activeDockPercent() -> Int? {
        let active = records.filter { record in
            guard !record.pendingDelete, !record.isPlayable else { return false }
            if record.phase == .waiting || record.phase == .preparing
                || record.phase == .downloading || record.phase == .paused {
                return true
            }
            return isRetrying(record.downloadID)
        }
        guard !active.isEmpty else { return nil }
        let total = active.reduce(Int64(0)) { $0 + max($1.fileSize, 0) }
        if total > 0 {
            let written = active.reduce(Int64(0)) { $0 + max($1.bytesDownloaded, 0) }
            return Int((Double(written) / Double(total) * 100).rounded())
        }
        let preparations = active.compactMap(\.preparationProgress)
        if !preparations.isEmpty {
            let average = preparations.reduce(0, +) / Double(preparations.count)
            return Int((average * 100).rounded())
        }
        return 0
    }

    nonisolated static func isOutOfSpaceError(_ error: Error) -> Bool {
        if case DownloadFileTransferError.insufficientSpace = error { return true }
        let nsError = error as NSError
        if nsError.domain == NSCocoaErrorDomain, nsError.code == NSFileWriteOutOfSpaceError {
            return true
        }
        if nsError.domain == NSPOSIXErrorDomain, nsError.code == Int(ENOSPC) {
            return true
        }
        return false
    }
}
