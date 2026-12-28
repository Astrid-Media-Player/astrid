//
//  WebSessionController+HomeLayout.swift
//  Astrid
//
//  Editing the rows of Home.
//

import Foundation

nonisolated struct WebHomeLayoutRow: Encodable, Sendable {
    let id: String
    let title: String
    /// The name a rename can go back to. Empty for a row the profile added.
    let defaultTitle: String
    let own: Bool
    let hidden: Bool
    let hero: Bool
    let canBeHero: Bool
}

nonisolated struct WebHomeLayoutPreset: Encodable, Sendable {
    let id: String
    let title: String
    let detail: String
}

nonisolated struct WebHomeLayout: Encodable, Sendable {
    let rows: [WebHomeLayoutRow]
    let presets: [WebHomeLayoutPreset]
}

extension WebSessionController {
    /// `personal.homeLayout`, `personal.homeLayoutSave` and
    /// `personal.homeLayoutReset`.
    func handleHomeLayoutCommand(_ command: String, _ payload: [String: WebJSON]?) async throws -> WebJSON? {
        let isSave = command == WebBridgeCommands.personalHomeLayoutSave
        let fields = try Self.requireObject(payload, allowed: isSave ? ["edit"] : [])
        guard let model = homeModel, let scope = await model.scope() else {
            throw WebBridgeError(.internalError, "not on the home screen")
        }
        let client = HomeClient()
        do {
            switch command {
            case WebBridgeCommands.personalHomeLayout:
                return try await WebJSON.encode(homeLayout(client, scope, model.terminology))
            case WebBridgeCommands.personalHomeLayoutSave:
                let edit = try Self.homeLayoutEdit(fields["edit"])
                try await Self.requireHomeLayoutEditing(client, scope)
                try await client.saveHomeLayout(edit, scope)
            default:
                try await client.resetHomeLayout(scope)
            }
        } catch let error as SiloAPIError {
            throw WebBridgeError(.internalError, AccountPreferencesModel.describeWriteFailure(error))
        }
        await homeRowsDidChange(model, reason: command)
        return nil
    }

    private func homeLayout(
        _ client: HomeClient, _ scope: ProfileScope, _ terminology: LibraryTerminology
    ) async throws -> WebHomeLayout {
        try await Self.requireHomeLayoutEditing(client, scope)
        async let settings = client.homeRowSettings(scope)
        // Rows can still be arranged when the gallery cannot be read.
        async let presets = try? client.homeRowPresets(scope)
        return try await WebHomeLayout(
            rows: settings.map { WebHomeLayoutRow($0, terminology) },
            presets: (presets ?? []).map {
                WebHomeLayoutPreset(id: $0.id, title: $0.displayName, detail: $0.descriptionShort)
            })
    }

    private static func requireHomeLayoutEditing(_ client: HomeClient, _ scope: ProfileScope) async throws {
        guard try await client.canEditHomeLayout(scope) else {
            throw WebBridgeError(.internalError, "Update Silo to edit Home from Astrid.")
        }
    }

    private static func homeLayoutEdit(_ value: WebJSON?) throws -> HomeLayoutEdit {
        guard let edit = try? value?.decode(HomeLayoutEdit.self),
              edit.changes.values.allSatisfy({ ($0.title?.count ?? 0) <= 200 }) else {
            throw WebBridgeError.invalidPayload("\"edit\" is not a Home layout edit")
        }
        return edit
    }
}

private nonisolated extension WebHomeLayoutRow {
    init(_ row: HomeRowSetting, _ words: LibraryTerminology) {
        self.init(
            id: row.id,
            title: words.displayTitle(title: row.title, titleKey: row.titleKey, titleArgs: row.titleArgs),
            defaultTitle: words.displayTitle(
                title: row.defaultTitle, titleKey: row.defaultTitleKey, titleArgs: row.defaultTitleArgs),
            own: row.isCustom, hidden: row.hidden, hero: row.featured, canBeHero: row.canBeHero)
    }
}
