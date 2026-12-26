//
//  MetadataEditModel.swift
//  Astrid
//
//  The state machine behind the "Edit Metadata…" dialog. It reads the item's
//  current metadata through `getCatalogItem`, offers the documented curation
//  operations — partial metadata edit and provider match repair (hints,
//  search, apply) — and reports each answer back to the dialog. Refreshing,
//  rebuilding and resetting are jobs, which `ItemMetadataRefreshModel` runs.
//
//  Authorization is the server's: administrators and accounts holding
//  `metadata_curation` may call these routes, anyone else receives a `403`
//  the dialog shows.
//

import Foundation
import Observation

/// The metadata fields the editor can change, each read from `TitleDetail`
/// and written back through `updateAdminItemMetadata`.
nonisolated struct MetadataEditDraft: Equatable, Sendable {
    var title: String = ""
    var sortTitle: String = ""
    var originalTitle: String = ""
    var overview: String = ""
    var tagline: String = ""
    var year: String = ""
    var releaseDate: String = ""
    var firstAirDate: String = ""
    var lastAirDate: String = ""
    var airDate: String = ""
    var airTime: String = ""
    var airTimezone: String = ""
    var runtime: String = ""
    var contentRating: String = ""
    var genres: String = ""
    var studios: String = ""
    var networks: String = ""
    var countries: String = ""
    var ratingImdb: String = ""
    var ratingTmdb: String = ""
    var ratingRTCritic: String = ""
    var ratingRTAudience: String = ""
    var imdbID: String = ""
    var tmdbID: String = ""
    var tvdbID: String = ""
    var seasonNumber: String = ""
    var episodeNumber: String = ""

    /// Builds the draft from the item's metadata.
    init(detail: MetadataAdminDetail) {
        title = detail.title
        sortTitle = detail.sortTitle
        originalTitle = detail.originalTitle
        overview = detail.overview
        tagline = detail.tagline
        year = detail.year.map(String.init) ?? ""
        releaseDate = detail.releaseDate
        firstAirDate = detail.firstAirDate
        lastAirDate = detail.lastAirDate
        airDate = detail.airDate
        airTime = detail.airTime
        airTimezone = detail.airTimezone
        runtime = detail.runtime.map(String.init) ?? ""
        contentRating = detail.contentRating
        genres = detail.genres.joined(separator: ", ")
        studios = detail.studios.joined(separator: ", ")
        networks = detail.networks.joined(separator: ", ")
        countries = detail.countries.joined(separator: ", ")
        ratingImdb = detail.ratingImdb.map(Self.text) ?? ""
        ratingTmdb = detail.ratingTmdb.map(Self.text) ?? ""
        ratingRTCritic = detail.ratingRTCritic.map(String.init) ?? ""
        ratingRTAudience = detail.ratingRTAudience.map(String.init) ?? ""
        imdbID = detail.imdbID
        tmdbID = detail.tmdbID
        tvdbID = detail.tvdbID
        seasonNumber = detail.seasonNumber.map(String.init) ?? ""
        episodeNumber = detail.episodeNumber.map(String.init) ?? ""
    }

    init() {}

    private static func text(_ value: Double) -> String {
        value.rounded() == value ? String(Int(value)) : String(format: "%.1f", value)
    }

    /// Parses a list field: comma-separated values, trimmed, blanks dropped.
    /// The `known` names that contain a comma ("Skydance Media, LLC") stay whole.
    static func list(_ text: String, keeping known: [String] = []) -> [String] {
        let whole = known.filter { $0.contains(",") }.sorted { $0.count > $1.count }
        var rest = text
        for (index, name) in whole.enumerated() {
            rest = rest.replacingOccurrences(of: name, with: "\u{0}\(index)\u{0}")
        }
        return rest.split(separator: ",").map { part in
            var value = part.trimmingCharacters(in: .whitespacesAndNewlines)
            for (index, name) in whole.enumerated() {
                value = value.replacingOccurrences(of: "\u{0}\(index)\u{0}", with: name)
            }
            return value
        }
        .filter { !$0.isEmpty }
    }
}

// MARK: - Model

@MainActor
@Observable
final class MetadataEditModel {
    enum Loading: Equatable {
        case idle
        case loading
        case loaded
        case failed(LoadFailure)
    }

