//
//  WebSessionController+Commands.swift
//  Astrid
//
//  See WebSessionController+CommandHandlers.swift for payload validation.
//

import AppKit
import Foundation

extension WebSessionController {
    // MARK: - Command handling

    func handle(command: String, payload: [String: WebJSON]?) async throws -> WebJSON? {
        do {
            if command.hasPrefix("wrapped.") { return try await handleWrappedCommand(command, payload) }
            if command.hasPrefix("tv.") { return try await handleLiveTVCommand(command, payload) }
            if command.hasPrefix("personal.") { return try await handlePersonalCommand(command, payload) }
            if command.hasPrefix("bulk.") { return try await handleBulkCommand(command, payload) }
            if command.hasPrefix("mac.") { return try await handleMacCommand(command, payload) }
            if command.hasPrefix("playback.") { return try await handlePlaybackCommand(command, payload) }
            return try await handleScreenCommand(command, payload)
        } catch {
            // A request that could not reach the server is an observed outage
            // (the monitor confirms with a probe before showing the banner).
            noteUnreachableFailure(error)
            throw error
        }
    }

    // Command dispatch is inherently a many-way branch: one case per command.
    // swiftlint:disable:next cyclomatic_complexity function_body_length
    func handleScreenCommand(_ command: String, _ payload: [String: WebJSON]?) async throws -> WebJSON? {
        switch command {
        case WebBridgeCommands.notifications:
            return try updateNotifications(payload)
        case WebBridgeCommands.openAdmin:
            _ = try Self.validateObject(payload, allowed: [])
            try handleOpenAdmin()
            return nil
        case WebBridgeCommands.adminActivity:
            return try WebJSON.encode(await handleAdminActivity(payload))
        case WebBridgeCommands.libraryAdminState:
            return try WebJSON.encode(await handleLibraryAdminState(payload))
        case WebBridgeCommands.libraryAdminScan:
            return try WebJSON.encode(await handleLibraryAdminScan(payload))
        case WebBridgeCommands.libraryAdminRefresh:
            return try WebJSON.encode(await handleLibraryAdminRefresh(payload))
        case WebBridgeCommands.libraryAdminCancel:
            return try WebJSON.encode(await handleLibraryAdminCancel(payload))
        case WebBridgeCommands.connectPreview:
            return try WebJSON.encode(handleConnectPreview(payload))
        case WebBridgeCommands.connect:
            return try WebJSON.encode(handleConnect(payload))
        case WebBridgeCommands.connectCancel:
            _ = try Self.validateObject(payload, allowed: [])
            connectionModel?.cancel()
            reconcile()
            return try WebJSON.encode(connectionState(connectionModel ?? emptyConnectionModel()))
        case WebBridgeCommands.connectionCheck:
            _ = try Self.validateObject(payload, allowed: [])
            let connected = await interruption.monitor?.checkNow() ?? false
            return .object(["connected": .bool(connected)])
        case WebBridgeCommands.connectionRetry:
            return try await WebJSON.encode(handleConnectionRetry(payload))

        case WebBridgeCommands.manageServers:
            return try await manageServers(payload)
        case WebBridgeCommands.signInStart:
            return try await WebJSON.encode(handleSignInStart(payload))
        case WebBridgeCommands.signInCancel:
            _ = try Self.validateObject(payload, allowed: [])
            signInModel?.cancel()
            reconcile()
            return try WebJSON.encode(Self.signInState(signInModel ?? emptySignInModel()))
        case WebBridgeCommands.signInState:
            _ = try Self.validateObject(payload, allowed: [])
            return try WebJSON.encode(Self.signInState(signInModel ?? emptySignInModel()))
        case WebBridgeCommands.signOut:
            _ = try Self.validateObject(payload, allowed: [])
            await signOut()
            return try WebJSON.encode(Self.signInState(signInModel ?? emptySignInModel()))

        case WebBridgeCommands.profilePhoto:
            return try await handleProfilePhoto(payload)
        case WebBridgeCommands.profileList:
            return try await WebJSON.encode(handleProfileList(payload))
        case WebBridgeCommands.profileCreate:
            return try await WebJSON.encode(handleProfileCreate(payload))
        case WebBridgeCommands.profileSelect:
            return try await WebJSON.encode(handleProfileSelect(payload))
        case WebBridgeCommands.profileSubmitPIN:
            return try await WebJSON.encode(handleProfileSubmitPIN(payload))
        case WebBridgeCommands.profileCancelPIN:
            _ = try Self.validateObject(payload, allowed: [])
            profileModel?.cancelUnlock()
            reconcile()
            return try WebJSON.encode(profileState(profileModel ?? emptyProfileModel()))
        case WebBridgeCommands.profileSwitch:
            _ = try Self.validateObject(payload, allowed: [])
            profileModel?.switchProfile()
            homeModel = nil
            reconcile()
            return try WebJSON.encode(profileState(profileModel ?? emptyProfileModel()))
        case WebBridgeCommands.profileUpdate:
            return try await WebJSON.encode(handleProfileUpdate(payload))
        case WebBridgeCommands.profileRestrictions:
            return try await WebJSON.encode(handleProfileRestrictions(payload))
        case WebBridgeCommands.profileDelete:
            return try await WebJSON.encode(handleProfileDelete(payload))
        case WebBridgeCommands.profileSubmitManagerPIN:
            return try await WebJSON.encode(handleProfileSubmitManagerPIN(payload))
        case WebBridgeCommands.profileCancelManagerPIN:
            _ = try Self.validateObject(payload, allowed: [])
            profileModel?.cancelManagerPIN()
            reconcile()
            return try WebJSON.encode(profileState(profileModel ?? emptyProfileModel()))
        case WebBridgeCommands.profileClearNotice:
            _ = try Self.validateObject(payload, allowed: [])
            profileModel?.clearRestoredProfileNotice()
            reconcile()
            return try WebJSON.encode(profileState(profileModel ?? emptyProfileModel()))

        case WebBridgeCommands.homeLayout:
            return try await WebJSON.encode(handleHomeLayout(payload))
        case WebBridgeCommands.homeDismiss:
            return try await WebJSON.encode(handleHomeDismiss(payload))
        case WebBridgeCommands.homeToggleCard:
            return try await WebJSON.encode(handleHomeToggleCard(payload))
        case WebBridgeCommands.libraryList:
            return try await WebJSON.encode(handleLibraryList(payload))
        case WebBridgeCommands.libraryPage:
            return try await WebJSON.encode(handleLibraryPage(payload))
        case WebBridgeCommands.libraryCollections:
            return try await WebJSON.encode(handleLibraryCollections(payload))
        case WebBridgeCommands.libraryBrowse:
            return try await WebJSON.encode(handleLibraryBrowse(payload))
        case WebBridgeCommands.audiobookGroups:
            return try await WebJSON.encode(handleAudiobookGroups(payload))
        case WebBridgeCommands.libraryFilters:
            return try await WebJSON.encode(handleLibraryFilters(payload))
        case WebBridgeCommands.libraryLetters:
            return try await WebJSON.encode(handleLibraryLetters(payload))
        case WebBridgeCommands.libraryJump:
            return try await WebJSON.encode(handleLibraryJump(payload))
        case WebBridgeCommands.libraryEarlier:
            return try await WebJSON.encode(handleLibraryEarlier(payload))
        case WebBridgeCommands.collectionItems:
            return try await WebJSON.encode(handleCollectionItems(payload))
        case WebBridgeCommands.collectionsList:
            return try await WebJSON.encode(handleCollectionsList(payload))
        case WebBridgeCommands.collectionsCapabilities:
            return try await WebJSON.encode(handleCollectionCapabilities(payload))
        case WebBridgeCommands.collectionsSchema:
            return try await WebJSON.encode(handleCollectionSchema(payload))
        case WebBridgeCommands.collectionsReorder:
            return try await WebJSON.encode(handleCollectionsReorder(payload))
        case WebBridgeCommands.collectionsDiscovery:
            return try await WebJSON.encode(handleCollectionsDiscovery(payload))
        case WebBridgeCommands.collectionsMDBSearch:
            return try await WebJSON.encode(handleCollectionsMDBSearch(payload))
        case WebBridgeCommands.collectionsCreate:
            return try await WebJSON.encode(handleCollectionsCreate(payload))
        case WebBridgeCommands.collectionsImport:
            return try await WebJSON.encode(handleCollectionsImport(payload))
        case WebBridgeCommands.collectionDetail:
            return try await WebJSON.encode(handleCollectionDetail(payload))
        case WebBridgeCommands.collectionMore:
            return try await WebJSON.encode(handleCollectionMore(payload))
        case WebBridgeCommands.collectionDraft:
            return try await WebJSON.encode(handleCollectionDraft(payload))
        case WebBridgeCommands.collectionUpdate:
            return try await WebJSON.encode(handleCollectionUpdate(payload))
        case WebBridgeCommands.collectionDiscard:
            return try await WebJSON.encode(handleCollectionDiscard(payload))
        case WebBridgeCommands.collectionDelete:
            return try await WebJSON.encode(handleCollectionsDelete(payload))
        case WebBridgeCommands.collectionsSetShared:
            return try await WebJSON.encode(handleCollectionsSetShared(payload))
        case WebBridgeCommands.collectionDeleteRecord:
            return try await WebJSON.encode(handleCollectionDeleteRecord(payload))
        case WebBridgeCommands.collectionAddItem:
            return try await WebJSON.encode(handleCollectionAddItem(payload))
        case WebBridgeCommands.collectionRemoveItem:
            return try await WebJSON.encode(handleCollectionRemoveItem(payload))
        case WebBridgeCommands.collectionReorderItems:
            return try await WebJSON.encode(handleCollectionReorderItems(payload))
        case WebBridgeCommands.collectionUploadPoster:
            return try await WebJSON.encode(handleCollectionUploadPoster(payload))
        case WebBridgeCommands.collectionRemovePoster:
            return try await WebJSON.encode(handleCollectionRemovePoster(payload))
        case WebBridgeCommands.collectionSync:
            return try await WebJSON.encode(handleCollectionSync(payload))
        case WebBridgeCommands.collectionSearchTitles:
            return try await WebJSON.encode(handleCollectionSearchTitles(payload))
        case WebBridgeCommands.titleCollections:
            return try await WebJSON.encode(handleTitleCollections(payload))
        case WebBridgeCommands.sectionItems:
            return try await WebJSON.encode(handleSectionItems(payload))
        case WebBridgeCommands.sectionMore:
            return try await WebJSON.encode(handleSectionMore(payload))
        case WebBridgeCommands.browseGrid:
            return try await WebJSON.encode(handleBrowseGrid(payload))

        case WebBridgeCommands.copyChapter:
            try handleCopyChapter(payload)
            return nil
        case WebBridgeCommands.titleDetail:
            return try await WebJSON.encode(handleTitleDetail(payload))
        case WebBridgeCommands.titleActions:
            return try await WebJSON.encode(handleTitleActions(payload))
        case WebBridgeCommands.titleTracks:
            return try await WebJSON.encode(handleTitleTracks(payload))
        case WebBridgeCommands.titlePlay:
            return try await WebJSON.encode(handleTitlePlay(payload))
        case WebBridgeCommands.titleThemeMusic:
            try await handleTitleThemeMusic(payload)
            return nil
        case WebBridgeCommands.seriesCounts:
            return try await WebJSON.encode(handleSeriesCounts(payload))
        case WebBridgeCommands.personDetail:
            return try await WebJSON.encode(handlePersonDetail(payload))

        case WebBridgeCommands.searchQuery:
            return try await WebJSON.encode(handleSearchQuery(payload))
        case WebBridgeCommands.searchMore:
            return try await WebJSON.encode(handleSearchMore(payload))
        case WebBridgeCommands.searchSuggestions:
            return try await WebJSON.encode(handleSearchSuggestions(payload))
        case WebBridgeCommands.calendarMonth:
            return try await WebJSON.encode(handleCalendarMonth(payload))
        case WebBridgeCommands.searchFacets:
            return try await WebJSON.encode(handleSearchFacets(payload))
        case WebBridgeCommands.searchLetters:
            return try await WebJSON.encode(handleSearchLetters(payload))

        case WebBridgeCommands.appearance:
            _ = try Self.requireObject(payload, allowed: [])
            return try await readAppearance()
        case WebBridgeCommands.preferencesState:
            return try await WebJSON.encode(handlePreferencesState(payload))
        case WebBridgeCommands.preferencesSync:
            return try await WebJSON.encode(handlePreferencesSync(payload))
        case WebBridgeCommands.preferencesSet:
            return try await WebJSON.encode(handlePreferencesSet(payload))
        case WebBridgeCommands.setSeasonalDecorations:
            return try handleSetSeasonalDecorations(payload)
        case WebBridgeCommands.preferencesReset:
            return try await WebJSON.encode(handlePreferencesReset(payload))
        case WebBridgeCommands.preferencesProfile:
            return try await WebJSON.encode(handlePreferencesProfile(payload))
        case WebBridgeCommands.preferencesUploadProfilePhoto:
            return try await WebJSON.encode(handlePreferencesUploadProfilePhoto(payload))
        case WebBridgeCommands.preferencesRemoveProfilePhoto:
            return try await WebJSON.encode(handlePreferencesRemoveProfilePhoto(payload))

        case WebBridgeCommands.settingsAccount:
            return try await WebJSON.encode(handleSettingsAccount(payload))
        case WebBridgeCommands.settingsChangePassword:
            return try await WebJSON.encode(handleSettingsChangePassword(payload))
        case WebBridgeCommands.settingsAddPassword:
            return try await WebJSON.encode(handleSettingsAddPassword(payload))
        case WebBridgeCommands.settingsRevokeSession:
            return try await WebJSON.encode(handleSettingsRevokeSession(payload))
        case WebBridgeCommands.settingsUnlinkIdentity:
            return try await WebJSON.encode(handleSettingsUnlinkIdentity(payload))
        case WebBridgeCommands.settingsRenameDevice:
            return try await WebJSON.encode(handleSettingsRenameDevice(payload))
        case WebBridgeCommands.settingsForgetDevice:
            return try await WebJSON.encode(handleSettingsForgetDevice(payload))
        case WebBridgeCommands.settingsClearDeviceSettings:
            return try await WebJSON.encode(handleSettingsClearDeviceSettings(payload))
        case WebBridgeCommands.settingsRevokeAppKey:
            return try await WebJSON.encode(handleSettingsRevokeAppKey(payload))

        case WebBridgeCommands.updatesGetAutomaticChecks, WebBridgeCommands.updatesSetAutomaticChecks:
            return try handleUpdatesCommand(command, payload)

        case WebBridgeCommands.downloadsCapability:
            return try await WebJSON.encode(handleDownloadsCapability(payload))
        case WebBridgeCommands.downloadsEligibility:
            return try await WebJSON.encode(handleDownloadsEligibility(payload))
        case WebBridgeCommands.downloadsLibrary:
            return try await WebJSON.encode(handleDownloadsLibrary(payload))
        case WebBridgeCommands.downloadsCreate:
            return try await WebJSON.encode(handleDownloadsCreate(payload))
        case WebBridgeCommands.downloadsQualityOptions:
            return try await WebJSON.encode(handleDownloadsQualityOptions(payload))
        case WebBridgeCommands.downloadsChangeQuality:
            return try await WebJSON.encode(handleDownloadsChangeQuality(payload))
        case WebBridgeCommands.downloadsCancelQualityChange:
            return try await WebJSON.encode(handleDownloadsCancelQualityChange(payload))
        case WebBridgeCommands.downloadsDelete:
            return try await WebJSON.encode(handleDownloadsDelete(payload))
        case WebBridgeCommands.downloadsRetry:
            return try await WebJSON.encode(handleDownloadsRetry(payload))
        case WebBridgeCommands.downloadsPause:
            return try await WebJSON.encode(handleDownloadsPause(payload))
        case WebBridgeCommands.downloadsResume:
            return try await WebJSON.encode(handleDownloadsResume(payload))
        case WebBridgeCommands.downloadsPauseAll:
            return try await WebJSON.encode(handleDownloadsPauseAll(payload))
        case WebBridgeCommands.downloadsResumeAll:
            return try await WebJSON.encode(handleDownloadsResumeAll(payload))
        case WebBridgeCommands.downloadsPrioritize:
            return try await WebJSON.encode(handleDownloadsPrioritize(payload))
        case WebBridgeCommands.downloadsDeleteAll:
            return try await WebJSON.encode(handleDownloadsDeleteAll(payload))
        case WebBridgeCommands.downloadsPlay:
            try await handleDownloadsPlay(payload)
            return nil
        case WebBridgeCommands.downloadsReveal:
            try handleDownloadsReveal(payload)
            return nil
        case WebBridgeCommands.downloadsArtwork:
            return try await WebJSON.encode(handleDownloadsArtwork(payload))
        case WebBridgeCommands.downloadsChooseDirectory:
            return try await WebJSON.encode(handleDownloadsChooseDirectory(payload))
        case WebBridgeCommands.downloadsSetDirectory:
            return try await WebJSON.encode(handleDownloadsSetDirectory(payload))
        case WebBridgeCommands.downloadsCancelDirectoryChoice:
            return try await WebJSON.encode(handleDownloadsCancelDirectoryChoice(payload))
        case WebBridgeCommands.downloadsResetDirectory:
            return try await WebJSON.encode(handleDownloadsResetDirectory(payload))
        case WebBridgeCommands.downloadsRevealDirectory:
            try handleDownloadsRevealDirectory(payload)
            return nil
        case WebBridgeCommands.downloadsSubscriptionCreate:
            return try await WebJSON.encode(handleDownloadsSubscriptionCreate(payload))
        case WebBridgeCommands.downloadsSubscriptionUpdate:
            return try await WebJSON.encode(handleDownloadsSubscriptionUpdate(payload))
        case WebBridgeCommands.downloadsSubscriptionDelete:
            return try await WebJSON.encode(handleDownloadsSubscriptionDelete(payload))

        case WebBridgeCommands.metadataCapabilities:
            return try await WebJSON.encode(handleMetadataCapabilities(payload))
        case WebBridgeCommands.metadataLoad:
            return try await WebJSON.encode(handleMetadataLoad(payload))
        case WebBridgeCommands.metadataEdit:
            return try await WebJSON.encode(handleMetadataEdit(payload))
        case WebBridgeCommands.metadataRevert:
            return try await WebJSON.encode(handleMetadataRevert(payload))
        case WebBridgeCommands.metadataItemRefresh:
            return try await WebJSON.encode(handleMetadataItemRefresh(payload))
        case WebBridgeCommands.metadataMatchHints:
            return try await WebJSON.encode(handleMetadataMatchHints(payload))
        case WebBridgeCommands.metadataMatchSearch:
            return try await WebJSON.encode(handleMetadataMatchSearch(payload))
        case WebBridgeCommands.metadataMatchApply:
            return try await WebJSON.encode(handleMetadataMatchApply(payload))
        case WebBridgeCommands.metadataImages:
            return try await WebJSON.encode(handleMetadataImages(payload))
        case WebBridgeCommands.metadataImagesApply:
            return try await WebJSON.encode(handleMetadataImagesApply(payload))
        case WebBridgeCommands.metadataImagesUpload:
            return try await WebJSON.encode(handleMetadataImagesUpload(payload))
        case WebBridgeCommands.metadataImagesFilter:
            return try await WebJSON.encode(handleMetadataImagesFilter(payload))
        case WebBridgeCommands.metadataImageSlot:
            return try await WebJSON.encode(handleMetadataImageSlot(payload))
        case WebBridgeCommands.metadataNoticeClear:
            return try await WebJSON.encode(handleMetadataNoticeClear(payload))

        default:
            throw WebBridgeError(.unknownCommand, "unknown command \"\(command)\"")
        }
    }

