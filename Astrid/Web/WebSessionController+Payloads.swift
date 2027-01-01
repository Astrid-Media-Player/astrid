//
//  WebSessionController+Payloads.swift
//  Astrid
//
//  The snapshot payload builders for the session controller. Kept apart from
//  the core so each file stays a focused, lintable size.
//

import AppKit
import Foundation
import Observation
import SwiftData

extension WebSessionController {

    // MARK: - Payload builders

    func connectionState(_ model: ServerConnectionModel) -> WebConnectionState {
        let connected: WebConnectedServer?
        if let verified = model.connectedServer {
            connected = WebConnectedServer(
                baseURL: verified.address.displayString,
                serverID: verified.serverID,
                needsSetup: verified.needsSetup,
                isEncrypted: verified.address.isEncrypted
            )
        } else {
            connected = nil
        }
        var state = WebConnectionState(
            address: model.input.address,
            transport: model.input.transport.rawValue,
            port: model.input.port,
            isConnecting: model.isConnecting,
            errorMessage: model.errorMessage,
            transportWarning: model.transportWarning,
            candidates: model.candidateURLs.map(\.absoluteString),
            attempts: model.attempts.map { attempt in
                WebConnectionAttempt(
                    address: attempt.address.absoluteString,
                    outcome: Self.outcome(attempt.outcome),
                    summary: attempt.summary
                )
            },
            connectedServer: connected
        )
        state.hasSavedServers = readSavedServer() != nil
        state.errorFields = model.inputFailure?.fields ?? []
        return state
    }

    static func outcome(_ outcome: ConnectionAttempt.Outcome) -> String {
        switch outcome {
        case .notTried: "notTried"
        case .connected: "connected"
        case .skipped: "skipped"
        case .refused: "refused"
        case .failed: "failed"
        }
    }

    static func signInState(_ model: SignInModel) -> WebSignInState {
        let stage: String
        switch model.stage {
        case .loading: stage = "loading"
        case .ready: stage = "ready"
        case .waiting: stage = "waiting"
        case .signedIn: stage = "signedIn"
        }
        let providers = (model.offer?.providers ?? []).map { provider in
            WebSignInProvider(
                id: provider.id,
                displayName: provider.displayName,
                iconURL: provider.resolvedIconURL(against: model.baseURL)?.absoluteString
            )
        }
        let account: WebSignedInAccount?
        if let signed = model.signedInAccount {
            let providerName: String
            if case .signedIn(let session) = model.stage {
                providerName = session.provider.displayName
            } else {
                providerName = ""
            }
            account = WebSignedInAccount(
                id: signed.id,
                username: signed.username,
                email: signed.email,
                isAdministrator: signed.isAdministrator,
                providerName: providerName
            )
        } else {
            account = nil
        }
        var state = WebSignInState(
            stage: stage,
            providers: providers,
            passwordLoginAvailable: model.offer?.passwordLoginAvailable ?? false,
            nativeSignInServed: model.offer?.nativeSignInServed ?? false,
            notes: Self.signInNotes(model.offer).map { WebSignInNote(id: $0.id, text: $0.text) },
            errorMessage: model.errorMessage,
            signedInAccount: account
        )
        state.deviceAvailable = model.offer?.device?.available == true
        state.devicePrompt = model.devicePrompt
        state.credentialProviders = (model.offer?.credentialProviders ?? []).map {
            WebSignInProvider(id: $0.id, displayName: $0.displayName, iconURL: nil)
        }
        state.passwordResetAvailable = model.offer?.passwordResetAvailable == true
        state.activity = model.activity
        state.errorFields = model.inputFailure?.fields ?? []
        state.previousUsername = model.previousUsername
        return state
    }

