//
//  HomeLayoutTests.swift
//  AstridTests
//

import Foundation
import Testing

@testable import Astrid

/// The Home page's decoding and composition, against the contract's own
/// `get_home_layout_with_items_ok` fixture.
struct HomeLayoutTests {
    @Test
    func sidebarRequestsTheSelectedProfilesLibraries() async throws {
        // Silo contracts/api/v2/fixtures/user_libraries.json
        let host = SiloStubHost([
            .json(200, """
            {"items":[{"id":"12","name":"Movies","type":"movies","sort_order":2,
                       "poster_url":"https://images.example/poster","box_sets_enabled":false}]}
            """)
        ])
        defer { host.tearDown() }
        let client = HomeClient(session: SiloStubProtocol.session(), diagnostics: SiloDiagnostics())
        let scope = ProfileScope(baseURL: host.baseURL, accessToken: "tok", profileID: "p-viewer", profileToken: "pvt_pin")

        let libraries = try await client.libraries(scope)

        #expect(libraries == [Library(id: "12", name: "Movies", kind: .movies)])
        let request = try #require(host.captured.first)
        #expect(request.method == "GET")
        #expect(request.url.path == "/api/v2/user/libraries")
        #expect(request.url.query == nil)
        #expect(request.header("Authorization") == "Bearer tok")
        #expect(request.header("X-Profile-Id") == "p-viewer")
        #expect(request.header("X-Profile-Token") == "pvt_pin")
    }

    @Test
    func theOfficialLayoutFixtureDecodes() throws {
        let layout = try JSONDecoder().decode(HomeLayout.self, from: HomeFixture.layoutWithItems)

        #expect(layout.sections.map(\.id) == ["continue_watching", "next_up"])
        #expect(layout.sections.map(\.title) == ["Continue Watching", "Next Up"])
        // The second row was customized by the profile, and its cards were not
        // included: both facts come from the server.
        #expect(layout.sections[1].isCustom == false)

        let included = try #require(layout.includedSections.first)
        #expect(included.id == "continue_watching")
        let card = try #require(included.items.first)
        #expect(card.id == "movie:heat-1995")
        #expect(card.kind == "movie")
        #expect(card.title == "Heat")
        #expect(card.year == 1995)
        #expect(card.itemSource == "in_progress")
        #expect(card.isInWatchlist)
        #expect(card.posterURL == URL(string: "https://s3.example.test/poster.jpg"))
    }

    @Test
    func progressIsTheServersPositionOverItsDuration() throws {
        let layout = try JSONDecoder().decode(HomeLayout.self, from: HomeFixture.layoutWithItems)
        let card = try #require(layout.includedSections.first?.items.first)

        let progress = try #require(card.progress)
        #expect(abs(progress - (1200.5 / 10200)) < 0.0001)
    }

    /// The display order is the layout's, whatever order the included rows
    /// arrive in. The included row keeps its cards; a row without cards is a
    /// placeholder to fetch.
    @Test
    func rowsFollowTheLayoutOrderAndKeepTheIncludedCards() throws {
        let layout = try JSONDecoder().decode(HomeLayout.self, from: HomeFixture.layoutWithItems)

        let rows = layout.orderedRows
        #expect(rows.map(\.id) == ["continue_watching", "next_up"])
        #expect(rows[0].items.count == 1)
        #expect(rows[1].isEmpty, "Next Up's cards were not included")
        #expect(rows[1].sectionType == "next_up")
    }

    /// An included row the server sent with nothing in it is not drawn: the
    /// contract's rule for any empty row.
    @Test
    func anIncludedButEmptyRowIsLeftOut() throws {
        let layout = try JSONDecoder().decode(HomeLayout.self, from: HomeFixture.oneEmptyIncludedRow)
        #expect(layout.orderedRows.isEmpty)
    }

    /// A row of collections carries `collections` instead of `items`.
    @Test
    func aRowOfCollectionsIsDrawnFromItsCollections() throws {
        let layout = try JSONDecoder().decode(HomeLayout.self, from: HomeFixture.collectionsRow)
        let row = try #require(layout.orderedRows.first)

        #expect(row.items.isEmpty)
        #expect(row.collections.map(\.title) == ["Nolan, in order"])
        #expect(row.collections.first?.itemCount == 3)
        #expect(!row.isEmpty)
    }

