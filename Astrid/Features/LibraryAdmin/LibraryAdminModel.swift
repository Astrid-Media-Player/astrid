//
//  LibraryAdminModel.swift
//  Astrid
//
//  The library-level management operations an acting administrator can start
//  from a library's own sidebar menu: scanning the library's folders for files
//  (new, replaced, removed) and refreshing the library's metadata.
//
//  The two are separate operations and are never substituted for one another:
//
//  * A filesystem scan (`startLibraryScan`, `POST /api/v2/scan`) is accepted
//    with `202` and runs asynchronously on the server; Silo exposes no HTTP
//    job resource for a scan, so the realtime `scans` channel says when it
//    ends. While that channel is down, `last_scanned_at` is polled instead.
//  * A metadata refresh (`refreshLibraryMetadata`,
//    `POST /api/v2/libraries/{id}/refresh-metadata`) is accepted with `202`
//    and the canonical `AdminJob`; the model monitors it to a terminal state
//    through `getLibraryJob` (`GET /api/v2/library-jobs/{job_id}`), honouring
//    `Retry-After` and sending `If-None-Match` when the server gave an ETag.
//
//  One operation per library and kind is in flight at a time: a second press
//  while the first request or the refresh job is still working joins the
//  operation already running rather than submitting a duplicate. A `409
//  conflict` on the refresh (Silo's per-library refresh lock) is reported as
//  "already in progress", not as a fault.
//

import Foundation
import Observation

/// The per-library state of the two management operations, for the sidebar
/// menu and its active-operation indicator.
nonisolated struct LibraryAdminSnapshot: Codable, Equatable, Sendable {
    static let schemaVersion = "library.admin.v1"

    /// One library's operation state. `phase` values:
    /// scan — `idle`, `starting`, `running`, `failed`
    /// refresh — `idle`, `starting`, `running`, `canceling`, `succeeded`,
    ///           `failed`, `canceled`
    struct Operation: Codable, Equatable, Sendable {
        let phase: String
        /// The refresh job's progress 0–1 when reported.
        let progress: Double?
        /// What a finished refresh did, as a sentence.
        let detail: String?
        /// Why the last attempt failed.
        let message: String?
        /// Whether a request is in flight right now.
        let isBusy: Bool
        /// Whether a finished refresh left some items out.
        var isPartial = false

        static let idle = Operation(
            phase: "idle", progress: nil, detail: nil, message: nil, isBusy: false
        )
    }

    struct Library: Codable, Equatable, Sendable {
        let libraryID: String
        let scan: Operation
        let refresh: Operation
    }

    let schema: String
    /// Whether this session is acting as administrator right now (the admin
    /// role on the household's primary profile). False means no operations
    /// are offered at all and the libraries list is empty.
    let available: Bool
    let libraries: [Library]

    init(available: Bool, libraries: [Library]) {
        schema = Self.schemaVersion
        self.available = available
        self.libraries = libraries
    }
}

/// The outcome of asking the model to start or cancel an operation, so the
/// bridge can answer with a clear accepted / busy / failed result.
nonisolated enum LibraryAdminOutcome: Equatable, Sendable {
    /// The server accepted the request (scan: `202`; refresh: queued job).
    case accepted
    /// An operation of the same kind is already running for this library; no
    /// second request was sent.
    case alreadyInProgress
    /// The request failed or was refused; the message is what to show.
    case failed(message: String)
}

@MainActor
@Observable
final class LibraryAdminModel {
    // MARK: - Schedule

    /// How often to poll a running refresh job when the server sent no
    /// `Retry-After` (Silo sends `Retry-After: 5`).
    static let defaultPollSeconds = 5
    /// Floor on a poll delay, so a misbehaving `Retry-After` cannot tight-loop.
    static let minimumPollSeconds = 1
    /// How long a scan may be reported as running before its monitor gives
    /// up. Silo has no HTTP scan-job resource, so a scan is followed through
    /// `listLibraries`'s `last_scanned_at`; a scan that never advances that
    /// timestamp (failed, canceled, or the server changed) must not keep the
    /// indicator up forever.
    static let scanMonitorMaximumSeconds = 30 * 60
    /// How often a scan's monitor checks that events still arrive. It reads
    /// nothing while they do.
    static let liveScanCheckSeconds = 30
    /// Consecutive failed reads after which polling stops and the operation is
    /// no longer shown as running: a monitor that is unavailable must not
    /// display an indicator indefinitely.
    static let maxConsecutivePollFailures = 6

