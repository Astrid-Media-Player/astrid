//
//  WebSessionControllerMatchTests.swift
//  AstridTests
//
//  The metadata match repair bridge: `metadata.matchApply` reaches the server
//  through the injected metadata client, drops the cached pages that showed
//  the item (the item's title page above all), and emits `catalog.titleChanged`
//  so the hosted frontend re-reads whatever it is showing.
//

import Foundation
import SwiftData
import Testing

@testable import Astrid

/// A scripted home reading: one movie row holding the item, so the controller
/// has a home model with a profile scope.
actor MatchHomeReadingStub: HomeReading {
    private let itemID: String
    private(set) var layoutCalls = 0

    init(itemID: String) {
        self.itemID = itemID
    }

    func layout(
        _ scope: ProfileScope, includeCards: Int, itemLimit: Int, posterWidth: Int?
    ) async throws -> HomeLayout {
        layoutCalls += 1
        return HomeLayout(sections: [], includedSections: [])
    }

    func sectionItems(sectionID: String, _ scope: ProfileScope, itemLimit: Int?) async throws -> HomeSection {
        HomeSection(
            id: sectionID, sectionType: "section", title: "Section",
            isFeatured: false, isCustom: false, items: [], collections: [], hasMore: false
        )
    }

    func libraries(_ scope: ProfileScope) async throws -> [Library] { [] }
    func dismissCard(surface: String, itemID: String, body: HomeDismissal, _ scope: ProfileScope) async throws {}
    func setFavorite(_ favorite: Bool, itemID: String, _ scope: ProfileScope) async throws {}
    func setWatchlist(_ inWatchlist: Bool, itemID: String, _ scope: ProfileScope) async throws {}
}

/// A scripted metadata client for the match bridge: answers the curation
/// capabilities, the item detail, the scanner hints, search and apply, and
/// records every apply it received.
actor MatchMetadataStub: MetadataEditClientProtocol {
    private var current: MetadataAdminDetail
    private(set) var applyBodies: [ApplyMatchBody] = []
    private(set) var appliedItemIDs: [String] = []
    /// The identity the applied match moves the item to; the same ID when nil.
    var movedContentID: String?
    /// Whether the applied match reports that anything changed.
    var updated = true

    init(itemID: String) {
        current = MetadataAdminDetail(
            id: itemID, kind: "movie", title: "Local Heat", sortTitle: "Local Heat",
            originalTitle: "", overview: "", tagline: "", year: 1995, releaseDate: "",
            firstAirDate: "", lastAirDate: "", airDate: "", airTime: "", airTimezone: "",
            runtime: nil, contentRating: "", genres: [], studios: [], networks: [],
            countries: [], ratingImdb: nil, ratingTmdb: nil, ratingRTCritic: nil,
            ratingRTAudience: nil, imdbID: "", tmdbID: "", tvdbID: "", seasonNumber: nil,
            episodeNumber: nil, lockedFields: [], status: "unmatched", seriesID: nil,
            seriesTitle: "", posterURL: nil,
            folderPaths: ["/Volumes/Media/Movies/Local Heat (1995)"]
        )
    }

    func adminCapabilities(_ scope: ProfileScope) async throws -> AdminCatalogCapabilities {
        AdminCatalogCapabilities(allowed: true, state: "available", itemMatchHints: true, itemMetadataReset: true)
    }

    func updateMetadata(itemID: String, body: MetadataEditBody, _ scope: ProfileScope) async throws -> MetadataAdminDetail {
        current
    }

    func refreshMetadata(itemID: String, body: MetadataRefreshBody, _ scope: ProfileScope) async throws -> AdminJob {
        AdminJob(id: "job-1", kind: "refresh_metadata", state: "queued", terminal: false, progress: nil)
    }

    func matchHints(itemID: String, libraryID: String?, _ scope: ProfileScope) async throws -> ItemMatchHints {
        ItemMatchHints(title: "Heat", year: 1995, providerIDs: [:])
    }

    func searchMatches(itemID: String, body: ItemMatchSearchBody, _ scope: ProfileScope) async throws -> MatchCandidates {
        MatchCandidates(
            candidates: [
                MatchCandidate.testFixture(title: "Heat", year: 1995, providerIDs: ["tmdb": "949"])
            ],
            truncated: false
        )
    }

    func applyMatch(itemID: String, body: ApplyMatchBody, _ scope: ProfileScope) async throws -> AppliedMatch {
        appliedItemIDs.append(itemID)
        applyBodies.append(body)
        let contentID = movedContentID ?? itemID
        current = MetadataAdminDetail(
            id: contentID, kind: "movie", title: "Heat", sortTitle: "Heat",
            originalTitle: "", overview: "", tagline: "", year: 1995, releaseDate: "",
            firstAirDate: "", lastAirDate: "", airDate: "", airTime: "", airTimezone: "",
            runtime: nil, contentRating: "", genres: [], studios: [], networks: [],
            countries: [], ratingImdb: nil, ratingTmdb: nil, ratingRTCritic: nil,
            ratingRTAudience: nil, imdbID: "", tmdbID: "949", tvdbID: "", seasonNumber: nil,
            episodeNumber: nil, lockedFields: [], status: "matched", seriesID: nil,
            seriesTitle: "", posterURL: nil,
            folderPaths: ["/Volumes/Media/Movies/Heat (1995)"]
        )
        return AppliedMatch(contentID: contentID, updated: updated)
    }

    func metadataDetail(itemID: String, _ scope: ProfileScope) async throws -> MetadataAdminDetail {
        current
    }

    func itemImages(
        itemID: String, cursor: String?, limit: Int, _ scope: ProfileScope
    ) async throws -> ItemImagesPage {
        ItemImagesPage(items: [])
    }

    func applyItemImage(
        itemID: String, body: ApplyItemImageBody, _ scope: ProfileScope
    ) async throws -> AppliedItemImage {
        AppliedItemImage(contentID: itemID, storedPath: "poster-abc.jpg", thumbhash: "hash")
    }

    func uploadItemImage(
        itemID: String, upload: ItemImageUpload, _ scope: ProfileScope
    ) async throws -> AppliedItemImage {
        AppliedItemImage(contentID: itemID, storedPath: "upload-abc.png", thumbhash: "hash2")
    }
}