    @Test
    func aFeaturedRowIsRecognizedForTheHero() throws {
        let layout = try JSONDecoder().decode(HomeLayout.self, from: HomeFixture.featuredRow)
        #expect(layout.orderedRows.first?.isFeatured == true)
    }
}

/// The Home reads: profile headers, the layout query, and per-row loading.
@MainActor
struct HomeModelTests {
    private let base = URL(string: "http://10.10.0.2:8090")!
    private let profile = AccountProfile(
        id: "p-owner", name: "Laura", avatarURL: nil, hasPIN: false, isChild: false, isPrimary: true
    )

    private func scope() -> ProfileScope {
        ProfileScope(baseURL: base, accessToken: "token", profileID: "p-owner", profileToken: nil)
    }

    private func makeModel(_ client: HomeStub) -> HomeModel {
        HomeModel(
            client: client,
            baseURL: base,
            profile: profile,
            accountName: "laura",
            scope: { self.scope() },
            posterWidth: { nil }
        )
    }

    @Test
    func loadingThePageDrawsTheLayoutRowsInOrder() async throws {
        let client = HomeStub(layout: try JSONDecoder().decode(HomeLayout.self, from: HomeFixture.layoutWithItems))
        // The layout includes only the first rows' cards, so the rest are
        // fetched: give Next Up one, as a real server would.
        await client.setSection("next_up", to: HomeFixture.rowWithOneCard)

        let model = makeModel(client)

        await model.load()

        #expect(model.loading == .loaded)
        #expect(model.rows.map(\.id) == ["continue_watching", "next_up"])
        #expect(model.rows.last?.items.count == 1)
    }

    /// The layout includes only the first rows; the rest are asked for, once,
    /// and an empty answer removes the row rather than showing an empty strip.
    @Test
    func rowsOutsideTheLayoutAreFetchedAndEmptyOnesDropped() async throws {
        let client = HomeStub(layout: try JSONDecoder().decode(HomeLayout.self, from: HomeFixture.layoutWithItems))
        await client.setSection("next_up", to: HomeFixture.emptySection)

        let model = makeModel(client)
        await model.load()

        #expect(await client.fetchedSections.contains("next_up"))
        #expect(model.rows.map(\.id) == ["continue_watching"])
    }

    /// A row that fails must not spoil the page, and must not be retried in a
    /// loop.
    @Test
    func aFailedRowIsDroppedAndThePageStays() async throws {
        let client = HomeStub(layout: try JSONDecoder().decode(HomeLayout.self, from: HomeFixture.layoutWithItems))
        await client.setSectionFailure("next_up")

        let model = makeModel(client)
        await model.load()

        #expect(model.loading == .loaded)
        #expect(model.rows.map(\.id) == ["continue_watching"])
    }

    @Test
    func aLayoutFailureIsReportedWithARetry() async {
        let client = HomeStub(layout: nil)
        let model = makeModel(client)

        await model.load()

        guard case .failed(let failure) = model.loading else {
            Issue.record("Expected a failure, got \(model.loading)")
            return
        }
        #expect(failure.title.contains("server") || failure.kind == .unreachable)
    }

    /// The page asks for the layout with the profile that is watching and a
    /// poster width sized for the display, and caps the rows as the contract
    /// allows.
    @Test
    func theLayoutRequestUsesTheProfileAndTheContractsCaps() async throws {
        let client = HomeStub(layout: try JSONDecoder().decode(HomeLayout.self, from: HomeFixture.layoutWithItems))
        var captured: (includeCards: Int, itemLimit: Int)?
        await client.setCaptureLayout { includeCards, itemLimit in
            captured = (includeCards, itemLimit)
        }

        await makeModel(client).load()

        #expect(captured?.includeCards == HomeModel.maximumIncludedRows)
        #expect(captured?.itemLimit == HomeModel.rowItemLimit)
        #expect(await client.lastScope?.profileID == "p-owner")
    }

    /// Concurrent callers share one read: the second waits for the first
    /// rather than starting a duplicate layout request.
    @Test
    func overlappingLoadsShareOneLayoutRequest() async throws {
        let client = HomeStub(layout: try JSONDecoder().decode(HomeLayout.self, from: HomeFixture.layoutWithItems))
        await client.setSection("next_up", to: HomeFixture.rowWithOneCard)
        let model = makeModel(client)

        async let first: Void = model.load()
        async let second: Void = model.load()
        _ = await (first, second)

        #expect(await client.layoutCalls == 1)
        #expect(model.loading == .loaded)
        #expect(model.rows.map(\.id) == ["continue_watching", "next_up"])
    }

