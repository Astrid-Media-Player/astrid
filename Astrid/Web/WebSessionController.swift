//
//  WebSessionController.swift
//  Astrid
//
//  The native session coordinator for the hosted frontend. It owns the
//  session models (ServerConnectionModel → SignInModel →
//  ProfilePickerModel → HomeModel) and the live PlaybackStage, answers every
//  bridge command by driving those models, and reports typed snapshots and
//  events to the frontend. React never reaches the network or the player
//  directly: everything crosses this controller.
//
import AppKit
import Foundation
import Network
import Observation
import SwiftData
@MainActor
@Observable
final class WebSessionController {
    // MARK: - Dependencies
    let modelContext: ModelContext
    let openExternal: (URL) -> Void
    /// The app's Sparkle updater setting, absent in standalone tests.
    let updates: (any AutomaticUpdatePreference)?
    // MARK: - Session models
    var connectionModel: ServerConnectionModel?
    var signInModel: SignInModel?
    var profileModel: ProfilePickerModel?
    var homeModel: HomeModel?
    /// The live player, one per window. The native video surface and SwiftUI
    /// player chrome render above the hosted frontend; this controller drives
    /// them and forwards their state.
    let playback = PlaybackStage()
    /// Whether the interface has a page to go back to, for the menu bar.
    var canGoBack = false
    @ObservationIgnored var notifications = WebNotificationQueue()
    @ObservationIgnored let playbackSourceResolver = PlaybackSourceResolver()
    // MARK: - Downloads

    /// The downloads capability reader. Injectable so tests can answer without
    /// a server; production uses the live client over the profile scope.
    @ObservationIgnored var downloadsCapabilityReader: (any DownloadCapabilityReading)?
    @ObservationIgnored var downloadsModel: DownloadCapabilityModel?
    /// The acting profile's managed download library and transfers.
    @ObservationIgnored var downloadsManager: DownloadManager?
    /// Injectable download operations/transport/store for tests; production
    /// uses the live client, URLSession transfer and Application Support.
    @ObservationIgnored var downloadsService: (any DownloadService)?
    @ObservationIgnored var downloadsFileTransfer: (any DownloadFileTransferring)?
    @ObservationIgnored var downloadsStore: OfflineDownloadStore?
    /// Optional free-disk-space reader for tests; production uses the store's
    /// volume capacity.
    @ObservationIgnored var downloadsAvailableDiskBytes: (@MainActor () -> Int64?)?
    /// Aggregate active-download percent shown in the Dock, or nil when no
    /// download is active. Updated with every library event.
    var downloadDockPercent: Int?
    /// Sleep/wake observers and the network path monitor for the download
    /// lifecycle. Installed when the profile's manager exists.
    @ObservationIgnored var downloadLifecycleObservers: [NSObjectProtocol] = []
    @ObservationIgnored var downloadsPathMonitor: NWPathMonitor?
    @ObservationIgnored var workspaceNotifications = NSWorkspace.shared.notificationCenter
    @ObservationIgnored var downloadsPathSatisfied = true
    /// Native folder picker injection for tests; production presents NSOpenPanel.
    @ObservationIgnored var downloadsDirectoryPicker: (@MainActor () async -> URL?)?
    /// A folder chosen in the picker and awaiting migration confirmation.
    @ObservationIgnored var pendingDownloadDirectory: PendingDownloadDirectory?
    @ObservationIgnored var productionDownloadStore: OfflineDownloadStore?
    @ObservationIgnored var activeDownloadDirectoryScopeURL: URL?
    @ObservationIgnored var downloadDirectoryMigration: WebDownloadDirectoryMigration?
    @ObservationIgnored var lastMigrationProgressEmit = Date.distantPast
    /// Test override for the built-in Application Support download root.
    @ObservationIgnored var downloadsDefaultDirectoryOverride: URL?
    /// Test hook for the macOS Finder reveal call.
    @ObservationIgnored var downloadsRevealHandler: (@MainActor ([URL]) -> Void)?
    @ObservationIgnored var liveTVModel: LiveTVModel?
    /// Silo Wrapped. Injectable so tests can script a server and a date.
    @ObservationIgnored var wrapped = WrappedModel()
    /// The collections client the bridge handlers read through. Injectable so
    /// tests can script a server; production uses the live `HomeClient`.
    @ObservationIgnored var collectionsClient: (any CollectionStore)?
    /// The admin activity reader (playback summary and jobs) behind
    /// `admin.activity`. Injectable so tests can script a server; production
    /// uses the live `HomeClient`.
    @ObservationIgnored var adminActivityClient: (any WebAdminActivityClient)?
    /// The library-management client (filesystem scan and metadata refresh)
    /// behind `libraryAdmin.*`. Injectable so tests can script a server;
    /// production uses the live `HomeClient`.
    @ObservationIgnored var libraryAdminClient: (any LibraryAdminClientProtocol)?
    /// The live library-management state for the acting administrator, made on
    /// first use and reset with the page caches (profile change, sign out).
    @ObservationIgnored var libraryAdminModel: LibraryAdminModel?
    /// Cues from Silo's admin channels, shared by everything that would poll.
    @ObservationIgnored lazy var adminEvents = makeAdminEvents()
    /// The session-level realtime events connection (Silo's events socket:
    /// the `catalog` channel for every profile, plus the admin-only `scans`
    /// channel). Started when a profile's Home becomes active and reset with
    /// the page caches.
    @ObservationIgnored var realtimeEvents: RealtimeEventsModel?
    /// The events socket client. Injectable so tests can script the stream;
    /// production uses the live WebSocket client.
    @ObservationIgnored var realtimeClient: (any ScanRealtimeStreaming)?
    /// Which cached pages the server's catalog has moved past.
    @ObservationIgnored let catalogSync = CatalogSyncState()