    // MARK: - Per-library state

    /// What the model knows about one library's operations.
    struct LibraryState {
        var scan: ScanState = .idle
        var refresh: LibraryAdminModel.LibraryAdminRefreshState = .idle
    }

    enum ScanState: Equatable {
        case idle
        /// The `POST /api/v2/scan` request is in flight.
        case starting
        /// Accepted (`202`): the server queued/started the scan. Silo has no
        /// HTTP scan-job resource; the scan monitor follows the library's
        /// `last_scanned_at` (advanced when a full library scan finishes).
        case accepted(baseline: String?)
        case failed(String)
    }

    var states: [String: LibraryState] = [:]
    /// Jobs being polled, keyed by library id, so a second refresh press
    /// joins the poll rather than starting a second.
    @ObservationIgnored var pollTasks: [String: Task<Void, Never>] = [:]
    /// Scan requests in flight per library, so a repeated press joins the
    /// first request instead of submitting a second (non-retryable mutation).
    @ObservationIgnored var scanTasks: [String: Task<LibraryAdminOutcome, Never>] = [:]
    @ObservationIgnored var refreshTasks: [String: Task<LibraryAdminOutcome, Never>] = [:]
    /// Libraries whose running refresh had cancellation requested, kept until
    /// the job is terminal so a read that raced the request stays `canceling`.
    @ObservationIgnored var cancelRequested: Set<String> = []
    /// The scan runs Silo reported as queued or running, by library id. A
    /// library can have several, and is scanning until the last one ends.
    @ObservationIgnored var activeScanRuns: [String: Set<String>] = [:]
    /// Libraries whose scan ended before the request that started it answered.
    @ObservationIgnored var scansEndedWhileStarting: Set<String> = []
    /// Whether the `scans` channel has delivered anything to this session.
    @ObservationIgnored var receivesScanEvents = false
    /// Whether the events socket is connected now.
    @ObservationIgnored var isRealtimeConnected: @MainActor () -> Bool = { false }
    /// Scan monitors, keyed by library id: follow `last_scanned_at` until a
    /// scan completes (or the monitor times out / fails).
    @ObservationIgnored var scanMonitorTasks: [String: Task<Void, Never>] = [:]
    /// Whether the model's view of active refresh jobs needs re-reading from
    /// `listAdminJobs` (initially true; set again when polling lost touch with
    /// the server). Restoring adopts Silo's own job information.
    @ObservationIgnored var needsRestore = true
    /// Restore in flight, so concurrent `state` requests share one read.
    @ObservationIgnored var restoreTask: Task<Void, Never>?
    // The realtime events socket (`RealtimeEventsModel`, session-level) feeds
    // this model the admin-only `scans` channel through
    // `applyRealtimeScanSnapshot` / `applyRealtimeScanEvent`; the model owns no
    // connection of its own.

    // MARK: - Dependencies

    @ObservationIgnored let client: any LibraryAdminClientProtocol
    @ObservationIgnored let scope: @MainActor () async -> ProfileScope?
    @ObservationIgnored let isActingAdministrator: @MainActor () -> Bool
    /// Waits between job polls. Injectable so tests run without real delays;
    /// production sleeps for the server's `Retry-After` (or the default).
    @ObservationIgnored let sleep: @Sendable (Duration) async throws -> Void
    /// Says when a job is worth reading again, in place of a fixed interval.
    @ObservationIgnored var jobEvents: AdminRealtimeEvents?
    /// Called when something changed that the sidebar shows.
    @ObservationIgnored var onChange: (@MainActor () -> Void)?

    /// Whether scan controls are offered (`/scan/capabilities`), read on first
    /// use.
    @ObservationIgnored var scanSupport: ScanSupport = .unknown

