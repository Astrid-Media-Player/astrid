//
//  ItemMetadataRefreshModel.swift
//  Astrid
//
//  The per-item "Refresh Metadata" action for the card and title menus: Silo's
//  documented per-item operation `refreshAdminItemMetadata`
//  (`POST /api/v2/admin/items/{id}/refresh-metadata`, `quick` mode), accepted
//  `202` with the canonical `AdminTaskJob` / `Location` / `Retry-After: 5` and
//  monitored through `getAdminJob` (`GET /api/v2/admin/jobs/{id}`), honouring
//  `Retry-After` and conditional `If-None-Match`. It is never the library-wide
//  refresh and never reports submission as completion.
//
//  The route is `permission_gated` (`metadata_curation`): a regular account
//  gets `403`. One operation per item is in flight at a time; a `409 conflict`
//  is reported as "already running" or the server's own explanation, never
//  retried.
//

import Foundation
import Observation

/// The per-item refresh state for one item, as the frontend draws it: the
/// context-menu item's busy/disabled state and its toast feedback.
nonisolated struct WebItemMetadataRefreshState: Codable, Equatable, Sendable {
    static let schemaVersion = "metadata.itemRefresh.v1"

    /// `idle`, `starting`, `running`, `succeeded`, `failed` or `canceled`.
    let phase: String
    /// 0–1 when the job reported progress.
    let progress: Double?
    /// A short result line for a finished refresh ("Metadata refreshed").
    let detail: String?
    /// Why the last attempt failed.
    let message: String?
    /// Whether a request or job is in flight right now.
    let isBusy: Bool

    static let idle = WebItemMetadataRefreshState(
        phase: "idle", progress: nil, detail: nil, message: nil, isBusy: false
    )
}

/// The `metadata.itemRefreshChanged` event and the answer to
/// `metadata.itemRefresh`: one item's refresh state plus the outcome of the
/// command that changed it, so the frontend can toast the submission (accepted,
/// already in progress, or failed) while completion arrives later from an
/// event.
nonisolated struct WebItemMetadataRefreshPayload: Codable, Equatable, Sendable {
    static let schemaVersion = "metadata.itemRefreshChanged.v1"

    enum Outcome: String, Codable, Sendable {
        /// The request was accepted and the job is now monitored.
        case accepted
        /// A refresh of this item is already queued or running; no duplicate
        /// request was sent.
        case alreadyInProgress
        /// The request failed or was refused.
        case failed
    }

    let schema: String
    let itemID: String
    /// Whether a command changed the state (`metadata.itemRefresh`) or this is
    /// an event as the monitored job progressed (`metadata.itemRefreshChanged`).
    let outcome: Outcome?
    /// The refresh job id, when a metadata refresh was accepted.
    let jobID: String?
    /// The item's current refresh state (the menu's busy state follows it).
    let state: WebItemMetadataRefreshState

    init(
        itemID: String,
        outcome: Outcome? = nil,
        jobID: String? = nil,
        state: WebItemMetadataRefreshState
    ) {
        schema = Self.schemaVersion
        self.itemID = itemID
        self.outcome = outcome
        self.jobID = jobID
        self.state = state
    }
}

/// The outcome of asking the model to start a refresh for one item.
nonisolated enum ItemMetadataRefreshOutcome: Equatable, Sendable {
    /// The server accepted the request; the job is monitored.
    case accepted(jobID: String)
    /// A refresh of this item is already queued or running; no duplicate
    /// request was sent.
    case alreadyInProgress
    /// The request failed or was refused; the message is what to show.
    case failed(message: String)
}

/// The per-item refresh state and the outcome of a finished job.
nonisolated struct ItemMetadataRefreshUpdate: Equatable, Sendable {
    let itemID: String
    let state: WebItemMetadataRefreshState
    /// Present when the job reached a terminal state in this update, so the
    /// frontend can toast the completion once.
    let terminal: Terminal?
    /// The identity the server answered after a succeeded refresh (the job's
    /// `item_result.refresh_content_id`), when it named one.
    let refreshedContentID: String?

    /// A terminal transition worth announcing.
    enum Terminal: Equatable, Sendable {
        /// `succeeded`; `detail` is a short result line ("Metadata refreshed").
        case succeeded(detail: String?)
        /// `failed`; `message` is the server's explanation.
        case failed(message: String)
        /// `canceled`.
        case canceled
    }
}

@MainActor
@Observable
final class ItemMetadataRefreshModel {
    // MARK: - Schedule

