//
//  CollectionEditorModel+Items.swift
//  Astrid
//
//  The editor's title list: paging the collection's titles, adding and
//  removing manual members, reordering them and searching the catalog to pick
//  titles to add.
//

import Foundation

extension CollectionEditorModel {
    // MARK: - Items

    /// The catalog `source` a collection's titles are paged from:
    /// `user_collection` for a personal collection, `library_collection` for
    /// a server collection (`docs/collections-api.md`).
    var catalogSource: String { source == "user" ? "user" : "library" }

    func loadItems() async {
        guard let scope = await scope() else { return }
        if itemsLoading { return }
        itemsLoading = true
        itemsError = nil
        nextCursor = nil
        seenItems = []
        items = []
        defer { itemsLoading = false }
        do {
            let page = try await readItemsPage(startingAt: nil, scope: scope)
            items = page.items
            seenItems = Set(page.items.map(\.id))
            total = page.total
            totalExact = page.totalExact
            nextCursor = page.nextCursor
            hasMoreItems = page.nextCursor != nil
        } catch {
            if Self.isCancellation(error) { return }
            itemsError = LoadFailure.describe(error).message
        }
    }

    func loadMoreItems() async {
        guard let scope = await scope(), let cursor = nextCursor, !isLoadingMoreItems else { return }
        isLoadingMoreItems = true
        defer { isLoadingMoreItems = false }
        do {
            let page = try await readItemsPage(startingAt: cursor, scope: scope)
            guard nextCursor == cursor, !itemsLoading else { return }
            for item in page.items where !seenItems.contains(item.id) {
                seenItems.insert(item.id)
                items.append(item)
            }
            total = max(total, items.count)
            nextCursor = page.nextCursor
            hasMoreItems = page.nextCursor != nil
        } catch {
            if Self.isCancellation(error) { return }
            HomeLog.sectionFailed("collection/\(collectionID)", reason: LoadFailure.describe(error).title)
        }
    }

    /// Filtered server collections can return a page with no new visible
    /// titles and a continuation cursor. The grid needs more titles or the
    /// end of the list before it can advance.
    private func readItemsPage(startingAt cursor: String?, scope: ProfileScope) async throws -> SectionPage {
        var query = CollectionCatalogQuery(
            source: catalogSource, collectionID: collectionID, cursor: cursor,
            limit: Self.itemsPageSize, posterWidth: posterWidth())
        let existingItems = seenItems
        var visited = Set<String>()
        while true {
            try Task.checkCancellation()
            if let cursor = query.cursor { visited.insert(cursor) }
            let page = try await store.catalogItems(query, scope)
            try Task.checkCancellation()
            guard !isPersonal, let next = page.nextCursor else { return page }
            if visited.contains(next) {
                return SectionPage(items: page.items, total: page.total, totalExact: page.totalExact, nextCursor: nil)
            }
            if page.items.contains(where: { !existingItems.contains($0.id) }) { return page }
            query.cursor = next
        }
    }

    func loadItemsOrder() async {
        guard let scope = await scope() else { return }
        if let result = try? await store.itemsOrder(collectionID: collectionID, scope) {
            itemsOrder = result.order.orderedIDs
            itemsOrderETag = result.etag
        }
    }

    /// `addCollectionItem`: appends a title at the end of the manual
    /// collection. The write is immediate (manual titles save as you change
    /// them); the grid updates in place and the record's ETag is refreshed.
    func addItem(_ itemID: String) async {
        guard isOwner, isManual, !busyItemIDs.contains(itemID) else { return }
        // A title the collection already holds is not added twice: the search
        // hides it, and a stale list cannot slip it through.
        guard !items.contains(where: { $0.id == itemID }), !itemsOrder.contains(itemID) else { return }
        guard let scope = await scope() else { return }
        busyItemIDs.insert(itemID)
        defer { busyItemIDs.remove(itemID) }
        errorMessage = nil
        // The title's name for the confirmation: from the add-titles search
        // that offered it, else from the grid once it has reloaded.
        let searchedTitle = searchResults.first(where: { $0.id == itemID })?.title
        do {
            let position = (collection?.itemCount ?? items.count)
            // `addCollectionItem` answers 204: re-read the record for its new
            // ETag and count, then the titles and their order.
            try await store.addItem(
                collectionID: collectionID, itemID: itemID, position: position, scope)
            await refreshRecord()
            await loadItems()
            await loadItemsOrder()
            total = max(total, items.count)
            let title = searchedTitle ?? items.first(where: { $0.id == itemID })?.title ?? L10n.string("The title")
            let arguments = ["title": title, "collection": collection?.name ?? L10n.string("collection")]
            notice = L10n.string("“{title}” has been added to “{collection}”.", arguments: arguments)
        } catch {
            errorMessage = Self.describe(error)
        }
    }