    // MARK: - Page caches

    var libraryModels: [String: LibraryModel] = [:]
    var browseModels: [String: BrowseGridModel] = [:]
    var sectionModels: [String: SectionBrowserModel] = [:]
    @ObservationIgnored var trackWatches: [String: WatchState] = [:]
    var titleSubtitleBrowser: SubtitleBrowseModel?
    var titleModels: [String: TitleDetailModel] = [:]
    var personModels: [String: PersonModel] = [:]
    var forYouModel: ForYouModel?
    var searchModel: SearchModel?
    var searchPreviewModel: SearchModel?
    var preferencesModel: AccountPreferencesModel?
    var subtitleSync: Task<WebSubtitleAppearance, Error>?
    /// The acting profile's interface language (`ui.app_language`): reads the
    /// effective setting and applies it to the interface. Made on first use
    /// and dropped with the page caches (profile change, sign-out).
    @ObservationIgnored var languageModel: AppLanguageModel?
    /// The environment that applies the resolved language to the process and
    /// announces changes. Injectable so tests run without writing user
    /// defaults; production is the shared environment.
    @ObservationIgnored var languageEnvironmentOverride: AppLanguageEnvironment?
    var languageEnvironment: AppLanguageEnvironment {
        if let languageEnvironmentOverride { return languageEnvironmentOverride }
        return .shared
    }
    /// The client the language read goes through (the effective settings
    /// read). Injectable so tests script it; production uses `HomeClient`.
    @ObservationIgnored var languageEffectiveReader: (any PreferencesReading)?
    /// The foreground observer that re-reads the language preference when
    /// Astrid becomes active again.
    @ObservationIgnored var languageActiveObserver: NSObjectProtocol?
    /// The title screen's theme-music player (one per session): plays the
    /// acting profile's theme music on title pages when its
    /// `ui.theme_music_enabled` setting is on, looping per
    /// `ui.theme_music_loop`, and stops on playback, sign-out and profile
    /// change. Reset with the page caches.
    var themeMusic: TitleThemeMusicModel?
    /// Whether the acting profile's theme-music preferences have been read
    /// from the effective settings for this page-cache lifetime.
    @ObservationIgnored var themeMusicPreferencesLoaded = false
    /// Orders the title screen's `title.themeMusic` reports: the bridge runs
    /// commands concurrently, so the newest report wins.
    @ObservationIgnored var themeMusicReportSequence: UInt64 = 0
    /// The client the theme-music player reads through (capability, effective
    /// settings, playback grants). Injectable so tests script a server;
    /// production uses the live `HomeClient`.
    @ObservationIgnored var themeMusicClient: (any ThemeSongReading)?
    /// The transport the theme-music player drives. Injectable so tests never
    /// produce audio; production uses the `AVPlayer` transport.
    @ObservationIgnored var themeMusicTransport: (any TitleThemeAudioTransport)?
    /// Set when a theme-capability read failed, so the shell knows theme
    /// music is off until Settings syncs again.
    @ObservationIgnored var themeMusicCapabilityUnavailable = false
    var metadataModels: [String: MetadataEditModel] = [:]
    /// The metadata client the editor models read through. Injectable so
    /// tests can script the curation routes; production uses the live client.
    @ObservationIgnored var metadataClient: (any MetadataEditClientProtocol)?
    /// The per-item "Refresh Metadata" state for the card and title menus,
    /// made on first use and reset with the page caches (profile change, sign
    /// out).
    @ObservationIgnored var itemRefreshModel: ItemMetadataRefreshModel?
    /// The per-item refresh client behind `metadata.itemRefresh`. Injectable
    /// so tests can script a server; production uses the live `HomeClient`.
    @ObservationIgnored var itemRefreshClient: (any ItemMetadataRefreshClientProtocol)?
    /// The multi-title writes behind `bulk.apply`. Injectable so tests can
    /// script a server; production uses the live `HomeClient`.
    @ObservationIgnored var bulkTitleEditor: (any BulkTitleEditing)?
    /// Waits between per-item refresh job polls. Injectable so tests script
    /// job progression without real `Retry-After` delays; production sleeps.
    @ObservationIgnored var itemRefreshSleep: (@Sendable (Duration) async throws -> Void)?
    /// The item read used to obtain fresh artwork URLs after an artwork
    /// change through the Images tab. Injectable so tests can script it;
    /// production uses the live `HomeClient`.
    @ObservationIgnored var artworkReader: (any TitleReading)?
    /// The library page's Collections and Library tabs, keyed by their
    /// library/collection source and dropped with the page caches.
    var libraryCollectionsModels: [String: LibraryCollectionsModel] = [:]
    var catalogGridModels: [String: LibraryCatalogModel] = [:]
    /// Cached `getCatalogFilters` genre lists per library for the filter menu.
    var libraryFilterOptions: [String: CatalogFilterOptions] = [:]
    /// Cached alphabet indexes per library, filters and order.
    var libraryLetterIndexes: [String: CatalogLetters] = [:]
    /// Cached `getCatalogSearchCapabilities` read for the `letter_index` gate.
    var catalogSearchCapabilities: SearchCapabilities?
    /// The Collections page's model (personal, shared and server collections,
    /// capabilities, templates and discovery lists), dropped with the caches.
    var collectionsModel: CollectionsModel?
    /// One editor/detail model per collection, keyed by `source/id`, dropped
    /// with the page caches.
    var collectionEditors: [String: CollectionEditorModel] = [:]
    /// The last collection capabilities read, so the editor's schema and the
    /// page's create flow share one answer per profile.
    var collectionCapabilities: CollectionCapabilities?
    /// The in-flight capability read for the active profile, shared by the
    /// snapshot check, Settings and library navigation.
    @ObservationIgnored var collectionCapabilitiesTask: Task<CollectionCapabilities?, Never>?
    /// The collections capability reader. Injectable so tests script it;
    /// production uses the live `HomeClient`.
    @ObservationIgnored var collectionCapabilitiesReader: (any CollectionCapabilityReading)?
    /// The client-side default library tab preference, scoped to the saved
    /// server, account and acting profile. Injectable so tests use an isolated
    /// defaults suite.
    @ObservationIgnored var defaultLibraryTabStore = DefaultLibraryTabStore()
    /// The shared image caches, cleared of a server's artwork when its session
    /// ends. Injectable for tests.
    @ObservationIgnored var artworkPipeline = ArtworkImagePipeline.shared
    /// Where this Mac's interface switches are saved. Injectable for tests.
    @ObservationIgnored var localPreferences = UserDefaults.standard
    /// The date the seasonal calendar is read for. Injectable for tests.
    @ObservationIgnored var seasonalDate: @MainActor () -> Date = { .now }
    @ObservationIgnored var seasonalDateObservers: [NSObjectProtocol] = []
    /// Series season/episode counts for card subtitles (`catalog.seriesCounts`),
    /// cached per acting profile and dropped with the page caches.
    var seriesCounts: [String: WebSeriesCounts] = [:]
    var seriesRefreshTask: Task<Void, Never>?
    var seriesGeneration = 0
    var staleSeriesPages: Set<String> = []
    var seriesCountInFlight: Set<String> = []
    /// The profile the page caches belong to. The pages capture a profile's
    /// scope at creation, so a cache entry is only reusable for that profile.
    var pageProfileID: String?

