// The Astrid native ⇄ JavaScript bridge contract.
//
// This file is the TypeScript half of the single source of truth. The Swift half
// lives in Astrid/Web/ (WebBridgeMessages.swift, WebAppState.swift,
// PlaybackBridgeSnapshot.swift). The two must stay in lockstep; the serialization
// tests in tests/bridge.types.test.ts and the Swift round-trip tests in
// AstridTests/Web/ guard that.
//
// Wire format (documented here and in ARCHITECTURE.md §3 "Bridge"):
//
//   JS → Swift   one WKScriptMessageHandler named "astrid",
//                body = { id: string, command: string, payload: object | null }
//   Swift → JS   one receive function window.__astridReceive(message) where
//                message is exactly one of:
//                  { id: string, ok: true,  result: object }
//                  { id: string, ok: false, error: { code: string, message: string } }
//                  { event: string, payload: object }
//
// The shim (installed by Swift at document start) exposes
//   window.astridBridge = { send(command, payload): Promise<unknown>, on(event, handler): () => void }
// and routes the receive calls into pending promises / event subscriptions.

/** Mirrors WebNotificationQueue and WebSessionController.updateNotifications. */
export type NotificationTone = "success" | "neutral" | "warning" | "error" | "progress";
export type NotificationUpdate =
  | { kind: "reset" }
  | { kind: "dismiss"; id: number }
  | {
      kind: "show";
      id: number;
      message: string;
      tone: NotificationTone;
      operation?: string;
      actionable: boolean;
    };

export interface NotificationSnapshot {
  visible: { id: number; durationMS?: number }[];
  retained: number[];
}

/** A request id. Minted by the client, echoed in the response. */
export type RequestId = string;

/** Typed bridge error codes. Mirrored as `WebBridgeErrorCode` in Swift. */
export type BridgeErrorCode =
  | "invalid_message" // envelope shape/id/command malformed
  | "invalid_payload" // payload failed typed decoding / validation
  | "unknown_command" // command not in the registry
  | "not_implemented" // command recognized but its feature is not migrated yet
  | "invalid_url" // an external/admin URL was refused
  | "internal_error";

/** A form field an error can belong to. Mirrored as `InputField` in Swift. */
export type InputFieldName =
  "address" | "port" | "username" | "password" | "currentPassword" | "newPassword" | "name" | "pin";

export interface BridgeError {
  code: BridgeErrorCode;
  message: string;
  /** The form fields to correct. Absent when the failure names none. */
  fields?: InputFieldName[];
}

/** The JS → Swift envelope. */
export interface BridgeRequest {
  id: RequestId;
  command: string;
  payload?: unknown;
}

/** A successful Swift → JS response. */
export interface BridgeResponseOK {
  id: RequestId;
  ok: true;
  result: unknown;
}

/** A failed Swift → JS response. */
export interface BridgeResponseError {
  id: RequestId;
  ok: false;
  error: BridgeError;
}

export type BridgeResponse = BridgeResponseOK | BridgeResponseError;

/** A Swift → JS event. */
export interface BridgeEvent {
  event: string;
  payload: unknown;
}

/** Anything Swift may hand to `window.__astridReceive`. */
export type BridgeReceiveMessage = BridgeResponse | BridgeEvent;

// ---------------------------------------------------------------------------
// Commands
// ---------------------------------------------------------------------------

/** Every command the bridge understands, namespaced by feature. */
export const Commands = {
  // Lifecycle
  notifications: "notifications.update",
  ready: "app.ready",
  getFullScreen: "window.getFullScreen",
  toggleFullScreen: "window.toggleFullScreen",
  getState: "app.getState",

  // System
  openExternal: "system.openExternal",
  openAdmin: "system.openAdmin",
  /** Server activity for administrators: live streams + running jobs. */
  adminActivity: "admin.activity",
  /** Library management (acting administrator): scan a library's files. */
  libraryAdminScan: "libraryAdmin.scan",
  /** Library management (acting administrator): refresh a library's metadata. */
  libraryAdminRefresh: "libraryAdmin.refresh",
  /** Library management (acting administrator): stop a running refresh. */
  libraryAdminCancel: "libraryAdmin.cancel",
  /** Library management state per library (for active-operation indicators). */
  libraryAdminState: "libraryAdmin.state",

  // Connection
  connect: "connection.connect",
  connectCancel: "connection.cancel",
  connectPreview: "connection.preview",
  connectionCheck: "connection.check",
  /** Join the native monitor's recovery attempt. */
  connectionRetry: "connection.retry",

  // This Mac
  /** Starts or stops listing Silo servers on the local network. */
  macDiscoverServers: "mac.discoverServers",
  macGetDownloadOptions: "mac.getDownloadOptions",
  macSetDownloadOptions: "mac.setDownloadOptions",
  macSetCanGoBack: "mac.setCanGoBack",

  // Sign-in
  manageServers: "servers.manage",
  signInStart: "signin.start",
  signInCancel: "signin.cancel",
  signOut: "signin.signOut",
  signInState: "signin.state",

  // Profiles
  profileList: "profile.list",
  profilePhoto: "profile.photo",
  /** Create a household profile (name, optional child flag). */
  profileCreate: "profile.create",
  profileSelect: "profile.select",
  profileSubmitPIN: "profile.submitPIN",
  profileCancelPIN: "profile.cancelPIN",
  profileSwitch: "profile.switch",
  /** Edits one household profile (name, child flag, PIN, preset profile photo). */
  profileUpdate: "profile.update",
  /** Reads one household profile's restrictions for the editor. */
  profileRestrictions: "profile.restrictions",
  /** Removes a household profile (never the primary one). */
  profileDelete: "profile.delete",
  /** Checks the primary profile's PIN for a household write (creating,
   * editing or deleting a profile). */
  profileSubmitManagerPIN: "profile.submitManagerPIN",
  /** Dismisses the primary profile's PIN prompt. */
  profileCancelManagerPIN: "profile.cancelManagerPIN",
  /** Clears the picker's one-time notice once the screen has shown it. */
  profileClearNotice: "profile.clearNotice",

  // Home / library / browse
  /** Reads Home; optional `refresh: true` invalidates the cached layout first. */
  homeLayout: "home.layout",
  /** Hide a card from a home surface (Continue Watching / Next Up). */
  homeDismiss: "home.dismiss",
  /** Toggle a card's favourite or watchlist flag. */
  homeToggleCard: "home.toggleCard",
  /** Which changes the server can make to many titles at once. */
  bulkSupport: "bulk.support",
  /** Makes one change to every selected title. */
  bulkApply: "bulk.apply",
  /** Which personal actions (ratings, Not Interested) this profile may take. */
  personalSupport: "personal.support",
  /** Takes a title, or an episode's whole show, out of the watch history. */
  personalRemoveHistory: "personal.removeHistory",
  personalNotInterested: "personal.notInterested",
  /** Plays a library, series, season or collection in random order. */
  personalShuffle: "personal.shuffle",
  /** Media requests: find a title, list one's own, ask and take back. */
  personalRequestsSearch: "personal.requestsSearch",
  personalRequests: "personal.requests",
  personalRequestCreate: "personal.requestCreate",
  personalRequestCancel: "personal.requestCancel",
  /** The notification inbox. */
  personalInbox: "personal.inbox",
  personalInboxRead: "personal.inboxRead",
  /** The films of the series a film belongs to, null when it has none. */
  personalBoxSet: "personal.boxSet",
  /** The rows of Home as the profile arranged them, kept by Silo. */
  personalHomeLayout: "personal.homeLayout",
  personalHomeLayoutSave: "personal.homeLayoutSave",
  personalHomeLayoutReset: "personal.homeLayoutReset",
  /** Reads, and with `changes` saves, a library's audio and subtitle choices. */
  personalLibraryPlayback: "personal.libraryPlayback",
  libraryList: "library.list",
  libraryPage: "library.page",
  /** The library's curated collections (Collections tab). */
  libraryCollections: "library.collections",
  /** The library's whole catalog as a paged grid (Library tab). */
  libraryBrowse: "library.browse",
  /** The genre and other facet values available to filter a library. */
  libraryFilters: "library.filters",
  audiobookGroups: "library.audiobookGroups",
  /** The alphabet index of a title-ordered, filtered library. */
  libraryLetters: "library.letters",
  /** Loads a window of the library starting at a list position (letter jump). */
  libraryJump: "library.jump",
  /** Loads the page before a jumped-to library window. */
  libraryEarlier: "library.earlier",
  /** One collection's titles as a paged grid. */
  collectionItems: "collection.items",
  /** Collections page: personal, shared and server collections together. */
  collectionsList: "collections.list",
  /** The server's collection capabilities (create, share, import, artwork…). */
  collectionsCapabilities: "collections.capabilities",
  /** The smart-collection rule vocabulary and presets the editor draws. */
  collectionsSchema: "collections.schema",
  /** Saves the acting profile's own collection order. */
  collectionsReorder: "collections.reorder",
  /** Templates, MDBList account lists and MDBList top lists. */
  collectionsDiscovery: "collections.discovery",
  /** MDBList free-text list search. */
  collectionsMDBSearch: "collections.mdbSearch",
  /** Creates a manual or smart collection. */
  collectionsCreate: "collections.create",
  /** Imports an MDBList or TMDB (list) as a synced collection. */
  collectionsImport: "collections.import",
  /** Opens or re-reads one collection's editor/detail page. */
  collectionDetail: "collections.detail",
  /** Reads the next page of a collection's titles. */
  collectionMore: "collections.more",
  /** Updates the editor's unsaved draft (no server write). */
  collectionDraft: "collections.draft",
  /** Saves the draft's changed fields under the record's ETag. */
  collectionUpdate: "collections.update",
  /** Discards the draft's unsaved edits. */
  collectionDiscard: "collections.discard",
  /** Deletes a collection from the list (reads its ETag, then deletes). */
  collectionDelete: "collections.delete",
  /** Turns "Show to other profiles" on or off from a list card. */
  collectionsSetShared: "collections.setShared",
  /** Deletes the collection whose editor is open. */
  collectionDeleteRecord: "collections.deleteRecord",
  /** Adds a title to a manual collection. */
  collectionAddItem: "collections.addItem",
  /** Removes a title from a manual collection. */
  collectionRemoveItem: "collections.removeItem",
  /** Moves a title within a manual collection's order. */
  collectionReorderItems: "collections.reorderItems",
  /** Uploads a base64 image as the collection poster. */
  collectionUploadPoster: "collections.uploadPoster",
  /** Removes the collection's uploaded poster. */
  collectionRemovePoster: "collections.removePoster",
  /** Runs one sync of an imported collection. */
  collectionSync: "collections.sync",
  /** Searches the catalog for titles to add. */
  collectionSearchTitles: "collections.searchTitles",
  /** The collections a title page lists under "Also in". */
  titleCollections: "collections.titleCollections",
  /** Season/episode counts for series cards (their subtitles). */
  seriesCounts: "catalog.seriesCounts",
  sectionItems: "section.items",
  /** The next page of a "See all" row list. */
  sectionMore: "section.more",
  browseGrid: "browse.grid",

  // Detail
  titleDetail: "title.detail",
  copyChapter: "title.copyChapter",
  titleActions: "title.actions",
  titleTracks: "title.tracks",
  titlePlay: "title.play",
  /** Reports what the title screen shows (a title's theme set, a loading title, or another destination) so native plays the profile's theme music for it. */
  titleThemeMusic: "title.themeMusic",
  personDetail: "person.detail",

  // Settings (account, server and effective settings)
  appearance: "preferences.appearance",
  /** Pass cachedOnly: true for the immediate snapshot while the full read runs. */
  preferencesState: "preferences.state",
  preferencesSync: "preferences.sync",
  preferencesSet: "preferences.set",
  setSeasonalDecorations: "preferences.setSeasonalDecorations",
  preferencesReset: "preferences.reset",
  /** Writes the acting profile's details (name, child flag, PIN, preset profile photo). */
  preferencesProfile: "preferences.profile",
  /** Uploads a photo (base64) as the acting profile's profile photo. */
  preferencesUploadProfilePhoto: "preferences.uploadProfilePhoto",
  /** Removes the acting profile's uploaded profile photo. */
  preferencesRemoveProfilePhoto: "preferences.removeProfilePhoto",
  /** Account-level settings material: password capability/policy, login sessions, linked identities and the acting profile's devices. */
  settingsAccount: "settings.account",
  /** Replaces the account password (optionally signing other sessions out). */
  settingsChangePassword: "settings.changePassword",
  /** Sets a first password on an account that has none. */
  settingsAddPassword: "settings.addPassword",
  /** Ends one of the caller's other login sessions. */
  settingsRevokeSession: "settings.revokeSession",
  /** Disconnects a linked external sign-in identity. */
  settingsUnlinkIdentity: "settings.unlinkIdentity",
  /** Gives a settings device a custom name, or clears it. */
  settingsRenameDevice: "settings.renameDevice",
  /** Forgets a settings device (clears its settings and registry entry). */
  settingsForgetDevice: "settings.forgetDevice",
  /** Clears a device's stored settings while keeping the device. */
  settingsClearDeviceSettings: "settings.clearDeviceSettings",
  /** Revokes one enrolled app or device key. */
  settingsRevokeAppKey: "settings.revokeAppKey",
  /** Whether Astrid checks for stable updates when it opens. */
  updatesGetAutomaticChecks: "updates.getAutomaticChecks",
  /** Turns automatic update checks on or off. */
  updatesSetAutomaticChecks: "updates.setAutomaticChecks",

  // Downloads (whether Silo offers downloads to the acting profile)
  downloadsCapability: "downloads.capability",
  /** Whether a loaded title, episode or season can be offered for download. */
  downloadsEligibility: "downloads.eligibility",
  /** The local download library, monitors, storage totals and sync state. */
  downloadsLibrary: "downloads.library",
  /** Creates a movie, episode, season or whole-series download. */
  downloadsCreate: "downloads.create",
  /** Reads authoritative quality choices for an existing download. */
  downloadsQualityOptions: "downloads.qualityOptions",
  /** Replaces an existing completed download with another quality. */
  downloadsChangeQuality: "downloads.changeQuality",
  /** Cancels an active quality replacement, keeping the original copy. */
  downloadsCancelQualityChange: "downloads.cancelQualityChange",
  /** Deletes a local download and its server entry. */
  downloadsDelete: "downloads.delete",
  /** Retries a failed or paused local transfer. */
  downloadsRetry: "downloads.retry",
  /** Pauses an active or queued transfer, keeping partial bytes. */
  downloadsPause: "downloads.pause",
  /** Resumes a paused transfer from its partial bytes. */
  downloadsResume: "downloads.resume",
  /** Pauses every active or queued transfer, keeping partial bytes. */
  downloadsPauseAll: "downloads.pauseAll",
  /** Resumes every paused transfer within the concurrency limit. */
  downloadsResumeAll: "downloads.resumeAll",
  /** Moves one waiting transfer to the front of the queue. */
  downloadsPrioritize: "downloads.prioritize",
  /** Removes every local download and its server entry. */
  downloadsDeleteAll: "downloads.deleteAll",
  /** Plays a completed local download with the native player. */
  downloadsPlay: "downloads.play",
  /** Reveals a completed local download in Finder. */
  downloadsReveal: "downloads.reveal",
  /** Reads cached local artwork for a download card as a data URL. */
  downloadsArtwork: "downloads.artwork",
  /** Opens the native folder picker for the download location. */
  downloadsChooseDirectory: "downloads.chooseDirectory",
  /** Saves the chosen folder, optionally moving existing downloads. */
  downloadsSetDirectory: "downloads.setDirectory",
  /** Discards a pending folder picker choice. */
  downloadsCancelDirectoryChoice: "downloads.cancelDirectoryChoice",
  /** Selects the built-in Application Support download folder. */
  downloadsResetDirectory: "downloads.resetDirectory",
  /** Reveals the current download folder in Finder. */
  downloadsRevealDirectory: "downloads.revealDirectory",
  /** Creates, edits or removes a series download monitor. */
  downloadsSubscriptionCreate: "downloads.subscriptionCreate",
  downloadsSubscriptionUpdate: "downloads.subscriptionUpdate",
  downloadsSubscriptionDelete: "downloads.subscriptionDelete",

  // Metadata curation (administrator or metadata_curation permission)
  metadataCapabilities: "metadata.capabilities",
  metadataLoad: "metadata.load",
  metadataEdit: "metadata.edit",
  metadataRevert: "metadata.revert",
  /** The per-item "Refresh Metadata" card/title action (one item, monitored). */
  metadataItemRefresh: "metadata.itemRefresh",
  metadataMatchHints: "metadata.matchHints",
  metadataMatchSearch: "metadata.matchSearch",
  metadataMatchApply: "metadata.matchApply",
  metadataImages: "metadata.images",
  metadataImagesApply: "metadata.imagesApply",
  metadataImagesUpload: "metadata.imagesUpload",
  metadataImagesFilter: "metadata.imagesFilter",
  metadataImageSlot: "metadata.imageSlot",
  metadataNoticeClear: "metadata.noticeClear",

  // Search
  searchQuery: "search.query",
  searchMore: "search.more",
  searchSuggestions: "search.suggestions",
  calendarMonth: "calendar.month",

  // Silo Wrapped
  /** Whether the profile can open Silo Wrapped, and which year to open. */
  wrappedState: "wrapped.state",
  wrappedDismissPresent: "wrapped.dismissPresent",
  wrappedReport: "wrapped.report",
  /** Asks Silo, once, whether to show the seasonal invitation. */
  wrappedClaimInvitation: "wrapped.claimInvitation",
  wrappedDismissInvitation: "wrapped.dismissInvitation",

  // Live TV
  /** Whether the server offers the acting profile Live TV, and why not. */
  liveTVState: "tv.state",
  /** The profile's collections and groups, and the channel this Mac tuned last. */
  liveTVLineup: "tv.lineup",
  /** One page of what is on each channel now and next. */
  liveTVOnNow: "tv.onNow",
  /** One page of the guide over a window of at most six hours. */
  liveTVGuide: "tv.guide",
  /** Everything the server says about one programme. */
  liveTVProgram: "tv.program",
  /** Opens a channel in the native player. */
  liveTVWatch: "tv.watch",
  liveTVSetFavorite: "tv.setFavorite",
  liveTVSetCollectionHidden: "tv.setCollectionHidden",
  /** The On Now rows on Home, or with `editing` the profile's own arrangement. */
  liveTVHomeRows: "tv.homeRows",
  liveTVSaveHomeRows: "tv.saveHomeRows",
  searchFacets: "search.facets",
  /** Whether the search on show can be narrowed by initial. */
  searchLetters: "search.letters",

  // Playback (mirrors PlayerModel intents, PLAYBACK.md §4.1 / ARCHITECTURE.md §3)
  playbackPlay: "playback.play",
  playbackPause: "playback.pause",
  playbackToggle: "playback.togglePlayback",
  playbackSeek: "playback.seek",
  playbackSkip: "playback.skip",
  playbackSelectSubtitle: "playback.selectSubtitle",
  playbackSelectAudio: "playback.selectAudio",
  playbackSelectQuality: "playback.selectQuality",
  playbackGetVolume: "playback.getVolume",
  playbackSetVolume: "playback.setVolume",
  playbackToggleMute: "playback.toggleMute",
  playbackGetSubtitleAppearance: "playback.getSubtitleAppearance",
  playbackSetSubtitleAppearance: "playback.setSubtitleAppearance",
  playbackResetSubtitleAppearance: "playback.resetSubtitleAppearance",
  playbackGetDockProgress: "playback.getDockProgress",
  playbackSetDockProgress: "playback.setDockProgress",
  playbackGetPhoneRemote: "playback.getPhoneRemote",
  playbackSetPhoneRemote: "playback.setPhoneRemote",
  playbackDisconnectPhoneRemote: "playback.disconnectPhoneRemote",
  playbackGetTiming: "playback.getTiming",
  playbackSetTiming: "playback.setTiming",
  playbackGetDownmix: "playback.getDownmix",
  playbackSetDownmix: "playback.setDownmix",
  playbackGetAudioSourceFilter: "playback.getAudioSourceFilter",
  playbackSetAudioSourceFilter: "playback.setAudioSourceFilter",
  playbackStop: "playback.stop",
  playbackMinimise: "playback.minimise",
  playbackExpand: "playback.expand",
  playbackTogglePictureInPicture: "playback.togglePictureInPicture",
  playbackRetry: "playback.retry",
  playbackRestoreQuality: "playback.restoreQuality",
  // Session → playback start (the "Play" actions on browsing surfaces).
  playbackStartItem: "playback.startItem",
  playbackStartSeries: "playback.startSeries",
  playbackAnswerResume: "playback.answerResume",
  playbackDismissResume: "playback.dismissResume",
} as const;

