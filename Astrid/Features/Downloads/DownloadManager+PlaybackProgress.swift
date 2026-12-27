//
//  DownloadManager+PlaybackProgress.swift
//  Astrid
//
//  Shared progress between downloaded and streamed playback: local playback
//  queues progress for server reconciliation, while streamed playback mirrors
//  its position into the same local row so the downloaded copy resumes from
//  the same place and watched state.
//

import Foundation
import SwiftData

nonisolated struct LocalPlaybackProgress: Equatable, Sendable {
    let mediaItemID: String
    let positionSeconds: Double
    let durationSeconds: Double
    let updatedAt: String
    let pending: Bool

    /// The saved resume point using the shared resume rule (after the start
    /// grace and before the ending threshold).
    var savedResumePosition: Double? {
        PlaybackResumePoint.position(
            positionSeconds, duration: durationSeconds > 0 ? durationSeconds : nil)
    }

    var isComplete: Bool {
        guard durationSeconds > 0 else { return false }
        return positionSeconds >= durationSeconds - 5
    }
}

@MainActor
extension DownloadManager {
    func localResumePosition(mediaItemID: String, duration: Double) -> Double {
        let serverURL = serverURL
        let profileID = profileID
        let descriptor = FetchDescriptor<OfflineProgressRecord>(
            predicate: #Predicate {
                $0.serverURL == serverURL && $0.profileID == profileID && $0.mediaItemID == mediaItemID
            })
        let row: OfflineProgressRecord?
        do {
            row = try modelContext.fetch(descriptor).first
        } catch {
            AstridPersistenceDiagnostics.recordReadFailure(
                error, operation: "downloads.localResumePosition",
                storeURL: AstridPersistence.storeURL(for: modelContext.container))
            return 0
        }
        guard let row else { return 0 }
        let savedDuration = row.durationMs > 0 ? Double(row.durationMs) / 1000 : duration
        let position = Double(row.positionMs) / 1000
        return PlaybackResumePoint.position(position, duration: savedDuration) ?? 0
    }

    func localProgress(for mediaItemID: String) -> LocalPlaybackProgress? {
        let serverURL = serverURL
        let profileID = profileID
        let descriptor = FetchDescriptor<OfflineProgressRecord>(
            predicate: #Predicate {
                $0.serverURL == serverURL && $0.profileID == profileID && $0.mediaItemID == mediaItemID
            })
        let row: OfflineProgressRecord?
        do {
            row = try modelContext.fetch(descriptor).first
        } catch {
            AstridPersistenceDiagnostics.recordReadFailure(
                error, operation: "downloads.localProgress",
                storeURL: AstridPersistence.storeURL(for: modelContext.container))
            return nil
        }
        guard let row else { return nil }
        return LocalPlaybackProgress(
            mediaItemID: row.mediaItemID,
            positionSeconds: Double(row.positionMs) / 1000,
            durationSeconds: Double(row.durationMs) / 1000,
            updatedAt: row.updatedAt,
            pending: row.pending)
    }

    /// Waits briefly for the final local progress write to reconcile before
    /// the playback surface refreshes, so watched/Continue Watching state is
    /// not re-read from the server before the last position lands. A bounded
    /// wait means a stalled connection can never hold the stop UI open.
    func flushPendingProgressForStop(timeout: Duration = .milliseconds(1500)) async {
        flushOfflineProgress()
        guard let task = progressTask else { return }
        await withTaskGroup(of: Void.self) { group in
            group.addTask { await task.value }
            group.addTask { try? await Task.sleep(for: timeout) }
            await group.next()
            group.cancelAll()
        }
    }

    /// Mirrors a streamed playback position into the local progress row so
    /// switching to the downloaded copy resumes at the same point. Does not
    /// queue a redundant `syncProgress` write: streamed progress is reported
    /// through the playback session itself. An already pending local write
    /// keeps its pending flag so the newer position still reconciles.
    func mirrorPlaybackProgress(
        mediaItemID: String, positionSeconds: Double, durationSeconds: Double
    ) {
        guard !isRetired else { return }
        let positionMs = max(0, Int(saturating: (positionSeconds * 1000).rounded()))
        let durationMs = max(0, Int(saturating: (durationSeconds * 1000).rounded()))
        let serverURL = serverURL
        let profileID = profileID
        let descriptor = FetchDescriptor<OfflineProgressRecord>(
            predicate: #Predicate {
                $0.serverURL == serverURL && $0.profileID == profileID && $0.mediaItemID == mediaItemID
            })
        let existing: OfflineProgressRecord?
        do {
            existing = try modelContext.fetch(descriptor).first
        } catch {
            AstridPersistenceDiagnostics.recordReadFailure(
                error, operation: "downloads.mirrorPlaybackProgress",
                storeURL: AstridPersistence.storeURL(for: modelContext.container))
            return
        }
        if let record = existing {
            record.positionMs = positionMs
            record.durationMs = durationMs
            record.updatedAt = Self.timestamp(Date())
            if record.pending { record.queuedAt = Date() }
        } else {
            let record = OfflineProgressRecord(
                serverURL: serverURL, profileID: profileID, mediaItemID: mediaItemID,
                positionMs: positionMs, durationMs: durationMs,
                updatedAt: Self.timestamp(Date()))
            record.pending = false
            modelContext.insert(record)
        }
        if !saveContext() {
            notify()
        }
    }
}