@MainActor
struct WebSessionControllerMatchTests {
    private let baseURL = URL(string: "http://10.10.0.2:8090")!
    private let profile = AccountProfile(
        id: "p-owner", name: "Laura", avatarURL: nil, hasPIN: false, isChild: false, isPrimary: true
    )

    /// A controller on the home screen with the profile's scope and scripted
    /// home + metadata clients. The closure receives the controller so the
    /// test can plant caches and listen for emitted events.
    private func makeController(
        reading: MatchHomeReadingStub,
        metadata: MatchMetadataStub
    ) throws -> WebSessionController {
        let container = try ModelContainer(
            for: SavedServer.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        let controller = WebSessionController(
            modelContext: ModelContext(container),
            openExternal: { _ in }
        )
        controller.homeModel = HomeModel(
            client: reading,
            baseURL: baseURL,
            profile: profile,
            accountName: "laura",
            scope: {
                ProfileScope(baseURL: self.baseURL, accessToken: "token", profileID: self.profile.id, profileToken: nil)
            },
            posterWidth: { nil }
        )
        controller.metadataClient = metadata
        return controller
    }

    /// Applying a chosen candidate goes to the server's apply route with the
    /// candidate's provider IDs, moves the editor's detail to the server's
    /// answered content ID, clears the cached pages and emits
    /// `catalog.titleChanged` with both identities.
    @Test
    func applyingAMatchUpdatesTheServerClearsCachesAndAnnouncesTheChange() async throws {
        let reading = MatchHomeReadingStub(itemID: "local-1")
        let metadata = MatchMetadataStub(itemID: "local-1")
        await metadata.setMovedContentID("movie:tmdb-949")
        let controller = try makeController(reading: reading, metadata: metadata)

        var events: [(String, WebJSON?)] = []
        controller.emit = { event, payload in events.append((event, payload)) }

        // Plant the page caches a visit to the old item would have built.
        controller.titleModels["local-1"] = TitleDetailModel(
            client: HomeClient(),
            itemID: "local-1",
            scope: { nil },
            artworkWidths: { TitleDetailModel.ArtworkWidths(poster: nil, backdrop: nil) }
        )
        controller.seriesCounts["local-1"] = WebSeriesCounts(seasonCount: 1, episodeCount: 2)

        let searched = try await controller.handleMetadataMatchSearch([
            "itemID": .string("local-1"),
            "title": .string("Heat")
        ])
        let candidate = try #require(searched.matchResults?.candidates.first)

        let providerIDsJSON = try WebJSON.encode(candidate.providerIDs)
        let state = try await controller.handleMetadataMatchApply([
            "itemID": .string("local-1"),
            "providerIDs": providerIDsJSON
        ])

        // The server call carried the candidate's IDs and the path item.
        #expect(await metadata.appliedItemIDs == ["local-1"])
        #expect(await metadata.applyBodies.first?.providerIDs["tmdb"] == "949")
        // The answered state is the refreshed detail on the new identity.
        #expect(state.errorMessage == nil)
        #expect(state.appliedContentID == "movie:tmdb-949")
        #expect(state.item?.title == "Heat")
        #expect(state.item?.id == "movie:tmdb-949")
        // The folder the item lives in travels with the item for the dialog.
        #expect(state.item?.folderPaths == ["/Volumes/Media/Movies/Heat (1995)"])
        // Every cached page showing the old item is gone.
        #expect(controller.titleModels["local-1"] == nil)
        #expect(controller.titleModels["movie:tmdb-949"] == nil)
        #expect(controller.seriesCounts["local-1"] == nil)
        // The frontend is told the title changed, naming the new identity.
        let changed = try #require(events.first(where: { $0.0 == WebBridgeEvents.titleChanged }))
        let payload = try #require(changed.1)
        #expect(payload.objectValue?["schema"]?.stringValue == "catalog.titleChanged.v1")
        #expect(payload.objectValue?["itemID"]?.stringValue == "local-1")
        #expect(payload.objectValue?["contentID"]?.stringValue == "movie:tmdb-949")
    }

    /// A re-match that keeps the item's ID still reports the change and drops
    /// the item's cached title page.
    @Test
    func aMatchThatKeepsTheIdentityStillRefreshesThePages() async throws {
        let reading = MatchHomeReadingStub(itemID: "movie:x")
        let metadata = MatchMetadataStub(itemID: "movie:x")
        let controller = try makeController(reading: reading, metadata: metadata)

        var events: [(String, WebJSON?)] = []
        controller.emit = { event, payload in events.append((event, payload)) }
        controller.titleModels["movie:x"] = TitleDetailModel(
            client: HomeClient(),
            itemID: "movie:x",
            scope: { nil },
            artworkWidths: { TitleDetailModel.ArtworkWidths(poster: nil, backdrop: nil) }
        )

        let state = try await controller.handleMetadataMatchApply([
            "itemID": .string("movie:x"),
            "providerIDs": .object(["tmdb": .string("949")])
        ])
        #expect(state.errorMessage == nil)
        #expect(controller.titleModels["movie:x"] == nil)
        let changed = try #require(events.first(where: { $0.0 == WebBridgeEvents.titleChanged }))
        #expect(changed.1?.objectValue?["contentID"] == nil)
    }

    /// The match success notice is transient: it is carried by the apply
    /// answer, but the next opening of the editor starts with clean feedback,
    /// and a tab switch can clear it on request.
    @Test
    func aMatchNoticeIsClearedForTheNextDialogOpening() async throws {
        let reading = MatchHomeReadingStub(itemID: "movie:x")
        let metadata = MatchMetadataStub(itemID: "movie:x")
        let controller = try makeController(reading: reading, metadata: metadata)

        let searched = try await controller.handleMetadataMatchSearch([
            "itemID": .string("movie:x"), "title": .string("Heat")
        ])
        let candidate = try #require(searched.matchResults?.candidates.first)
        let applied = try await controller.handleMetadataMatchApply([
            "itemID": .string("movie:x"),
            "providerIDs": try WebJSON.encode(candidate.providerIDs)
        ])
        #expect(applied.notice == "Match applied.")

        // Re-opening the editor starts with clean feedback.
        let reopened = try await controller.handleMetadataLoad(["itemID": .string("movie:x")])
        #expect(reopened.notice == nil)
        #expect(reopened.errorMessage == nil)

        // A notice raised by a later action is dropped on request too.
        _ = try await controller.handleMetadataRefresh([
            "itemID": .string("movie:x"), "mode": .string("quick")
        ])
        let cleared = try await controller.handleMetadataNoticeClear(["itemID": .string("movie:x")])
        #expect(cleared.notice == nil)
        #expect(cleared.errorMessage == nil)
    }

    /// `title.detail` with `force: true` re-reads an already-loaded title
    /// quietly instead of answering the cached pre-edit page, so the visible
    /// title page shows the metadata that was just saved.
    @Test
    func aForcedTitleDetailRefreshesTheLoadedPage() async throws {
        let reading = EditableTitleReading()
        let controller = try makeController(
            reading: MatchHomeReadingStub(itemID: "movie:x"),
            metadata: MatchMetadataStub(itemID: "movie:x")
        )
        controller.titleModels["movie:x"] = TitleDetailModel(
            client: reading,
            itemID: "movie:x",
            scope: {
                ProfileScope(
                    baseURL: self.baseURL, accessToken: "token",
                    profileID: self.profile.id, profileToken: nil
                )
            },
            artworkWidths: { TitleDetailModel.ArtworkWidths(poster: nil, backdrop: nil) }
        )
        let first = try await controller.handleTitleDetail(["itemID": .string("movie:x")])
        #expect(first.detail?.title == "Original Title")

        // A curation write changed the server's title (as a metadata save
        // or match would).
        await reading.setTitle("Edited Title")
        let refreshed = try await controller.handleTitleDetail([
            "itemID": .string("movie:x"), "force": .bool(true)
        ])
        #expect(refreshed.detail?.title == "Edited Title")
        // Both requests used the same cached model and it is still loaded.
        #expect(controller.titleModels["movie:x"]?.loading == .loaded)
    }
}

/// A title client whose item title can change between reads, for the forced
/// quiet refresh.
private actor EditableTitleReading: TitlePageClient {
    private var title = "Original Title"

    func setTitle(_ value: String) { title = value }

    func item(itemID: String, _ scope: ProfileScope, posterWidth: Int?, backdropWidth: Int?) async throws -> TitleDetail {
        TitleDetail(
            id: itemID, kind: "movie", title: title, overview: "", tagline: "", genres: [],
            backdropURL: nil, posterURL: nil, runtimeMinutes: 100, year: 2000,
            contentRating: "", seasonCount: nil, episodeCount: nil, airDate: "",
            showStatus: "", seasonNumber: nil, episodeNumber: nil, seriesID: nil,
            seriesTitle: "", cast: []
        )
    }

    func seasons(seriesID: String, _ scope: ProfileScope) async throws -> [SeasonSummary] { [] }
    func episodes(seriesID: String, season: Int, _ scope: ProfileScope) async throws -> [EpisodeSummary] { [] }
    func similar(itemID: String, _ scope: ProfileScope, limit: Int, posterWidth: Int?) async throws -> [CatalogCard] { [] }
    func setWatched(_ watched: Bool, itemID: String, _ scope: ProfileScope) async throws {}
    func setFavorite(_ favorite: Bool, itemID: String, _ scope: ProfileScope) async throws {}
    func incompleteActivity(scope: ProfileScope) async throws -> PlaybackActivity { .unknown }
}

extension MatchMetadataStub {
    /// Configures the identity an applied match moves the item to.
    func setMovedContentID(_ id: String) { movedContentID = id }
}