    /// The playback commands that drive the native transport through
    /// `handlePlaybackTransport`.
    private static let playbackTransportCommands: Set<String> = [
        WebBridgeCommands.playbackPlay, WebBridgeCommands.playbackPause,
        WebBridgeCommands.playbackToggle, WebBridgeCommands.playbackSeek,
        WebBridgeCommands.playbackSkip, WebBridgeCommands.playbackSelectSubtitle,
        WebBridgeCommands.playbackSelectAudio, WebBridgeCommands.playbackSelectQuality,
        WebBridgeCommands.playbackSetVolume, WebBridgeCommands.playbackToggleMute,
        WebBridgeCommands.playbackStop, WebBridgeCommands.playbackMinimise,
        WebBridgeCommands.playbackExpand, WebBridgeCommands.playbackTogglePictureInPicture,
        WebBridgeCommands.playbackRetry, WebBridgeCommands.playbackRestoreQuality
    ]

    func handlePlaybackCommand(_ command: String, _ payload: [String: WebJSON]?) async throws -> WebJSON? {
        if Self.playbackTransportCommands.contains(command) {
            try handlePlaybackTransport(command, payload: payload)
            return nil
        }
        if try await handlePlaybackStartCommand(command, payload) {
            return nil
        }
        if let settings = try handleTiming(command, payload) { return settings }
        if let settings = try handleDockProgress(command, payload) { return settings }
        if let settings = try handlePhoneRemote(command, payload) { return settings }
        return try await handlePlaybackPreferenceCommand(command, payload)
    }