    /// How often to poll a running item refresh when the server sent no
    /// `Retry-After` (Silo sends `Retry-After: 5`).
    static let defaultPollSeconds = 5
    /// Floor on a poll delay, so a misbehaving `Retry-After` cannot tight-loop.
    static let minimumPollSeconds = 1
    /// Consecutive failed reads after which polling stops and the operation is
    /// no longer shown as running: a monitor that is unavailable must not
    /// display an indicator indefinitely.
    static let maxConsecutivePollFailures = 6

    // MARK: - Per-item state

    private enum Phase: Equatable {
        case idle
        /// The `POST …/refresh-metadata` request is in flight.
        case starting
        /// A job is queued or running; `job` is the last read of it.
        case running(AdminJob, progress: Double?)
        case succeeded(AdminJob)
        case failed(String)
        case canceled(AdminJob)
    }

    private struct Entry {
        var phase: Phase = .idle
        /// The job id being monitored, so the poll updates the right entry.
        var jobID: String?
    }

    private var entries: [String: Entry] = [:]
    /// Jobs being polled, keyed by item id, so a second refresh press joins
    /// the poll rather than starting a second.
    @ObservationIgnored private var pollTasks: [String: Task<Void, Never>] = [:]
    /// Refresh requests in flight per item, so a repeated press joins the
    /// first request instead of submitting a second.
    @ObservationIgnored private var startTasks: [String: Task<ItemMetadataRefreshOutcome, Never>] = [:]
    /// The last announced outcome per item, so a terminal outcome is toasted
    /// exactly once (a poll can repeat the same state).
    @ObservationIgnored private var announced: [String: String] = [:]

    // MARK: - Dependencies

    @ObservationIgnored private let client: any ItemMetadataRefreshClientProtocol
    @ObservationIgnored private let scope: @MainActor () async -> ProfileScope?
    /// Waits between job polls. Injectable so tests run without real delays.
    @ObservationIgnored private let sleep: @Sendable (Duration) async throws -> Void
    /// Called for every state change, in order, with the terminal outcome when
    /// one just happened.
    @ObservationIgnored var onChange: (@MainActor (ItemMetadataRefreshUpdate) -> Void)?

    init(
        client: any ItemMetadataRefreshClientProtocol,
        scope: @escaping @MainActor () async -> ProfileScope?,
        sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
    ) {
        self.client = client
        self.scope = scope
        self.sleep = sleep
    }

    deinit {
        for task in pollTasks.values { task.cancel() }
    }

    // MARK: - Reads

    /// The item's current refresh state.
    func state(for itemID: String) -> WebItemMetadataRefreshState {
        Self.snapshot(entries[itemID]?.phase ?? .idle)
    }

    /// Whether a refresh of this item is starting or running, so the menu can
    /// show it active and prevent a duplicate submission.
    func isActive(_ itemID: String) -> Bool {
        switch entries[itemID]?.phase ?? .idle {
        case .starting, .running: true
        case .idle, .succeeded, .failed, .canceled: false
        }
    }

    /// Stops all polling and forgets transient state (profile change, sign
    /// out). Running jobs continue on the server; only this client's view of
    /// them is dropped.
    func reset() {
        for task in pollTasks.values { task.cancel() }
        pollTasks = [:]
        for task in startTasks.values { task.cancel() }
        startTasks = [:]
        entries = [:]
        announced = [:]
    }

    // MARK: - Refresh

    /// Starts a quick per-item metadata refresh (`refreshAdminItemMetadata`,
    /// `POST /api/v2/admin/items/{id}/refresh-metadata`), then monitors the
    /// accepted job to a terminal state through `getAdminJob`.
    ///
    /// A second press while the request or the job is still working joins what
    /// is already running instead of sending a duplicate.
    func refresh(_ itemID: String, libraryID: String? = nil) async -> ItemMetadataRefreshOutcome {
        if isActive(itemID) { return .alreadyInProgress }
        if let existing = startTasks[itemID] { return await existing.value }
        let task = Task { [weak self] in
            guard let self else { return ItemMetadataRefreshOutcome.failed(message: "") }
            return await self.performRefresh(itemID, libraryID: libraryID)
        }
        startTasks[itemID] = task
        let outcome = await task.value
        startTasks[itemID] = nil
        return outcome
    }

