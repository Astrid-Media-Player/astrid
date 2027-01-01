//
//  WebSessionController+Browsing.swift
//  Astrid
//
//  The browsing (home / library / browse / section / title / person), admin and
//  playback handlers for the session controller.
//

import AppKit
import Foundation
import Observation
import SwiftData

extension WebSessionController {

    // MARK: - Home / library / browse handlers

    func handleHomeLayout(_ payload: [String: WebJSON]?) async throws -> WebHomeState {
        let fields = try Self.requireObject(payload ?? [:], allowed: ["refresh"])
        let refresh = try optionalBool(fields, "refresh") == true
        guard let model = homeModel else { throw WebBridgeError(.internalError, "not on the home screen") }
        if refresh { model.invalidate() }
        await model.load()
        return homeState(model, reportRefreshFailure: refresh)
    }

    func handleLibraryList(_ payload: [String: WebJSON]?) async throws -> [WebLibrary] {
        _ = try Self.requireObject(payload, allowed: [])
        guard let model = homeModel else { throw WebBridgeError(.internalError, "not on the home screen") }
        await model.load()
        return model.libraries.map(WebFeatureMapper.library)
    }

    func handleLibraryPage(_ payload: [String: WebJSON]?) async throws -> WebLibraryState {
        let fields = try Self.requireObject(payload, allowed: ["libraryID", "refresh"])
        let libraryID = try Self.stringField(fields, "libraryID")
        let refresh = fields["refresh"]?.boolValue() == true
        guard let home = homeModel else { throw WebBridgeError(.internalError, "not on the home screen") }
        guard let library = await visibleLibrary(libraryID, in: home, refresh: refresh) else {
            if refresh { return Self.revokedLibraryState() }
            throw WebBridgeError.invalidPayload("no such library \"\(libraryID)\"")
        }
        if refresh, let model = await refreshedPage(.library(libraryID), at: \.libraryModels[libraryID]) {
            return libraryState(model)
        }
        let model: LibraryModel
        if let cached = libraryModels[libraryID] {
            model = cached
        } else {
            model = LibraryModel(
                client: HomeClient(),
                baseURL: home.baseURL,
                library: library,
                scope: { [home] in await home.scope() },
                posterWidth: { [home] in home.posterWidth() }
            )
            libraryModels[libraryID] = model
        }
        await model.load()
        announceIfStale(.library(libraryID), libraryID: libraryID)
        return libraryState(model)
    }

    func handleBrowseGrid(_ payload: [String: WebJSON]?) async throws -> WebBrowseGridState {
        let fields = try Self.requireObject(payload, allowed: ["kind", "more", "refresh"])
        let kindRaw = try Self.stringField(fields, "kind")
        guard kindRaw == "watchlist" || kindRaw == "favorites" || kindRaw == "history" || kindRaw == "forYou" else {
            throw WebBridgeError.invalidPayload("\"kind\" must be \"watchlist\", \"favorites\", \"history\" or \"forYou\"")
        }
        guard let home = homeModel else { throw WebBridgeError(.internalError, "not on the home screen") }
        let refresh = fields["refresh"]?.boolValue() == true
        if kindRaw == "forYou" { return await forYouGrid(home, refresh: refresh) }
        if refresh, let model = await refreshedPage(.browse(kindRaw), at: \.browseModels[kindRaw]) {
            return browseState(model)
        }
        let kind: BrowseKind
        switch kindRaw {
        case "watchlist": kind = .watchlist
        case "favorites": kind = .favorites
        default: kind = .history
        }
        let model: BrowseGridModel
        if let cached = browseModels[kindRaw] {
            model = cached
        } else {
            model = BrowseGridModel(
                client: HomeClient(),
                kind: kind,
                scope: { [home] in await home.scope() },
                posterWidth: { [home] in home.posterWidth() }
            )
            browseModels[kindRaw] = model
        }
        // Reopening History must pick up entries hidden since the last visit.
        if kind == .history, fields["more"]?.boolValue() != true, model.loading == .loaded {
            await model.reload()
        } else if case .loaded = model.loading {
            await model.loadMoreIfNeeded()
        } else {
            await model.load()
        }
        announceIfStale(.browse(kindRaw))
        return browseState(model)
    }

    private func forYouGrid(_ home: HomeModel, refresh: Bool) async -> WebBrowseGridState {
        if refresh, let model = await refreshedPage(.forYou, at: \.forYouModel) { return forYouState(model) }
        let model: ForYouModel
        if let cached = forYouModel {
            model = cached
        } else {
            model = ForYouModel(
                client: HomeClient(),
                scope: { [home] in await home.scope() },
                posterWidth: { [home] in home.posterWidth() }
            )
            forYouModel = model
        }
        await model.load()
        announceIfStale(.forYou)
        return forYouState(model)
    }

