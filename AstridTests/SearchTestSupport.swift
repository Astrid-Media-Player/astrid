//
//  SearchTestSupport.swift
//  AstridTests
//

import Foundation

@testable import Astrid

final class SearchStub: SearchReading, @unchecked Sendable {
    var capabilities = SearchCapabilities(
        allowed: true, state: "available", videoWithEpisodesScope: true, peopleMediaScope: true)
    var titles: SearchPage?
    var more = SearchPage(items: [], nextCursor: nil, total: 0, totalExact: true)
    var people: [PersonSummary] = []
    private(set) var askedForPeople = false
    private(set) var requests: [SearchRequest] = []
    private(set) var peopleQueries: [String] = []
    private(set) var peopleScopes: [String?] = []
    private(set) var peopleLimits: [Int] = []
    private var firstPageRead = false
    /// Answers a title search in place of `titles` and `more`.
    var answer: ((SearchRequest) throws -> SearchPage)?

    var facetGate: SuspendedRead?
    var titleGate: SuspendedRead?

    func facetValues(
        _ scope: ProfileScope, facet: String, mediaScope: String?, query: String, limit: Int
    ) async throws -> SearchFacets {
        if query == "old" { await facetGate?.pause() }
        return SearchFacets(values: [SearchFacetValue(value: query, count: 1)])
    }

    func capabilities(_ scope: ProfileScope) async throws -> SearchCapabilities {
        capabilities
    }

    func searchTitles(_ scope: ProfileScope, _ request: SearchRequest) async throws -> SearchPage {
        requests.append(request)
        if request.query == "old" { await titleGate?.pause() }
        if let answer { return try answer(request) }
        if request.cursor != nil { return more }
        guard let titles else { throw SiloAPIError.network(URLError(.cannotConnectToHost)) }
        if !firstPageRead {
            firstPageRead = true
            return titles
        }
        return more
    }

    func searchPeople(
        _ scope: ProfileScope, query: String, mediaScope: String?, limit: Int
    ) async throws -> [PersonSummary] {
        peopleQueries.append(query)
        peopleScopes.append(mediaScope)
        peopleLimits.append(limit)
        askedForPeople = true
        return people
    }
}
