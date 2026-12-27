//
//  ChannelTunerTests.swift
//  AstridTests
//
//  What is on a scheduled channel, and when it is asked again.
//

import Foundation
import Testing

@testable import Astrid

/// A clock the test moves. Sleeps end when it passes them.
@MainActor
final class LiveTVTestClock {
    private(set) var now = Date(timeIntervalSince1970: 1_767_377_045)
    private struct Sleeper {
        let due: Date
        let wake: CheckedContinuation<Void, any Error>
        let id: UUID
    }

    private var sleepers: [Sleeper] = []

    nonisolated func sleep(_ duration: Duration) async throws {
        let id = UUID()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                Task { @MainActor in self.add(duration, continuation, id) }
            }
        } onCancel: {
            Task { @MainActor in self.cancel(id) }
        }
        try Task.checkCancellation()
    }

    private func add(_ duration: Duration, _ wake: CheckedContinuation<Void, any Error>, _ id: UUID) {
        sleepers.append(Sleeper(due: now.addingTimeInterval(duration / .seconds(1)), wake: wake, id: id))
    }

    private func cancel(_ id: UUID) {
        guard let index = sleepers.firstIndex(where: { $0.id == id }) else { return }
        sleepers.remove(at: index).wake.resume(throwing: CancellationError())
    }

    /// Lets everything that can run, run.
    func settle() async {
        for _ in 0..<60 { await Task.yield() }
        try? await Task.sleep(for: .milliseconds(2))
        for _ in 0..<60 { await Task.yield() }
    }

    func advance(_ seconds: TimeInterval) async {
        let end = now.addingTimeInterval(seconds)
        await settle()
        while let next = sleepers.map(\.due).min(), next <= end {
            now = max(now, next)
            let due = sleepers.filter { $0.due <= now }
            sleepers.removeAll { $0.due <= now }
            due.forEach { $0.wake.resume() }
            await settle()
        }
        now = end
    }

    /// The Mac slept: time passed and no timer ran.
    func jump(_ seconds: TimeInterval) { now = now.addingTimeInterval(seconds) }
}

@Suite("Channel tuner") @MainActor
struct ChannelTunerTests {
    private final class Channel {
        var answers: [Result<TVTune, any Error>] = []
        private(set) var asked = 0

        func tune() throws -> TVTune {
            asked += 1
            let answer = answers.count > 1 ? answers.removeFirst() : answers[0]
            return try answer.get()
        }
    }

    private let clock = LiveTVTestClock()
    private let channel = Channel()

    private func onAir(_ program: String, file: String = "7", at start: Double = 100, left: TimeInterval = 60) throws -> TVTune {
        var tune = try LiveTVFixture.decode(TVTune.self, "tv_tune_on_air")
        let now = clock.now
        var shown = try #require(tune.program)
        shown = try JSONDecoder().decode(TVProgram.self, from: Data("""
        {"id":"\(program)","channel_id":"\(shown.channelID)","title":"\(program)",
         "start_at":"\(TVInstant.string(now.addingTimeInterval(-start)))","end_at":"\(TVInstant.string(now.addingTimeInterval(left)))"}
        """.utf8))
        tune = TVTune(
            status: "on_air", serverTime: TVInstant(now), lineupRevision: "a", fileID: file, mediaItemID: "movie:1",
            startPositionSeconds: start, slotEndAt: TVInstant(now.addingTimeInterval(left)), program: shown)
        return tune
    }

    private func makeTuner() -> ChannelTuner {
        ChannelTuner(
            channelID: "ch-000", tune: { [channel] _ in try channel.tune() }, now: { [clock] in clock.now },
            sleep: { [clock] in try await clock.sleep($0) })
    }

    private func playKey(_ tuner: ChannelTuner) -> Int? {
        if case .onAir(_, let playKey) = tuner.state { return playKey }
        return nil
    }

