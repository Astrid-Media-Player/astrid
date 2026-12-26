//
//  ConnectionAvailabilityMonitorTests.swift
//  AstridTests
//
//  The connection-availability monitor driven by a scripted probe and a
//  controllable sleep, so automatic reconnection, the single-flight manual
//  retry, repeated interruptions and the pause/resume lifecycle are proved
//  without a server or a clock.
//

import Foundation
import Testing

@testable import Astrid

/// A scripted probe. Every call answers with the current `reachable` flag;
/// tests flip it to move the server between reachable and unreachable.
private final class ScriptedProbe: ConnectionProbing, @unchecked Sendable {
    private let lock = NSLock()
    private var calls = 0
    private var reachable: Bool
    /// Optional gate: when set, the first `gatedCalls` probes suspend until
    /// `release()`.
    private var gate: CheckedContinuation<Void, Never>?
    private var gatedCalls = 0
    /// Sticky release: a gate armed for a call resolves at once once released,
    /// so a `release()` racing the continuation's installation cannot strand it.
    private var released = false

    init(reachable: Bool) {
        self.reachable = reachable
    }

    func setReachable(_ value: Bool) {
        lock.lock()
        reachable = value
        lock.unlock()
    }

    /// Makes the next `count` probes suspend until `release()` is called.
    func gateNextCalls(_ count: Int) {
        lock.lock()
        gatedCalls = count
        released = false
        lock.unlock()
    }

    func release() {
        lock.lock()
        released = true
        let pending = gate
        gate = nil
        lock.unlock()
        pending?.resume()
    }

    func verify(baseURL: URL) async throws {
        lock.lock()
        calls += 1
        let shouldGate = gatedCalls > 0
        if shouldGate { gatedCalls -= 1 }
        let alreadyReleased = released
        lock.unlock()
        if shouldGate && !alreadyReleased {
            await withCheckedContinuation { continuation in
                lock.lock()
                if released {
                    lock.unlock()
                    continuation.resume()
                    return
                }
                gate = continuation
                lock.unlock()
            }
        }
        lock.lock()
        let value = reachable
        lock.unlock()
        if !value { throw SiloAPIError.network(URLError(.cannotConnectToHost)) }
    }

    var callCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return calls
    }
}

/// A sleep that records its requested duration and then suspends until the
/// test cancels the task or calls `release()`, so automatic loops run only
/// when the test lets them. Every concurrent waiter has its own continuation,
/// and cancellation always resumes the waiter, so no task is ever stranded.
private final class ScriptedSleep: @unchecked Sendable {
    private let lock = NSLock()
    private(set) var durations: [Duration] = []
    private var waiters: [Int: CheckedContinuation<Void, Never>] = [:]
    private var nextID = 0

    var sleep: @Sendable (Duration) async throws -> Void {
        { [self] duration in
            lock.lock()
            durations.append(duration)
            let id = nextID
            nextID += 1
            lock.unlock()
            await withTaskCancellationHandler {
                await withCheckedContinuation { (next: CheckedContinuation<Void, Never>) in
                    lock.lock()
                    waiters[id] = next
                    lock.unlock()
                }
            } onCancel: { [self] in
                lock.lock()
                let pending = waiters.removeValue(forKey: id)
                lock.unlock()
                pending?.resume()
            }
            // Cancellation is observed by the caller's next check.
            if Task.isCancelled { throw CancellationError() }
        }
    }

    /// Lets every sleep that is currently waiting return. A later sleep waits
    /// again until the test releases it too.
    func release() {
        lock.lock()
        let pending = Array(waiters.values)
        waiters.removeAll()
        lock.unlock()
        pending.forEach { $0.resume() }
    }

    /// Lets the oldest current waiter return and re-arms for the next one.
    func resumeOnce() {
        lock.lock()
        let oldest = waiters.keys.sorted().first
        let pending = oldest.flatMap { waiters.removeValue(forKey: $0) }
        lock.unlock()
        pending?.resume()
    }

    var recorded: [Duration] {
        lock.lock()
        defer { lock.unlock() }
        return durations
    }
}

@MainActor
private final class RecordingDelegate: ConnectionAvailabilityDelegate {
    private(set) var lost: [ConnectionLossReason] = []
    private(set) var restored = 0

    func monitorDidLoseConnection(_ monitor: ConnectionAvailabilityMonitor, reason: ConnectionLossReason) {
        lost.append(reason)
    }

