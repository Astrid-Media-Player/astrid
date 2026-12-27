//
//  HomeLayoutEditingTests.swift
//  AstridTests
//
//  Saving the profile's Home arrangement to Silo.
//

@testable import Astrid
import Foundation
import Testing

struct HomeLayoutEditingTests {
    private func row(
        _ id: String, at position: Int, featured: Bool = false, hidden: Bool = false, own: Bool = false
    ) -> HomeRowSetting {
        HomeRowSetting(
            id: id, sectionType: "recently_added", title: id, defaultTitle: own ? "" : id,
            featured: featured, hidden: hidden, isCustom: own, position: position)
    }

    private var page: [HomeRowSetting] {
        [row("a", at: 0, featured: true), row("b", at: 1), row("c", at: 2), row("mine", at: 3, own: true)]
    }

    private let mine = HomeRowOverride(
        id: "mine", position: 3, itemLimit: 12, isUserAdded: true, userSectionType: "hidden_gems",
        userConfig: .object(["library_ids": .array([.number(3)])]), userTitle: "Mine")

    @Test
    func onlyTheChangedRowIsNamed() throws {
        let edit = HomeLayoutEdit(changes: ["b": .init(hidden: true)])
        let set = try #require(edit.overrides(rows: page, saved: [mine], presets: [], newID: { "new" }))
        #expect(set.overrides == [HomeRowOverride(id: "new", sectionID: "b", hidden: true)])
        #expect(set.listedIDs == ["b"])
        #expect(HomeLayoutEdit().overrides(rows: page, saved: [mine], presets: []) == nil)
    }

    /// Another client's fields come back as they were saved.
    @Test
    func aChangeKeepsWhatElseWasSaved() throws {
        let saved = HomeRowOverride(
            id: "o-1", sectionID: "b", position: 7, title: "Old", itemLimit: 10, config: .object([:]))
        let edit = HomeLayoutEdit(changes: ["b": .init(title: ""), "mine": .init(title: " Gems ")])
        let set = try #require(edit.overrides(rows: page, saved: [saved, mine], presets: []))
        var expected = saved
        expected.title = ""
        var renamed = mine
        renamed.userTitle = "Gems"
        #expect(set.overrides == [expected, renamed])
    }

    @Test
    func movingARowPlacesEveryRowAndKeepsNewcomersInPlace() throws {
        // "c" appeared after the editor was opened.
        let edit = HomeLayoutEdit(order: ["mine", "b", "a", "gone"])
        let set = try #require(edit.overrides(rows: page, saved: [mine], presets: []))
        let positions = Dictionary(uniqueKeysWithValues: set.overrides.map { ($0.rowID, $0.position) })
        #expect(positions == ["mine": 0, "b": 1, "c": 2, "a": 3])
    }

    @Test
    func aPageHasOneBanner() throws {
        let edit = HomeLayoutEdit(changes: ["b": .init(hero: true)])
        let set = try #require(edit.overrides(rows: page, saved: [mine], presets: []))
        #expect(set.overrides.map(\.rowID) == ["a", "b"])
        #expect(set.overrides.map(\.featured) == [false, true])
    }

    /// The administrator's rows can be hidden, never deleted.
    @Test
    func onlyTheProfilesOwnRowsAreDeleted() throws {
        let edit = HomeLayoutEdit(deleted: ["mine", "a"])
        let set = try #require(edit.overrides(rows: page, saved: [mine], presets: []))
        #expect(set == HomeRowOverrideSet(overrides: [], listedIDs: ["mine"]))
    }

    @Test
    func aRepeatedSaveAddsTheRowOnce() throws {
        let preset = HomeRowPreset(
            key: "mood_comfort", displayName: "Comfort Rewatches", descriptionShort: "",
            defaultParams: .object(["mood": .string("comfort")]), recipe: "mood_collection")
        let id = UUID()
        let edit = HomeLayoutEdit(added: [.init(id: id, presetID: preset.id)])
        let set = try #require(edit.overrides(rows: page, saved: [], presets: [preset]))
        let added = try #require(set.overrides.first)
        #expect(added.position == 4)
        #expect(added.userSectionType == "mood_collection")
        #expect(added.userTitle == "Comfort Rewatches")
        #expect(set.listedIDs == [id.uuidString.lowercased()])

        let after = page + [row(added.id, at: 4, own: true)]
        #expect(edit.overrides(rows: after, saved: [added], presets: [preset]) == nil)
    }

