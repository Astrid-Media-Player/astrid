//
//  CatalogChange.swift
//  Astrid
//
//  What a `catalog` channel event says is out of date. Silo publishes several
//  events for one change, to different audiences (`docs/realtime-api.md`,
//  "Catalog item changes"): `catalog.item.changed` names an item, while
//  `catalog.library.changed`, `library.changed`, `library.item_added` and
//  `metadata.updated` name a library, an item or neither. An administrator
//  hears each item; anyone else learns of a scan's new titles only from the
//  library events. All of them reduce to this one value.
//

import Foundation

nonisolated struct CatalogChange: Equatable, Sendable {
    /// The event names that carry only a scope, not a per-item `change`.
    static let scopeEvents: Set<String> = [
        "catalog.library.changed", "library.changed", "library.item_added", "metadata.updated"
    ]

    /// The libraries that changed, or nil when any library may have.
    private(set) var libraryIDs: Set<String>?
    /// The items the events named.
    private(set) var itemIDs: Set<String>
    /// Whether something changed that no event named, such as a scan's files.
    private(set) var hasUnnamedItems: Bool

    /// Anything may have changed: events were missed.
    static let everything = CatalogChange(libraryID: nil, itemID: nil)

    init(libraryID: String?, itemID: String?) {
        libraryIDs = libraryID.map { [$0] }
        itemIDs = itemID.map { [$0] } ?? []
        hasUnnamedItems = itemID == nil
    }

    init(_ event: CatalogItemChangedEvent) {
        self.init(libraryID: event.libraryID, itemID: event.contentID)
    }

    /// Merging widens: a change with no library makes the whole batch unscoped.
    func union(_ other: CatalogChange) -> CatalogChange {
        var merged = self
        if let mine = libraryIDs, let theirs = other.libraryIDs {
            merged.libraryIDs = mine.union(theirs)
        } else {
            merged.libraryIDs = nil
        }
        merged.itemIDs.formUnion(other.itemIDs)
        merged.hasUnnamedItems = hasUnnamedItems || other.hasUnnamedItems
        return merged
    }

    /// Whether a page of `libraryID` may show the change. A page that spans
    /// libraries (nil) always may.
    func affects(libraryID: String?) -> Bool {
        guard let libraryIDs, let libraryID else { return true }
        return libraryIDs.contains(libraryID)
    }
}

extension CatalogChange: Decodable {
    private enum CodingKeys: String, CodingKey {
        case libraryID = "library_id"
        case contentID = "content_id"
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            libraryID: container.siloID(forKey: .libraryID),
            itemID: container.siloID(forKey: .contentID)
        )
    }
}

nonisolated extension KeyedDecodingContainer {
    /// An identifier the contract sends as a string and older servers sent as
    /// a number. Nil when it is absent, empty or neither.
    func siloID(forKey key: Key) -> String? {
        if let text = try? decodeIfPresent(String.self, forKey: key) {
            return text.isEmpty ? nil : text
        }
        return (try? decodeIfPresent(Int.self, forKey: key)).map { String($0) }
    }
}