export type CommandName = (typeof Commands)[keyof typeof Commands];

// ---------------------------------------------------------------------------
// Events
// ---------------------------------------------------------------------------

/** Every event the bridge emits. */
export const Events = {
  /** The initial state snapshot, sent once the app reports `app.ready`. */
  snapshot: "app.snapshot",
  /** Boolean reported after the host window enters or exits full screen. */
  fullScreenChanged: "window.fullScreenChanged",
  /** Session state changed (server connected, sign-in stage, profile, sign-out). */
  stateChanged: "app.stateChanged",
  /** Playback state snapshot, replayed on every change. */
  phoneRemoteChanged: "playback.phoneRemoteChanged",
  playbackState: "playback.state",
  /** A feature payload changed (replayed when the native model mutates). */
  signInChanged: "signin.changed",
  /** The connection model changed (connect attempt completing). */
  connectionChanged: "connection.changed",
  /** The Silo servers found on the local network changed. */
  macServersFound: "mac.serversFound",
  /** A resume choice is waiting: Play found a saved position. */
  resume: "playback.resume",
  /** Playback could not start; carry the message. */
  playbackFailure: "playback.failure",
  /** A local playback session's stop has settled: its final progress sample
   * was written to Silo by the `DELETE /playback/{session_id}` request (or the
   * session had no plan to stop). Continue Watching is re-read from this
   * point — the page the viewer returned to read its watch state before the
   * stop's writes landed. */
  playbackStopped: "playback.stopped",
  /** Another client's playback stop wrote watch state on the server: Silo's
   * `user_state.changed` event with `playback_stopped` on the events socket. */
  playbackProgressChanged: "playback.progressChanged",
  /** Silo confirmed a change to the profile’s Home rows. */
  appearanceChanged: "preferences.appearanceChanged",
  homePreferencesChanged: "home.preferencesChanged",
  /** Settings changed on another client; carries the whole settings state. */
  preferencesChanged: "preferences.changed",
  /** The native player asked to open a title (its header click). */
  navigation: "navigation.openTitle",
  /** A native macOS menu command for the hosted interface. */
  command: "app.command",
  /** A title's catalog facts changed on the server (a match applied moved
   * an item's identity, for example); screens showing it re-read it. */
  titleSubtitleAdded: "title.subtitleAdded",
  titleChanged: "catalog.titleChanged",
  /** Localized media changed (the profile's `catalog.metadata_language` was
   * written or reset): screens showing catalog text re-read it. */
  localizationChanged: "catalog.localizationChanged",
  /** The server's streams or running jobs changed: read `admin.activity` again. */
  adminActivityChanged: "admin.activityChanged",
  /** One item's artwork changed through the metadata editor's Images tab:
   * carries that item's fresh (cache-busted) poster/backdrop/still URLs so
   * every mounted representation of that item swaps to the new image; no
   * other item is touched and nothing is re-read. */
  artworkChanged: "catalog.artworkChanged",
  /** A library's management operations changed state (scan accepted, refresh
   * running, finished, failed or canceled): the sidebar updates its indicator. */
  libraryAdminChanged: "library.adminChanged",
  /** `catalog.item.changed` from Silo's realtime catalog channel: one item's
   * metadata/catalog state changed (`metadata_updated`, `added`, …). */
  catalogItemChanged: "catalog.itemChanged",
  /** The server's catalog moved, or may have while events were missed: screens
   * showing the affected libraries re-read their page quietly. */
  catalogChanged: "catalog.changed",
  /** The libraries whose changes are still arriving, for the sidebar spinner. */
  catalogActivity: "catalog.activity",
  /** Catalog changes settled. Re-read mounted series from the library. */
  seriesInvalidated: "catalog.seriesInvalidated",
  /** One item's per-item metadata refresh (`metadata.itemRefresh`) changed
   * state: the menu's busy state and the completion/failure toast. */
  itemMetadataRefreshChanged: "metadata.itemRefreshChanged",
  /** The Silo server became unavailable while the app was in use: show the
   * connection banner and disable server actions. */
  connectionInterrupted: "connection.interrupted",
  /** The connection was re-established: dismiss the banner and
   * reconcile stale content. The underlying interface state is untouched. */
  connectionRestored: "connection.restored",
  /** The resolved interface language changed (the acting profile's
   * `ui.app_language`, or the profile/session changed): switch the catalog
   * and re-render at once. */
  languageChanged: "app.languageChanged",
  /** The acting profile's download capability changed, or stopped being known:
   * anything drawn from the previous answer is out of date. */
  downloadsCapabilityChanged: "downloads.capabilityChanged",
  /** The local download library, a transfer's progress, a monitor or the
   * queued offline progress changed. */
  downloadsLibraryChanged: "downloads.libraryChanged",
  /** An explicit quality replacement completed, failed or was cancelled. */
  downloadsQualityOutcome: "downloads.qualityOutcome",
  /** Whether the acting profile has Live TV changed, or stopped being known. */
  liveTVStateChanged: "tv.stateChanged",
  /** The schedule, the lineup or a TV setting changed: open pages read again. */
  liveTVChanged: "tv.changed",
  /** The debounced toolbar query string, ready for the parallel Live TV search. */
  searchPreviewStarted: "search.previewStarted",
} as const;

export type EventName = (typeof Events)[keyof typeof Events];

// ---------------------------------------------------------------------------
// Session state (app state snapshot)
// ---------------------------------------------------------------------------

/** Where the app is in connection → sign-in → profile → home. */
export type AppStage = "connection" | "signIn" | "profilePicker" | "home";

export interface ServerSummary {
  /** The verified base URL the app talks to. */
  baseURL: string;
  /** Stable deployment identity, absent when the server did not offer one. */
  serverID?: string;
}

export interface AccountSummary {
  id: string;
  username: string;
  isAdministrator: boolean;
  /** `metadata_curation`, held without being an administrator. */
  canCurateMetadata: boolean;
}

export interface ProfileSummary {
  id: string;
  name: string;
  hasPIN: boolean;
  isChild: boolean;
  /** `is_primary`: the household parent. Admin options follow Silo's
   * acting-admin policy: the admin role on the primary profile only. */
  isPrimary: boolean;
  profilePhotoURL?: string;
}