    func monitorDidRestoreConnection(_ monitor: ConnectionAvailabilityMonitor) {
        restored += 1
    }
}

@MainActor
struct ConnectionAvailabilityMonitorTests {

    private static let serverURL = URL(string: "http://silo.local:8090")!

    // MARK: - Healthy and outage

    @Test
    func aReachableServerStaysHealthy() async {
        let probe = ScriptedProbe(reachable: true)
        let sleep = ScriptedSleep()
        let monitor = ConnectionAvailabilityMonitor(probe: probe, sleep: sleep.sleep)
        let delegate = RecordingDelegate()
        monitor.delegate = delegate
        monitor.start(baseURL: Self.serverURL)
        defer { monitor.stop() }

        await waitUntil { probe.callCount >= 1 }
        #expect(!monitor.isUnavailable)
        #expect(delegate.lost.isEmpty)
        #expect(delegate.restored == 0)
    }

    @Test
    func anUnreachableServerRaisesTheInterruptionOnce() async {
        let probe = ScriptedProbe(reachable: false)
        let sleep = ScriptedSleep()
        let monitor = ConnectionAvailabilityMonitor(probe: probe, sleep: sleep.sleep)
        let delegate = RecordingDelegate()
        monitor.delegate = delegate
        monitor.start(baseURL: Self.serverURL)
        defer { monitor.stop() }

        await waitUntil { monitor.isUnavailable }
        #expect(delegate.lost == [.probeFailed])
        #expect(monitor.interruptionCount == 1)
        #expect(monitor.lossReason == .probeFailed)
    }

    @Test
    func settingsCheckCanRestoreAnExistingOutage() async {
        let probe = ScriptedProbe(reachable: false)
        let sleep = ScriptedSleep()
        let monitor = ConnectionAvailabilityMonitor(probe: probe, sleep: sleep.sleep)
        monitor.start(baseURL: Self.serverURL)
        defer { monitor.stop() }

        await waitUntil { monitor.isUnavailable }
        #expect(await monitor.checkNow() == false)
        probe.setReachable(true)
        #expect(await monitor.checkNow())
        #expect(!monitor.isUnavailable)
    }

    @Test
    func restorationNotifiesOnceAndClearsTheOutage() async {
        let probe = ScriptedProbe(reachable: false)
        let sleep = ScriptedSleep()
        let monitor = ConnectionAvailabilityMonitor(probe: probe, sleep: sleep.sleep)
        let delegate = RecordingDelegate()
        monitor.delegate = delegate
        monitor.start(baseURL: Self.serverURL)
        defer { monitor.stop() }

        await waitUntil { monitor.isUnavailable }
        probe.setReachable(true)
        // Let the automatic reconnect's backoff sleep through.
        await waitUntil { sleep.recorded.count >= 1 }
        sleep.release()
        await waitUntil { !monitor.isUnavailable }

        #expect(delegate.restored == 1)
        #expect(delegate.lost.count == 1)
        #expect(monitor.attemptCount == 0)
    }

    // MARK: - Automatic reconnection and backoff

    @Test
    func automaticReconnectUsesExponentialBackoffCappedAt15Seconds() async {
        let probe = ScriptedProbe(reachable: false)
        let sleep = ScriptedSleep()
        let monitor = ConnectionAvailabilityMonitor(probe: probe, sleep: sleep.sleep)
        monitor.start(baseURL: Self.serverURL)
        defer { monitor.stop() }

        // Wait for the first reconnect sleep, then let each following probe
        // fail so the next backoff step is recorded.
        await waitUntil { sleep.recorded.count >= 1 }
        for expected in 2...6 {
            sleep.resumeOnce()
            await waitUntil { sleep.recorded.count >= expected }
        }
        // The first recorded sleep is the reconnect loop's first backoff
        // (the health loop's sleep is never reached while unavailable).
        let seconds = sleep.recorded.prefix(6).map { $0.components.seconds }
        #expect(Array(seconds) == [1, 2, 4, 8, 15, 15])
    }

    @Test
    func backoffScheduleMatchesThePolicy() {
        #expect(ConnectionAvailabilityMonitor.backoffSeconds(attempt: 0) == 1)
        #expect(ConnectionAvailabilityMonitor.backoffSeconds(attempt: 1) == 1)
        #expect(ConnectionAvailabilityMonitor.backoffSeconds(attempt: 2) == 2)
        #expect(ConnectionAvailabilityMonitor.backoffSeconds(attempt: 4) == 8)
        #expect(ConnectionAvailabilityMonitor.backoffSeconds(attempt: 5) == 15)
        #expect(ConnectionAvailabilityMonitor.backoffSeconds(attempt: 9) == 15)
    }

