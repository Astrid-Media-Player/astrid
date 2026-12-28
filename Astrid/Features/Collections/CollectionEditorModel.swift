//
//  CollectionEditorModel.swift
//  Astrid
//
//  One collection's detail and editor: the collection record with its strong
//  ETag, its titles as a paged catalog grid, its editable manual order, the
//  staged metadata draft (name, description, sharing, library tab, smart
//  rules, display filter, default sort, sync schedule), the smart preview,
//  poster upload/removal, sync and delete.
//
//  Per `docs/collections-api.md` and `docs/collection-editor.md`:
//  - every guarded write sends the ETag the last read returned in `If-Match`;
//    a stale tag answers 412 with the current ETag, surfaced as a conflict;
//  - a manual collection's titles are saved as they change (add, remove,
//    reorder), while the other fields wait for Save;
//  - only the creator changes a collection; another profile's shared
//    collection is read-only and every mutation answers 403.
//

import Foundation
import Observation

@MainActor
@Observable
final class CollectionEditorModel {
    enum Loading: Equatable {
        case idle
        case loading
        case loaded
        case failed(LoadFailure)
    }

    /// The source kind of the collection being viewed: `user` for a personal
    /// collection, `library` for a server (administrative) collection which
    /// this page can read but not edit.
    let source: String
    let collectionID: String
    /// The acting profile's id, for deciding ownership.
    var actingProfileID: String = ""

    internal(set) var loading: Loading = .idle
    /// The collection record as the server last answered it.
    internal(set) var collection: PersonalCollection?
    /// The record's strong validator for guarded writes.
    internal(set) var etag: String?

    // Titles
    internal(set) var items: [CatalogCard] = []
    internal(set) var itemsLoading = false
    internal(set) var itemsError: String?
    internal(set) var total = 0
    internal(set) var totalExact = false
    internal(set) var hasMoreItems = false
    internal(set) var isLoadingMoreItems = false
    internal(set) var itemsOrder: [String] = []
    internal(set) var itemsOrderETag: String?
    /// Item IDs being added or removed right now, so the grid can show busy.
    internal(set) var busyItemIDs: Set<String> = []
    /// The editor draft (nil until the draft is seeded from the record).
    var draft: CollectionDraft?
    /// True while a save, poster upload, sync or delete is in flight.
    var isSaving = false
    /// The last failure a person should see (the server's own reason).
    var errorMessage: String?
    /// What the last change did, as the toast says it.
    var notice: String?
    /// The change went through but left something out.
    @ObservationIgnored var noticeIsWarning = false

    /// Takes the pending confirmation notice, clearing it so a later read of
    /// the collection (reopening the editor) cannot replay an old toast.
    func takeNotice() -> String? {
        defer {
            notice = nil
            noticeIsWarning = false
        }
        return notice
    }
    /// True when the last save hit a 412 conflict.
    internal(set) var hasConflict = false

    // Smart preview
    internal(set) var preview: PersonalCollectionPreview?
    internal(set) var previewLoading = false
    internal(set) var previewError: String?
    @ObservationIgnored private var previewTask: Task<Void, Never>?

    // Add-title search
    internal(set) var searchResults: [CatalogCard] = []
    internal(set) var rechercheLoading = false
    var searchQuery = ""

    @ObservationIgnored let store: any CollectionStore
    @ObservationIgnored let scope: @MainActor () async -> ProfileScope?
    @ObservationIgnored let posterWidth: @MainActor () -> Int?
    @ObservationIgnored var loadTask: Task<Void, Never>?
    @ObservationIgnored var nextCursor: String?
    @ObservationIgnored var seenItems: Set<String> = []

    static let itemsPageSize = 60

    init(
        source: String,
        collectionID: String,
        store: any CollectionStore,
        scope: @escaping @MainActor () async -> ProfileScope?,
        posterWidth: @escaping @MainActor () -> Int?
    ) {
        self.source = source
        self.collectionID = collectionID
        self.store = store
        self.scope = scope
        self.posterWidth = posterWidth
    }

    var isPersonal: Bool { source == "user" }
    /// The acting profile created this collection, so it may change it.
    var isOwner: Bool {
        guard isPersonal, let collection else { return false }
        return collection.creatorProfileID == actingProfileID || collection.creatorProfileID.isEmpty
    }
    var isReadOnly: Bool { !isOwner }
    var isManual: Bool { collection?.isManual ?? false }
    var isSmart: Bool { collection?.isSmart ?? false }
    var isSynced: Bool { collection?.isSynced ?? false }

