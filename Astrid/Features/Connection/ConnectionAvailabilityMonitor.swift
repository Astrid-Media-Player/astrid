//
//  ConnectionAvailabilityMonitor.swift
//  Astrid
//
//  Tracks whether the Silo server Astrid is bound to is still reachable while
//  the app is in use, and coordinates the recovery attempts when it is not.
//
//  The monitor is a pure connectivity probe over the documented public
//  `getSystemInfo` operation (the same unauthenticated check the connection
//  screen runs to verify a server). It never decides what a screen shows and
//  never touches navigation or playback state: it only publishes whether the
//  server is available and owns the single in-flight reconnection attempt.
//
//  - Automatic reconnection runs with backoff (1 s doubling to 15 s), and
//    pauses while the app is in the background.
//  - The manual "Check connection" action funnels through `retryNow()`, which
//    shares the same in-flight guard and probe as the automatic loop, so a
//    button press and the background loop can never run two attempts at once.
//  - A successful check (automatic, manual, or triggered by an outage observed
//    elsewhere) ends the unavailable state and notifies the delegate once.
//

import Foundation
import Observation

/// Why the monitor decided the server is unavailable.
nonisolated enum ConnectionLossReason: Equatable, Sendable {
    /// A health probe failed to reach or verify the server.
    case probeFailed
    /// A screen or playback request observed an unreachable server.
    case observedFailure
}

/// The probe the monitor uses. Protocol-typed so tests can script it without
/// a server. Production uses `SiloConnectionProbe`.
///
/// Off the main actor: the probe runs network work and must not wait behind
/// interface work. `Sendable` so a probe task can be created across the
/// isolation boundary.
nonisolated protocol ConnectionProbing: Sendable {
    /// Verifies the server at `baseURL` answers as a native API v2 Silo server.
    /// Throws when it cannot be reached or does not verify.
    func verify(baseURL: URL) async throws
}

/// The live probe over the documented public discovery operations
/// (`getSystemInfo`, `getSetupStatus`, `getServerIdentity`).
nonisolated final class SiloConnectionProbe: ConnectionProbing, @unchecked Sendable {
    private let client: SiloAPIClient
    private let connector: ServerConnector

    init(client: SiloAPIClient = SiloAPIClient(timeoutSeconds: 6)) {
        self.client = client
        connector = ServerConnector(probe: client)
    }

    func verify(baseURL: URL) async throws {
        _ = try await connector.verify(address: baseURL)
    }

    /// Releases the URLSession's connections when the monitor goes away.
    func invalidate() {
        client.invalidate()
    }
}

@MainActor
@Observable
final class ConnectionAvailabilityMonitor {
    /// The address the monitor is bound to. Nil means there is nothing to
    /// watch yet (a fresh install before a server has been chosen).
    private(set) var baseURL: URL?

    /// Whether the server was determined to be unavailable. While true the
    /// hosted interface shows the connection banner.
    private(set) var isUnavailable = false

    /// Whether a reconnection attempt (automatic or manual) is in flight.
    private(set) var isAttempting = false

    /// How many reconnection attempts have run since the outage began.
    private(set) var attemptCount = 0

    /// The reason the outage was first reported. Kept for diagnostics only.
    private(set) var lossReason: ConnectionLossReason?

    /// How many times the connection has been lost since the monitor was
    /// bound; a second loss replaces the first (never stacks).
    private(set) var interruptionCount = 0

    /// Backoff schedule for automatic reconnection: 1 s doubling to 15 s.
    static let backoffCapSeconds: Double = 15
    /// How often the healthy state is re-checked.
    static let healthInterval: Duration = .seconds(4)
    /// Bounds one probe so a hung socket cannot stall the loop.
    static let probeTimeout: Duration = .seconds(6)

    @ObservationIgnored weak var delegate: ConnectionAvailabilityDelegate?
    @ObservationIgnored private let probe: ConnectionProbing
    @ObservationIgnored private let sleep: @Sendable (Duration) async throws -> Void
    @ObservationIgnored private let probeTimeout: Duration
    @ObservationIgnored private let backoffCapSeconds: Double
    @ObservationIgnored private let healthInterval: Duration

    @ObservationIgnored private var healthTask: Task<Void, Never>?
    @ObservationIgnored private var reconnectTask: Task<Void, Never>?
    /// The single in-flight reconnection attempt, shared by the automatic loop
    /// and `retryNow()`. Whichever caller runs it counts and performs exactly
    /// one probe, so the button and the loop can never duplicate an attempt.
    @ObservationIgnored private var attemptTask: Task<Bool, Never>?
    /// The single in-flight healthy-path probe, shared by the periodic health
    /// loop and an observed unreachable failure.
    @ObservationIgnored private var healthProbeTask: Task<Bool, Never>?
    /// Whether an observed request failure is waiting on the healthy-path
    /// probe, so a failed confirmation is reported as `observedFailure`.
    @ObservationIgnored private var pendingObservation = false
    /// Whether the app is in the background: automatic health checks and
    /// reconnection pause and resume with the app's activation.
    @ObservationIgnored private var isSuspended = false
    @ObservationIgnored private var isActive = false

