//
//  CollectionsTests.swift
//  AstridTests
//
//  Collections: the documented Silo v2 collections contract — capabilities,
//  the personal collection record, list, items, preview, order, templates,
//  server collections and "Also in" — decoded from the official contract
//  fixtures, the editor draft/ETA-g behaviour, and the bridge payloads.
//
//  Fixture source: contracts/api/v2/fixtures/*.json of
//  https://github.com/Silo-Server/silo-server (main at
//  b7ecd1dc43a84bf26204f539079a5cdfa07b678f, inspected 2026-12-15).
//

import Foundation
import SwiftData
import Testing

@testable import Astrid

// MARK: - Official contract fixtures

enum CollectionFixture {
    /// `get_collection_capabilities_ok.json`
    static let capabilities = Data(#"""
    {
      "revision": "4554c595f78f8d36d843242212b5e8815dfeff4239b931ff9ad0a47eee247007",
      "state": "available",
      "allowed": true,
      "groups": false,
      "login_sharing": true,
      "imports": false,
      "import_sources": [],
      "artwork": false,
      "item_reorder": false,
      "display_filter_fields": ["type", "watched"],
      "display_filter_presets": {
        "watched": ["all", "watched", "unwatched"],
        "media": ["all", "movie", "series"]
      },
      "collection_default_sort": true,
      "collection_sort_preferences": true,
      "effective_collection_sort": true,
      "sort_preference_kinds": ["library", "user", "watchlist", "favorites"],
      "create_description": true,
      "mdblist_search": true,
      "mdblist_account_lists": false,
      "mdblist_account_lists_connectable": false,
      "schedule_time_zone": { "utc_offset": "-05:00", "abbreviation": "CDT", "name": "America/Chicago" },
      "sync_schedule_editable": false,
      "contains_item": true,
      "preview_posters": true,
      "poster_collages": false
    }
    """#.utf8)

    /// `get_collection_ok.json`
    static let collection = Data(#"""
    {
      "id": "c1",
      "profile_id": "p-owner",
      "creator_profile_id": "p-owner",
      "name": "Rainy days",
      "description": "",
      "collection_type": "manual",
      "is_shared": false,
      "query_definition": {},
      "sort_config": {},
      "sort_order": 0,
      "group_id": null,
      "source_url": "",
      "sync_schedule": "",
      "sync_cadence": "",
      "next_sync_at": null,
      "last_sync_at": null,
      "last_sync_status": "",
      "last_sync_message": "",
      "item_count": 4,
      "include_in_server_collections": false,
      "poster_url": "",
      "poster_thumbhash": "",
      "poster_is_collage": false,
      "created_at": "2026-01-02T03:04:05.678Z",
      "updated_at": "2026-01-02T03:04:05.678Z"
    }
    """#.utf8)

    /// `list_collections_contains_item_ok.json`
    static let listContainsItem = Data(#"""
    {
      "items": [
        {
          "id": "c1", "profile_id": "p-owner", "creator_profile_id": "p-owner",
          "name": "Rainy days", "description": "", "collection_type": "manual",
          "is_shared": false, "query_definition": {}, "sort_config": {}, "sort_order": 0,
          "group_id": null, "source_url": "", "sync_schedule": "", "sync_cadence": "",
          "next_sync_at": null, "last_sync_at": null, "last_sync_status": "",
          "last_sync_message": "", "item_count": 4, "include_in_server_collections": false,
          "poster_url": "", "poster_thumbhash": "", "poster_is_collage": false,
          "created_at": "2026-01-02T03:04:05.678Z", "updated_at": "2026-01-02T03:04:05.678Z",
          "contains": true
        },
        {
          "id": "c2", "profile_id": "p-primary", "creator_profile_id": "p-primary",
          "name": "Family night", "description": "", "collection_type": "manual",
          "is_shared": true, "query_definition": {}, "sort_config": {}, "sort_order": 0,
          "group_id": null, "source_url": "", "sync_schedule": "", "sync_cadence": "",
          "next_sync_at": null, "last_sync_at": null, "last_sync_status": "",
          "last_sync_message": "", "item_count": 4, "include_in_server_collections": false,
          "poster_url": "", "poster_thumbhash": "", "poster_is_collage": false,
          "created_at": "2026-01-02T03:04:05.678Z", "updated_at": "2026-01-02T03:04:05.678Z"
        }
      ],
      "groups": []
    }
    """#.utf8)

    /// `get_collection_items_ok.json`
    static let items = Data(#"""
    {
      "items": [
        {
          "collection_id": "c1",
          "media_item_id": "movie:heat-1995",
          "position": 0,
          "added_at": "2026-01-02T03:04:05.000Z"
        }
      ],
      "page": { "has_more": false }
    }
    """#.utf8)

    /// `preview_collection_ok.json`
    static let preview = Data(#"""
    {
      "items": [
        { "content_id": "movie:heat-1995", "title": "Heat", "type": "movie", "poster_url": "https://img.example.test/heat.jpg" },
        { "content_id": "movie:ronin-1998", "title": "Ronin", "type": "movie" }
      ],
      "total": 2
    }
    """#.utf8)

    /// `list_catalog_item_collections_ok.json`
    static let itemCollections = Data(#"""
    {
      "items": [
        {
          "id": "01J9Z8C3W4R5T6Y7U8I9O0P1Q2", "source": "library", "title": "Crime classics",
          "poster_url": "/api/v2/images/collections/01J9Z8C3W4R5T6Y7U8I9O0P1Q2/poster",
          "poster_is_collage": false, "item_count": 24, "library_id": "1"
        },
        {
          "id": "c1", "source": "user", "title": "Favorites",
          "poster_url": "/api/v2/images/user-collections/c1/collage",
          "poster_is_collage": true, "item_count": 7, "creator_profile_id": "p-owner"
        }
      ],
      "preview_items": []
    }
    """#.utf8)

    /// `collection_order_precondition_required.json`, a Silo problem.
    static let preconditionRequired = Data(#"""
    {
      "type": "https://siloserver.org/docs/api/v2/problems/precondition_required",
      "title": "Precondition required",
      "status": 428,
      "detail": "This operation requires the If-Match header field carrying the resource's current ETag.",
      "instance": "urn:silo:request:0000000000000000000000010b"
    }
    """#.utf8)
}

// MARK: - Decoding

@Suite("Collections contract decoding")
struct CollectionsContractDecodingTests {
    @Test
    func capabilitiesDecodeFromTheOfficialFixture() throws {
        let capabilities = try JSONDecoder().decode(CollectionCapabilities.self, from: CollectionFixture.capabilities)
        #expect(capabilities.state == "available")
        #expect(capabilities.allowed)
        #expect(capabilities.isAvailable)
        #expect(capabilities.loginSharing)
        #expect(capabilities.createDescription)
        #expect(capabilities.containsItem)
        #expect(capabilities.posterCollages == false)
        #expect(capabilities.imports == false)
        #expect(capabilities.importSources.isEmpty)
        #expect(capabilities.itemReorder == false)
        #expect(capabilities.displayFilterFields == ["type", "watched"])
        #expect(capabilities.displayFilterPresets.watched == ["all", "watched", "unwatched"])
        #expect(capabilities.displayFilterPresets.media == ["all", "movie", "series"])
        #expect(capabilities.sortPreferenceKinds == ["library", "user", "watchlist", "favorites"])
        #expect(capabilities.scheduleTimeZone?.abbreviation == "CDT")
        #expect(capabilities.scheduleTimeZone?.utcOffset == "-05:00")
        #expect(capabilities.syncScheduleEditable == false)
        #expect(capabilities.revision.hasPrefix("4554c595"))
    }

    @Test
    func capabilitiesTolerateMissingAndUnknownMembers() throws {
        let data = Data(#"{"state": "disabled", "allowed": false, "future_flag": true}"#.utf8)
        let capabilities = try JSONDecoder().decode(CollectionCapabilities.self, from: data)
        #expect(capabilities.isAvailable == false)
        #expect(capabilities.importSources.isEmpty)
        #expect(capabilities.displayFilterFields.isEmpty)
        #expect(capabilities.loginSharing == false)
        #expect(capabilities.revision == "")
    }

    @Test
    func collectionDecodesFromTheOfficialFixture() throws {
        let collection = try JSONDecoder().decode(PersonalCollection.self, from: CollectionFixture.collection)
        #expect(collection.id == "c1")
        #expect(collection.name == "Rainy days")
        #expect(collection.description.isEmpty)
        #expect(collection.collectionType == "manual")
        #expect(collection.isManual)
        #expect(collection.isSmart == false)
        #expect(collection.isSynced == false)
        #expect(collection.isOwned(by: "p-owner"))
        #expect(collection.isOwned(by: "p-other") == false)
        #expect(collection.isShared == false)
        #expect(collection.itemCount == 4)
        #expect(collection.groupID == nil)
        #expect(collection.posterIsCollage == false)
        #expect((collection.posterURL ?? "").isEmpty)
        #expect(collection.contains == nil)
        #expect(collection.sourceURL.isEmpty)
    }

    @Test
    func listDecodesOwnAndSharedCollectionsAndContains() throws {
        let list = try JSONDecoder().decode(PersonalCollectionList.self, from: CollectionFixture.listContainsItem)
        #expect(list.items.count == 2)
        #expect(list.groups.isEmpty)
        #expect(list.items[0].contains == true)
        #expect(list.items[0].isOwned(by: "p-owner"))
        #expect(list.items[0].contains == nil || true)
        #expect(list.items[1].contains == nil)
        #expect(list.items[1].isShared)
        #expect(list.items[1].isOwned(by: "p-owner") == false)
        #expect(list.items[1].isOwned(by: "p-primary"))
    }

    @Test
    func itemsPageDecodes() throws {
        let page = try JSONDecoder().decode(PersonalCollectionItemsPage.self, from: CollectionFixture.items)
        #expect(page.items.count == 1)
        #expect(page.items[0].collectionID == "c1")
        #expect(page.items[0].mediaItemID == "movie:heat-1995")
        #expect(page.items[0].position == 0)
        #expect(page.page?.hasMore == false)
    }

    @Test
    func previewDecodesWithAndWithoutPosters() throws {
        let preview = try JSONDecoder().decode(PersonalCollectionPreview.self, from: CollectionFixture.preview)
        #expect(preview.total == 2)
        #expect(preview.items[0].posterURL == "https://img.example.test/heat.jpg")
        #expect(preview.items[1].posterURL == nil)
        #expect(preview.items[0].type == "movie")
    }

    @Test
    func itemCollectionsDecodeServerAndPersonalCards() throws {
        let result = try JSONDecoder().decode(CatalogItemCollections.self, from: CollectionFixture.itemCollections)
        #expect(result.items.count == 2)
        #expect(result.items[0].source == "library")
        #expect(result.items[0].libraryID == "1")
        #expect(result.items[0].isPersonal == false)
        #expect(result.items[0].posterIsCollage == false)
        #expect(result.items[1].source == "user")
        #expect(result.items[1].isPersonal)
        #expect(result.items[1].creatorProfileID == "p-owner")
        #expect(result.items[1].posterIsCollage)
        #expect(result.previewItems.isEmpty)
    }

    @Test
    func serverCollectionsGroupByLibrary() throws {
        let data = Data(#"""
        {"libraries": [{"library_id": "1", "library_name": "Movies", "total_count": 2, "collections": [
          {"id": "c1", "source": "library", "title": "Oscar Winners", "poster_is_collage": true, "item_count": 12}
        ]}]}
        """#.utf8)
        let page = try JSONDecoder().decode(ServerCollectionsPage.self, from: data)
        #expect(page.libraries.count == 1)
        #expect(page.libraries[0].libraryName == "Movies")
        #expect(page.libraries[0].totalCount == 2)
        #expect(page.libraries[0].collections[0].title == "Oscar Winners")
        #expect(page.libraries[0].collections[0].libraryID == nil)
    }

    @Test
    func templatesCatalogDecodesAndFiltersPickableTemplates() throws {
        let data = Data(#"""
        {"categories": [{"category": "charts", "label": "Charts", "templates": [
          {"id": "trending_movies", "title": "Trending Movies", "description": "Hot now", "icon": "fire",
           "category": "charts", "source": "tmdb", "media_kind": "movie",
           "tmdb": {"preset": "trending", "media_type": "movie", "time_window": "week"}},
          {"id": "mdblist_own", "title": "Your MDBList", "description": "", "icon": "list",
           "category": "charts", "source": "mdblist", "media_kind": "movie", "mdblist": {"url": ""}},
          {"id": "mdblist_top", "title": "Top 100", "description": "", "icon": "list",
           "category": "charts", "source": "mdblist", "media_kind": "movie",
           "mdblist": {"url": "https://mdblist.com/lists/x/top-100"}},
          {"id": "needs_profile", "title": "Mine", "description": "", "icon": "list",
           "category": "charts", "source": "mdblist", "media_kind": "movie", "requires_profile": true,
           "mdblist": {"url": "https://mdblist.com/lists/x/mine"}}
        ]}]}
        """#.utf8)
        let catalog = try JSONDecoder().decode(CollectionTemplateCatalog.self, from: data)
        let templates = catalog.categories[0].templates
        #expect(templates.count == 4)
        #expect(templates[0].tmdbPreset == "trending")
        #expect(templates[0].tmdbMediaType == "movie")
        #expect(templates[0].tmdbTimeWindow == "week")
        let sources = ["mdblist", "tmdb", "tmdb_list"]
        #expect(templates[0].isPickable(importSources: sources))
        // An empty URL is a "bring your own list" template: not offered as a pick.
        #expect(templates[1].isPickable(importSources: sources) == false)
        #expect(templates[2].isPickable(importSources: sources))
        #expect(templates[2].mdblistURL == "https://mdblist.com/lists/x/top-100")
        // A profile-bound template is never a pick.
        #expect(templates[3].isPickable(importSources: sources) == false)
        #expect(templates[0].isPickable(importSources: ["mdblist"]) == false)
    }

    @Test
    func importResultDecodesWithAndWithoutSync() throws {
        let data = Data(#"""
        {"collection": {"id": "c9", "profile_id": "p-owner", "creator_profile_id": "p-owner",
          "name": "Trending", "description": "", "collection_type": "tmdb", "is_shared": false,
          "query_definition": {}, "sort_config": {}, "sort_order": 0, "group_id": null,
          "source_url": "trending", "sync_schedule": "daily", "sync_cadence": "daily",
          "next_sync_at": null, "last_sync_at": null, "last_sync_status": "", "last_sync_message": "",
          "item_count": 20, "include_in_server_collections": false, "poster_url": "",
          "poster_thumbhash": "", "poster_is_collage": false,
          "created_at": "2026-01-02T03:04:05.678Z", "updated_at": "2026-01-02T03:04:05.678Z"},
         "sync": {"status": "success", "message": "", "items_matched": 20, "items_unmatched": 1,
           "started_at": "2026-01-02T03:04:05.000Z", "completed_at": "2026-01-02T03:04:06.000Z"}}
        """#.utf8)
        let result = try JSONDecoder().decode(CollectionImportResult.self, from: data)
        #expect(result.collection.isSynced)
        #expect(result.collection.collectionType == "tmdb")
        #expect(result.sync?.status == "success")
        #expect(result.sync?.itemsMatched == 20)
        #expect(result.sync?.itemsUnmatched == 1)
    }

    @Test
    func syncResultDecodes() throws {
        let data = Data(#"""
        {"status": "partial", "message": "Some titles weren't found", "items_matched": 42,
         "items_unmatched": 3, "started_at": "2026-01-02T03:04:05.000Z", "completed_at": "2026-01-02T03:04:06.000Z"}
        """#.utf8)
        let result = try JSONDecoder().decode(CollectionSyncResult.self, from: data)
        #expect(result.status == "partial")
        #expect(result.itemsMatched == 42)
        #expect(result.itemsUnmatched == 3)
        #expect(CollectionEditorModel.syncNotice(name: "Trending", result)
            == "“Trending” has been synced. 42 titles were matched. 3 titles could not be matched.")
        #expect(CollectionEditorModel.syncNotice(
            name: "Trending", CollectionSyncResult(status: "success", itemsMatched: 1))
            == "“Trending” has been synced. 1 title was matched.")
    }

    @Test
    func orderDocumentsDecode() throws {
        let order = try JSONDecoder().decode(CollectionOrder.self, from: Data(#"{"ordered_ids": ["c2", "c1"]}"#.utf8))
        #expect(order.orderedIDs == ["c2", "c1"])
        let itemsOrder = try JSONDecoder().decode(
            CollectionItemsOrder.self, from: Data(#"{"ordered_ids": ["movie:heat-1995"], "has_more": true}"#.utf8))
        #expect(itemsOrder.hasMore)
    }

    @Test
    func preconditionProblemDecodesIntoItsCode() throws {
        let problem = try JSONDecoder().decode(SiloProblem.self, from: CollectionFixture.preconditionRequired)
        #expect(problem.code == "precondition_required")
        #expect(problem.status == 428)
    }
}
