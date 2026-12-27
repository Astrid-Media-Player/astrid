//
//  HomeLayoutEditing.swift
//  Astrid
//
//  The profile's own arrangement of Home. Silo keeps it, so every client the
//  profile uses shows the same rows. Astrid never saves any of it on the Mac.
//

import Foundation

/// `ProfileSectionSetting`: one Home row as the profile sees it, hidden ones
/// included.
nonisolated struct HomeRowSetting: Decodable, Equatable, Sendable {
    let id: String
    let sectionType: String
    let title: String
    var titleKey: String?
    var titleArgs: [String: String]?
    /// The administrator's title. Empty for a row the profile added.
    let defaultTitle: String
    var defaultTitleKey: String?
    var defaultTitleArgs: [String: String]?
    let featured: Bool
    let hidden: Bool
    let isCustom: Bool
    let position: Int

    private enum CodingKeys: String, CodingKey {
        case id, title, featured, hidden, position
        case sectionType = "section_type"
        case titleKey = "title_key"
        case titleArgs = "title_args"
        case defaultTitle = "default_title"
        case defaultTitleKey = "default_title_key"
        case defaultTitleArgs = "default_title_args"
        case isCustom = "is_custom"
    }

    /// A row of collections has no title to show as the banner.
    var canBeHero: Bool { sectionType != "collection_posters" }
}

/// `SectionOverride` as read and as written. Members Astrid does not edit are
/// carried through, so a save never drops what another client set.
nonisolated struct HomeRowOverride: Codable, Equatable, Sendable {
    var id = ""
    var sectionID = ""
    var position: Int?
    var hidden = false
    var removed = false
    var sectionType = ""
    var title = ""
    var featured: Bool?
    var itemLimit: Int?
    var config: WebJSON?
    var isUserAdded = false
    var userSectionType = ""
    var userConfig: WebJSON?
    var userTitle = ""

    private enum CodingKeys: String, CodingKey {
        case id, position, hidden, removed, title, featured, config
        case sectionID = "section_id"
        case sectionType = "section_type"
        case itemLimit = "item_limit"
        case isUserAdded = "is_user_added"
        case userSectionType = "user_section_type"
        case userConfig = "user_config"
        case userTitle = "user_title"
    }

    /// The id its row has on the page.
    var rowID: String { sectionID.isEmpty ? id : sectionID }
}

/// `SectionOverrideSet`. Silo replaces the listed rows' overrides and keeps
/// every other one.
nonisolated struct HomeRowOverrideSet: Encodable, Equatable, Sendable {
    let overrides: [HomeRowOverride]
    let listedIDs: [String]
    private enum CodingKeys: String, CodingKey { case overrides, listedIDs = "listed_ids" }
}

/// A row the profile can add as it is, without further choices.
nonisolated struct HomeRowPreset: Decodable, Equatable, Sendable {
    let key: String
    let displayName: String
    let descriptionShort: String
    let defaultParams: WebJSON
    /// The recipe it belongs to, which the preset itself does not name.
    var recipe = ""

    private enum CodingKeys: String, CodingKey {
        case key
        case displayName = "display_name"
        case descriptionShort = "description_short"
        case defaultParams = "default_params"
    }

    var id: String { "\(recipe)/\(key)" }
}

nonisolated struct HomeRowRecipe: Decodable, Sendable {
    let type: String
    let presets: [HomeRowPreset]
    let adminOnly: Bool
    private enum CodingKeys: String, CodingKey { case type, presets, adminOnly = "admin_only" }
}

/// `RecipeCatalog`.
nonisolated struct HomeRowCatalog: Decodable, Sendable {
    struct Category: Decodable, Sendable { let recipes: [HomeRowRecipe] }

    let categories: [Category]

    /// Recipes that need titles, rules or collections picked first, and those
    /// Silo no longer takes new rows of.
    private static let notOffered: Set<String> = [
        "collection", "collection_posters", "custom_filter", "admin_curated_list", "genre", "award_winners", "next_up"
    ]

    var offered: [HomeRowPreset] {
        categories.flatMap(\.recipes)
            .filter { !$0.adminOnly && !Self.notOffered.contains($0.type) }
            .flatMap { recipe in
                recipe.presets.map { preset in
                    var preset = preset
                    preset.recipe = recipe.type
                    return preset
                }
            }
    }
}

