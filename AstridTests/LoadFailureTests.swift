//
//  LoadFailureTests.swift
//  AstridTests
//

import Foundation
import Testing

@testable import Astrid

/// How a failure is described to a person, and whether retrying is offered.
///
/// The report that prompted this: a page failed silently and there was nothing
/// to act on. Each fault now says which one it was, and offers a retry only
/// where retrying could work.
struct LoadFailureTests {
    private func problem(_ status: Int, _ title: String = "Refused") -> SiloProblem {
        SiloProblem(
            type: "https://siloserver.org/docs/api/v2/problems/x",
            title: title, status: status, detail: "", instance: ""
        )
    }

    @Test
    func anUnreachableServerSaysSoAndOffersARetry() {
        let failure = LoadFailure.describe(SiloAPIError.network(URLError(.cannotConnectToHost)))
        #expect(failure.title == "Unable to connect to the server")
        #expect(failure.message.contains("running"))
        #expect(failure.canRetry)
        #expect(failure.systemImage == "wifi.exclamationmark")
    }

    @Test
    func aTimedOutRequestIsUnreachableToo() {
        let failure = LoadFailure.describe(SiloAPIError.network(URLError(.timedOut)))
        #expect(failure.kind == .unreachable)
        #expect(failure.canRetry)
    }

    /// A session the server ended cannot be fixed by pressing Try again.
    @Test
    func anEndedSessionSaysToSignInAndOffersNoRetry() {
        let failure = LoadFailure.describe(SiloAPIError.problem(problem(401)))
        #expect(failure.title == "Your session has ended")
        #expect(failure.message.contains("Sign in again"))
        #expect(!failure.canRetry)
    }

    /// `404` on a profile-scoped read is the contract's "this profile may not
    /// see it", so the wording must not blame the server.
    @Test
    func aProfileThatCannotSeeSomethingIsNotABrokenServer() {
        for status in [403, 404] {
            let failure = LoadFailure.describe(SiloAPIError.problem(problem(status)))
            #expect(failure.kind == .noAccess)
            #expect(failure.message.contains("another profile"))
            #expect(!failure.canRetry)
        }
    }

    @Test
    func aServerErrorKeepsItsOwnWordsAndCanBeRetried() {
        let failure = LoadFailure.describe(SiloAPIError.problem(problem(500, "Internal Server Error")))
        #expect(failure.kind == .refused(title: "Internal Server Error"))
        #expect(failure.message == "Internal Server Error")
        #expect(failure.canRetry)
    }

    @Test
    func anUnreadableAnswerSaysSoAndOffersNoRetry() {
        let failure = LoadFailure.describe(SiloAPIError.malformedProblem(statusCode: 200))
        #expect(failure.kind == .unreadable)
        #expect(!failure.canRetry)
    }

    /// A cancelled request is the screen going away, not a fault to show.
    @Test
    func aCancelledRequestIsNotOfferedAsARetryableFailure() {
        let failure = LoadFailure.describe(SiloAPIError.network(URLError(.cancelled)))
        #expect(!failure.canRetry)
    }

    /// A certificate problem names the fix rather than the generic retry.
    @Test
    func anUntrustedCertificateNamesTheFix() {
        let failure = LoadFailure.describe(
            SiloAPIError.network(URLError(.serverCertificateUntrusted))
        )
        #expect(failure.message.contains("certificate"))
        #expect(failure.message.contains("HTTP") || failure.message.contains("trust"))
    }
}
