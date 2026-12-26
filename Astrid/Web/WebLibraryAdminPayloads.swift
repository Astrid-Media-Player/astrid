//
//  WebLibraryAdminPayloads.swift
//  Astrid
//
//  The wire shapes for the sidebar's library management actions (Scan Library
//  Files, Refresh All Metadata), in lockstep with Frontend/src/bridge/types.ts.
//

import Foundation

/// One library management command's answer: what was asked, for which
/// library, whether the server accepted it, and what to show.
nonisolated struct WebLibraryAdminResult: Codable, Equatable, Sendable {
    static let schemaVersion = "library.admin.result.v1"

    enum Outcome: String, Codable, Sendable {
        /// The server accepted the request.
        case accepted
        /// An operation of the same kind was already running for this library;
        /// no second request was sent.
        case alreadyInProgress
        /// The request failed or was refused.
        case failed
    }

    let schema: String
    /// `scan` or `refresh`.
    let action: String
    let libraryID: String
    let outcome: Outcome
    /// A short line to show the person (accepted wording or the error).
    let message: String?
    /// The refresh job id, when a metadata refresh was accepted.
    let jobID: String?

    init(
        action: String,
        libraryID: String,
        outcome: Outcome,
        message: String? = nil,
        jobID: String? = nil
    ) {
        schema = Self.schemaVersion
        self.action = action
        self.libraryID = libraryID
        self.outcome = outcome
        self.message = message
        self.jobID = jobID
    }
}

/// The state of a library's management operations, replayed as the
/// `library.adminChanged` event and returned by `libraryAdmin.state`.
typealias WebLibraryAdminSnapshot = LibraryAdminSnapshot

/// One item's `catalog.item.changed` event, forwarded as the bridge's
/// `catalog.itemChanged` event. `change` is `metadata_updated` when Silo wrote
/// the item's metadata (the item's per-item metadata processing finished),
/// `added` / `removed` / `files_changed` for administrator connections.
nonisolated struct WebCatalogItemChangedPayload: Codable, Equatable, Sendable {
    static let schemaVersion = "catalog.itemChanged.v1"

    let schema: String
    let contentID: String
    let change: String
    /// The library the change names, when it names one.
    let libraryID: String?

    init(contentID: String, change: String, libraryID: String?) {
        schema = Self.schemaVersion
        self.contentID = contentID
        self.change = change
        self.libraryID = libraryID
    }

    init(_ event: CatalogItemChangedEvent) {
        self.init(contentID: event.contentID, change: event.change, libraryID: event.libraryID)
    }
}

/// `catalog.changed`: the server's catalog moved, folded from however many
/// events said so. Screens that show the named libraries ask for their page
/// again with `refresh: true`.
nonisolated struct WebCatalogChangedPayload: Codable, Equatable, Sendable {
    static let schemaVersion = "catalog.changed.v1"

    let schema: String
    /// The libraries that changed; absent when any may have.
    let libraryIDs: [String]?

    init(_ change: CatalogChange) {
        schema = Self.schemaVersion
        libraryIDs = change.libraryIDs?.sorted()
    }
}

/// `catalog.activity`: the libraries whose changes are still arriving. Empty
/// once events stop.
nonisolated struct WebCatalogActivityPayload: Codable, Equatable, Sendable {
    static let schemaVersion = "catalog.activity.v1"

    let schema: String
    let libraryIDs: [String]

    init(libraryIDs: Set<String>) {
        schema = Self.schemaVersion
        self.libraryIDs = libraryIDs.sorted()
    }
}
