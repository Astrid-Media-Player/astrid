//
//  WebAppState.swift
//  Astrid
//
//  The app/session state snapshot the native side reports to the frontend, and
//  the provider that reads it. The shape mirrors `AppStateSnapshot` in
//  Frontend/src/bridge/types.ts.
//
//  The snapshot is the coarse, screen-deciding state (SavedServer → SignInModel
//  → ProfilePickerModel → HomeModel). Deeper stages than the foundation
//  currently populates are declared here and filled as the migration strand
//  wires each screen.
//

import Foundation

/// Mirrors `SeasonalEffectsState` in Frontend/src/bridge/types.ts.
nonisolated struct WebSeasonalEffectsState: Codable, Equatable, Sendable {
    let decoration: SeasonalDecoration
    let enabled: Bool
    /// The player suppresses the layer independently of the saved choice.
    let canDraw: Bool
}

nonisolated struct WebAppStateSnapshot: Equatable, Sendable {
    enum Stage: String, Sendable {
        case connection
        case signIn
        case profilePicker
        case home
    }

    nonisolated struct ServerSummary: Equatable, Sendable {
        let baseURL: String
        let serverID: String?
    }

    nonisolated struct AccountSummary: Equatable, Sendable {
        let id: String
        let username: String
        let isAdministrator: Bool
        /// `metadata_curation`, held without being an administrator.
        let canCurateMetadata: Bool
    }

    nonisolated struct ProfileSummary: Equatable, Sendable {
        let id: String
        let name: String
        let hasPIN: Bool
        let isChild: Bool
        /// `is_primary`: the household parent. The frontend needs it to apply
        /// Silo's acting-admin policy (admin options only on the primary
        /// profile).
        let isPrimary: Bool
        let profilePhotoURL: String?

        init(
            id: String, name: String, hasPIN: Bool, isChild: Bool,
            isPrimary: Bool = false, profilePhotoURL: String? = nil
        ) {
            self.id = id
            self.name = name
            self.hasPIN = hasPIN
            self.isChild = isChild
            self.isPrimary = isPrimary
            self.profilePhotoURL = profilePhotoURL
        }
    }

    static let schemaVersion = "app.state.v1"

    let schema: String
    let stage: Stage
    let server: ServerSummary?
    let account: AccountSummary?
    let profile: ProfileSummary?
    let smoothScrolling: Bool?
    let posterGlow: Bool?
    /// Absent outside a season, even when the preference is enabled.
    let seasonalEffects: WebSeasonalEffectsState?
    /// The acting profile's stored default library tab (`recommended`,
    /// `library` or `collections`), scoped to the saved server and account.
    /// Absent until a profile is selected.
    let defaultLibraryTab: String?
    /// Whether Silo reports collections supported and allowed for the acting
    /// profile. Absent while the capability read has not answered.
    let collectionsAvailable: Bool?
    /// The resolved interface language tag (the BCP 47 tag the interface draws
    /// in). Additive: older frontends ignore it; the hosted frontend applies
    /// its catalog from it.
    let language: String?
    let interruption: WebConnectionInterruptedPayload?
    /// macOS Reduce Transparency, which WebKit does not pass to the page.
    let reducesTransparency: Bool?

    init(
        stage: Stage,
        server: ServerSummary? = nil,
        account: AccountSummary? = nil,
        profile: ProfileSummary? = nil,
        smoothScrolling: Bool? = nil,
        posterGlow: Bool? = nil,
        seasonalEffects: WebSeasonalEffectsState? = nil,
        defaultLibraryTab: String? = nil,
        collectionsAvailable: Bool? = nil,
        language: String? = nil,
        interruption: WebConnectionInterruptedPayload? = nil,
        reducesTransparency: Bool? = nil
    ) {
        schema = Self.schemaVersion
        self.stage = stage
        self.server = server
        self.account = account
        self.profile = profile
        self.smoothScrolling = smoothScrolling
        self.posterGlow = posterGlow
        self.seasonalEffects = seasonalEffects
        self.defaultLibraryTab = defaultLibraryTab
        self.collectionsAvailable = collectionsAvailable
        self.language = language
        self.interruption = interruption
        self.reducesTransparency = reducesTransparency
    }

    /// The coarse snapshot for the "not connected" state, before any server is
    /// saved.
    static let connection = WebAppStateSnapshot(stage: .connection)

    /// The snapshot when a server is saved and the app is on the sign-in screen.
    /// Deeper stages (profilePicker/home) are wired by the migration strand.
    static func signIn(baseURL: String, serverID: String?) -> WebAppStateSnapshot {
        WebAppStateSnapshot(stage: .signIn, server: ServerSummary(baseURL: baseURL, serverID: serverID))
    }
}

