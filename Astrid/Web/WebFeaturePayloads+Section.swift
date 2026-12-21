//
//  WebFeaturePayloads+Section.swift
//  Astrid
//
//  The section-browser payloads the native session reports to the hosted
//  frontend, split out of WebFeaturePayloads.swift so each file stays within
//  the lint file-length limit.
//

import Foundation

// MARK: - Section browser

nonisolated struct WebSectionBrowserState: Codable, Equatable, Sendable {
    static let schemaVersion = "section.state.v1"

    let schema: String
    let loading: WebLoadingState
    let failure: WebLoadFailure?
    let title: String
    let items: [WebCatalogCard]
    let total: Int
    let totalExact: Bool
    let hasMore: Bool
    let isLoadingMore: Bool
    /// The sidebar library the row belongs to (`library_id` or the media
    /// family's library), so "See all" keeps that library highlighted.
    let relatedLibraryID: String?

    init(
        loading: WebLoadingState,
        failure: WebLoadFailure?,
        title: String,
        items: [WebCatalogCard],
        total: Int,
        totalExact: Bool,
        hasMore: Bool,
        isLoadingMore: Bool,
        relatedLibraryID: String? = nil
    ) {
        schema = Self.schemaVersion
        self.loading = loading
        self.failure = failure
        self.title = title
        self.items = items
        self.total = total
        self.totalExact = totalExact
        self.hasMore = hasMore
        self.isLoadingMore = isLoadingMore
        self.relatedLibraryID = relatedLibraryID
    }
}
