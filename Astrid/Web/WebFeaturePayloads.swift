//
//  WebFeaturePayloads.swift
//  Astrid
//
//  The feature payloads the native session reports to the hosted frontend, in
//  lockstep with the feature payload types in Frontend/src/bridge/types.ts.
//  Core session and browsing wire shapes; the section browser, detail and
//  person shapes and the native-model mapping live in
//  WebFeaturePayloads+Section.swift, WebFeatureDetailPayloads.swift and
//  WebFeatureMapper.swift.
//

import Foundation

// MARK: - Loading / failure

nonisolated enum WebLoadingState: String, Codable, Equatable, Sendable {
    case idle
    case loading
    case loaded
    case failed
    case unavailable
}

nonisolated struct WebLoadFailure: Codable, Equatable, Sendable {
    enum Kind: String, Codable, Sendable {
        case unreachable
        case signedOut
        case noAccess
        case refused
        case unreadable
    }

    let kind: Kind
    let title: String
    let message: String
    let canRetry: Bool

    init(_ failure: LoadFailure) {
        kind = Self.map(failure.kind)
        title = failure.title
        message = failure.message
        canRetry = failure.canRetry
    }

    private static func map(_ kind: LoadFailure.Kind) -> Kind {
        switch kind {
        case .unreachable: .unreachable
        case .signedOut: .signedOut
        case .noAccess: .noAccess
        case .refused: .refused
        case .unreadable: .unreadable
        }
    }
}

// MARK: - Connection

nonisolated struct WebConnectionState: Codable, Equatable, Sendable {
    static let schemaVersion = "connection.state.v1"
    var hasSavedServers = false

    let schema: String
    let address: String
    let transport: String
    let port: String
    let isConnecting: Bool
    let errorMessage: String?
    let transportWarning: String?
    let candidates: [String]
    let attempts: [WebConnectionAttempt]
    let connectedServer: WebConnectedServer?

    init(
        address: String,
        transport: String,
        port: String,
        isConnecting: Bool,
        errorMessage: String?,
        transportWarning: String?,
        candidates: [String],
        attempts: [WebConnectionAttempt],
        connectedServer: WebConnectedServer?
    ) {
        schema = Self.schemaVersion
        self.address = address
        self.transport = transport
        self.port = port
        self.isConnecting = isConnecting
        self.errorMessage = errorMessage
        self.transportWarning = transportWarning
        self.candidates = candidates
        self.attempts = attempts
        self.connectedServer = connectedServer
    }
}

nonisolated struct WebConnectionAttempt: Codable, Equatable, Sendable {
    let address: String
    let outcome: String
    let summary: String
}

nonisolated struct WebConnectedServer: Codable, Equatable, Sendable {
    let baseURL: String
    let serverID: String?
    let needsSetup: Bool
    let isEncrypted: Bool
}

// MARK: - Sign-in

nonisolated struct WebSignInState: Codable, Equatable, Sendable {
    static let schemaVersion = "signin.state.v1"

    let schema: String
    let stage: String
    let providers: [WebSignInProvider]
    var deviceAvailable = false
    var devicePrompt: DevicePrompt?
    var activity: String?
    var credentialProviders: [WebSignInProvider] = []
    var passwordResetAvailable = false
    let passwordLoginAvailable: Bool
    let nativeSignInServed: Bool
    let notes: [WebSignInNote]
    let errorMessage: String?
    let signedInAccount: WebSignedInAccount?

    init(
        stage: String,
        providers: [WebSignInProvider],
        passwordLoginAvailable: Bool,
        nativeSignInServed: Bool,
        notes: [WebSignInNote],
        errorMessage: String?,
        signedInAccount: WebSignedInAccount?
    ) {
        schema = Self.schemaVersion
        self.stage = stage
        self.providers = providers
        self.passwordLoginAvailable = passwordLoginAvailable
        self.nativeSignInServed = nativeSignInServed
        self.notes = notes
        self.errorMessage = errorMessage
        self.signedInAccount = signedInAccount
    }
}

nonisolated struct WebSignInProvider: Codable, Equatable, Sendable {
    let id: String
    let displayName: String
    let iconURL: String?
}

nonisolated struct WebSignInNote: Codable, Equatable, Sendable {
    let id: String
    let text: String
}

nonisolated struct WebSignedInAccount: Codable, Equatable, Sendable {
    let id: String
    let username: String
    let email: String
    let isAdministrator: Bool
    let providerName: String
}

// MARK: - Profiles