    /// Silo contracts/api/v2/fixtures: get_profile_section_settings_ok,
    /// list_profile_section_overrides_ok.
    @Test
    func aSaveReadsThePageAgainAndSendsTheDocumentedBody() async throws {
        let settings = #"""
        {"items":[{"id":"s-continue","section_type":"continue_watching","title":"Keep watching",
         "default_title":"Continue Watching","featured":false,"item_limit":20,"hidden":true,"is_custom":false,
         "customized":true,"position":0},
        {"id":"o-2","section_type":"hidden_gems","title":"Hidden gems","default_title":"","featured":false,
         "item_limit":12,"hidden":false,"is_custom":true,"customized":false,"position":1,"config":{"library_ids":[3]}}]}
        """#
        let saved = #"""
        {"items":[{"id":"o-1","section_id":"s-continue","position":2,"hidden":true,"removed":false,"section_type":"",
         "title":"Keep watching","featured":false,"item_limit":10,"is_user_added":false,"user_section_type":"",
         "user_title":"","created_at":"2026-01-02T03:04:05.000Z","updated_at":"2026-01-02T03:04:05.000Z"},
        {"id":"o-2","section_id":"","position":null,"hidden":false,"removed":false,"section_type":"","title":"",
         "featured":null,"item_limit":null,"is_user_added":true,"user_section_type":"hidden_gems",
         "user_config":{"library_ids":[3]},"user_title":"Hidden gems","created_at":null,"updated_at":null}]}
        """#
        let rows = try JSONDecoder().decode([String: [HomeRowSetting]].self, from: Data(settings.utf8))["items"] ?? []
        let overrides = try JSONDecoder().decode([String: [HomeRowOverride]].self, from: Data(saved.utf8))["items"] ?? []
        let edit = HomeLayoutEdit(changes: ["s-continue": .init(hidden: false), "o-2": .init(hidden: true)])
        let set = try #require(edit.overrides(rows: rows, saved: overrides, presets: []))
        let body = try #require(
            JSONSerialization.jsonObject(with: JSONEncoder().encode(set)) as? [String: Any])
        #expect(body["listed_ids"] as? [String] == ["s-continue", "o-2"])
        let sent = try #require(body["overrides"] as? [[String: Any]])
        #expect(sent[0]["hidden"] as? Bool == false)
        #expect(sent[0]["item_limit"] as? Int == 10)
        #expect(sent[0]["position"] as? Int == 2)
        #expect(sent[1]["user_config"] as? [String: [Int]] == ["library_ids": [3]])
        // Silo refuses null for most members, so absent ones are left out.
        #expect(!sent[1].keys.contains("position"))
        #expect(!sent.contains { $0.values.contains { $0 is NSNull } })
    }

    @Test
    func resettingAddressesHomeOnly() async throws {
        let host = SiloStubHost([.noContent])
        defer { host.tearDown() }
        let scope = ProfileScope(baseURL: host.baseURL, accessToken: "tok", profileID: "p", profileToken: nil)
        try await HomeClient(session: SiloStubProtocol.session(), diagnostics: SiloDiagnostics()).resetHomeLayout(scope)
        let request = try #require(host.captured.first)
        #expect(request.method == "DELETE")
        #expect(request.url.path == "/api/v2/profile/sections")
        #expect(request.url.query == "scope=home")
    }

    @Test
    func theGalleryLeavesOutRowsThatNeedMoreChoices() throws {
        func recipe(_ type: String, adminOnly: Bool = false) -> String {
            #"{"type":"\#(type)","category":"c","avoid_duplicates":false,"supports_rotation":false,"#
                + #""admin_only":\#(adminOnly),"presets":[{"key":"k","display_name":"N","icon":"i","#
                + #""description_short":"d","description_long":"","default_params":{}}]}"#
        }
        let recipes = [recipe("random"), recipe("collection"), recipe("next_up"), recipe("secret", adminOnly: true)]
        let json = #"{"categories":[{"category":"c","recipes":[\#(recipes.joined(separator: ","))]}]}"#
        let catalog = try JSONDecoder().decode(HomeRowCatalog.self, from: Data(json.utf8))
        #expect(catalog.offered.map(\.id) == ["random/k"])
    }
}