    /// `playback.startItem`, `playback.startSeries`, `playback.answerResume`
    /// and `playback.dismissResume`: the playback start commands. Answers
    /// false when `command` is not one of them.
    private func handlePlaybackStartCommand(
        _ command: String, _ payload: [String: WebJSON]?
    ) async throws -> Bool {
        switch command {
        case WebBridgeCommands.playbackStartItem:
            try await handleStartItem(payload)
        case WebBridgeCommands.playbackStartSeries:
            try await handleStartSeries(payload)
        case WebBridgeCommands.playbackAnswerResume:
            try await handleAnswerResume(payload)
        case WebBridgeCommands.playbackDismissResume:
            _ = try Self.validateObject(payload, allowed: [])
            resumePrompt = nil
        default:
            return false
        }
        return true
    }

    /// Playback preferences which are synced to Silo through the documented
    /// settings contract, plus other Mac-local playback preferences.
    private func handlePlaybackPreferenceCommand(
        _ command: String, _ payload: [String: WebJSON]?
    ) async throws -> WebJSON {
        switch command {
        case WebBridgeCommands.playbackGetSubtitleAppearance:
            _ = try Self.validateObject(payload, allowed: [])
            return try await WebJSON.encode(syncSubtitleSettings())
        case WebBridgeCommands.playbackSetSubtitleAppearance, WebBridgeCommands.playbackResetSubtitleAppearance:
            let reset = command == WebBridgeCommands.playbackResetSubtitleAppearance
            let fields = try Self.requireObject(payload, allowed: reset ? ["setting"] : ["setting", "value"])
            guard let setting = SubtitleSetting(rawValue: try Self.stringField(fields, "setting")) else {
                throw WebBridgeError.invalidPayload("Unknown subtitle setting")
            }
            if !reset {
                guard let value = fields["value"] else { throw WebBridgeError.invalidPayload("Missing value") }
                try setting.validate(value)
            }
            return try await WebJSON.encode(syncSubtitleSettings(changing: setting, value: fields["value"]))

        case WebBridgeCommands.playbackGetVolume:
            _ = try Self.validateObject(payload, allowed: [])
            return .number(playback.audibleVolume)
        case WebBridgeCommands.playbackGetDownmix:
            _ = try Self.validateObject(payload, allowed: [])
            return try WebJSON.encode(WebEnabledPreference(enabled: PlayerDownmixStore().enabled))
        case WebBridgeCommands.playbackSetDownmix:
            return try WebJSON.encode(handleSetDownmix(payload))
        case WebBridgeCommands.playbackGetAudioSourceFilter:
            _ = try Self.validateObject(payload, allowed: [])
            return try WebJSON.encode(WebEnabledPreference(enabled: PlayerAudioSourceFilterStore().enabled))
        case WebBridgeCommands.playbackSetAudioSourceFilter:
            return try WebJSON.encode(handleSetAudioSourceFilter(payload))

        default:
            throw WebBridgeError(.unknownCommand, "unknown command \"\(command)\"")
        }
    }

