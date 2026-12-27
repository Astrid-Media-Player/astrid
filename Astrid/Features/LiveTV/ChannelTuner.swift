//
//  ChannelTuner.swift
//  Astrid
//
//  Keeps one channel tuned (`docs/tv-api.md`, "Tune" and "Playing a tuned
//  channel"). It knows what is on, not how it plays.
//
//  One programme follows another through one path: the end of a slot and the end
//  of a file both lead to the same tune. At most one tune is in flight, an
//  answer counts only for the channel it was asked of, and a file's end counts
//  only for the play it came from (`playKey`).
//

import Foundation

@MainActor
final class ChannelTuner {
    nonisolated struct OnAir: Equatable, Sendable {
        let fileID: Int
        let mediaItemID: String
        let startPositionSeconds: Double
        let slotEndsAt: Date
        let program: TVProgram
        /// This Mac's clock when the answer arrived. `slotEndsAt` is on it too.
        let receivedAt: Date

        /// Seconds into the file where the channel is now.
        func livePosition(at now: Date) -> Double {
            startPositionSeconds + max(0, now.timeIntervalSince(receivedAt))
        }
    }

    private struct Play {
        let programID: String
        let fileID: Int
        let playKey: Int
        /// The file ran out before its slot did.
        var ended = false
    }

    enum State: Equatable {
        case tuning
        /// `playKey` changes exactly when the player must start a new play.
        case onAir(OnAir, playKey: Int)
        case unavailable(betweenPrograms: Bool)
        /// The channel plays through a live session.
        case live(TVProgram?)
        case notFound
        case failed
    }

    /// The tune after a slot waits this long, so the server's clock has crossed it too.
    static let slotEndSlack: TimeInterval = 0.4
    static let minimumRetune: TimeInterval = 1
    static let liveReask: TimeInterval = 5 * 60
    static let errorRetries: [TimeInterval] = [2, 5, 15, 30, 60]
    /// A due time is checked against the wall clock this often: a timer does
    /// not count the time the Mac sleeps.
    static let timerTick: TimeInterval = 30
    static let eventSettle: TimeInterval = 1.5
    /// A file that ends this close to its slot holds its last frame instead. A
    /// version of the programme can be this much shorter and still fill the slot.
    static let betweenGrace: TimeInterval = Broadcast.lengthTolerance + slotEndSlack

    let channelID: String
    private(set) var state: State = .tuning
    var onState: ((State) -> Void)?
    var onFailure: ((any Error) -> Void)?

    private let tune: @MainActor (String) async throws -> TVTune
    private let now: @MainActor () -> Date
    private let sleep: @Sendable (Duration) async throws -> Void
    private var asking: Task<Void, Never>?
    private var askAgain = false
    private var timer: Task<Void, Never>?
    private var eventTimer: Task<Void, Never>?
    private var dueAt: Date?
    private var errorCount = 0
    private var playCount = 0
    private var isStopped = false
    private var current: Play?

    init(
        channelID: String,
        tune: @escaping @MainActor (String) async throws -> TVTune,
        now: @escaping @MainActor () -> Date = { .now },
        sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
    ) {
        self.channelID = channelID
        self.tune = tune
        self.now = now
        self.sleep = sleep
    }

    func start() { ask() }

    func stop() {
        isStopped = true
        asking?.cancel()
        timer?.cancel()
        eventTimer?.cancel()
        onState = nil
        onFailure = nil
    }

    /// Asks now: the Mac woke, the connection came back, or a play failed.
    func recheck() {
        guard state != .notFound else { return }
        if asking != nil { askAgain = true } else { ask() }
    }

    /// The viewer's own try, from any state.
    func retry() {
        current = nil
        errorCount = 0
        set(.tuning)
        if asking != nil { askAgain = true } else { ask() }
    }

    /// The schedule may have changed. Events close together share one tune. A
    /// rebuild keeps the slot on air, so a playing programme is only asked about
    /// when the lineup changed and may have taken the channel away.
    func scheduleMayHaveChanged(lineupChanged: Bool) {
        if state == .notFound, !lineupChanged { return }
        if case .onAir = state, current?.ended == false, !lineupChanged { return }
        guard eventTimer == nil else { return }
        if let dueAt, dueAt.timeIntervalSince(now()) <= Self.eventSettle { return }
        eventTimer = Task { [weak self, sleep] in
            try? await sleep(.seconds(Self.eventSettle))
            guard let self, !Task.isCancelled, !self.isStopped else { return }
            self.eventTimer = nil
            if self.asking != nil { self.askAgain = true } else { self.ask() }
        }
    }