/// What the viewer changed, and nothing else: it is applied to the page as
/// Silo has it when saving, so a change made meanwhile elsewhere survives.
nonisolated struct HomeLayoutEdit: Decodable, Equatable, Sendable {
    struct Change: Decodable, Equatable, Sendable {
        var hidden: Bool?
        /// Empty for the row's original name.
        var title: String?
        var hero: Bool?
    }

    struct Addition: Decodable, Equatable, Sendable {
        /// The new row's id, chosen before saving so a repeated save adds it once.
        let id: UUID
        let presetID: String
        var rowID: String { id.uuidString.lowercased() }
    }

    /// Every row in its new order, or nil when the order was left alone.
    var order: [String]?
    var changes: [String: Change] = [:]
    var added: [Addition] = []
    /// Rows the profile had added itself. Others can only be hidden.
    var deleted: [String] = []

    /// The overrides to save, or nil when nothing differs.
    func overrides(
        rows page: [HomeRowSetting], saved: [HomeRowOverride], presets: [HomeRowPreset],
        newID: () -> String = { UUID().uuidString.lowercased() }
    ) -> HomeRowOverrideSet? {
        let gone = page.filter { $0.isCustom && deleted.contains($0.id) }.map(\.id)
        let kept = page.filter { !gone.contains($0.id) }
        // Silo applies the last saved override of a row.
        let savedByRow = Dictionary(saved.map { ($0.rowID, $0) }, uniquingKeysWith: { $1 })
        let additions = newRows(presets, after: page)
        let positions = order.map { Self.arrange(kept.map(\.id) + additions.map(\.id), as: $0) }
        let hero = changes.first { $0.value.hero == true }?.key

        var written: [HomeRowOverride] = []
        for row in kept {
            let before = savedByRow[row.id]
            guard before != nil || !row.isCustom else { continue }
            let original = before ?? HomeRowOverride(sectionID: row.id)
            var override = original
            override.position = positions?[row.id] ?? override.position
            apply(changes[row.id], to: &override, defaultTitle: row.defaultTitle)
            if let hero, hero != row.id, row.featured || (override.featured == true && !row.hidden) {
                override.featured = false
            }
            guard override != original else { continue }
            if override.id.isEmpty { override.id = newID() }
            written.append(override)
        }
        for addition in additions {
            var override = addition
            override.position = positions?[addition.id] ?? addition.position
            apply(changes[addition.id], to: &override, defaultTitle: "")
            written.append(override)
        }
        guard !written.isEmpty || !gone.isEmpty else { return nil }
        return HomeRowOverrideSet(overrides: written, listedIDs: written.map(\.rowID) + gone)
    }

    private func newRows(_ presets: [HomeRowPreset], after page: [HomeRowSetting]) -> [HomeRowOverride] {
        let end = (page.map(\.position).max() ?? -1) + 1
        return added.filter { row in !page.contains { $0.id == row.rowID } }.enumerated().compactMap { offset, row in
            guard let preset = presets.first(where: { $0.id == row.presetID }) else { return nil }
            return HomeRowOverride(
                id: row.rowID, position: end + offset, isUserAdded: true, userSectionType: preset.recipe,
                userConfig: preset.defaultParams, userTitle: preset.displayName)
        }
    }

    private func apply(_ change: Change?, to override: inout HomeRowOverride, defaultTitle: String) {
        guard let change else { return }
        override.hidden = change.hidden ?? override.hidden
        override.featured = change.hero ?? override.featured
        guard let title = change.title?.trimmingCharacters(in: .whitespacesAndNewlines) else { return }
        if !override.sectionID.isEmpty {
            // Following the original name again also follows a later rename.
            override.title = title == defaultTitle ? "" : title
        } else if !title.isEmpty {
            override.userTitle = title
        }
    }

    /// Positions in the wanted order. A row that order does not know, because it
    /// appeared since, stays behind the row it follows now.
    private static func arrange(_ current: [String], as wanted: [String]) -> [String: Int] {
        let known = Set(current)
        var result: [String] = []
        for id in wanted where known.contains(id) && !result.contains(id) { result.append(id) }
        for (index, id) in current.enumerated() where !result.contains(id) {
            let previous = index > 0 ? result.firstIndex(of: current[index - 1]) : nil
            result.insert(id, at: previous.map { $0 + 1 } ?? 0)
        }
        return Dictionary(uniqueKeysWithValues: result.enumerated().map { ($1, $0) })
    }
}