    // MARK: - Manual retry and single flight

    @Test
    func manualRetryWhileTheServerIsDownReportsFailureAndStaysInterrupted() async {
        let probe = ScriptedProbe(reachable: false)
        let sleep = ScriptedSleep()
        let monitor = ConnectionAvailabilityMonitor(probe: probe, sleep: sleep.sleep)
        let delegate = RecordingDelegate()
        monitor.delegate = delegate
        monitor.start(baseURL: Self.serverURL)
        defer { monitor.stop() }

        await waitUntil { monitor.isUnavailable && !monitor.isAttempting }
        let before = monitor.attemptCount

        let connected = await monitor.retryNow()
        #expect(!connected)
        #expect(monitor.isUnavailable)
        #expect(monitor.attemptCount == before + 1, "the manual attempt is counted once")
        #expect(delegate.restored == 0)
        #expect(delegate.lost == [.probeFailed], "a failed retry does not re-report the outage")
        // The reconnect loop keeps running after a manual failure: releasing
        // a backoff sleep lets it make another attempt, which still fails.
        await waitUntil { sleep.recorded.count >= 1 }
        let callsBefore = probe.callCount
        sleep.resumeOnce()
        await waitUntil { probe.callCount > callsBefore || monitor.attemptCount > before + 1 }
        #expect(monitor.isUnavailable)
    }

    @Test
    func manualRetryRestoresWhenTheServerReturns() async {
        let probe = ScriptedProbe(reachable: false)
        let sleep = ScriptedSleep()
        let monitor = ConnectionAvailabilityMonitor(probe: probe, sleep: sleep.sleep)
        let delegate = RecordingDelegate()
        monitor.delegate = delegate
        monitor.start(baseURL: Self.serverURL)
        defer { monitor.stop() }

        await waitUntil { monitor.isUnavailable && !monitor.isAttempting }
        probe.setReachable(true)

        let connected = await monitor.retryNow()
        #expect(connected)
        #expect(!monitor.isUnavailable)
        #expect(delegate.restored == 1)
    }

    @Test
    func aManualRetryJoinsAnAutomaticAttemptInsteadOfRunningASecondProbe() async {
        let probe = ScriptedProbe(reachable: false)
        let sleep = ScriptedSleep()
        let monitor = ConnectionAvailabilityMonitor(probe: probe, sleep: sleep.sleep)
        let delegate = RecordingDelegate()
        monitor.delegate = delegate
        monitor.start(baseURL: Self.serverURL)
        defer { monitor.stop(); sleep.release() }

        await waitUntil { monitor.isUnavailable }
        // Let the automatic loop start its first attempt and hold its probe.
        probe.gateNextCalls(1)
        let callsBeforeGate = probe.callCount
        sleep.resumeOnce()
        await waitUntil { probe.callCount > callsBeforeGate }
        await waitUntil { monitor.isAttempting }
        let attemptsBefore = monitor.attemptCount
        let callsBefore = probe.callCount

        // The button is pressed while the automatic attempt is in flight: it
        // joins that attempt instead of starting a second probe.
        let joined = Task { @MainActor in await monitor.retryNow() }
        await Task.yield()
        #expect(probe.callCount == callsBefore, "no second probe is started while one is in flight")

        probe.setReachable(true)
        probe.release()
        let connected = await joined.value
        #expect(connected)
        #expect(!monitor.isUnavailable)
        #expect(monitor.attemptCount <= attemptsBefore)
        #expect(delegate.restored == 1)
    }

    // MARK: - Observation from screens