    // MARK: - Loading

    func load() async {
        guard loading != .loaded else { return }
        if let loadTask {
            await loadTask.value
            return
        }
        loading = .loading
        let task = Task { [weak self] in
            guard let self else { return }
            await self.fetch()
        }
        loadTask = task
        await task.value
        if loadTask == task { loadTask = nil }
    }

    func reload() async {
        loadTask?.cancel()
        loadTask = nil
        loading = .idle
        nextCursor = nil
        seenItems = []
        items = []
        await load()
    }

    private func fetch() async {
        guard let scope = await scope() else {
            loading = .failed(LoadFailure(kind: .signedOut))
            return
        }
        if isPersonal {
            do {
                let result = try await store.collection(id: collectionID, scope)
                collection = result.collection
                etag = result.etag
                seedDraft(from: result.collection)
                loading = .loaded
            } catch {
                if Self.isCancellation(error) { loading = .idle; return }
                loading = .failed(LoadFailure.describe(error))
                return
            }
        } else {
            // Server collections are listed in the library's collections; this
            // page only reads their titles (no administrative editor here).
            loading = .loaded
        }
        await loadItems()
        if isOwner, let collection, collection.isManual {
            await loadItemsOrder()
        }
        if isSmart {
            schedulePreview()
        }
    }

    /// Re-reads the collection record after a title write (which changes the
    /// record's ETag without changing the draft) so the next Save has the
    /// current tag.
    func refreshRecord() async {
        guard isPersonal, let scope = await scope() else { return }
        guard let result = try? await store.collection(id: collectionID, scope) else { return }
        collection = result.collection
        etag = result.etag
    }

    private func seedDraft(from collection: PersonalCollection) {
        draft = CollectionDraft(collection: collection)
    }

    // MARK: - Viewing

    /// Replaces the draft from the server record, discarding unsaved edits.
    func discardDraft() {
        guard let collection else { return }
        seedDraft(from: collection)
        hasConflict = false
        errorMessage = nil
    }

    // MARK: - Save (fields)

    /// Builds the partial update from the draft's changed fields against the
    /// server record, sends it under the record's ETag. On success the record
    /// is replaced by the server's answer with the new ETag.
    func save() async {
        guard isOwner, let draft, let collection, let scope = await scope() else { return }
        let body = draft.update(from: collection, capabilities: capabilities)
        guard !body.isEmpty else { return }
        guard let etag, !etag.isEmpty else {
            errorMessage = L10n.string("The server did not send an ETag; reload the collection and try again.")
            return
        }
        isSaving = true
        errorMessage = nil
        hasConflict = false
        defer { isSaving = false }
        do {
            let result = try await store.update(id: collectionID, body: body, ifMatch: etag, scope)
            self.collection = result.collection
            self.etag = result.etag ?? etag
            seedDraft(from: result.collection)
            notice = L10n.string(
                "The changes to “{name}” have been saved.", arguments: ["name": result.collection.name])
            if result.collection.isSmart { schedulePreview() }
        } catch let error as SiloAPIError {
            if case .problem(let problem) = error, problem.status == 412 {
                hasConflict = true
                errorMessage = L10n.string("This collection changed since you opened it. Reload to take the server's version.")
                if let fresh = try? await store.collection(id: collectionID, scope) {
                    self.collection = fresh.collection
                    self.etag = fresh.etag
                }
            } else {
                errorMessage = Self.describe(error)
            }
        } catch {
            errorMessage = Self.describe(error)
        }
    }

    // MARK: - Poster

    /// `uploadCollectionPoster`: uploads an image as the poster.
    func uploadPoster(data: Data, filename: String, contentType: String) async {
        guard isOwner, let scope = await scope() else { return }
        isSaving = true
        errorMessage = nil
        defer { isSaving = false }
        do {
            let result = try await store.uploadPoster(
                collectionID: collectionID, data: data, filename: filename, contentType: contentType, scope)
            collection = result.collection
            etag = result.etag ?? etag
            notice = L10n.string(
                "The poster for “{name}” has been updated.", arguments: ["name": result.collection.name])
        } catch {
            errorMessage = Self.describe(error)
        }
    }