    /// Per-item artwork revisions (see `WebArtworkRevisions`): bumped whenever
    /// the bridge confirms an artwork change for an item, so the artwork URLs
    /// sent to the web view for that item carry a fresh token and the web
    /// view's image cache cannot keep serving the replaced bytes.
    @ObservationIgnored let artworkRevisions = WebArtworkRevisions()

    // MARK: - Saved server

    var reloadServer = false
    @ObservationIgnored var serverNames: [String: String] = [:]
    @ObservationIgnored var readServerName: (URL) async throws -> String = { url in
        let client = SiloAPIClient(timeoutSeconds: 4)
        defer { client.invalidate() }
        return try await client.fetchServerName(baseURL: url)
    }
    var serverDraft: ServerConnectionModel?
    var savedServer: SavedServerRef?
    var didResumeProfile = false

    /// The remembered-profile store (the profile this server was last watched
    /// as, for an offline launch), injectable for tests.
    @ObservationIgnored var rememberedProfiles = RememberedProfileStore()

    // MARK: - Connection availability

    /// The connection-interruption bookkeeping and monitor for the session
    /// (see WebSessionController+ConnectionInterruption.swift).
    let interruption = ConnectionInterruptionState()
    @ObservationIgnored let mac = MacFeatures()

    // MARK: - Bridge