    func handleSectionItems(_ payload: [String: WebJSON]?) async throws -> WebSectionBrowserState {
        let fields = try Self.requireObject(payload, allowed: ["sectionID", "scope", "libraryID", "title", "refresh"])
        let sectionID = try Self.stringField(fields, "sectionID")
        let scopeRaw = try Self.stringField(fields, "scope")
        let libraryID = fields["libraryID"]?.stringValue
        let title = fields["title"]?.stringValue ?? ""
        let location: SectionLocation
        switch scopeRaw {
        case "library":
            guard let libraryID else {
                throw WebBridgeError.invalidPayload("\"libraryID\" is required for a library section")
            }
            location = .library(sectionID, in: libraryID)
        default:
            location = .home(sectionID)
        }
        guard let home = homeModel else { throw WebBridgeError(.internalError, "not on the home screen") }
        let key = "\(scopeRaw)/\(libraryID ?? "-")/\(sectionID)"
        if fields["refresh"]?.boolValue() == true,
           let model = await refreshedPage(.section(key), at: \.sectionModels[key]) {
            return sectionState(model)
        }
        let model: SectionBrowserModel
        if let cached = sectionModels[key] {
            model = cached
        } else {
            model = SectionBrowserModel(
                client: HomeClient(),
                location: location,
                title: title,
                scope: { [home] in await home.scope() },
                posterWidth: { [home] in home.posterWidth() }
            )
            sectionModels[key] = model
        }
        if case .loaded = model.loading {
            await model.loadMoreIfNeeded()
        } else {
            await model.load()
        }
        announceIfStale(.section(key), libraryID: libraryID)
        return sectionState(model)
    }

    /// `section.more`: reads the next page of a "See all" list and answers
    /// the whole list (the model appends pages). The payload names the list
    /// the same way `section.items` does.
    func handleSectionMore(_ payload: [String: WebJSON]?) async throws -> WebSectionBrowserState {
        let fields = try Self.requireObject(payload, allowed: ["sectionID", "scope", "libraryID"])
        let sectionID = try Self.stringField(fields, "sectionID")
        let scopeRaw = try Self.stringField(fields, "scope")
        let libraryID = fields["libraryID"]?.stringValue
        let key = "\(scopeRaw)/\(libraryID ?? "-")/\(sectionID)"
        guard let model = sectionModels[key] else {
            throw WebBridgeError.invalidPayload("section not loaded")
        }
        await model.loadMoreIfNeeded()
        return sectionState(model)
    }

    // MARK: - Title detail / person handlers

    func handleTitleDetail(_ payload: [String: WebJSON]?) async throws -> WebTitleDetailState {
        let fields = try Self.requireObject(payload, allowed: ["itemID", "force"])
        let itemID = try Self.stringField(fields, "itemID")
        let force = fields["force"]?.boolValue() ?? false
        guard let home = homeModel else { throw WebBridgeError(.internalError, "not on the home screen") }
        let seasonsChanged = staleSeriesPages.remove(itemID) != nil
        let factsChanged = catalogSync.staleTitles.remove(itemID) != nil
        let model: TitleDetailModel
        if let cached = titleModels[itemID] {
            model = cached
            if force || factsChanged {
                // A quiet re-read of an already settled page (after a curation
                // write, a catalog event, or playback writing watch state): keep the page
                // on screen while its fresh facts land. The item, its seasons
                // and its episodes are re-read together, so the Play label,
                // watched flags and episode progress follow the server's
                // latest answer alongside the facts.
                if case .loaded = model.loading {
                    await model.refreshDetails()
                    if case .failed = model.loading { return titleState(model) }
                }
            }
        } else {
            model = TitleDetailModel(
                client: HomeClient(),
                itemID: itemID,
                scope: { [home] in await home.scope() },
                artworkWidths: {
                    let scale = NSScreen.main?.backingScaleFactor ?? 2
                    return TitleDetailModel.ArtworkWidths(
                        poster: Int((150 * scale).rounded()),
                        backdrop: Int((1800 * scale).rounded())
                    )
                }
            )
            titleModels[itemID] = model
        }
        await model.load()
        if seasonsChanged, !force, !factsChanged, model.detail?.isSeries == true {
            await model.refreshPlaybackState()
        }
        // The series' seasons and episodes follow the title itself. Wait for
        // them so the first loaded frame already has its seasons instead of
        // switching from the placeholder to a title-only page.
        if model.detail?.isSeries == true || model.detail?.isEpisode == true {
            while model.isLoadingSeasons || model.isLoadingEpisodes {
                try? await Task.sleep(nanoseconds: 5_000_000)
            }
        }
        return titleState(model)
    }

