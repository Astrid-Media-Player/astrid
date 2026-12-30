//
//  LiveSessionController.swift
//  Astrid
//
//  One player's live channel session, from the press on a channel to the stop
//  (`docs/tv-api.md`, "Live channels"). It holds no player, so the rules can be
//  tested by themselves:
//
//  - Every start the viewer makes has a new attempt id. The same id is sent
//    again only to repeat a start that got no answer.
//  - Going to another live channel names the session with the picture as the one
//    it replaces, and that session is kept alive until the new one is ready. A
//    refused change names the channel to go back to.
//  - A pick never waits for the one before. What an abandoned start made is
//    stopped when it answers, so none is left holding a stream nobody watches.
//  - Nothing is asked in a loop: every retry waits longer than the one before,
//    and each kind of retry gives up.
//  - A paused picture whose session ends rests until the viewer presses Play.
//

import Foundation

@MainActor
final class LiveSessionController {
    enum State: Equatable {
        case idle
        case starting(channelID: String)
        /// `load` changes when the player must open the stream again.
        case playing(channelID: String, session: TVLiveSession, load: Int)
        /// Playing, but the paused picture has nothing left to go on from.
        case resting(channelID: String)
        case recovering(channelID: String)
        case ended(channelID: String, reason: String)
        case refused(channelID: String, refusal: LiveRefusal, backTo: String?)
    }

    struct Service {
        var start: @MainActor (_ channelID: String, TVLiveStart) async throws -> TVLiveSession
        var canWait: @MainActor () -> Bool
        var read: @MainActor (_ sessionID: String, _ wait: Bool) async throws -> TVLiveSession
        var heartbeat: @MainActor (_ sessionID: String, _ paused: Bool, TVLiveStalls) async throws -> TVLiveSession
        var stop: @MainActor (_ sessionID: String, _ release: Bool) async -> Void
        var installationID: @MainActor () async throws -> String
        /// What the player takes now. Asked at each start: the output may have changed.
        var capabilities: @MainActor (_ channelID: String, _ refresh: Bool) async -> TVClientCapabilities
        var now: @MainActor () -> Date = { .now }
        var sleep: @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
    }

    static let startPoll: TimeInterval = 1
    static let startGivesUp: TimeInterval = 45
    static let unavailableRetries: [TimeInterval] = [5, 15, 30, 60]
    static let givesUp: TimeInterval = 10 * 60
    static let reconnects: [TimeInterval] = [1, 2, 4, 8, 15]
    /// The session of a channel the viewer left is not kept for good.
    static let leftBehind: TimeInterval = 3 * 60
    /// An earlier start of the viewer's can still end the session they went on to.
    static let overtakenWithin: TimeInterval = 10
    static let maximumRestarts = 3
    static let restartReasons: Set<String> = ["expired", "ingest_ended", "upstream_lost", "server_stopping"]

    final class Held {
        let channelID: String
        var session: TVLiveSession
        let tookHEVC: Bool
        var since: Date
        var directEnds: [Date] = []
        var pollsOnly = false
        var softwareOnly = false
        var retryAfter: Date?
        var stalls = TVLiveStalls()
        var heartbeat: Task<Void, Never>?
        /// It may have ended since it was last read.
        var isSuspect = false

        init(channelID: String, session: TVLiveSession, tookHEVC: Bool, since: Date) {
            self.channelID = channelID
            self.session = session
            self.tookHEVC = tookHEVC
            self.since = since
        }
    }

    final class Flight {
        let channelID: String
        let attemptID = UUID().uuidString.lowercased()
        let replaces: String?
        var capabilities: TVClientCapabilities?
        var lost = 0
        var lostSince: Date?
        var isOver = false

        init(channelID: String, replaces: String?) {
            self.channelID = channelID
            self.replaces = replaces
        }
    }

    enum Timer { case retry, poll, recover, away }

    var state: State = .idle
    var onState: ((State) -> Void)?
    /// The session on screen was read or answered a heartbeat.
    var onSession: ((TVLiveSession) -> Void)?

    let service: Service
    /// One per player, kept for its life: a session is replaced only by its own player.
    let playerInstanceID = UUID().uuidString.lowercased()
    /// The session with the picture, or that had it last.
    var held: Held?
    /// The session of the channel the viewer is on, until it is ready.
    var opening: Held?
    var flight: Flight?
    var target: String?
    var pickedAt = Date.distantPast
    private(set) var isPaused = false
    var timers: [Timer: Task<Void, Never>] = [:]
    var unavailableFailures = 0
    var unavailableSince: Date?
    var restarts = 0
    var playerFailures = 0
    var playerFailingSince: Date?
    var release: Task<Void, Never>?
    var avoidsDirect = false
    var refreshCapabilities = false
    var loads = 0
    /// Channels whose HEVC this Mac could not show: asked for as H.264 from then on.
    var undecodable: Set<String> = []
    /// Channels whose HEVC the server lets rest after a failure.
    var restingHEVC: Set<String> = []

    init(service: Service) { self.service = service }

