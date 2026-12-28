//
//  SubtitleBrowseModel.swift
//  Astrid
//

import Foundation
import Observation

/// The subtitle browser dialog's view state and actions.
///
/// Presentation only: it holds no networking and never touches the player.
/// Everything crossing into Silo or the playback engine goes through
/// `SubtitleBrowseActing`, which the `PlayerSession` implements
/// (`PlayerSession+SubtitleBrowse`).
@MainActor
@Observable
final class SubtitleBrowseModel {
    /// The language a search asks for. Silo's provider search is scoped by
    /// media file and language (the server derives the title, year, episode
    /// and file hash from the file itself, so Astrid sends no query text):
    /// `languages` is a required list, and providers like SubSource search
    /// only the first language. There is therefore no "all languages" option
    /// — the picker is one language, starting on the profile's preferred
    /// subtitle language, or English when none is set (the same default the
    /// official Silo clients use).
    struct LanguageFilter: Equatable, Sendable {
        /// One canonical BCP 47 tag.
        let tag: String

        static let fallbackTag = "en"

        init(tag: String) {
            self.tag = tag
        }

        var displayName: String {
            SubtitleLanguageName.displayName(for: tag)
        }

        /// The language codes Silo's subtitle search and upload accept, in
        /// the order the official web client lists them, sorted by name.
        static let codes: [String] = [
            "en", "es", "fr", "de", "it", "pt", "pt-BR", "pt-PT", "nl", "pl", "ru", "zh",
            "ja", "ko", "ar", "tr", "sv", "da", "no", "fi", "hu", "cs", "ro", "he", "th",
            "vi", "el", "bg", "hr", "sk", "sl", "uk", "id", "ms", "hi", "ta", "te", "bn",
            "fa", "sr", "bs", "mk"
        ]

        static let choices: [LanguageFilter] = codes.map { LanguageFilter(tag: $0) }
            .sorted { $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending }

        /// The language a search starts on for the preferred subtitle
        /// language Silo resolves for the item (`effective_subtitle_language`
        /// on the watch state, else the `playback.subtitle_language` effective
        /// setting): the exact tag when it is one of the list, else its base
        /// language (Bokmål and Nynorsk open on the listed Norwegian; every
        /// English variant — `en`, `en-US`, `en-GB` — opens on English),
        /// else English.
        static func preferredDefault(profilePreference: String?) -> LanguageFilter {
            LanguageFilter(tag: SubtitleLanguageName.foldedTag(
                profilePreference ?? "", choices: codes))
        }

        /// BCP 47 spelling of a user preference (`en_us`, `pt_br` → `en-US`, `pt-BR`).
        static func canonical(_ value: String) -> String {
            SubtitleBrowseLanguageTagFormatter.canonical(value)
        }
    }

    /// What the results area shows.
    enum Phase: Equatable {
        /// Nothing searched yet.
        case idle
        /// A search is in flight.
        case searching
        /// The last search finished with results.
        case results
        /// The last search finished with no results.
        case empty
        /// The last search failed; a Retry repeats it.
        case failed(String)
    }

    /// What the provider probe found.
    enum ProviderState: Equatable {
        /// The probe is still in flight: Search waits for it rather than
        /// sending a provider fan-out that may be unavailable.
        case checking
        /// Providers are configured and the viewer may use them.
        case available
        /// The probe could not answer (an older server without the probe, or
        /// a transient failure): Search is attempted and the server's own
        /// answer decides.
        case unknown
        /// The server says the viewer may not search or download.
        case notAllowed(String)
        /// The server has no provider enabled or configured.
        case notConfigured(String)
    }

    /// Per-result download state.
    enum ResultState: Equatable {
        case idle
        case stored
        case retrieving
        /// The subtitle was retrieved, but activating it in the player failed.
        /// The server already stored it, so another download is disabled.
        case activationFailed(String)
        /// The download outcome is unknown (an uncertain response): the
        /// result must not be sent again from this dialog.
        case unconfirmed
    }

