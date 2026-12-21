//
//  WebSessionControllerArtworkTests.swift
//  AstridTests
//
//  The metadata editor's Images tab artwork flow through the bridge:
//  `metadata.imagesApply` / `metadata.imagesUpload` — once the server confirms
//  the change — bump the affected item's artwork revision, read the item's
//  freshly signed artwork URL and emit `catalog.artworkChanged` carrying that
//  item's cache-busted URL(s). The revision token is appended to the artwork
//  URL so an unchanged URL still reloads, and only the affected item's URLs
//  change. A failed apply leaves the artwork and the revision untouched.
//

import Foundation
import SwiftData
import Testing

@testable import Astrid

/// A scripted item read for the fresh artwork URLs after an artwork change.
actor ArtworkItemReaderStub: TitleReading {
    var item: TitleDetail
    private(set) var itemCalls: [String] = []

    init(item: TitleDetail) {
        self.item = item
    }

    func setItem(_ item: TitleDetail) { self.item = item }

    func item(
        itemID: String, _ scope: ProfileScope, posterWidth: Int?, backdropWidth: Int?
    ) async throws -> TitleDetail {
        itemCalls.append(itemID)
        return item
    }

    func seasons(seriesID: String, _ scope: ProfileScope) async throws -> [SeasonSummary] { [] }
    func episodes(seriesID: String, season: Int, _ scope: ProfileScope) async throws -> [EpisodeSummary] { [] }
    func similar(itemID: String, _ scope: ProfileScope, limit: Int, posterWidth: Int?) async throws -> [CatalogCard] { [] }
}

/// A scripted metadata client for the artwork tests: applies and uploads
/// answer the configured stored path / image URL, or fail when asked to.
actor ArtworkMetadataStub: MetadataEditClientProtocol {
    var appliedImage = AppliedItemImage(
        contentID: "movie:heat", storedPath: "poster-new.jpg", thumbhash: "h",
        imageURL: "/api/v2/artwork/poster-new.jpg?exp=1&sig=new", revision: "rev2"
    )
    var uploadedImage = AppliedItemImage(
        contentID: "movie:heat", storedPath: "upload-new.png", thumbhash: "h2",
        imageURL: "/api/v2/artwork/upload-new.png?exp=1&sig=up", revision: "rev3"
    )
    var applyFailure: SiloAPIError?
    private(set) var appliedBodies: [ApplyItemImageBody] = []
    private(set) var uploads: [ItemImageUpload] = []

    func setAppliedImage(_ image: AppliedItemImage) { appliedImage = image }
    func setApplyFailure(_ failure: SiloAPIError?) { applyFailure = failure }

    func adminCapabilities(_ scope: ProfileScope) async throws -> AdminCatalogCapabilities {
        AdminCatalogCapabilities(allowed: true, state: "available", itemMatchHints: true, itemMetadataReset: true)
    }
    func updateMetadata(itemID: String, body: MetadataEditBody, _ scope: ProfileScope) async throws -> MetadataAdminDetail {
        MetadataAdminDetail(testKind: "movie", title: "Heat", year: 1995)
    }
    func refreshMetadata(itemID: String, body: MetadataRefreshBody, _ scope: ProfileScope) async throws -> AdminJob {
        AdminJob(id: "job-1", kind: "refresh_metadata", state: "queued", terminal: false, progress: nil)
    }
    func matchHints(itemID: String, libraryID: String?, _ scope: ProfileScope) async throws -> ItemMatchHints {
        ItemMatchHints(title: "", year: 1995, providerIDs: [:])
    }
    func searchMatches(itemID: String, body: ItemMatchSearchBody, _ scope: ProfileScope) async throws -> MatchCandidates {
        MatchCandidates(candidates: [], truncated: false)
    }
    func applyMatch(itemID: String, body: ApplyMatchBody, _ scope: ProfileScope) async throws -> AppliedMatch {
        AppliedMatch(contentID: itemID, updated: true)
    }
    func metadataDetail(itemID: String, _ scope: ProfileScope) async throws -> MetadataAdminDetail {
        MetadataAdminDetail(testKind: "movie", title: "Heat", year: 1995)
    }
    func itemImages(
        itemID: String, cursor: String?, limit: Int, _ scope: ProfileScope
    ) async throws -> ItemImagesPage {
        ItemImagesPage(
            items: [
                ItemImageChoice(
                    providerID: "tmdb", url: "http://img/new.jpg",
                    originalURL: "http://img/new-original.jpg", type: "poster"
                )
            ],
            current: CurrentItemImages(posterURL: "poster-old.jpg")
        )
    }
    func applyItemImage(
        itemID: String, body: ApplyItemImageBody, _ scope: ProfileScope
    ) async throws -> AppliedItemImage {
        appliedBodies.append(body)
        if let applyFailure { throw applyFailure }
        return appliedImage
    }
    func uploadItemImage(
        itemID: String, upload: ItemImageUpload, _ scope: ProfileScope
    ) async throws -> AppliedItemImage {
        uploads.append(upload)
        if let applyFailure { throw applyFailure }
        return uploadedImage
    }
}

