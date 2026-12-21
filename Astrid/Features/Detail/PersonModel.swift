//
//  PersonModel.swift
//  Astrid
//

import Foundation
import Observation

/// One credited person's page: who they are, and the titles this profile can see
/// them in.
///
/// Two documented reads: `getPerson` for the person, and the catalog browse with
/// `source=person` for their credits. The person read answers `404` when the
/// profile can see none of their credits — the same answer as an unknown id — so
/// the page says the person is not available here rather than that something
/// failed.
@MainActor
@Observable
final class PersonModel {
    enum Loading: Equatable {
        case idle
        case loading
        case loaded
        /// The profile can see none of this person's credits, so the server
        /// withholds them.
        case unavailable
        case failed(LoadFailure)
    }

    private(set) var loading: Loading = .idle
    private(set) var person: PersonDetail?
    private(set) var credits: [CatalogCard] = []
    private(set) var isLoadingCredits = false
    let personID: String
    /// The name the page arrived with, so the title is not blank while loading.
    let knownName: String

    @ObservationIgnored private let client: any PersonReading
    @ObservationIgnored private let scope: @MainActor () async -> ProfileScope?

    init(
        client: any PersonReading,
        personID: String,
        knownName: String,
        scope: @escaping @MainActor () async -> ProfileScope?
    ) {
        self.client = client
        self.personID = personID
        self.knownName = knownName
        self.scope = scope
    }

    @ObservationIgnored private var loadTask: Task<Void, Never>?

    func load() async {
        if let loadTask {
            await loadTask.value
            return
        }
        guard loading != .loaded, loading != .unavailable else { return }
        loading = .loading
        let task = Task { [weak self] in
            guard let self else { return }
            await self.fetch()
        }
        loadTask = task
        await task.value
        if loadTask == task {
            loadTask = nil
        }
    }

    func reload() async {
        loadTask?.cancel()
        loadTask = nil
        loading = .idle
        person = nil
        credits = []
        await load()
    }

    private func fetch() async {
        guard let scope = await scope() else {
            loading = .failed(LoadFailure(kind: .signedOut))
            return
        }
        do {
            let person = try await client.person(personID: personID, scope)
            self.person = person
            loading = .loaded
            await loadCredits(scope: scope)
        } catch let error as SiloAPIError where Self.isNotVisible(error) {
            loading = .unavailable
        } catch {
            if error is CancellationError || Task.isCancelled {
                loading = .idle
                person = nil
                credits = []
                return
            }
            loading = .failed(Self.failure(for: error))
        }
    }

    private func loadCredits(scope: ProfileScope) async {
        isLoadingCredits = true
        defer { isLoadingCredits = false }
        do {
            credits = try await client.credits(personID: personID, scope)
        } catch {
            // The person is worth showing without their filmography.
            HomeLog.creditsFailed(personID: personID, reason: Self.failure(for: error).title)
        }
    }

    /// A `404` from `getPerson` means the profile cannot see any of the
    /// person's credits, which the contract says is answered exactly like an
    /// unknown id.
    static func isNotVisible(_ error: SiloAPIError) -> Bool {
        if case .problem(let problem) = error { return problem.status == 404 }
        return false
    }

    /// The failure in the terms the screen shows it.
    private static func failure(for error: Error) -> LoadFailure {
        LoadFailure.describe(error)
    }
}

/// The reads a person page makes.
nonisolated protocol PersonReading: Sendable {
    /// `getPerson`: one person, or `404` when the profile can see no credit.
    func person(personID: String, _ scope: ProfileScope) async throws -> PersonDetail
    /// Their credited titles, through the catalog browse.
    func credits(personID: String, _ scope: ProfileScope) async throws -> [CatalogCard]
}

extension HomeClient: PersonReading {
    func person(personID: String, _ scope: ProfileScope) async throws -> PersonDetail {
        // Read without `prefetch`: the person is being opened, not warmed, and
        // the contract makes that the read that may queue a metadata refresh.
        try await get(
            PersonRequestURL.person(personID: personID, baseURL: scope.baseURL),
            scope: scope,
            decoding: PersonDetail.self
        )
    }

    func credits(personID: String, _ scope: ProfileScope) async throws -> [CatalogCard] {
        let page = try await get(
            PersonRequestURL.credits(personID: personID, baseURL: scope.baseURL),
            scope: scope,
            decoding: SectionPage.self
        )
        return page.items
    }
}