    /// A match known to be taking long enough that the dialog says so.
    enum MatchPhase: Equatable {
        case idle
        case loadingHints
        case searching
        case applying
    }

    let itemID: String
    private(set) var loading: Loading = .idle
    private(set) var capabilities: AdminCatalogCapabilities?
    private(set) var detail: MetadataAdminDetail?
    /// Whether the account may curate metadata (an administrator or an account
    /// holding `metadata_curation`). `nil` while the capability is unknown.
    private(set) var canCurate: Bool?
    var draft = MetadataEditDraft() {
        didSet { draftRevision += 1 }
    }
    private var draftRevision = 0

    /// The action in flight, so buttons disable while it runs.
    private(set) var isSaving = false
    private(set) var matchPhase: MatchPhase = .idle
    /// The last error, as the server described it (a 403 says the account may
    /// not curate; a 422 names the field).
    var errorMessage: String?
    /// The last success line, cleared when another action starts.
    var notice: String?
    private(set) var matchHints: ItemMatchHints?
    private(set) var matchResults: MatchCandidates?
    internal(set) var matchQuery = ""
    internal(set) var matchYear = ""
    /// External IDs typed into the match form (seeded from scanner hints).
    internal(set) var matchImdbID = ""
    internal(set) var matchTmdbID = ""
    internal(set) var matchTvdbID = ""
    /// Provider IDs for non-video items (`isbn`, …), keyed by provider.
    internal(set) var matchProviderIDs: [String: String] = [:]
    private(set) var matchLibraryID: String?
    /// Set when an applied match moved the item to a new identity; the shell
    /// follows it.
    private(set) var appliedContentID: String?

    // Images tab (`MetadataEditModel+Images.swift`).
    /// `.idle` until the first read; `.loaded` afterwards, even when the item
    /// has no choices, so "not read yet" never looks like "nothing found".
    internal(set) var imagesLoading: Loading = .idle
    /// The read in flight, which later callers join.
    internal(set) var imagesLoad: Task<Void, Never>?
    internal(set) var imageChoices: [ItemImageChoice] = []
    internal(set) var imageCurrent = CurrentItemImages()
    internal(set) var imageProviderErrors: [String: String] = [:]
    /// `original_url` applied this session per slot type.
    internal(set) var appliedImages: [String: String] = [:]
    internal(set) var imageSlot: ImageSlot = .poster
    internal(set) var imageSelectedChoice: ItemImageChoice?
    internal(set) var imageTextlessOnly = false
    internal(set) var imageProviderFilter: String?
    internal(set) var imageError: String?
    internal(set) var isApplyingImage = false

    var imagesError: String? {
        get { imageError }
        set { imageError = newValue }
    }

    /// The last confirmed artwork change this session (`applyImage` /
    /// `uploadImage`): the slot type changed and the signed artwork URL the
    /// server answered with. The bridge reads it after a successful apply to
    /// refresh the affected item's artwork everywhere.
    internal(set) var appliedArtwork: AppliedArtwork?

    nonisolated struct AppliedArtwork: Equatable, Sendable {
        /// `poster`, `backdrop`, `logo` or `still`.
        let type: String
        /// The server's signed artwork URL for the new image, when it answered
        /// one (a relative path is resolved against the acting server).
        let imageURL: String?
    }

    @ObservationIgnored let client: any MetadataEditClientProtocol
    @ObservationIgnored let scope: @MainActor () async -> ProfileScope?
    @ObservationIgnored private var loadTask: Task<Void, Never>?

    init(
        itemID: String,
        client: any MetadataEditClientProtocol = HomeClient(),
        scope: @escaping @MainActor () async -> ProfileScope?
    ) {
        self.itemID = itemID
        self.client = client
        self.scope = scope
    }

    /// Whether the draft has been edited since the detail landed.
    var hasChanges: Bool {
        guard let detail else { return false }
        // A draft that cannot be saved as typed has been changed.
        guard let body = try? MetadataEditBuilder.body(draft: draft, original: detail) else { return true }
        return !body.isEmpty
    }

    /// Whether a provider reset is offered (the server advertises it).
    var offersReset: Bool { capabilities?.itemMetadataReset ?? false }

    /// Whether match hints are served.
    var offersMatchHints: Bool { capabilities?.itemMatchHints ?? false }

