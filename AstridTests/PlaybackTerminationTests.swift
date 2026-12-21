//  PlaybackTerminationTests.swift
//  AstridTests

import Testing

@testable import Astrid

@MainActor
struct PlaybackTerminationTests {
    @Test func idleQuitNeedsNoReply() {
        let termination = PlaybackTermination()
        #expect(!termination.deferQuit { Issue.record("Unexpected deferred reply") })
    }

    @Test func quitWaitsForAllOutstandingStops() {
        let termination = PlaybackTermination()
        termination.stopStarted()
        termination.stopStarted()
        var replies = 0
        #expect(termination.deferQuit { replies += 1 })
        #expect(termination.deferQuit { Issue.record("Duplicate reply") })
        termination.stopSettled()
        #expect(replies == 0)
        termination.stopSettled()
        #expect(replies == 1)
        #expect(!termination.deferQuit { Issue.record("Already settled") })
    }

    @Test func lateStopCannotReplyAgainAfterDeadline() async {
        let termination = PlaybackTermination()
        termination.stopStarted()
        var replies = 0
        await withCheckedContinuation { continuation in
            let deferred = termination.deferQuit(upTo: .zero) {
                replies += 1
                if replies == 1 { continuation.resume() }
            }
            if !deferred {
                Issue.record("Expected to defer termination")
                continuation.resume()
            }
        }
        termination.stopSettled()
        #expect(replies == 1)
    }
}