    init(
        probe: ConnectionProbing,
        sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) },
        probeTimeout: Duration = ConnectionAvailabilityMonitor.probeTimeout,
        backoffCapSeconds: Double = ConnectionAvailabilityMonitor.backoffCapSeconds,
        healthInterval: Duration = ConnectionAvailabilityMonitor.healthInterval
    ) {
        self.probe = probe
        self.sleep = sleep
        self.probeTimeout = probeTimeout
        self.backoffCapSeconds = backoffCapSeconds
        self.healthInterval = healthInterval
    }

    // A synthesized isolated deinit that touches main-actor state crashes the
    // Swift 6.4.2 concurrency runtime's main-executor check (see
    // `WebSessionController`). Teardown happens in `stop()`, which the session
    // controller calls when the watch ends or the window closes.

    // MARK: - Lifecycle

    /// Starts watching the server at `baseURL`. Calling it again with a
    /// different address stops the old watch and starts over in the healthy
    /// state. Calling it with the same address while already watching is a
    /// no-op.
    func start(baseURL: URL) {
        if self.baseURL == baseURL, isActive { return }
        stop()
        self.baseURL = baseURL
        isActive = true
        isUnavailable = false
        isAttempting = false
        attemptCount = 0
        lossReason = nil
        startHealthLoop()
    }

    /// Stops watching: cancels every task and resets the availability state
    /// without notifying the delegate (sign-out, server change, teardown).
    func stop() {
        tearDown()
        baseURL = nil
        isActive = false
        isUnavailable = false
        isAttempting = false
        attemptCount = 0
        lossReason = nil
        interruptionCount = 0
    }

    /// Tears down the tasks for a server that is no longer being used. The
    /// caller is responsible for the state reset (the session controller calls
    /// `reset()` when the stage changes).
    func reset() {
        tearDown()
    }

    private func tearDown() {
        healthTask?.cancel()
        healthTask = nil
        healthProbeTask?.cancel()
        healthProbeTask = nil
        pendingObservation = false
        reconnectTask?.cancel()
        reconnectTask = nil
        attemptTask?.cancel()
        attemptTask = nil
        isAttempting = false
    }

    /// Backgrounding pauses automatic checks and reconnection; foregrounding
    /// resumes them and runs one immediate check: a healthy server is
    /// confirmed at once, and an unavailable one gets an immediate reconnection
    /// attempt instead of waiting out the next backoff step.
    func setAppActive(_ active: Bool) {
        isSuspended = !active
        guard isActive else { return }
        if active {
            Task { [weak self] in
                guard let self, self.isActive else { return }
                if self.isUnavailable {
                    if await self.runAttempt() {
                        self.restore()
                    } else {
                        self.startReconnectLoop()
                    }
                } else {
                    await self.probeAndApply()
                }
            }
        } else {
            reconnectTask?.cancel()
            reconnectTask = nil
        }
    }

    // MARK: - Failure observation

    /// A screen or playback request observed the server as unreachable (a
    /// transport failure, not an HTTP refusal). The monitor confirms with one
    /// probe before showing the banner, so a single dropped
    /// request cannot flash the banner.
    ///
    /// A confirmation already in flight (a health check, or an earlier
    /// observation) is joined rather than duplicated. When the outage is
    /// already known, this is a no-op.
    func observeUnreachableFailure() {
        guard isActive, !isUnavailable, !isAttempting else { return }
        pendingObservation = true
        if healthProbeTask == nil {
            _ = Task { [weak self] in await self?.probeAndApply() }
        }
    }

    // MARK: - Manual retry

    /// The manual "Check connection" action. Runs the same single-flight
    /// attempt as the automatic loop and answers whether the connection is
    /// back. A retry that arrives while an attempt is already running joins
    /// it instead of starting a second one.
    @discardableResult
    func retryNow() async -> Bool {
        guard isActive, isUnavailable else { return true }
        let connected = await runAttempt()
        if connected {
            restore()
        }
        return connected
    }

    // MARK: - Probing

    private func startHealthLoop() {
        healthTask?.cancel()
        healthTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                // Once the server is determined unavailable the reconnect loop
                // owns the outage; the health loop steps aside until
                // `restore()` starts it again.
                if self.isUnavailable { return }
                if !self.isSuspended, !self.isAttempting {
                    await self.probeAndApply()
                }
                if self.isUnavailable || Task.isCancelled { return }
                do {
                    try await self.sleep(self.healthInterval)
                } catch {
                    return
                }
            }
        }
    }

    /// One health check on the healthy path. A failed probe moves the monitor
    /// into the unavailable state and reports the outage. Every caller on the
    /// healthy path (the periodic health loop and an observed request failure)
    /// shares the one in-flight probe, so an observation joining a health check
    /// never runs a second probe.
    private func probeAndApply() async {
        _ = await checkNow(reportFailure: true)
    }

    /// Settings shares any live health probe without declaring an outage
    /// unless the monitor also observed a failed request.
    func checkNow(reportFailure: Bool = false) async -> Bool {
        // A manual check in Settings joins the same recovery as the banner.
        if isUnavailable, !reportFailure { return await retryNow() }
        guard isActive, !isUnavailable, !isAttempting else { return false }
        let task: Task<Bool, Never>
        if let healthProbeTask {
            task = healthProbeTask
        } else {
            let started = Task { @MainActor [weak self] () -> Bool in
                guard let self else { return false }
                return await self.singleProbe()
            }
            healthProbeTask = started
            task = started
        }
        let healthy = await task.value
        if healthProbeTask == task { healthProbeTask = nil }
        guard !task.isCancelled, isActive, !isUnavailable else { return false }
        if healthy {
            pendingObservation = false
            return true
        }
        guard reportFailure || pendingObservation else { return false }
        let reason: ConnectionLossReason = pendingObservation ? .observedFailure : .probeFailed
        pendingObservation = false
        enterUnavailable(reason: reason)
        return false
    }

    /// One probe, bounded by `probeTimeout`. The probe itself runs off the
    /// main actor; only this monitor's state is main-actor isolated.
    private func singleProbe() async -> Bool {
        guard let baseURL else { return false }
        return await Self.probe(probe, baseURL: baseURL, timeout: probeTimeout)
    }

    /// Runs one bounded probe off the main actor, so a slow network exchange
    /// never blocks interface work. Shared by the health loop, the automatic
    /// reconnect loop and the manual retry. The timeout runs on the system
    /// clock, never the loop's injectable sleep, so tests can drive the loops
    /// deterministically without racing the timeout.
    private nonisolated static func probe(
        _ probe: ConnectionProbing,
        baseURL: URL,
        timeout: Duration
    ) async -> Bool {
        do {
            try await withThrowingTaskGroup(of: Void.self) { group in
                group.addTask {
                    try await probe.verify(baseURL: baseURL)
                }
                group.addTask {
                    try await Task.sleep(for: timeout)
                    throw SiloAPIError.network(URLError(.timedOut))
                }
                try await group.next()
                group.cancelAll()
            }
            return true
        } catch {
            return false
        }
    }

    // MARK: - Unavailable state and reconnection

    private func enterUnavailable(reason: ConnectionLossReason) {
        guard isActive, !isUnavailable else { return }
        isUnavailable = true
        lossReason = reason
        interruptionCount += 1
        attemptCount = 0
        delegate?.monitorDidLoseConnection(self, reason: reason)
        startReconnectLoop()
    }

    private func startReconnectLoop() {
        guard isActive, isUnavailable, reconnectTask == nil, !isSuspended else { return }
        reconnectTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self, self.isActive, self.isUnavailable else { return }
                // The delay follows the number of failed attempts so far:
                // 1 s before the first, then 2, 4, 8, 15, 15 …
                let delay = Self.backoffSeconds(
                    attempt: self.attemptCount + 1, cap: self.backoffCapSeconds)
                do {
                    try await self.sleep(.seconds(delay))
                } catch {
                    return
                }
                guard !Task.isCancelled, self.isActive, self.isUnavailable, !self.isSuspended else { return }
                let connected = await self.runAttempt()
                if connected {
                    self.restore()
                    return
                }
            }
        }
    }

    /// Runs one reconnection attempt, joining one already in flight. Counts
    /// the attempt once per run.
    private func runAttempt() async -> Bool {
        if let attemptTask {
            return await attemptTask.value
        }
        isAttempting = true
        attemptCount += 1
        let task = Task { @MainActor [weak self] () -> Bool in
            guard let self else { return false }
            return await self.singleProbe()
        }
        attemptTask = task
        let connected = await task.value
        if attemptTask == task { attemptTask = nil }
        isAttempting = false
        return connected
    }

    private func restore() {
        guard isUnavailable else { return }
        reconnectTask?.cancel()
        reconnectTask = nil
        isUnavailable = false
        isAttempting = false
        attemptCount = 0
        lossReason = nil
        delegate?.monitorDidRestoreConnection(self)
        // The health loop stepped aside while the reconnect loop owned the
        // outage; resume healthy monitoring now that the server answers again.
        if isActive { startHealthLoop() }
    }

    /// The pause before an automatic reconnect attempt: 1 s doubling to the
    /// cap.
    nonisolated static func backoffSeconds(attempt: Int, cap: Double = backoffCapSeconds) -> Double {
        guard attempt > 0 else { return 1 }
        let power = min(Double(attempt - 1), 10)
        return min(pow(2, power), cap)
    }
}

/// Receives the monitor's outage and recovery notifications. The session
/// controller is the production delegate.
@MainActor
protocol ConnectionAvailabilityDelegate: AnyObject {
    func monitorDidLoseConnection(_ monitor: ConnectionAvailabilityMonitor, reason: ConnectionLossReason)
    func monitorDidRestoreConnection(_ monitor: ConnectionAvailabilityMonitor)
}