    /// One row of the results list, with the ranking facts the row shows.
    struct ResultRow: Identifiable, Equatable {
        let result: SubtitleSearchResult
        let index: Int
        /// The release matches the playing file's release (exact release
        /// match floats to the top and is marked in the row).
        let isExactReleaseMatch: Bool
        /// Another, better-ranked row is the same subtitle (same release,
        /// language and flags), so this row is marked as a duplicate.
        let isDuplicate: Bool

        var id: String { result.uniqueKey }
    }

    /// What the local-file upload area is doing. A chosen or dropped file is
    /// validated, sent to Silo once (`uploadSubtitle`, multipart — the file is
    /// transferred, then stored), and activated in the player exactly like a
    /// downloaded subtitle. No fabricated percentages: the transfer itself
    /// reports its real progress through `uploadFraction` when the session
    /// can measure it.
    enum UploadState: Equatable {
        case idle
        /// Stating what the upload is doing and, when measurable, how far the
        /// transfer has got (0...1).
        case uploading(filename: String, phase: UploadPhase, fraction: Double?)
        case failed(String)

        var isUploading: Bool {
            if case .uploading = self { return true }
            return false
        }
    }

    enum UploadPhase: Equatable {
        case preparing
        case uploading
        case loadingIntoPlayer
        case activating
    }

    // MARK: - State

    var identity: SubtitleMediaIdentity
    var providerState: ProviderState = .checking
    var queryText: String
    /// The language the viewer picked. Changing it clears the previous
    /// results through the explicit `setLanguage` method below.
    var language: LanguageFilter
    var phase: Phase = .idle
    var results: [SubtitleSearchResult] = []
    var warnings: [String] = []
    var retrievingKey: String?
    var storedKeys: Set<String> = []
    var resultStates: [String: ResultState] = [:]
    /// The languages the current results were searched for, to tell the
    /// viewer when a search found nothing.
    var searchedLanguages: [String] = []
    /// How many rows are shown; grows as the list is scrolled toward the end
    /// (the provider response is one list, delivered incrementally).
    var visibleCount: Int = SubtitleBrowseModel.pageSize
    /// The ranked results (server order refined by exact release matching)
    /// and duplicate marks.
    var ranked: [SubtitleResultRanking.Ranked] = []
    /// The token of the search whose results are on screen: a result from an
    /// earlier search (or another media) can never be shown.
    var activeSearchToken: SubtitleOperationToken?
    /// The local-file upload area's state.
    var uploadState: UploadState = .idle
    /// Whether a subtitle file is being dragged over the dialog (the drop
    /// zone highlights while this is true).
    var isDropTargeted = false
    /// The last upload failure, shown in the drop zone until cleared or a new
    /// file is chosen.
    var uploadError: String? {
        if case .failed(let message) = uploadState { return message }
        return nil
    }

    static let pageSize = 40

    @ObservationIgnored weak var model: PlayerModel?
    @ObservationIgnored let actor: any SubtitleBrowseActing
    @ObservationIgnored var searchTask: Task<Void, Never>?
    @ObservationIgnored var statusTask: Task<Void, Never>?
    @ObservationIgnored var uploadTask: Task<Void, Never>?
    /// Shows a selection failure above the list; the dialog stays open.
    var selectionError: String?
    /// A note shown when a drop carried several files: only the first was
    /// added.
    var multipleFilesNotice: String?
    @ObservationIgnored var selectionTask: Task<Void, Never>?
    @ObservationIgnored var searchGeneration: UInt64 = 0
    /// The language the viewer explicitly picked in this dialog, if any.
    /// Remembered per media; when nil, reopening follows Silo's preferred
    /// subtitle language.
    @ObservationIgnored var chosenLanguage: LanguageFilter?
    @ObservationIgnored var prepared = false
    @ObservationIgnored var isDismissed = false
    /// The key the viewer's edits are remembered under (server + profile +
    /// media file id). Nil in tests without a scope; the memory still works
    /// in-process under the media id alone.
    @ObservationIgnored let memoryKey: String
    @ObservationIgnored let memory: SubtitleBrowseMemory