    enum ScanSupport: Equatable {
        case unknown
        case available
        case unavailable
    }

    init(
        client: any LibraryAdminClientProtocol,
        isActingAdministrator: @escaping @MainActor () -> Bool,
        scope: @escaping @MainActor () async -> ProfileScope?,
        sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
    ) {
        self.client = client
        self.isActingAdministrator = isActingAdministrator
        self.scope = scope
        self.sleep = sleep
    }

    deinit {
        for task in pollTasks.values { task.cancel() }
        for task in scanMonitorTasks.values { task.cancel() }
    }

    // MARK: - Snapshots

    /// The wire snapshot the sidebar reads. Only libraries with state (or all
    /// when available) are listed; the frontend treats missing libraries as
    /// idle.
    func snapshot() -> LibraryAdminSnapshot {
        guard isActingAdministrator() else {
            return LibraryAdminSnapshot(available: false, libraries: [])
        }
        let libraries = states.keys.sorted().map { id in
            let state = states[id] ?? LibraryState()
            return LibraryAdminSnapshot.Library(
                libraryID: id,
                scan: Self.operation(state.scan),
                refresh: Self.operation(state.refresh)
            )
        }
        return LibraryAdminSnapshot(available: true, libraries: libraries)
    }

    /// Whether a scan of this library is currently starting or accepted, so
    /// the menu can show it active and prevent a duplicate submission.
    func isScanActive(_ libraryID: String) -> Bool {
        switch states[libraryID]?.scan ?? .idle {
        case .starting, .accepted: true
        case .idle, .failed: false
        }
    }

    /// Whether a metadata refresh of this library is starting or running.
    func isRefreshActive(_ libraryID: String) -> Bool {
        switch states[libraryID]?.refresh ?? .idle {
        case .starting, .running, .canceling: true
        case .idle, .succeeded, .canceled, .failed: false
        }
    }

    /// Stops all polling and forgets transient state (profile change, sign
    /// out). Running jobs continue on the server; only this client's view of
    /// them is dropped.
    func reset() {
        for task in pollTasks.values { task.cancel() }
        pollTasks = [:]
        for task in scanMonitorTasks.values { task.cancel() }
        scanMonitorTasks = [:]
        for task in scanTasks.values { task.cancel() }
        scanTasks = [:]
        for task in refreshTasks.values { task.cancel() }
        refreshTasks = [:]
        restoreTask?.cancel()
        restoreTask = nil
        states = [:]
        activeScanRuns = [:]
        scansEndedWhileStarting = []
        receivesScanEvents = false
        cancelRequested = []
        needsRestore = true
        scanSupport = .unknown
        notifyChange()
    }

    // MARK: - Restoring active work from Silo

    /// Reads Silo's retained library refresh jobs (`listAdminJobs` filtered to
    /// `library_refresh`) and adopts the nonterminal ones that name a library:
    /// the indicator comes back after an app restart, a profile change or a
    /// reconnection, from the server's own job information rather than from
    /// what this client remembers. A library already tracked locally keeps its
    /// running job; jobs already being polled are not re-adopted.
    ///
    /// Silo exposes no REST scan-job resource (scan state is realtime-only), so
    /// a scan cannot be restored after the model was reset; its indicator
    /// simply does not appear until a new scan is started.
    func restoreActiveJobs() async {
        guard isActingAdministrator(), needsRestore else { return }
        if let existing = restoreTask {
            await existing.value
            return
        }
        let task = Task { [weak self] in
            await self?.performRestore()
            return ()
        }
        restoreTask = task
        await task.value
        restoreTask = nil
    }

