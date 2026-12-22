//
//  WebArtworkPayloadTests.swift
//  AstridTests
//
//  Every artwork field that crosses the bridge is resolved against the acting
//  server once, including a reverse-proxy path prefix. Absolute storage URLs
//  stay byte-for-byte.
//

import Foundation
import Testing

@testable import Astrid

@MainActor
struct ArtworkPayloadResolutionTests {
    private let base: URL = {
        guard let url = URL(string: "https://example.com/silo") else {
            fatalError("Invalid test base URL")
        }
        return url
    }()
    private let signed = "/api/v2/artwork/local/movies/heat/poster/w500.webp?exp=1&sig=abc_def"

    private func card(
        poster: String?, backdrop: String? = nil, id: String = "movie:heat"
    ) -> CatalogCard {
        CatalogCard(
            id: id, kind: "movie", title: "Heat", seriesTitle: nil, seriesID: nil,
            year: 1995, overview: "", genres: [],
            posterURL: poster.flatMap(URL.init(string:)),
            backdropURL: backdrop.flatMap(URL.init(string:)),
            positionSeconds: nil, durationSeconds: nil, progressUpdatedAt: nil,
            itemSource: nil, episodeNumber: nil, seasonNumber: nil, userState: nil)
    }

    private func model() -> TitleDetailModel {
        TitleDetailModel(
            client: HomeClient(session: SiloStubProtocol.session()),
            itemID: "movie:heat",
            scope: { nil },
            artworkWidths: { .init(poster: nil, backdrop: nil) })
    }

    @Test
    func catalogCardsResolveRelativePosterAndBackdropWithPrefix() {
        let payload = WebFeatureMapper.card(
            card(
                poster: signed,
                backdrop: "/api/v2/artwork/local/movies/heat/backdrop.webp?exp=2&sig=def"),
            baseURL: base)
        #expect(payload.posterURL == "https://example.com/silo" + signed)
        #expect(payload.backdropURL == "https://example.com/silo/api/v2/artwork/local/movies/heat/backdrop.webp?exp=2&sig=def")
    }

    @Test
    func catalogCardsKeepAbsoluteS3PresignedURLsVerbatim() {
        let raw = "https://t3.storage.dev/silo-server/public_data/heat/poster.webp"
            + "?X-Amz-Algorithm=AWS4-HMAC-SHA256&X-Amz-Signature=abc%2Bdef"
        let payload = WebFeatureMapper.card(card(poster: raw, backdrop: raw), baseURL: base)
        #expect(payload.posterURL == raw)
        #expect(payload.backdropURL == raw)
    }

    @Test
    func missingArtworkStaysNil() {
        let payload = WebFeatureMapper.card(card(poster: nil, backdrop: nil), baseURL: base)
        #expect(payload.posterURL == nil)
        #expect(payload.backdropURL == nil)
        let invalid = WebFeatureMapper.card(card(poster: "", backdrop: "file:///etc/passwd"), baseURL: base)
        #expect(invalid.posterURL == nil)
        #expect(invalid.backdropURL == nil)
    }