    /// Removing a Continue Watching card sends the documented dismissal body
    /// (its `progress_updated_at` only), refreshes the Continue Watching row
    /// from Silo and drops the card from the row.
    @Test
    func dismissingAContinueWatchingCardSendsItsProgressTokenAndDropsIt() async throws {
        let client = HomeStub(layout: try JSONDecoder().decode(HomeLayout.self, from: HomeFixture.layoutWithItems))
        await client.setSection("next_up", to: HomeFixture.rowWithOneCard)
        await client.setSection("continue_watching", to: HomeFixture.rowWithoutHeat)
        let model = makeModel(client)
        await model.load()

        let result = await model.dismiss(surface: "continue_watching", cardID: "movie:heat-1995")

        #expect(result == .dismissed)
        let sent = try #require(await client.dismissed.first)
        #expect(sent.surface == "continue_watching")
        #expect(sent.itemID == "movie:heat-1995")
        #expect(sent.body.progressUpdatedAt == "2026-01-02T03:04:05.000Z")
        #expect(sent.body.seriesID == nil)
        let json = try #require(await client.lastDismissalJSON)
        #expect(json.contains("progress_updated_at"))
        #expect(!json.contains("series_id"))
        #expect(!json.contains("null"))
        #expect(await client.fetchedSections.contains("continue_watching"))
        #expect(!model.rows.contains { row in row.items.contains { $0.id == "movie:heat-1995" } })
    }

    /// A refused dismissal leaves the page as the server has it and reports
    /// the server's own reason.
    @Test
    func aRefusedDismissalRestoresTheCard() async throws {
        let client = HomeStub(layout: try JSONDecoder().decode(HomeLayout.self, from: HomeFixture.layoutWithItems))
        await client.setSection("next_up", to: HomeFixture.rowWithOneCard)
        await client.setDismissalError(SiloAPIError.network(URLError(.cannotConnectToHost)))
        let model = makeModel(client)
        await model.load()

        let result = await model.dismiss(surface: "continue_watching", cardID: "movie:heat-1995")

        guard case .failed(let failure) = result else {
            Issue.record("Expected a refused dismissal, got \(result)")
            return
        }
        #expect(failure.code == "network_error")
        #expect(failure.message.contains("Continue Watching"))
        #expect(model.rows.contains { row in row.items.contains { $0.id == "movie:heat-1995" } })
    }

    @Test
    func aSessionThatHasEndedSaysSoInsteadOfLoading() async {
        let client = HomeStub(layout: nil)
        let model = HomeModel(
            client: client,
            baseURL: base,
            profile: profile,
            accountName: "laura",
            scope: { nil },
            posterWidth: { nil }
        )

        await model.load()

        guard case .failed(let failure) = model.loading else {
            Issue.record("Expected a failure, got \(model.loading)")
            return
        }
        #expect(failure.kind == .signedOut)
        #expect(await client.layoutCalls == 0)
    }

    /// `librariesLoaded` says whether the library list was actually read. A
    /// failed read keeps the previous list (never an empty "the profile has
    /// no libraries") and clears the flag; the sidebar reconciles its saved
    /// arrangement only against a loaded list, so a failed read cannot wipe
    /// the profile's pins.
    @Test
    func aLoadedPageReportsWhetherTheLibraryListWasRead() async throws {
        let client = HomeStub(layout: try JSONDecoder().decode(HomeLayout.self, from: HomeFixture.layoutWithItems))
        await client.setSection("next_up", to: HomeFixture.rowWithOneCard)
        let model = makeModel(client)

        #expect(model.librariesLoaded == false, "an unread list is not loaded")
        await model.load()
        #expect(model.librariesLoaded == true)
        #expect(model.libraries.map(\.id) == ["1"])

        // A refresh whose library read fails keeps the last list and says it
        // was not read.
        await client.setLibrariesFailure(true)
        model.invalidate()
        await model.load()
        #expect(model.loading == .loaded)
        #expect(model.librariesLoaded == false)
        #expect(model.libraries.map(\.id) == ["1"])

        // A later successful read updates the list and the flag.
        await client.setLibraries([Library(id: "2", name: "Shows", kind: .tvShows)])
        await client.setLibrariesFailure(false)
        // A normal Home read must retry an incomplete sidebar without explicit invalidation.
        await model.load()
        #expect(model.librariesLoaded == true)
        #expect(model.libraries.map(\.id) == ["2"])
    }

