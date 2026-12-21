//
//  SiloClientTransportTests.swift
//  AstridTests
//
//  Transport-level checks of how failures are read. These build the errors
//  rather than making connections: the app's own sandbox denies outbound
//  connections when hosted by its test bundle, so a live socket here would
//  prove nothing about the app. The live TLS behaviour is covered by the app
//  running normally, not by the hosted tests.
//

import Foundation
import Testing

@testable import Astrid

struct SiloClientTransportTests {
    @Test
    func aRefusedConnectionKeepsItsCode() {
        #expect(siloAPIError(for: URLError(.cannotConnectToHost)) == .network(URLError(.cannotConnectToHost)))
    }

    @Test
    func anUntrustedCertificateKeepsItsCode() {
        let certificateFailure: URLError = URLError(.serverCertificateUntrusted)
        #expect(siloAPIError(for: certificateFailure) == .network(certificateFailure))
    }

    @Test
    func aTimeoutKeepsItsCode() {
        #expect(siloAPIError(for: URLError(.timedOut)) == .network(URLError(.timedOut)))
    }

    /// URLSession can hand over an `Error` that carries its code in the
    /// bridging `NSError` but reads as a generic `.unknown` through `as? URLError`.
    @Test
    func anErrorBridgedAsNSErrorKeepsItsURLSessionCode() {
        let bridged = NSError(domain: NSURLErrorDomain, code: URLError.cannotConnectToHost.rawValue)
        #expect(siloAPIError(for: bridged) == .network(URLError(.cannotConnectToHost)))
    }

    @Test
    func anUnderlyingURLSessionErrorKeepsItsCode() {
        let wrapped = NSError(
            domain: "AstridTests",
            code: 1,
            userInfo: [NSUnderlyingErrorKey: NSError(domain: NSURLErrorDomain, code: URLError.secureConnectionFailed.rawValue)]
        )
        #expect(siloAPIError(for: wrapped) == .network(URLError(.secureConnectionFailed)))
    }

    @Test
    func aNonNetworkErrorIsReportedAsUnknown() {
        #expect(siloAPIError(for: CocoaError(.fileNoSuchFile)) == .network(URLError(.unknown)))
    }

    @Test
    func anAPIFailurePassesThroughUnchanged() {
        let failure = SiloAPIError.malformedProblem(statusCode: 503)
        #expect(siloAPIError(for: failure) == failure)
    }
}
