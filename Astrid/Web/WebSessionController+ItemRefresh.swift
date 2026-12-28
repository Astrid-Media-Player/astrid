//
//  WebSessionController+ItemRefresh.swift
//  Astrid
//
//  The bridge behind the per-item "Refresh Metadata" card/title action and the
//  editor's rebuild and reset: `metadata.itemRefresh` queues Silo's documented per-item refresh
//  (`refreshAdminItemMetadata`, `POST /api/v2/admin/items/{id}/refresh-metadata`)
//  for exactly one item and monitors its retained job (`getAdminJob`,
//  `GET /api/v2/admin/jobs/{id}`). `metadata.itemRefreshChanged` reports the
//  job's progression and terminal outcome; a completed refresh reconciles the
//  item through the existing `catalog.titleChanged` path. It never calls the
//  library-wide refresh or a filesystem scan.
//

import Foundation

extension WebSessionController {

    /// The live per-item refresh model, made on first use. It uses the same
    /// metadata client as the editor and the home model's profile scope.
    func itemRefreshModelIfNeeded() -> ItemMetadataRefreshModel {
        if let existing = itemRefreshModel { return existing }
        let model = ItemMetadataRefreshModel(
            client: itemRefreshClient ?? HomeClient(),
            scope: { [weak self] in
                guard let home = self?.homeModel else { return nil }
                return await home.scope()
            },
            sleep: itemRefreshSleep ?? { try await Task.sleep(for: $0) }
        )
        model.jobEvents = adminEvents
        model.onChange = { [weak self] update in
            self?.itemRefreshDidChange(update)
        }
        itemRefreshModel = model
        return model
    }

    /// `metadata.itemRefresh`: refreshes one item. `mode` is `quick` (the
    /// default), `complete` or `reset`. Queues
    /// `refreshAdminItemMetadata` (`POST /api/v2/admin/items/{id}/refresh-metadata`)
    /// for exactly the one item named, monitors the accepted job
    /// to a terminal state through `getAdminJob` and answers with the item's
    /// state and the submission outcome. Acceptance is reported as accepted,
    /// never as completed; completion arrives later through
    /// `metadata.itemRefreshChanged` and `catalog.titleChanged`.
    func handleMetadataItemRefresh(_ payload: [String: WebJSON]?) async throws -> WebItemMetadataRefreshPayload {
        let fields = try Self.requireObject(payload, allowed: ["itemID", "libraryID", "mode"])
        let itemID = try Self.stringField(fields, "itemID")
        let libraryID = fields["libraryID"]?.stringValue
        guard let mode = MetadataRefreshBody.Mode(rawValue: fields["mode"]?.stringValue ?? "quick") else {
            throw WebBridgeError.invalidPayload("\"mode\" must be quick, complete or reset")
        }
        let model = itemRefreshModelIfNeeded()
        let outcome = await SiloDiagnostics.withOperation("metadata.itemRefresh") {
            await model.refresh(itemID, libraryID: libraryID, mode: mode)
        }
        let encoded: WebItemMetadataRefreshPayload.Outcome
        var jobID: String?
        switch outcome {
        case .accepted(let id):
            encoded = .accepted
            jobID = id
        case .alreadyInProgress:
            encoded = .alreadyInProgress
        case .failed:
            encoded = .failed
        }
        return WebItemMetadataRefreshPayload(
            itemID: itemID,
            outcome: encoded,
            jobID: jobID,
            state: model.state(for: itemID)
        )
    }

    /// A per-item refresh progressed: broadcast its state. A terminal success
    /// reconciles the item — drop the cached pages that showed it and tell the
    /// visible screen to re-read it — without touching any other item.
    private func itemRefreshDidChange(_ update: ItemMetadataRefreshUpdate) {
        if let terminal = update.terminal, case .succeeded = terminal {
            reconcileRefreshedItem(update.itemID, contentID: update.refreshedContentID)
        }
        emitEvent(
            WebBridgeEvents.itemMetadataRefreshChanged,
            WebItemMetadataRefreshPayload(
                itemID: update.itemID,
                outcome: nil,
                jobID: nil,
                state: update.state
            )
        )
    }

    /// The per-item refresh of `itemID` finished on the server: drop the
    /// caches that held its pre-refresh facts and announce the change so the
    /// visible screen re-reads exactly this item. A refresh can move an item's
    /// identity (a `complete` refresh may merge onto another item), so both the
    /// requested id and the answered `contentID` are dropped and announced.
    /// This is item-specific: the pages that show the item are invalidated,
    /// no other item's data is touched, and no filesystem scan runs.
    func reconcileRefreshedItem(_ itemID: String, contentID: String?) {
        contentDidChange(itemID: itemID, contentID: contentID)
        // The editor's model holds the pre-refresh detail for this item; drop
        // it so the next open reads the server's fresh facts.
        metadataModels.removeValue(forKey: itemID)
    }
}