    /// Reads capabilities and the item's metadata.
    func load() async {
        if let loadTask { await loadTask.value; return }
        loading = .loading
        let task = Task { [weak self] in
            guard let self else { return }
            await self.performLoad()
        }
        loadTask = task
        await task.value
    }

    private func performLoad() async {
        guard let profileScope = await scope() else {
            loading = .failed(LoadFailure(kind: .signedOut))
            return
        }
        do {
            // Capabilities first: a caller that may not curate gets a clean
            // "not allowed" without the detail read being mistaken for one.
            let capabilities = await client.curationCapabilities(profileScope)
            self.capabilities = capabilities
            let detail = try await client.metadataDetail(itemID: itemID, profileScope)
            self.detail = detail
            draft = MetadataEditDraft(detail: detail)
            canCurate = capabilities?.canCurate ?? true
            loading = .loaded
            if !(capabilities?.canCurate ?? true) {
                errorMessage = L10n.string("This account can't edit metadata.")
            }
            if offersMatchHints { await loadMatchHints(libraryID: matchLibraryID) }
            // Scanner hints are optional and may fail independently of the item read.
            if matchQuery.isEmpty { matchQuery = detail.title }
            if matchYear.isEmpty, let year = detail.year, year > 0 { matchYear = String(year) }
        } catch {
            canCurate = canCurate ?? false
            loading = .failed(LoadFailure.describe(error))
        }
    }

    /// Writes the changed fields through `updateAdminItemMetadata`, locking
    /// each so a refresh keeps it, then adopts the refreshed detail the server
    /// answers with.
    @discardableResult
    func save(locks: MetadataLockChanges = .init()) async -> Bool {
        guard let detail else {
            if case .failed(let failure) = loading {
                errorMessage = failure.message
            } else {
                errorMessage = L10n.string("This account can't edit metadata.")
            }
            return false
        }
        var body: MetadataEditBody
        do {
            body = try MetadataEditBuilder.body(draft: draft, original: detail, locks: locks)
        } catch {
            errorMessage = error.message
            return false
        }
        guard !body.isEmpty else {
            notice = L10n.string("No changes to save.")
            return true
        }
        guard let profileScope = await scope() else {
            errorMessage = LoadFailure(kind: .signedOut).message
            return false
        }
        isSaving = true
        errorMessage = nil
        notice = nil
        defer { isSaving = false }
        do {
            if case .value = body.lockedFields {
                // Silo replaces the whole list, and choosing an image or
                // another curator may have locked something since it was read.
                let latest = try await client.metadataDetail(itemID: itemID, profileScope)
                body.lockedFields = try MetadataEditBuilder.body(
                    draft: draft, original: detail.withLockedFields(latest.lockedFields), locks: locks
                ).lockedFields
            }
            let updated = try await client.updateMetadata(itemID: itemID, body: body, profileScope)
            adopt(updated)
            notice = L10n.string("Metadata saved.")
            return true
        } catch {
            errorMessage = Self.describe(error)
            return false
        }
    }

    /// Clears the transient success / error feedback, so a notice from one
    /// dialog action (an image applied, a refresh queued) does not follow the
    /// person to another tab or another dialog opening.
    func clearFeedback() {
        errorMessage = nil
        notice = nil
    }

    /// Discards local edits back to the loaded detail.
    func revert() {
        if let detail { draft = MetadataEditDraft(detail: detail) }
        errorMessage = nil
        notice = nil
    }

    /// Reads the scanner's title/year/provider-ID hints for the match form.
    func loadMatchHints(libraryID: String? = nil) async {
        guard let profileScope = await scope() else { return }
        matchPhase = .loadingHints
        if let libraryID, !libraryID.isEmpty { matchLibraryID = libraryID }
        defer { if matchPhase == .loadingHints { matchPhase = .idle } }
        do {
            let hints = try await client.matchHints(
                itemID: itemID, libraryID: matchLibraryID, profileScope
            )
            matchHints = hints
            if matchQuery.isEmpty { matchQuery = hints.title.trimmingCharacters(in: .whitespacesAndNewlines) }
            if matchYear.isEmpty, hints.year > 0 { matchYear = String(hints.year) }
            if matchImdbID.isEmpty { matchImdbID = hints.providerIDs["imdb"] ?? "" }
            if matchTmdbID.isEmpty { matchTmdbID = hints.providerIDs["tmdb"] ?? "" }
            if matchTvdbID.isEmpty { matchTvdbID = hints.providerIDs["tvdb"] ?? "" }
        } catch {
            // Keep the item usable and preserve any existing editor error.
            matchHints = nil
        }
    }

