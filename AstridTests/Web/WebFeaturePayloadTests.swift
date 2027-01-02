//
//  WebFeaturePayloadTests.swift
//  AstridTests
//
//  Serialization round-trips and wire-shape locks for the feature payloads the
//  session controller reports, mirroring Frontend/src/bridge/types.ts.
//

import Foundation
import Testing

@testable import Astrid

struct WebFeaturePayloadTests {
    @Test
    func settingsServerLimitsHouseholdProfilesToBranding() throws {
        let server = ServerDetails(
            baseURL: "https://example.com", name: "Home", address: "example.com", loginSubtitle: "Welcome",
            serverID: "srv", version: "1", apiMajor: 2, openAPIURL: "spec", apiDocsURL: "docs",
            manifestRevision: 3, definitionCount: 4, contractDigest: "digest"
        )
        for admin in [false, true] {
            let summary = try #require(server.settingsPayload(isPrimary: false, isAdministrator: admin))
            let data = try JSONEncoder().encode(summary)
            let fields = try JSONDecoder().decode([String: String].self, from: data)
            #expect(fields == ["name": "Home", "loginSubtitle": "Welcome"])
        }
        #expect(server.settingsPayload(isPrimary: true, isAdministrator: false) == nil)
        #expect(server.settingsPayload(isPrimary: true, isAdministrator: true)?.contractDigest == "digest")
    }

    // MARK: - Connection