    /// A first load whose library read fails is loaded, with no libraries,
    /// but not *known* to have none (`librariesLoaded == false`).
    @Test
    func aFirstLoadWithAFailedLibraryReadIsLoadedButNotAuthoritative() async throws {
        let client = HomeStub(layout: try JSONDecoder().decode(HomeLayout.self, from: HomeFixture.layoutWithItems))
        await client.setSection("next_up", to: HomeFixture.rowWithOneCard)
        await client.setLibrariesFailure(true)
        let model = makeModel(client)

        await model.load()

        #expect(model.loading == .loaded)
        #expect(model.libraries.isEmpty)
        #expect(model.librariesLoaded == false)
    }

    // MARK: - Watchlist / favourite toggles beyond the Home rows

    /// Removing a title from the watchlist grid is the same `home.toggleCard`
    /// command Home's cards use, but the card is not on a Home row: the
    /// toggle reads the profile's membership and writes the opposite instead
    /// of failing because the card is not in `rows`.
    @Test
    func togglingAWatchlistCardThatIsNotOnHomeRemovesItFromTheServer() async throws {
        let client = HomeStub(layout: try JSONDecoder().decode(HomeLayout.self, from: HomeFixture.layoutWithItems))
        // One film on Home's Continue Watching row; another title is only on
        // the watchlist grid, so Home's rows do not carry it.
        await client.setWatchlistFlag("series:other", true)
        let model = makeModel(client)
        await model.load()
        #expect(model.rows.flatMap(\.items).contains { $0.id == "series:other" } == false)

        let result = await model.toggleWatchlist(cardID: "series:other")

        #expect(result == false, "it was listed, so the toggle removes it")
        #expect(await client.membershipReads.contains { !$0.0 && $0.1 == "series:other" })
        #expect(await client.watchlistWrites.last?.0 == "series:other")
        #expect(await client.watchlistWrites.last?.1 == false)
        #expect(await client.watchlistFlags["series:other"] == false)
    }

    /// Callers that know the target value (the card menu flips the flag it
    /// shows) set it directly, without a membership read.
    @Test
    func settingAWatchlistCardOffHomeWritesTheTargetValue() async throws {
        let client = HomeStub(layout: try JSONDecoder().decode(HomeLayout.self, from: HomeFixture.layoutWithItems))
        let model = makeModel(client)
        await model.load()

        let result = await model.setWatchlist(false, cardID: "series:other")

        #expect(result == false)
        #expect(await client.membershipReads.isEmpty)
        #expect(await client.watchlistWrites.last?.0 == "series:other")
        #expect(await client.watchlistWrites.last?.1 == false)
    }

    /// A card that IS on a Home row keeps its in-place update: every row
    /// showing it follows the confirmed flag, and a refusal rolls it back.
    @Test
    func togglingAHomeCardUpdatesTheRowInPlace() async throws {
        let client = HomeStub(layout: try JSONDecoder().decode(HomeLayout.self, from: HomeFixture.layoutWithItems))
        let model = makeModel(client)
        await model.load()
        // Heat is on the Continue Watching row with `in_watchlist: true`.
        let heat = model.rows.flatMap(\.items).first { $0.id == "movie:heat-1995" }
        #expect(heat?.userState?.inWatchlist == true)

        let removed = await model.toggleWatchlist(cardID: "movie:heat-1995")
        #expect(removed == false)
        #expect(model.rows.flatMap(\.items).first { $0.id == "movie:heat-1995" }?.userState?.inWatchlist == false)

        await client.failWatchlistWrites(SiloAPIError.network(URLError(.timedOut)))
        let refused = await model.toggleWatchlist(cardID: "movie:heat-1995")
        #expect(refused == nil)
        #expect(
            model.rows.flatMap(\.items).first { $0.id == "movie:heat-1995" }?.userState?.inWatchlist == false,
            "a refused write rolls the row back to the flag it had"
        )
    }

    /// The same off-Home path serves favourites: a card on the watchlist grid
    /// (or any other listing) can be favourited without being on Home.
    @Test
    func togglingAFavouriteOffHomeReadsMembershipThenWritesTheOpposite() async throws {
        let client = HomeStub(layout: try JSONDecoder().decode(HomeLayout.self, from: HomeFixture.layoutWithItems))
        await client.setFavoriteFlag("series:other", false)
        let model = makeModel(client)
        await model.load()

        let result = await model.toggleFavorite(cardID: "series:other")

        #expect(result == true)
        #expect(await client.membershipReads.contains { $0.0 && $0.1 == "series:other" })
        #expect(await client.favoriteWrites.last?.0 == "series:other")
        #expect(await client.favoriteWrites.last?.1 == true)
    }

    /// A refused write on an off-Home card reports failure and changes nothing.
    @Test
    func aRefusedOffHomeWriteReturnsNil() async throws {
        let client = HomeStub(layout: try JSONDecoder().decode(HomeLayout.self, from: HomeFixture.layoutWithItems))
        await client.failWatchlistWrites(SiloAPIError.network(URLError(.timedOut)))
        let model = makeModel(client)
        await model.load()

        let result = await model.setWatchlist(false, cardID: "series:other")

        #expect(result == nil)
        #expect(model.rows.flatMap(\.items).first { $0.id == "movie:heat-1995" }?.userState?.inWatchlist == true)
    }
}

