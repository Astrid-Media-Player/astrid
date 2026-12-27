//
//  DownloadManager+LocalState.swift
//  Astrid
//
//  Loads the persisted download library rows and owns the verified save path.
//  A failed save rolls the shared context back and refreshes the cached rows
//  so later operations cannot persist partially applied state.
//

import Foundation
import SwiftData

@MainActor
extension DownloadManager {
    private func loadLocalRows() throws {
        let serverURL = serverURL
        let profileID = profileID
        try loadWaits()
        records = try modelContext.fetch(FetchDescriptor<OfflineDownloadRecord>(
            predicate: #Predicate { $0.serverURL == serverURL && $0.profileID == profileID },
            sortBy: [SortDescriptor(\.updatedAt, order: .reverse)]))
        subscriptions = try modelContext.fetch(FetchDescriptor<DownloadSubscriptionRecord>(
            predicate: #Predicate { $0.serverURL == serverURL && $0.profileID == profileID },
            sortBy: [SortDescriptor(\.seriesID, order: .forward)]))
        let progress = try modelContext.fetch(FetchDescriptor<OfflineProgressRecord>(
            predicate: #Predicate { $0.serverURL == serverURL && $0.profileID == profileID }))
        pendingProgressCount = progress.filter(\.pending).count
        let replacements = try modelContext.fetch(FetchDescriptor<DownloadReplacementRecord>(
            predicate: #Predicate { $0.serverURL == serverURL && $0.profileID == profileID },
            sortBy: [SortDescriptor(\.updatedAt, order: .forward)]))
        replacementRecords = Dictionary(
            replacements.map { ($0.downloadID, $0) }, uniquingKeysWith: { _, newest in newest })
        let priorities = try modelContext.fetch(FetchDescriptor<DownloadQueuePriorityRecord>(
            predicate: #Predicate { $0.serverURL == serverURL && $0.profileID == profileID }))
        var priorityMap: [String: Int] = [:]
        for row in priorities { priorityMap[row.downloadID] = row.priority }
        queuePriorities = priorityMap
    }

    func reloadLocal() {
        settledBytes.removeAll()
        do {
            try loadLocalRows()
        } catch {
            AstridPersistenceDiagnostics.recordReadFailure(
                error, operation: "downloads.reload",
                storeURL: AstridPersistence.storeURL(for: modelContext.container))
            lastError = L10n.string("Could not read the local download library.")
            return
        }
        guard prepareStorageDirectory() else { return }
        let liveIDs = Set(records.map(\.downloadID))
        var removedOrphan = false
        for (id, row) in Array(replacementRecords) where !liveIDs.contains(id) {
            replacementRecords.removeValue(forKey: id)
            removeReplacementStaging(row)
            modelContext.delete(row)
            removedOrphan = true
        }
        if removedOrphan, !saveContext() {
            return
        }
        guard recoverInterruptedReplacementsIfNeeded() else { return }
        guard repairLocalFiles() else { return }
        if !didCleanReplacements, !isMovingStorage {
            didCleanReplacements = true
            removeUnreferencedReplacements()
        }
        scheduleWaits()
        startReplacementWorkIfNeeded()
    }

    private func recoverInterruptedReplacementsIfNeeded() -> Bool {
        var recoveredReplacements: [String] = []
        for row in Array(replacementRecords.values) where row.stagingID != nil {
            guard let record = storedRecord(row.downloadID) else { continue }
            if recoverInterruptedReplacement(for: record, row: row) {
                recoveredReplacements.append(row.downloadID)
            }
        }
        guard !recoveredReplacements.isEmpty else { return true }
        guard saveContext() else { return false }
        for downloadID in recoveredReplacements {
            emitQualityOutcome(
                downloadID, outcome: "failed",
                error: L10n.string(
                    "The quality change was interrupted. Your original download is still available."))
        }
        return true
    }

    @discardableResult
    func saveContext() -> Bool {
        guard modelContext.hasChanges else { return true }
        do {
            try saveHandler(modelContext)
            return true
        } catch {
            AstridPersistenceDiagnostics.recordSaveFailure(
                error, operation: "downloads.save",
                storeURL: AstridPersistence.storeURL(for: modelContext.container))
            modelContext.rollback()
            lastError = L10n.string("Could not save the local download library.")
            do {
                try loadLocalRows()
            } catch {
                AstridPersistenceDiagnostics.recordReadFailure(
                    error, operation: "downloads.refreshAfterSaveFailure",
                    storeURL: AstridPersistence.storeURL(for: modelContext.container))
            }
            return false
        }
    }
}
