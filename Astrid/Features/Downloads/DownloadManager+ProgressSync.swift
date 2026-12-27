//
//  DownloadManager+ProgressSync.swift
//  Astrid
//
//  Offline progress queueing, throttled persistence and server reconciliation.
//

import Foundation
import SwiftData

private nonisolated struct QueuedProgressEvent: Hashable {
    let recordID: PersistentIdentifier
    let queuedAt: Date
    let item: DownloadProgressSyncItem

    @MainActor
    init(_ record: OfflineProgressRecord) {
        recordID = record.persistentModelID
        queuedAt = record.queuedAt
        // Silo rejects a batch that names a title twice, so an overtaken event
        // goes first and the current position follows in the next batch.
        item = record.overtakenItem ?? record.currentItem
    }
}

extension OfflineProgressRecord {
    fileprivate var currentItem: DownloadProgressSyncItem {
        DownloadProgressSyncItem(
            mediaItemID: mediaItemID, positionMs: positionMs, durationMs: durationMs, updatedAt: updatedAt)
    }

    fileprivate var overtakenItem: DownloadProgressSyncItem? {
        guard let overtakenPositionMs, let overtakenDurationMs, let overtakenUpdatedAt else { return nil }
        return DownloadProgressSyncItem(
            mediaItemID: mediaItemID, positionMs: overtakenPositionMs,
            durationMs: overtakenDurationMs, updatedAt: overtakenUpdatedAt)
    }

    /// Records a newer position. An unsent event that was further along is kept
    /// with its own time: only Silo knows its watched threshold, so Astrid
    /// cannot tell whether that event finished the title.
    func advance(positionMs newPositionMs: Int, durationMs newDurationMs: Int) {
        if pending, positionMs > max(newPositionMs, overtakenPositionMs ?? 0) {
            setOvertaken(currentItem)
        } else if let overtakenPositionMs, newPositionMs >= overtakenPositionMs {
            setOvertaken(nil)
        }
        positionMs = newPositionMs
        durationMs = newDurationMs
        updatedAt = DownloadManager.timestamp(Date())
    }

    /// Settles the event that was sent. The row stays pending while its current
    /// position still has to follow an overtaken event.
    fileprivate func resolveSentEvent() {
        if overtakenItem != nil {
            setOvertaken(nil)
        } else {
            pending = false
        }
    }

    private func setOvertaken(_ item: DownloadProgressSyncItem?) {
        overtakenPositionMs = item?.positionMs
        overtakenDurationMs = item?.durationMs
        overtakenUpdatedAt = item?.updatedAt
    }
}

@MainActor
extension DownloadManager {
        // MARK: - Offline progress