    /// The player reached the end of the file of the play named `playKey`.
    func programEnded(playKey: Int) {
        guard case .onAir(let onAir, _) = state, let play = current,
              play.playKey == playKey, !play.ended else { return }
        current?.ended = true
        guard asking == nil else { return }
        let slotEnd = onAir.slotEndsAt.addingTimeInterval(Self.slotEndSlack)
        let left = slotEnd.timeIntervalSince(now())
        if left <= 0 { return ask() }
        if left <= Self.betweenGrace { return }
        set(.unavailable(betweenPrograms: true))
        schedule(at: slotEnd)
    }

    // MARK: - Asking

    private func set(_ next: State) {
        guard !isStopped else { return }
        state = next
        onState?(next)
    }

    private func ask() {
        guard asking == nil, !isStopped else { return }
        timer?.cancel()
        timer = nil
        dueAt = nil
        asking = Task { [weak self, channelID, tune] in
            let result: Result<TVTune, any Error>
            do { result = .success(try await tune(channelID)) } catch { result = .failure(error) }
            guard let self, !self.isStopped else { return }
            self.asking = nil
            switch result {
            case .success(let answer): self.apply(answer)
            case .failure(let error): self.apply(error)
            }
            if self.askAgain {
                self.askAgain = false
                self.ask()
            }
        }
    }

    private func schedule(at due: Date) {
        timer?.cancel()
        dueAt = due
        timer = Task { [weak self, sleep] in
            while !Task.isCancelled {
                guard let self, !self.isStopped else { return }
                let left = due.timeIntervalSince(self.now())
                if left <= 0 {
                    self.timer = nil
                    return self.ask()
                }
                do { try await sleep(.seconds(min(left, Self.timerTick))) } catch { return }
            }
        }
    }

    private func apply(_ error: any Error) {
        if case SiloAPIError.problem(let problem) = error, problem.status == 404 {
            current = nil
            return set(.notFound)
        }
        onFailure?(error)
        let delay = Self.errorRetries[min(errorCount, Self.errorRetries.count - 1)]
        errorCount += 1
        // A failed re-tune leaves a picture that still plays alone.
        let playing = switch state {
        case .onAir: current?.ended == false
        case .live: true
        default: false
        }
        if !playing { set(.failed) }
        schedule(at: now().addingTimeInterval(delay))
    }

    private func apply(_ answer: TVTune) {
        errorCount = 0
        let now = now()
        /// Server instants on this Mac's clock.
        let offset = answer.serverTime.date.timeIntervalSince(now)
        if answer.status == "session_required" {
            current = nil
            let left = answer.program.map { $0.endAt.date.timeIntervalSince(answer.serverTime.date) } ?? Self.liveReask
            set(.live(answer.program))
            return schedule(at: now.addingTimeInterval(min(max(left, Self.minimumRetune), Self.liveReask)))
        }
        guard answer.status == "on_air", let program = answer.program, let slotEnd = answer.slotEndAt?.date,
              let itemID = answer.mediaItemID, let fileID = answer.fileID.flatMap(Int.init), fileID > 0 else {
            current = nil
            set(.unavailable(betweenPrograms: false))
            return schedule(at: now.addingTimeInterval(min(300, max(1, answer.retryAfterSeconds ?? 300))))
        }
        let onAir = OnAir(
            fileID: fileID, mediaItemID: itemID, startPositionSeconds: answer.startPositionSeconds ?? 0,
            slotEndsAt: slotEnd.addingTimeInterval(-offset), program: program, receivedAt: now)
        let next = max(
            onAir.slotEndsAt.addingTimeInterval(Self.slotEndSlack), now.addingTimeInterval(Self.minimumRetune))
        let same = current.map { $0.programID == program.id && $0.fileID == fileID } ?? false
        if same, current?.ended == true {
            set(.unavailable(betweenPrograms: true))
            return schedule(at: next)
        }
        if !same {
            playCount += 1
            current = Play(programID: program.id, fileID: fileID, playKey: playCount)
        }
        set(.onAir(onAir, playKey: current?.playKey ?? playCount))
        schedule(at: next)
    }
}