    @Test
    func anObservedUnreachableFailureIsConfirmedByAProbeBeforeInterrupting() async {
        let probe = ScriptedProbe(reachable: false)
        let sleep = ScriptedSleep()
        // Hold the initial health check open so the observation arrives while
        // it is the only probe running. The gate is armed before `start` so it
        // always catches the very first probe.
        probe.gateNextCalls(1)
        let monitor = ConnectionAvailabilityMonitor(probe: probe, sleep: sleep.sleep)
        let delegate = RecordingDelegate()
        monitor.delegate = delegate
        monitor.start(baseURL: Self.serverURL)
        defer { monitor.stop(); sleep.release() }

        await waitUntil { probe.callCount == 1 }
        monitor.observeUnreachableFailure()
        await Task.yield()
        #expect(probe.callCount == 1, "the observation waits on the probe already in flight")
        #expect(!monitor.isUnavailable, "the screen is not taken over before a probe confirms")

        probe.release()
        await waitUntil { monitor.isUnavailable }
        #expect(probe.callCount == 1, "the observation joined the in-flight health probe")
        #expect(delegate.lost == [.observedFailure])
    }

    @Test
    func anObservedFailureWhenTheServerIsReachableDoesNotInterrupt() async {
        let probe = ScriptedProbe(reachable: true)
        let sleep = ScriptedSleep()
        let monitor = ConnectionAvailabilityMonitor(probe: probe, sleep: sleep.sleep)
        let delegate = RecordingDelegate()
        monitor.delegate = delegate
        monitor.start(baseURL: Self.serverURL)
        defer { monitor.stop() }

        monitor.observeUnreachableFailure()
        try? await Task.sleep(for: .milliseconds(40))
        #expect(!monitor.isUnavailable)
        #expect(delegate.lost.isEmpty)
    }

    // MARK: - Repeated interruptions

    @Test
    func aSecondOutageReplacesTheFirstWithoutStacking() async {
        let probe = ScriptedProbe(reachable: false)
        let sleep = ScriptedSleep()
        let monitor = ConnectionAvailabilityMonitor(probe: probe, sleep: sleep.sleep)
        let delegate = RecordingDelegate()
        monitor.delegate = delegate
        monitor.start(baseURL: Self.serverURL)
        defer { monitor.stop(); sleep.release() }

        await waitUntil { monitor.isUnavailable }
        probe.setReachable(true)
        await waitUntil { sleep.recorded.count >= 1 }
        sleep.release()
        await waitUntil { !monitor.isUnavailable }

        // The health loop restarted and is sleeping between checks: let its
        // health sleep through once the server goes away again.
        probe.setReachable(false)
        await waitUntil { sleep.recorded.count >= 2 }
        sleep.release()
        await waitUntil { monitor.isUnavailable }

        #expect(delegate.lost.count == 2)
        #expect(delegate.restored == 1)
        #expect(monitor.interruptionCount == 2)
    }

    // MARK: - Background / foreground

    @Test
    func backgroundPausesAutomaticReconnectionAndForegroundResumesIt() async {
        let probe = ScriptedProbe(reachable: false)
        let sleep = ScriptedSleep()
        let monitor = ConnectionAvailabilityMonitor(probe: probe, sleep: sleep.sleep)
        monitor.start(baseURL: Self.serverURL)
        defer { monitor.stop(); sleep.release() }

        await waitUntil { monitor.isUnavailable }
        monitor.setAppActive(false)
        // The background transition cancels the reconnect loop's sleep and
        // parks it: no probe runs until the app is foregrounded again.
        try? await Task.sleep(for: .milliseconds(40))
        let pausedAt = probe.callCount
        let attemptsAtPause = monitor.attemptCount
        try? await Task.sleep(for: .milliseconds(40))
        #expect(probe.callCount == pausedAt, "no automatic probes run while backgrounded")
        #expect(monitor.attemptCount == attemptsAtPause)

        probe.setReachable(true)
        monitor.setAppActive(true)
        // Foregrounding runs one immediate attempt without waiting for a
        // backoff sleep.
        await waitUntil { !monitor.isUnavailable }
        #expect(!monitor.isUnavailable, "foregrounding checks immediately and restores")
    }

    @Test
    func stoppingTheWatchCancelsEverythingAndForgetsTheServer() async {
        let probe = ScriptedProbe(reachable: false)
        let sleep = ScriptedSleep()
        let monitor = ConnectionAvailabilityMonitor(probe: probe, sleep: sleep.sleep)
        monitor.start(baseURL: Self.serverURL)
        await waitUntil { monitor.isUnavailable }
        monitor.stop()
        sleep.release()

        #expect(!monitor.isUnavailable)
        #expect(monitor.baseURL == nil)
        #expect(monitor.interruptionCount == 0)
        let calls = probe.callCount
        try? await Task.sleep(for: .milliseconds(40))
        #expect(probe.callCount == calls, "no probes run after the watch stops")
    }
}
