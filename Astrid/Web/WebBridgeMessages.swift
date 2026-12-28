//
//  WebBridgeMessages.swift
//  Astrid
//
//  The Swift half of the native ⇄ JavaScript bridge wire format. This file and
//  Frontend/src/bridge/types.ts are the single source of truth and must stay in
//  lockstep (guarded by the Swift round-trip tests in AstridTests/Web and the
//  TS contract tests in Frontend/tests).
//
//  Bridge wire keys are camelCase: it is a new internal contract, independent of
//  Silo's snake_case public API. The event names live in WebBridgeEvents.swift.
//

import Foundation

// MARK: - JSON tree

/// A lossless JSON value, so a payload can be validated and re-encoded without
/// a second `Any` round-trip. `WebBridgeRequest.payload` is this type.
nonisolated enum WebJSON: Equatable, Sendable {
    case object([String: WebJSON])
    case array([WebJSON])
    case string(String)
    case number(Double)
    case bool(Bool)
    case null

    var objectValue: [String: WebJSON]? {
        if case .object(let value) = self { return value }
        return nil
    }

    var stringValue: String? {
        if case .string(let value) = self { return value }
        return nil
    }

    /// The value as an object, or a typed error when it is not one.
    func requireObject() throws -> [String: WebJSON] {
        guard let object = objectValue else {
            throw WebBridgeError.invalidPayload("payload must be a JSON object")
        }
        return object
    }

    /// Encodes any Codable value into this tree.
    static func encode<T: Encodable>(_ value: T) throws -> WebJSON {
        let data = try JSONEncoder().encode(value)
        return WebJSON(foundation: try JSONSerialization.jsonObject(with: data, options: .fragmentsAllowed))
    }

    /// Decodes this tree into a typed Codable value.
    func decode<T: Decodable>(_ type: T.Type) throws -> T {
        let data = try JSONEncoder().encode(self)
        return try JSONDecoder().decode(type, from: data)
    }
}

extension WebJSON: Codable {
    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else if let value = try? container.decode(Bool.self) {
            self = .bool(value)
        } else if let value = try? container.decode(Double.self) {
            self = .number(value)
        } else if let value = try? container.decode(String.self) {
            self = .string(value)
        } else if let value = try? container.decode([WebJSON].self) {
            self = .array(value)
        } else if let value = try? container.decode([String: WebJSON].self) {
            self = .object(value)
        } else {
            throw DecodingError.dataCorruptedError(
                in: container,
                debugDescription: "Unsupported JSON value")
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .object(let value): try container.encode(value)
        case .array(let value): try container.encode(value)
        case .string(let value): try container.encode(value)
        case .number(let value): try container.encode(value)
        case .bool(let value): try container.encode(value)
        case .null: try container.encodeNil()
        }
    }
}

// MARK: - Error

/// The typed error codes shared with `BridgeErrorCode` in the TS contract.
nonisolated enum WebBridgeErrorCode: String, Codable, Sendable {
    case invalidMessage = "invalid_message"
    case invalidPayload = "invalid_payload"
    case unknownCommand = "unknown_command"
    case notImplemented = "not_implemented"
    case invalidURL = "invalid_url"
    case internalError = "internal_error"
}

nonisolated struct WebBridgeError: Error, Equatable, Sendable {
    let code: WebBridgeErrorCode
    let message: String

    init(_ code: WebBridgeErrorCode, _ message: String) {
        self.code = code
        self.message = message
    }

    static func invalidMessage(_ message: String) -> WebBridgeError {
        WebBridgeError(.invalidMessage, message)
    }

    static func invalidPayload(_ message: String) -> WebBridgeError {
        WebBridgeError(.invalidPayload, message)
    }
}

extension WebBridgeError: Codable {
    private enum CodingKeys: String, CodingKey {
        case code
        case message
    }
}

// MARK: - Envelope

