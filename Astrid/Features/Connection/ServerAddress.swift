//
//  ServerAddress.swift
//  Astrid
//

import Foundation

/// The transport security a saved server address uses.
nonisolated enum ServerProtocol: String, CaseIterable, Identifiable, Sendable {
    /// Try HTTPS first, then the stock Silo port over plain HTTP.
    case auto
    case https
    case http

    var id: String { rawValue }

    var urlScheme: String? {
        switch self {
        case .auto: nil
        case .https: "https"
        case .http: "http"
        }
    }

    /// Whether traffic to a server using this protocol is unencrypted.
    var isUnencrypted: Bool { self == .http }

    var defaultPort: Int? {
        switch self {
        case .auto: nil
        case .https: 443
        case .http: 80
        }
    }
}

/// A verified Silo server address: a base URL every request is made against.
///
/// The base URL keeps any reverse-proxy path prefix the server is served
/// under, for example `https://example.com/silo`. Its scheme is always `https`
/// or `http`, and the transport is the server's system-trusted certificate.
struct ServerAddress: Hashable, Sendable {
    let url: URL

    /// The base URL as a person recognises it.
    var displayString: String { url.absoluteString.removingTrailingSlashes }

    /// A stable key for this exact address, path prefix included.
    var identityKey: String { url.absoluteString.removingTrailingSlashes.lowercased() }

    init?(_ url: URL) {
        guard let scheme = url.scheme?.lowercased(), scheme == "https" || scheme == "http",
              let host = url.host(), !host.isEmpty,
              url.user == nil, url.password == nil, url.query == nil, url.fragment == nil else { return nil }
        self.url = url
    }

    /// Whether requests to this address are encrypted.
    var isEncrypted: Bool { transportIsEncrypted }

    /// The transport security of this address.
    var transportIsEncrypted: Bool { url.scheme?.lowercased() == "https" }
}

private extension String {
    var removingTrailingSlashes: String {
        var value = self
        while value.hasSuffix("/") { value.removeLast() }
        return value
    }
}

/// What a verified server address turned out to be.
struct VerifiedServer: Hashable, Sendable {
    let address: ServerAddress
    /// True when the server still needs its first administrator account.
    let needsSetup: Bool
    /// Stable deployment identity, from `getServerIdentity`. Self-asserted, so
    /// it groups addresses and authorizes nothing.
    ///
    /// Optional because identity is discovery data, not a requirement for
    /// using a server: the documented operation may be unavailable on a given
    /// build, and a server that answers the info and setup operations is still
    /// the server someone configured. Without it, the address identifies the
    /// record on its own.
    let serverID: String?

    /// The key that groups saved records. Two addresses of one deployment meet
    /// on the identity; a server without one is only ever its own address.
    var deploymentKey: String { serverID ?? "address:\(address.identityKey)" }
}

/// Whether a server supports the native API major Astrid is built against.
nonisolated enum APISupport: Sendable, Equatable {
    case supported
    case unsupportedAPI(major: Int)
}