    func performRestore() async {
        guard let scope = await scope() else { return }
        do {
            let jobs = try await client.libraryRefreshJobs(scope)
            needsRestore = false
            for job in jobs where job.kind == "library_refresh" && !job.terminal {
                guard let libraryID = job.libraryID, !libraryID.isEmpty else { continue }
                // Do not replace a refresh this session is already tracking
                // (its own poll owns that job).
                if isRefreshActive(libraryID) { continue }
                let libraryJob = job.asLibraryJob
                setRefresh(libraryID, .running(libraryJob))
                startPolling(jobID: libraryJob.id, libraryID: libraryID)
            }
        } catch let error as SiloAPIError where Self.isForbidden(error) {
            // Not the acting administrator: nothing to restore, stop asking.
            needsRestore = false
        } catch {
            // The server could not be reached: keep `needsRestore` so the next
            // state read tries again when the connection is back.
        }
    }

    // MARK: - Scan Library Files

    /// Starts a filesystem scan of one library (`startLibraryScan`,
    /// `POST /api/v2/scan` with `{ "library_id": "<id>" }`). Non-retryable:
    /// the request is never replayed automatically, and a repeated press
    /// while one is in flight joins that request instead of sending another.
    func scan(_ libraryID: String) async -> LibraryAdminOutcome {
        guard isActingAdministrator() else {
            return .failed(message: L10n.string("Only the server administrator can scan a library."))
        }
        if let existing = scanTasks[libraryID] {
            return await existing.value
        }
        if isScanActive(libraryID) {
            return .alreadyInProgress
        }
        let task = Task { [weak self] in
            guard let self else { return LibraryAdminOutcome.failed(message: "") }
            return await self.performScan(libraryID)
        }
        scanTasks[libraryID] = task
        let outcome = await task.value
        scanTasks[libraryID] = nil
        return outcome
    }

    func performScan(_ libraryID: String) async -> LibraryAdminOutcome {
        setScan(libraryID, .starting)
        scansEndedWhileStarting.remove(libraryID)
        guard let scope = await scope() else {
            setScan(libraryID, .failed(LoadFailure(kind: .signedOut).message))
            return .failed(message: LoadFailure(kind: .signedOut).message)
        }
        // Feature detection first: the documented scan capability says whether
        // a scan queue or local ingester exists. An older server without the
        // document still gets the request attempted; the server's own answer
        // then decides.
        if scanSupport == .unknown {
            do {
                let capabilities = try await client.scanCapabilities(scope)
                scanSupport = capabilities.isAvailable ? .available : .unavailable
            } catch let error as SiloAPIError where Self.isForbidden(error) {
                scanSupport = .unavailable
            } catch let error as SiloAPIError where Self.isMissingCapability(error) {
                // The capability document is absent on an older server: try
                // the operation and let the server answer.
                scanSupport = .available
            } catch {
                // A transport failure before anything was sent: report it and
                // let the person try again; nothing was submitted.
                let message = Self.message(for: error)
                setScan(libraryID, .failed(message))
                return .failed(message: message)
            }
        }
        if scanSupport == .unavailable {
            let message = L10n.string("This server doesn't offer library scanning.")
            setScan(libraryID, .failed(message))
            return .failed(message: message)
        }
        // Capture the library's `last_scanned_at` before asking for the scan:
        // a full library scan advances it when it finishes, so a later change
        // is the documented completion signal (Silo has no HTTP scan job).
        let baseline = try? await scanBaseline(libraryID, scope)
        do {
            _ = try await client.startLibraryScan(libraryID: libraryID, scope)
            // Accepted (202): the scan runs asynchronously on the server. There
            // is no scan job resource to monitor; the state reports acceptance
            // and a monitor follows `last_scanned_at` until the scan finishes
            // (or the monitor times out), so the indicator is not indefinite.
            if scansEndedWhileStarting.remove(libraryID) != nil, activeScanRuns[libraryID] == nil {
                // The event already set how it ended.
                return .accepted
            }
            setScan(libraryID, .accepted(baseline: baseline ?? nil))
            startScanMonitor(libraryID: libraryID, baseline: baseline ?? nil)
            return .accepted
        } catch let error as SiloAPIError where Self.isForbidden(error) {
            scanSupport = .unavailable
            let message = L10n.string("Only the server administrator can scan a library.")
            setScan(libraryID, .failed(message))
            return .failed(message: message)
        } catch let error as SiloAPIError where Self.isConflict(error) {
            let message = Self.problemMessage(error, fallback: L10n.string("This library is disabled."))
            setScan(libraryID, .failed(message))
            return .failed(message: message)
        } catch {
            let message = Self.message(for: error)
            setScan(libraryID, .failed(message))
            return .failed(message: message)
        }
    }