    var currentSession: TVLiveSession? { held?.session }

    // MARK: - The viewer

    /// Tuning can take time. Cancel the previous start as soon as the viewer
    /// selects another channel, keeping a playing playlist for replacement.
    func switching(to channelID: String) {
        guard target != channelID else { return }
        target = nil
        clear(.poll, .retry, .recover)
        letGo()
        discard(opening)
        opening = nil
        if held?.session.isDirect == true {
            discard(held)
            held = nil
        }
    }

    func watch(_ channelID: String) {
        clear(.away)
        if target == channelID, state != .idle { return }
        switching(to: channelID)
        avoidsDirect = false
        pickedAt = service.now()
        retarget(channelID)
        if resume(channelID) { return }
        begin(channelID)
    }

    /// The viewer's own try after a refusal, an end, or a rested picture.
    func retry() {
        guard let target, flight == nil else { return }
        let wasResting = if case .resting = state { true } else { false }
        isPaused = false
        retarget(target)
        held.map { if $0.channelID == target { $0.isSuspect = true } }
        if wasResting || !resume(target) { begin(target) }
    }

    /// The viewer left live channels: every session is stopped.
    func leave() {
        target = nil
        clear(.retry, .poll, .recover, .away)
        letGo()
        discard(opening)
        discard(held)
        opening = nil
        held = nil
        set(.idle)
    }

    func setPaused(_ paused: Bool) { isPaused = paused }

    func noteStall(milliseconds: Int) {
        held?.stalls.count += 1
        held?.stalls.milliseconds += milliseconds
    }

    /// The picture has moved for long enough that earlier failures stop counting.
    func playbackSettled() {
        restarts = 0
        playerFailures = 0
        playerFailingSince = nil
    }

    /// The connection is back: a waiting retry goes out now.
    func connectionRestored() {
        playerFailures = 0
        if case .refused(let channelID, .unreachable, _) = state, channelID == target { return retry() }
        guard case .recovering = state else { return }
        if let flight {
            flight.lost = 0
            clear(.retry)
            send(flight)
        } else if let held {
            let wait = held.retryAfter?.timeIntervalSince(service.now()) ?? 0
            recover(held, after: max(0, wait))
        }
    }

    /// The events socket named a session of this profile as over.
    func sessionEnded(_ event: TVSessionEndedEvent) {
        if let opening, opening.session.id == event.sessionID {
            readAgain(opening)
        } else if let held, held.session.id == event.sessionID {
            ended(held, reason: event.reason)
        }
    }

    /// The player met an error it cannot play through. The session is read
    /// before anything is loaded again: it may have ended, or its stream may
    /// have been set up anew. `HEVC` is not asked for again once it failed here.
    func playerFailed(isDecoding: Bool) {
        guard let held, target == held.channelID, case .playing = state else { return }
        if isDecoding, held.tookHEVC, undecodable.insert(held.channelID).inserted {
            return begin(held.channelID)
        }
        held.isSuspect = true
        if isPaused { return set(.resting(channelID: held.channelID)) }
        set(.recovering(channelID: held.channelID))
        failedOnce(held)
    }

    /// The output changed: the running session is replaced by one that names
    /// what this Mac shows now.
    func outputChanged() {
        guard case .playing(let channelID, _, _) = state, flight == nil, !isPaused else { return }
        begin(channelID, quietly: true)
    }
}

extension LiveSessionController {
    // MARK: - Starting

    func retarget(_ channelID: String) {
        target = channelID
        clear(.retry, .poll, .recover)
        unavailableFailures = 0
        unavailableSince = nil
        restarts = 0
        playerFailures = 0
        playerFailingSince = nil
    }

    /// Goes on with the session held for the channel, when there is one.
    func resume(_ channelID: String) -> Bool {
        guard let held, held.channelID == channelID, !held.session.isEnded else { return false }
        if held.isSuspect {
            set(.recovering(channelID: channelID))
            recover(held, after: 0)
        } else {
            follow(held)
        }
        return true
    }

    /// The viewer moved on from the start on its way. Nothing waits for it.
    func letGo() {
        guard let flight else { return }
        settle(flight)
        // It named the held session as the one to replace and may still end it.
        held?.isSuspect = true
    }

    func settle(_ flight: Flight) {
        flight.isOver = true
        self.flight = nil
        clear(.retry)
    }

    func begin(_ channelID: String, quietly: Bool = false) {
        guard flight == nil else { return }
        if !quietly { set(.starting(channelID: channelID)) }
        let replaces = held.flatMap { $0.session.isEnded ? nil : $0.session.id }
        let next = Flight(channelID: channelID, replaces: replaces)
        flight = next
        send(next)
    }

