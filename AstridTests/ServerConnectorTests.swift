//
//  ServerConnectorTests.swift
//  AstridTests
//

import Foundation
import Testing

@testable import Astrid

struct ServerConnectorTests {
    @Test(arguments: [
        "127.0.0.1", "10.0.0.5", "192.168.1.1", "172.16.0.1", "100.64.0.5", "silo.local",
        "silo.lan", "silo.home.arpa", "silo.internal", "silo.localdomain", "mediaserver", "[::1]", "[fd00::1]"
    ])
    func siloLANListenerCanFallBackWithoutTrustingItsCertificate(_ host: String) async throws {
        let candidates = try ServerAddressFormatter.candidateURLs(for: .init(address: host, port: "8090"))
        let secure = try #require(candidates.first)
        let probe = StubSiloProbe(failingURLs: [secure.absoluteString], failureCode: .serverCertificateUntrusted)
        let outcome = await ServerConnector(probe: probe).attempt(candidates: candidates)
        #expect(outcome.verified?.address.url.scheme == "http")
        #expect(outcome.failures.map(\.address) == [secure])
    }

    @Test
    func certificateRejectionDoesNotDowngradeToHTTP() async throws {
        let candidates = try ServerAddressFormatter.candidateURLs(for: .init(address: "silo.test"))
        let probe = StubSiloProbe(failingURLs: ["https://silo.test"], failureCode: .serverCertificateUntrusted)
        let outcome = await ServerConnector(probe: probe).attempt(candidates: candidates)
        #expect(outcome.verified == nil)
        #expect(probe.requestedURLs.map(\.absoluteString) == ["https://silo.test"])
    }

    @Test
    func verifiedServerCarriesAddressSetupStateAndIdentity() async throws {
        let probe = StubSiloProbe(
            support: .supported,
            needsSetup: false,
            identity: "3f2a9d5e-6b1c-4c7e-9a0d-2f4b8c1e7a35"
        )
        let address = try #require(URL(string: "https://silo.test/silo"))
        let verified = try await ServerConnector(probe: probe).verify(address: address)
        let requested = await probe.requestedURLs

        #expect(verified.serverID == "3f2a9d5e-6b1c-4c7e-9a0d-2f4b8c1e7a35")
        #expect(verified.needsSetup == false)
        #expect(verified.address.url == address)
        #expect(verified.address.displayString == "https://silo.test/silo")
        #expect(requested == [address, address, address])
    }

    /// Identity is discovery data and authorizes nothing. A server that answers
    /// the info and setup operations is usable even when its identity document
    /// is missing, which older builds are.
    @Test
    func aMissingIdentityLeavesTheServerUsable() async throws {
        let probe = StubSiloProbe(failingKeys: ["server_id"])
        let address = try #require(URL(string: "http://10.10.0.2:8090"))
        let verified = try await ServerConnector(probe: probe).verify(address: address)

        #expect(verified.serverID == nil)
        #expect(verified.needsSetup == false)
        #expect(verified.deploymentKey == "address:http://10.10.0.2:8090")
    }

