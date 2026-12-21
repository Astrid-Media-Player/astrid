//
//  PlaybackAPIClient+Connection.swift
//  Astrid
//

import Foundation

extension PlaybackAPIClient {
    // MARK: - Connection speed

    /// Runs the server's speed test on the advertised probe URL (the media
    /// path), authenticated like the other API calls. Same-origin URLs carry
    /// the credential; a proxy URL reached through a redirect carries its own
    /// short-lived token and must not receive the account credential.
    func probe(
        probeURL: String,
        targetKbps: Int?,
        manual: Bool
    ) async throws -> BandwidthProbeOutcome {
        guard let url = Self.resolveProbeURL(probeURL, baseURL: baseURL) else {
            throw BandwidthProbeError.failed(status: 0)
        }
        var authorization: [String: String] = [:]
        if Self.isSameOrigin(url, as: baseURL) {
            authorization["Authorization"] = "Bearer \(accessToken)"
            if !profileID.isEmpty { authorization["X-Profile-Id"] = profileID }
            if let profileToken { authorization["X-Profile-Token"] = profileToken }
            var identityRequest = URLRequest(url: url)
            SiloClientIdentity.apply(to: &identityRequest)
            identityRequest.allHTTPHeaderFields?.forEach { key, value in
                authorization[key] = value
            }
        }
        let deviceID = Self.isSameOrigin(url, as: baseURL) ? PlaybackDeviceIdentity.id : nil
        return try await BandwidthProbeClient().run(
            probeURL: url,
            targetKbps: targetKbps,
            manual: manual,
            authorization: authorization,
            deviceID: deviceID,
            transport: BandwidthProbeTransport.current())
    }

    /// Resolves the advertised probe URL: absolute on the server, or relative
    /// to the configured base (with its reverse-proxy prefix).
    static func resolveProbeURL(_ raw: String, baseURL: URL) -> URL? {
        guard let components = URLComponents(string: raw) else { return nil }
        if components.scheme != nil { return components.url }
        return URL(string: SiloRequestURL.make(path: raw, baseURL: baseURL).absoluteString)
    }

    static func isSameOrigin(_ lhs: URL, as rhs: URL) -> Bool {
        guard let left = URLComponents(url: lhs, resolvingAgainstBaseURL: false),
              let right = URLComponents(url: rhs, resolvingAgainstBaseURL: false) else { return false }
        return left.scheme?.lowercased() == right.scheme?.lowercased()
            && left.host?.lowercased() == right.host?.lowercased()
            && left.port == right.port
    }
}