    private func performRefresh(_ itemID: String, libraryID: String?) async -> ItemMetadataRefreshOutcome {
        set(itemID, .starting)
        guard let scope = await scope() else {
            let message = LoadFailure(kind: .signedOut).message
            fail(itemID, message: message)
            return .failed(message: message)
        }
        do {
            let accepted = try await client.startItemRefresh(itemID: itemID, libraryID: libraryID, scope)
            let job = accepted.job
            announced.removeValue(forKey: itemID)
            entries[itemID]?.jobID = job.id
            set(itemID, .running(job, progress: Self.fraction(of: job)))
            // Monitor until terminal; the accepted job is reported straight
            // away, the monitor runs in its own task so the bridge reply lands
            // immediately.
            startPolling(jobID: job.id, itemID: itemID, retryAfter: accepted.retryAfter)
            return .accepted(jobID: job.id)
        } catch let error as SiloAPIError where Self.isForbidden(error) {
            let message = L10n.string("This account can't refresh metadata.")
            fail(itemID, message: message)
            return .failed(message: message)
        } catch let error as SiloAPIError where Self.isConflict(error) {
            // Silo answers `409` when the item's scan cannot resolve a present
            // file, and an older server may report an already queued refresh
            // the same way. Report that state, not an unexpected fault.
            let message = Self.conflictMessage(error)
            fail(itemID, message: message)
            return .failed(message: message)
        } catch {
            let message = Self.message(for: error)
            fail(itemID, message: message)
            return .failed(message: message)
        }
    }

    // MARK: - Job monitoring

    private func startPolling(jobID: String, itemID: String, retryAfter: Int?) {
        pollTasks[itemID]?.cancel()
        let initialDelay = max(retryAfter ?? Self.defaultPollSeconds, Self.minimumPollSeconds)
        pollTasks[itemID] = Task { [weak self] in
            await self?.poll(jobID: jobID, itemID: itemID, etag: nil, initialDelaySeconds: initialDelay)
        }
    }

    /// Polls `getAdminJob` until the job is terminal, or until the task is
    /// cancelled (profile change, reset). Honours `Retry-After` and sends the
    /// last `ETag` as `If-None-Match` so an unchanged job answers `304`.
    private func poll(
        jobID: String, itemID: String, etag: String?, initialDelaySeconds: Int
    ) async {
        var currentETag = etag
        var delaySeconds = initialDelaySeconds
        var failures = 0
        while !Task.isCancelled {
            do {
                try await sleep(.seconds(delaySeconds))
            } catch {
                return
            }
            if Task.isCancelled { return }
            // A newer job replaced this one: stop.
            guard entries[itemID]?.jobID == jobID else { return }
            guard let scope = await scope() else {
                fail(itemID, message: LoadFailure(kind: .signedOut).message)
                return
            }
            do {
                let result = try await client.adminJob(jobID: jobID, ifNoneMatch: currentETag, scope)
                failures = 0
                currentETag = result.etag ?? currentETag
                if let job = result.job {
                    guard entries[itemID]?.jobID == jobID else { return }
                    apply(job: job, itemID: itemID)
                    if job.terminal { return }
                }
                delaySeconds = max(result.retryAfter ?? Self.defaultPollSeconds, Self.minimumPollSeconds)
            } catch {
                guard let delay = handlePollFailure(
                    error, jobID: jobID, itemID: itemID, failures: &failures
                ) else { return }
                delaySeconds = delay
            }
        }
    }

    /// Handles a failed job read: a hidden/gone job stops polling, a transient
    /// failure keeps trying a few times then stops claiming the refresh is
    /// running. Returns the next poll delay, or nil to stop.
    private func handlePollFailure(
        _ error: Error, jobID: String, itemID: String, failures: inout Int
    ) -> Int? {
        if let api = error as? SiloAPIError, Self.isForbidden(api) || Self.isNotFound(api) {
            // The job is hidden or gone (the account lost access, the profile
            // changed, or the job was pruned). Stop polling; the state no
            // longer claims the refresh is running.
            guard entries[itemID]?.jobID == jobID else { return nil }
            fail(itemID, message: L10n.string("This metadata refresh is no longer available."))
            return nil
        }
        if error is CancellationError { return nil }
        failures += 1
        guard failures < Self.maxConsecutivePollFailures else {
            guard entries[itemID]?.jobID == jobID else { return nil }
            if case .running = entries[itemID]?.phase ?? .idle {
                entries[itemID]?.phase = .idle
            }
            entries[itemID]?.jobID = nil
            notify(itemID, terminal: nil, refreshedContentID: nil)
            return nil
        }
        return Self.defaultPollSeconds
    }

    /// Applies a read of the job to the item's state. A terminal outcome is
    /// notified (and so toasted and reconciled) exactly once per job; a poll
    /// that repeats the same terminal state changes nothing.
    private func apply(job: AdminJob, itemID: String) {
        if job.didSucceed {
            let token = "succeeded:\(job.id)"
            guard announced[itemID] != token else { return }
            announced[itemID] = token
            store(itemID, .succeeded(job))
            notify(
                itemID, terminal: .succeeded(detail: Self.refreshDetail(job)),
                refreshedContentID: job.itemResult?.refreshContentID
            )
        } else if job.didFail {
            let message = job.failureMessage ?? L10n.string("The metadata refresh failed.")
            let token = "failed:\(job.id):\(message)"
            guard announced[itemID] != token else { return }
            announced[itemID] = token
            store(itemID, .failed(message))
            notify(itemID, terminal: .failed(message: message), refreshedContentID: nil)
        } else if job.wasCanceled {
            let token = "canceled:\(job.id)"
            guard announced[itemID] != token else { return }
            announced[itemID] = token
            store(itemID, .canceled(job))
            notify(itemID, terminal: .canceled, refreshedContentID: nil)
        } else {
            set(itemID, .running(job, progress: Self.fraction(of: job)))
        }
    }