/** The decorations the interface can draw, mirrored as `SeasonalDecoration` in
 * Swift. Swift owns the calendar. */
export type SeasonalDecoration = "christmas" | "newYear" | "halloween";

/** Mirrors `WebSeasonalEffectsState` in Swift. */
export interface SeasonalEffectsState {
  decoration: SeasonalDecoration;
  enabled: boolean;
  canDraw: boolean;
}

export interface SetSeasonalDecorationsPayload {
  value: boolean;
}

/** The app state snapshot, mirrored as `WebAppStateSnapshot` in Swift. */
export interface AppStateSnapshot {
  smoothScrolling?: boolean;
  posterGlow?: boolean;
  /** Absent outside a season. */
  seasonalEffects?: SeasonalEffectsState;
  /** The acting profile's stored default library tab, scoped to the server
   * and account. Absent until a profile is selected. */
  defaultLibraryTab?: "recommended" | "library" | "collections";
  /** Whether Silo reports collections supported and allowed for the acting
   * profile. Absent until the capability read answers. */
  collectionsAvailable?: boolean;
  /** Version tag so a future shape change is explicit, never silent. */
  schema: "app.state.v1";
  stage: AppStage;
  server?: ServerSummary;
  account?: AccountSummary;
  profile?: ProfileSummary;
  interruption?: ConnectionInterruptedPayload;
  /** The resolved interface language tag (the profile's `ui.app_language`
   * matched against this build's shipped languages, else the device list,
   * else English). Additive: absent on older hosts. */
  language?: string;
  /** macOS Reduce Transparency, which WebKit has no media query for. */
  reducesTransparency?: boolean;
}

/** `app.languageChanged`: the resolved interface language changed. Mirrors
 * `WebAppLanguagePayload` in Swift. */
export interface AppLanguagePayload {
  schema: "app.language.v1";
  language: string;
}

// ---------------------------------------------------------------------------
// Media browsing payloads (shapes for the upcoming screen migration)
// ---------------------------------------------------------------------------

export type LibraryKind = "movies" | "tvShows" | "audiobooks" | "other";

export interface LibrarySummary {
  id: string;
  name: string;
  kind: LibraryKind;
}

export interface CatalogCard {
  itemID: string;
  title: string;
  subtitle?: string;
  posterURL?: string;
  year?: number;
  watched: boolean;
  progress?: number;
}

export interface HomeSectionSummary {
  id: string;
  sectionType: string;
  title: string;
  isFeatured: boolean;
  isCustom: boolean;
  hasMore: boolean;
  items: CatalogCard[];
}

// ---------------------------------------------------------------------------
// Playback state (mirrors PlayerModel's published state)
// ---------------------------------------------------------------------------

export type PlaybackStageMode = "hidden" | "full" | "mini";

export type PlaybackStage =
  | "connecting"
  | "preparing"
  | "buffering"
  | "ready"
  | "playing"
  | "paused"
  | "seeking"
  | "rebuffering"
  | "reconnecting"
  | "recovering"
  | "ended"
  | "failed";

export interface TrackIdentity {
  id: string;
  index: number;
}

export interface AudioTrackOption {
  index: number;
  id: string;
  name: string;
  language?: string;
  isSelected: boolean;
}

export interface SubtitleTrack {
  trackID: string;
  combinedIndex: number;
  language?: string;
  label?: string;
  isForced: boolean;
  delivery: "sidecar" | "burnInOnly" | "other";
  isUnplayable: boolean;
}

export interface SubtitleChoice {
  track: SubtitleTrack;
  title: string;
  detail?: string;
  isSelected: boolean;
}

export interface QualityRung {
  label: string;
  displayName?: string;
  height?: number;
  bitrateKbps?: number;
  preservesSource: boolean;
}

export interface PlaybackNotice {
  kind: "information" | "success" | "warning" | "failure";
  message: string;
  actionLabel?: string;
}

/** Silo-backed subtitle appearance and brightness preferences, mirrored by
 * `WebSubtitleAppearance` in Swift. */
export interface SubtitleAppearancePayload {
  appearance: {
    fontSize: "small" | "medium" | "large" | "xlarge" | "xxlarge";
    fontFamily: string;
    fontColor: string;
    textOpacity: number;
    backgroundColor: string;
    backgroundStyle: "box" | "shadow" | "outline" | "none";
    backgroundOpacity: number;
    textOutline: boolean;
    textOutlineColor: string;
    position: "bottom" | "lower-third" | "top";
  };
  brightness: { sdr: number; hdr: number; dolbyVision: number };
  appearanceScope: "profile" | "profile_device" | "default" | "unavailable";
  brightnessScope: "profile" | "profile_device" | "default" | "unavailable";
}

/** A Mac-local boolean preference (downmix to stereo, audio source filter),
 * carried by `playback.getDownmix` / `playback.setDownmix` and
 * `playback.getAudioSourceFilter` / `playback.setAudioSourceFilter` and
 * mirrored as `WebEnabledPreference` in Swift. */
export interface PlayerTiming {
  controls: "normal" | "extended" | "always";
  countdown: "standard" | "extended" | "manual";
}

export interface EnabledPreferencePayload {
  enabled: boolean;
}

export interface PhoneRemoteSettings extends EnabledPreferencePayload {
  connected: boolean;
}

/** The playback state snapshot, mirrored as `WebPlaybackStateSnapshot` in Swift.
 * Sent when what the player shows or offers changes. `positionSeconds`,
 * `bufferedAheadSeconds` and `finishTime` are read at that moment and are not
 * followed as they move. */
export interface PlaybackStateSnapshot {
  schema: "playback.state.v1";
  mode: PlaybackStageMode;
  stage: PlaybackStage;
  title: string;
  subtitle?: string;
  seriesTitle?: string;
  itemID: string;
  seriesID?: string;
  positionSeconds: number;
  durationSeconds?: number;
  isPlaying: boolean;
  wantsToPlay: boolean;
  bufferedAheadSeconds?: number;
  volume: number;
  isMuted: boolean;
  canRetry: boolean;
  hasVideo: boolean;
  isPictureInPicturePossible: boolean;
  isPictureInPictureActive: boolean;
  notice?: PlaybackNotice;
  audioOptions: AudioTrackOption[];
  selectedAudio?: TrackIdentity;
  subtitleChoices: SubtitleChoice[];
  qualityChoices: QualityRung[];
  activeQuality?: string;
  /** The wall-clock finish time (ISO 8601), or absent when the runtime is unknown. */
  finishTime?: string;
}

// ---------------------------------------------------------------------------
// Feature payloads (screens migrated onto the bridge)
// ---------------------------------------------------------------------------
// These mirror the Swift `Codable` types in Astrid/Web/WebFeaturePayloads.swift.
// They are returned by commands and, for sign-in/playback, replayed as events.

/** A page's coarse loading state, flattened to what a screen draws. */
export type LoadingState = "idle" | "loading" | "loaded" | "failed" | "unavailable";

/** A failure in a person's terms, mirroring the native `LoadFailure`. */
export interface LoadFailurePayload {
  kind: "unreachable" | "signedOut" | "noAccess" | "refused" | "unreadable";
  title: string;
  message: string;
  canRetry: boolean;
}

// --- Connection ------------------------------------------------------------

export type ConnectionTransport = "auto" | "https" | "http";
export type ConnectionAttemptOutcome = "notTried" | "connected" | "skipped" | "refused" | "failed";

export interface ConnectionAttemptPayload {
  address: string;
  outcome: ConnectionAttemptOutcome;
  summary: string;
}

export interface ConnectedServerPayload {
  baseURL: string;
  serverID?: string;
  needsSetup: boolean;
  isEncrypted: boolean;
}

export interface SavedServerRow {
  address: string;
  active: boolean;
}

export interface ConnectionState {
  hasSavedServers?: boolean;
  schema: "connection.state.v1";
  address: string;
  transport: ConnectionTransport;
  port: string;
  isConnecting: boolean;
  errorMessage?: string;
  /** The fields `errorMessage` belongs to; empty for the whole form. */
  errorFields?: InputFieldName[];
  transportNotice?: "automaticHTTP" | "unencryptedHTTP";
  candidates: string[];
  attempts: ConnectionAttemptPayload[];
  connectedServer?: ConnectedServerPayload;
}

/** Silo servers advertised on the local network. Mirrors
 * `WebDiscoveredServers` in Swift. */
export interface DiscoveredServersPayload {
  schema: "mac.servers.v1";
  servers: { id: string; name: string; address: string }[];
  /** Astrid may not use the local network. */
  isDenied: boolean;
}

/** How downloads behave on this Mac. Mirrors `WebDownloadOptions` in Swift. */
export interface DownloadOptionsPayload {
  schema: "mac.downloadOptions.v1";
  sendsAlerts: boolean;
  usesLimitedNetworks: boolean;
  /** macOS refused the notifications just asked for. */
  alertsDenied: boolean;
}

// --- Connection interruption ------------------------------------------------

/** The server became unavailable while the app was in use
 * (`connection.interrupted`). The interface underneath stays mounted. */
export interface ConnectionInterruptedPayload {
  schema: "connection.interrupted.v1";
  /** The server address the app lost its connection to. */
  serverAddress?: string;
  /** Whether an active playback session was preserved through the outage. */
  playbackPreserved: boolean;
  /** Whether the acting profile has a playable local download. */
  hasLocalDownloads?: boolean;
}

/** The connection was re-established (`connection.restored`). */
export interface ConnectionRestoredPayload {
  schema: "connection.restored.v1";
  /** Whether an interrupted playback stream had to be re-established. */
  playbackReacquired: boolean;
}

/** The answer to `connection.retry`. */
export interface ConnectionRetryResult {
  schema: "connection.retry.v1";
  /** Whether the connection was re-established by this attempt. */
  connected: boolean;
}

// --- Sign-in ---------------------------------------------------------------

export type SignInStage = "loading" | "ready" | "waiting" | "signedIn";

export interface SignInProviderPayload {
  id: string;
  displayName: string;
  iconURL?: string;
}

export interface SignInNotePayload {
  id: string;
  text: string;
}

export interface SignedInAccountPayload {
  id: string;
  username: string;
  email: string;
  isAdministrator: boolean;
  providerName: string;
}

export interface SignInState {
  activity?: "password" | "device";
  deviceAvailable?: boolean;
  devicePrompt?: { address: string; code: string; activationURL: string; opened: boolean };
  schema: "signin.state.v1";
  stage: SignInStage;
  providers: SignInProviderPayload[];
  /** The providers that take a password, when there is more than one. */
  credentialProviders?: SignInProviderPayload[];
  passwordResetAvailable?: boolean;
  passwordLoginAvailable: boolean;
  nativeSignInServed: boolean;
  notes: SignInNotePayload[];
  errorMessage?: string;
  /** The fields `errorMessage` belongs to; empty for the whole form. */
  errorFields?: InputFieldName[];
  previousUsername?: string;
  signedInAccount?: SignedInAccountPayload;
}

// --- Profiles --------------------------------------------------------------

export type ProfilePickerStage = "loading" | "choosing" | "selected";

export interface ProfilePayload {
  id: string;
  name: string;
  hasPIN: boolean;
  isChild: boolean;
  isPrimary: boolean;
  avatarURL?: string;
}

export interface ProfilePickerState {
  schema: "profiles.state.v1";
  stage: ProfilePickerStage;
  accountName: string;
  profiles: ProfilePayload[];
  /** The household profile limit, when the server reported one. */
  maxProfiles?: number;
  /** Whether the picker offers a new-profile tile (under the limit or unknown). */
  canCreateProfile: boolean;
  /** A failed read can be retried. An empty household is a successful read. */
  listLoadFailed?: boolean;
  /** True while a new profile is being created. */
  isCreatingProfile: boolean;
  /** True while a profile is being edited or deleted. */
  isUpdatingProfile: boolean;
  /** The preset profile photos the profile editor offers, when the server has them. */
  profilePhotoCategories: ProfilePhotoCategoryPayload[];
  /** The profile the session is signed in as, when known: the signed-in
   * profile a switcher is returning from, or the chosen one on the selected
   * stage. Absent before any profile has been picked this session. */
  activeProfileID?: string;
  /** Set while the household-manager PIN prompt is up: the primary profile
   * whose PIN must be verified before a profile can be created, edited or
   * deleted. */
  managerPINProfileID?: string;
  managerPINRejected: boolean;
  isCheckingManagerPIN: boolean;
  unlockingProfileID?: string;
  pinLength: number;
  pinRejected: boolean;
  isCheckingPIN: boolean;
  isSigningOut: boolean;
  errorMessage?: string;
  /** The fields `errorMessage` belongs to; empty for the whole form. */
  errorFields?: InputFieldName[];
  restoredProfileNotice?: string;
  selected?: ProfilePayload;
}

// --- Catalog (shared across home / library / browse / detail) --------------

export interface CardUserStatePayload {
  played: boolean;
  isFavorite: boolean;
  inWatchlist: boolean;
}

export type ContentRatingStatus = "recognised" | "ambiguous" | "unrecognised";
export type ContentRatingSystem = "bbfc" | "mpa" | "fsk" | "acb" | "usTv";
export type ContentRatingMedium = "film" | "television";
export type ContentRatingEnforcement = "advisory" | "voluntaryCinema" | "legal";