nonisolated struct WebProfilePickerState: Codable, Equatable, Sendable {
    static let schemaVersion = "profiles.state.v1"

    let schema: String
    let stage: String
    let accountName: String
    let profiles: [WebProfile]
    /// `max_profiles` when the server reported one; absent means unknown.
    let maxProfiles: Int?
    /// Whether the household is under its profile limit (or unknown), so the
    /// picker offers a new-profile tile.
    let canCreateProfile: Bool
    let listLoadFailed: Bool
    /// True while a new profile is being created.
    let isCreatingProfile: Bool
    /// True while a profile is being edited or deleted.
    let isUpdatingProfile: Bool
    /// The preset profile photos the profile editor offers, when the server
    /// has them.
    let profilePhotoCategories: [WebProfilePhotoCategory]
    /// The profile the session is signed in as, when known: the chosen one on
    /// the selected stage, or the profile being left from `profile.switch`.
    /// Absent on a fresh sign-in before any profile has been picked.
    let activeProfileID: String?
    /// Set while the household-manager PIN prompt is up: the primary profile
    /// whose PIN must be verified before a profile can be created, edited or
    /// deleted.
    let managerPINProfileID: String?
    let managerPINRejected: Bool
    let isCheckingManagerPIN: Bool
    let unlockingProfileID: String?
    let pinLength: Int
    let pinRejected: Bool
    let isCheckingPIN: Bool
    let isSigningOut: Bool
    let errorMessage: String?
    let restoredProfileNotice: String?
    let selected: WebProfile?

    init(
        stage: String,
        accountName: String,
        profiles: [WebProfile],
        maxProfiles: Int? = nil,
        canCreateProfile: Bool = true,
        listLoadFailed: Bool = false,
        isCreatingProfile: Bool = false,
        isUpdatingProfile: Bool = false,
        profilePhotoCategories: [WebProfilePhotoCategory] = [],
        activeProfileID: String? = nil,
        managerPINProfileID: String? = nil,
        managerPINRejected: Bool = false,
        isCheckingManagerPIN: Bool = false,
        unlockingProfileID: String?,
        pinLength: Int,
        pinRejected: Bool,
        isCheckingPIN: Bool,
        isSigningOut: Bool,
        errorMessage: String?,
        restoredProfileNotice: String?,
        selected: WebProfile?
    ) {
        schema = Self.schemaVersion
        self.stage = stage
        self.accountName = accountName
        self.profiles = profiles
        self.maxProfiles = maxProfiles
        self.canCreateProfile = canCreateProfile
        self.listLoadFailed = listLoadFailed
        self.isCreatingProfile = isCreatingProfile
        self.isUpdatingProfile = isUpdatingProfile
        self.profilePhotoCategories = profilePhotoCategories
        self.activeProfileID = activeProfileID
        self.managerPINProfileID = managerPINProfileID
        self.managerPINRejected = managerPINRejected
        self.isCheckingManagerPIN = isCheckingManagerPIN
        self.unlockingProfileID = unlockingProfileID
        self.pinLength = pinLength
        self.pinRejected = pinRejected
        self.isCheckingPIN = isCheckingPIN
        self.isSigningOut = isSigningOut
        self.errorMessage = errorMessage
        self.restoredProfileNotice = restoredProfileNotice
        self.selected = selected
    }
}

nonisolated struct WebProfile: Codable, Equatable, Sendable {
    let id: String
    let name: String
    let hasPIN: Bool
    let isChild: Bool
    let isPrimary: Bool
    let avatarURL: String?
}

// MARK: - Catalog

nonisolated struct WebCardUserState: Codable, Equatable, Sendable {
    let played: Bool
    let isFavorite: Bool
    let inWatchlist: Bool
}

nonisolated struct WebCatalogCard: Codable, Equatable, Sendable {
    let id: String
    let kind: String
    let title: String
    let seriesTitle: String?
    let seriesID: String?
    let year: Int?
    let overview: String
    let genres: [String]
    let posterURL: String?
    let backdropURL: String?
    let positionSeconds: Double?
    let durationSeconds: Double?
    /// The profile's last progress update, the token a Continue Watching
    /// dismissal carries.
    let progressUpdatedAt: String?
    let itemSource: String?
    let episodeNumber: Int?
    let seasonNumber: Int?
    var overlaySummary: [String: WebJSON]?
    var watchedCount: Int?
    var unplayedCount: Int?
    let userState: WebCardUserState?
    let headline: String
    let subtitle: String?
    let progress: Double?
    let isDirectlyPlayable: Bool
    let isSeries: Bool
    let isTelevision: Bool
    let isPlayable: Bool
    let isWatched: Bool
    let isInWatchlist: Bool
    /// `status`: the item's metadata match state as Silo reports it per item
    /// (`pending`, `matched`, `unmatched`, `ambiguous`). `pending` means the
    /// item's metadata is still being processed (a newly discovered item);
    /// the poster card shows the per-item loading treatment for it. Absent
    /// when the payload did not carry one.
    let status: String?
    /// On a series or season card, the episode the server says to play next
    /// (`play_content_id`). Absent when the item plays itself.
    let playContentID: String?
    /// Whether the card's artwork is an episode still. Absent when provenance
    /// is unavailable (`episode_still_provenance` on older servers).
    var posterIsEpisodeStill: Bool?
    var backdropIsEpisodeStill: Bool?
    /// Whether the profile has started this item and not finished it.
    var isInProgress: Bool?
    /// Native interpretation of the card's `content_rating` overlay badge.
    var contentRatingGuidance: WebContentRatingGuidance?
    /// The server's value for a list sorted by progress (0 to 1) or plays.
    var sortProgressRatio: Double?
    var sortPlayCount: Int?
}