    @Test
    @MainActor
    func titleDetailResolvesPosterBackdropLogoAndCastPhoto() {
        var detail = TitleDetail(
            id: "movie:heat", kind: "movie", title: "Heat", overview: "", tagline: "",
            genres: [],
            backdropURL: URL(string: "/api/v2/artwork/local/movies/heat/backdrop.webp?exp=1&sig=b"),
            posterURL: URL(string: signed),
            runtimeMinutes: 170, year: 1995, contentRating: "R",
            seasonCount: nil, episodeCount: nil, airDate: "", showStatus: "",
            seasonNumber: nil, episodeNumber: nil, seriesID: nil, seriesTitle: "",
            cast: [CastMember(
                name: "Al Pacino", character: "Vincent", order: 1,
                photoURL: URL(string: "/api/v2/artwork/local/people/1/photo.webp?exp=1&sig=p"),
                personID: "person:1")])
        detail.logoURL = URL(string: "/api/v2/artwork/local/movies/heat/logo.webp?exp=1&sig=l")

        let payload = WebSessionController.titleDetail(detail, model: model(), baseURL: base)
        #expect(payload.posterURL == "https://example.com/silo" + signed)
        #expect(payload.backdropURL == "https://example.com/silo/api/v2/artwork/local/movies/heat/backdrop.webp?exp=1&sig=b")
        #expect(payload.logoURL == "https://example.com/silo/api/v2/artwork/local/movies/heat/logo.webp?exp=1&sig=l")
        #expect(payload.cast.first?.photoURL
            == "https://example.com/silo/api/v2/artwork/local/people/1/photo.webp?exp=1&sig=p")
    }

    @Test
    @MainActor
    func seasonPosterAndEpisodeStillResolve() {
        let season = SeasonSummary(
            id: "s1", seasonNumber: 1, title: "Season 1", episodeCount: 2,
            airDate: "", overview: "",
            posterURL: URL(string: "/api/v2/artwork/local/tv/show/s1/poster.webp?exp=1&sig=s"))
        let seasonPayload = WebSessionController.season(season, model: model(), baseURL: base)
        #expect(seasonPayload.posterURL
            == "https://example.com/silo/api/v2/artwork/local/tv/show/s1/poster.webp?exp=1&sig=s")

        let episode = EpisodeSummary(
            id: "episode:s01e01", seasonNumber: 1, episodeNumber: 1, episodeNumberEnd: nil,
            title: "Pilot", overview: "", runtimeMinutes: 50, airDate: "",
            stillURL: URL(string: "/api/v2/artwork/local/tv/show/s01e01/still.webp?exp=1&sig=e"),
            hasReadableFile: true, progress: nil)
        let episodePayload = WebFeatureMapper.episode(episode, baseURL: base)
        #expect(episodePayload.stillURL
            == "https://example.com/silo/api/v2/artwork/local/tv/show/s01e01/still.webp?exp=1&sig=e")
    }

    @Test
    @MainActor
    func contentPreferenceFieldsCrossTheMappers() throws {
        var detail = TitleDetail(
            id: "movie:heat", kind: "movie", title: "Heat", overview: "", tagline: "",
            genres: [], backdropURL: nil, posterURL: nil, runtimeMinutes: 170, year: 1995,
            contentRating: "R", seasonCount: nil, episodeCount: nil, airDate: "",
            showStatus: "", seasonNumber: nil, episodeNumber: nil, seriesID: nil,
            seriesTitle: "", cast: [])
        detail.advisoryAge = 13
        detail.advisorySource = "commonsense"
        detail.posterIsEpisodeStill = false
        detail.backdropIsEpisodeStill = true
        let titlePayload = WebSessionController.titleDetail(detail, model: model(), baseURL: base)
        #expect(titlePayload.advisoryAge == 13)
        #expect(titlePayload.advisorySource == "commonsense")
        #expect(titlePayload.posterIsEpisodeStill == false)
        #expect(titlePayload.backdropIsEpisodeStill == true)

        var episode = EpisodeSummary(
            id: "episode:show-s01e01", seasonNumber: 1, episodeNumber: 1, episodeNumberEnd: nil,
            title: "Pilot", overview: "", runtimeMinutes: 50, airDate: "", stillURL: nil,
            hasReadableFile: true, progress: nil)
        episode.stillIsEpisodeStill = true
        #expect(WebFeatureMapper.episode(episode, baseURL: base).stillIsEpisodeStill == true)

        let card = CatalogCard(
            id: "episode:show-s01e01", kind: "episode", title: "Pilot", seriesTitle: "Show",
            seriesID: "series:show", year: nil, overview: "", genres: [], posterURL: nil,
            backdropURL: nil, positionSeconds: 0, durationSeconds: 2700, progressUpdatedAt: nil,
            itemSource: "in_progress", episodeNumber: 1, seasonNumber: 1, userState: nil,
            posterIsEpisodeStill: true, backdropIsEpisodeStill: false)
        let cardPayload = WebFeatureMapper.card(card, baseURL: base)
        #expect(cardPayload.posterIsEpisodeStill == true)
        #expect(cardPayload.backdropIsEpisodeStill == false)
        #expect(cardPayload.isInProgress == true)
        let item = WebCollectionMapper.item(card, canRemove: true, baseURL: base)
        #expect(item.posterIsEpisodeStill == true)
        #expect(item.positionSeconds == 0)
        #expect(item.isInProgress == true)
        let result = WebCollectionMapper.searchResult(card, baseURL: base)
        #expect(result.posterIsEpisodeStill == true)
        #expect(result.positionSeconds == 0)
        #expect(result.isInProgress == true)
    }

    @Test
    func collectionsAndLibraryCardsResolvePosters() throws {
        let collection = PersonalCollection(
            id: "c1", profileID: "p1", creatorProfileID: "p1", name: "Favourites",
            posterURL: "/api/v2/images/collections/c1/poster?exp=1&sig=c")
        let mapped = WebCollectionMapper.collection(
            collection, actingProfileID: "p1", baseURL: base)
        #expect(mapped.posterURL
            == "https://example.com/silo/api/v2/images/collections/c1/poster?exp=1&sig=c")

        let item = WebCollectionMapper.item(
            card(poster: signed), canRemove: true, baseURL: base)
        #expect(item.posterURL == "https://example.com/silo" + signed)

        let libraryJSON = Data("""
        {"id":"c2","title":"Server","poster_url":"\(signed)","item_count":2,"creator_profile_id":null}
        """.utf8)
        let libraryCard = try JSONDecoder().decode(LibraryCollectionCard.self, from: libraryJSON)
        let mappedLibrary = WebSessionController.libraryCollectionCard(
            libraryCard, baseURL: base)
        #expect(mappedLibrary.posterURL == "https://example.com/silo" + signed)
    }

    @Test
    func calendarEventsResolvePosterPaths() throws {
        let json = #"""
        {"events":[{"date":"2026-03-27","items":[{
          "content_id":"episode:x","type":"episode","title":"T","watched":false,"badges":[],
          "poster_url":"/api/v2/artwork/local/tv/show/poster.webp?exp=1&sig=k"
        }]}]}
        """#
        let calendar = try JSONDecoder().decode(ReleaseCalendar.self, from: Data(json.utf8))
        let resolved = calendar.resolvingArtwork(against: base)
        #expect(resolved.events.first?.items.first?.posterURL
            == "https://example.com/silo/api/v2/artwork/local/tv/show/poster.webp?exp=1&sig=k")
    }

    @Test
    func profileAndProviderAvatarsResolveAgainstServerBase() throws {
        let profileJSON = Data((
            #"{"id":"p1","name":"Sam","avatar_url":"/profile-avatars/farm-cow.png","#
                + #""has_pin":false,"is_child":false,"is_primary":true}"#).utf8)
        let profile = try JSONDecoder().decode(AccountProfile.self, from: profileJSON)
        #expect(profile.resolvedProfilePhotoURL(against: base)?.absoluteString
            == "https://example.com/silo/profile-avatars/farm-cow.png")

        let providerJSON = Data((
            #"{"id":"plex","display_name":"Plex","mode":"oauth","#
                + #""icon_url":"/api/v2/plugin-content/plugin-assets/2/icon.png","default":true}"#).utf8)
        let provider = try JSONDecoder().decode(SignInProvider.self, from: providerJSON)
        #expect(provider.resolvedIconURL(against: base)?.absoluteString
            == "https://example.com/silo/api/v2/plugin-content/plugin-assets/2/icon.png")

        #expect(WebSessionController.resolvedProfilePhotoPath(
            "/profile-avatars/farm-cow.png", baseURL: base.absoluteString)
            == "https://example.com/silo/profile-avatars/farm-cow.png")
    }

    @Test
    func artworkRevisionResolutionKeepsPrefixAndAbsoluteStorage() {
        #expect(WebSessionController.resolvedArtworkURL(
            "/api/v2/artwork/poster.webp?exp=1&sig=x", baseURL: base)
            == "https://example.com/silo/api/v2/artwork/poster.webp?exp=1&sig=x")
        let storageURL = "https://t3.storage.dev/bucket/p.webp?X-Amz-Signature=abc"
        #expect(WebSessionController.resolvedArtworkURL(storageURL, baseURL: base) == storageURL)
        #expect(WebSessionController.resolvedStreamPosterURL(
            "/api/v2/item-posters/series-1?exp=1&sig=s", baseURL: base)
            == "https://example.com/silo/api/v2/item-posters/series-1?exp=1&sig=s")
    }

    @Test
    func matchCandidateImagesResolveThroughDisplayString() {
        let candidate = MatchCandidate(
            title: "Heat", year: 1995, contentType: "movie",
            imageURL: "/api/v2/artwork/tmdb/movies/949/poster.webp?exp=1&sig=m",
            providerIDs: ["tmdb": "949"])
        let mapped = WebMatchCandidate(candidate, baseURL: base)
        #expect(mapped.imageURL
            == "https://example.com/silo/api/v2/artwork/tmdb/movies/949/poster.webp?exp=1&sig=m")
    }
}
