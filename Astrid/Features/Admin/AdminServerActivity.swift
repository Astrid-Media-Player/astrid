//
//  AdminServerActivity.swift
//  Astrid
//

import Foundation

/// A retained administrator job, as `listAdminJobs` (`GET /api/v2/admin/jobs`)
/// describes it: what it is, its state and its progress, and — as the
/// `AdminTaskJob` projection adds — the library a `library_refresh` job works
/// on and its named result.
nonisolated struct AdminJob: Identifiable, Equatable, Sendable {
    let id: String
    let kind: String
    /// `queued`, `running`, `succeeded`, `failed`, `canceled`, … — free-form.
    let state: String
    /// Whether the job has finished (the server's own flag).
    let terminal: Bool
    let progress: JobProgress?
    /// `library_id`: the library a `library_refresh` (or deletion) job works
    /// on, when the server names one.
    let libraryID: String?
    /// `refresh_result`: the named outcome counts of a succeeded library
    /// refresh.
    let refreshResult: LibraryRefreshJobResult?
    /// `item_result`: the named outcome of a succeeded per-item metadata
    /// refresh (`item_refresh`).
    let itemResult: ItemRefreshResult?
    /// `failure`: the safe failure summary of a failed job.
    let failure: JobFailureSummary?

    init(
        id: String,
        kind: String,
        state: String,
        terminal: Bool,
        progress: JobProgress?,
        libraryID: String? = nil,
        refreshResult: LibraryRefreshJobResult? = nil,
        itemResult: ItemRefreshResult? = nil,
        failure: JobFailureSummary? = nil
    ) {
        self.id = id
        self.kind = kind
        self.state = state
        self.terminal = terminal
        self.progress = progress
        self.libraryID = libraryID
        self.refreshResult = refreshResult
        self.itemResult = itemResult
        self.failure = failure
    }

    /// A job that finished without being canceled or failed.
    var didSucceed: Bool { terminal && state == "succeeded" }
    /// A job the server reports as failed.
    var didFail: Bool { terminal && state == "failed" }
    /// A job the server reports as canceled.
    var wasCanceled: Bool { terminal && (state == "canceled" || state == "cancelled") }

    /// The failure explanation a failed job carries, when it carries one.
    var failureMessage: String? {
        guard let failure else { return nil }
        let detail = failure.detail.trimmingCharacters(in: .whitespacesAndNewlines)
        if !detail.isEmpty { return detail }
        let title = failure.title.trimmingCharacters(in: .whitespacesAndNewlines)
        return title.isEmpty ? nil : title
    }

    /// Whether this job is still doing work (not terminal).
    var isActive: Bool { !terminal }

    /// A readable title for the job's kind: `library_refresh` → "Library refresh".
    var title: String {
        kind
            .split(whereSeparator: { $0 == "_" || $0 == "-" })
            .map { $0.prefix(1).uppercased() + $0.dropFirst() }
            .joined(separator: " ")
    }

    /// Progress as a 0–1 fraction when the job reported a total.
    var fraction: Double? {
        guard let progress, progress.total > 0 else { return nil }
        return min(max(Double(progress.current) / Double(progress.total), 0), 1)
    }

    /// The library refresh job in the canonical `library-jobs` shape, for the
    /// library-management model to adopt and monitor.
    var asLibraryJob: LibraryJob {
        LibraryJob(
            id: id,
            kind: kind,
            state: state,
            terminal: terminal,
            cancelable: false,
            progress: progress,
            refreshResult: refreshResult,
            failure: failure
        )
    }
}

/// One job's progress counters (`JobProgress`).
nonisolated struct JobProgress: Equatable, Sendable {
    let current: Int
    let total: Int
    let unit: String
}

/// The server's activity for an administrator: who is watching now, and which
/// jobs are running.
nonisolated struct AdminServerActivity: Equatable, Sendable {
    let playback: PlaybackSummary
    let jobs: [AdminJob]

    /// Jobs still working (queued or running), not their finished history.
    var activeJobs: [AdminJob] { jobs.filter(\.isActive) }
}

/// The admin activity reads the toolbar needs.
nonisolated protocol AdminActivityStreamReading: Sendable {
    /// `getAdminJobs`: the retained jobs.
    func jobs(_ scope: ProfileScope) async throws -> AdminJobsPage
}

/// The `getAdminJobs` envelope.
nonisolated struct AdminJobsPage: Decodable, Equatable, Sendable {
    let items: [AdminJob]
}

extension AdminJob: Decodable {
    private enum CodingKeys: String, CodingKey {
        case id, kind, state, terminal, progress, failure
        case libraryID = "library_id"
        case refreshResult = "refresh_result"
        case itemResult = "item_result"
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        kind = try container.decodeIfPresent(String.self, forKey: .kind) ?? ""
        state = try container.decodeIfPresent(String.self, forKey: .state) ?? ""
        terminal = try container.decodeIfPresent(Bool.self, forKey: .terminal) ?? true
        progress = try container.decodeIfPresent(JobProgress.self, forKey: .progress)
        libraryID = try container.decodeIfPresent(String.self, forKey: .libraryID)
        refreshResult = try container.decodeIfPresent(LibraryRefreshJobResult.self, forKey: .refreshResult)
        itemResult = try container.decodeIfPresent(ItemRefreshResult.self, forKey: .itemResult)
        failure = try container.decodeIfPresent(JobFailureSummary.self, forKey: .failure)
    }
}

extension JobProgress: Decodable {
    private enum CodingKeys: String, CodingKey { case current, total, unit }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        current = try container.decodeIfPresent(Int.self, forKey: .current) ?? 0
        total = try container.decodeIfPresent(Int.self, forKey: .total) ?? 0
        unit = try container.decodeIfPresent(String.self, forKey: .unit) ?? ""
    }
}

extension HomeClient: AdminActivityStreamReading {
    /// `getAdminJobs`: the retained administrator jobs, limited to the page
    /// the activity popover can show.
    func jobs(_ scope: ProfileScope) async throws -> AdminJobsPage {
        var components = URLComponents(
            url: SiloRequestURL.make(entryPoint: .adminJobs, baseURL: scope.baseURL),
            resolvingAgainstBaseURL: false
        )
        components?.queryItems = [URLQueryItem(name: "limit", value: "50")]
        guard let url = components?.url else { throw SiloAPIError.malformedProblem(statusCode: 0) }
        return try await get(url, scope: scope, decoding: AdminJobsPage.self)
    }
}