    func syncSubtitleSettings(
        changing setting: SubtitleSetting? = nil, value: WebJSON? = nil
    ) async throws -> WebSubtitleAppearance {
        guard let home = homeModel else { throw WebBridgeError(.internalError, "No profile selected") }
        let previous = subtitleSync
        let task = Task {
            _ = await previous?.result
            guard let scope = await home.scope(), homeModel === home else { throw CancellationError() }
            let result = try await HomeClient().subtitleSettings(scope, changing: setting, value: value)
            guard homeModel === home else { throw CancellationError() }
            let store = OfflinePlaybackPreferencesStore()
            var preferences = store.load(
                serverURL: scope.baseURL.absoluteString, profileID: scope.profileID)
                ?? OfflinePlaybackPreferences()
            preferences.subtitleAppearance = result
            store.save(
                preferences, serverURL: scope.baseURL.absoluteString, profileID: scope.profileID)
            SubtitleAppearance.shared.apply(result)
            return result
        }
        subtitleSync = task
        return try await task.value
    }

    /// Writes the Mac-local "downmix to stereo" preference. The answer echoes
    /// the stored value, so the Settings screen can settle on it.
    func handleSetDownmix(_ payload: [String: WebJSON]?) throws -> WebEnabledPreference {
        let fields = try Self.requireObject(payload, allowed: ["enabled"])
        let enabled = try Self.boolField(fields, "enabled")
        let store = PlayerDownmixStore()
        store.save(enabled: enabled)
        return WebEnabledPreference(enabled: store.enabled)
    }

    /// Writes the Mac-local "audio source filter" preference.
    func handleSetAudioSourceFilter(_ payload: [String: WebJSON]?) throws -> WebEnabledPreference {
        let fields = try Self.requireObject(payload, allowed: ["enabled"])
        let enabled = try Self.boolField(fields, "enabled")
        let store = PlayerAudioSourceFilterStore()
        store.save(enabled: enabled)
        return WebEnabledPreference(enabled: store.enabled)
    }
}