    func send(_ flight: Flight) {
        Task { [weak self, service] in
            do {
                let installation = try await service.installationID()
                let refresh = self?.refreshCapabilities == true && self?.avoidsDirect == false
                let measured = await service.capabilities(flight.channelID, refresh)
                await self?.release?.value
                guard let self, !flight.isOver else { return }
                // A repeat has to say the same as the request it repeats.
                let leavesOutHEVC = self.undecodable.contains(flight.channelID)
                    || self.restingHEVC.contains(flight.channelID)
                var capabilities = flight.capabilities ?? (leavesOutHEVC ? .baseline : measured)
                if self.avoidsDirect { capabilities.direct = nil }
                flight.capabilities = capabilities
                let session = try await service.start(flight.channelID, TVLiveStart(
                    installationID: installation, playerInstanceID: self.playerInstanceID,
                    attemptID: flight.attemptID, replaceSessionID: flight.replaces,
                    clientCapabilities: capabilities))
                self.answered(flight, session)
            } catch {
                self?.failed(flight, error)
            }
        }
    }

    func answered(_ flight: Flight, _ session: TVLiveSession) {
        guard !flight.isOver else {
            // Nobody watches what an abandoned start made.
            if held?.session.id != session.id, opening?.session.id != session.id { stop(session) }
            return
        }
        settle(flight)
        let next = Held(
            channelID: flight.channelID, session: session,
            tookHEVC: flight.capabilities?.takesHEVC == true, since: service.now())
        opening = next
        keepAlive(next)
        follow(next)
    }

    func failed(_ flight: Flight, _ error: any Error) {
        guard !flight.isOver else { return }
        if let refusal = error as? TVRequestRefusal, ![408, 429, 502, 504].contains(refusal.problem.status) {
            settle(flight)
            if refusal.problem.status == 422, refusal.problem.code == "validation_failed", flight.capabilities?.direct != nil {
                avoidsDirect = true
                refreshCapabilities = true
                return begin(flight.channelID)
            }
            let wait = max(unavailableWait, refusal.retryAfterSeconds ?? 0)
            return refuse(flight.channelID, .from(
                type: refusal.problem.code, code: refusal.problem.errors.first?.code, wait: wait, now: service.now()),
                tookHEVC: refusal.problem.status != 503 && flight.capabilities?.takesHEVC == true)
        }
        // No answer: the same start is asked again, further apart each time.
        let now = service.now()
        let since = flight.lostSince ?? now
        flight.lostSince = since
        guard now.timeIntervalSince(since) < Self.givesUp else { return unreachable(flight.channelID) }
        set(.recovering(channelID: flight.channelID))
        let wait = Self.reconnects[min(flight.lost, Self.reconnects.count - 1)]
        flight.lost += 1
        later(.retry, after: max(wait, (error as? TVRequestRefusal)?.retryAfterSeconds ?? 0)) { $0.send(flight) }
    }

    var unavailableWait: TimeInterval {
        Self.unavailableRetries[min(unavailableFailures, Self.unavailableRetries.count - 1)]
    }

    func unreachable(_ channelID: String) {
        if let flight { settle(flight) }
        discard(held)
        held = nil
        set(.refused(channelID: channelID, refusal: .unreachable, backTo: nil))
    }

    /// Shows a session once it is ready, and reads it again while it is not.
    func follow(_ mine: Held) {
        let session = mine.session
        if session.isEnded {
            if mine === opening { openingOver(mine) } else { ended(mine, reason: session.endReason ?? "expired") }
            return
        }
        guard session.state == "starting" else {
            if mine === opening {
                // The server ended the session this one replaced.
                held?.heartbeat?.cancel()
                held = mine
                opening = nil
            }
            mine.retryAfter = nil
            loads += 1
            return set(.playing(channelID: mine.channelID, session: session, load: loads))
        }
        if case .playing = state, mine === opening {
            // A quiet change of output: the old picture goes on until this is ready.
        } else {
            set(.starting(channelID: mine.channelID))
        }
        guard service.now().timeIntervalSince(mine.since) < Self.startGivesUp else {
            if mine === opening { opening = nil } else { held = nil }
            discard(mine)
            return refuse(
                mine.channelID, .unavailable(retryAt: service.now().addingTimeInterval(unavailableWait)),
                tookHEVC: mine.tookHEVC)
        }
        if !mine.pollsOnly, service.canWait() {
            readAgain(mine, wait: true)
        } else {
            later(.poll, after: Self.startPoll) { $0.readAgain(mine) }
        }
    }

    func readAgain(_ mine: Held, wait: Bool = false) {
        clear(.poll)
        timers[.poll] = Task { [weak self, service] in
            let started = service.now()
            let next = try? await service.read(mine.session.id, wait)
            guard let self, !Task.isCancelled, mine === self.opening || mine === self.held else { return }
            if wait, next == nil {
                // Older nodes reject the query. A failed hold also gets a plain
                // read immediately, then ordinary polling for this session.
                mine.pollsOnly = true
                return self.readAgain(mine)
            }
            if let next {
                mine.session = next
                // A proxy that ignores the query must not cause a tight loop.
                if wait, next.state == "starting", service.now().timeIntervalSince(started) < Self.startPoll {
                    mine.pollsOnly = true
                }
            }
            self.follow(mine)
        }
    }
}