/** One issuing body's independent interpretation of a rating label. */
export interface ContentRatingDetailPayload {
  system: ContentRatingSystem;
  authority: string;
  country: string;
  medium: ContentRatingMedium;
  /** The canonical label in that system, for example `PG-13`. */
  classification: string;
  /** Plain-English explanation of the rating. */
  summary: string;
  /** Recommended minimum age or parental guidance, when stated separately. */
  guidance?: string;
  /** The minimum age the system states, when it states one. */
  minimumAge?: number;
  /** Applicable viewing or admission restriction, when any. */
  restriction?: string;
  enforcement: ContentRatingEnforcement;
}

/**
 * Native interpretation of a stored content-rating string, mirroring
 * `WebContentRatingGuidance` in Astrid/Web/WebFeatureDetailPayloads.swift.
 * `original` is preserved exactly; an ambiguous label carries the systems that
 * actually use it rather than a guessed country or converted rating.
 */
export interface ContentRatingGuidancePayload {
  original: string;
  status: ContentRatingStatus;
  /** Present only when `status` is `recognised`. */
  rating?: ContentRatingDetailPayload;
  /** Present only when `status` is `ambiguous`. */
  possibilities: ContentRatingDetailPayload[];
}

export interface CatalogCardPayload {
  overlaySummary?: Record<string, unknown>;
  watchedCount?: number;
  unplayedCount?: number;
  id: string;
  kind: string;
  title: string;
  seriesTitle?: string;
  seriesID?: string;
  year?: number;
  overview: string;
  genres: string[];
  posterURL?: string;
  backdropURL?: string;
  /** Whether posterURL/backdropURL is an episode's own still; absent when the
   * server did not report provenance. */
  posterIsEpisodeStill?: boolean;
  backdropIsEpisodeStill?: boolean;
  /** Whether the profile has started this item and not finished it (Silo's
   * position_seconds present, or a Continue Watching in_progress card). */
  isInProgress?: boolean;
  positionSeconds?: number;
  durationSeconds?: number;
  /** The profile's last progress update; the token a Continue Watching
   * dismissal carries. */
  progressUpdatedAt?: string;
  itemSource?: string;
  episodeNumber?: number;
  seasonNumber?: number;
  episodeLabel?: string;
  userState?: CardUserStatePayload;
  /** Derived, sent so React never re-derives presentation rules. */
  headline: string;
  subtitle?: string;
  /** An episode's `subtitle` with a short code ("S4 E2 · Title"), for narrow cards. */
  compactSubtitle?: string;
  progress?: number;
  isDirectlyPlayable: boolean;
  isSeries: boolean;
  /** A television show: a series, or a season/episode card belonging to one. */
  isTelevision?: boolean;
  isPlayable: boolean;
  isWatched: boolean;
  isInWatchlist: boolean;
  /** Silo's per-item metadata match state (`CatalogItem.status`): `pending`,
   * `matched`, `unmatched` or `ambiguous`. `pending` means the item's metadata
   * is still being processed (a newly discovered item); only that per-item
   * state drives the poster's loading treatment. Absent when the payload did
   * not carry one. */
  status?: string;
  /** On a series or season card, the episode the server says to play next
   * (`play_content_id`). Absent when the item plays itself. */
  playContentID?: string;
  /** Native interpretation of the card's `content_rating` overlay badge. */
  contentRatingGuidance?: ContentRatingGuidancePayload;
  /** The server's value for a list sorted by progress (0 to 1) or plays.
   * Absent on other lists, and for a title the server gave no value. */
  sortProgressRatio?: number;
  sortPlayCount?: number;
  listeningLabel?: string;
}

export interface CollectionCardPayload {
  id: string;
  source: string;
  title: string;
  posterURL?: string;
  itemCount: number;
}

export interface HomeSectionPayload {
  id: string;
  sectionType: string;
  title: string;
  isFeatured: boolean;
  isCustom: boolean;
  hasMore: boolean;
  items: CatalogCardPayload[];
  collections: CollectionCardPayload[];
  /** The row's `library_id` when its filter names one library. */
  libraryID?: string;
  /** The server's `title_key` when the row title is the server's own text. */
  titleKey?: string;
  /** The server's `title_args`: values for the `title_key` template's
   * placeholders, by name (`{"library": "Films"}`). */
  titleArgs?: Record<string, string>;
  /** `movies` / `tvShows` when the row names one media family. */
  mediaFamily?: string;
  /** The sidebar destination the row's "See all" highlights: a library id or `forYou`. */
  relatedDestination?: string;
}

export type LibraryKindPayload = "movies" | "tvShows" | "audiobooks" | "other";

export interface LibraryPayload {
  id: string;
  name: string;
  kind: LibraryKindPayload;
}

// --- Home ------------------------------------------------------------------

export interface HomeState {
  schema: "home.state.v1";
  loading: LoadingState;
  failure?: LoadFailurePayload;
  profile?: ProfilePayload;
  accountName: string;
  libraries: LibraryPayload[];
  /** Whether `libraries` is the server's complete list for the profile:
   * absent (older hosts) or true means yes; false means the library read did
   * not succeed, so an empty or stale list must not be read as "removed". */
  librariesLoaded?: boolean;
  rows: HomeSectionPayload[];
}

export interface CardToggleResult {
  kind: "favorite" | "watchlist" | "watched";
  itemID: string;
  accepted: boolean;
  /** The flag's new value: true = added, false = removed. */
  added?: boolean;
  /** Why the write was refused. */
  failureMessage?: string;
}

// --- Changes to many titles --------------------------------------------------

export interface BulkSupport {
  schema: "bulk.support.v1";
  watched: boolean;
  favorites: boolean;
  watchlist: boolean;
  collections: boolean;
  /** The card kinds Silo can mark watched. */
  watchedKinds: string[];
  /** The most titles one metadata refresh may name. */
  refreshLimit: number;
}

export interface BulkApplyRequest {
  action:
    | "watched"
    | "favorite"
    | "watchlist"
    | "collection"
    | "removeFromHistory"
    | "refreshMetadata";
  itemIDs: string[];
  /** Turns the state on or off, for the actions that have two directions. */
  value?: boolean;
  collectionID?: string;
}

/** History returns a batch result and leaves both ID lists empty. */
export interface BulkResult {
  schema: "bulk.result.v1";
  historyRemoval?: "updated" | "notFound" | "unconfirmed";
  changedIDs: string[];
  failedIDs: string[];
  /** Why the first title that did not change was refused. */
  message?: string;
}

// --- Library ---------------------------------------------------------------

export interface LibraryGroupPayload {
  group: string;
  title: string;
  rows: HomeSectionPayload[];
}

export interface LibraryState {
  schema: "library.state.v1";
  loading: LoadingState;
  failure?: LoadFailurePayload;
  library?: LibraryPayload;
  groups: LibraryGroupPayload[];
}

/** A curated collection card in the library's Collections tab. */
export interface LibraryCollectionCardPayload {
  id: string;
  title: string;
  posterURL?: string;
  itemCount: number;
  /** `library` (server collection) or `user` (personal collection). */
  source: "library" | "user";
  creatorProfileID?: string;
}

export interface LibraryCollectionGroupPayload {
  id: string;
  name: string;
  /** `admin` (server collections) or `user_collections` (personal). */
  kind: string;
  collections: LibraryCollectionCardPayload[];
}

export interface LibraryCollectionsState {
  schema: "library.collections.v1";
  loading: LoadingState;
  failure?: LoadFailurePayload;
  groups: LibraryCollectionGroupPayload[];
  ungrouped: LibraryCollectionCardPayload[];
}

/** A paged grid of a library's or collection's titles. */
export interface CatalogGridState {
  schema: "catalog.grid.v1";
  loading: LoadingState;
  failure?: LoadFailurePayload;
  items: CatalogCardPayload[];
  total: number;
  totalExact: boolean;
  hasMore: boolean;
  isLoadingMore: boolean;
  /** Index of `items[0]` in the whole filtered, sorted result. */
  windowStart?: number;
  /** True when pages before the current window can be loaded. */
  hasEarlier?: boolean;
}

/** One criterion applied to a library's title grid. Extend `kind` as more
 * filter criteria are supported; each maps to a documented catalog query. */
export interface LibraryFilterPayload {
  kind:
    | "author"
    | "narrator"
    | "series"
    | "genre"
    | "year"
    | "content_rating"
    | "resolution"
    | "audio_language"
    | "subtitle_language";
  value: string;
}

/** The filter values available in a library's scope (`library.filters`). */
export interface LibraryFiltersState {
  schema: "library.filters.v1";
  loading: LoadingState;
  failure?: LoadFailurePayload;
  genres: string[];
  contentRatings?: string[];
  resolutions?: string[];
  audioLanguages?: string[];
  subtitleLanguages?: string[];
}

/** How a library's title grid is ordered. */
export interface LibrarySortPayload {
  field:
    | "author"
    | "narrator"
    | "series"
    | "title"
    | "added_at"
    | "progress"
    | "plays"
    | "release_date"
    | "year"
    | "runtime"
    | "rating_imdb"
    | "resolution"
    | "bitrate";
  order: "asc" | "desc";
}

export interface LibraryLetterPayload {
  letter: string;
  count: number;
  /** Zero-based index of the letter's first title in the sorted result. */
  position: number;
}

export interface LibraryLetterRunPayload {
  letter: string;
  /** Zero-based index where this consecutive run of titles starts. */
  position: number;
}

/** The alphabet index of a title-ordered, filtered library (`library.letters`). */
export interface LibraryLettersState {
  schema: "library.letters.v1";
  loading: LoadingState;
  failure?: LoadFailurePayload;
  /** False when this server does not offer the letter index. */
  available: boolean;
  total: number;
  letters: LibraryLetterPayload[];
  runs: LibraryLetterRunPayload[];
}

// --- Browse (watchlist / favourites / history) ---------------------------

export interface WatchRecordPayload {
  mediaItemID: string;
  watchedAt?: string;
  durationSeconds: number;
  completed: boolean;
  status: string;
  whenLabel?: string;
}

export interface BrowseGridState {
  schema: "browse.state.v1";
  kind: "watchlist" | "favorites" | "history" | "forYou";
  loading: LoadingState;
  failure?: LoadFailurePayload;
  items: CatalogCardPayload[];
  watchRecords: Record<string, WatchRecordPayload>;
  hasMore: boolean;
  isLoadingMore: boolean;
}

// --- Section browser -------------------------------------------------------

export interface SectionBrowserState {
  schema: "section.state.v1";
  loading: LoadingState;
  failure?: LoadFailurePayload;
  title: string;
  items: CatalogCardPayload[];
  total: number;
  totalExact: boolean;
  hasMore: boolean;
  isLoadingMore: boolean;
  /** The sidebar destination the list belongs to (a library id or `forYou`). */
  relatedLibraryID?: string;
}

// --- Title detail ----------------------------------------------------------

export interface CastMemberPayload {
  name: string;
  character: string;
  order: number;
  photoURL?: string;
  personID?: string;
}

export interface WatchRollupPayload {
  played: boolean;
  watchedCount?: number;
  unplayedCount?: number;
  inProgressCount?: number;
  isInProgress?: boolean;
  positionSeconds?: number;
  durationSeconds?: number;
  lastFileID?: string;
}

export interface ViewerFlagsPayload {
  played: boolean;
  isFavorite: boolean;
  inWatchlist: boolean;
  isNotInterested?: boolean;
  /** The profile's own rating, 1 to 10 (half stars). */
  rating?: number;
}

/** One library's audio and subtitle choices, in Silo's own member names. An
 * absent or empty member follows the profile's settings. */
export interface LibraryPlaybackPreference {
  library_id: string;
  audio_language?: string;
  subtitle_language?: string;
  subtitle_mode?: string;
  show_forced_subtitles?: boolean;
}

export interface LibraryPlaybackSettingsState {
  items: LibraryPlaybackPreference[];
  subtitles: {
    libraryID: string;
    mode?: string;
    hasPreferredLanguage: boolean;
    fallbackOverride?: string;
  }[];
  canResetSubtitles: boolean;
}

export interface PersonalSupport {
  ratings: boolean;
  notInterested: boolean;
  /** The kinds of scope the profile may shuffle. */
  shuffle?: string[];
  requests?: boolean;
  inbox?: boolean;
}

export interface TitleTrackOption {
  id: string;
  label: string;
}

export interface TitleTracks {
  fileID: string;
  video: string;
  audio: string[];
  audioIndex: number;
  subtitles: TitleTrackOption[];
  /** The files to choose between, empty when there is only one. */
  versions: TitleTrackOption[];
}

export interface TitleTrackChoice {
  fileID: string;
  /** The viewer picked this version, so no other may stand in for it. */
  pinsFile?: boolean;
  audio?: string;
  subtitle?: string;
}

export interface RequestableTitle {
  mediaType: string;
  tmdbID: number;
  title: string;
  year?: number;
  overview: string;
  /** Set when the title is already in the library. */
  itemID?: string;
  requestable: boolean;
  requested: boolean;
}

export interface HomeLayoutRow {
  id: string;
  title: string;
  /** The name a rename can go back to; empty for a saved row of the profile's own. */
  defaultTitle: string;
  own: boolean;
  hidden: boolean;
  hero: boolean;
  canBeHero: boolean;
}

export interface HomeLayoutPayload {
  rows: HomeLayoutRow[];
  presets: { id: string; title: string; detail: string }[];
}