    /// Emits an event to the frontend. Set by the host (WebHostView) to the
    /// bridge's emit.
    var emit: ((String, WebJSON?) -> Void)?
    var lastSnapshot: WebAppStateSnapshot?
    var redirectObserver: NSObjectProtocol?
    var verificationObserver: NSObjectProtocol?
    /// Native bridge, web view and frontend state read by Astrid Diagnostics.
    /// Updated by the hosting web view and bridge; never exposed to the
    /// frontend.
    @ObservationIgnored var webRuntimeStatus = WebRuntimeDiagnosticStatus()

    // MARK: - Playback

    var resumePrompt: ResumePrompt?
    @ObservationIgnored var playbackClaim = PlaybackClaim()
    /// The measured capability probe new starts negotiate with. Injectable for
    /// tests; production measures the current Mac.
    @ObservationIgnored var playbackCapabilityProbe: PlaybackCapabilityProbe?
    // Test seams: host presentation availability and offline player launch.
    @ObservationIgnored var playerPresentationAvailable: @MainActor () -> Bool = { true }
    @ObservationIgnored var offlinePlaybackStartHandler: (@MainActor (PlaybackRequest) async -> Void)?

    // MARK: - Init

    init(
        modelContext: ModelContext,
        openExternal: @escaping (URL) -> Void,
        updates: (any AutomaticUpdatePreference)? = nil
    ) {
        modelContext.autosaveEnabled = false
        self.modelContext = modelContext
        self.openExternal = openExternal
        self.updates = updates
        AstridDiagnosticHub.shared.controller = self
        playback.playbackContainer = modelContext.container
        observeLanguageEnvironment()
        begin()
        observeRedirects()
        observePlayback()
        observeSeasonalDate()
        playback.onItemEnded = { [weak self] request in
            guard let self else { return }
            self.handleEndOfMedia(request.endOfMediaAction(
                playingNextDismissed: self.playback.isPlayingNextDismissed,
                resolvedEpisode: self.playback.model?.automaticEpisodeID))
        }
        playback.onSessionStopped = { [weak self] request in
            self?.playbackDidStop(request)
        }
        playback.profileScope = { [weak self] in
            await self?.scope()
        }
        configurePlaybackSourceResolver()
    }

