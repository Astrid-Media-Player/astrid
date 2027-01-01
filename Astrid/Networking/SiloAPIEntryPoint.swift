//
//  SiloAPIEntryPoint.swift
//  Astrid
//

import Foundation

/// The public operations Astrid may call before a login session exists.
///
/// Every case names an operation in Silo's native API v2 contract
/// (`contracts/api/v2/openapi.json`, revision `4ff6fdc2884ea6161170d5d64da7494a9062767b`).
/// Passing an operation here is how a request proves it is documented: there is
/// no initializer from a free-form path.
/// Public means it takes no credential: it may be called before a session
/// exists, or on any saved server.
nonisolated enum SiloAPIEntryPoint: Equatable {
    /// `getSystemInfo`: public discovery document with the API major.
    case systemInfo
    /// `getSetupStatus`: public; says whether the server still needs its first account.
    case setupStatus
    /// `getServerIdentity`: public; the deployment's stable identity.
    case serverIdentity
    /// `listAuthProviders`: public; how this server lets people sign in.
    case passwordLogin
    case passwordResetCapability
    case passwordResets
    case deviceCapability
    case deviceStart
    case devicePoll
    case deviceCancel
    case authProviders
    /// `getOAuthHandshakeCapabilities`: public; whether the native OAuth
    /// handoff is served.
    case oauthCapabilities
    /// `completeOAuthLogin`: public; redeems the callback's one-time code for
    /// a token pair. Required for the native sign-in.
    case completeOAuthLogin
    /// `refreshSession`: public; exchanges a refresh token for a new token pair.
    case refreshSession
    /// `logout`: the caller's session; ends it. Answers 204.
    case logout
    /// `getProviderLogout`: the caller's session; the provider's end-session
    /// URL to navigate to after logout, or empty.
    case providerLogout
    /// `listProfiles`: the caller's household profiles, for the profile picker.
    case listProfiles
    /// `createProfile`: adds a household profile to the account.
    case createProfile
    /// `getAvatarCatalog`: the preset profile photos a profile may choose.
    case profileAvatarCatalog
    /// `getBranding`: the server's public branding — its name and sign-in
    /// subtitle.
    case themeBranding
    /// `updateProfile` (PATCH) and `deleteProfileAvatar` (DELETE): the profile
    /// self-service routes joined by `ProfileRequestURL.profile/profilePhoto`.
    case profileRecord, profilePhoto
    /// `getAccountMe`: the authenticated caller's login account.
    case accountMe
    /// `getAccountPasswordCapability`: whether this caller may change the
    /// account password (and whether the server accepts `sign_out_other_sessions`
    /// or `addAccountPassword`).
    case accountPasswordCapability
    /// `changePassword` (`POST /api/v2/account/password`): replaces the account
    /// password, optionally signing out other sessions. Answers 204.
    case changePassword
    /// `addAccountPassword` (`POST /api/v2/account/password/add`): gives an
    /// account with no password its first one. Answers 204.
    case addAccountPassword
    /// `listSessions` (`GET /api/v2/auth/sessions`): the caller's live login
    /// sessions, newest first, cursor paged.
    case loginSessions
    /// `getLoginSessionCapabilities`: whether session listing and revocation of
    /// other sessions are served.
    case loginSessionCapabilities
    /// `deleteSession` (`DELETE /api/v2/auth/sessions/{id}`): revokes one of
    /// the caller's sessions. The session id is joined by
    /// `SettingsRequestURL.session`.
    case loginSession
    /// `listAccountIdentities` (`GET /api/v2/account/identities`): the external
    /// sign-in identities linked to the account, with whether the caller may
    /// unlink one.
    case accountIdentities
    /// `deleteAccountIdentity` (`DELETE /api/v2/account/identities/{id}`): the
    /// identity id is joined by `SettingsRequestURL.identity`.
    case accountIdentity
    /// `listDevices` (`GET /api/v2/devices`): the settings devices for the
    /// acting profile, with whether this Mac is among them and whether the
    /// profile gave one a custom name.
    case devices
    /// `updateDevice` (PATCH) / `forgetDevice` (DELETE, which also clears the
    /// device's settings): `/api/v2/devices/{device_id}`, joined by
    /// `SettingsRequestURL.device`.
    case device
    /// `clearDeviceSettings` (`DELETE /api/v2/devices/{device_id}/settings`):
    /// clears the device's settings without forgetting the device.
    case deviceSettings
    /// `getPasswordPolicy`: public; the server's password rules for new
    /// passwords (length bounds, uppercase and special requirements).
    case passwordPolicy
    /// `getUserLibrariesCapabilities`: whether the viewer library list is
    /// available.
    case userLibrariesCapabilities
    /// `getRequestStatus`: whether requests (and watchlist auto-request) are
    /// effectively on for this profile.
    case requestsStatus
    /// `listUserLibraries`: the libraries the acting profile may browse
    /// (`GET /api/v2/user/libraries`), for navigation and the library-restrictions picker.
    case userLibraries
    /// `getAppKeySessionAccess` (`GET /api/v2/auth/keys/session`): what this
    /// session may do with the account's app keys.
    case appKeySessionAccess
    /// `listAppKeys` (`GET /api/v2/auth/keys`): the account's enrolled device
    /// and app keys (for the Account → App keys list).
    case appKeys
    /// `revokeAppDeviceKey` (`DELETE /api/v2/auth/keys/devices/{id}`): revokes
    /// one key and ends the sessions it opened.
    case appKeyDevice
    /// `getSettingsContract`: the public settings manifest the server was built with.
    case settingsContract
    /// `getEffectiveSettings`: the effective values of settings for the acting profile.
    case settingsEffective
    case settingsBatch
    /// `getHomeLayout`: the acting profile's Home page, its rows in display
    /// order and the first few rows' cards.
    case homeLayout
    /// `listLibraries`: admin-only library details for scan monitoring.
    case listLibraries
    /// `getAdminPlaybackSummary`: who is watching now, for the admin heartbeat.
    /// Refused for an account that is not an administrator.
    case adminPlaybackSummary
    /// listAdminPlaybackSessions supplies catalog IDs for the open activity popover.
    case adminPlaybackSessions
    /// `getAdminJobs`: retained administrator jobs (running and recent).
    /// Refused for an account that is not an administrator.
    case adminJobs
    /// `getAdminJob`: one retained job by id (`/api/v2/admin/jobs/{id}`), joined
    /// by `TitleRequestURL.adminJob`. An item metadata refresh's accepted
    /// `Location` points here; an item refresh owner may read their own job.
    case adminJob
    /// `getForYouMain`: the profile's main recommendation row.
    case forYouMain
    /// `listWatchlist`: the profile's watchlist, paged.
    case watchlist
    /// getCalendar: one local date window.
    case calendar
    /// `listFavorites`: the profile's favourites as catalog cards, newest
    /// favourite first, paged.
    case favorites
    /// `listHistory`: what the profile has watched, paged.
    case watchHistory
    /// `getWrappedCapabilities`: whether the profile can open Silo Wrapped.
    case wrappedCapabilities
    /// `getWrapped`: one year of the profile's viewing.
    case wrapped
    /// `updateWrappedInvitation`: claims or dismisses the seasonal invitation.
    /// Never retried.
    case wrappedInvitation
    // Item routes whose identifier the request fills in, from the documented
    // patterns: markWatched, unmarkWatched, addFavorite, deleteFavorite,
    // listSimilar.
    /// `markWatched` and `unmarkWatched`: whether the profile has played an item.
    case watchedItem
    /// `addFavorite` and `deleteFavorite`: whether the profile has favourited an item.
    case favoriteItem
    /// `listSimilar`: titles like this one, for a "More like this" row.
    case similarTitles
    /// `listLibrarySections`: a library's rows for the acting profile, the
    /// same shape as Home's rows.
    case librarySections
    /// `browseCatalog`: one row's full list, paged. `source=section` resolves
    /// the row on the acting profile's Home or library page.
    case catalogBrowse
    /// `getCatalogFilters`: the facet values available in a scope, for filter
    /// menus (the library genre picker).
    case audiobookGroups
    case catalogFilters
    /// `queryCatalogLetters` (`POST /api/v2/catalog/letters`): the alphabet
    /// index of a title-ordered, filtered query-source browse.
    case catalogLetters
    // The item routes carry an identifier, joined by TitleRequestURL from the
    // documented patterns: getCatalogItem, listSeriesSeasons.
    /// `getCatalogItem`: one film or series as its own page shows it.
    case catalogItem
    /// `getCatalogItemsBatch`: up to 100 catalog cards in one request, in
    /// request order, with their viewer state and playable episode target.
    case catalogItemsBatch
    /// `listSeriesSeasons`: a series' seasons, for its detail page.
    case seriesSeasons
    /// `listSeasonEpisodes`: one season's episodes.
    case seasonEpisodes
    /// `getThemeSongsCapability` (`GET /api/v2/catalog/themes/capabilities`):
    /// whether this server can serve local theme audio to the acting profile.
    case themeSongsCapability
    /// `createThemeSongPlayback` (`POST
    /// /api/v2/catalog/items/{id}/themes/{theme_id}/playback`), joined by
    /// `TitleRequestURL.themePlayback`: authorizes a short-lived grant for one
    /// theme's audio.
    case themePlayback
    // The person route carries an identifier, joined by PersonRequestURL from
    // the documented pattern: getPerson.
    /// `getPerson`: one credited person, when the profile can see a credit.
    case person
    /// `getCatalogSearchCapabilities`: what the server's search supports.
    case catalogSearchCapabilities
    /// `searchCatalogFacet`: typeahead over one facet of a search scope.
    case catalogFacetSearch
    /// `listPeople`: search people by name, with an optional media scope.
    case listPeople
    /// `getDownloadCapability` (`GET /api/v2/capabilities/downloads`): whether
    /// downloads are enabled on the server and allowed for the acting profile,
    /// which quality presets may be requested and which optional download
    /// operations the server serves. Requires `X-Profile-Id`.
    case downloadCapability
    /// `getAdminCatalogCapabilities`: which metadata-curation routes an
    /// administrator or delegated curator may use (item match hints, reset).
    case adminCatalogCapabilities
    /// `getScanCapabilities`: whether scan controls are offered (the scan
    /// queue or local ingester exists). Acting administrator.
    case scanCapabilities
    /// `startLibraryScan` (`POST /api/v2/scan`): dispatch a library filesystem
    /// scan through the server's configured scan path. Acting administrator,
    /// non-retryable. The body names the `library_id` to scan.
    case startLibraryScan
    /// `getLibraryJob` (`GET /api/v2/library-jobs/{job_id}`) and
    /// `cancelLibraryJob` (POST on `.../cancel`): polling and best-effort
    /// cancellation of an accepted metadata refresh. The job id is joined by
    /// `LibraryAdminRequestURL`.
    case libraryJob
    /// The library-scoped metadata refresh, joined by
    /// `LibraryAdminRequestURL.refreshMetadata`: `refreshLibraryMetadata`
    /// (`POST /api/v2/libraries/{id}/refresh-metadata`).
    case libraryRefreshMetadata
    /// `createEventsSocketTicket` (`POST /api/v2/events/ws-ticket`): a
    /// single-use ticket for the realtime events socket (the admin-only
    /// `scans` channel, whose `scan.*` events carry scan completion).
    case eventsSocketTicket
    /// The item-scoped metadata curation routes, joined by
    /// `TitleRequestURL.metadataAdmin...` with the documented `{id}` pattern:
    /// `updateAdminItemMetadata` (PATCH), `refreshAdminItemMetadata` (POST),
    /// `searchAdminItemMatches` (POST), `applyAdminItemMatch` (POST) and
    /// `getAdminItemMatchHints` (GET).
    case adminItemMetadataEdit, adminItemRefreshMetadata, adminItemMatchSearch,
         adminItemMatchApply, adminItemMatchHints

    /// A fixed operation label for diagnostics. Never derived from a path or
    /// interpolated value.
    var diagnosticOperationName: String {
        switch self {
        case .systemInfo: "getSystemInfo"
        case .setupStatus: "getSetupStatus"
        case .serverIdentity: "getServerIdentity"
        default: "discovery"
        }
    }

    /// Path relative to the saved base URL, which may itself carry a
    /// reverse-proxy path prefix.
    var path: String {
        switch self {
        case .systemInfo: "/api/v2/system/info"
        case .setupStatus: "/api/v2/system/setup"
        case .serverIdentity: "/api/v2/system/identity"
        case .passwordLogin: "/api/v2/auth/login"
        case .passwordResetCapability: "/api/v2/capabilities/password-reset"
        case .passwordResets: "/api/v2/password-resets"
        case .deviceCapability: "/api/v2/auth/device/capability"
        case .deviceStart: "/api/v2/auth/device/start"
        case .devicePoll: "/api/v2/auth/device/poll"
        case .deviceCancel: "/api/v2/auth/device/cancel"
        case .authProviders: "/api/v2/auth/providers"
        case .oauthCapabilities: "/api/v2/auth/oauth/capabilities"
        case .completeOAuthLogin: "/api/v2/auth/oauth/complete"
        case .refreshSession: "/api/v2/auth/refresh"
        case .logout: "/api/v2/auth/logout"
        case .providerLogout: "/api/v2/auth/provider-logout"
        case .listProfiles: "/api/v2/profiles"
        case .createProfile: "/api/v2/profiles"
        case .profileAvatarCatalog: "/api/v2/profiles/avatar-catalog"
        case .themeBranding: "/api/v2/theme/branding"
        case .profileRecord: "/api/v2/profiles/{id}"
        case .profilePhoto: "/api/v2/profiles/{id}/avatar"
        case .accountMe: "/api/v2/account/me"
        case .accountPasswordCapability: "/api/v2/account/password/capability"
        case .changePassword: "/api/v2/account/password"
        case .addAccountPassword: "/api/v2/account/password/add"
        case .loginSessions: "/api/v2/auth/sessions"
        case .loginSessionCapabilities: "/api/v2/auth/sessions/capabilities"
        case .loginSession: "/api/v2/auth/sessions/{id}"
        case .accountIdentities: "/api/v2/account/identities"
        case .accountIdentity: "/api/v2/account/identities/{id}"
        case .devices: "/api/v2/devices"
        case .device: "/api/v2/devices/{device_id}"
        case .deviceSettings: "/api/v2/devices/{device_id}/settings"
        case .passwordPolicy: "/api/v2/auth/password-policy"
        case .userLibrariesCapabilities: "/api/v2/user/libraries/capabilities"
        case .requestsStatus: "/api/v2/requests/status"
        case .userLibraries: "/api/v2/user/libraries"
        case .appKeySessionAccess: "/api/v2/auth/keys/session"
        case .appKeys: "/api/v2/auth/keys"
        case .appKeyDevice: "/api/v2/auth/keys/devices/{id}"
        case .settingsContract: "/api/v2/settings/contract"
        case .settingsEffective: "/api/v2/settings/values/effective"
        case .settingsBatch: "/api/v2/settings/values/batch"
        case .homeLayout: "/api/v2/home/layout"
        case .listLibraries: "/api/v2/libraries"
        case .adminPlaybackSessions: "/api/v2/admin/sessions"
        case .adminPlaybackSummary: "/api/v2/admin/sessions/summary"
        case .adminJobs: "/api/v2/admin/jobs"
        case .adminJob: "/api/v2/admin/jobs/{id}"
        case .forYouMain: "/api/v2/recommendations/for-you/main"
        case .calendar: "/api/v2/calendar"
        case .watchlist: "/api/v2/watchlist"
        case .favorites: "/api/v2/favorites"
        case .watchHistory: "/api/v2/history"
        case .wrappedCapabilities: "/api/v2/history/wrapped/capabilities"
        case .wrapped: "/api/v2/history/wrapped"
        case .wrappedInvitation: "/api/v2/history/wrapped/invitation"
        case .watchedItem: "/api/v2/watched/{id}"
        case .favoriteItem: "/api/v2/favorites/{item_id}"
        case .similarTitles: "/api/v2/recommendations/similar/{item_id}"
        // The library id is a path parameter, joined by LibraryRequestURL.
        case .librarySections: "/api/v2/library/{id}/sections"
        case .catalogBrowse: "/api/v2/catalog"
        case .audiobookGroups: "/api/v2/catalog/audiobook-groups"
        case .catalogFilters: "/api/v2/catalog/filters"
        case .catalogLetters: "/api/v2/catalog/letters"
        case .catalogItem: "/api/v2/catalog/items/{id}"
        case .catalogItemsBatch: "/api/v2/catalog/items/batch"
        case .seriesSeasons: "/api/v2/catalog/series/{id}/seasons"
        case .seasonEpisodes: "/api/v2/catalog/series/{id}/seasons/{num}/episodes"
        case .themeSongsCapability: "/api/v2/catalog/themes/capabilities"
        case .themePlayback: "/api/v2/catalog/items/{id}/themes/{theme_id}/playback"
        case .person: "/api/v2/catalog/people/{id}"
        case .catalogSearchCapabilities: "/api/v2/catalog/search/capabilities"
        case .catalogFacetSearch: "/api/v2/catalog/filters/search"
        case .listPeople: "/api/v2/catalog/people"
        case .downloadCapability: "/api/v2/capabilities/downloads"
        case .adminCatalogCapabilities: "/api/v2/admin/catalog/capabilities"
        case .adminItemMetadataEdit: "/api/v2/admin/items/{id}/metadata"
        case .adminItemRefreshMetadata: "/api/v2/admin/items/{id}/refresh-metadata"
        case .adminItemMatchSearch: "/api/v2/admin/items/{id}/match/search"
        case .adminItemMatchApply: "/api/v2/admin/items/{id}/match/apply"
        case .adminItemMatchHints: "/api/v2/admin/items/{id}/match/hints"
        case .scanCapabilities: "/api/v2/scan/capabilities"
        case .startLibraryScan: "/api/v2/scan"
        case .libraryJob: "/api/v2/library-jobs/{job_id}"
        case .libraryRefreshMetadata: "/api/v2/libraries/{id}/refresh-metadata"
        case .eventsSocketTicket: "/api/v2/events/ws-ticket"
        }
    }
}
