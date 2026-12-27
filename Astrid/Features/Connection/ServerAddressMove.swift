//
//  ServerAddressMove.swift
//  Astrid
//
//  Local rows are scoped by server address. When a person corrects the address
//  of a saved server, its rows follow in the same save.
//

import Foundation
import SwiftData

@MainActor
enum ServerAddressMove {
    /// Re-scopes everything stored for `old` to `new`; the caller saves. A row
    /// already stored for the new address stays as it is.
    static func carryLocalData(from old: String, to new: String, in context: ModelContext) throws {
        try carryProgress(from: old, to: new, in: context)
        try carry(\OfflineDownloadRecord.serverURL, from: old, to: new, in: context) { [$0.profileID, $0.downloadID] }
        try carry(\DownloadReplacementRecord.serverURL, from: old, to: new, in: context) { [$0.profileID, $0.downloadID] }
        try carry(\DownloadQueuePriorityRecord.serverURL, from: old, to: new, in: context) { [$0.profileID, $0.downloadID] }
        try carry(\DownloadSubscriptionRecord.serverURL, from: old, to: new, in: context) { [$0.profileID, $0.subscriptionID] }
        try carry(\DownloadWaitRecord.serverURL, from: old, to: new, in: context) { [$0.profileID, $0.key] }
        try carry(\SubtitleDelay.server, from: old, to: new, in: context) { [$0.profile, $0.item] }
        try carry(\EpisodeAudio.server, from: old, to: new, in: context) { [$0.profile, $0.episode, String($0.file)] }
    }

    private static func carry<Row: PersistentModel>(
        _ server: ReferenceWritableKeyPath<Row, String>, from old: String, to new: String,
        in context: ModelContext, identity: (Row) -> [String]
    ) throws {
        let rows = try context.fetch(FetchDescriptor<Row>())
        let taken = Set(rows.filter { $0[keyPath: server] == new }.map(identity))
        for row in rows where row[keyPath: server] == old && !taken.contains(identity(row)) {
            row[keyPath: server] = new
        }
    }

    /// A position watched offline may not have reached Silo yet, so where both
    /// addresses hold one the newer wins.
    private static func carryProgress(from old: String, to new: String, in context: ModelContext) throws {
        let rows = try context.fetch(FetchDescriptor<OfflineProgressRecord>())
        for row in rows where row.serverURL == old {
            guard let existing = rows.first(where: {
                $0.serverURL == new && $0.profileID == row.profileID && $0.mediaItemID == row.mediaItemID
            }) else {
                row.serverURL = new
                continue
            }
            guard row.queuedAt > existing.queuedAt else { continue }
            existing.positionMs = row.positionMs
            existing.durationMs = row.durationMs
            existing.updatedAt = row.updatedAt
            existing.queuedAt = row.queuedAt
            existing.pending = row.pending
            existing.overtakenPositionMs = row.overtakenPositionMs
            existing.overtakenDurationMs = row.overtakenDurationMs
            existing.overtakenUpdatedAt = row.overtakenUpdatedAt
        }
    }
}

/// The addresses a server had before. Download folders are named after the
/// address, and the drive holding them may be away when it changes, so the
/// library looks for them under the earlier names whenever it loads.
nonisolated struct ServerAddressHistory: @unchecked Sendable {
    static let key = "astrid.serverAddressHistory.v1"

    var defaults: UserDefaults = .standard

    func previousAddresses(of address: String) -> [String] {
        all[address] ?? []
    }

    func record(_ old: String, replacedBy new: String) {
        var history = all
        var seen: Set<String> = [new]
        history[new] = ([old] + previousAddresses(of: old) + previousAddresses(of: new))
            .filter { seen.insert($0).inserted }
        defaults.set(history, forKey: Self.key)
    }

    private var all: [String: [String]] {
        defaults.dictionary(forKey: Self.key) as? [String: [String]] ?? [:]
    }
}