    deinit {
        // Nonisolated like the other session models: a synthesized isolated
        // deinit crashes the Swift 6.4.2 concurrency runtime's main-executor
        // check. Observer removal happens in `stop()`.
    }

    // `stop()`, boot, the snapshot and the event emitters live in
    // `WebSessionController+Lifecycle.swift` so this type body stays within
    // the lint type-body length limit.

    // MARK: - Stage transitions

    func enterConnection() {
        stopWatchingAvailability()
        ServerDiagnosticStore.shared.reset()
        connectionModel = ServerConnectionModel()
        signInModel = nil
        profileModel = nil
        homeModel = nil
        clearPageCaches()
        observeConnection()
    }

    func enterSignIn() {
        guard let server = savedServer ?? readSavedServer() else {
            enterConnection()
            return
        }
        savedServer = server
        stopWatchingAvailability()
        connectionModel = nil
        signInModel = SignInModel(
            flow: SignInFlow(client: AuthenticationClient(), openBrowser: SystemBrowser.open),
            baseURL: server.baseURL,
            serverID: server.serverID
        )
        profileModel = nil
        homeModel = nil
        didResumeProfile = false
        clearPageCaches()
        signInModel?.deploymentIdentity = { url in
            try await SiloAPIClient().fetchServerIdentity(baseURL: url)
        }
        signInModel?.onRestoringSession = { [weak self] in self?.startWatchingAvailability() }
        signInModel?.onSessionRevoked = { [weak self] in
            self?.forgetRememberedProfile()
            self?.removeCachedArtwork(forServer: server.baseURL)
        }
        signInModel?.onChange = { [weak self] in
            self?.reconcile()
            self?.emitSignInChanged()
        }
        observeSignIn()
        Task { [weak self, weak model = signInModel] in
            guard let self, let model, self.signInModel === model else { return }
            await model.loadOffer()
            guard self.signInModel === model else { return }
            if model.signedInAccount == nil { self.stopWatchingAvailability() }
            self.reconcile()
            self.emitSignInChanged()
        }
    }

    func makePicker() {
        guard let signInModel, let account = signInModel.signedInAccount, profileModel == nil else { return }
        profileModel = ProfilePickerModel(
            client: ProfileClient(),
            baseURL: signInModel.baseURL,
            accountName: account.displayName,
            accessToken: { [signInModel] in await signInModel.currentAccessToken() },
            endSession: { [signInModel] openURL in await signInModel.signOut(openURL: openURL) },
            rememberProfile: { [weak self] profile in self?.rememberProfile(profile) },
            rememberedProfile: rememberedProfileSnapshot()
        )
        profileModel?.onProfilesChanged = { [weak self, weak model = profileModel] in
            if let model { self?.synchronizeProfilePhotos(model) }
        }
        observeProfiles()
        // The picker screen requests the list as soon as the session snapshot
        // says the picker is shown. There is no separate background read here:
        // the single-flight `load()` answers whichever request arrives first.
    }