    /// The library's `last_scanned_at` as `listLibraries` reports it, or nil
    /// when the library is not in the list or the read failed.
    func scanBaseline(_ libraryID: String, _ scope: ProfileScope) async throws -> String? {
        let libraries = try await client.adminLibraries(scope)
        guard let library = libraries.first(where: { $0.id == libraryID }) else {
            throw SiloAPIError.malformedProblem(statusCode: 404)
        }
        return library.lastScannedAt
    }

    /// Starts the one monitor that follows a scan of `libraryID` to its
    /// `last_scanned_at` change. There is one monitor per library (never per
    /// poster card), and it stops on completion, after
    /// `scanMonitorMaximumSeconds`, or after repeated read failures — a
    /// monitor that is unavailable never leaves the indicator up indefinitely.
    func startScanMonitor(libraryID: String, baseline: String?) {
        scanMonitorTasks[libraryID]?.cancel()
        scanMonitorTasks[libraryID] = Task { [weak self] in
            await self?.monitorScan(libraryID: libraryID, baseline: baseline)
        }
    }

    // MARK: - Library metadata refresh

    /// Starts a metadata refresh of one library (`refreshLibraryMetadata`,
    /// `POST /api/v2/libraries/{id}/refresh-metadata`): `quick` for the titles
    /// missing something, `full` for every matched title. Then monitors the accepted job to a terminal state through
    /// `getLibraryJob` (`GET /api/v2/library-jobs/{job_id}`).
    func refreshMetadata(_ libraryID: String, mode: LibraryRefreshBody.Mode = .quick) async -> LibraryAdminOutcome {
        guard isActingAdministrator() else {
            return .failed(message: L10n.string("Only the server administrator can refresh library metadata."))
        }
        if let existing = refreshTasks[libraryID] {
            return await existing.value
        }
        if isRefreshActive(libraryID) {
            return .alreadyInProgress
        }
        let task = Task { [weak self] in
            guard let self else { return LibraryAdminOutcome.failed(message: "") }
            return await self.performRefresh(libraryID, mode: mode)
        }
        refreshTasks[libraryID] = task
        let outcome = await task.value
        refreshTasks[libraryID] = nil
        return outcome
    }

    /// Requests cancellation of a running refresh (`cancelLibraryJob`). The
    /// job reports `canceling` until the server settles it; polling continues
    /// until the job is terminal.
    func cancelRefresh(_ libraryID: String) async -> LibraryAdminOutcome {
        guard isActingAdministrator() else {
            return .failed(message: L10n.string("Only the server administrator can stop a metadata refresh."))
        }
        guard case .running(let job) = states[libraryID]?.refresh ?? .idle,
              job.cancelable else {
            return .alreadyInProgress
        }
        cancelRequested.insert(libraryID)
        setRefresh(libraryID, .canceling(job))
        guard let scope = await scope() else {
            let message = LoadFailure(kind: .signedOut).message
            setRefresh(libraryID, .failed(message))
            return .failed(message: message)
        }
        do {
            let updated = try await client.cancelLibraryJob(jobID: job.id, scope)
            if updated.terminal {
                apply(job: updated, libraryID: libraryID)
            } else {
                setRefresh(libraryID, .canceling(updated))
            }
            return .accepted
        } catch let error as SiloAPIError where Self.isForbidden(error) {
            cancelRequested.remove(libraryID)
            let message = L10n.string("Only the server administrator can stop a metadata refresh.")
            setRefresh(libraryID, .running(job))
            return .failed(message: message)
        } catch {
            // Cancellation is best-effort: the job may have finished on its
            // own, or the request failed. The poll continues and reports the
            // job's real terminal outcome; the failure is only toast text.
            cancelRequested.remove(libraryID)
            setRefresh(libraryID, .running(job))
            let message = Self.message(for: error)
            return .failed(message: message)
        }
    }
}
