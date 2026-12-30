//
//  DownloadManager+Subscriptions.swift
//  Astrid
//
//  Device-scoped series monitors: list reconciliation, sync, and create,
//  patch and delete with `If-Match` validators.
//

import Foundation
import SwiftData

nonisolated struct DownloadSubscriptionCreateCommand: Equatable, Sendable {
    let seriesID: String
    let seriesTitle: String?
    let mode: String
    let seasonNumbers: [Int]
    let deleteWatched: Bool
    let maxStorageBytes: Int64
    let quality: String?
}

nonisolated struct DownloadSubscriptionUpdateCommand: Equatable, Sendable {
    let subscriptionID: String
    let mode: String?
    let seasonNumbers: [Int]?
    let deleteWatched: Bool?
    let maxStorageBytes: Int64?
    let quality: String?
    let active: Bool?
}

@MainActor
extension DownloadManager {
    /// Starts a subscription reconciliation when the capability allows it.
    /// Called on app/profile open, foreground and reconnect — not on every
    /// registry poll.
    func syncSubscriptionsIfNeeded() {
        guard !isRetired, serverAvailable(), subscriptionSyncTask == nil else { return }
        subscriptionSyncTask = Task { [weak self] in
            await self?.runSubscriptionSync()
            self?.subscriptionSyncTask = nil
        }
    }

    private func runSubscriptionSync() async {
        guard let scope = await scope(), let policy = await capability() else { return }
        guard policy.refusal == nil, policy.capability.subscriptionReads == true,
              policy.capability.boundedSubscriptionSync == true else { return }
        do {
            let list = try await allSubscriptions(scope)
            let ids = Set(list.map(\.id))
            for subscription in list { upsertSubscription(subscription) }
            for record in subscriptions where !ids.contains(record.subscriptionID) {
                modelContext.delete(record)
            }
            guard saveContext() else {
                notify()
                return
            }
            reloadLocal()
            var registered = 0
            for record in subscriptions where record.active {
                registered += await syncSubscriptionPages(record, scope: scope)
            }
            guard saveContext() else {
                notify()
                return
            }
            reloadLocal()
            notify()
            if registered > 0 { sync() }
        } catch {
            lastError = Self.message(for: error, context: .subscription)
            notify()
        }
    }

    private func allSubscriptions(_ scope: ProfileScope) async throws -> [DownloadSubscription] {
        var items: [DownloadSubscription] = []
        var cursor: String?
        var seen = Set<String>()
        repeat {
            let page = try await service.listDownloadSubscriptions(scope: scope, cursor: cursor)
            items.append(contentsOf: page.items)
            guard page.page.hasMore else { break }
            // Monitors absent from the list are removed locally.
            guard let next = page.page.nextCursor, !next.isEmpty, seen.insert(next).inserted else {
                throw IncompleteDownloadListing()
            }
            cursor = next
        } while cursor != nil
        return items
    }

    private func upsertSubscription(_ subscription: DownloadSubscription) -> DownloadSubscriptionRecord {
        if let existing = subscriptions.first(where: { $0.subscriptionID == subscription.id }) {
            existing.apply(subscription)
            return existing
        }
        let record = DownloadSubscriptionRecord(
            serverURL: serverURL, profileID: profileID, subscription: subscription)
        modelContext.insert(record)
        subscriptions.append(record)
        return record
    }

    private func syncSubscriptionPages(_ record: DownloadSubscriptionRecord, scope: ProfileScope) async -> Int {
        var cursor: String?
        var seen = Set<String>()
        // Silo accepts the starting validator across an anchor change, even on a retry.
        let id = record.subscriptionID
        let etag = record.etag
        var registered = 0
        do {
            repeat {
                let response = try await service.syncDownloadSubscription(
                    id: id, etag: etag, cursor: cursor, scope: scope)
                registered += response.registered
                guard response.page.hasMore, let next = response.page.nextCursor, !next.isEmpty,
                      seen.insert(next).inserted else { break }
                cursor = next
            } while cursor != nil
        } catch SiloAPIError.problem(let problem) where problem.status == 409 {
            await reconcileConflict(record, scope: scope)
        } catch {
            lastError = Self.message(for: error, context: .subscription)
        }
        return registered
    }

