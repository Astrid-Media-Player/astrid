//
//  ProfileVerificationRefusal.swift
//  Astrid
//
//  Silo ends a profile's PIN proof when its PIN changes, on any client. The
//  next request that names the profile is refused, whichever feature sent it.
//

import Foundation

extension Notification.Name {
    /// Posted with a `ProfileVerificationRefusal` as its object.
    static let astridProfileVerificationRefused = Notification.Name("astrid.profileVerificationRefused")
}

/// A request refused with `403 profile_verification_required`, and the proof
/// it carried. The proof tells a late answer to an old request from a refusal
/// of the current one.
nonisolated struct ProfileVerificationRefusal: Equatable, Sendable {
    static let problemCode = "profile_verification_required"

    let url: URL
    let profileID: String
    let profileToken: String?

    init(url: URL, profileID: String, profileToken: String?) {
        self.url = url
        self.profileID = profileID
        self.profileToken = profileToken
    }

    init?(request: URLRequest, status: Int, body: Data) {
        guard status == 403, let url = request.url,
              let profileID = request.value(forHTTPHeaderField: "X-Profile-Id"),
              let problem = try? JSONDecoder().decode(SiloProblem.self, from: body),
              problem.isSiloContractProblem, problem.code == Self.problemCode else { return nil }
        self.init(
            url: url, profileID: profileID,
            profileToken: request.value(forHTTPHeaderField: "X-Profile-Token"))
    }

    func isFrom(server: URL) -> Bool {
        url.scheme == server.scheme && url.host() == server.host() && url.port == server.port
    }
}
