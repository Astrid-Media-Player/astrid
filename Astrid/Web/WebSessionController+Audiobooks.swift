import Foundation

nonisolated struct WebAudiobookGroups: Encodable {
    struct Item: Encodable {
        let name: String
        let count: Int
        let duration: Double
        let cover: String?
    }

    let items: [Item]
    let nextCursor: String?
}

extension WebSessionController {
    func handleAudiobookGroups(_ payload: [String: WebJSON]?) async throws -> WebAudiobookGroups {
        let fields = try Self.requireObject(payload, allowed: ["libraryID", "axis", "sort", "search", "cursor"])
        let id = try Self.stringField(fields, "libraryID")
        guard let home = homeModel,
              home.libraries.contains(where: { $0.id == id && $0.kind == .audiobooks }),
              let axis = AudiobookGroupPage.Axis(rawValue: try Self.stringField(fields, "axis")),
              let sort = AudiobookGroupPage.Sort(rawValue: try Self.stringField(fields, "sort")),
              let scope = await home.scope() else { throw WebBridgeError.invalidPayload("invalid audiobook group") }
        let result = try await HomeClient().audiobookGroups(
            AudiobookGroupQuery(libraryID: id, axis: axis, sort: sort, search: fields["search"]?.stringValue,
            cursor: fields["cursor"]?.stringValue), scope: scope)
        return WebAudiobookGroups(items: result.items.map { group in
            WebAudiobookGroups.Item(
                name: group.name, count: group.count, duration: group.duration,
                cover: ArtworkURLResolver.displayString(group.covers.first.flatMap(URL.init(string:)), against: scope.baseURL))
        }, nextCursor: result.page.nextCursor)
    }
}