        /// Queues a progress write from local playback. Coalesced by item and
        /// throttled: ordinary samples update the managed row and persist/flush at
        /// most twice a second, while a stop/final sample or a reconnect saves and
        /// flushes immediately. `pendingProgressCount` only notifies the bridge
        /// when it changes, so playback does not stream library events.
        func queueProgress(
            mediaItemID: String, positionSeconds: Double, durationSeconds: Double,
            immediate: Bool = false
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
                    error, operation: "downloads.queueProgress",
                    storeURL: AstridPersistence.storeURL(for: modelContext.container))
                return
            }
            if let record = existing {
                record.advance(positionMs: positionMs, durationMs: durationMs)
                record.queuedAt = Date()
                record.pending = true
            } else {
                modelContext.insert(OfflineProgressRecord(
                    serverURL: serverURL, profileID: profileID, mediaItemID: mediaItemID,
                    positionMs: positionMs, durationMs: durationMs,
                    updatedAt: Self.timestamp(Date())))
            }
            let now = Date()
            let lastSaved = progressSavedAt[mediaItemID]
            if immediate {
                progressSaveTask?.cancel()
                progressSaveTask = nil
                persistQueuedProgress(mediaItemID: mediaItemID)
                flushOfflineProgress()
            } else if lastSaved == nil || now.timeIntervalSince(lastSaved ?? .distantPast) >= 0.5 {
                persistQueuedProgress(mediaItemID: mediaItemID)
                if now.timeIntervalSince(lastProgressFlushAt) >= 0.5 {
                    flushOfflineProgress()
                }
            } else if progressSaveTask == nil {
                progressSaveTask = Task { [weak self] in
                    do {
                        try await Task.sleep(for: .milliseconds(500))
                    } catch {
                        return
                    }
                    guard let self, !self.isRetired else { return }
                    self.progressSaveTask = nil
                    self.persistQueuedProgress(mediaItemID: mediaItemID)
                    self.flushOfflineProgress()
                }
            }
        }

        private func persistQueuedProgress(mediaItemID: String) {
            guard saveContext() else { return }
            progressSavedAt[mediaItemID] = Date()
            let serverURL = serverURL
            let profileID = profileID
            let stored: [OfflineProgressRecord]
            do {
                stored = try modelContext.fetch(FetchDescriptor<OfflineProgressRecord>(
                    predicate: #Predicate { $0.serverURL == serverURL && $0.profileID == profileID }))
            } catch {
                AstridPersistenceDiagnostics.recordReadFailure(
                    error, operation: "downloads.persistQueuedProgress",
                    storeURL: AstridPersistence.storeURL(for: modelContext.container))
                return
            }
            let newCount = stored.filter(\.pending).count
            if newCount != pendingProgressCount {
                pendingProgressCount = newCount
                notify()
            }
        }

        func flushOfflineProgress() {
            guard !isRetired else { return }
            guard saveContext(), let count = pendingProgressRowCount() else { return }
            pendingProgressCount = count
            guard count > 0, progressTask == nil, serverAvailable() else { return }
            lastProgressFlushAt = Date()
            progressTask = Task { [weak self] in
                await self?.runProgressFlush()
                self?.progressTask = nil
            }
        }

        private func pendingProgressRowCount() -> Int? {
            do {
                return try modelContext.fetchCount(pendingProgressDescriptor())
            } catch {
                AstridPersistenceDiagnostics.recordReadFailure(
                    error, operation: "downloads.flushOfflineProgress",
                    storeURL: AstridPersistence.storeURL(for: modelContext.container))
                return nil
            }
        }

        private func pendingProgressDescriptor() -> FetchDescriptor<OfflineProgressRecord> {
            let serverURL = serverURL
            let profileID = profileID
            return FetchDescriptor(
                predicate: #Predicate { $0.serverURL == serverURL && $0.profileID == profileID && $0.pending },
                sortBy: [SortDescriptor(\.queuedAt, order: .forward)])
        }

        private func pendingProgressRows() -> [OfflineProgressRecord]? {
            do {
                return try modelContext.fetch(pendingProgressDescriptor())
            } catch {
                AstridPersistenceDiagnostics.recordReadFailure(
                    error, operation: "downloads.runProgressFlush",
                    storeURL: AstridPersistence.storeURL(for: modelContext.container))
                return nil
            }
        }

        private func runProgressFlush() async {
            guard var queued = pendingProgressRows() else { return }
            // Each event gets one attempt per flush. A transient failure stays
            // queued for the next trigger, while later batches can still drain.
            var attempted: Set<QueuedProgressEvent> = []
            while !Task.isCancelled, !isRetired, serverAvailable() {
                let sent = Array(queued.lazy.map { QueuedProgressEvent($0) }
                    .filter { !attempted.contains($0) }.prefix(100))
                guard !sent.isEmpty, let scope = await scope(), scope.profileID == profileID,
                      scope.baseURL.absoluteString == serverURL, !Task.isCancelled,
                      !isRetired, serverAvailable() else { return }
                attempted.formUnion(sent)
                lastProgressFlushAt = Date()
                let response: DownloadProgressSyncResponse
                do {
                    response = try await service.syncDownloadProgress(sent.map(\.item), scope: scope)
                } catch {
                    // The queue stays for the next reconnect, foreground or sync.
                    return
                }
                guard !Task.isCancelled, !isRetired, let current = pendingProgressRows() else { return }
                applyProgressResults(response.items, sent: sent, current: current)
                guard saveContext() else { return }
                queued = current.filter(\.pending)
                if queued.count != pendingProgressCount {
                    pendingProgressCount = queued.count
                    notify()
                }
            }
        }

        private func applyProgressResults(
            _ results: [DownloadProgressSyncResult], sent: [QueuedProgressEvent], current: [OfflineProgressRecord]
        ) {
            let resultsByIndex = Dictionary(grouping: results, by: \.index)
            let currentByID = Dictionary(uniqueKeysWithValues: current.map { ($0.persistentModelID, $0) })
            for (index, event) in sent.enumerated() {
                guard let matching = resultsByIndex[index], matching.count == 1, let result = matching.first,
                      result.mediaItemID == event.item.mediaItemID, result.resolvesQueuedEvent,
                      let record = currentByID[event.recordID], QueuedProgressEvent(record) == event else { continue }
                // A rejected upload still leaves a resume point for local playback.
                record.resolveSentEvent()
            }
        }

        /// Silo's `429 rate_limited` carries the specific restriction in the
        /// problem detail: `concurrent download limit reached` or
        /// `download period limit reached`. Registry/subscription reads must not
        /// claim a download quota was hit; operations that create or fetch media
        /// surface the precise, actionable restriction.
        nonisolated static func rateLimitMessage(
            for problem: SiloProblem, context: ErrorContext
        ) -> String {
            let detail = (problem.detail + " " + problem.explanation).lowercased()
            let isConcurrent = detail.contains("concurrent")
            let isPeriod = detail.contains("period") || detail.contains("quota")
            guard context == .create || context == .transfer || context == .qualityChange else {
                return L10n.string("The server is busy right now. Try again shortly.")
            }
            if isConcurrent {
                return L10n.string(
                    "The server is already preparing the maximum number of downloads. "
                        + "Wait for existing downloads to finish, then try again.")
            }
            if isPeriod {
                return L10n.string("This account has reached its download limit for now. Try again later.")
            }
            return L10n.string("The server is limiting downloads right now. Try again shortly.")
        }

        nonisolated static func timestamp(_ date: Date) -> String {
            date.iso8601Milliseconds
        }

        nonisolated enum ErrorContext {
            case create, transfer, qualityChange, registry, subscription, general
        }

        nonisolated static func message(
            for error: Error, context: ErrorContext = .general
        ) -> String {
            if isOutOfSpaceError(error) {
                return L10n.string(
                    "Not enough disk space to download this item. Free up some space and try again.")
            }
            if case DownloadFileTransferError.corrupted = error {
                return L10n.string("The downloaded file was damaged. Download it again.")
            }
            if case SiloAPIError.problem(let problem) = error {
                return problemMessage(for: problem, context: context)
            }
            if case SiloAPIError.network = error {
                return L10n.string("Astrid couldn't reach the server.")
            }
            return L10n.string("The download request failed.")
        }

        private nonisolated static func problemMessage(
            for problem: SiloProblem, context: ErrorContext
        ) -> String {
            switch problem.status {
            case 429:
                return rateLimitMessage(for: problem, context: context)
            case 409 where context == .qualityChange:
                return L10n.string(
                    "This download changed on the server. Refresh the library and try again.")
            case 403:
                return L10n.string("This profile is not allowed to download that.")
            case 404:
                return L10n.string("That item is no longer available for this profile.")
            case 501:
                return L10n.string("The server cannot prepare the selected quality for this item.")
            case 503:
                return L10n.string(
                    "The server's download service is temporarily unavailable. Try again shortly.")
            default:
                return problem.explanation.isEmpty
                    ? L10n.string("The server refused the download request.")
                    : problem.explanation
            }
        }
    }