    @Test
    func connectionStateUsesCamelCaseKeys() throws {
        let state = WebConnectionState(
            address: "192.168.1.20",
            transport: "auto",
            port: "",
            isConnecting: false,
            errorMessage: nil,
            transportNotice: .automaticHTTP,
            candidates: ["http://192.168.1.20:8090"],
            attempts: [.init(address: "http://192.168.1.20:8090", outcome: "connected", summary: "Connected")],
            connectedServer: .init(baseURL: "http://192.168.1.20:8090", serverID: "deployment-1", needsSetup: false, isEncrypted: false)
        )
        let object = try Self.asObject(Self.encode(state))
        // Optional nil fields are omitted from JSON, so compare the keys that
        // are actually encoded.
        #expect(Set(object.keys) == [
            "schema", "address", "transport", "port", "isConnecting",
            "transportNotice", "candidates", "attempts", "connectedServer", "hasSavedServers", "errorFields"
        ])
        #expect(object["schema"] as? String == "connection.state.v1")
        #expect(object["transportNotice"] as? String == "automaticHTTP")
        let attempt = (object["attempts"] as? [[String: Any]])?.first
        #expect(attempt?["address"] as? String == "http://192.168.1.20:8090")
        #expect(attempt?["outcome"] as? String == "connected")
        #expect(attempt?["summary"] as? String == "Connected")
    }

    // MARK: - Sign-in

    @Test
    func signInStateRoundTrips() throws {
        let state = WebSignInState(
            stage: "ready",
            providers: [.init(id: "sso", displayName: "SSO", iconURL: "http://silo.local/icon.png")],
            passwordLoginAvailable: false,
            nativeSignInServed: true,
            notes: [.init(id: "password-sign-in-disabled", text: "Passwords are disabled.")],
            errorMessage: nil,
            signedInAccount: nil
        )
        let decoded = try Self.roundTrip(state)
        #expect(decoded == state)
    }

    // MARK: - Profiles

    @Test
    func profilePickerStateRoundTrips() throws {
        let state = WebProfilePickerState(
            stage: "choosing",
            accountName: "sam",
            profiles: [.init(id: "p1", name: "Sam", hasPIN: true, isChild: false, isPrimary: true, avatarURL: nil)],
            unlockingProfileID: nil,
            pinLength: 4,
            pinRejected: false,
            isCheckingPIN: false,
            isSigningOut: false,
            errorMessage: nil,
            restoredProfileNotice: nil,
            selected: nil
        )
        let decoded = try Self.roundTrip(state)
        #expect(decoded == state)
    }

    // MARK: - Catalog card

    @Test
    func catalogCardUsesCamelCaseKeys() throws {
        let card = WebCatalogCard(
            id: "item-1",
            kind: "movie",
            title: "The Movie",
            seriesTitle: nil,
            seriesID: nil,
            year: 2024,
            overview: "",
            genres: ["Drama"],
            posterURL: "http://silo.local/poster.jpg",
            backdropURL: nil,
            positionSeconds: nil,
            durationSeconds: nil,
            progressUpdatedAt: nil,
            itemSource: nil,
            episodeNumber: nil,
            seasonNumber: nil,
            userState: .init(played: false, isFavorite: false, inWatchlist: true),
            headline: "The Movie",
            subtitle: nil,
            progress: nil,
            isDirectlyPlayable: true,
            isSeries: false,
            isTelevision: false,
            isPlayable: true,
            isWatched: false,
            isInWatchlist: true,
            status: "pending",
            playContentID: "episode:show-s01e02",
            posterIsEpisodeStill: true,
            backdropIsEpisodeStill: false,
            isInProgress: true
        )
        let object = try Self.asObject(Self.encode(card))
        #expect(object["itemID"] == nil) // id stays `id`
        #expect(object["id"] as? String == "item-1")
        #expect(object["isDirectlyPlayable"] as? Bool == true)
        #expect(object["isTelevision"] as? Bool == false)
        // The per-item metadata match state (Silo `CatalogItem.status`) rides
        // on the card so the poster can show its per-item loading treatment.
        #expect(object["status"] as? String == "pending")
        #expect(object["playContentID"] as? String == "episode:show-s01e02")
        #expect(object["posterIsEpisodeStill"] as? Bool == true)
        #expect(object["backdropIsEpisodeStill"] as? Bool == false)
        #expect(object["isInProgress"] as? Bool == true)
        let userState = object["userState"] as? [String: Any]
        #expect(userState.map { Set($0.keys) } == Set(["played", "isFavorite", "inWatchlist"]))
        #expect(try Self.roundTrip(card) == card)
    }

    @Test
    func artworkChangedPayloadUsesCamelCaseKeysAndRoundTrips() throws {
        let payload = WebArtworkChangedPayload(
            itemID: "movie:heat",
            posterURL: "/api/v2/artwork/poster.jpg?astridArtworkRevision=1",
            backdropURL: nil,
            stillURL: nil,
            revision: 1,
            slot: "poster"
        )
        let object = try Self.asObject(Self.encode(payload))
        #expect(object["schema"] as? String == "catalog.artworkChanged.v1")
        #expect(object["itemID"] as? String == "movie:heat")
        #expect(object["posterURL"] as? String == "/api/v2/artwork/poster.jpg?astridArtworkRevision=1")
        #expect(object["revision"] as? Int == 1)
        #expect(object["slot"] as? String == "poster")
        // Optional absent slots are omitted rather than sent as null.
        #expect(object["backdropURL"] == nil)
        #expect(object["stillURL"] == nil)
        let decoded = try Self.roundTrip(payload)
        #expect(decoded == payload)
    }

    // MARK: - Title detail

    @Test
    func titleDetailStateRoundTrips() throws {
        let state = WebTitleDetailState(
            loading: .loaded,
            failure: nil,
            itemID: "item-1",
            detail: nil,
            seasons: [],
            episodesBySeason: [:],
            isLoadingSeasons: false,
            isLoadingEpisodes: false,
            isLoadingCast: false,
            similar: [],
            isApplyingAction: false,
            toast: nil
        )
        let decoded = try Self.roundTrip(state)
        #expect(decoded == state)
    }

    @Test
    func titleDetailStateCarriesTheCastLoadingFlag() throws {
        let state = WebTitleDetailState(
            loading: .loaded,
            failure: nil,
            itemID: "item-1",
            detail: nil,
            seasons: [],
            episodesBySeason: [:],
            isLoadingSeasons: false,
            isLoadingEpisodes: false,
            isLoadingCast: true,
            similar: [],
            isApplyingAction: false,
            toast: nil
        )
        let object = try Self.asObject(Self.encode(state))
        #expect(object["isLoadingCast"] as? Bool == true)
        #expect(try Self.roundTrip(state).isLoadingCast == true)
    }

    // MARK: - Playback lifecycle

    @Test
    func resumePromptSerializes() throws {
        let prompt = WebResumePrompt(itemID: "item-1", title: "The Movie", positionSeconds: 42.5)
        let object = try Self.asObject(Self.encode(prompt))
        #expect(object["schema"] as? String == "playback.resume.v1")
        #expect(object["positionSeconds"] as? Double == 42.5)
    }

    @Test
    func playbackFailureSerializes() throws {
        let failure = WebPlaybackFailure(message: "Playback could not start.")
        let object = try Self.asObject(Self.encode(failure))
        #expect(object["schema"] as? String == "playback.failure.v1")
        #expect(object["message"] as? String == "Playback could not start.")
    }

    @Test
    func navigationSerializes() throws {
        let navigation = WebNavigation(itemID: "item-1")
        let object = try Self.asObject(Self.encode(navigation))
        #expect(object["schema"] as? String == "navigation.v1")
        #expect(object["itemID"] as? String == "item-1")
    }

    // MARK: - Search

    @Test
    func searchStateRoundTripsWithCamelCaseKeys() throws {
        let state = WebSearchState(
            query: "heat",
            scope: "video_with_episodes",
            loading: .loaded,
            failure: nil,
            items: [],
            people: [.init(id: "p1", name: "Michael Mann", photoURL: nil)],
            total: 3,
            totalExact: true,
            hasMore: true,
            isLoadingMore: false
        )
        let object = try Self.asObject(Self.encode(state))
        #expect(object["schema"] as? String == "search.state.v1")
        #expect(object["query"] as? String == "heat")
        #expect(object["totalExact"] as? Bool == true)
        // Non-optional flags are always present; nil optionals are omitted.
        #expect(Set(object.keys) == [
            "schema", "query", "scope", "loading", "items", "people",
            "total", "totalExact", "hasMore", "isLoadingMore", "semanticUsed", "offersFacets"
        ])
        let decoded = try Self.roundTrip(state)
        #expect(decoded == state)
    }

    @Test
    func searchSuggestionsRoundTrip() throws {
        let suggestions = WebSearchSuggestions(
            scopes: [.init(id: "video_with_episodes", title: "All")],
            scopesAvailable: true,
            topResults: [],
            people: []
        )
        let object = try Self.asObject(Self.encode(suggestions))
        #expect(object["schema"] as? String == "search.suggestions.v1")
        #expect(object["scopesAvailable"] as? Bool == true)
        let decoded = try Self.roundTrip(suggestions)
        #expect(decoded == suggestions)
    }

    // MARK: - Home

    /// `home.layout` carries `librariesLoaded`: whether `libraries` is the
    /// server's complete list. The sidebar arrangement may only be pruned
    /// against a loaded list, so a failed library read must say so instead of
    /// looking like an empty profile.
    @Test
    func homeStateRoundTripsWithLibrariesLoaded() throws {
        let state = WebHomeState(
            loading: .loaded,
            failure: nil,
            profile: nil,
            accountName: "laura",
            libraries: [],
            librariesLoaded: false,
            rows: []
        )
        let object = try Self.asObject(Self.encode(state))
        #expect(object["schema"] as? String == "home.state.v1")
        #expect(object["librariesLoaded"] as? Bool == false)
        #expect(Set(object.keys).contains("librariesLoaded"))
        let decoded = try Self.roundTrip(state)
        #expect(decoded == state)
        #expect(decoded.librariesLoaded == false)
    }

    // MARK: - Helpers

    private static func encode<T: Encodable>(_ value: T) throws -> Data {
        try JSONEncoder().encode(value)
    }

    private static func asObject(_ data: Data) throws -> [String: Any] {
        let object = try JSONSerialization.jsonObject(with: data)
        return object as? [String: Any] ?? [:]
    }

    private static func roundTrip<T: Codable & Equatable>(_ value: T) throws -> T {
        let data = try JSONEncoder().encode(value)
        return try JSONDecoder().decode(T.self, from: data)
    }
}