/// The contract's fixtures, and two small shapes built from documented members.
enum HomeFixture {
    /// `get_home_layout_with_items_ok.json`.
    static let layoutWithItems = Data(#"""
    {
      "sections": [
        {"id": "continue_watching", "section_type": "continue_watching", "title": "Continue Watching",
         "featured": false, "item_limit": 20, "is_custom": false, "customized": false},
        {"id": "next_up", "section_type": "next_up", "title": "Next Up",
         "featured": false, "item_limit": 20, "is_custom": false, "customized": true}
      ],
      "included_sections": [
        {
          "id": "continue_watching", "section_type": "continue_watching", "title": "Continue Watching",
          "featured": false, "item_limit": 20, "total_count": 1, "is_custom": false, "customized": false,
          "items": [
            {
              "content_id": "movie:heat-1995", "type": "movie", "title": "Heat", "year": 1995, "runtime": 170,
              "genres": ["Crime"], "content_rating": "R", "status": "matched", "rating_imdb": 8.3,
              "position_seconds": 1200.5, "duration_seconds": 10200,
              "progress_updated_at": "2026-01-02T03:04:05.000Z",
              "poster_url": "https://s3.example.test/poster.jpg",
              "overlay_summary": {"resolution": "4K", "hdr": "Dolby Vision"},
              "item_source": "in_progress",
              "user_state": {"played": false, "is_favorite": false, "in_watchlist": true, "not_interested": false}
            }
          ]
        }
      ]
    }
    """#.utf8)

    /// Continue Watching after the server accepted the dismissal: the card is
    /// no longer in the row.
    static let rowWithoutHeat = Data(#"""
    {"id": "continue_watching", "section_type": "continue_watching", "title": "Continue Watching",
     "total_count": 0, "items": []}
    """#.utf8)

    /// A row that holds one card, as the row endpoint answers it.
    static let rowWithOneCard = Data(#"""
    {"id": "next_up", "section_type": "next_up", "title": "Next Up", "total_count": 1,
     "items": [{"content_id": "episode:1", "type": "episode", "title": "Pilot", "season_number": 1, "episode_number": 1}]}
    """#.utf8)

    /// A row the layout listed, answered with no cards.
    static let emptySection = Data(#"""
    {"id": "next_up", "section_type": "next_up", "title": "Next Up", "items": [], "total_count": 0}
    """#.utf8)

    static let oneEmptyIncludedRow = Data(#"""
    {"sections": [{"id": "popular", "section_type": "popular", "title": "Popular"}],
     "included_sections": [{"id": "popular", "section_type": "popular", "title": "Popular", "items": []}]}
    """#.utf8)

    static let collectionsRow = Data(#"""
    {
      "sections": [{"id": "nolan", "section_type": "collection_posters", "title": "Director spotlights"}],
      "included_sections": [{
        "id": "nolan", "section_type": "collection_posters", "title": "Director spotlights",
        "items": [], "total_count": 1,
        "collections": [{
          "id": "c-1", "source": "library", "title": "Nolan, in order", "item_count": 3,
          "poster_url": "https://s3.example.test/collection.jpg"
        }]
      }]
    }
    """#.utf8)

    static let featuredRow = Data(#"""
    {"sections": [{"id": "featured", "section_type": "carousel", "title": "Featured", "featured": true}],
     "included_sections": [{"id": "featured", "section_type": "carousel", "title": "Featured",
       "featured": true, "items": [{"content_id": "movie:x", "type": "movie", "title": "X"}]}]}
    """#.utf8)
}