    func handleTitleActions(_ payload: [String: WebJSON]?) async throws -> WebTitleDetailState {
        let fields = try Self.requireObject(payload, allowed: ["itemID", "type", "value", "episodeID", "seasonID"])
        let itemID = try Self.stringField(fields, "itemID")
        let type = try Self.stringField(fields, "type")
        guard let model = titleModels[itemID] else {
            throw WebBridgeError.invalidPayload("title not loaded")
        }
        // What was asked for and, for a watchlist or favourites write, whether
        // the server accepted it: only a confirmed write propagates to the
        // other cached pages of the same item and drops a stale grid cache.
        let changes = try await applyTitleAction(type, fields: fields, itemID: itemID, to: model)
        if let change = changes.watchlist {
            propagateConfirmedWatchlist(
                itemID: change.itemID,
                inWatchlist: change.value,
                excluding: model
            )
            watchlistDidChange()
        }
        if let change = changes.favorite {
            propagateConfirmedFavorite(
                itemID: change.itemID,
                isFavorite: change.value,
                excluding: model
            )
            favoritesDidChange()
        }
        // Only the action reply carries feedback. Cached page reads must never replay it.
        let outcome: TitleDetailModel.Toast?
        if changes.includesToast {
            outcome = changes.toast
        } else {
            outcome = model.toast
            model.toast = nil
        }
        let toast = Self.titleActionAttempt(type, fields: fields, in: model)
            .flatMap { WebFeatureMapper.toast(outcome, for: $0) }
        return titleState(model, toast: toast)
    }

    /// A watchlist write for the acting profile was confirmed by the server:
    /// drop the cached watchlist grid so the next read lists the profile's
    /// current watchlist (a removed item is gone, an added one appears).
    func watchlistDidChange() {
        browseModels["watchlist"] = nil
    }

    /// A watchlist write answered the server for one item. Every other cached
    /// title page of that item takes the confirmed flag on now — an episode's
    /// own page and the series page listing it stay in step whichever one
    /// toggled it. The next visit to either model therefore opens on the same
    /// state and the next server read refreshes it from the source of truth.
    func propagateConfirmedWatchlist(
        itemID: String,
        inWatchlist: Bool,
        excluding origin: TitleDetailModel? = nil
    ) {
        for (_, cached) in titleModels where cached !== origin {
            // A cached episode page of this item, or a cached series page
            // whose season listing holds this episode, both carry the flag.
            if cached.detail?.id == itemID || cached.listsEpisode(itemID) {
                cached.applyConfirmedWatchlist(inWatchlist, itemID: itemID)
            }
        }
    }

    func handleTitlePlay(_ payload: [String: WebJSON]?) async throws -> WebTitleDetailState {
        let fields = try Self.requireObject(payload, allowed: [
            "itemID", "target", "seasonNumber", "episodeID", "fileID", "pinsFile", "audio", "subtitle", "source"
        ])
        let itemID = try Self.stringField(fields, "itemID")
        guard let model = titleModels[itemID] else {
            throw WebBridgeError.invalidPayload("title not loaded")
        }
        let target = fields["target"]?.stringValue ?? "primary"
        let preference = try playbackSourcePreference(fields["source"]?.stringValue)
        switch target {
        case "season":
            play(
                model.playResolution(forSeason: try Self.intField(fields, "seasonNumber")),
                itemID: itemID, preference: preference)
        case "episode":
            play(
                model.playResolution(forEpisode: try Self.stringField(fields, "episodeID")),
                itemID: itemID, preference: preference)
        default:
            if case .play(let plan) = model.playResolution {
                play(
                    plan, automaticStarts: 0,
                    tracks: try trackChoice(fields, itemID: itemID), preference: preference)
            } else if let resolution = model.playResolution {
                play(resolution, itemID: itemID, preference: preference)
            }
        }
        return titleState(model)
    }

    /// Runs a resolved Play press: starts the selection, or reports why there is
    /// nothing to play.
    func play(
        _ resolution: PlaybackResolution, itemID: String, preference: PlaybackSourcePreference = .automatic
    ) {
        switch resolution {
        case .play(let selection): play(selection, preference: preference)
        case .unavailable(let reason): emitPlaybackFailure(reason.help, itemID: itemID)
        }
    }