    static func signInNotes(_ offer: SignInFlow.Offer?) -> [Note] {
        guard let offer else { return [] }
        var notes: [Note] = []
        let hasSSO = !offer.providers.isEmpty
        let mentionsLocalAccount = offer.providers.contains { $0.id.lowercased() == "local" }
        if hasSSO, !offer.passwordLoginAvailable, !mentionsLocalAccount {
            notes.append(Note(id: "password-sign-in-disabled",
                              text: L10n.string("This server doesn't use passwords to sign in.")))
        }
        if hasSSO, !offer.nativeSignInServed {
            notes.append(Note(id: "no-native-handoff",
                              text: L10n.string("This server can only sign you in through its web page. "
                                                  + "Ask your server admin to update Silo.")))
        }
        return notes
    }

    struct Note: Equatable {
        let id: String
        let text: String
    }

    /// Which profile the session is signed in as while the picker is showing:
    /// the chosen one on the selected stage, else the profile being left from
    /// `profile.switch` (the picker's quiet "Signed in" cue).
    private func activeProfileID(for model: ProfilePickerModel) -> String? {
        if case .selected(let profile) = model.stage { return profile.id }
        return model.activeProfileID
    }

    func profileState(_ model: ProfilePickerModel) -> WebProfilePickerState {
        let stage: String
        switch model.stage {
        case .loading: stage = "loading"
        case .choosing: stage = "choosing"
        case .selected: stage = "selected"
        }
        let selected: WebProfile?
        if case .selected(let profile) = model.stage {
            selected = WebFeatureMapper.profile(profile, baseURL: model.baseURL)
        } else {
            selected = nil
        }
        var state = WebProfilePickerState(
            stage: stage,
            accountName: model.accountName,
            profiles: model.profiles.map { WebFeatureMapper.profile($0, baseURL: model.baseURL) },
            maxProfiles: model.maxProfiles,
            canCreateProfile: model.canCreateProfile,
            listLoadFailed: model.listLoadFailed,
            isCreatingProfile: model.isCreatingProfile,
            isUpdatingProfile: model.isUpdatingProfile,
            profilePhotoCategories: (model.profilePhotoCatalog?.categories ?? []).map { category in
                WebProfilePhotoCategory(
                    id: category.id,
                    label: category.label,
                    presets: category.presets.map { preset in
                        WebProfilePhotoPreset(
                            id: preset.id,
                            label: preset.label,
                            url: Self.resolvedProfilePhotoPath(preset.url, baseURL: model.baseURL.absoluteString)
                        )
                    }
                )
            },
            activeProfileID: activeProfileID(for: model),
            managerPINProfileID: model.managerPINProfile?.id,
            managerPINRejected: model.managerPINRejected,
            isCheckingManagerPIN: model.isCheckingManagerPIN,
            unlockingProfileID: model.unlocking,
            pinLength: ProfilePickerModel.pinLength,
            pinRejected: model.pinRejected,
            isCheckingPIN: model.isCheckingPIN,
            isSigningOut: model.isSigningOut,
            errorMessage: model.errorMessage,
            restoredProfileNotice: model.restoredProfileNotice,
            selected: selected
        )
        state.errorFields = model.inputFailure?.fields ?? []
        return state
    }

    func homeState(_ model: HomeModel, reportRefreshFailure: Bool = false) -> WebHomeState {
        var failure: WebLoadFailure?
        if case .failed(let loadFailure) = model.loading {
            failure = WebLoadFailure(loadFailure)
            notePageFailure(loadFailure)
        } else if let refreshFailure = model.refreshFailure {
            notePageFailure(refreshFailure)
            if reportRefreshFailure { failure = WebLoadFailure(refreshFailure) }
        }
        return WebHomeState(
            loading: Self.loadingState(model.loading),
            failure: failure,
            profile: WebFeatureMapper.profile(model.profile, baseURL: model.baseURL),
            accountName: model.accountName,
            libraries: model.libraries.map(WebFeatureMapper.library),
            librariesLoaded: model.librariesLoaded,
            rows: model.rows.map {
                WebFeatureMapper.section(
                    $0, relatedDestination: relatedDestination(for: $0, in: model),
                    baseURL: model.baseURL)
            }
        )
    }

