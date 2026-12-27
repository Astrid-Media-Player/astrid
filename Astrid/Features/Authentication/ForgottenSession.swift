//
//  ForgottenSession.swift
//  Astrid
//

import Foundation

/// Ends a forgotten server's session at the server, after this Mac has already
/// deleted its copy.
///
/// Forgetting must work for a server that is gone for good, so this never
/// delays or fails it: an unreachable server keeps the session until it expires.
struct ForgottenSession {
    let credentials: StoredCredentials
    let baseURL: URL
    /// The deployment the tokens belong to, when it was known.
    let serverID: String?

    func end(
        client: any Authenticating,
        deploymentIdentity: (URL) async throws -> String
    ) async {
        do {
            // A different server at this address must not receive the tokens.
            if let serverID {
                guard try await deploymentIdentity(baseURL) == serverID else { return }
            }
            do {
                try await client.logout(accessToken: credentials.accessToken, baseURL: baseURL)
            } catch SiloAPIError.problem(let problem) where problem.status == 401 {
                // The access token is short-lived and has usually expired.
                let renewed = try await client.refreshSession(
                    refreshToken: credentials.refreshToken, baseURL: baseURL)
                try await client.logout(accessToken: renewed.accessToken, baseURL: baseURL)
            }
        } catch {
            SignInLog.signOutStepFailed("forgotten session", error: error)
        }
    }
}