    func makeHome(_ profile: AccountProfile) {
        guard let profileModel else { return }
        // Page caches capture the scope of the profile they were created for;
        // a different profile must never inherit another profile's pages.
        if let pageProfileID, pageProfileID != profile.id {
            clearPageCaches()
        }
        pageProfileID = profile.id
        let model = HomeModel(
            client: HomeClient(),
            baseURL: profileModel.baseURL,
            profile: profile,
            accountName: profileModel.accountName,
            scope: { [profileModel] in await profileModel.scope(for: profile) },
            posterWidth: { Self.posterWidthInPixels }
        )
        homeModel = model
        if !isServerUnavailable {
            Task { [weak self] in
                guard let self, self.homeModel === model else { return }
                // Playback can start before Settings is ever opened.
                _ = try? await self.syncSubtitleSettings()
            }
        }
        // The home screen is requested as soon as the session snapshot says a
        // profile is selected. Starting the read here as well would race the
        // request; both callers wait on the same single-flight `load()`.
        //
        // The session's realtime events connection opens with the profile,
        // not with any scan/refresh action: new media discovered by Silo from
        // any origin reaches the app as it happens.
        if !isServerUnavailable { startRealtimeEventsIfNeeded() }
        // Creates the local download manager even on an offline launch; the
        // capability read and registry sync are skipped while unavailable.
        refreshDownloadCapability()
        refreshLiveTVCapability()
        // The profile's interface language (`ui.app_language`) is read with
        // the profile's effective settings and applied before its first
        // screen settles.
        if !isServerUnavailable {
            Task { [weak self] in
                await self?.refreshAppLanguage()
            }
        }
        // Only a profile whose default tab is Collections needs the capability
        // before entering a library. Other profiles read it lazily when
        // Settings opens or when the Collections tab is displayed.
        Task { [weak self] in
            guard let self, self.currentDefaultLibraryTab == .collections else { return }
            await self.ensureCollectionCapabilitiesForActiveProfile()
        }
        // Keep any launch interruption in place as the remembered Home opens.
        startWatchingAvailability()
    }

    func clearPageCaches() {
        // A departing profile takes the availability watch with it: the next
        // profile starts its own against the same server.
        stopWatchingAvailability()
        stopRealtimeEvents()
        catalogSync.reset()
        retireDownloadsModel()
        retireLiveTV()
        // A minimised player, or a title still resolving, uses the departing profile.
        playbackClaim.claim()
        if playback.model != nil, !playback.isOfflinePlayback { playback.stop() }
        libraryAdminModel?.reset()
        itemRefreshModel?.reset()
        libraryModels = [:]
        browseModels = [:]
        sectionModels = [:]
        dismissTitleBrowser()
        trackWatches = [:]
        titleModels = [:]
        personModels = [:]
        forYouModel = nil
        searchModel = nil
        searchPreviewModel = nil
        preferencesModel = nil
        playback.resetProfilePreferences()
        subtitleSync = nil
        SubtitleAppearance.shared.apply(nil)
        languageModel = nil
        resetThemeMusic()
        metadataModels = [:]
        libraryCollectionsModels = [:]
        catalogGridModels = [:]
        libraryFilterOptions = [:]
        libraryLetterIndexes = [:]
        catalogSearchCapabilities = nil
        collectionsModel = nil
        collectionEditors = [:]
        collectionCapabilitiesTask?.cancel()
        collectionCapabilitiesTask = nil
        collectionCapabilities = nil
        seriesRefreshTask?.cancel()
        seriesRefreshTask = nil
        invalidateSeriesCounts()
        staleSeriesPages.removeAll()
        artworkRevisions.reset()
        pageProfileID = nil
    }
}