nonisolated struct WebHomeSection: Codable, Equatable, Sendable {
    let id: String
    let sectionType: String
    let title: String
    let isFeatured: Bool
    let isCustom: Bool
    let hasMore: Bool
    let items: [WebCatalogCard]
    let collections: [WebCollectionCard]
    /// `library_id` of the row's filter, when it names one library.
    let libraryID: String?
    /// The server's `title_key` while the title is its own text.
    let titleKey: String?
    /// The server's `title_args`: values for the `title_key` template's
    /// placeholders, by name (`{"library": "Films"}`).
    let titleArgs: [String: String]?
    /// The media family the row's title and cards name (`movies` / `tvShows`)
    /// when it can be told: the sidebar destination the row belongs to.
    let mediaFamily: String?
    /// The sidebar destination the row's "See all" highlights: a library id,
    /// `forYou`, or nil (Home). Resolved natively against the page libraries.
    let relatedDestination: String?

    init(
        id: String,
        sectionType: String,
        title: String,
        isFeatured: Bool,
        isCustom: Bool,
        hasMore: Bool,
        items: [WebCatalogCard],
        collections: [WebCollectionCard],
        libraryID: String? = nil,
        titleKey: String? = nil,
        titleArgs: [String: String]? = nil,
        mediaFamily: String? = nil,
        relatedDestination: String? = nil
    ) {
        self.id = id
        self.sectionType = sectionType
        self.title = title
        self.isFeatured = isFeatured
        self.isCustom = isCustom
        self.hasMore = hasMore
        self.items = items
        self.collections = collections
        self.libraryID = libraryID
        self.titleKey = titleKey
        self.titleArgs = titleArgs
        self.mediaFamily = mediaFamily
        self.relatedDestination = relatedDestination
    }
}

nonisolated struct WebLibrary: Codable, Equatable, Sendable {
    let id: String
    let name: String
    let kind: String
}

// MARK: - Home

nonisolated struct WebHomeState: Codable, Equatable, Sendable {
    static let schemaVersion = "home.state.v1"

    let schema: String
    let loading: WebLoadingState
    let failure: WebLoadFailure?
    let profile: WebProfile?
    let accountName: String
    let libraries: [WebLibrary]
    /// Whether `libraries` is the server's complete list for the profile.
    /// False when the library read did not succeed (the array may then be
    /// empty or stale); the sidebar's saved arrangement must not be pruned
    /// against an unread list. Additive member, absent in older payloads.
    let librariesLoaded: Bool
    let rows: [WebHomeSection]

    init(
        loading: WebLoadingState,
        failure: WebLoadFailure?,
        profile: WebProfile?,
        accountName: String,
        libraries: [WebLibrary],
        librariesLoaded: Bool = true,
        rows: [WebHomeSection]
    ) {
        schema = Self.schemaVersion
        self.loading = loading
        self.failure = failure
        self.profile = profile
        self.accountName = accountName
        self.libraries = libraries
        self.librariesLoaded = librariesLoaded
        self.rows = rows
    }
}

// MARK: - Library

nonisolated struct WebLibraryState: Codable, Equatable, Sendable {
    static let schemaVersion = "library.state.v1"

    let schema: String
    let loading: WebLoadingState
    let failure: WebLoadFailure?
    let library: WebLibrary?
    let groups: [WebLibraryGroup]

    init(
        loading: WebLoadingState,
        failure: WebLoadFailure?,
        library: WebLibrary?,
        groups: [WebLibraryGroup]
    ) {
        schema = Self.schemaVersion
        self.loading = loading
        self.failure = failure
        self.library = library
        self.groups = groups
    }
}

nonisolated struct WebLibraryGroup: Codable, Equatable, Sendable {
    let group: String
    let title: String
    let rows: [WebHomeSection]
}

// MARK: - Browse

nonisolated struct WebBrowseGridState: Codable, Equatable, Sendable {
    static let schemaVersion = "browse.state.v1"

    let schema: String
    let kind: String
    let loading: WebLoadingState
    let failure: WebLoadFailure?
    let items: [WebCatalogCard]
    let watchRecords: [String: WebWatchRecord]
    let hasMore: Bool
    let isLoadingMore: Bool

    init(
        kind: String,
        loading: WebLoadingState,
        failure: WebLoadFailure?,
        items: [WebCatalogCard],
        watchRecords: [String: WebWatchRecord],
        hasMore: Bool,
        isLoadingMore: Bool
    ) {
        schema = Self.schemaVersion
        self.kind = kind
        self.loading = loading
        self.failure = failure
        self.items = items
        self.watchRecords = watchRecords
        self.hasMore = hasMore
        self.isLoadingMore = isLoadingMore
    }
}

nonisolated struct WebWatchRecord: Codable, Equatable, Sendable {
    let mediaItemID: String
    let watchedAt: String?
    let durationSeconds: Double
    let completed: Bool
    let status: String
    let whenLabel: String?
}