/// The JS → Swift request envelope: `{ id, command, payload }`. Decoded and
/// validated strictly — unknown fields, missing fields and wrong types are all
/// refused before anything is dispatched.
nonisolated struct WebBridgeRequest: Equatable, Sendable {
    let id: String
    let command: String
    let payload: WebJSON?

    private static let allowedFields: Set<String> = ["id", "command", "payload"]

    init(id: String, command: String, payload: WebJSON?) throws {
        guard !id.isEmpty else {
            throw WebBridgeError.invalidMessage("id must be a non-empty string")
        }
        guard !command.isEmpty else {
            throw WebBridgeError.invalidMessage("command must be a non-empty string")
        }
        if let payload, payload.objectValue == nil {
            throw WebBridgeError.invalidMessage("payload must be a JSON object or null")
        }
        self.id = id
        self.command = command
        self.payload = payload
    }

    init(json: WebJSON) throws {
        guard let object = json.objectValue else {
            throw WebBridgeError.invalidMessage("message must be a JSON object")
        }

        let unknown = object.keys.filter { !Self.allowedFields.contains($0) }.sorted()
        if !unknown.isEmpty {
            throw WebBridgeError.invalidMessage(
                "unknown field\(unknown.count == 1 ? "" : "s"): \(unknown.joined(separator: ", "))")
        }

        guard let idValue = object["id"] else {
            throw WebBridgeError.invalidMessage("missing required field \"id\"")
        }
        guard let id = idValue.stringValue else {
            throw WebBridgeError.invalidMessage("\"id\" must be a string")
        }
        guard let commandValue = object["command"] else {
            throw WebBridgeError.invalidMessage("missing required field \"command\"")
        }
        guard let command = commandValue.stringValue else {
            throw WebBridgeError.invalidMessage("\"command\" must be a string")
        }

        let payload = object["payload"]
        if let payload, payload != .null, payload.objectValue == nil {
            throw WebBridgeError.invalidMessage("\"payload\" must be a JSON object or null")
        }
        let normalizedPayload: WebJSON? = (payload == .null || payload == nil) ? nil : payload

        try self.init(id: id, command: command, payload: normalizedPayload)
    }
}

// MARK: - Response

/// The Swift → JS response: `{ id, ok, result }` or `{ id, ok, error }`.
nonisolated enum WebBridgeResponse: Equatable, Sendable {
    case success(id: String, result: WebJSON?)
    case failure(id: String, error: WebBridgeError)

    static func success(id: String) -> WebBridgeResponse {
        .success(id: id, result: nil)
    }
}

extension WebBridgeResponse: WebBridgeMessage {
    var json: WebJSON {
        switch self {
        case .success(let id, let result):
            var fields: [String: WebJSON] = ["id": .string(id), "ok": .bool(true)]
            fields["result"] = result
            return .object(fields)
        case .failure(let id, let error):
            return .object([
                "id": .string(id), "ok": .bool(false),
                "error": .object(["code": .string(error.code.rawValue), "message": .string(error.message)])
            ])
        }
    }
}

// MARK: - Event

/// The Swift → JS event: `{ event, payload }`.
nonisolated struct WebBridgeEvent: Equatable, Sendable {
    let event: String
    let payload: WebJSON?
}

extension WebBridgeEvent: WebBridgeMessage {
    var json: WebJSON {
        var fields: [String: WebJSON] = ["event": .string(event)]
        fields["payload"] = payload
        return .object(fields)
    }
}

// MARK: - Command and event names