    /// `removeCollectionItem`: removes a title from the manual collection.
    func removeItem(_ itemID: String) async {
        guard isOwner, isManual, !busyItemIDs.contains(itemID) else { return }
        guard let scope = await scope() else { return }
        let removedCard = items.first(where: { $0.id == itemID })
        busyItemIDs.insert(itemID)
        defer { busyItemIDs.remove(itemID) }
        errorMessage = nil
        do {
            try await store.removeItem(collectionID: collectionID, itemID: itemID, scope)
            items.removeAll { $0.id == itemID }
            itemsOrder.removeAll { $0 == itemID }
            total = max(0, total - 1)
            await refreshRecord()
            let title = removedCard?.title ?? L10n.string("The title")
            let arguments = ["title": title, "collection": collection?.name ?? L10n.string("collection")]
            notice = L10n.string("“{title}” has been removed from “{collection}”.", arguments: arguments)
        } catch {
            errorMessage = Self.describe(error)
            if let removedCard { _ = removedCard }
        }
    }

    /// `reorderCollectionItems`: replaces the manual item order with the
    /// editable order window, sending the item-order ETag from the last read.
    func reorderItems(from sourceIndex: Int, to destinationIndex: Int) async {
        guard isOwner, isManual, sourceIndex != destinationIndex else { return }
        guard sourceIndex >= 0, sourceIndex < items.count,
              destinationIndex >= 0, destinationIndex <= items.count else { return }
        var reordered = items
        let moved = reordered.remove(at: sourceIndex)
        let insertAt = destinationIndex > sourceIndex ? destinationIndex - 1 : destinationIndex
        reordered.insert(moved, at: min(max(insertAt, 0), reordered.count))
        items = reordered
        await saveItemOrder()
    }

    /// Applies a new item order picked by the caller (the reorder rows) and
    /// saves it through `reorderCollectionItems`.
    func applyItemOrder(_ orderedIDs: [String]) {
        guard isOwner, isManual else { return }
        let byID = Dictionary(uniqueKeysWithValues: items.map { ($0.id, $0) })
        var reordered: [CatalogCard] = []
        for id in orderedIDs {
            if let card = byID[id] { reordered.append(card) }
        }
        // Keep any title the order did not name (defensive).
        for item in items where !orderedIDs.contains(item.id) { reordered.append(item) }
        items = reordered
    }

    /// Saves the current `items` order through `reorderCollectionItems`.
    func saveItemOrder() async {
        guard isOwner, isManual, let scope = await scope() else { return }
        guard let orderETag = itemsOrderETag else { return }
        errorMessage = nil
        do {
            let ordered = items.map(\.id)
            let result = try await store.reorderItems(
                collectionID: collectionID, orderedIDs: ordered, ifMatch: orderETag, scope)
            itemsOrder = result.order.orderedIDs
            itemsOrderETag = result.etag ?? itemsOrderETag
            await refreshRecord()
        } catch {
            errorMessage = Self.describe(error)
            // The optimistic order may be wrong now: re-read the server's list.
            await loadItems()
            await loadItemsOrder()
        }
    }

    // MARK: - Adding titles (search)

    /// Searches the catalog for titles to add (`POST /api/v2/catalog/query` is
    /// the viewer-scoped search; this uses the catalog browse with `q` so the
    /// page and the store share one path). Results the viewer can see are
    /// offered; the personal item route is the access check.
    func searchTitles(_ query: String) async {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { searchResults = []; return }
        guard let scope = await scope() else { return }
        rechercheLoading = true
        defer { rechercheLoading = false }
        do {
            let found = try await store.searchTitles(query: trimmed, posterWidth: posterWidth(), scope)
            searchResults = excludingPresent(found)
        } catch {
            searchResults = []
        }
    }

    /// Drops the titles the collection already holds from a search result set:
    /// adding one again cannot change the collection, so it is not offered.
    /// The loaded pages and their order name the members; a title the
    /// collection holds that has not been paged in yet is caught by
    /// `addItem` refusing its own ID and the server's idempotent add.
    private func excludingPresent(_ results: [CatalogCard]) -> [CatalogCard] {
        var present = Set(items.map(\.id))
        present.formUnion(itemsOrder)
        return results.filter { !present.contains($0.id) }
    }
}
