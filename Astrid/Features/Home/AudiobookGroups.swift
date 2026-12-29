import Foundation

nonisolated struct AudiobookGroupPage: Decodable, Sendable {
    enum Axis: String, Sendable { case author, narrator, series }
    enum Sort: String, Sendable { case name, count, duration }

    let items: [AudiobookGroup]
    let page: CatalogPageInfo
}

extension HomeClient {
    func audiobookGroups(
        _ querySpec: AudiobookGroupQuery, scope: ProfileScope
    ) async throws -> AudiobookGroupPage {
        let libraryID = querySpec.libraryID
        let axis = querySpec.axis
        let sort = querySpec.sort
        let search = querySpec.search
        let cursor = querySpec.cursor
        var components = URLComponents(
            url: SiloRequestURL.make(entryPoint: .audiobookGroups, baseURL: scope.baseURL),
            resolvingAgainstBaseURL: false)
        var query = [
            URLQueryItem(name: "library_id", value: libraryID),
            URLQueryItem(name: "group_by", value: axis.rawValue),
            URLQueryItem(name: "sort", value: sort.rawValue)
        ]
        if let search, !search.isEmpty { query.append(URLQueryItem(name: "q", value: search)) }
        if let cursor { query.append(URLQueryItem(name: "cursor", value: cursor)) }
        components?.queryItems = query
        guard let url = components?.url else { throw SiloAPIError.malformedProblem(statusCode: 0) }
        return try await get(url, scope: scope, decoding: AudiobookGroupPage.self, operationName: "listAudiobookGroups")
    }
}

nonisolated struct AudiobookGroup: Decodable, Sendable {
    let name: String
    let count: Int
    let duration: Double
    let covers: [String]

    enum CodingKeys: String, CodingKey {
        case name
        case count = "item_count"
        case duration = "total_duration_seconds"
        case covers = "poster_urls"
    }
}

nonisolated struct AudiobookGroupQuery: Sendable {
    let libraryID: String
    let axis: AudiobookGroupPage.Axis
    let sort: AudiobookGroupPage.Sort
    let search: String?
    let cursor: String?
}
