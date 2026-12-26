//  DownloadManager+Limits.swift
//  Astrid

import Foundation
import SwiftData

/// Only a definite refusal can enqueue a POST. Never persist an authenticated request.
nonisolated enum DeferredDownload: Codable {
    case create(DownloadCreateCommand, batchID: String?, cursor: String?)
    case quality(id: String, title: String, quality: String, revision: Int)
    case file(prepare: Bool)
    case replacement

    var title: String? {
        switch self {
        case .create(let command, _, _): command.facts.title
        case .quality(_, let title, _, _): title
        default: nil
        }
    }
}

extension DownloadWaitRecord {
    var operation: DeferredDownload? {
        payload.flatMap { try? JSONDecoder().decode(DeferredDownload.self, from: $0) }
    }

    var reason: String {
        L10n.string("Account download limit reached. Retrying {time}.", arguments: [
            "time": retryAt.formatted(date: .abbreviated, time: .standard)
        ])
    }
}

@MainActor
extension DownloadManager {
    func hasQueuedCreate(_ command: DownloadCreateCommand) -> Bool {
        waits.values.contains { wait in
            guard case .create(let pending, _, _) = wait.operation else { return false }
            return command.createKey == pending.createKey
        }
    }

    func queuedQuality(_ id: String) -> DownloadWaitRecord? {
        waits.values.first { wait in
            guard case .quality(let target, _, _, _) = wait.operation else { return false }
            return id == target
        }
    }

    func loadWaits() throws {
        let serverURL = serverURL
        let profileID = profileID
        let rows = try modelContext.fetch(FetchDescriptor<DownloadWaitRecord>(
            predicate: #Predicate { $0.serverURL == serverURL && $0.profileID == profileID }))
        waits = Dictionary(uniqueKeysWithValues: rows.map { ($0.key, $0) })
    }

    @discardableResult
    func enqueueWait(_ operation: DeferredDownload, limit: DownloadRateLimit, key: String = UUID().uuidString) -> Bool {
        do {
            let payload = try JSONEncoder().encode(operation)
            let date = Date().addingTimeInterval(Double(limit.seconds))
            waitTasks.removeValue(forKey: key)?.cancel()
            if let row = waits[key] {
                row.retryAt = date
                row.payload = payload
            } else {
                let row = DownloadWaitRecord(
                    serverURL: serverURL, profileID: profileID, key: key, retryAt: date, payload: payload)
                modelContext.insert(row)
                waits[key] = row
            }
            guard saveContext() else { return false }
            scheduleWaits()
            notify()
            return true
        } catch {
            lastError = L10n.string("Could not save the local download library.")
            return false
        }
    }

    func removeWait(_ key: String) {
        waitTasks.removeValue(forKey: key)?.cancel()
        if let row = waits.removeValue(forKey: key) { modelContext.delete(row) }
    }

    func scheduleWaits() {
        guard !isRetired, isStorageAvailable, serverAvailable() else { return }
        for (key, row) in waits where waitTasks[key] == nil {
            let delay = max(0, row.retryAt.timeIntervalSinceNow)
            waitTasks[key] = Task { [weak self] in
                do {
                    try await Task.sleep(for: .seconds(min(delay, 86400)))
                } catch { return }
                guard !Task.isCancelled, let self else { return }
                self.waitTasks[key] = nil
                await self.resumeWait(key)
            }
        }
    }

    func resumeWait(_ key: String) async {
        guard canResumeWaits, let due = waits[key] else { return }
        guard due.retryAt <= Date() else {
            scheduleWaits()
            return
        }
        // Nothing has been sent yet, so an unreadable session or capability,
        // such as just after wake, must not cost the viewer the request.
        let isReady = await canReachServer()
        guard canResumeWaits, let row = waits[key], row.retryAt <= Date() else { return }
        guard isReady else {
            row.retryAt = Date().addingTimeInterval(30)
            saveContext()
            scheduleWaits()
            notify()
            return
        }
        let operation = row.operation
        // Consume before dispatch. A crash or lost response must never replay a creation.
        removeWait(key)
        guard saveContext() else { notify(); return }
        notify()
        do {
            try await resume(operation, key: key)
        } catch let failure as DownloadActionFailure {
            lastError = failure.message
        } catch {
            lastError = Self.message(for: error, context: .create)
        }
        saveContext()
        notify()
    }

    private var canResumeWaits: Bool {
        !isRetired && isStorageAvailable && serverAvailable()
    }

    private func canReachServer() async -> Bool {
        guard await scope() != nil else { return false }
        return await capability() != nil
    }

    private func resume(_ operation: DeferredDownload?, key: String) async throws {
        switch operation {
        case .create(let command, let batchID, let cursor):
            guard pendingCreateKeys.insert(command.createKey).inserted else { return }
            defer { pendingCreateKeys.remove(command.createKey) }
            _ = try await createOnServer(command, reDownloaded: [], batchID: batchID, cursor: cursor)
        case .quality(let id, _, let quality, let revision):
            guard let record = storedRecord(id),
                  (replacementRecord(for: record)?.snapshot?.revision ?? record.revision) == revision else { return }
            try await changeQuality(downloadID: id, to: quality)
        case .file(let prepare):
            await resumeFile(key, prepare: prepare)
        case .replacement:
            replacementRecords[key]?.errorMessage = nil
            startReplacementWorkIfNeeded()
        case nil:
            lastError = L10n.string("Could not read the local download library.")
        }
    }

    private func resumeFile(_ downloadID: String, prepare: Bool) async {
        guard let record = storedRecord(downloadID), record.phase == .waiting, !record.pendingDelete else { return }
        record.errorMessage = nil
        if prepare { await prepareAgain(record) }
        startPendingTransfers()
    }
}