    init(
        identity: SubtitleMediaIdentity,
        actor: any SubtitleBrowseActing,
        model: PlayerModel?,
        memory: SubtitleBrowseMemory? = nil,
        memoryScope: ProfileScope? = nil,
        defaultLanguage: LanguageFilter? = nil
    ) {
        let memory = memory ?? .shared
        self.identity = identity
        self.actor = actor
        self.model = model
        self.memory = memory
        self.memoryKey = memory.key(scope: memoryScope, mediaFileID: identity.mediaFileID)
        // Reopening for the same media keeps what the viewer typed and any
        // language they picked; a different media starts from its raw file
        // path (what the server searches by) and Silo's preferred subtitle
        // language. With no explicit pick, the language always follows the
        // preferred language Silo resolves.
        let fallbackLanguage = defaultLanguage ?? LanguageFilter.preferredDefault(profilePreference: nil)
        if let entry = memory.entry(for: memoryKey) {
            self.queryText = entry.query
            self.chosenLanguage = entry.chosenLanguage
            self.language = entry.chosenLanguage ?? fallbackLanguage
        } else {
            self.queryText = identity.searchQuery
            self.language = fallbackLanguage
        }
    }

    /// Remembers the viewer's current query (and any language they explicitly
    /// picked) for this media.
    func rememberQuery() {
        memory.remember(
            SubtitleBrowseMemory.Entry(query: queryText, chosenLanguage: chosenLanguage),
            for: memoryKey)
    }

    // MARK: - Lifecycle

    /// Called when the dialog opens. Checks the server's providers once; it
    /// never starts a search — the viewer presses Search.
    func prepare() {
        guard !prepared else { return }
        prepared = true
        probeProviders()
    }

    func probeProviders() {
        statusTask?.cancel()
        providerState = .checking
        statusTask = Task { [weak self] in
            guard let self else { return }
            let state = await self.actor.providerAvailability()
            guard !Task.isCancelled, !isDismissed else { return }
            providerState = state
        }
    }

    /// The dialog went away. A provider probe in flight is cancelled; a
    /// download already sent is never replayed, and its completion (and the
    /// track handoff) still runs in the session, which owns the playback
    /// state.
    func dismiss() {
        isDismissed = true
        statusTask?.cancel()
        statusTask = nil
        searchTask?.cancel()
        searchTask = nil
        searchGeneration &+= 1
        // A download/upload already sent to Silo is non-retryable: the
        // dialog never re-sends it. When the player closes the session
        // cancels the underlying request, so the task and its URLSession
        // transfer end together.
        if isBusy {
            uploadTask?.cancel()
            uploadTask = nil
            selectionTask?.cancel()
            selectionTask = nil
            retrievingKey = nil
        }
    }

    // MARK: - Derived state

    var canSearch: Bool {
        guard !queryText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        switch providerState {
        case .checking: return false
        // The server already said this viewer may not search, or has no
        // providers: nothing useful can be sent until the dialog is reopened.
        case .notAllowed, .notConfigured: return false
        case .available, .unknown: return true
        }
    }

    var isSearching: Bool { phase == .searching }
    var isRetrieving: Bool { retrievingKey != nil }
    var isUploading: Bool { uploadState.isUploading }
    /// Whether another subtitle can be started: one retrieval or one upload
    /// at a time, never both.
    var isBusy: Bool { isRetrieving || isUploading }

    /// The rows to show, incrementally revealed from the full result list.
    var visibleRows: [ResultRow] {
        let count = min(visibleCount, ranked.count)
        return (0..<count).map { index in
            let entry = ranked[index]
            return ResultRow(
                result: entry.result,
                index: index,
                isExactReleaseMatch: entry.isExactReleaseMatch,
                isDuplicate: entry.duplicateOfKey != nil)
        }
    }