private nonisolated struct HomeLayoutItems<Item: Decodable & Sendable>: Decodable, Sendable { let items: [Item] }

private nonisolated struct HomeLayoutFlags: Decodable, Sendable {
    let scopedReplace: Bool?
    private enum CodingKeys: String, CodingKey { case scopedReplace = "scoped_override_replace" }
}

extension HomeClient {
    /// Whether the server saves single rows (`getProfileSectionFlags`). One that
    /// does not could replace the whole page with the few rows Astrid sends.
    func canEditHomeLayout(_ scope: ProfileScope) async throws -> Bool {
        try await get(
            homeLayoutURL("/flags", scope), scope: scope, decoding: HomeLayoutFlags.self,
            operationName: "getProfileSectionFlags").scopedReplace == true
    }

    /// `getProfileSectionSettings`.
    func homeRowSettings(_ scope: ProfileScope) async throws -> [HomeRowSetting] {
        try await get(
            homeLayoutURL("/settings", scope), scope: scope, decoding: HomeLayoutItems<HomeRowSetting>.self,
            operationName: "getProfileSectionSettings").items
    }

    /// `listSectionRecipes`: the rows a profile may add as they are.
    func homeRowPresets(_ scope: ProfileScope) async throws -> [HomeRowPreset] {
        let url = SiloRequestURL.make(path: "/api/v2/sections/recipes", baseURL: scope.baseURL)
        return try await get(
            url, scope: scope, decoding: HomeRowCatalog.self, operationName: "listSectionRecipes").offered
    }

    /// `replaceProfileSectionOverrides`, for the changed rows only.
    func saveHomeLayout(_ edit: HomeLayoutEdit, _ scope: ProfileScope) async throws {
        let url = homeLayoutURL("", scope)
        async let rows = homeRowSettings(scope)
        async let saved = get(
            url, scope: scope, decoding: HomeLayoutItems<HomeRowOverride>.self,
            operationName: "listProfileSectionOverrides").items
        let presets = edit.added.isEmpty ? [] : try await homeRowPresets(scope)
        guard let body = try await edit.overrides(rows: rows, saved: saved, presets: presets) else { return }
        var request = URLRequest(url: url)
        request.httpMethod = "PUT"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try diagnostics.encodeBody(
            body, method: "PUT", url: url, context: .profile(scope), operationName: "replaceProfileSectionOverrides")
        try await sendWithoutResponse(request, scope: scope, operationName: "replaceProfileSectionOverrides")
    }

    /// `resetProfileSectionOverrides`: back to the administrator's Home.
    func resetHomeLayout(_ scope: ProfileScope) async throws {
        var request = URLRequest(url: homeLayoutURL("", scope))
        request.httpMethod = "DELETE"
        try await sendWithoutResponse(request, scope: scope, operationName: "resetProfileSectionOverrides")
    }

    private func homeLayoutURL(_ path: String, _ scope: ProfileScope) -> URL {
        var url = SiloRequestURL.make(path: "/api/v2/profile/sections\(path)", baseURL: scope.baseURL)
        if path != "/flags" { url.append(queryItems: [URLQueryItem(name: "scope", value: "home")]) }
        return url
    }
}
