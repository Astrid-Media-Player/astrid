//
//  WebSessionController+Downloads.swift
//  Astrid
//
//  `downloads.capability`: reads `getDownloadCapability` for the acting
//  profile and answers the Downloads page's state. Downloads are a server
//  feature that may be off, disallowed for the account, or absent on an older
//  server; each of those reads as a friendly "unavailable" state rather than
//  an error, because the sidebar always offers the page.
//

import Foundation

extension WebSessionController {

    /// `downloads.capability`: whether the acting profile may download, and
    /// what the server offers for it.
    func handleDownloadsCapability(_ payload: [String: WebJSON]?) async throws -> WebDownloadsCapabilityState {
        _ = try Self.requireObject(payload, allowed: [])
        guard let home = homeModel, let scope = await home.scope() else {
            throw WebBridgeError(.internalError, "not on the home screen")
        }
        let reader = downloadsCapabilityReader ?? HomeClient()
        do {
            let capability = try await reader.downloadCapability(scope)
            return WebDownloadsCapabilityState(capability: capability)
        } catch let error as SiloAPIError where Self.isUnsupportedCapability(error) {
            // An older server does not serve the downloads capability: the
            // feature is unavailable, not broken.
            return .unavailable(failure: nil, reason: "unsupported")
        } catch {
            return .unavailable(failure: WebLoadFailure(LoadFailure.describe(error)), reason: "error")
        }
    }

    /// `404 not_found` or `501 capability_unsupported` on the capability
    /// document itself: this server does not know the downloads API.
    static func isUnsupportedCapability(_ error: SiloAPIError) -> Bool {
        guard case .problem(let problem) = error else { return false }
        return problem.status == 404 || problem.status == 501
    }
}
