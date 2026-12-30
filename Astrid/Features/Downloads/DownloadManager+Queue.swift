//
//  DownloadManager+Queue.swift
//  Astrid
//
//  Controlled concurrent transfers, pause/resume, transfer speed and ETA
//  sampling, and the aggregate progress used by the Dock indicator.
//

import Foundation
import SwiftData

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
        guard !isRetired, !awaitingRegistryRefresh, canChangeFiles, serverAvailable(), !isHeldForNetwork else { return }
        let waiting = orderedQueue()
        for record in waiting {
            guard transferTasks.count < maxConcurrentTransfers else { break }
            startTransferTask(record.downloadID)
        }
    }

    func cancelTransfer(_ downloadID: String, preserveWait: Bool = false) {
        if !preserveWait { removeWait(downloadID) }
        transferTasks[downloadID]?.cancel()
        retryTasks.removeValue(forKey: downloadID)?.cancel()
        retryAttempts.removeValue(forKey: downloadID)
        transferMetrics.removeValue(forKey: downloadID)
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
        guard !isRetired, canChangeFiles, serverAvailable(), !isHeldForNetwork,
              transferTasks[downloadID] == nil else { return }
        guard let record = storedRecord(downloadID),
              waits[downloadID] == nil, record.phase == .waiting, record.serverStatus != "preparing" else { return }
        transferTasks[downloadID] = Task { [weak self] in
            let wasPlayable = self?.storedRecord(downloadID)?.isPlayable == true
            await self?.runTransfer(downloadID)
            guard let self else { return }
            self.noteOutcome(of: downloadID, wasPlayable: wasPlayable)
            self.transferTasks[downloadID] = nil
            self.transferMetrics.removeValue(forKey: downloadID)
            self.startPendingTransfers()
            self.settleIfIdle()
        }
    }

    /// A failure that Astrid will retry by itself is not an outcome yet.
    private func noteOutcome(of downloadID: String, wasPlayable: Bool) {
        guard let record = storedRecord(downloadID) else { return }
        if record.isPlayable {
            if !wasPlayable { outcomes.finished += 1 }
        } else if record.phase == .failed, !isRetrying(downloadID) {
            outcomes.failed += 1
        }
    }

    private func settleIfIdle() {
        guard transferTasks.isEmpty, !isRetired, !outcomes.isEmpty else { return }
        let ended = outcomes
        outcomes = DownloadOutcomes()
        onSettled?(ended)
    }

    /// Stops running transfers and queues them again with their partial files.
    func returnTransfersToQueue() {
        for id in Array(transferTasks.keys) {
            guard let record = storedRecord(id), !record.isPlayable else { continue }
            cancelTransfer(id, preserveWait: true)
            if record.phase == .downloading { record.phase = .waiting }
            record.updatedAt = Date()
        }
        // Each clears its own entry once it has stopped writing.
        replacementTasks.values.forEach { $0.cancel() }
        saveContext()
    }

    func resumeAfterHold() {
        startPendingTransfers()
        startReplacementWorkIfNeeded()
    }

    /// Waiting rows in the order the scheduler will start them: explicit
    /// priority first, then creation order.
    func orderedQueue() -> [OfflineDownloadRecord] {
        records
            .filter { waits[$0.downloadID] == nil && $0.phase == .waiting && $0.serverStatus != "preparing" }
            .sorted { left, right in
                let leftPriority = queuePriorities[left.downloadID] ?? Int.max
                let rightPriority = queuePriorities[right.downloadID] ?? Int.max
                if leftPriority != rightPriority { return leftPriority < rightPriority }
                return left.createdAt < right.createdAt
            }
    }

    /// One-based queue positions for waiting rows, used by the UI to show
    /// "Queued · Next" and enable the priority action.
    func queuePositions() -> [String: Int] {
        var positions: [String: Int] = [:]
        for (index, record) in orderedQueue().enumerated() {
            positions[record.downloadID] = index + 1
        }
        return positions
    }

    /// Moves a waiting row to the front of the queue. If a slot is free the
    /// controller starts it; otherwise it starts as soon as one frees.
    func prioritizeTransfer(_ downloadID: String) {
        guard !isRetired, let record = storedRecord(downloadID),
              record.phase == .waiting, !record.isPlayable, !record.pendingDelete else { return }
        let lowest = queuePriorities.values.min() ?? 0
        let priority = lowest - 1
        guard setQueuePriority(priority, downloadID: downloadID) else {
            notify()
            return
        }
        record.updatedAt = Date()
        saveContext()
        notify()
        startPendingTransfers()
    }

    /// Writes one priority row in SwiftData and the in-memory lookup.
    @discardableResult
    func setQueuePriority(_ priority: Int?, downloadID: String) -> Bool {
        let serverURL = serverURL
        let profileID = profileID
        let descriptor = FetchDescriptor<DownloadQueuePriorityRecord>(
            predicate: #Predicate {
                $0.serverURL == serverURL && $0.profileID == profileID
                    && $0.downloadID == downloadID
            })
        let existing: DownloadQueuePriorityRecord?
        do {
            existing = try modelContext.fetch(descriptor).first
        } catch {
            AstridPersistenceDiagnostics.recordReadFailure(
                error, operation: "downloads.setQueuePriority",
                storeURL: AstridPersistence.storeURL(for: modelContext.container))
            return false
        }
        guard let priority else {
            queuePriorities.removeValue(forKey: downloadID)
            if let row = existing {
                modelContext.delete(row)
            }
            return true
        }
        queuePriorities[downloadID] = priority
        if let row = existing {
            row.priority = priority
        } else {
            modelContext.insert(DownloadQueuePriorityRecord(
                serverURL: serverURL, profileID: profileID, downloadID: downloadID,
                priority: priority))
        }
        return true
    }

    /// Pauses every active, queued or automatically retrying transfer while
    /// keeping partial files. Used by the global Pause all action.
    func pauseAllDownloads() async {
        guard !isRetired else { return }
        var changed = false
        for record in records where !record.isPlayable && !record.pendingDelete {
            let pausable = record.phase == .waiting || record.phase == .preparing
                || record.phase == .downloading
                || (record.phase == .failed && isRetrying(record.downloadID))
            guard pausable else { continue }
            cancelTransfer(record.downloadID, preserveWait: true)
            record.phase = .paused
            record.errorMessage = nil
            record.updatedAt = Date()
            changed = true
        }
        guard changed else { return }
        saveContext()
        notify()
        startPendingTransfers()
    }

    /// Resumes every paused transfer, keeping the concurrency cap: only the
    /// first two queued transfers start immediately.
    func resumeAllDownloads() async {
        guard !isRetired else { return }
        var changed = false
        for record in records where record.phase == .paused && !record.isPlayable && !record.pendingDelete {
            record.phase = record.serverStatus == "preparing" ? .preparing : .waiting
            record.errorMessage = nil
            record.updatedAt = Date()
            changed = true
        }
        guard changed else { return }
        saveContext()
        notify()
        startPreparingPollIfNeeded()
        startPendingTransfers()
    }

    /// Pauses an active or queued transfer, keeping partial bytes and the
    /// server entry. A paused row is not restarted by reconciliation.
    func pauseTransfer(_ downloadID: String) async {
        guard let record = storedRecord(downloadID), !isRetired else { return }
        guard !record.isPlayable, !record.pendingDelete,
              record.phase == .waiting || record.phase == .preparing || record.phase == .downloading
        else { return }
        cancelTransfer(downloadID, preserveWait: true)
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

    /// Saves and reports transfer progress, at most twice a second however many
    /// transfers are running. A finished transfer is reported at once.
    func reportProgress(isComplete: Bool) {
        let now = Date()
        guard isComplete || now.timeIntervalSince(lastProgressNotify) >= 0.5 else { return }
        lastProgressNotify = now
        _ = saveContext()
        notify()
    }

    /// Free space to show beside the library. macOS answers through another
    /// process, so it is measured off the main actor, at most every ten seconds,
    /// and a new amount is reported when it arrives.
    func reportedDiskBytes() -> Int64? {
        if let availableDiskBytesProvider { return availableDiskBytesProvider() }
        guard freeSpaceTask == nil, !isRetired, Date().timeIntervalSince(freeSpace.readAt) >= 10
        else { return freeSpace.bytes }
        let store = store
        freeSpaceTask = Task { [weak self] in
            let bytes = await Task.detached(priority: .utility) { store.availableCapacityBytes() }.value
            guard let self, !Task.isCancelled else { return }
            self.freeSpaceTask = nil
            let isNew = bytes != self.freeSpace.bytes
            self.freeSpace = (bytes, Date())
            if isNew { self.notify() }
        }
        return freeSpace.bytes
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
        if nsError.domain == NSPOSIXErrorDomain,
           nsError.code == Int(ENOSPC) || nsError.code == Int(EDQUOT) {
            return true
        }
        // FileHandle wraps the POSIX reason in a general Cocoa write error.
        return (nsError.userInfo[NSUnderlyingErrorKey] as? any Error).map(isOutOfSpaceError) ?? false
    }
}