/// A scripted home reading the controller needs for the profile scope.
actor ArtworkHomeReadingStub: HomeReading {
    func layout(
        _ scope: ProfileScope, includeCards: Int, itemLimit: Int, posterWidth: Int?
    ) async throws -> HomeLayout {
        HomeLayout(sections: [], includedSections: [])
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

private extension WebJSON {
    /// A number member rendered as an integer (for asserting `revision`).
    func numberValue() -> Int? {
        if case .number(let value) = self { return Int(value.rounded()) }
        return nil
    }
}

@MainActor
struct WebSessionControllerArtworkTests {
    private let baseURL = URL(string: "http://10.10.0.2:8090")!
    private let profile = AccountProfile(
        id: "p-owner", name: "Laura", avatarURL: nil, hasPIN: false, isChild: false, isPrimary: true
    )

    private func makeController(
        metadata: ArtworkMetadataStub,
        reader: ArtworkItemReaderStub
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
            client: ArtworkHomeReadingStub(),
            baseURL: baseURL,
            profile: profile,
            accountName: "laura",
            scope: {
                ProfileScope(baseURL: self.baseURL, accessToken: "token", profileID: self.profile.id, profileToken: nil)
            },
            posterWidth: { nil }
        )
        controller.metadataClient = metadata
        controller.artworkReader = reader
        return controller
    }

    private func movieDetail(poster: String?, backdrop: String? = nil) -> TitleDetail {
        TitleDetail(
            id: "movie:heat", kind: "movie", title: "Heat",
            overview: "", tagline: "", genres: [], backdropURL: backdrop.flatMap(URL.init(string:)),
            posterURL: poster.flatMap(URL.init(string:)),
            runtimeMinutes: 170, year: 1995, contentRating: "R",
            seasonCount: nil, episodeCount: nil, airDate: "", showStatus: "",
            seasonNumber: nil, episodeNumber: nil, seriesID: nil, seriesTitle: "", cast: []
        )
    }

    /// The apply bumps only this item's revision, emits `catalog.artworkChanged`
    /// with the item's fresh poster URL carrying the revision token, and does
    /// not emit `catalog.titleChanged` (no listing is re-read).
    @Test
    func aConfirmedPosterApplyEmitsAStampedItemScopedArtworkEvent() async throws {
        let metadata = ArtworkMetadataStub()
        let reader = ArtworkItemReaderStub(
            item: movieDetail(poster: "http://10.10.0.2:8090/api/v2/artwork/poster-new.jpg?exp=2&sig=new")
        )
        let controller = try makeController(metadata: metadata, reader: reader)
        var events: [(String, WebJSON?)] = []
        controller.emit = { event, payload in events.append((event, payload)) }

        _ = try await controller.handleMetadataImages([
            "itemID": .string("movie:heat")
        ])
        let state = try await controller.handleMetadataImagesApply([
            "itemID": .string("movie:heat"),
            "originalURL": .string("http://img/new-original.jpg"),
            "type": .string("poster"),
            "providerID": .string("tmdb")
        ])

        #expect(state.errorMessage == nil)
        #expect(await metadata.appliedBodies.first?.originalURL == "http://img/new-original.jpg")
        #expect(controller.artworkRevisions.revision(for: "movie:heat") == 1)
        // No other item's revision changed.
        #expect(controller.artworkRevisions.revision(for: "movie:other") == 0)
        // No listing-wide title-changed refresh: the change is item-scoped.
        #expect(events.contains(where: { $0.0 == WebBridgeEvents.titleChanged }) == false)
        let changed = try #require(events.first(where: { $0.0 == WebBridgeEvents.artworkChanged }))
        let payload = try #require(changed.1)
        #expect(payload.objectValue?["schema"]?.stringValue == "catalog.artworkChanged.v1")
        #expect(payload.objectValue?["itemID"]?.stringValue == "movie:heat")
        #expect(payload.objectValue?["slot"]?.stringValue == "poster")
        #expect(payload.objectValue?["revision"]?.numberValue() == 1)
        let poster = try #require(payload.objectValue?["posterURL"]?.stringValue)
        #expect(poster.contains("/api/v2/artwork/poster-new.jpg"))
        #expect(poster.contains("\(WebArtworkRevisions.queryName)=1"))
        #expect(payload.objectValue?["backdropURL"] == nil)
        #expect(payload.objectValue?["stillURL"] == nil)
    }

    /// When the server answers the same stored path the item already serves
    /// (re-applying the image), the URL is unchanged apart from the revision
    /// token, which is what makes the web view reload it.
    @Test
    func anUnchangedServerURLStillGetsAFreshRevisionToken() async throws {
        let metadata = ArtworkMetadataStub()
        await metadata.setAppliedImage(AppliedItemImage(
            contentID: "movie:heat", storedPath: "poster-old.jpg", thumbhash: "h",
            imageURL: "/api/v2/artwork/poster-old.jpg?exp=1&sig=same", revision: "rev1"
        ))
        // The item read answers the same URL the cards already held.
        let sameURL = "http://10.10.0.2:8090/api/v2/artwork/poster-old.jpg?exp=1&sig=same"
        let reader = ArtworkItemReaderStub(item: movieDetail(poster: sameURL))
        let controller = try makeController(metadata: metadata, reader: reader)
        var events: [(String, WebJSON?)] = []
        controller.emit = { event, payload in events.append((event, payload)) }

        _ = try await controller.handleMetadataImages(["itemID": .string("movie:heat")])
        _ = try await controller.handleMetadataImagesApply([
            "itemID": .string("movie:heat"),
            "originalURL": .string("http://img/new-original.jpg"),
            "type": .string("poster"),
            "providerID": .string("tmdb")
        ])
        let first = try #require(events.first(where: { $0.0 == WebBridgeEvents.artworkChanged })?.1)
        let firstPoster = try #require(first.objectValue?["posterURL"]?.stringValue)
        #expect(firstPoster.hasPrefix(sameURL))
        #expect(firstPoster.contains("\(WebArtworkRevisions.queryName)=1"))

        // Replacing the poster again moves the token, so the same URL reloads.
        _ = try await controller.handleMetadataImagesApply([
            "itemID": .string("movie:heat"),
            "originalURL": .string("http://img/new-original.jpg"),
            "type": .string("poster"),
            "providerID": .string("tmdb")
        ])
        let second = try #require(events.last(where: { $0.0 == WebBridgeEvents.artworkChanged })?.1)
        let secondPoster = try #require(second.objectValue?["posterURL"]?.stringValue)
        #expect(secondPoster != firstPoster)
        #expect(secondPoster.contains("\(WebArtworkRevisions.queryName)=2"))
        #expect(second.objectValue?["revision"]?.numberValue() == 2)
    }

    /// A failed apply throws nothing here (the model keeps the error), leaves
    /// the revision untouched and emits no artwork event, so the old poster
    /// stays on screen.
    @Test
    func aFailedApplyLeavesTheArtworkAndRevisionUntouched() async throws {
        let metadata = ArtworkMetadataStub()
        await metadata.setApplyFailure(SiloAPIError.problem(SiloProblem(
            type: "https://siloserver.org/docs/api/v2/problems/internal_error",
            title: "Internal Error", status: 500, detail: "Failed", instance: ""
        )))
        let reader = ArtworkItemReaderStub(item: movieDetail(poster: "http://10.10.0.2:8090/api/v2/artwork/old.jpg"))
        let controller = try makeController(metadata: metadata, reader: reader)
        var events: [(String, WebJSON?)] = []
        controller.emit = { event, payload in events.append((event, payload)) }

        _ = try await controller.handleMetadataImages(["itemID": .string("movie:heat")])
        let state = try await controller.handleMetadataImagesApply([
            "itemID": .string("movie:heat"),
            "originalURL": .string("http://img/new-original.jpg"),
            "type": .string("poster"),
            "providerID": .string("tmdb")
        ])
        #expect(state.images.error != nil)
        #expect(controller.artworkRevisions.revision(for: "movie:heat") == 0)
        #expect(events.contains(where: { $0.0 == WebBridgeEvents.artworkChanged }) == false)
    }

    /// Uploading a local image is handled like applying a choice: the event is
    /// emitted with the uploaded artwork's URL.
    @Test
    func aConfirmedUploadEmitsTheArtworkEvent() async throws {
        let metadata = ArtworkMetadataStub()
        let reader = ArtworkItemReaderStub(
            item: movieDetail(poster: "http://10.10.0.2:8090/api/v2/artwork/upload-new.png?exp=1&sig=up")
        )
        let controller = try makeController(metadata: metadata, reader: reader)
        var events: [(String, WebJSON?)] = []
        controller.emit = { event, payload in events.append((event, payload)) }

        _ = try await controller.handleMetadataImages(["itemID": .string("movie:heat")])
        let data = Data([0x89, 0x50, 0x4E, 0x47]).base64EncodedString()
        let state = try await controller.handleMetadataImagesUpload([
            "itemID": .string("movie:heat"),
            "type": .string("poster"),
            "data": .string(data),
            "filename": .string("pic.png"),
            "contentType": .string("image/png")
        ])
        #expect(state.errorMessage == nil)
        #expect(await metadata.uploads.first?.type == "poster")
        let changed = try #require(events.first(where: { $0.0 == WebBridgeEvents.artworkChanged })?.1)
        let poster = try #require(changed.objectValue?["posterURL"]?.stringValue)
        #expect(poster.contains("upload-new.png"))
        #expect(poster.contains("\(WebArtworkRevisions.queryName)=1"))
    }

    /// A backdrop change reports the fresh backdrop URL; an episode's still
    /// change reports the still URL (an episode's `poster_url` is its still).
    @Test
    func backdropAndEpisodeStillChangesReportTheirSlot() async throws {
        let metadata = ArtworkMetadataStub()
        await metadata.setAppliedImage(AppliedItemImage(
            contentID: "movie:heat", storedPath: "backdrop-new.jpg", thumbhash: "h",
            imageURL: "/api/v2/artwork/backdrop-new.jpg?exp=1&sig=b", revision: "r2"
        ))
        let reader = ArtworkItemReaderStub(
            item: movieDetail(
                poster: "http://10.10.0.2:8090/api/v2/artwork/old-poster.jpg",
                backdrop: "http://10.10.0.2:8090/api/v2/artwork/backdrop-new.jpg?exp=1&sig=b"
            )
        )
        let controller = try makeController(metadata: metadata, reader: reader)
        var events: [(String, WebJSON?)] = []
        controller.emit = { event, payload in events.append((event, payload)) }

        _ = try await controller.handleMetadataImages(["itemID": .string("movie:heat")])
        _ = try await controller.handleMetadataImagesApply([
            "itemID": .string("movie:heat"),
            "originalURL": .string("http://img/b.jpg"),
            "type": .string("backdrop"),
            "providerID": .string("tmdb")
        ])
        let backdropPayload = try #require(events.last(where: { $0.0 == WebBridgeEvents.artworkChanged })?.1)
        #expect(backdropPayload.objectValue?["slot"]?.stringValue == "backdrop")
        #expect(backdropPayload.objectValue?["backdropURL"]?.stringValue?.contains("backdrop-new.jpg") == true)
        #expect(backdropPayload.objectValue?["posterURL"] == nil)

        // An episode's poster is its still.
        await metadata.setAppliedImage(AppliedItemImage(
            contentID: "episode:heat-e1", storedPath: "still-new.jpg", thumbhash: "h",
            imageURL: "/api/v2/artwork/still-new.jpg?exp=1&sig=s", revision: "r3"
        ))
        await reader.setItem(TitleDetail(
            id: "episode:heat-e1", kind: "episode", title: "Episode 1",
            overview: "", tagline: "", genres: [], backdropURL: nil,
            posterURL: URL(string: "http://10.10.0.2:8090/api/v2/artwork/still-new.jpg?exp=1&sig=s"),
            runtimeMinutes: 40, year: nil, contentRating: "",
            seasonCount: nil, episodeCount: nil, airDate: "", showStatus: "",
            seasonNumber: 1, episodeNumber: 1, seriesID: "series:heat", seriesTitle: "Heat", cast: []
        ))
        _ = try await controller.handleMetadataImages(["itemID": .string("episode:heat-e1")])
        _ = try await controller.handleMetadataImagesApply([
            "itemID": .string("episode:heat-e1"),
            "originalURL": .string("http://img/s.jpg"),
            "type": .string("still"),
            "providerID": .string("tmdb")
        ])
        let stillPayload = try #require(events.last(where: { $0.0 == WebBridgeEvents.artworkChanged })?.1)
        #expect(stillPayload.objectValue?["slot"]?.stringValue == "still")
        #expect(stillPayload.objectValue?["stillURL"]?.stringValue?.contains("still-new.jpg") == true)
        #expect(stillPayload.objectValue?["posterURL"] == nil)
    }

    /// The revision token is appended without disturbing the signed path's
    /// existing query parameters.
    @Test
    func revisionTokenPreservesTheSignedQuery() {
        let signed = "/api/v2/artwork/poster.jpg?exp=1700000000&sig=abc"
        let stamped = WebArtworkRevisions.appending(revision: 3, to: signed)
        #expect(stamped == "/api/v2/artwork/poster.jpg?exp=1700000000&sig=abc&\(WebArtworkRevisions.queryName)=3")
        // Appending again replaces the token rather than duplicating it.
        let restamped = WebArtworkRevisions.appending(revision: 4, to: stamped)
        #expect(restamped == "/api/v2/artwork/poster.jpg?exp=1700000000&sig=abc&\(WebArtworkRevisions.queryName)=4")
        // A URL with no query gets one.
        #expect(WebArtworkRevisions.appending(revision: 1, to: "/api/v2/artwork/p.jpg")
            == "/api/v2/artwork/p.jpg?\(WebArtworkRevisions.queryName)=1")
    }

    /// Only an item whose artwork changed gets a token; others keep their URL.
    @Test
    func onlyTheChangedItemIsStamped() async throws {
        let metadata = ArtworkMetadataStub()
        let reader = ArtworkItemReaderStub(item: movieDetail(poster: "http://10.10.0.2:8090/api/v2/artwork/new.jpg"))
        let controller = try makeController(metadata: metadata, reader: reader)
        _ = try await controller.handleMetadataImages(["itemID": .string("movie:heat")])
        _ = try await controller.handleMetadataImagesApply([
            "itemID": .string("movie:heat"),
            "originalURL": .string("http://img/new-original.jpg"),
            "type": .string("poster"),
            "providerID": .string("tmdb")
        ])
        // A URL served by the acting server itself (root-relative, or on the
        // server's own origin) carries the token.
        let serverURL = "http://10.10.0.2:8090/poster.jpg"
        #expect(controller.stampedArtworkURL(serverURL, for: "movie:heat")
            == "\(serverURL)?\(WebArtworkRevisions.queryName)=1")
        #expect(controller.stampedArtworkURL("/api/v2/artwork/poster.jpg", for: "movie:heat")
            == "/api/v2/artwork/poster.jpg?\(WebArtworkRevisions.queryName)=1")
        #expect(controller.stampedArtworkURL(serverURL, for: "movie:other") == serverURL)
        // An off-server presigned/CDN URL is never modified: its query string
        // is part of the signature and an added parameter would break it.
        let presigned = "https://bucket.s3.amazonaws.com/poster.jpg?X-Amz-Signature=deadbeef"
        #expect(controller.stampedArtworkURL(presigned, for: "movie:heat") == presigned)
        // A reset (profile switch, sign-out) forgets the revisions.
        controller.artworkRevisions.reset()
        #expect(controller.stampedArtworkURL(serverURL, for: "movie:heat") == serverURL)
    }
}