    func handlePersonDetail(_ payload: [String: WebJSON]?) async throws -> WebPersonState {
        let fields = try Self.requireObject(payload, allowed: ["personID", "name"])
        let personID = try Self.stringField(fields, "personID")
        let name = fields["name"]?.stringValue ?? ""
        guard let home = homeModel else { throw WebBridgeError(.internalError, "not on the home screen") }
        let model: PersonModel
        if let cached = personModels[personID] {
            model = cached
        } else {
            model = PersonModel(
                client: HomeClient(),
                personID: personID,
                knownName: name,
                scope: { [home] in await home.scope() }
            )
            personModels[personID] = model
        }
        if model.loading == .loaded || model.loading == .unavailable {
            await model.reload()
        } else {
            await model.load()
        }
        return personState(model)
    }

    // MARK: - Admin

    func handleOpenAdmin() throws {
        guard isActingAdministrator else {
            throw WebBridgeError(.internalError, "the server's admin page is available to the acting administrator")
        }
        guard let baseURL = savedServer?.baseURL else {
            throw WebBridgeError(.invalidURL, "no server to open the admin page for")
        }
        openExternal(SiloRequestURL.make(path: "/admin", baseURL: baseURL))
    }

    // MARK: - Playback transport

    // Transport dispatch is a one-case-per-command branch, irreducible without
    // a data structure the payload validation would make more complex.
    // swiftlint:disable:next cyclomatic_complexity function_body_length
    func handlePlaybackTransport(_ command: String, payload: [String: WebJSON]?) throws {
        // Validate first so malformed payloads are refused even when no player
        // session is active.
        switch command {
        case WebBridgeCommands.playbackPlay:
            _ = try Self.validateObject(payload, allowed: [])
            playback.model?.onPlay()
        case WebBridgeCommands.playbackPause:
            _ = try Self.validateObject(payload, allowed: [])
            playback.model?.onPause()
        case WebBridgeCommands.playbackToggle:
            _ = try Self.validateObject(payload, allowed: [])
            playback.model?.togglePlayback()
        case WebBridgeCommands.playbackSeek:
            let fields = try Self.requireObject(payload, allowed: ["positionSeconds"])
            let position = try Self.doubleField(fields, "positionSeconds")
            playback.model?.seek(toSourcePosition: position)
        case WebBridgeCommands.playbackSkip:
            let fields = try Self.requireObject(payload, allowed: ["seconds"])
            let seconds = try Self.doubleField(fields, "seconds")
            playback.model?.skip(by: seconds)
        case WebBridgeCommands.playbackSelectSubtitle:
            let fields = try Self.requireObject(payload, allowed: ["trackID"])
            let trackID = fields["trackID"]?.stringValue
            guard let model = playback.model else { return }
            let track: SubtitleTrack?
            if let trackID, !trackID.isEmpty {
                track = model.subtitleChoices.first(where: { $0.track.trackID == trackID })?.track
            } else {
                track = nil
            }
            model.select(subtitle: track)
        case WebBridgeCommands.playbackSelectAudio:
            let fields = try Self.requireObject(payload, allowed: ["id", "index"])
            let id = try Self.stringField(fields, "id")
            let index = try Self.intField(fields, "index")
            playback.model?.select(audio: TrackIdentity(id: id, index: index))
        case WebBridgeCommands.playbackSelectQuality:
            let fields = try Self.requireObject(payload, allowed: ["label"])
            let label = try Self.stringField(fields, "label")
            playback.model?.select(quality: label)
        case WebBridgeCommands.playbackSetVolume:
            let fields = try Self.requireObject(payload, allowed: ["volume"])
            let volume = try Self.doubleField(fields, "volume")
            guard (0...1).contains(volume) else {
                throw WebBridgeError.invalidPayload("Volume must be between 0 and 1")
            }
            playback.setVolume(volume)
        case WebBridgeCommands.playbackToggleMute:
            _ = try Self.validateObject(payload, allowed: [])
            playback.model?.toggleMute()
        case WebBridgeCommands.playbackStop:
            _ = try Self.validateObject(payload, allowed: [])
            playback.stop()
        case WebBridgeCommands.playbackMinimise:
            _ = try Self.validateObject(payload, allowed: [])
            playback.minimise()
        case WebBridgeCommands.playbackExpand:
            _ = try Self.validateObject(payload, allowed: [])
            playback.expand()
        case WebBridgeCommands.playbackTogglePictureInPicture:
            _ = try Self.validateObject(payload, allowed: [])
            playback.model?.togglePictureInPicture()
        case WebBridgeCommands.playbackRetry:
            _ = try Self.validateObject(payload, allowed: [])
            playback.model?.retry()
        case WebBridgeCommands.playbackRestoreQuality:
            _ = try Self.validateObject(payload, allowed: [])
            playback.model?.restoreQuality()
        default:
            throw WebBridgeError(.unknownCommand, "unknown playback command \"\(command)\"")
        }
    }
}
