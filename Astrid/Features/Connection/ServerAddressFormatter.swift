//
//  ServerAddressFormatter.swift
//  Astrid
//

import Foundation
import Network

/// Turns what a person types into the addresses worth trying against a Silo server.
///
/// Silo's own defaults decide the fallbacks: the stock compose file publishes
/// the native API on port `8090` over plain HTTP (`${PORT:-8090}:8080`), and a
/// server may sit behind a reverse proxy at a path prefix. Nothing here talks
/// to the network.
nonisolated struct ServerAddressFormatter {
    /// Port the stock silo-server compose file publishes. 8096 is the
    /// Jellyfin-compatible listener, not the native API.
    static let stockSiloPort = 8090

    /// The typed fields of the connection form, before validation.
    struct Input: Equatable, Sendable {
        /// The address field: an IP address, a host name, or a full URL.
        var address: String
        var transport: ServerProtocol
        /// The port field. Blank means the protocol's default.
        var port: String

        init(address: String = "", transport: ServerProtocol = .auto, port: String = "") {
            self.address = address
            self.transport = transport
            self.port = port
        }
    }

    enum ValidationError: Error, Equatable, Sendable {
        case addressRequired
        case invalidAddress
        case invalidPort
    }

    /// The validated parts of an address, before the protocol is chosen.
    struct ParsedAddress: Equatable, Sendable {
        /// An explicit scheme typed into the address, e.g. `http://10.0.0.5`.
        var scheme: String?
        var host: String
        var port: Int?
        /// Path prefix the server is served under, without a trailing slash.
        var pathPrefix: String
    }

    /// Parses the address field on its own. A scheme typed into the address
    /// overrides the protocol choice, as it does in the official Silo app.
    static func parseAddress(_ raw: String) throws -> ParsedAddress {
        var value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { throw ValidationError.addressRequired }
        if value.hasPrefix("//") {
            value.removeFirst(2)
        }
        let hasScheme = value.contains("://")
        // Query and fragment are never part of a server address.
        if let boundary = value.firstIndex(where: { $0 == "?" || $0 == "#" }) {
            value = String(value[value.startIndex..<boundary])
        }
        let literal = try addressLiteral(in: value, hasScheme: hasScheme)
        guard let components = URLComponents(string: hasScheme ? literal.text : "https://\(literal.text)"),
              let host = components.host?.trimmingCharacters(in: .whitespacesAndNewlines),
              !host.isEmpty, components.user == nil, components.password == nil else {
            throw ValidationError.invalidAddress
        }
        if hasScheme {
            let scheme = components.scheme?.lowercased()
            guard scheme == "https" || scheme == "http" else { throw ValidationError.invalidAddress }
        }
        let typedPort = try (literal.port ?? validParsedPort(components.port, in: literal.text, hasScheme: hasScheme))
        return ParsedAddress(
            scheme: hasScheme ? components.scheme?.lowercased() : nil,
            host: host,
            port: typedPort,
            pathPrefix: normalizedPath(components.percentEncodedPath)
        )
    }

    /// The typed address with any bracketed IPv6 port taken apart, since a
    /// literal must stay bracketed in a URL and a bare one must be bracketed
    /// before a port can be read after it.
    private static func addressLiteral(
        in typed: String,
        hasScheme: Bool
    ) throws -> (text: String, port: Int?) {
        guard !hasScheme else { return (text: typed, port: nil) }
        let pathStart = typed.firstIndex(of: "/") ?? typed.endIndex
        let path = typed[pathStart...]
        let value = String(typed[..<pathStart])
        if value.hasPrefix("["), let closing = value.firstIndex(of: "]") {
            let portPart = value[value.index(after: closing)...]
            guard portPart.hasPrefix(":") else { return (text: value + path, port: nil) }
            guard let port = Int(portPart.dropFirst()), (1...65535).contains(port) else {
                throw ValidationError.invalidAddress
            }
            return (text: String(value[...closing]) + path, port: port)
        }
        guard value.filter({ $0 == ":" }).count > 1 else { return (text: value + path, port: nil) }
        // A bare IPv6 literal (several colons) is bracketed so a port could follow it.
        guard value.allSatisfy({ $0.isHexDigit || $0 == ":" || $0 == "." }) else {
            throw ValidationError.invalidAddress
        }
        return (text: "[\(value)]\(path)", port: nil)
    }

    /// A port written into the address, when `URLComponents` accepted it.
    private static func validParsedPort(_ port: Int?, in value: String, hasScheme: Bool) throws -> Int? {
        guard hasValidPort(value, hasScheme: hasScheme, parsedPort: port) else {
            throw ValidationError.invalidAddress
        }
        return port
    }

    /// A port written into the address must be a real one. `URLComponents` is
    /// lenient (an IPv6 literal reads as a huge "port", and `:70000` still
    /// parses), so the value is checked here against the authority the person
    /// actually typed.
    private static func hasValidPort(_ value: String, hasScheme: Bool, parsedPort: Int?) -> Bool {
        let authorityStart = hasScheme ? (value.range(of: "://").map(\.upperBound) ?? value.startIndex) : value.startIndex
        let authority = String(value[authorityStart...]).split(separator: "/", maxSplits: 1).first.map(String.init) ?? ""
        let hostPort = authority.contains("@") ? String(authority.split(separator: "@").last ?? "") : authority
        let explicitPort: Substring?
        if hostPort.hasPrefix("[") {
            // An IPv6 literal is bracketed; a port follows the closing bracket.
            guard let closing = hostPort.firstIndex(of: "]") else { return false }
            let rest = hostPort[hostPort.index(after: closing)...]
            explicitPort = rest.hasPrefix(":") ? rest.dropFirst() : nil
        } else if let colon = hostPort.lastIndex(of: ":") {
            explicitPort = hostPort[hostPort.index(after: colon)...]
        } else {
            explicitPort = nil
        }
        guard let explicitPort else { return true }
        guard let port = Int(explicitPort), (1...65535).contains(port) else { return false }
        return parsedPort == nil || parsedPort == port
    }

    /// Parses the port field. Blank means the protocol default.
    static func parsePort(_ raw: String) throws -> Int? {
        let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return nil }
        guard value.unicodeScalars.allSatisfy({ CharacterSet.decimalDigits.contains($0) }), let port = Int(value),
              (1...65535).contains(port) else {
            throw ValidationError.invalidPort
        }
        return port
    }

    /// Auto prefers HTTPS and falls back to the stock HTTP listener.
    /// A typed port applies to both probes. An explicit scheme is never changed.
    static func candidateURLs(for input: Input) throws -> [URL] {
        let parsed = try parseAddress(input.address)
        let fieldPort = try parsePort(input.port)
        let host = hostForRequest(parsed.host)
        var seen = Set<String>()
        return candidateAttempts(parsed: parsed, fieldPort: fieldPort, transport: input.transport)
            .compactMap { attempt in
                guard let url = makeURL(
                    scheme: attempt.scheme, host: host, port: attempt.port, path: parsed.pathPrefix
                ), seen.insert(url.absoluteString).inserted else { return nil }
                return url
            }
    }

    /// The scheme and port pairs worth trying, before duplicates are dropped.
    ///
    /// Exposed for the preview line, which shows exactly what a connection
    /// attempt will do so a failure report can be matched to an attempt.
    static func candidateAttempts(
        parsed: ParsedAddress,
        fieldPort: Int?,
        transport: ServerProtocol
    ) -> [(scheme: String, port: Int?)] {
        let typedPort = parsed.port
        let effectiveScheme = parsed.scheme ?? transport.urlScheme
        if let effectiveScheme {
            return [(effectiveScheme, typedPort ?? fieldPort ?? defaultPort(for: effectiveScheme))]
        }
        let port = typedPort ?? fieldPort
        return [("https", port ?? 443), ("http", port ?? stockSiloPort)]
    }

    /// Silo serves self-signed LAN TLS and HTTP on the same listener. Only
    /// local literals and local names can fall back after a trust failure,
    /// matching Silo's own local-origin rule.
    static func isLocalAddress(_ url: URL) -> Bool {
        guard let rawHost = url.host()?.lowercased() else { return false }
        let host = rawHost.trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        let name = host.hasSuffix(".") ? String(host.dropLast()) : host
        if let address = IPv4Address(host) {
            return isLocalIPv4(address.rawValue)
        }
        if let address = IPv6Address(host) {
            return isLocalIPv6(address)
        }
        return isLocalName(name)
    }

    private static func isLocalIPv4(_ bytes: Data) -> Bool {
        guard bytes.count >= 2 else { return false }
        switch (bytes[0], bytes[1]) {
        case (127, _), (10, _), (172, 16...31), (192, 168), (169, 254): return true
        case (100, 64...127): return true
        default: return false
        }
    }

    private static func isLocalIPv6(_ address: IPv6Address) -> Bool {
        if address == .loopback || address.isLinkLocal || address.rawValue[0] & 0xFE == 0xFC {
            return true
        }
        let bytes = address.rawValue
        guard bytes.count == 16, bytes.prefix(10).allSatisfy({ $0 == 0 }),
              bytes[10] == 0xFF, bytes[11] == 0xFF else { return false }
        return isLocalIPv4(Data(bytes[12..<16]))
    }

    private static func isLocalName(_ name: String) -> Bool {
        if name == "localhost" || !name.contains(".") { return true }
        return [".local", ".lan", ".localdomain", ".home.arpa", ".internal"].contains { name.hasSuffix($0) }
    }

    /// Whether connecting over plain HTTP should be called out before it happens.
    ///
    /// A Silo server is normally self-hosted and reached over a local network,
    /// where the stock setup is plain HTTP on port `8090`. Astrid allows that
    /// and calls it out plainly so nobody sends a password over the open
    /// internet without knowing. Silo's own client rules cover moving a signed-in
    /// client onto a local address over pinned TLS (server-identity.md, "Local
    /// network TLS"); that hardening belongs to the local-route work, not to the
    /// setup screen.
    nonisolated static func isUnencrypted(_ url: URL) -> Bool {
        url.scheme?.lowercased() == "http"
    }

    nonisolated static func defaultPort(for scheme: String) -> Int? {
        switch scheme {
        case "https": 443
        case "http": 80
        default: nil
        }
    }

    /// Rebuilds the address as an IPv4 literal when it is one in disguise.
    ///
    /// `URLComponents` parses `192.168.1.20` as the number `192.16814052` and
    /// writes it back that way, and leaves `127.1` (meaning loopback) to a DNS
    /// resolver. Both would make the address shown, saved and requested differ
    /// from what the person typed, and would send a private IP to a resolver.
    static func hostForRequest(_ host: String) -> String {
        let octets = host.split(separator: ".", omittingEmptySubsequences: false)
        guard octets.count == 4 else { return host }
        var parts: [String] = []
        for octet in octets {
            guard !octet.isEmpty, octet.count <= 3, let value = Int(octet), (0...255).contains(value) else { return host }
            parts.append(String(value))
        }
        return parts.joined(separator: ".")
    }

    private static func normalizedPath(_ path: String) -> String {
        guard !path.isEmpty, path != "/" else { return "" }
        var value = path
        while value.hasSuffix("/") { value.removeLast() }
        return value
    }

    private static func makeURL(scheme: String, host: String, port: Int?, path: String) -> URL? {
        var components = URLComponents()
        components.scheme = scheme
        components.host = host
        if let port, port != defaultPort(for: scheme) {
            components.port = port
        }
        components.percentEncodedPath = path
        return components.url
    }
}
