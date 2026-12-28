//
//  ServerAddressFormatterTests.swift
//  AstridTests
//

import Foundation
import Testing

@testable import Astrid

struct ServerAddressFormatterTests {
    // MARK: - Candidate addresses

    @Test
    func autoPrefersHTTPSBeforeStockHTTP() throws {
        let urls = try ServerAddressFormatter.candidateURLs(for: .init(address: "192.168.1.20"))
        #expect(urls.map(\.absoluteString) == ["https://192.168.1.20", "http://192.168.1.20:8090"])
    }

    @Test
    func publicHostUsesDefaultHTTPSAndExplicitHTTPSNeverDowngrades() throws {
        let host = "demo.siloserver.org"
        let automatic = try ServerAddressFormatter.candidateURLs(for: .init(address: host))
        #expect(automatic.map(\.absoluteString) == ["https://demo.siloserver.org", "http://demo.siloserver.org:8090"])
        let explicit = try ServerAddressFormatter.candidateURLs(for: .init(address: "https://" + host))
        #expect(explicit.map(\.absoluteString) == ["https://demo.siloserver.org"])
    }

    @Test
    func autoWithFieldPortPrefersHTTPSOnThatPort() throws {
        let input = ServerAddressFormatter.Input(address: "silo.test", port: "8443")
        let urls = try ServerAddressFormatter.candidateURLs(for: input)
        #expect(urls.map(\.absoluteString) == ["https://silo.test:8443", "http://silo.test:8443"])
    }

    @Test
    func explicitHTTPSDefaultsToPort443() throws {
        let input = ServerAddressFormatter.Input(address: "silo.test", transport: .https)
        #expect(try ServerAddressFormatter.candidateURLs(for: input).map(\.absoluteString) == ["https://silo.test"])
    }

    @Test
    func explicitHTTPDefaultsToPort80() throws {
        let input = ServerAddressFormatter.Input(address: "10.0.0.5", transport: .http)
        #expect(try ServerAddressFormatter.candidateURLs(for: input).map(\.absoluteString) == ["http://10.0.0.5"])
    }

    @Test
    func typedSchemeIsHonouredOverTheProtocolChoice() throws {
        let input = ServerAddressFormatter.Input(address: "http://10.0.0.5:8090", transport: .https)
        #expect(try ServerAddressFormatter.candidateURLs(for: input).map(\.absoluteString) == ["http://10.0.0.5:8090"])
    }

    @Test
    func portTypedIntoTheAddressWinsOverThePortField() throws {
        let input = ServerAddressFormatter.Input(address: "10.0.0.5:9000", port: "8090")
        let urls = try ServerAddressFormatter.candidateURLs(for: input)
        #expect(urls.map(\.absoluteString) == ["https://10.0.0.5:9000", "http://10.0.0.5:9000"])
    }

    @Test
    func reverseProxyPathPrefixIsKept() throws {
        let urls = try ServerAddressFormatter.candidateURLs(for: .init(address: "https://example.test/silo/"))
        #expect(urls.map(\.absoluteString) == ["https://example.test/silo"])
    }

    @Test
    func whitespaceTrailingSlashesAndQueryAreIgnored() throws {
        let urls = try ServerAddressFormatter.candidateURLs(for: .init(address: "  silo.test//?x=1 "))
        #expect(urls.map(\.absoluteString) == ["https://silo.test", "http://silo.test:8090"])
    }

    @Test(arguments: ["fd00::1", "[fd00::1]"])
    func IPv6LiteralsAreBracketed(_ address: String) throws {
        let urls = try ServerAddressFormatter.candidateURLs(for: .init(address: address))
        #expect(urls.map(\.absoluteString) == ["https://[fd00::1]", "http://[fd00::1]:8090"])
    }

    @Test(arguments: [
        ("192.168.1.20", "http://192.168.1.20:8090"),
        ("127.0.0.1", "http://127.0.0.1:8090"),
        ("10.0.0.5", "http://10.0.0.5:8090")
    ])
    func IPv4LiteralsAreKeptAsTypedAndNeverResolved(_ address: String, _ expected: String) throws {
        let urls = try ServerAddressFormatter.candidateURLs(for: .init(address: address))
        #expect(urls.last?.absoluteString == expected)
        #expect(!urls.contains(where: { $0.absoluteString.contains("192.16814052") }))
    }

    @Test
    func IPv6LiteralWithAPortKeepsThePort() throws {
        let urls = try ServerAddressFormatter.candidateURLs(for: .init(address: "[fd00::1]:8090"))
        #expect(urls.map(\.absoluteString) == ["https://[fd00::1]:8090", "http://[fd00::1]:8090"])
    }