    var resultCount: Int { ranked.count }
    var hasMoreRows: Bool { visibleCount < ranked.count }

    /// Loads the next page of rows as the list scrolls toward its end.
    func loadMoreIfNeeded(after index: Int) {
        guard index >= visibleCount - 10, visibleCount < ranked.count else { return }
        visibleCount = min(ranked.count, visibleCount + Self.pageSize)
    }

    func state(for row: ResultRow) -> ResultState {
        resultStates[row.id] ?? (storedKeys.contains(row.id) ? .stored : .idle)
    }

    func isRowDisabled(_ row: ResultRow) -> Bool {
        if isRetrieving || isUploading { return true }
        return state(for: row) != .idle
    }

    /// The search field's visible text is trimmed before it becomes the
    /// media search context; an edited query is a viewer's intent to narrow
    /// the search to that text, which is kept for the results header.
    var trimmedQuery: String {
        queryText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var emptyMessage: String {
        let languageText = searchedLanguages.isEmpty
            ? "in \(language.displayName)"
            : "in \(searchedLanguages.map(SubtitleLanguageName.displayName(for:)).joined(separator: ", "))"
        return String(localized: """
            No subtitles found for “\(identity.displayLine)” \(languageText). Try another language, or check the title.
            """)
    }
}

// MARK: - Session side

/// What the subtitle browser asks an open playback session to do.
@MainActor
protocol SubtitleBrowseActing: AnyObject {
    /// Whether this session can search and add subtitles right now, and the
    /// reason when it cannot.
    func providerAvailability() async -> SubtitleBrowseModel.ProviderState
    func search(mediaFileID: String, languages: [String], query: String) async throws -> SubtitleSearchResponse
    func addSubtitle(
        mediaFileID: String, result: SubtitleSearchResult, identity: SubtitleMediaIdentity
    ) async -> SubtitleAddOutcome
    /// Uploads a locally validated subtitle file to Silo and activates it in
    /// the player. `progress` reports the real transfer fraction (0...1) when
    /// it is measurable.
    func uploadSubtitle(
        mediaFileID: String, file: ValidatedSubtitleFile, identity: SubtitleMediaIdentity,
        progress: @escaping @MainActor (Double) -> Void,
        phase: @escaping @MainActor (SubtitleBrowseModel.UploadPhase) -> Void
    ) async -> SubtitleAddOutcome
    /// The token for an operation started now: the live media file and
    /// session, or nil when playback has ended.
    func currentSearchToken() -> SubtitleOperationToken?
    /// Whether a token still names the live media file and session.
    func isCurrentSearchToken(_ token: SubtitleOperationToken?, mediaFileID: String) -> Bool
}

/// The result of handing a downloaded subtitle to the playback engine.
enum SubtitleAddOutcome: Equatable {
    /// The subtitle is loaded and selected in the player; carries its
    /// canonical language tag.
    case activated(language: String)
    /// The subtitle was retrieved but could not be activated in the player.
    case activationFailed(String)
    /// The download's outcome is unknown; it may have been stored.
    case unknownOutcome(String)
    /// The subtitle was not retrieved.
    case failed(String)
}

/// Clears a subtitle confirmation after it has been on screen long enough to
/// read, unless a newer notice replaced it.
@MainActor
final class SubtitleToastTimer {
    static let shared = SubtitleToastTimer()
    var task: Task<Void, Never>?

    func scheduleClear(for toast: SubtitleBrowseToast, on model: PlayerModel?) {
        task?.cancel()
        guard let model else { return }
        task = Task { [weak model] in
            let seconds: Double = toast.kind == .success ? 4 : 6
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled else { return }
            guard let model, model.notice?.message == toast.message else { return }
            model.show(subtitleToast: nil)
        }
    }
}
