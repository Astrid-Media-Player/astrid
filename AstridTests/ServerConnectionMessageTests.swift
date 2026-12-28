//
//  ServerConnectionMessageTests.swift
//  AstridTests
//

import Foundation
import Testing

@testable import Astrid

struct ServerConnectionMessageTests {
    private let address = URL(string: "https://silo.test")!

    @Test
    func wrongAPIMajorTellsThePersonToUpdateTheServer() {
        let message = ServerConnectionMessage.describe(.unsupportedAPI(major: 1))
        #expect(message.contains("Update Silo on the server"))
        #expect(ServerConnectionMessage.describe(.unsupportedAPI(major: 3)).contains("Update Astrid"))
    }

    @Test
    func aSilo404SuggestsCheckingTheAddressOrPathPrefix() {
        let problem = SiloProblem(
            type: "https://siloserver.org/docs/api/v2/problems/not_found",
            title: "Not found",
            status: 404,
            detail: "",
            instance: ""
        )
        let message = ServerConnectionMessage.describe(.connectionFailed(url: address, failure: .problem(problem)))
        #expect(message.contains("example.com/silo"))
    }

    @Test
    func anUnrelated404IsNotDescribedAsAMissingSiloServerPath() {
        let problem = SiloProblem(type: "about:blank", title: "Not Found", status: 404, detail: "", instance: "")
        let message = ServerConnectionMessage.describe(.connectionFailed(url: address, failure: .problem(problem)))
        #expect(!message.contains("example.com/silo"))
        #expect(message.contains("refused"))
    }

    @Test
    func anHTMLPageIsNotReportedAsASiloServer() {
        let message = ServerConnectionMessage.describe(
            .connectionFailed(url: address, failure: .malformedProblem(statusCode: 404))
        )
        #expect(message.contains("did not answer as a Silo server"))
    }

    @Test
    func temporaryServerFailureIsNotPresentedAsAWrongAddress() {
        let problem = SiloProblem(
            type: "https://siloserver.org/docs/api/v2/problems/dependency_unavailable",
            title: "Service unavailable",
            status: 503,
            detail: "",
            instance: ""
        )
        let message = ServerConnectionMessage.describe(.connectionFailed(url: address, failure: .problem(problem)))
        #expect(message.contains("Try again shortly"))
        #expect(!message.contains("example.com/silo"), "A temporary outage must not send someone editing their address")
    }

    @Test
    func untrustedCertificateIsExplained() {
        let message = ServerConnectionMessage.describe(
            .connectionFailed(url: address, failure: .network(URLError(.serverCertificateUntrusted)))
        )
        #expect(message.contains("certificate"))
    }

    @Test
    func nothingListeningSaysSo() {
        let message = ServerConnectionMessage.describe(
            .connectionFailed(url: address, failure: .network(URLError(.cannotConnectToHost)))
        )
        #expect(message.contains("Nothing answered"))
    }

    @Test
    func timeoutSaysTheServerDidNotAnswer() {
        let message = ServerConnectionMessage.describe(
            .connectionFailed(url: address, failure: .network(URLError(.timedOut)))
        )
        #expect(message.contains("did not answer in time"))
    }

    @Test
    func unknownHostSaysItCouldNotBeFound() {
        let message = ServerConnectionMessage.describe(
            .connectionFailed(url: address, failure: .network(URLError(.cannotFindHost)))
        )
        #expect(message.contains("could not be found"))
    }

    @Test
    func aWrongAPIMajorOutranksOtherAttempts() {
        let message = ServerConnectionMessage.describe(
            .allAttemptsFailed(candidates: ["a", "b"], primary: .unsupportedAPI(major: 1))
        )
        #expect(message.contains("Update Silo on the server"))
    }
}