    func libraryState(_ model: LibraryModel) -> WebLibraryState {
        var failure: WebLoadFailure?
        if case .failed(let loadFailure) = model.loading {
            failure = WebLoadFailure(loadFailure)
            notePageFailure(loadFailure)
        }
        let groups = model.groups.map { group in
            WebLibraryGroup(
                group: String(group.group.rawValue),
                title: group.group.title,
                rows: group.rows.map {
                    WebFeatureMapper.section(
                        $0, relatedDestination: model.library.id, baseURL: model.baseURL)
                }
            )
        }
        return WebLibraryState(
            loading: Self.loadingState(model.loading),
            failure: failure,
            library: WebFeatureMapper.library(model.library),
            groups: groups
        )
    }

    func browseState(_ model: BrowseGridModel) -> WebBrowseGridState {
        var failure: WebLoadFailure?
        if case .failed(let loadFailure) = model.loading {
            failure = WebLoadFailure(loadFailure)
            notePageFailure(loadFailure)
        }
        let records: [String: WebWatchRecord] = Dictionary(
            uniqueKeysWithValues: model.watchRecords.map { key, record in
                (key, WebWatchRecord(
                    mediaItemID: record.mediaItemID,
                    watchedAt: record.watchedAt.map(Self.iso8601),
                    durationSeconds: record.durationSeconds,
                    completed: record.completed,
                    status: record.status,
                    whenLabel: record.whenLabel
                ))
            }
        )
        return WebBrowseGridState(
            kind: model.kind.wireName,
            loading: Self.loadingState(model.loading),
            failure: failure,
            // History cards describe watches and can outlive every media file.
            items: model.items.map {
                WebFeatureMapper.card($0, baseURL: artworkServerBaseURL, allowsPlayback: model.kind != .history)
            },
            watchRecords: records,
            hasMore: model.canLoadMore,
            isLoadingMore: model.isLoadingMore
        )
    }

    func forYouState(_ model: ForYouModel) -> WebBrowseGridState {
        var failure: WebLoadFailure?
        if case .failed(let loadFailure) = model.loading {
            failure = WebLoadFailure(loadFailure)
            notePageFailure(loadFailure)
        }
        return WebBrowseGridState(
            kind: "forYou",
            loading: Self.loadingState(model.loading),
            failure: failure,
            items: model.items.map { WebFeatureMapper.card($0, baseURL: artworkServerBaseURL) },
            watchRecords: [:],
            hasMore: false,
            isLoadingMore: false
        )
    }

    func sectionState(_ model: SectionBrowserModel) -> WebSectionBrowserState {
        var failure: WebLoadFailure?
        if case .failed(let loadFailure) = model.loading {
            failure = WebLoadFailure(loadFailure)
            notePageFailure(loadFailure)
        }
        return WebSectionBrowserState(
            loading: Self.loadingState(model.loading),
            failure: failure,
            title: model.title,
            items: model.items.map { WebFeatureMapper.card($0, baseURL: artworkServerBaseURL) },
            total: model.total,
            totalExact: model.totalExact,
            hasMore: model.canLoadMore,
            isLoadingMore: model.isLoadingMore,
            relatedLibraryID: relatedLibraryID(for: model.location)
        )
    }

    /// The sidebar destination a "See all" list belongs to: for a Home row
    /// that id (a library id, `forYou`, …), for a library row its library, and
    /// for a Home row naming no single destination nil (the sidebar then
    /// highlights Home). See `relatedDestination(for:)`.
    func relatedLibraryID(for location: SectionLocation) -> String? {
        if location.scope == .library, let libraryID = location.libraryID {
            return libraryID
        }
        guard let home = homeModel, let row = home.rows.first(where: { $0.id == location.sectionID }) else {
            return nil
        }
        return relatedDestination(for: row, in: home)
    }