    @Test(arguments: [
        ("fd00::1/", "https://[fd00::1]"),
        ("[fd00::1]:8090/", "https://[fd00::1]:8090"),
        ("[fd00::1]:8090/silo/", "https://[fd00::1]:8090/silo"),
        ("10.0.0.5:8090/", "https://10.0.0.5:8090"),
        ("\thttps://silo.test:8443/Silo//\n", "https://silo.test:8443/Silo"),
        ("silo.test:8090/a:b", "https://silo.test:8090/a:b")
    ])
    func pastedAddressesKeepTheirPortAndPath(_ address: String, _ expected: String) throws {
        let urls = try ServerAddressFormatter.candidateURLs(for: .init(address: address))
        #expect(urls.first?.absoluteString == expected)
    }

    @Test(arguments: ["silo.test:0", "10.0.0.5:70000"])
    func invalidPortTypedIntoTheAddressIsRejected(_ address: String) {
        #expect(throws: ServerAddressFormatter.ValidationError.invalidAddress) {
            try ServerAddressFormatter.candidateURLs(for: .init(address: address))
        }
    }

    // MARK: - Field validation

    @Test
    func emptyAddressIsRequired() {
        #expect(throws: ServerAddressFormatter.ValidationError.addressRequired) {
            try ServerAddressFormatter.parseAddress("   ")
        }
    }

    @Test(arguments: ["ftp://silo.test", "user:pass@silo.test", "silo example.com"])
    func addressesThatAreNotSiloServersAreRejected(_ address: String) {
        #expect(throws: ServerAddressFormatter.ValidationError.invalidAddress) {
            try ServerAddressFormatter.parseAddress(address)
        }
    }

    @Test(arguments: ["0", "65536", "-1", "80a"])
    func portFieldOutsideRangeIsRejected(_ port: String) throws {
        #expect(throws: ServerAddressFormatter.ValidationError.invalidPort) {
            try ServerAddressFormatter.parsePort(port)
        }
    }

    @Test
    func blankPortFieldMeansTheProtocolDefault() throws {
        let port = try ServerAddressFormatter.parsePort("  ")
        #expect(port == nil)
    }

    // MARK: - Plain HTTP

    @Test
    func onlyTheFallbackIsUnencrypted() throws {
        let urls = try ServerAddressFormatter.candidateURLs(for: .init(address: "192.168.1.20"))
        #expect(urls.map(\.absoluteString) == ["https://192.168.1.20", "http://192.168.1.20:8090"])
        #expect(urls.map(ServerAddressFormatter.isUnencrypted) == [false, true])
    }

    @Test
    func typedPlainHTTPAddressIsTriedAsTyped() throws {
        let urls = try ServerAddressFormatter.candidateURLs(for: .init(address: "http://10.10.0.2:8090"))
        #expect(urls.map(\.absoluteString) == ["http://10.10.0.2:8090"])
        #expect(urls.allSatisfy(ServerAddressFormatter.isUnencrypted))
    }

    @Test(arguments: [
        "https://127.0.0.1", "http://10.0.0.1", "http://172.31.0.1", "http://192.168.1.1",
        "http://169.254.1.1", "http://100.64.0.1", "http://[::1]", "http://[fe80::1]",
        "http://[fd00::1]", "http://[::ffff:127.0.0.1]", "http://localhost", "http://silo",
        "http://silo.local", "http://silo.lan", "http://silo.home.arpa", "http://silo.internal",
        "http://silo.localdomain", "http://silo.local."
    ])
    func localOriginsCanFallBackAfterATrustFailure(_ text: String) throws {
        let url = try #require(URL(string: text))
        #expect(ServerAddressFormatter.isLocalAddress(url))
    }

    @Test(arguments: [
        "https://demo.siloserver.org", "https://8.8.8.8", "https://100.128.0.1",
        "https://172.32.0.1", "https://silo.local.evil.com", "https://[2001:db8::1]"
    ])
    func publicOriginsNeverDowngradeAfterATrustFailure(_ text: String) throws {
        let url = try #require(URL(string: text))
        #expect(!ServerAddressFormatter.isLocalAddress(url))
    }

    @Test
    func httpsOnlyAddressIsEncrypted() throws {
        let urls = try ServerAddressFormatter.candidateURLs(for: .init(address: "silo.test", transport: .https))
        #expect(!urls.contains(where: { ServerAddressFormatter.isUnencrypted($0) }))
    }

    // MARK: - Request composition

    @Test(arguments: [
        ("https://example.test", "https://example.test/api/v2/system/info"),
        ("https://example.test/", "https://example.test/api/v2/system/info"),
        ("https://example.test/silo", "https://example.test/silo/api/v2/system/info"),
        ("http://10.0.0.5:8090", "http://10.0.0.5:8090/api/v2/system/info")
    ])
    func documentedOperationsAreAppendedToTheSavedBaseURL(_ base: String, _ expected: String) throws {
        let baseURL = try #require(URL(string: base))
        #expect(SiloRequestURL.make(entryPoint: .systemInfo, baseURL: baseURL).absoluteString == expected)
    }
}
