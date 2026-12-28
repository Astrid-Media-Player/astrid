//
//  SiloProblem.swift
//  Astrid
//

import Foundation

// The value types below are plain data. They opt out of the app's default
// main-actor isolation because the networking layer decodes them off the main
// actor: a request that serves no purpose if the app moves on must not keep
// the UI waiting.

/// A Silo error response: RFC 9457 Problem Details in `application/problem+json`.
///
/// `docs/architecture/api-contract.md` requires `type`, `title`, `status`,
/// `detail` and `instance`. Clients translate the stable `type` identifier, not
/// the text, so both are kept.
nonisolated struct SiloProblem: Codable, Equatable, Sendable {
    /// Stable problem type URI, such as `.../api/v2/problems/validation_failed`.
    let type: String
    let title: String
    let status: Int
    let detail: String
    let instance: String
    /// Field-level reasons, present on a validation failure.
    ///
    /// The server puts the actionable text here and leaves `detail` as "see
    /// errors", so without this a client can only ever say the request was
    /// refused, never what to fix.
    let errors: [ProblemError]

    private enum CodingKeys: String, CodingKey {
        case type, title, status, detail, instance, errors
    }

    /// A problem built in code, as tests do. `errors` defaults to empty because
    /// the contract sends it only on a validation failure.
    init(
        type: String,
        title: String,
        status: Int,
        detail: String,
        instance: String,
        errors: [ProblemError] = []
    ) {
        self.type = type
        self.title = title
        self.status = status
        self.detail = detail
        self.instance = instance
        self.errors = errors
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        type = try container.decode(String.self, forKey: .type)
        title = try container.decode(String.self, forKey: .title)
        status = try container.decode(Int.self, forKey: .status)
        detail = try container.decode(String.self, forKey: .detail)
        instance = try container.decode(String.self, forKey: .instance)
        errors = try container.decodeIfPresent([ProblemError].self, forKey: .errors) ?? []
    }

    /// The reason a person can act on: the field errors when there are any,
    /// otherwise `detail`.
    var explanation: String {
        guard !errors.isEmpty else { return detail }
        return errors.map(\.described).joined(separator: "; ")
    }

    /// The reason worded for a person. Locations and codes stay in
    /// `explanation`, which diagnostics keep.
    var guidance: String {
        if errors.contains(where: { $0.location == "body.current_password" && $0.code == "invalid" }) {
            return L10n.string("Incorrect password. Please try again.")
        }
        let reasons = errors.map(\.detail).filter { !$0.isEmpty }
        return reasons.isEmpty ? explanation : reasons.joined(separator: " ")
    }

    /// The machine-readable identifier in the last segment of `type`.
    var code: String {
        type.split(separator: "/").last.map(String.init) ?? type
    }

    /// Whether the server speaks v2 Problem Details at all.
    ///
    /// An error page from a reverse proxy or another product is not a Silo
    /// problem even when its status code matches.
    var isSiloContractProblem: Bool {
        type.hasPrefix("https://siloserver.org/docs/api/v2/problems/")
    }
}

/// One field-level reason inside a validation problem.
nonisolated struct ProblemError: Codable, Equatable, Sendable {
    /// Where the fault is: `body.*`, `query.*`, `path.*` or `header.*`.
    let location: String
    /// A stable machine-readable code, such as `required`.
    let code: String
    /// A safe human-readable reason. Never the rejected value.
    let detail: String

    /// The reason as one line, naming where it is.
    var described: String {
        detail.isEmpty ? "\(location): \(code)" : "\(location): \(detail) (\(code))"
    }
}

/// A Problem Details document that does not carry the required members. Only
/// the status is reliable, so only the status is used.
nonisolated struct MalformedSiloProblem: Error, Equatable, Sendable {
    let statusCode: Int
}