    /// The sidebar id of the For You destination, reported through
    /// `relatedLibraryID` so the frontend highlights that nav item.
    nonisolated static let forYouDestination = "forYou"

    /// The sidebar destination id a Home row highlights: the For You page
    /// for a `recommended_for_you` row (or the keyed "Recommended for You"
    /// title) with no library filter, else its `library_id`, else the library
    /// of the media family its title or cards name. Nil for a mixed row.
    func relatedDestination(for row: HomeSection, in home: HomeModel) -> String? {
        if row.libraryID != nil {
            return row.libraryID
        }
        if WebFeatureMapper.isForYouSection(row) {
            return Self.forYouDestination
        }
        guard let family = WebFeatureMapper.mediaFamily(row) else { return nil }
        let wanted: Library.Kind = family == "movies" ? .movies : family == "tvShows" ? .tvShows : .other(family)
        return home.libraries.first { $0.kind == wanted }?.id
    }

    func titleState(_ model: TitleDetailModel, toast: WebToast? = nil) -> WebTitleDetailState {
        var failure: WebLoadFailure?
        if case .failed(let loadFailure) = model.loading {
            failure = WebLoadFailure(loadFailure)
            notePageFailure(loadFailure)
        }
        let detail: WebTitleDetailPayload?
        if let item = model.detail {
            detail = Self.titleDetail(item, model: model, baseURL: artworkServerBaseURL)
        } else {
            detail = nil
        }
        let episodesBySeason = Dictionary(
            uniqueKeysWithValues: model.episodesBySeason.map { number, list in
                (String(number), list.map { episode in
                    WebFeatureMapper.episode(
                        episode,
                        isFavorite: model.episodeFavorites[episode.id] ?? false,
                        inWatchlist: model.episodeWatchlist[episode.id] ?? false,
                        baseURL: artworkServerBaseURL)
                })
            }
        )
        return WebTitleDetailState(
            loading: Self.loadingState(model.loading),
            failure: failure,
            itemID: model.itemID,
            detail: detail,
            seasons: model.seasons.map {
                Self.season($0, model: model, baseURL: artworkServerBaseURL)
            },
            episodesBySeason: episodesBySeason,
            isLoadingSeasons: model.isLoadingSeasons,
            isLoadingEpisodes: model.isLoadingEpisodes,
            isLoadingCast: model.isCastPending,
            similar: model.similar.map { WebFeatureMapper.card($0, baseURL: artworkServerBaseURL) },
            isApplyingAction: model.isApplyingAction,
            toast: toast,
            watchedRevision: model.watchedRevision
        )
    }

    func personState(_ model: PersonModel) -> WebPersonState {
        var failure: WebLoadFailure?
        if case .failed(let loadFailure) = model.loading {
            failure = WebLoadFailure(loadFailure)
            notePageFailure(loadFailure)
        }
        let loading: WebLoadingState = switch model.loading {
        case .idle: .idle
        case .loading: .loading
        case .loaded: .loaded
        case .unavailable: .unavailable
        case .failed: .failed
        }
        let person: WebPerson?
        if let detail = model.person {
            person = WebPerson(
                id: detail.id,
                name: detail.name,
                biography: detail.biography,
                birthDate: detail.birthDate,
                birthplace: detail.birthplace,
                deathDate: detail.deathDate,
                photoURL: ArtworkURLResolver.displayString(
                    detail.photoURL, against: artworkServerBaseURL),
                lifeLine: detail.lifeLine,
                homepage: detail.homepage,
                imdbID: detail.imdbID,
                tmdbID: detail.tmdbID,
                tvdbID: detail.tvdbID
            )
        } else {
            person = nil
        }
        return WebPersonState(
            loading: loading,
            failure: failure,
            personID: model.personID,
            knownName: model.knownName,
            person: person,
            credits: model.credits.map {
                WebFeatureMapper.card($0, baseURL: artworkServerBaseURL)
            }
        )
    }

    static func iso8601(_ date: Date) -> String {
        date.iso8601Seconds
    }

}