extension WebAppStateSnapshot: Codable {
    private enum CodingKeys: String, CodingKey {
        case schema
        case stage
        case server
        case account
        case profile
        case smoothScrolling
        case posterGlow
        case seasonalEffects
        case defaultLibraryTab
        case collectionsAvailable
        case language
        case interruption
        case reducesTransparency
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(schema, forKey: .schema)
        try container.encode(stage, forKey: .stage)
        try container.encodeIfPresent(server, forKey: .server)
        try container.encodeIfPresent(account, forKey: .account)
        try container.encodeIfPresent(profile, forKey: .profile)
        try container.encodeIfPresent(smoothScrolling, forKey: .smoothScrolling)
        try container.encodeIfPresent(posterGlow, forKey: .posterGlow)
        try container.encodeIfPresent(seasonalEffects, forKey: .seasonalEffects)
        try container.encodeIfPresent(defaultLibraryTab, forKey: .defaultLibraryTab)
        try container.encodeIfPresent(collectionsAvailable, forKey: .collectionsAvailable)
        try container.encodeIfPresent(language, forKey: .language)
        try container.encodeIfPresent(interruption, forKey: .interruption)
        try container.encodeIfPresent(reducesTransparency, forKey: .reducesTransparency)
    }
}

/// `app.languageChanged`: the resolved interface language changed. Mirrors
/// `AppLanguagePayload` in Frontend/src/bridge/types.ts.
nonisolated struct WebAppLanguagePayload: Codable, Equatable, Sendable {
    static let schemaVersion = "app.language.v1"

    let schema: String
    /// The resolved language tag the interface draws in.
    let language: String

    init(language: String) {
        schema = Self.schemaVersion
        self.language = language
    }
}

extension WebAppStateSnapshot.Stage: Codable {}

extension WebAppStateSnapshot.ServerSummary: Codable {}
extension WebAppStateSnapshot.AccountSummary: Codable {}
extension WebAppStateSnapshot.ProfileSummary: Codable {}

// MARK: - Connection interruption payloads

/// `connection.interrupted`: the Silo server became unavailable while the app
/// was in use. The interface underneath stays mounted; the frontend shows the
/// connection banner over it until
/// `connection.restored` arrives. Mirrors `ConnectionInterruptedPayload` in
/// Frontend/src/bridge/types.ts.
nonisolated struct WebConnectionInterruptedPayload: Codable, Equatable, Sendable {
    static let schemaVersion = "connection.interrupted.v1"

    let schema: String
    /// The server address the app lost its connection to.
    let serverAddress: String?
    /// Whether an active playback session was preserved through the outage.
    let playbackPreserved: Bool
    /// Whether the acting profile has a playable local download.
    let hasLocalDownloads: Bool

    init(serverAddress: String?, playbackPreserved: Bool, hasLocalDownloads: Bool = false) {
        schema = Self.schemaVersion
        self.serverAddress = serverAddress
        self.playbackPreserved = playbackPreserved
        self.hasLocalDownloads = hasLocalDownloads
    }
}

/// `connection.restored`: the connection was re-established. Mirrors
/// `ConnectionRestoredPayload` in Frontend/src/bridge/types.ts.
nonisolated struct WebConnectionRestoredPayload: Codable, Equatable, Sendable {
    static let schemaVersion = "connection.restored.v1"

    let schema: String
    /// Whether an interrupted playback stream had to be re-established.
    let playbackReacquired: Bool

    init(playbackReacquired: Bool) {
        schema = Self.schemaVersion
        self.playbackReacquired = playbackReacquired
    }
}

/// The answer to `connection.retry`. Mirrors `ConnectionRetryResult` in
/// Frontend/src/bridge/types.ts.
nonisolated struct WebConnectionRetryResult: Codable, Equatable, Sendable {
    static let schemaVersion = "connection.retry.v1"

    let schema: String
    /// Whether the connection was re-established by this attempt.
    let connected: Bool

    init(connected: Bool) {
        schema = Self.schemaVersion
        self.connected = connected
    }
}

/// Reads the current app state snapshot. Injected into the bridge so the
/// concrete session models stay out of the web layer.
protocol WebAppStateProviding {
    func currentSnapshot() -> WebAppStateSnapshot
}

/// A simple, concrete provider used while screens are migrated. It holds the
/// coarse stage and is updated by the host as the session progresses.
@MainActor
@Observable
final class WebSessionState: WebAppStateProviding {
    private(set) var snapshot: WebAppStateSnapshot

    init(snapshot: WebAppStateSnapshot = .connection) {
        self.snapshot = snapshot
    }

    func update(_ snapshot: WebAppStateSnapshot) {
        self.snapshot = snapshot
    }

    func currentSnapshot() -> WebAppStateSnapshot {
        snapshot
    }
}