    @Test
    func identityIsReadOnlyAfterTheServerIsKnownToBeV2() async throws {
        let probe = StubSiloProbe(support: .unsupportedAPI(major: 1))
        let address = try #require(URL(string: "https://silo.test"))

        await #expect(throws: ServerConnectionError.unsupportedAPI(major: 1)) {
            try await ServerConnector(probe: probe).verify(address: address)
        }
        // One request only: a v1 server is not worth an identity read.
        #expect(await probe.requestedURLs == [address])
    }

    @Test
    func addressOnAnotherAPIMajorIsReportedAsSuch() async throws {
        let probe = StubSiloProbe(support: .unsupportedAPI(major: 1))
        let address = try #require(URL(string: "https://silo.test"))
        await #expect(throws: ServerConnectionError.unsupportedAPI(major: 1)) {
            try await ServerConnector(probe: probe).verify(address: address)
        }
    }

    @Test
    func firstCandidateThatAnswersWins() async throws {
        let probe = StubSiloProbe(failingURLs: ["https://10.0.0.5"])
        let https = try #require(URL(string: "https://10.0.0.5"))
        let stock = try #require(URL(string: "http://10.0.0.5:8090"))

        let verified = try await ServerConnector(probe: probe).connect(candidates: [https, stock])
        let requested = await probe.requestedURLs

        #expect(verified.address.url == stock)
        #expect(requested == [https, stock, stock, stock])
    }

    @Test
    func everyCandidateFailingReportsTheFirstFailure() async throws {
        let https = try #require(URL(string: "https://10.0.0.5"))
        let stock = try #require(URL(string: "http://10.0.0.5:8090"))
        let probe = StubSiloProbe(failingURLs: [https.absoluteString, stock.absoluteString])

        do {
            _ = try await ServerConnector(probe: probe).connect(candidates: [https, stock])
            Issue.record("Connecting with every candidate failing should throw")
        } catch let ServerConnectionError.allAttemptsFailed(candidates, primary) {
            #expect(candidates == [https.absoluteString, stock.absoluteString])
            guard case .connectionFailed(let url, .network(let error)) = primary else {
                Issue.record("Expected the first candidate's network failure, got \(primary)")
                return
            }
            #expect(url == https)
            #expect(error.code == .cannotConnectToHost)
        }
    }

    @Test
    func aWrongAPIMajorOutranksUnreachableCandidates() async throws {
        let probe = StubSiloProbe(failingURLs: ["https://10.0.0.5"], supportForOthers: .unsupportedAPI(major: 1))
        let https = try #require(URL(string: "https://10.0.0.5"))
        let stock = try #require(URL(string: "http://10.0.0.5:8090"))

        do {
            _ = try await ServerConnector(probe: probe).connect(candidates: [https, stock])
            Issue.record("Connecting to a v1 server should throw")
        } catch let ServerConnectionError.allAttemptsFailed(_, primary) {
            #expect(primary == .unsupportedAPI(major: 1))
        }
    }

    @Test
    func cancelledConnectStopsBeforeTryingCandidates() async throws {
        let probe = StubSiloProbe()
        let address = try #require(URL(string: "https://silo.test"))
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await ServerConnector(probe: probe).connect(candidates: [address])
        }
        let result = await task.result
        let requested = await probe.requestedURLs

        #expect(throws: ServerConnectionError.cancelled) { try result.get() }
        #expect(requested.isEmpty)
    }

    @Test
    func cancellationDuringAProbeIsNotReportedAsAFailedAddress() async throws {
        let probe = await CancellingProbe()
        let address = try #require(URL(string: "https://silo.test"))
        let fallback = try #require(URL(string: "https://fallback.test"))
        let task = Task {
            await ServerConnector(probe: probe).attempt(candidates: [address, fallback])
        }
        let outcome = await task.value
        #expect(outcome.stopped)
        #expect(outcome.failures.isEmpty)
        #expect(outcome.verified == nil)
        #expect(await probe.requestedURLs == [address])
    }

    /// One candidate answer cannot say which address answered. The attempt
    /// keeps every candidate's own failure so the screen can name them.
    @Test
    func aFailedAttemptKeepsEveryAddressThatFailed() async throws {
        let https = try #require(URL(string: "https://10.0.0.5"))
        let stock = try #require(URL(string: "http://10.0.0.5:8090"))
        let probe = StubSiloProbe(failingURLs: [https.absoluteString, stock.absoluteString])

        let outcome = await ServerConnector(probe: probe).attempt(candidates: [https, stock])

        #expect(outcome.verified == nil)
        #expect(outcome.failures.map(\.address) == [https, stock])
        #expect(outcome.refusal != nil)
    }

    @Test
    func aSuccessfulAttemptKeepsTheAddressesTriedBeforeIt() async throws {
        let https = try #require(URL(string: "https://10.0.0.5"))
        let stock = try #require(URL(string: "http://10.0.0.5:8090"))
        let probe = StubSiloProbe(failingURLs: [https.absoluteString])

        let outcome = await ServerConnector(probe: probe).attempt(candidates: [https, stock])

        #expect(outcome.verified?.address.url == stock)
        #expect(outcome.failures.map(\.address) == [https])
    }
}

/// A probe that cancels the running task on its first operation, the way a
/// person dismissing the screen does while a request is on the network.
@MainActor
final class CancellingProbe: SiloProbing {
    private(set) var requestedURLs: [URL] = []

    func checkAPICompatibility(baseURL: URL) async throws -> APISupport {
        requestedURLs.append(baseURL)
        withUnsafeCurrentTask { $0?.cancel() }
        throw SiloAPIError.network(URLError(.cancelled))
    }

    nonisolated func fetchSetupStatus(baseURL: URL) async throws -> Bool {
        true
    }

    nonisolated func fetchServerIdentity(baseURL: URL) async throws -> String {
        ""
    }
}

/// A stand-in for Silo's public operations. It records every URL it was asked
/// for, so tests can assert exactly which candidate addresses were tried.
///
/// Marked `nonisolated` so it stands in for the app's client, which runs off
/// the main actor. `@unchecked Sendable` because its state is guarded by a lock
/// and the stored values are immutable after `init`.
nonisolated final class StubSiloProbe: SiloProbing, @unchecked Sendable {
    private let lock = NSLock()
    private var recordedURLs: [URL] = []
    private let support: APISupport
    private let needsSetup: Bool
    private let identity: String
    private let failureCode: URLError.Code
    private let failingURLs: Set<String>
    private let failingKeys: Set<String>
    private let supportForOthers: APISupport?

    nonisolated var requestedURLs: [URL] {
        lock.withLock { recordedURLs }
    }

    nonisolated init(
        support: APISupport = .supported,
        needsSetup: Bool = false,
        identity: String = "3f2a9d5e-6b1c-4c7e-9a0d-2f4b8c1e7a35",
        failingURLs: Set<String> = [],
        failureCode: URLError.Code = .cannotConnectToHost,
        failingKeys: Set<String> = [],
        supportForOthers: APISupport? = nil
    ) {
        self.support = support
        self.needsSetup = needsSetup
        self.identity = identity
        self.failureCode = failureCode
        self.failingURLs = failingURLs
        self.failingKeys = failingKeys
        self.supportForOthers = supportForOthers
    }

    nonisolated func checkAPICompatibility(baseURL: URL) async throws -> APISupport {
        try record(baseURL, key: "api_major")
        return supportForOthers ?? support
    }

    nonisolated func fetchSetupStatus(baseURL: URL) async throws -> Bool {
        try record(baseURL, key: "needs_setup")
        return needsSetup
    }

    nonisolated func fetchServerIdentity(baseURL: URL) async throws -> String {
        try record(baseURL, key: "server_id")
        return identity
    }

    nonisolated private func record(_ url: URL, key: String) throws {
        lock.withLock { recordedURLs.append(url) }
        if failingURLs.contains(url.absoluteString) {
            throw SiloAPIError.network(URLError(failureCode))
        }
        if failingKeys.contains(key) {
            throw SiloAPIError.undecodableResponse(.serverIdentity)
        }
    }
}