export interface HomeLayoutEdit {
  /** Present only when rows were moved. */
  order?: string[];
  /** An empty title goes back to the original name. */
  changes: Record<string, { hidden?: boolean; title?: string; hero?: boolean }>;
  added: { id: string; presetID: string }[];
  deleted: string[];
}

export interface MediaRequestPayload {
  id: string;
  title: string;
  year?: number;
  state: string;
  reason?: string;
  itemID?: string;
}

export interface InboxPayload {
  cutoff: string;
  items: {
    id: string;
    type: string;
    createdAt: string;
    isRead: boolean;
    subject: string;
    itemID?: string;
  }[];
}

export interface BoxSetPayload {
  title: string;
  items: CatalogCardPayload[];
}

/** An extra to play (`itemID`) or a trailer to open (`url`). */
export interface TitleClip {
  title: string;
  kind: string;
  itemID?: string;
  url?: string;
}

export interface AudiobookDetail {
  authors: string[];
  narrators: string[];
  publisher?: string;
  series?: string;
  narrations: { id: string; names: string[] }[];
  durationLabel?: string;
  hasResume: boolean;
  chapterElapsed?: number;
  chapterProgress?: number;
  currentChapter?: number;
  remainingLabel?: string;
  playable: boolean;
  chapters: { title: string; start: number; duration?: number }[];
}

export interface AudiobookGroups {
  items: { name: string; count: number; durationLabel?: string; cover?: string }[];
  nextCursor?: string;
}

export interface TitleDetailPayload {
  audiobook?: AudiobookDetail;
  extras?: TitleClip[];
  trailers?: TitleClip[];
  logoURL?: string;
  id: string;
  kind: string;
  title: string;
  overview: string;
  tagline: string;
  genres: string[];
  backdropURL?: string;
  posterURL?: string;
  posterIsEpisodeStill?: boolean;
  backdropIsEpisodeStill?: boolean;
  runtimeMinutes?: number;
  year?: number;
  contentRating: string;
  /** Recommended minimum viewer age from an advisory service, when present. */
  advisoryAge?: number;
  advisorySource?: string;
  /** Native interpretation of `contentRating` for the badge tooltip. */
  contentRatingGuidance?: ContentRatingGuidancePayload;
  seasonCount?: number;
  episodeCount?: number;
  /** The air or release date as the server sent it (`YYYY-MM-DD`). */
  airDate: string;
  showStatus: string;
  seasonNumber?: number;
  episodeNumber?: number;
  episodeLabel?: string;
  seriesID?: string;
  seriesTitle: string;
  cast: CastMemberPayload[];
  viewerState: ViewerFlagsPayload;
  rollup?: WatchRollupPayload;
  isSeries: boolean;
  isEpisode: boolean;
  hasParentSeries: boolean;
  isFullyWatched: boolean;
  isSeriesWatched: boolean;
  playItemID?: string;
  /** The primary Play button's label, resolved natively. */
  playLabel?: string;
  /** Saved playback for the primary series target (playItemID). */
  seriesResume?: {
    seasonNumber?: number;
    episodeNumber?: number;
    episodeNumberEnd?: number;
    episodeLabel?: string;
    title?: string;
    fraction?: number;
    remainingMinutes?: number;
  };
  playUnavailableReason?: string;
  /** The local theme songs the item inherits, when it has a set. */
  themes?: TitleThemeSongSetPayload;
}

/** One local theme song on a title (`ThemeSong`). */
export interface TitleThemeSongPayload {
  id: string;
  title: string;
  durationSeconds: number;
  container: string;
}

/** The item detail's inherited theme-song set (`ThemeSongSet`): the item that owns the theme and its songs in the server's order. */
export interface TitleThemeSongSetPayload {
  ownerID: string;
  items: TitleThemeSongPayload[];
}

/** What the title screen reports so native can play the profile's theme music. */
export interface TitleThemeMusicPayload {
  /** The title page item; absent when no title page is open. */
  itemID?: string;
  /** The page's detail has not settled yet: native suspends the page's theme, keeping its position. */
  loading?: boolean;
  /** The detail's theme set when settled; null/absent when the item has none. */
  themes?: TitleThemeSongSetPayload | null;
}

export interface SeasonSummaryPayload {
  id: string;
  seasonNumber: number;
  title: string;
  episodeCount: number;
  airDate: string;
  overview: string;
  posterURL?: string;
  isSpecials: boolean;
  isPlayed: boolean;
  rollup?: WatchRollupPayload;
  label: string;
  playLabel: string;
}

export interface EpisodeProgressPayload {
  played: boolean;
  isInProgress: boolean;
  positionSeconds?: number;
  durationSeconds?: number;
  fraction?: number;
  resumePosition?: number;
}

export interface EpisodeSummaryPayload {
  id: string;
  seasonNumber: number;
  episodeNumber: number;
  episodeNumberEnd?: number;
  title: string;
  overview: string;
  runtimeMinutes: number;
  airDate: string;
  stillURL?: string;
  /** Whether stillURL is the episode's own still; absent when provenance is
   * unavailable, false when series artwork is used as a fallback. */
  stillIsEpisodeStill?: boolean;
  seriesTitle: string;
  numbering: string;
  runtimeLabel: string;
  /** Absent on local download rows without a catalog listing. */
  hasReadableFile?: boolean;
  isPlayed: boolean;
  /** Whether the episode is on the profile's favourites list. */
  isFavorite: boolean;
  /** Whether the episode is on the profile's watchlist. */
  inWatchlist: boolean;
  progress?: EpisodeProgressPayload;
}

export interface TitleDetailState {
  schema: "title.state.v1";
  loading: LoadingState;
  failure?: LoadFailurePayload;
  itemID: string;
  detail?: TitleDetailPayload;
  seasons: SeasonSummaryPayload[];
  episodesBySeason: Record<string, EpisodeSummaryPayload[]>;
  isLoadingSeasons: boolean;
  isLoadingEpisodes: boolean;
  /** The title is up but its cast is still arriving; draw the cast skeleton. */
  isLoadingCast?: boolean;
  similar: CatalogCardPayload[];
  isApplyingAction: boolean;
  /** Monotonic revision of confirmed local watched changes; orders action replies. */
  watchedRevision?: number;
  toast?: { kind: string; message: string; detail?: string };
}

// --- Server activity (administrators) --------------------------------------

export interface AdminStreamPayload {
  itemID?: string;
  /** The playing title's poster, resolved to a URL the web view can load. */
  posterURL?: string;
  mediaTitle: string;
  mediaType: string;
  seriesTitle?: string;
  seasonNumber?: number;
  episodeNumber?: number;
  isPaused: boolean;
  detail: string;
}

export interface AdminJobPayload {
  id: string;
  kind: string;
  title: string;
  state: string;
  terminal: boolean;
  /** 0–1 when the job reported a total. */
  progress?: number;
  progressLabel?: string;
}

export interface AdminActivityState {
  schema: "admin.activity.v1";
  available: boolean;
  failure?: LoadFailurePayload;
  streams: AdminStreamPayload[];
  jobs: AdminJobPayload[];
  watchingCount: number;
  /** Whether `admin.activityChanged` announces every change right now. */
  isLive?: boolean;
}

// --- Library management (administrators) -----------------------------------

/** One library operation's state. `phase` is free-form: for a scan `idle`,
 * `starting`, `running`, `failed`; for a refresh `idle`, `starting`, `running`,
 * `canceling`, `succeeded`, `failed`, `canceled`. */
export interface LibraryAdminOperationPayload {
  phase: string;
  /** 0–1 when the refresh job reported progress. */
  progress?: number;
  /** A short result line for a finished refresh. */
  detail?: string;
  /** Whether a finished refresh left some items out. */
  isPartial?: boolean;
  /** Why the last attempt failed. */
  message?: string;
  /** Whether a request is in flight right now. */
  isBusy: boolean;
}

export interface LibraryAdminLibraryPayload {
  libraryID: string;
  scan: LibraryAdminOperationPayload;
  refresh: LibraryAdminOperationPayload;
}

/** `libraryAdmin.state` and the `library.adminChanged` event. */
export interface LibraryAdminSnapshot {
  schema: "library.admin.v1";
  /** Whether this session is acting as administrator right now. */
  available: boolean;
  libraries: LibraryAdminLibraryPayload[];
}

/** `catalog.itemChanged`: one item's `catalog.item.changed` event from Silo. */
export interface CatalogItemChangedPayload {
  schema: "catalog.itemChanged.v1";
  contentID: string;
  /** `metadata_updated`, `added`, `removed` or `files_changed`. */
  change: string;
  /** The library the change names, when it names one. */
  libraryID?: string;
}

/** `catalog.changed`: the server's catalog moved, folded from however many
 * events said so. A screen answers by asking for its page with `refresh: true`,
 * which re-reads the page when it is stale. */
export interface CatalogChangedPayload {
  schema: "catalog.changed.v1";
  /** The libraries that changed; absent when any may have. */
  libraryIDs?: string[];
}

/** `catalog.activity`: the libraries whose changes are still arriving. */
export interface CatalogActivityPayload {
  schema: "catalog.activity.v1";
  /** Empty once events stop. */
  libraryIDs: string[];
}

/** The answer to `libraryAdmin.scan` / `refresh` / `cancel`. */
export interface LibraryAdminResult {
  schema: "library.admin.result.v1";
  /** `scan`, `refresh` or `cancel`. */
  action: string;
  libraryID: string;
  outcome: "accepted" | "alreadyInProgress" | "failed";
  /** What to show the person (accepted wording or the error). */
  message?: string;
  /** The refresh job id when a metadata refresh was accepted. */
  jobID?: string;
}

// --- Settings (account, server and effective settings) ----------------------

export interface PreferenceOptionPayload {
  value: string;
  label: string;
}

export interface PreferenceItemPayload {
  key: string;
  title: string;
  detail: string;
  category: string;
  /** `boolean`, `enum`, `enum_number` (integer-valued enum), `integer` or
   * `language` (a language tag picker). */
  kind: string;
  options: PreferenceOptionPayload[];
  /** The effective value: a boolean, a string (enum) or a number. */
  value?: boolean | string | number | null;
  defaultValue?: boolean | string | number | null;
  isSet: boolean;
  source: string;
  /** The scope a write lands at (`profile`). */
  writeScope: string;
  /** For a `language` setting: how the unset value reads ("Original language", …). */
  unsetLabel?: string;
  /** Numeric bounds for an `integer` setting. */
  minimum?: number;
  maximum?: number;
  /** The declared step for a `number` setting (playback speed: 0.05). */
  step?: number;
  /** The manifest's unit (seconds, kbps, minutes), when declared. */
  unit?: string;
  /** Whether the value may be cleared (nullable schema). */
  nullable?: boolean;
  /** Whether a write is in flight for this key. */
  isWriting: boolean;
  /** Why the last write failed, when it did. */
  writeError?: string;
}

export interface PreferenceGroupPayload {
  id: string;
  title: string;
  items: PreferenceItemPayload[];
}

export interface SettingsAccountPayload {
  id: string;
  username: string;
  email: string;
  /** `admin` or `user`. */
  role: string;
  permissions: string[];
  downloadAllowed: boolean;
  profileName: string;
  profileID: string;
  profileHasPIN: boolean;
  profileIsChild: boolean;
  profilePhotoURL?: string;
}

export interface SettingsProfilePayload {
  id: string;
  name: string;
  hasPIN: boolean;
  isChild: boolean;
  isPrimary: boolean;
  /** `preset:farm-cow` for a preset profile photo, empty when none. */
  avatar: string;
  /** `none`, `preset` or `upload`. */
  avatarSource: string;
  avatarURL?: string;
  restrictions: ProfileRestrictionsPayload;
}

/** A profile's restrictions. Empty, absent and false mean no limit. */
export interface ProfileRestrictionsPayload {
  maxContentRating: string;
  maxAdvisoryAge?: number | null;
  requireAdvisoryAge: boolean;
  requestsAllowed: boolean;
  libraryRestrictionsEnabled: boolean;
  allowedLibraryIDs: string[];
  /** `1080p`, `2160p` or empty. */
  maxPlaybackQuality: string;
  excludedTags: string[];
  maxAdvisoryAgeSupported: boolean;
  requireAdvisoryAgeSupported: boolean;
  requestsAllowedSupported: boolean;
  excludedTagsSupported: boolean;
}

/** The changed members of a restrictions edit. Null removes a limit. */
export type ProfileRestrictionChanges = Partial<
  Omit<ProfileRestrictionsPayload, "maxContentRating" | "maxPlaybackQuality"> & {
    maxContentRating: string | null;
    maxPlaybackQuality: string | null;
  }
>;

/** `profile.restrictions`. The restrictions are absent when the primary
 * profile's PIN is needed first, or the read was refused. */
export interface HouseholdRestrictionsPayload {
  picker: ProfilePickerState;
  profileID: string;
  restrictions?: ProfileRestrictionsPayload;
  libraries: SettingsLibraryPayload[];
}

/** One library the profile may browse, for the library-restrictions picker. */
export interface SettingsLibraryPayload {
  id: string;
  name: string;
  type: string;
}

/** Whether requests (and watchlist auto-request) apply to this viewer. */
export interface SettingsRequestsStatusPayload {
  requestsEnabled: boolean;
  watchlistRequests: boolean;
}

export interface ProfilePhotoPresetPayload {
  id: string;
  label: string;
  url: string;
}

export interface ProfilePhotoCategoryPayload {
  id: string;
  label: string;
  presets: ProfilePhotoPresetPayload[];
}