/// Every command name the bridge understands, namespaced by feature. Mirrors
/// `Commands` in Frontend/src/bridge/types.ts.
nonisolated enum WebBridgeCommands {
    static let ready = "app.ready"
    static let getFullScreen = "window.getFullScreen"
    static let toggleFullScreen = "window.toggleFullScreen"
    static let getState = "app.getState"

    static let openExternal = "system.openExternal"
    static let openAdmin = "system.openAdmin"
    static let adminActivity = "admin.activity"

    /// Library management actions on a library's sidebar menu (acting
    /// administrator): scan the library's files, refresh its metadata, stop a
    /// running refresh, and read the per-library operation state.
    static let libraryAdminState = "libraryAdmin.state"
    static let libraryAdminScan = "libraryAdmin.scan"
    static let libraryAdminRefresh = "libraryAdmin.refresh"
    static let libraryAdminCancel = "libraryAdmin.cancel"

    static let manageServers = "servers.manage"
    static let signInStart = "signin.start"
    static let signInCancel = "signin.cancel"
    static let signOut = "signin.signOut"
    static let signInState = "signin.state"

    static let profilePhoto = "profile.photo"
    static let profileList = "profile.list"
    static let profileCreate = "profile.create"
    static let profileSelect = "profile.select"
    static let profileSubmitPIN = "profile.submitPIN"
    static let profileCancelPIN = "profile.cancelPIN"
    static let profileSwitch = "profile.switch"
    /// `updateProfile`: edits one household profile (name, child flag, PIN,
    /// preset profile photo, restrictions), answering the refreshed picker state.
    static let profileUpdate = "profile.update"
    /// Reads one household profile's restrictions for the editor.
    static let profileRestrictions = "profile.restrictions"
    /// `deleteProfile`: removes a household profile (never the primary one),
    /// answering the refreshed picker state.
    static let profileDelete = "profile.delete"
    /// Checks the primary profile's PIN for a household write (creating,
    /// editing or deleting a profile), answering the picker state.
    static let profileSubmitManagerPIN = "profile.submitManagerPIN"
    /// Dismisses the primary profile's PIN prompt.
    static let profileCancelManagerPIN = "profile.cancelManagerPIN"
    /// Clears the picker's one-time notice (the resumed-profile message)
    /// once the screen has shown it.
    static let profileClearNotice = "profile.clearNotice"

    static let homeLayout = "home.layout"
    static let homeDismiss = "home.dismiss"
    static let homeToggleCard = "home.toggleCard"
    static let libraryList = "library.list"
    static let libraryPage = "library.page"
    /// `library.collections`: the library's curated collections (tab).
    static let libraryCollections = "library.collections"
    /// `library.browse`: the library's whole catalog as a paged grid (tab),
    /// optionally filtered by the wire `filters` criteria.
    static let libraryBrowse = "library.browse"
    /// `library.filters`: the genre values available to filter a library.
    static let libraryFilters = "library.filters"
    /// `library.letters`: the alphabet index of a title-ordered, filtered library.
    static let libraryLetters = "library.letters"
    /// `library.jump`: seeks the library grid's window to a letter position.
    static let libraryJump = "library.jump"
    /// `library.earlier`: loads the page before a jumped-to window.
    static let libraryEarlier = "library.earlier"
    /// `collection.items`: a collection's titles as a paged grid.
    static let collectionItems = "collection.items"
    /// Collections page and editor commands (see WebSessionController+Collections).
    static let collectionsList = "collections.list"
    static let collectionsCapabilities = "collections.capabilities"
    static let collectionsSchema = "collections.schema"
    static let collectionsReorder = "collections.reorder"
    static let collectionsDiscovery = "collections.discovery"
    static let collectionsMDBSearch = "collections.mdbSearch"
    static let collectionsCreate = "collections.create"
    static let collectionsImport = "collections.import"
    static let collectionDetail = "collections.detail"
    static let collectionMore = "collections.more"
    static let collectionDraft = "collections.draft"
    static let collectionUpdate = "collections.update"
    static let collectionDiscard = "collections.discard"
    static let collectionDelete = "collections.delete"
    static let collectionsSetShared = "collections.setShared"
    static let collectionDeleteRecord = "collections.deleteRecord"
    static let collectionAddItem = "collections.addItem"
    static let collectionRemoveItem = "collections.removeItem"
    static let collectionReorderItems = "collections.reorderItems"
    static let collectionUploadPoster = "collections.uploadPoster"
    static let collectionRemovePoster = "collections.removePoster"
    static let collectionSync = "collections.sync"
    static let collectionSearchTitles = "collections.searchTitles"
    static let titleCollections = "collections.titleCollections"
    /// `catalog.seriesCounts`: season and episode counts for series cards.
    static let seriesCounts = "catalog.seriesCounts"
    static let sectionItems = "section.items"
    static let sectionMore = "section.more"
    static let browseGrid = "browse.grid"

    static let titleDetail = "title.detail"
    static let titleActions = "title.actions"
    static let titleTracks = "title.tracks"
    static let titlePlay = "title.play"
    /// `title.themeMusic`: the title screen reports what it is showing (a
    /// title's detail with its theme set, a loading title, or another
    /// destination) so native plays the profile's theme music for it.
    static let titleThemeMusic = "title.themeMusic"
    static let personDetail = "person.detail"

    static let appearance = "preferences.appearance"
    static let preferencesState = "preferences.state"
    static let preferencesSync = "preferences.sync"
    static let preferencesSet = "preferences.set"
    static let preferencesReset = "preferences.reset"
    static let preferencesProfile = "preferences.profile"
    static let preferencesUploadProfilePhoto = "preferences.uploadProfilePhoto"
    static let preferencesRemoveProfilePhoto = "preferences.removeProfilePhoto"
    /// `settings.account`: the account-level settings material (password
    /// capability and policy, login sessions, linked identities, and the
    /// acting profile's settings devices).
    static let settingsAccount = "settings.account"
    /// `settings.changePassword`: replaces the account password (with optional
    /// sign-out of other sessions).
    static let settingsChangePassword = "settings.changePassword"
    /// `settings.addPassword`: sets a first password on an account that has none.
    static let settingsAddPassword = "settings.addPassword"
    /// `settings.revokeSession`: ends one of the caller's other login sessions.
    static let settingsRevokeSession = "settings.revokeSession"
    /// `settings.unlinkIdentity`: disconnects a linked external sign-in identity.
    static let settingsUnlinkIdentity = "settings.unlinkIdentity"
    /// `settings.renameDevice`: gives (or clears) a settings device's custom name.
    static let settingsRenameDevice = "settings.renameDevice"
    /// `settings.forgetDevice`: forgets a settings device (clears its settings
    /// and its registry entry).
    static let settingsForgetDevice = "settings.forgetDevice"
    /// `settings.clearDeviceSettings`: clears a device's stored settings.
    static let settingsClearDeviceSettings = "settings.clearDeviceSettings"
    /// `settings.revokeAppKey`: revokes one enrolled app or device key.
    static let settingsRevokeAppKey = "settings.revokeAppKey"

    static let metadataCapabilities = "metadata.capabilities"
    static let metadataLoad = "metadata.load"
    static let metadataEdit = "metadata.edit"
    static let metadataRevert = "metadata.revert"
    /// `metadata.itemRefresh`: the per-item "Refresh Metadata" card/title
    /// action (`refreshAdminItemMetadata` + `getAdminJob` monitoring).
    static let metadataItemRefresh = "metadata.itemRefresh"
    static let metadataMatchHints = "metadata.matchHints"
    static let metadataMatchSearch = "metadata.matchSearch"
    static let metadataMatchApply = "metadata.matchApply"
    /// `metadata.images`: the item's image choices (Images tab).
    static let metadataImages = "metadata.images"
    static let metadataImagesApply = "metadata.imagesApply"
    static let metadataImagesUpload = "metadata.imagesUpload"
    static let metadataImagesFilter = "metadata.imagesFilter"
    static let metadataImageSlot = "metadata.imageSlot"
    /// `metadata.noticeClear`: dismisses the editor's transient notice/error.
    static let metadataNoticeClear = "metadata.noticeClear"

    static let calendarMonth = "calendar.month"
    /// `wrapped.state`: whether the profile can open Silo Wrapped, and which year.
    static let wrappedState = "wrapped.state"
    static let wrappedReport = "wrapped.report"
    /// `wrapped.claimInvitation`: asks Silo once whether to show the seasonal prompt.
    static let wrappedClaimInvitation = "wrapped.claimInvitation"
    static let wrappedDismissInvitation = "wrapped.dismissInvitation"
    static let searchQuery = "search.query"
    static let searchMore = "search.more"
    static let searchSuggestions = "search.suggestions"
    static let searchFacets = "search.facets"
    static let searchLetters = "search.letters"

    static let playbackPlay = "playback.play"
    static let playbackPause = "playback.pause"
    static let playbackToggle = "playback.togglePlayback"
    static let playbackSeek = "playback.seek"
    static let playbackSkip = "playback.skip"
    static let playbackSelectSubtitle = "playback.selectSubtitle"
    static let playbackSelectAudio = "playback.selectAudio"
    static let playbackSelectQuality = "playback.selectQuality"
    static let playbackGetVolume = "playback.getVolume"
    static let playbackSetVolume = "playback.setVolume"
    static let playbackToggleMute = "playback.toggleMute"
    static let playbackGetSubtitleAppearance = "playback.getSubtitleAppearance"
    static let playbackSetSubtitleAppearance = "playback.setSubtitleAppearance"
    static let playbackResetSubtitleAppearance = "playback.resetSubtitleAppearance"
    static let playbackGetDockProgress = "playback.getDockProgress"
    static let playbackSetDockProgress = "playback.setDockProgress"
    static let playbackGetPhoneRemote = "playback.getPhoneRemote"
    static let playbackSetPhoneRemote = "playback.setPhoneRemote"
    static let playbackDisconnectPhoneRemote = "playback.disconnectPhoneRemote"
    static let playbackGetDownmix = "playback.getDownmix"
    static let playbackSetDownmix = "playback.setDownmix"
    static let playbackGetAudioSourceFilter = "playback.getAudioSourceFilter"
    static let playbackSetAudioSourceFilter = "playback.setAudioSourceFilter"
    static let playbackStop = "playback.stop"
    static let playbackMinimise = "playback.minimise"
    static let playbackExpand = "playback.expand"
    static let playbackTogglePictureInPicture = "playback.togglePictureInPicture"
    static let playbackRetry = "playback.retry"
    static let playbackRestoreQuality = "playback.restoreQuality"
    static let playbackStartItem = "playback.startItem"
    static let playbackStartSeries = "playback.startSeries"
    static let playbackAnswerResume = "playback.answerResume"
    static let playbackDismissResume = "playback.dismissResume"

    /// Commands the bridge recognizes but whose feature is not wired yet: they
    /// answer a typed `not_implemented` from the session controller.
    static let pending: Set<String> = []

    /// Commands with a working handler in the session controller.
    static let implemented = browsing.union(personal).union(bulk).union(liveTV).union(mac)

    private static let browsing: Set<String> = [
        ready, getState, getFullScreen, toggleFullScreen, openExternal, openAdmin, adminActivity,
        libraryAdminState, libraryAdminScan, libraryAdminRefresh, libraryAdminCancel,
        connect, connectCancel, connectPreview, connectionCheck, connectionRetry,
        manageServers, signInStart, signInCancel, signOut, signInState,
        profileList, profilePhoto, profileCreate, profileSelect, profileSubmitPIN, profileCancelPIN, profileSwitch,
        profileUpdate, profileRestrictions, profileDelete, profileSubmitManagerPIN, profileCancelManagerPIN, profileClearNotice,
        homeLayout, homeDismiss, homeToggleCard,
        libraryList, libraryPage, libraryCollections, libraryBrowse, libraryFilters, libraryLetters, libraryJump,
        libraryEarlier, collectionItems, sectionItems, sectionMore, browseGrid,
        collectionsList, collectionsCapabilities, collectionsSchema, collectionsReorder,
        collectionsDiscovery, collectionsMDBSearch, collectionsCreate, collectionsImport,
        collectionDetail, collectionMore, collectionDraft, collectionUpdate, collectionDiscard,
        collectionDelete, collectionsSetShared, collectionDeleteRecord, collectionAddItem, collectionRemoveItem,
        collectionReorderItems, collectionUploadPoster, collectionRemovePoster, collectionSync,
        collectionSearchTitles, titleCollections,
        titleDetail, titleActions, titleTracks, titlePlay, titleThemeMusic, personDetail, seriesCounts,
        appearance, preferencesState, preferencesSync, preferencesSet, preferencesReset,
        preferencesProfile, preferencesUploadProfilePhoto, preferencesRemoveProfilePhoto,
        settingsAccount, settingsChangePassword, settingsAddPassword, settingsRevokeSession,
        settingsUnlinkIdentity, settingsRenameDevice, settingsForgetDevice, settingsClearDeviceSettings, settingsRevokeAppKey,
        updatesGetAutomaticChecks, updatesSetAutomaticChecks,
        downloadsCapability, downloadsEligibility, downloadsLibrary, downloadsCreate,
        downloadsQualityOptions, downloadsChangeQuality, downloadsCancelQualityChange,
        downloadsDelete, downloadsRetry, downloadsPause, downloadsResume, downloadsPauseAll, downloadsResumeAll,
        downloadsPrioritize, downloadsDeleteAll, downloadsPlay, downloadsReveal, downloadsArtwork,
        downloadsChooseDirectory, downloadsSetDirectory, downloadsCancelDirectoryChoice,
        downloadsResetDirectory, downloadsRevealDirectory, downloadsSubscriptionCreate,
        downloadsSubscriptionUpdate, downloadsSubscriptionDelete,
        metadataCapabilities, metadataLoad, metadataEdit, metadataRevert, metadataItemRefresh,
        metadataMatchHints, metadataMatchSearch, metadataMatchApply, metadataImages, metadataImagesApply,
        metadataImagesUpload, metadataImagesFilter, metadataImageSlot,
        wrappedState, wrappedReport, wrappedClaimInvitation, wrappedDismissInvitation,
        calendarMonth, searchQuery, searchMore, searchSuggestions, searchFacets, searchLetters,
        playbackPlay, playbackPause, playbackToggle, playbackSeek, playbackSkip,
        playbackSelectSubtitle, playbackSelectAudio, playbackSelectQuality,
        playbackGetVolume, playbackSetVolume, playbackToggleMute, playbackStop, playbackMinimise,
        playbackExpand, playbackTogglePictureInPicture, playbackRetry, playbackRestoreQuality,
        playbackGetSubtitleAppearance, playbackSetSubtitleAppearance, playbackResetSubtitleAppearance,
        playbackGetDockProgress, playbackSetDockProgress,
        playbackGetPhoneRemote, playbackSetPhoneRemote, playbackDisconnectPhoneRemote, playbackGetDownmix,
        playbackSetDownmix, playbackGetAudioSourceFilter, playbackSetAudioSourceFilter,
        playbackStartItem, playbackStartSeries, playbackAnswerResume, playbackDismissResume
    ]
}