    /// Creates a series monitor. The request is not replayed after an
    /// uncertain answer; the caller can refresh the monitor list instead.
    func createSubscription(_ command: DownloadSubscriptionCreateCommand) async throws {
        guard !isRetired else {
            throw DownloadActionFailure(message: L10n.string("Downloads are no longer active."))
        }
        let policy = try await monitorPolicy(
            denied: L10n.string("This profile can't download new episodes automatically."))
        try validateMonitor(mode: command.mode, seasonNumbers: command.seasonNumbers, policy: policy)
        guard command.maxStorageBytes >= 0 else {
            throw DownloadActionFailure(message: L10n.string("The storage limit cannot be negative."))
        }
        let requestedQuality = command.quality ?? DownloadPolicy.originalPreset
        try validateMonitorQuality(requestedQuality, policy: policy)
        guard let scope = await scope() else {
            throw DownloadActionFailure(message: L10n.string("Sign in again to download new episodes automatically."))
        }
        let body = DownloadSubscriptionCreate(
            seriesID: command.seriesID, mode: command.mode,
            seasonNumbers: command.mode == "specific_seasons" ? command.seasonNumbers : nil,
            deleteWatched: command.deleteWatched, maxStorageBytes: command.maxStorageBytes,
            quality: requestedQuality == DownloadPolicy.originalPreset ? nil : requestedQuality)
        do {
            let subscription = try await service.createDownloadSubscription(body, scope: scope)
            let record = upsertSubscription(subscription)
            record.seriesTitle = command.seriesTitle
            guard saveContext() else {
                throw DownloadActionFailure(
                    message: lastError ?? L10n.string("Could not save the local download library."))
            }
            notify()
            await syncIfActive(record, scope: scope, changed: true)
        } catch let failure as DownloadActionFailure {
            throw failure
        } catch {
            throw DownloadActionFailure(message: Self.message(for: error, context: .subscription))
        }
    }

    func updateSubscription(_ command: DownloadSubscriptionUpdateCommand) async throws {
        guard let record = subscriptions.first(where: { $0.subscriptionID == command.subscriptionID }) else {
            throw DownloadActionFailure(message: L10n.string("Those automatic downloads are no longer on this Mac."))
        }
        let expected = record.etag
        let policy = try await monitorPolicy(
            denied: L10n.string("This profile can't change automatic downloads right now."))
        if let mode = command.mode {
            try validateMonitor(
                mode: mode, seasonNumbers: command.seasonNumbers ?? record.seasonNumbers, policy: policy)
        }
        if let quality = command.quality, quality != record.quality {
            try validateMonitorQuality(quality, policy: policy)
        }
        guard let scope = await scope() else {
            throw DownloadActionFailure(message: L10n.string("Sign in again to change automatic downloads."))
        }
        let patch = DownloadSubscriptionPatch(
            mode: command.mode,
            seasonNumbers: command.mode == "specific_seasons" || command.seasonNumbers != nil
                ? command.seasonNumbers : nil,
            deleteWatched: command.deleteWatched, maxStorageBytes: command.maxStorageBytes,
            quality: command.quality, active: command.active)
        do {
            let etag = try await refreshMonitor(record, scope: scope, beforeMutation: expected)
            let updated = try await service.updateDownloadSubscription(
                id: command.subscriptionID, body: patch, etag: etag, scope: scope)
            record.apply(updated)
            guard saveContext() else {
                throw DownloadActionFailure(
                    message: lastError ?? L10n.string("Could not save the local download library."))
            }
            notify()
            let changed = command.mode != nil || command.seasonNumbers != nil || command.active == true
            await syncIfActive(record, scope: scope, changed: changed)
        } catch let failure as DownloadActionFailure {
            throw failure
        } catch SiloAPIError.problem(let problem) where problem.status == 412 || problem.status == 409 {
            await reconcileConflict(record, scope: scope)
            throw monitorConflict
        } catch {
            throw DownloadActionFailure(message: Self.message(for: error, context: .subscription))
        }
    }

    private var monitorConflict: DownloadActionFailure {
        DownloadActionFailure(message: L10n.string("Automatic downloads were changed on another device. Try again."))
    }