export interface SettingsServerPayload {
  /** Omitted for the branding-only view on non-primary profiles. */
  baseURL?: string;
  /** The server's own name from its public branding. */
  name?: string;
  /** The origin/address the server is reached at. */
  address?: string;
  loginSubtitle?: string;
  serverID?: string;
  version?: string;
  apiMajor?: number;
  openAPIURL?: string;
  apiDocsURL?: string;
  manifestRevision?: number;
  definitionCount?: number;
  contractDigest?: string;
}

export interface PreferencesState {
  schema: "settings.state.v1";
  loading: LoadingState;
  failure?: LoadFailurePayload;
  accountName: string;
  accountEmail: string;
  role: string;
  account?: SettingsAccountPayload;
  server?: SettingsServerPayload;
  /** The acting profile's editable record. */
  profile?: SettingsProfilePayload;
  profilePhotoCategories: ProfilePhotoCategoryPayload[];
  profilePhotoUploadEnabled: boolean;
  farmProfilePhotosSupported: boolean;
  isUpdatingProfile: boolean;
  profileError?: string;
  /** The fields `profileError` belongs to; empty for the whole card. */
  profileErrorFields?: InputFieldName[];
  groups: PreferenceGroupPayload[];
  /** The libraries the profile may browse, for library restrictions. */
  libraries?: SettingsLibraryPayload[];
  /** Whether requests (and watchlist auto-request) apply to this viewer. */
  requestsStatus?: SettingsRequestsStatusPayload;
  /** The server's theme-audio capability for the acting profile, when it answered. */
  themeSongsCapability?: ThemeSongsCapabilityPayload;
  isSyncing: boolean;
  syncError?: string;
  loadedAt?: string;
}

/** The server's theme-audio capability (`getThemeSongsCapability`). */
export interface ThemeSongsCapabilityPayload {
  state: "available" | "disabled" | "not_configured" | "unsupported" | string;
  allowed: boolean;
  delivery: "local_direct_play" | "routed" | string;
  transcode: boolean;
  clusterRouting: boolean;
  grantLifetimeSeconds: number;
  revision: string;
}

// --- Account settings material (password, sessions, identities, devices) ---

export interface AccountPasswordCapabilityPayload {
  state: string;
  allowed: boolean;
  requiresCurrentPassword: boolean;
  minimumPasswordLength: number;
  maximumPasswordBytes: number;
  signOutOtherSessions: boolean;
  addPassword: boolean;
  revision: string;
}

export interface PasswordPolicyPayload {
  minimumLength: number;
  maximumBytes: number;
  requireUppercase: boolean;
  requireSpecial: boolean;
}

export interface AccountPasswordStatePayload {
  capability: AccountPasswordCapabilityPayload;
  policy?: PasswordPolicyPayload;
}

export interface LoginSessionPayload {
  id: string;
  deviceName: string;
  devicePlatform?: string;
  ipAddress: string;
  createdAt: string;
  expiresAt: string;
  lastSeenAt?: string | null;
  current: boolean;
}

export interface LoginSessionCapabilitiesPayload {
  state: string;
  available: boolean;
  lastSeen: boolean;
  revokeOtherSessions: boolean;
  revision: string;
}

export interface LoginSessionsStatePayload {
  capabilities?: LoginSessionCapabilitiesPayload;
  sessions: LoginSessionPayload[];
  currentSession?: LoginSessionPayload | null;
  hasMore: boolean;
  nextCursor?: string | null;
}

export interface AccountIdentityPayload {
  id: string;
  providerID: string;
  providerName: string;
  username: string;
  email: string;
  displayName: string;
  linkedAt: string;
  lastSignInAt?: string | null;
}

export interface AccountIdentitiesStatePayload {
  items: AccountIdentityPayload[];
  canUnlink: boolean;
  canLink: boolean;
}

export interface SettingsDevicePayload {
  deviceID: string;
  deviceName: string;
  devicePlatform: string;
  customName?: string | null;
  profileID: string;
  profileName: string;
  isCurrentDevice: boolean;
  changedCount: number;
  lastSeenAt: string;
}

export interface AppKeyPayload {
  id: string;
  kind: string;
  name: string;
  platform: string;
  status: string;
  enrolledAt: string;
  lastUsedAt?: string | null;
}

export interface AppKeysStatePayload {
  canList: boolean;
  canManage: boolean;
  keys: AppKeyPayload[];
}

export interface AccountSecurityState {
  password?: AccountPasswordStatePayload;
  sessions?: LoginSessionsStatePayload;
  identities?: AccountIdentitiesStatePayload;
  devices: SettingsDevicePayload[];
  appKeys?: AppKeysStatePayload | null;
  failures: Record<string, string>;
}

// --- Person ----------------------------------------------------------------

export interface PersonPayload {
  id: string;
  name: string;
  biography: string;
  birthDate: string;
  birthplace: string;
  deathDate: string;
  photoURL?: string;
  lifeLine: string;
  homepage: string;
  imdbID: string;
  tmdbID: string;
  tvdbID: string;
}

export interface PersonState {
  schema: "person.state.v1";
  loading: LoadingState;
  failure?: LoadFailurePayload;
  personID: string;
  knownName: string;
  person?: PersonPayload;
  credits: CatalogCardPayload[];
}

// --- Search ----------------------------------------------------------------

export type SearchScope =
  "audiobook" | "all" | "video_with_episodes" | "video" | "movie" | "series" | "episode";

export interface SearchScopePayload {
  id: SearchScope;
  title: string;
}

export interface SearchPersonPayload {
  id: string;
  name: string;
  photoURL?: string;
}

export interface SearchFacetValuePayload {
  value: string;
  count: number;
}

export interface SearchFacets {
  schema: "search.facets.v1";
  values: SearchFacetValuePayload[];
}

export interface SearchSuggestions {
  schema: "search.suggestions.v1";
  scopes: SearchScopePayload[];
  scopesAvailable: boolean;
  topResults: CatalogCardPayload[];
  people: SearchPersonPayload[];
}

export interface SearchLetters {
  schema: "search.letters.v1";
  available: boolean;
}

export interface SearchState {
  schema: "search.state.v1";
  query: string;
  scope: string;
  loading: LoadingState;
  failure?: LoadFailurePayload;
  items: CatalogCardPayload[];
  people: SearchPersonPayload[];
  total?: number;
  totalExact: boolean;
  hasMore: boolean;
  isLoadingMore: boolean;
  /** True when the server ranked this search with the semantic/hybrid system. */
  semanticUsed: boolean;
  /** `keyword`, `semantic` or `hybrid` after any fallback. */
  searchMode?: string;
  /** The search backend that answered (`postgres` or `meilisearch`). */
  searchProvider?: string;
  /** The genre facet filter applied, if any. */
  genreFilter?: string;
  /** The initial the titles are narrowed to (`#` or A to Z), if any. */
  letterFilter?: string;
  /** Whether the server advertises facet value search. */
  offersFacets: boolean;
}

// --- Metadata curation (title editor) --------------------------------------

export interface MetadataCapabilities {
  schema: "metadata.capabilities.v1";
  canCurate: boolean;
  offersReset: boolean;
  offersMatchHints: boolean;
}

/** One item's per-item metadata refresh state (`metadata.itemRefresh` and the
 * `metadata.itemRefreshChanged` event). Mirrors `WebItemMetadataRefreshState`
 * in Swift. `phase` is `idle`, `starting`, `running`, `succeeded`, `failed`
 * or `canceled`. */
export interface ItemMetadataRefreshStatePayload {
  phase: string;
  /** 0–1 when the refresh job reported progress. */
  progress?: number;
  /** A short result line for a finished refresh. */
  detail?: string;
  /** Why the last attempt failed. */
  message?: string;
  /** Whether a request or job is in flight right now. */
  isBusy: boolean;
  /** What the refresh was asked to do. */
  mode?: "quick" | "complete" | "reset";
}

/** The answer to `metadata.itemRefresh` and the `metadata.itemRefreshChanged`
 * event. Mirrors `WebItemMetadataRefreshPayload` in Swift. */
export interface ItemMetadataRefreshPayload {
  schema: "metadata.itemRefreshChanged.v1";
  itemID: string;
  /** The command's submission outcome; absent on a state event. */
  outcome?: "accepted" | "alreadyInProgress" | "failed";
  /** The refresh job id when the request was accepted. */
  jobID?: string;
  state: ItemMetadataRefreshStatePayload;
}

// --- Downloads -------------------------------------------------------------

/**
 * Why a download cannot be offered, decided natively by `DownloadPolicy`:
 * - `unknown`: the capability or the item's facts are not established yet.
 * - `error`: the capability could not be read (see `failure`).
 * - `unsupported`: this server does not serve the downloads API.
 * - `serverDisabled`: downloads are switched off on the Silo server.
 * - `accountNotAllowed`: the server refuses this account or profile.
 * - `operationUnavailable`: the server lacks an operation the download needs.
 * - `mediaNotSupported`: this kind of item cannot be downloaded.
 * - `noFile`: the item has no media file this profile can open.
 */
export type DownloadRefusal =
  | "unknown"
  | "error"
  | "unsupported"
  | "serverDisabled"
  | "accountNotAllowed"
  | "operationUnavailable"
  | "mediaNotSupported"
  | "noFile"
  | "qualityUnavailable";

/** A quality preset with the server's label facts; `original` has no numbers. */
export interface DownloadQuality {
  preset: string;
  bitrateKbps?: number;
  maxHeight?: number;
}

/** Why a server quality preset cannot be requested for this target. */
export type DownloadQualityUnavailableReason =
  "playbackCeiling" | "sourceResolution" | "batchQuality";

/** One quality preset in server order with its availability for this target. */
export interface DownloadQualityChoice extends DownloadQuality {
  available: boolean;
  reason?: DownloadQualityUnavailableReason;
}

/**
 * The answer to `downloads.capability` and the `downloads.capabilityChanged`
 * payload, mirroring `WebDownloadsCapabilityState` in
 * Astrid/Web/WebDownloadsPayloads.swift. `disabled` is the server's refusal;
 * `unavailable` means there is no usable answer.
 */
export interface DownloadsCapabilityState {
  schema: "downloads.capability.v2";
  availability: "available" | "disabled" | "unavailable";
  reason?: DownloadRefusal;
  /** The presets the profile may request, in server order; empty unless available. */
  qualities: DownloadQuality[];
  /** A single title can be created and its bytes fetched. */
  canDownload: boolean;
  /** Seasons and whole series can be downloaded. */
  canDownloadSeasons: boolean;
  canMonitorSeries: boolean;
  failure?: LoadFailurePayload;
}

/** `downloads.eligibility`: names a loaded title, or one episode or season of it. */
export interface DownloadEligibilityRequest {
  itemID: string;
  episodeID?: string;
  seasonNumber?: number;
}

/**
 * Whether the named item can be offered for download, mirroring
 * `WebDownloadEligibility`. An offer, not a permission: Silo authorises the
 * request itself. Ask again after `downloads.capabilityChanged`.
 */
export interface DownloadEligibility extends DownloadEligibilityRequest {
  schema: "downloads.eligibility.v1";
  eligible: boolean;
  reason?: DownloadRefusal;
  qualities: DownloadQuality[];
  /** Every server preset in order, including disabled ones and why. */
  qualityChoices: DownloadQualityChoice[];
  /** The profile's playback quality ceiling for these choices, when known. */
  playbackCeiling?: number;
  /** The title's highest readable source height, when known. */
  maxSourceHeight?: number;
  /** The request may name a specific version of the item. */
  acceptsVersion: boolean;
  /** The profile may create single-title downloads. */
  canDownload: boolean;
  /** The profile may create season and series batches. */
  canDownloadSeasons: boolean;
  /** The profile may keep series episodes downloaded with a monitor. */
  canMonitorSeries: boolean;
  /** Subscription modes the server accepts. */
  monitoringModes: string[];
  /** Quality presets the profile may request, in server order. */
  availableQualities: DownloadQuality[];
}

/** `downloads.create`: the loaded title model supplies the item's facts. */
export interface DownloadCreateRequest {
  itemID: string;
  quality: string;
  episodeID?: string;
  seasonNumber?: number;
}

export interface DownloadCreateResult {
  created: number;
  skipped: number;
  queued?: boolean;
}

export interface DownloadDeleteRequest {
  downloadID: string;
}

export type DownloadPlaybackSource = "local" | "server";

export interface DownloadPlayRequest {
  downloadID: string;
  /** Explicit playback source. Omitted keeps the local-first default; native
   * Swift resolves which source actually plays. */
  source?: DownloadPlaybackSource;
}

/** Progress of an explicit quality replacement on one local download. */
export interface DownloadReplacement {
  quality: string;
  state: "preparing" | "downloading" | "failed" | "cancelled";
  bytesDownloaded: number;
  totalBytes: number;
  progress?: number;
  preparationState?: string;
  preparationQueuePosition?: number;
  preparationProgress?: number;
  preparationRemainingSeconds?: number;
  errorMessage?: string;
}