    @Test func aProgrammeStartsWhereTheChannelIsAndHandsOverAtItsEnd() async throws {
        channel.answers = [.success(try onAir("one"))]
        let tuner = makeTuner()
        tuner.start()
        await clock.settle()
        guard case .onAir(let first, let key) = tuner.state else { return #expect(Bool(false), "not on air") }
        #expect(first.livePosition(at: clock.now.addingTimeInterval(5)) == 105)
        // Asked again just past the boundary, and not before.
        await clock.advance(59)
        #expect(channel.asked == 1)
        channel.answers = [.success(try onAir("two", file: "8", at: 0, left: 300))]
        await clock.advance(2)
        #expect(channel.asked == 2)
        #expect(playKey(tuner) != key)
        tuner.stop()
    }

    @Test func theSameProgrammeKeepsItsPlay() async throws {
        channel.answers = [.success(try onAir("one"))]
        let tuner = makeTuner()
        tuner.start()
        await clock.settle()
        let key = playKey(tuner)
        tuner.recheck()
        await clock.settle()
        #expect(channel.asked == 2)
        #expect(playKey(tuner) == key)
        tuner.stop()
    }

    @Test func aFileShorterThanItsSlotWaitsForTheNextProgramme() async throws {
        channel.answers = [.success(try onAir("one"))]
        let tuner = makeTuner()
        tuner.start()
        await clock.settle()
        let key = try #require(playKey(tuner))
        tuner.programEnded(playKey: key + 1)
        #expect(playKey(tuner) == key, "the end of another play says nothing about this one")
        tuner.programEnded(playKey: key)
        #expect(tuner.state == .unavailable(betweenPrograms: true))
        channel.answers = [.success(try onAir("two"))]
        await clock.advance(61)
        #expect(try #require(playKey(tuner)) > key)
        tuner.stop()
    }

    @Test func aSlotThatEndedWhileTheMacSleptIsCaughtUpWith() async throws {
        channel.answers = [.success(try onAir("one"))]
        let tuner = makeTuner()
        tuner.start()
        await clock.settle()
        let key = playKey(tuner)
        clock.jump(3_600)
        channel.answers = [.success(try onAir("much later"))]
        tuner.recheck()
        await clock.settle()
        #expect(playKey(tuner) != key)
        tuner.stop()
    }

    @Test func anUnavailableChannelIsAskedAgainWhenTheServerSays() async throws {
        channel.answers = [.success(try LiveTVFixture.decode(TVTune.self, "tv_tune_unavailable"))]
        let tuner = makeTuner()
        tuner.start()
        await clock.settle()
        #expect(tuner.state == .unavailable(betweenPrograms: false))
        await clock.advance(299)
        #expect(channel.asked == 1)
        await clock.advance(2)
        #expect(channel.asked == 2)
        tuner.stop()
    }

    @Test func aFailedRetuneLeavesThePictureAlone() async throws {
        channel.answers = [.success(try onAir("one"))]
        let tuner = makeTuner()
        tuner.start()
        await clock.settle()
        let key = playKey(tuner)
        channel.answers = [.failure(SiloAPIError.network(URLError(.timedOut)))]
        tuner.recheck()
        await clock.settle()
        #expect(playKey(tuner) == key)
        tuner.stop()
    }

    @Test func aChannelOutsideTheLineupIsNotAskedAboutAgain() async throws {
        let problem = SiloProblem(type: "not_found", title: "", status: 404, detail: "", instance: "")
        channel.answers = [.failure(SiloAPIError.problem(problem))]
        let tuner = makeTuner()
        tuner.start()
        await clock.advance(600)
        #expect(tuner.state == .notFound)
        #expect(channel.asked == 1)
        // A lineup change can bring it back.
        channel.answers = [.success(try onAir("one"))]
        tuner.scheduleMayHaveChanged(lineupChanged: true)
        await clock.advance(2)
        #expect(playKey(tuner) != nil)
        tuner.stop()
    }

    @Test func scheduleEventsCloseTogetherShareOneTune() async throws {
        channel.answers = [.success(try onAir("one", left: 3_000))]
        let tuner = makeTuner()
        tuner.start()
        await clock.settle()
        // A rebuild keeps the slot on air, so there is nothing to ask.
        tuner.scheduleMayHaveChanged(lineupChanged: false)
        await clock.advance(5)
        #expect(channel.asked == 1)
        for _ in 0..<4 { tuner.scheduleMayHaveChanged(lineupChanged: true) }
        await clock.advance(5)
        #expect(channel.asked == 2)
        tuner.stop()
    }
}