    // MARK: - State writes

    /// Stores a phase without notifying (the caller notifies once).
    private func store(_ itemID: String, _ phase: Phase) {
        var entry = entries[itemID] ?? Entry()
        entry.phase = phase
        entries[itemID] = entry
    }

    private func set(_ itemID: String, _ phase: Phase) {
        guard entries[itemID]?.phase != phase else { return }
        store(itemID, phase)
        notify(itemID, terminal: nil, refreshedContentID: nil)
    }

    /// Records a failure; an identical failure message is not announced twice.
    private func fail(_ itemID: String, message: String) {
        set(itemID, .failed(message))
    }

    private func notify(
        _ itemID: String, terminal: ItemMetadataRefreshUpdate.Terminal?, refreshedContentID: String?
    ) {
        let state = self.state(for: itemID)
        onChange?(
            ItemMetadataRefreshUpdate(
                itemID: itemID, state: state, terminal: terminal, refreshedContentID: refreshedContentID
            )
        )
    }

    // MARK: - Snapshot mapping

    private static func snapshot(_ phase: Phase) -> WebItemMetadataRefreshState {
        switch phase {
        case .idle:
            return .idle
        case .starting:
            return WebItemMetadataRefreshState(
                phase: "starting", progress: nil, detail: nil, message: nil, isBusy: true
            )
        case .running(let job, let progress):
            return WebItemMetadataRefreshState(
                phase: "running", progress: progress, detail: nil, message: nil, isBusy: true
            )
        case .succeeded(let job):
            return WebItemMetadataRefreshState(
                phase: "succeeded", progress: 1, detail: refreshDetail(job), message: nil, isBusy: false
            )
        case .failed(let message):
            return WebItemMetadataRefreshState(
                phase: "failed", progress: nil, detail: nil, message: message, isBusy: false
            )
        case .canceled:
            return WebItemMetadataRefreshState(
                phase: "canceled", progress: nil, detail: nil, message: nil, isBusy: false
            )
        }
    }

    private static func fraction(of job: AdminJob) -> Double? {
        guard let progress = job.progress, progress.total > 0 else { return nil }
        return min(max(Double(progress.current) / Double(progress.total), 0), 1)
    }

    private static func refreshDetail(_ job: AdminJob) -> String? {
        guard let result = job.itemResult else { return nil }
        if result.artworkCacheIncomplete {
            return L10n.string("Metadata refreshed. Some artwork is still loading.")
        }
        if result.newFiles > 0 {
            return String(format: L10n.string("%d new file versions found"), result.newFiles)
        }
        return nil
    }

    // MARK: - Error mapping

    private static func isForbidden(_ error: SiloAPIError) -> Bool {
        if case .problem(let problem) = error { return problem.status == 403 }
        return false
    }

    private static func isConflict(_ error: SiloAPIError) -> Bool {
        if case .problem(let problem) = error { return problem.status == 409 }
        return false
    }

    private static func isNotFound(_ error: SiloAPIError) -> Bool {
        if case .problem(let problem) = error { return problem.status == 404 }
        return false
    }

    /// A `409` for an item refresh: Silo's problem detail says whether a
    /// refresh is already queued/running or the item has no indexed files.
    private static func conflictMessage(_ error: SiloAPIError) -> String {
        if case .problem(let problem) = error {
            let explanation = problem.explanation.trimmingCharacters(in: .whitespacesAndNewlines)
            let lower = explanation.lowercased()
            if lower.contains("already") {
                return L10n.string("A metadata refresh of this item is already running.")
            }
            if !explanation.isEmpty { return explanation }
            if !problem.title.isEmpty { return problem.title }
        }
        return L10n.string("A metadata refresh of this item is already running.")
    }

    private static func message(for error: Error) -> String {
        if case .problem(let problem) = error as? SiloAPIError {
            if problem.status == 401 {
                return L10n.string("Your session has ended. Sign in again to carry on.")
            }
            let explanation = problem.explanation
            return explanation.isEmpty ? problem.title : explanation
        }
        return LoadFailure.describe(error).message
    }
}
