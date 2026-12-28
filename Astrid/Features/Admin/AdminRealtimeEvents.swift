//
//  AdminRealtimeEvents.swift
//  Astrid
//
//  Silo's admin-only `sessions` and `jobs` channels (`docs/realtime-api.md`).
//  Their events are cues to read the documented resources again, never state:
//  a session event need not carry the row, and a job event carries another
//  shape than `AdminJob`. Delivery is at most once, so every read keeps a slow
//  fallback.
//

import Foundation

/// A frame on the `sessions` or `jobs` channel.
nonisolated enum AdminRealtimeChange: Equatable, Sendable {
    /// The snapshot that opens a subscription, which proves the channel is live.
    case sessionsSubscribed
    case jobsSubscribed
    case sessionsChanged
    /// `isProgress` is a job that only moved on, rather than started or ended.
    case jobChanged(id: String, isProgress: Bool)
}

@MainActor
final class AdminRealtimeEvents {
    private enum Cue { case progress, finished }

    /// How long a job is waited on without an event before it is read anyway.
    static let jobFallback = Duration.seconds(60)
    private static let jobTick = Duration.seconds(1)
    /// Joins the events of one change, and spaces out a running job's progress.
    static let activityDelay = Duration.milliseconds(500)
    static let progressDelay = Duration.seconds(5)
    /// Cues kept for jobs nobody waits for, before they are dropped.
    private static let maximumCues = 100

    /// Whether the events socket is connected now.
    var isConnected: @MainActor () -> Bool = { false }
    /// The server's streams or jobs changed.
    var onActivityChanged: (@MainActor () -> Void)?

    private let sleep: @Sendable (Duration) async throws -> Void
    private var hasSessions = false
    private var hasJobs = false
    private var cues: [String: Cue] = [:]
    /// Counts the connections, since events are missed between two.
    private var connection = 0
    private var delivery: (task: Task<Void, Never>, isUrgent: Bool)?

    init(sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }) {
        self.sleep = sleep
    }

    /// Whether both channels report every change right now.
    var isLive: Bool { hasSessions && hasJobs && isConnected() }

    func connectionDidStart() {
        hasSessions = false
        hasJobs = false
        connection += 1
    }

    func reset() {
        connectionDidStart()
        cues = [:]
        delivery?.task.cancel()
        delivery = nil
    }

    func apply(_ change: AdminRealtimeChange) {
        switch change {
        case .sessionsSubscribed: hasSessions = true
        case .jobsSubscribed: hasJobs = true
        case .sessionsChanged: break
        case .jobChanged(let id, let isProgress):
            if cues.count >= Self.maximumCues { cues = [:] }
            // An ended job outranks progress that was not read yet.
            if !isProgress || cues[id] == nil { cues[id] = isProgress ? .progress : .finished }
            announce(isUrgent: !isProgress)
            return
        }
        announce(isUrgent: true)
    }

    /// Waits before the next read of a job, following `events` when there are any.
    static func wait(
        for id: String, delay: Duration, events: AdminRealtimeEvents?,
        sleep: @Sendable (Duration) async throws -> Void
    ) async throws {
        guard let events else { return try await sleep(delay) }
        try await events.waitForJob(id, delay: delay, sleep: sleep)
    }

    /// Waits before the next read of a job. Without events that is `delay`.
    /// With them, it lasts until the job starts or ends, or until it has moved
    /// on and `delay` has passed.
    private func waitForJob(
        _ id: String, delay: Duration, sleep: @Sendable (Duration) async throws -> Void
    ) async throws {
        guard hasJobs, isConnected() else { return try await sleep(delay) }
        let start = connection
        var waited = Duration.zero
        while waited < Self.jobFallback {
            try await sleep(Self.jobTick)
            waited += Self.jobTick
            let cue = cues[id]
            let isDue = waited >= delay && (cue != nil || connection != start || !isConnected())
            if cue == .finished || isDue {
                cues[id] = nil
                return
            }
        }
    }

    private func announce(isUrgent: Bool) {
        if let delivery {
            guard isUrgent, !delivery.isUrgent else { return }
            delivery.task.cancel()
        }
        let delay = isUrgent ? Self.activityDelay : Self.progressDelay
        delivery = (Task { [weak self, sleep] in
            do { try await sleep(delay) } catch { return }
            guard let self, !Task.isCancelled else { return }
            self.delivery = nil
            self.onActivityChanged?()
        }, isUrgent)
    }
}