/** One local download row on the library page. */
export interface DownloadRecord {
  episodeGroupLabel?: string;
  downloadID: string;
  contentID: string;
  episodeID?: string;
  batchID?: string;
  title: string;
  subtitle?: string;
  kind: string;
  seriesID?: string;
  seasonNumber?: number;
  episodeNumber?: number;
  quality: string;
  effectiveQuality: string;
  deliveryFormat: string;
  serverStatus: string;
  phase:
    | "waiting"
    | "preparing"
    | "downloading"
    | "paused"
    | "ready"
    | "revoked"
    | "failed"
    | "orphaned"
    | "missing";
  fileSize: number;
  bytesDownloaded: number;
  durationSeconds?: number;
  createdAt: string;
  updatedAt: string;
  completedAt?: string;
  errorMessage?: string;
  isPlayable: boolean;
  pendingDelete: boolean;
  /** An automatic retry is waiting to run after a network or server issue. */
  retrying: boolean;
  /** Smoothed transfer rate while downloading, in bytes per second. */
  bytesPerSecond?: number;
  /** Estimated seconds until the remaining bytes are complete, when known. */
  estimatedSecondsRemaining?: number;
  preparationState?: "queued" | "running" | "retrying" | "paused" | string;
  preparationQueuePosition?: number;
  preparationProgress?: number;
  preparationRemainingSeconds?: number;
  /** One-based position among waiting rows, when this row is queued. */
  queuePosition?: number;
  /** Active or failed/cancelled explicit quality replacement, when present. */
  replacement?: DownloadReplacement;
}

/** One mirrored series monitor. */
export interface DownloadSubscriptionPayload {
  subscriptionID: string;
  seriesID: string;
  seriesTitle?: string;
  mode: string;
  seasonNumbers: number[];
  targetSeason?: number;
  deleteWatched: boolean;
  maxStorageBytes: number;
  quality: string;
  active: boolean;
}

export interface PendingDownloadRegistration {
  id: string;
  title: string;
  message: string;
}

/** `downloads.library` and `downloads.libraryChanged`. */
export interface DownloadsLibraryState {
  schema: "downloads.library.v1";
  entries: DownloadRecord[];
  pendingRegistrations?: PendingDownloadRegistration[];
  subscriptions: DownloadSubscriptionPayload[];
  totalBytes: number;
  profileBytes: number;
  /** Free space on the download volume, when the filesystem reports it. */
  availableDiskBytes?: number;
  /** Folder that currently holds the managed downloads. */
  downloadDirectory?: string;
  /** Whether the chosen folder is the built-in Application Support default. */
  downloadDirectoryIsDefault?: boolean;
  /** Whether the chosen folder is currently reachable and writable. */
  storageAvailable?: boolean;
  /** Explanation when the chosen folder is unavailable. */
  storageIssue?: string;
  /** Progress of an in-flight folder migration, when present. */
  migration?: DownloadDirectoryMigration;
  pendingProgressCount: number;
  isSyncing: boolean;
  error?: string;
  /** Transfers wait because the network is a hotspot or in Low Data Mode. */
  isHeldForNetwork?: boolean;
}

export interface DownloadSubscriptionCreateRequest {
  seriesID: string;
  mode: string;
  seasonNumbers?: number[];
  deleteWatched: boolean;
  maxStorageBytes: number;
  quality?: string;
}

export interface DownloadSubscriptionUpdateRequest {
  subscriptionID: string;
  mode?: string;
  seasonNumbers?: number[];
  deleteWatched?: boolean;
  maxStorageBytes?: number;
  quality?: string;
  active?: boolean;
}

export interface DownloadSubscriptionDeleteRequest {
  subscriptionID: string;
}

/** `downloads.library` can skip the network refresh for local-only reads. */
export interface DownloadLibraryRequest {
  refresh?: boolean;
}

export interface DownloadDirectoryMigration {
  state: "running" | "failed" | "completed" | string;
  progress: number;
  copiedBytes: number;
  totalBytes: number;
  error?: string;
}

export interface DownloadDirectoryChoice {
  cancelled: boolean;
  path?: string;
  existingDownloadCount: number;
  existingBytes: number;
  isDefault?: boolean;
}

export interface DownloadSetDirectoryRequest {
  migrate: boolean;
}

/** `downloads.qualityOptions`: authoritative choices for changing quality. */
export interface DownloadQualityOptionsPayload {
  schema: "downloads.qualityOptions.v1";
  downloadID: string;
  currentQuality: DownloadQuality;
  currentEffectiveQuality?: string;
  runtimeSeconds?: number;
  qualityChoices: DownloadQualityChoice[];
  playbackCeiling?: number;
  maxSourceHeight?: number;
  canChange: boolean;
}

/** `downloads.qualityOutcome`: emitted when a quality replacement ends. */
export interface DownloadQualityOutcomePayload {
  schema: "downloads.qualityOutcome.v1";
  downloadID: string;
  title: string;
  outcome: "completed" | "failed" | "cancelled";
  quality: string;
  qualityBitrateKbps?: number;
  qualityMaxHeight?: number;
  errorMessage?: string;
}

/** `downloads.artwork`: cached local artwork as a data URL. */
export interface DownloadArtworkPayload {
  schema: "downloads.artwork.v1";
  mimeType: string;
  dataURL: string;
}

export interface MetadataDraftPayload {
  title: string;
  sortTitle: string;
  originalTitle: string;
  overview: string;
  tagline: string;
  year: string;
  releaseDate: string;
  firstAirDate: string;
  lastAirDate: string;
  airDate: string;
  airTime: string;
  airTimezone: string;
  runtime: string;
  contentRating: string;
  genres: string;
  studios: string;
  networks: string;
  countries: string;
  ratingImdb: string;
  ratingTmdb: string;
  ratingRTCritic: string;
  ratingRTAudience: string;
  imdbID: string;
  tmdbID: string;
  tvdbID: string;
  seasonNumber: string;
  episodeNumber: string;
}

export interface MetadataItemPayload {
  id: string;
  kind: string;
  title: string;
  year?: number;
  /** The locks that keep fields through a refresh, as Silo numbers them. */
  lockedFields: number[];
  seriesID?: string;
  seriesTitle: string;
  posterURL?: string;
  /** The item's folders on disk (`folder_paths`), present when the server
   * grants the caller file-path visibility. */
  folderPaths?: string[];
  /** The draft fields Silo stores for this kind of title. */
  fields: (keyof MetadataDraftPayload)[];
  /** The lock that covers each lockable field. Fields can share one. */
  fieldLocks: Partial<Record<keyof MetadataDraftPayload, number>>;
}

export interface MatchHintPayload {
  title: string;
  year: number;
  providerIDs: Record<string, string>;
}

export interface MatchCandidatePayload {
  id: string;
  title: string;
  year: number;
  contentType: string;
  matchedTitle?: string;
  originalTitle?: string;
  overview?: string;
  imageURL?: string;
  providerIDs: Record<string, string>;
  sources: string[];
  matchScore?: number;
  matchReasons: string[];
  agreementHints: string[];
}

export interface MatchResultsPayload {
  candidates: MatchCandidatePayload[];
  truncated: boolean;
}

export type MetadataMatchPhase = "idle" | "loadingHints" | "searching" | "applying";

export interface ItemImagePayload {
  providerID: string;
  url: string;
  originalURL: string;
  type: string;
  language: string;
  width: number;
  height: number;
  rating: number;
}

export interface CurrentImagesPayload {
  posterURL?: string;
  backdropURL?: string;
  logoURL?: string;
  stillURL?: string;
}

export interface ImageProviderCountPayload {
  id: string;
  count: number;
}

export interface MetadataImagesPayload {
  loading: LoadingState;
  /** `poster`, `backdrop`, `logo` or `still` — the slots the item's kind offers. */
  slots: string[];
  slot: string;
  choices: ItemImagePayload[];
  providers: ImageProviderCountPayload[];
  providerFilter?: string;
  textlessOnly: boolean;
  current: CurrentImagesPayload;
  appliedURL?: string;
  selectedURL?: string;
  providerErrors: Record<string, string>;
  isApplying: boolean;
  error?: string;
}

export interface MetadataEditState {
  schema: "metadata.edit.v1";
  itemID: string;
  loading: LoadingState;
  failure?: LoadFailurePayload;
  canCurate?: boolean;
  offersReset: boolean;
  offersMatchHints: boolean;
  item?: MetadataItemPayload;
  draft?: MetadataDraftPayload;
  hasChanges: boolean;
  isSaving: boolean;
  matchPhase: MetadataMatchPhase;
  matchHint?: MatchHintPayload;
  matchQuery: string;
  matchYear: string;
  matchImdbID: string;
  matchTmdbID: string;
  matchTvdbID: string;
  matchProviderIDs: Record<string, string>;
  matchResults?: MatchResultsPayload;
  images: MetadataImagesPayload;
  errorMessage?: string;
  notice?: string;
  appliedContentID?: string;
}

// --- Playback lifecycle events ---------------------------------------------

export interface ResumePromptPayload {
  schema: "playback.resume.v1";
  itemID: string;
  title: string;
  positionSeconds: number;
}

export interface PlaybackFailurePayload {
  schema: "playback.failure.v1";
  message: string;
  /** What could not be played, when known. */
  title?: string;
}

/** `playback.stopped`: the stopped session's final sample has been written.
 * Mirrors `WebPlaybackStoppedPayload` in Swift. */
export interface PlaybackStoppedPayload {
  schema: "playback.stopped.v1";
  /** The item that was playing, when one is known. */
  itemID?: string;
  /** The episode's series, when one is known. */
  seriesID?: string;
}

/** `playback.progressChanged`: another playback's stop wrote watch state on
 * the server (`user_state.changed`, `playback_stopped: true`).
 * Mirrors `WebPlaybackProgressChangedPayload` in Swift. */
export interface PlaybackProgressChangedPayload {
  schema: "playback.progressChanged.v1";
  /** The movie or episode that was playing, when the event names one. */
  itemID?: string;
  /** The episode's series, when the event names one. */
  seriesID?: string;
  playbackStopped: boolean;
}

export interface NavigationPayload {
  schema: "navigation.v1";
  itemID: string;
}

/** The commands the native macOS menu bar can send to the hosted interface. */
export type AppCommandName =
  "settings" | "switchProfile" | "signOut" | "search" | "favorites" | "downloads" | "back";

/** A native menu command, mirrored as `WebAppCommandPayload` in Swift. */
export interface AppCommandPayload {
  schema: "app.command.v1";
  command: AppCommandName;
}

/** A title's catalog facts changed (a match applied or metadata saved):
 * `itemID` is the item before the change; `contentID` is the item's current
 * identity when it moved (a match can re-anchor an item to a new ID). Mirrors
 * `WebTitleChangedPayload` in Swift. */
export interface TitleChangedPayload {
  schema: "catalog.titleChanged.v1";
  itemID: string;
  contentID?: string;
}

/** One item's artwork changed through the metadata editor's Images tab.
 * Mirrors `WebArtworkChangedPayload` in Swift. */
export interface ArtworkChangedPayload {
  schema: "catalog.artworkChanged.v1";
  /** The item whose artwork changed. */
  itemID: string;
  /** The item's fresh poster URL (a season's poster; an episode's still),
   * already carrying the item's revision token. */
  posterURL?: string;
  /** The item's fresh backdrop URL, already carrying the revision token. */
  backdropURL?: string;
  /** The item's fresh still URL (episodes), already carrying the revision
   * token. */
  stillURL?: string;
  /** The item's monotonic artwork revision. */
  revision: number;
  /** The slot that changed: `poster`, `backdrop`, `logo` or `still`. */
  slot: string;
}

// ---------------------------------------------------------------------------
// Collections (mirrors Astrid/Web/WebCollectionPayloads.swift and
// WebCollectionEditorPayloads.swift)
// ---------------------------------------------------------------------------

/** `collections.capabilities`: what the server's collections feature offers. */
export interface CollectionCapabilitiesPayload {
  available: boolean;
  state: string;
  canCreate: boolean;
  loginSharing: boolean;
  imports: boolean;
  importSources: string[];
  artwork: boolean;
  itemReorder: boolean;
  displayFilterFields: string[];
  displayFilterPresets: { watched: string[]; media: string[] };
  collectionDefaultSort: boolean;
  collectionSortPreferences: boolean;
  sortPreferenceKinds: string[];
  mdblistSearch: boolean;
  mdblistAccountLists: boolean;
  mdblistAccountListsConnectable: boolean;
  syncScheduleEditable: boolean;
  containsItem: boolean;
  previewPosters: boolean;
  posterCollages: boolean;
  scheduleTimeZone?: string;
  revision: string;
}

/** One collection record (personal or shared). */
export interface CollectionPayload {
  id: string;
  profileID: string;
  creatorProfileID: string;
  name: string;
  description: string;
  /** `manual`, `smart`, or an import source (`mdblist`, `tmdb`, `tmdb_list`). */
  collectionType: string;
  isShared: boolean;
  /** Whether the acting profile created and may change it. */
  isOwned: boolean;
  itemCount: number;
  includeInServerCollections: boolean;
  posterURL?: string;
  posterIsCollage: boolean;
  sortOrder: number;
  sourceURL: string;
  syncSchedule: string;
  syncCadence: string;
  nextSyncAt?: string;
  lastSyncAt?: string;
  lastSyncStatus: string;
  lastSyncMessage: string;
  createdAt: string;
  updatedAt: string;
  /** Stored smart query (`query_definition`), when the collection is smart. */
  queryDefinition?: unknown;
  /** Stored display filter (`display_query_definition`), when any. */
  displayQueryDefinition?: unknown;
  /** Stored default sort (`sort_config`), when any. */
  sortConfig?: unknown;
  /** The creator's name for a shared collection, resolved natively. */
  creatorName?: string;
  contains?: boolean;
}

