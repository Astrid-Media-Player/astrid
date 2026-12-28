//
//  PlaybackCoordinator.swift
//  Astrid
//

import Foundation

/// One playback session's lifecycle: start, play, recover, stop.
///
/// Owns the attempt and the policy; renders nothing and talks to no framework.
/// The view layer observes it; the engine executes plans it adopts.
///
/// Every decision that involves a fault goes through `PlaybackRecoveryPolicy`
/// rather than a branch here, so §6 has one definition.
nonisolated final class PlaybackCoordinator: @unchecked Sendable {
    private let transport: PlaybackTransport
    private let engine: PlaybackEngine
    private let clock: @Sendable () -> Double

    /// The session in progress, if any.
    private(set) var currentPlan: PlaybackPlan?
    private(set) var attemptID: String?
    private(set) var phase: PlaybackPhase = .loading
    private(set) var attemptCount = 0
    private(set) var triedPlanKeys: [String] = []
    private var savedSourcePosition: Double?
    private var reconnecting = false
    /// Identifies the engine load in progress. A load that is overtaken by a
    /// newer plan, a new attempt or the player closing never starts playing.
    private var loadID: UInt64 = 0
    /// Changes when a new attempt or closing the player takes over. The attempt
    /// ID cannot say so: a start Silo asks us to repeat gets a new one.
    private(set) var ownerID: UInt64 = 0
    /// The viewer's play or pause choice, read when a load is ready to start.
    var wantsToPlay: @MainActor @Sendable () -> Bool = { true }

    /// The server the plan's relative media URLs resolve against.
    private let mediaBaseURL: URL

    init(
        transport: PlaybackTransport,
        engine: PlaybackEngine,
        mediaBaseURL: URL,
        clock: @escaping @Sendable () -> Double = { Date().timeIntervalSinceReferenceDate }
    ) {
        self.transport = transport
        self.engine = engine
        self.mediaBaseURL = mediaBaseURL
        self.clock = clock
    }

    // MARK: - Starting

    func start(_ request: StartRequest) async throws -> PlaybackDecision {
        let decision = try await requestStart(request)
        try await adopt(decision)
        return decision
    }

    /// A missing response can be replayed with the same ID. A temporary
    /// planning refusal is a stored decision, so each retry needs a new ID.
    func requestStart(
        _ original: StartRequest,
        sleep: @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
    ) async throws -> PlaybackDecision {
        let began = ContinuousClock.now
        var paused = Duration.zero
        var request = original
        let delays = [2, 5, 10, 20]
        var refusals = 0
        var missed = 0
        while true {
            try Task.checkCancellation()
            attemptID = request.playbackAttemptID
            // Closing the player must not abort the request: Silo may already
            // have created the session, and only its answer names it.
            let answer = Task { [transport, request] in try await transport.start(request) }
            let decision: PlaybackDecision
            do {
                decision = try await answer.value
            } catch let error as PlaybackTransportError {
                try Task.checkCancellation()
                guard let delay = error.startRetryDelay(after: missed, waited: max(paused, .now - began)) else { throw error }
                try await sleep(delay)
                guard attemptID == request.playbackAttemptID else { throw CancellationError() }
                paused += delay
                missed += 1
                continue
            }
            guard !Task.isCancelled, attemptID == request.playbackAttemptID else {
                // Silo created a session nobody will play.
                releaseUnadopted(decision, installationID: request.installationID)
                throw CancellationError()
            }
            guard case .unavailable(let terminal) = decision,
                  terminal.isRetryable, terminal.reason == "transcode_start_failed",
                  refusals < delays.count else { return decision }
            PlaybackLog.terminal(terminal)
            try await sleep(.seconds(delays[refusals]))
            guard attemptID == request.playbackAttemptID else { throw CancellationError() }
            refusals += 1
            request.playbackAttemptID = UUID().uuidString
        }
    }

    /// Stops the session behind an answer that arrived too late to be used.
    /// Nothing was watched, so the stop carries no final sample.
    func releaseUnadopted(_ decision: PlaybackDecision, installationID: String) {
        guard case .playable(let plan) = decision, plan.sessionID != currentPlan?.sessionID else { return }
        let request = StopRequest(
            installationID: installationID, stopID: UUID().uuidString.lowercased(), finalSample: nil)
        // Detached from the caller, which is usually cancelled already.
        Task { [transport] in await transport.sendStop(request, sessionID: plan.sessionID) }
    }

    /// The URL to hand the player for a plan's media.
    ///
    /// The plan names the URL; the client never composes one (§4.2). It is
    /// replayed as issued — including its signed token — and only resolved
    /// against the server when the server gave it relative.
    ///
    /// A relative URL is joined under the server's base path, exactly as every
    /// other documented route is, so a server behind a reverse-proxy prefix
    /// (`https://example.com/silo`) keeps it.
    static func mediaURL(for plan: PlaybackPlan, baseURL: URL) -> URL? {
        guard let components = URLComponents(string: plan.stream.url) else { return nil }
        if components.scheme != nil { return components.url }
        return URL(string: SiloRequestURL.make(path: plan.stream.url, baseURL: baseURL).absoluteString)
    }

    /// Applies a decision: plays it, or leaves a terminal as the outcome.
    func adopt(_ decision: PlaybackDecision) async throws {
        switch decision {
        case .playable(let plan):
            triedPlanKeys.removeAll()
            attemptCount = 0
            currentPlan = plan
            // A startup subtitle change can precede the engine's first tick.
            // Replan from the resume point, not the initial zero clock.
            playerPosition = plan.timeline.playerStartSeconds
            phase = .loading
            reconnecting = false
            // The plan's own position is in the player's clock; the engine
            // starts there, so a resume point is honoured without a local seek.
            _ = try await loadAndPlay(plan)
        case .unavailable(let terminal):
            // A terminal is a decision, not a transport error. It has no
            // session and never reaches the engine.
            currentPlan = nil
            throw PlaybackTerminalError(terminal: terminal)
        }
    }

    /// Records a replan's playable answer without re-running the start path.
    ///
    /// A recovery replan keeps the attempt's failed keys and recovery count
    /// (protocol §6.2): only a failed route is excluded, and a reconnect's
    /// plan must not reset the loop guard. The session drives the engine
    /// itself, deciding whether the new plan can be applied in place.
    /// Returns true when the current engine stays loaded. Its clock may
    /// have advanced since the request, and no new first frame will arrive.
    @discardableResult
    func adoptReplan(_ plan: PlaybackPlan, allowReuse: Bool = false) -> Bool {
        let reuse = allowReuse && (currentPlan.map { plan.keepsTransport(from: $0) } ?? false)
        currentPlan = plan
        reconnecting = false
        if !reuse {
            loadID &+= 1
            phase = .loading
            playerPosition = plan.timeline.playerStartSeconds
        }
        return reuse
    }

    /// Lists an announced subtitle in the current plan. See `SubtitleDecision.add`.
    func addAnnounced(_ track: SubtitleTrack) -> Bool {
        currentPlan?.subtitle.add(track) ?? false
    }

    /// Begins a fresh attempt with a new attempt id, resetting the loop guard
    /// and the recorded position. Used when a session is gone or expired.
    func beginNewAttempt(attemptID: String) {
        self.attemptID = attemptID
        ownerID &+= 1
        loadID &+= 1
        currentPlan = nil
        attemptedKeysReset()
    }

    private func attemptedKeysReset() {
        triedPlanKeys.removeAll()
        attemptCount = 0
        reconnecting = false
        progressiveDropRepeated = false
    }

    /// Clears the session once it has ended or been stopped.
    func clearSession() {
        loadID &+= 1
        currentPlan = nil
        playerPosition = 0
    }

    /// The player closed: no start still in flight may be adopted.
    func close() {
        attemptID = nil
        ownerID &+= 1
        clearSession()
    }

    // MARK: - Progress

    /// The player's last reported position, on the player's clock.
    ///
    /// Fed by the engine's `position` events rather than read from the player:
    /// the engine is main-actor isolated, and asking it synchronously from here
    /// would mean an await in every caller for a number the engine already
    /// publishes.
    private(set) var playerPosition: Double = 0

    func notePlayerPosition(_ seconds: Double) {
        playerPosition = seconds
    }

    /// The source position a progress sample should report (§2.5).
    ///
    /// Source position, not player position: the offset belongs to the plan's
    /// timeline, and reporting the player's clock would corrupt resume on a
    /// server-anchored route.
    func sourcePosition() -> Double? {
        guard let plan = currentPlan else { return nil }
        return plan.timeline.sourcePosition(forPlayerPosition: playerPosition)
    }

    /// Starts or stops the player. The coordinator holds the engine, so the
    /// presentation layer asks it rather than reaching for the player.
    func play() async {
        await engine.play()
    }

    func pause() async {
        await engine.pause()
    }

    func selectSubtitle(_ track: SubtitleTrack?) async {
        await engine.selectSubtitle(track)
    }

    func selectAudio(_ track: TrackIdentity?) async {
        await engine.selectAudio(track)
    }

    func audioTrackOptions() async -> [AudioTrackOption] {
        await engine.audioTrackOptions()
    }

    func seek(toPlayerPosition seconds: Double) async {
        await engine.seek(toPlayerPosition: seconds)
    }

    /// The playback speed the viewer chose, remembered so every plan load — a
    /// start, a replan, a recovery — comes back at it.
    private var rate: Float = 1

    /// Records the chosen speed. The engine itself is re-rated on every load
    /// (`loadAndPlay`), so the value survives route changes and recovery.
    func setRate(_ rate: Float) {
        self.rate = Self.sanitizedRate(rate)
    }

    /// The range the engines support; 2× is the reliable forward cap.
    static func sanitizedRate(_ rate: Float) -> Float {
        min(max(rate, 0.5), 2.0)
    }

    /// Installs a plan's media into the engine and, if the viewer still wants
    /// to play once it is ready, starts it at the plan's player position. The session drives replans through this so the
    /// coordinator stays the record of the session and its policy.
    func loadAndPlay(_ plan: PlaybackPlan) async throws -> URL {
        guard let url = Self.mediaURL(for: plan, baseURL: mediaBaseURL) else {
            PlaybackLog.mediaURLUnresolved(plan.stream.url)
            throw PlaybackStartError.unaddressableFile(plan.stream.url)
        }
        PlaybackLog.planAdopted(plan, mediaURL: url)
        loadID &+= 1
        let load = loadID
        try await engine.load(plan, mediaURL: url)
        try checkOwnership(of: load)
        try await engine.prepareStart(at: plan.timeline.playerStartSeconds)
        try await startPrepared(load)
        return url
    }

    private func checkOwnership(of load: UInt64) throws {
        guard load == loadID, !Task.isCancelled else { throw CancellationError() }
    }

    /// Reads the viewer's choice and acts on it without suspending, so a pause
    /// pressed while the media loaded is never overridden.
    @MainActor
    private func startPrepared(_ load: UInt64) throws {
        try checkOwnership(of: load)
        // Re-apply the chosen speed after the (re)load, so a replan or recovery
        // comes back at the rate the viewer selected rather than 1×.
        engine.setRate(rate)
        if wantsToPlay() {
            engine.play()
        } else {
            engine.pause()
        }
    }

    /// The URL a plan's media resolves to, or nil if it is unaddressable.
    func resolveMediaURL(for plan: PlaybackPlan) -> URL? {
        Self.mediaURL(for: plan, baseURL: mediaBaseURL)
    }

    /// Notes that a frame reached the screen, ending the loading phase.
    func didShowFirstFrame() {
        phase = .playing
    }

    func notePaused() {
        savedSourcePosition = sourcePosition()
    }

    // MARK: - Faults

    /// Classifies a fault and produces the action to take.
    func action(for fault: PlaybackFault) -> PlaybackRecoveryAction {
        let context = PlaybackRecoveryContext(
            phase: phase,
            delivery: currentPlan?.delivery ?? .unrecognised(""),
            attemptCount: attemptCount,
            reconnecting: reconnecting,
            progressiveDropRepeated: progressiveDropRepeated)
        let action = PlaybackRecoveryPolicy.action(for: fault, in: context)
        PlaybackLog.fault(fault, action: action)
        return action
    }

    /// Whether the plan can be seeked locally, or needs a reanchor (§5).
    func canSeek(toSourcePosition position: Double) -> Bool {
        guard let plan = currentPlan else { return false }
        return plan.timeline.canSeekLocally(toSourcePosition: position)
    }

    /// Records the reclaimable source position before a recovery.
    func savePositionForRecovery() {
        savedSourcePosition = sourcePosition()
    }

    func markReconnecting() {
        reconnecting = true
    }

    func markReconnectAdopted() {
        reconnecting = false
    }

    /// The `attempted_plan_keys` a recovery replan carries (§6).
    ///
    /// Reconnecks deliberately do not add to it: a no-op track change keeps the
    /// current route eligible, so a later failure recovery still excludes only
    /// the routes that actually failed. The server accepts at most 16.
    static let maximumTriedPlanKeys = 16

    func attemptKeyHistory() -> [String] {
        Array(triedPlanKeys.suffix(Self.maximumTriedPlanKeys))
    }

    /// A route failure: the plan on screen is excluded from the next recovery.
    func excludeCurrentPlan() {
        guard let key = currentPlan?.planAttemptKey, !triedPlanKeys.contains(key) else { return }
        triedPlanKeys.append(key)
        attemptCount += 1
    }

    private var progressiveDropRepeated = false

    /// Records that the plan's first frame reached the screen.
    ///
    /// The engine allows one observer, which the presentation layer owns, so
    /// the phase is reported here rather than read from a second handler. The
    /// phase decides whether a fault is a route failure or a lost stream (§6.2).
    func noteFirstFrame() {
        phase = .playing
        progressiveDropRepeated = false
    }

    /// Records that a new plan is loading, so a failure is attributed to it.
    func noteLoading() {
        phase = .loading
    }

    func noteProgressiveDrop() {
        progressiveDropRepeated = true
    }

    // MARK: - Stopping

    /// Ends the session. The caller mints `stopID` once and keeps it, so every
    /// retry is the same stop and the server replays its receipt (§2.6), and
    /// supplies the final sample from the progress reporter, which owns the
    /// session's sequence numbers.
    func stop(
        installationID: String,
        stopID: String,
        finalSample: ProgressSample?
    ) async throws -> StopReceipt? {
        guard let sessionID = currentPlan?.sessionID else { return nil }
        let receipt = try await transport.stop(
            StopRequest(installationID: installationID, stopID: stopID, finalSample: finalSample),
            sessionID: sessionID)
        currentPlan = nil
        return receipt
    }
}

/// A terminal decision, raised rather than silently ignored.
nonisolated struct PlaybackTerminalError: Error, Equatable {
    let terminal: PlaybackTerminal
}
