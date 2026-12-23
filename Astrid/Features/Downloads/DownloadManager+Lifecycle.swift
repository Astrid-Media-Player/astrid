//
//  DownloadManager+Lifecycle.swift
//  Astrid
//
//  Sleep, wake and termination handling for queued and active transfers.
//

import Foundation
import SwiftData

@MainActor
extension DownloadManager {
    /// Persists in-memory progress and queues an offline-progress flush before
    /// the Mac sleeps. Active URLSession transfers are left alone: macOS may
    /// keep or fail them, and failed ones return through the normal retry path.
    func prepareForSleep() {
        guard !isRetired else { return }
        progressSaveTask?.cancel()
        progressSaveTask = nil
        saveContext()
        flushOfflineProgress()
    }

    /// After wake, bring pending automatic retries forward, repair local rows,
    /// start queued transfers and reconcile both the registry and offline
    /// progress. Network failures during sleep become immediate attempts
    /// instead of waiting out the remaining backoff.
    func handleWake() {
        guard !isRetired else { return }
        saveContext()
        for id in Array(retryTasks.keys) {
            guard let record = storedRecord(id), record.phase == .failed, !record.isPlayable else {
                continue
            }
            retryTasks.removeValue(forKey: id)?.cancel()
            record.phase = .waiting
            record.errorMessage = nil
            record.updatedAt = Date()
        }
        guard saveContext() else {
            notify()
            return
        }
        reloadLocal()
        startPendingTransfers()
        sync()
        flushOfflineProgress()
        notify()
    }

    /// Saves state before the app exits; unfinished rows resume from their
    /// partial files on the next launch.
    func prepareForTermination() {
        guard !isRetired else { return }
        progressSaveTask?.cancel()
        progressSaveTask = nil
        saveContext()
        flushOfflineProgress()
    }
}