/** A server (library) collection card. */
export interface ServerCollectionPayload {
  id: string;
  title: string;
  posterURL?: string;
  posterIsCollage: boolean;
  itemCount: number;
  libraryID?: string;
  backdropURL?: string;
}

export interface ServerCollectionLibraryPayload {
  libraryID: string;
  libraryName: string;
  totalCount: number;
  collections: ServerCollectionPayload[];
}

export interface SharedCollectionGroupPayload {
  creatorProfileID: string;
  creatorName?: string;
  collections: CollectionPayload[];
}

/** `collections.list`: the Collections page's payload. */
export interface CollectionsState {
  schema: "collections.state.v1";
  loading: LoadingState;
  failure?: LoadFailurePayload;
  capabilities?: CollectionCapabilitiesPayload;
  own: CollectionPayload[];
  shared: SharedCollectionGroupPayload[];
  serverLibraries: ServerCollectionLibraryPayload[];
}

/** One collection title row in the editor grid. */
export interface CollectionItemPayload {
  itemID: string;
  title: string;
  kind: string;
  /** An episode's show, when known, and its line under the show's name. */
  seriesTitle?: string;
  seriesID?: string;
  episodeLine?: string;
  /** `episodeLine` with a short code, for the tile. */
  compactEpisodeLine?: string;
  year?: number;
  posterURL?: string;
  posterIsEpisodeStill?: boolean;
  positionSeconds?: number;
  isInProgress?: boolean;
  overview: string;
  isSeries: boolean;
  isDirectlyPlayable: boolean;
  /** The profile's flags for the title (favourites / watchlist / watched). */
  userState?: CardUserStatePayload;
  canRemove: boolean;
}

export interface CollectionPreviewPayload {
  items: CollectionPreviewItemPayload[];
  total: number;
}

export interface CollectionPreviewItemPayload {
  itemID: string;
  title: string;
  kind: string;
  posterURL?: string;
}

export interface CollectionSearchResultPayload {
  itemID: string;
  title: string;
  kind: string;
  subtitle?: string;
  posterURL?: string;
  posterIsEpisodeStill?: boolean;
  positionSeconds?: number;
  isInProgress?: boolean;
  userState?: CardUserStatePayload;
  isSeries: boolean;
}

/** A smart-rule value: the form edits text, the native side coerces by kind. */
export interface SmartRulePayload {
  field: string;
  op: string;
  value: string;
  valueMax?: string;
  isBoolean?: boolean;
}

export interface SmartRuleGroupPayload {
  match: "all" | "any" | string;
  rules: SmartRulePayload[];
}

export interface SmartQueryPayload {
  match: "all" | "any" | string;
  groups: SmartRuleGroupPayload[];
  libraryIDs: string[];
  mediaScope: string;
  sortField?: string;
  sortOrder?: string;
  limit?: number;
}

export interface CollectionDisplayFilterPayload {
  watched: string;
  media: string;
}

/** The editor's unsaved draft, sent to `collections.draft` / `update`. */
export interface CollectionDraftPayload {
  name: string;
  description: string;
  isShared: boolean;
  includeInServerCollections: boolean;
  smartQuery: SmartQueryPayload;
  displayFilter: CollectionDisplayFilterPayload;
  sortField: string;
  sortOrder: string;
  syncSchedule: string;
  maxItems: number;
  sourceURL: string;
  collectionType: string;
}

/** `collections.detail`: the collection editor/detail page's payload. */
export interface CollectionDetailState {
  schema: "collection.detail.v1";
  loading: LoadingState;
  failure?: LoadFailurePayload;
  source: string;
  collectionID: string;
  collection?: CollectionPayload;
  serverCollection?: ServerCollectionPayload;
  /** Whether the acting profile may change this collection. */
  canEdit: boolean;
  capabilities?: CollectionCapabilitiesPayload;
  items: CollectionItemPayload[];
  itemsLoading: boolean;
  itemsError?: string;
  total: number;
  totalExact: boolean;
  hasMoreItems: boolean;
  isLoadingMoreItems: boolean;
  busyItemIDs: string[];
  itemsOrder: string[];
  isSaving: boolean;
  errorMessage?: string;
  notice?: string;
  /** The notice confirms work that left something out. */
  noticeIsWarning?: boolean;
  hasConflict: boolean;
  preview?: CollectionPreviewPayload;
  previewLoading: boolean;
  previewError?: string;
  searchQuery: string;
  searchResults: CollectionSearchResultPayload[];
  searchLoading: boolean;
}

export interface CollectionTemplatePayload {
  id: string;
  title: string;
  description: string;
  source: string;
  mediaKind: string;
  category: string;
  posterPath?: string;
  defaultLimit?: number;
  defaultSyncSchedule?: string;
  mdblistURL?: string;
  tmdbListURL?: string;
  tmdbPreset?: string;
  tmdbMediaType?: string;
  tmdbTimeWindow?: string;
}

export interface MDBListAccountListPayload {
  name: string;
  url: string;
  mediaTypes: string[];
  itemCount: number;
  isPrivate: boolean;
  isDynamic: boolean;
  isOwned: boolean;
}

export interface MDBListListPayload {
  id: string;
  name: string;
  userName: string;
  description: string;
  mediaType: string;
  itemCount: number;
  likes: number;
  url: string;
}

/** `collections.discovery`: the Synced list step's picks. */
export interface CollectionDiscoveryState {
  schema: "collections.discovery.v1";
  loading: boolean;
  errorMessage?: string;
  templates: CollectionTemplatePayload[];
  accountLists: MDBListAccountListPayload[];
  accountListsConfigured: boolean;
  topLists: MDBListListPayload[];
  topListsConfigured: boolean;
  searchResults: MDBListListPayload[];
  searchConfigured: boolean;
  isSearching: boolean;
}

/** `collections.titleCollections`: the title page's "Also in" row. */
export interface TitleCollectionsState {
  schema: "collections.title.v1";
  itemID: string;
  loading: LoadingState;
  errorMessage?: string;
  collections: ServerCollectionPayload[];
  previewItems: CatalogCardPayload[];
}

/** `collections.schema`: the smart-rule vocabulary the editor form draws. */
export interface CollectionSchemaPayload {
  schema: "collections.schema.v1";
  fields: CollectionRuleFieldPayload[];
  operatorLabels: Record<string, string>;
  sorts: CollectionSortOptionPayload[];
  displayFilterPresets: { watched: string[]; media: string[] };
  importSources: string[];
  syncSchedules: string[];
}

export interface CollectionRuleFieldPayload {
  id: string;
  label: string;
  ops: string[];
  /** `text`, `number`, `year`, `date`, `boolean`, `choice` or `mediaType`. */
  valueKind: string;
  isPersonalized: boolean;
  isExtended: boolean;
}

export interface CollectionSortOptionPayload {
  field: string;
  label: string;
  defaultOrder: string;
}

export interface CalendarEvent {
  content_id: string;
  series_id?: string;
  type: string;
  title: string;
  episode_title?: string;
  season_number?: number;
  episode_number?: number;
  poster_url?: string;
  watched: boolean;
  badges: string[];
  air_at?: string;
  air_time?: string;
  air_timezone?: string;
}

export interface CalendarMonth {
  events: { date: string; items: CalendarEvent[] }[];
}

// ---------------------------------------------------------------------------
// Silo Wrapped (mirrors Astrid/Features/Wrapped). A highlight the profile's
// viewing did not earn is absent, which is not the same as zero.
// ---------------------------------------------------------------------------

export interface WrappedState {
  available: boolean;
  /** The recap to open first. */
  year?: number;
  /** The seasonal present is available and has not been dismissed. */
  showPresent: boolean;
  /** The recap the viewer may be invited to now. */
  invitationYear?: number;
}

export interface WrappedInvitationAnswer {
  prompt: boolean;
}

export interface WrappedTitle {
  title: string;
  /** `movie` or `series`. */
  kind: string;
  year?: number;
  posterUrl?: string;
  watchSeconds?: number;
  episodes?: number;
  watches?: number;
  /** Local date, `YYYY-MM-DD`. */
  day?: string;
  /** 1 for January through 12 for December. */
  month?: number;
}

export interface WrappedReport {
  year: number;
  watchSeconds: number;
  estimated: boolean;
  activeDays: number;
  busiestDay?: string;
  busiestDaySeconds: number;
  /** Watch seconds from January through December. */
  months: number[];
  movies: number;
  episodes: number;
  /** The earliest stream across all years. */
  firstWatchedAt?: string;
  imports: { source: string; completedAt: string }[];
  firstTitle?: WrappedTitle;
  latestTitle?: WrappedTitle;
  topMovies?: WrappedTitle[];
  topSeries?: WrappedTitle[];
  monthlyWinners?: WrappedTitle[];
  episodeRun?: WrappedTitle;
  rewatch?: WrappedTitle;
  originTitle?: WrappedTitle;
  actor?: string;
  actorTitles?: number;
  actorPhotoUrl?: string;
  actorWorks?: WrappedTitle[];
  genre?: string;
  genreTitle?: WrappedTitle;
  decade?: number;
  decadeTitle?: WrappedTitle;
  longestStreak?: number;
  streakStart?: string;
  streakTitle?: WrappedTitle;
  premiereEpisodes?: number;
  premiereTitle?: WrappedTitle;
  seasonNumber?: number;
  seasonDays?: number;
  seasonTitle?: WrappedTitle;
  episodeGroupLabel?: string;
  series?: number;
  seriesSampled?: number;
  /** 1 for Monday through 7 for Sunday. */
  weekday?: number;
  weekdaySeconds?: number;
  usualHour?: number;
}

export interface WrappedReportState {
  report: WrappedReport;
  hasEarlierYear: boolean;
  hasLaterYear: boolean;
}

// ---------------------------------------------------------------------------
// Live TV (mirrors Astrid/Web/WebLiveTVPayloads.swift). Instants are epoch
// milliseconds on the server's clock.
// ---------------------------------------------------------------------------

export interface LiveTVState {
  availability:
    | "available"
    | "disabled"
    | "notConfigured"
    | "notAllowed"
    | "unsupported"
    | "error"
    | "unknown";
  /** Tuner and playlist channels play too, not only scheduled ones. */
  playsLiveSources: boolean;
  hasHomeRows: boolean;
  failure?: LoadFailurePayload;
}

export interface LiveTVChannel {
  id: string;
  /** What the viewer reads. Two channels can share one: key by `id`. */
  number?: string;
  name: string;
  isLive: boolean;
  group?: string;
  color?: string;
  logoURL?: string;
  logoTone?: string;
  isFavorite: boolean;
  isPlayable: boolean;
  /** The programme a search found this channel by, and when it starts if it is to come. */
  matchTitle?: string;
  matchStartMs?: number;
}

export interface LiveTVProgram {
  id: string;
  title: string;
  /** The episode for a series, else genres and rating. */
  detail?: string;
  startMs: number;
  endMs: number;
  kind?: string;
  isNew: boolean;
  isLiveBroadcast: boolean;
  rating?: string;
  imageURL?: string;
  mediaItemID?: string;
  /** No guide says what is on: the title is the channel's own name. */
  isUnlisted: boolean;
}

export interface LiveTVItem {
  channel: LiveTVChannel;
  now?: LiveTVProgram;
  next?: LiveTVProgram;
}

/** Where a page stands in its list. Pages join only under one revision. */
export interface LiveTVPage {
  offset: number;
  total: number;
  hasMore: boolean;
  revision: string;
  /** The search ran before the server had read what is on: worth asking again. */
  isPartial: boolean;
  /** Server time minus this Mac's. */
  clockOffsetMs: number;
  timeZone: string;
}

export interface LiveTVOnNow {
  items: LiveTVItem[];
  page: LiveTVPage;
}

export interface LiveTVGuideCell {
  kind: "program" | "block" | "unavailable";
  startMs: number;
  endMs: number;
  program?: LiveTVProgram;
  /** How many short programmes a block stands for. */
  count?: number;
}

export interface LiveTVGuideRow {
  channel: LiveTVChannel;
  cells: LiveTVGuideCell[];
}

export interface LiveTVGuide {
  rows: LiveTVGuideRow[];
  startMs: number;
  endMs: number;
  page: LiveTVPage;
}

/** Which of the profile's channels a list keeps. The fields combine. */
export interface LiveTVFilter {
  collectionID?: string;
  group?: string;
  favoritesOnly?: boolean;
  programKind?: string;
}

export interface LiveTVLineup {
  collections: { id: string; name: string; channelCount: number; isHidden: boolean }[];
  groups: { name: string; channelCount: number }[];
  lastWatched?: LiveTVItem;
  clockOffsetMs: number;
  timeZone: string;
}

export interface LiveTVProgramDetail {
  program: LiveTVProgram;
  /** "S2 E5 · Landfall" for an episode. */
  episode?: string;
  overview?: string;
  year?: number;
  genres: string[];
  contentRatingGuidance?: ContentRatingGuidancePayload;
  starRating?: string;
  credits: { role: string; name: string }[];
}

export interface LiveTVHomeRow {
  /** Absent on a row the viewer has just added. */
  id?: string;
  title: string;
  source: "favorites" | "collection" | "group";
  collectionID?: string;
  group?: string;
  itemLimit: number;
  /** The Home section it stands after; absent for the top. */
  after?: string;
  isOwn: boolean;
  isHidden: boolean;
  isAvailable: boolean;
  items: LiveTVItem[];
}

export interface LiveTVHomeRows {
  rows: LiveTVHomeRow[];
  clockOffsetMs: number;
  etag?: string;
}