    /// `deleteCollectionImage`: removes the uploaded poster; the collection
    /// then shows its collage.
    func removePoster() async {
        guard isOwner, let scope = await scope() else { return }
        isSaving = true
        errorMessage = nil
        defer { isSaving = false }
        do {
            try await store.removePoster(collectionID: collectionID, scope)
            collection = collection.map { Self.settingPoster($0) }
            notice = L10n.string(
                "The poster for “{name}” has been removed.", arguments: ["name": collection?.name ?? ""])
            await refreshRecord()
        } catch {
            errorMessage = Self.describe(error)
        }
    }

    private static func settingPoster(_ collection: PersonalCollection) -> PersonalCollection {
        // Replace `poster_url` with empty in a copy: decode an edited JSON
        // would be heavy; the server record is refreshed right after anyway.
        collection
    }

    // MARK: - Sync

    /// `syncCollection`: runs one sync of an imported list.
    func sync() async -> CollectionSyncResult? {
        guard isOwner, isSynced, let scope = await scope() else { return nil }
        isSaving = true
        errorMessage = nil
        defer { isSaving = false }
        do {
            let result = try await store.sync(collectionID: collectionID, scope)
            switch result.status {
            case "success", "partial":
                notice = Self.syncNotice(name: collection?.name ?? "", result)
                noticeIsWarning = result.status == "partial"
            default:
                // A failed sync is an error, not a confirmation.
                errorMessage = result.message.isEmpty
                    ? L10n.string("The server could not sync the list.") : result.message
            }
            await refreshRecord()
            await loadItems()
            return result
        } catch {
            errorMessage = Self.describe(error)
            return nil
        }
    }

    nonisolated static func syncNotice(name: String, _ result: CollectionSyncResult) -> String {
        var sentences = [
            L10n.string("“{name}” has been synced.", arguments: ["name": name]),
            result.itemsMatched == 1
                ? L10n.string("1 title was matched.")
                : L10n.string("{count} titles were matched.", arguments: ["count": L10nFormat.count(result.itemsMatched)])
        ]
        if result.itemsUnmatched == 1 {
            sentences.append(L10n.string("1 title could not be matched."))
        } else if result.itemsUnmatched > 1 {
            sentences.append(L10n.string(
                "{count} titles could not be matched.",
                arguments: ["count": L10nFormat.count(result.itemsUnmatched)]))
        }
        return sentences.joined(separator: " ")
    }

    // MARK: - Smart preview

    /// Sends the draft's smart query to `previewCollection`, 300 ms after the
    /// last edit (`docs/collection-editor.md`).
    func schedulePreview() {
        previewTask?.cancel()
        previewTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 300_000_000)
            guard !Task.isCancelled else { return }
            await self?.runPreview()
        }
    }

    func runPreview() async {
        guard let draft, draft.isSmart, let scope = await scope() else { return }
        let query = draft.smartQuery
        guard query.hasCompleteRule else {
            preview = nil
            previewError = L10n.string("Add a complete rule to preview matching titles.")
            return
        }
        previewLoading = true
        previewError = nil
        defer { previewLoading = false }
        do {
            preview = try await store.preview(query: query, limit: 24, scope)
        } catch {
            preview = nil
            previewError = Self.describe(error)
        }
    }

    // MARK: - Delete

    /// `deleteCollection` with the record's ETag; returns true on success.
    func deleteRecord() async -> Bool {
        guard isOwner, let etag, let scope = await scope() else { return false }
        isSaving = true
        errorMessage = nil
        defer { isSaving = false }
        do {
            try await store.delete(id: collectionID, ifMatch: etag, scope)
            return true
        } catch {
            errorMessage = Self.describe(error)
            return false
        }
    }

    /// The capabilities the editor uses to decide which fields to offer.
    var capabilities: CollectionCapabilities? {
        editingCapabilities
    }

    /// Set by the session controller from the page's capabilities so the
    /// editor offers only the supported fields.
    var editingCapabilities: CollectionCapabilities?

    nonisolated static func isCancellation(_ error: Error) -> Bool {
        if case .network(let urlError) = error as? SiloAPIError, urlError.code == .cancelled { return true }
        return error is CancellationError
    }

    /// The server's own reason when it refused, otherwise the failure's
    /// message.
    nonisolated static func describe(_ error: Error) -> String {
        if case .problem(let problem) = error as? SiloAPIError {
            let explanation = problem.explanation
            return explanation.isEmpty ? problem.title : explanation
        }
        return LoadFailure.describe(error).message
    }
}
