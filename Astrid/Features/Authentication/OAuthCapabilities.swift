//
//  OAuthCapabilities.swift
//  Astrid
//

import Foundation

/// `getOAuthHandshakeCapabilities`: which parts of the OAuth handshake this
/// server serves.
///
/// `native` is the one Astrid needs: the handoff that ends on the app redirect
/// and is redeemed with a PKCE verifier. Every other part describes a flow
/// this build does not perform, and is kept only to say so honestly.
nonisolated struct OAuthCapabilities: Equatable, Sendable {
    /// Whether `startNativeOAuthLogin` serves desktop apps.
    let native: Bool
    /// Whether the server supports the platform state, distinct from health.
    let state: State

    enum State: Equatable, Sendable {
        case available
        case disabled
        case notConfigured
        case unsupported
        case other(String)
    }

    /// Whether a native sign-in can be offered at all.
    var supportsNativeSignIn: Bool { native && state == .available }
}

extension OAuthCapabilities: Decodable {
    private enum CodingKeys: String, CodingKey {
        case native, available
        case state
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let enabled = try container.decodeIfPresent(Bool.self, forKey: .available)
        native = try container.decodeIfPresent(Bool.self, forKey: .native) == true && enabled != false
        switch try container.decodeIfPresent(String.self, forKey: .state)?.lowercased() {
        case "available": state = .available
        case "disabled": state = .disabled
        case "not_configured": state = .notConfigured
        case "unsupported": state = .unsupported
        case let other?: state = .other(other)
        case nil: state = .unsupported
        }
    }
}