    /// Searches providers for match candidates (`searchAdminItemMatches`).
    @discardableResult
    func searchMatches() async -> Bool {
        guard let profileScope = await scope() else {
            errorMessage = LoadFailure(kind: .signedOut).message
            return false
        }
        matchPhase = .searching
        errorMessage = nil
        notice = nil
        defer { matchPhase = .idle }
        var body = ItemMatchSearchBody()
        let query = matchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        if !query.isEmpty { body.title = query }
        if let year = Int(matchYear.trimmingCharacters(in: .whitespacesAndNewlines)) { body.year = year }
        let imdb = matchImdbID.trimmingCharacters(in: .whitespacesAndNewlines)
        let tmdb = matchTmdbID.trimmingCharacters(in: .whitespacesAndNewlines)
        let tvdb = matchTvdbID.trimmingCharacters(in: .whitespacesAndNewlines)
        if !imdb.isEmpty { body.imdbID = imdb }
        if !tmdb.isEmpty { body.tmdbID = tmdb }
        if !tvdb.isEmpty { body.tvdbID = tvdb }
        let generic = matchProviderIDs.filter { !$0.value.isEmpty }
        if !generic.isEmpty { body.providerIDs = generic }
        body.libraryID = matchLibraryID
        body.limit = 100
        do {
            matchResults = try await client.searchMatches(itemID: itemID, body: body, profileScope)
            return true
        } catch {
            errorMessage = Self.describe(error)
            return false
        }
    }

    /// Applies a chosen candidate (`applyAdminItemMatch`) and reloads the
    /// item, which may now have a new identity.
    @discardableResult
    func applyMatch(_ candidate: MatchCandidate) async -> Bool {
        let ids = candidate.providerIDs.filter { !$0.value.isEmpty }
        guard !ids.isEmpty else {
            errorMessage = L10n.string("This match has no provider IDs to apply.")
            return false
        }
        guard let profileScope = await scope() else {
            errorMessage = LoadFailure(kind: .signedOut).message
            return false
        }
        matchPhase = .applying
        errorMessage = nil
        notice = nil
        defer { matchPhase = .idle }
        do {
            let applied = try await client.applyMatch(
                itemID: itemID,
                body: ApplyMatchBody(providerIDs: ids, libraryID: matchLibraryID),
                profileScope
            )
            appliedContentID = applied.contentID
            if applied.contentID != itemID,
               let refreshed = try? await client.metadataDetail(itemID: applied.contentID, profileScope) {
                adopt(refreshed)
            } else if let refreshed = try? await client.metadataDetail(itemID: itemID, profileScope) {
                adopt(refreshed)
            }
            notice = applied.contentID != itemID
                ? L10n.string("Match applied. The title now has a new identity.")
                : L10n.string("Match applied.")
            return true
        } catch {
            errorMessage = Self.describe(error)
            return false
        }
    }

    private func adopt(_ refreshed: MetadataAdminDetail) {
        let kindChanged = detail?.kind != refreshed.kind
        detail = refreshed
        draft = MetadataEditDraft(detail: refreshed)
        if kindChanged {
            imageSlot = Self.validSlot(imageSlot, kind: refreshed.kind)
            imagesLoading = .idle
            imageChoices = []
            imageCurrent = CurrentItemImages()
            imageProviderErrors = [:]
            appliedImages = [:]
            imageSelectedChoice = nil
            imageTextlessOnly = false
            imageProviderFilter = nil
        }
    }

    /// The server's own explanation for a refused request, so a validation
    /// error names the field and a permission error says who may do this.
    static func describe(_ error: Error) -> String {
        if case .problem(let problem) = error as? SiloAPIError {
            if problem.status == 403 {
                return L10n.string("This account can't edit metadata.")
            }
            let explanation = problem.explanation
            return explanation.isEmpty ? problem.title : explanation
        }
        let failure = LoadFailure.describe(error)
        return failure.message
    }
}