    private func refreshMonitor(
        _ record: DownloadSubscriptionRecord, scope: ProfileScope, beforeMutation expected: String? = nil
    ) async throws -> String {
        let previous = record.etag
        let current = try await service.getDownloadSubscription(id: record.subscriptionID, scope: scope)
        guard !isRetired, subscriptions.contains(where: { $0 === record }),
              record.etag == previous, current.id == record.subscriptionID else {
            throw monitorConflict
        }
        guard expected == nil || expected == previous else { throw monitorConflict }
        if current.etag == previous { return current.etag }

        // Only the first latest-season anchor can advance without a user edit.
        let anchored = record.mode == "latest_season" && record.targetSeason == nil && current.targetSeason != nil
            && current.seriesID == record.seriesID && current.mode == record.mode
            && current.seasonNumbers == record.seasonNumbers && current.active == record.active
            && current.deleteWatched == record.deleteWatched && current.maxStorageBytes == record.maxStorageBytes
            && current.quality == record.quality && current.createdAt == record.createdAt && current.updatedAt == record.updatedAt
        record.apply(current)
        guard saveContext() else {
            throw DownloadActionFailure(message: lastError ?? L10n.string("Could not save the local download library."))
        }
        notify()
        if expected != nil, !anchored { throw monitorConflict }
        return current.etag
    }

    private func reconcileConflict(_ record: DownloadSubscriptionRecord, scope: ProfileScope) async {
        do {
            _ = try await refreshMonitor(record, scope: scope)
            lastError = L10n.string("Automatic downloads were changed on another device. The latest settings are shown.")
        } catch {
            lastError = Self.message(for: error, context: .subscription)
        }
        notify()
    }

    private func syncIfActive(
        _ record: DownloadSubscriptionRecord, scope: ProfileScope, changed: Bool
    ) async {
        if record.active, changed {
            let registered = await syncSubscriptionPages(record, scope: scope)
            if registered > 0 { sync() }
        }
        guard saveContext() else {
            notify()
            return
        }
        reloadLocal()
        notify()
    }

    private func monitorPolicy(denied: String) async throws -> DownloadPolicy {
        guard let policy = await capability(), policy.refusal == nil, policy.canMonitorSeries else {
            throw DownloadActionFailure(message: denied)
        }
        return policy
    }

    private func validateMonitor(
        mode: String, seasonNumbers: [Int], policy: DownloadPolicy
    ) throws {
        guard (policy.capability.monitoringModes ?? []).contains(mode) else {
            throw DownloadActionFailure(message: L10n.string("Your server doesn't offer that choice for automatic downloads."))
        }
        if mode == "specific_seasons", seasonNumbers.isEmpty {
            throw DownloadActionFailure(message: L10n.string("Choose at least one season to download."))
        }
    }

    private func validateMonitorQuality(_ quality: String, policy: DownloadPolicy) throws {
        guard policy.qualities.contains(where: { $0.preset == quality }) else {
            throw DownloadActionFailure(message: L10n.string("That quality is not offered for this profile."))
        }
        if quality != DownloadPolicy.originalPreset, policy.capability.monitorQuality != true {
            throw DownloadActionFailure(message: L10n.string("This server only downloads automatically at the original quality."))
        }
    }

    func deleteSubscription(id: String) async throws {
        guard let record = subscriptions.first(where: { $0.subscriptionID == id }) else { return }
        let expected = record.etag
        guard let policy = await capability(), policy.capability.subscriptionReads == true,
              policy.capability.subscriptionMutations == true else {
            throw DownloadActionFailure(message: L10n.string("This profile can't change automatic downloads right now."))
        }
        guard let scope = await scope() else {
            throw DownloadActionFailure(message: L10n.string("Sign in again to stop automatic downloads."))
        }
        do {
            let etag = try await refreshMonitor(record, scope: scope, beforeMutation: expected)
            try await service.deleteDownloadSubscription(id: id, etag: etag, scope: scope)
        } catch let failure as DownloadActionFailure {
            throw failure
        } catch SiloAPIError.problem(let problem) where problem.status == 404 {
            // Already absent on this device.
        } catch SiloAPIError.problem(let problem) where problem.status == 412 || problem.status == 409 {
            await reconcileConflict(record, scope: scope)
            throw monitorConflict
        } catch {
            throw DownloadActionFailure(message: Self.message(for: error, context: .subscription))
        }
        subscriptions.removeAll { $0.subscriptionID == id }
        modelContext.delete(record)
        guard saveContext() else {
            throw DownloadActionFailure(
                message: lastError ?? L10n.string("Could not save the local download library."))
        }
        notify()
    }
}
