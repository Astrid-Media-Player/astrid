//
//  HomeDismissal.swift
//  Astrid
//
//  The outcome of removing a card from Continue Watching or Next Up, and the
//  message a person sees when Silo refuses it.
//

import Foundation

/// Which Silo home surface a card's dismissal goes to, and the documented
/// `HomeDismissal` body for it — chosen from the card itself, as the contract
/// keys the two surfaces differently.
///
/// The combined Continue Watching row (the default `next_up_mode: combined`)
/// holds both kinds of card:
/// - an in-progress card carries `progress_updated_at`, and is dismissed on
///   `continue_watching` with that exact stamp (it holds until the item is
///   played again);
/// - a Next Up episode has no progress row at all — no `progress_updated_at` —
///   so it is dismissed on `next_up`, keyed by its parent `series_id`.
///
/// Sending `continue_watching` without a `progress_updated_at` is a `422
/// validation_failed` from Silo, so the surface must be picked from the card,
/// not assumed from the row the card was shown in. This mirrors the official
/// Silo Apple client's `HomeDismissal`.
nonisolated enum HomeDismissalPlan: Equatable, Sendable {
    case continueWatching(progressUpdatedAt: String)
    case nextUp(seriesID: String)
    /// Neither surface can represent the card (no progress stamp, no series).
    case unsupported

    init(card: CatalogCard) {
        if let progress = card.progressUpdatedAt, !progress.isEmpty {
            self = .continueWatching(progressUpdatedAt: progress)
        } else if let seriesID = card.seriesID, !seriesID.isEmpty {
            self = .nextUp(seriesID: seriesID)
        } else {
            self = .unsupported
        }
    }

    /// The `surface` path parameter (`continue_watching` or `next_up`).
    var surface: String {
        switch self {
        case .continueWatching: "continue_watching"
        case .nextUp: "next_up"
        case .unsupported: ""
        }
    }

    /// The documented `HomeDismissal` body: exactly one of its members, never
    /// `null` and never both.
    var body: HomeDismissal {
        switch self {
        case .continueWatching(let progressUpdatedAt):
            HomeDismissal(progressUpdatedAt: progressUpdatedAt, seriesID: nil)
        case .nextUp(let seriesID):
            HomeDismissal(progressUpdatedAt: nil, seriesID: seriesID)
        case .unsupported:
            HomeDismissal(progressUpdatedAt: nil, seriesID: nil)
        }
    }
}

/// The outcome of dismissing a card from a home surface.
nonisolated enum HomeDismissResult: Equatable, Sendable {
    /// Silo accepted the dismissal (2xx) and the surface row was refreshed.
    case dismissed
    /// Silo refused the request, the network failed, or the card could not be
    /// found in the surface row. Carries a message that names the reason, with
    /// Silo's problem details when there were any.
    case failed(HomeDismissFailure)
}

/// Why a dismissal could not be completed.
nonisolated struct HomeDismissFailure: Error, Equatable, Sendable {
    /// A user-presentable reason. Includes Silo's own detail and field errors
    /// for a refusal. The status and code below are for diagnostics.
    let message: String
    /// The HTTP status when Silo refused the request.
    let statusCode: Int?
    /// Silo's stable problem code (the last segment of the problem `type`),
    /// `network_error` / `decoding_failed` / `serialization_failed` for the
    /// other classes, or a client reason such as `no_scope` / `not_in_row`.
    let code: String

    static func notDismissed() -> HomeDismissFailure {
        HomeDismissFailure(
            message: L10n.string("The item could not be removed from Continue Watching."),
            statusCode: nil, code: "not_dismissed"
        )
    }

    static func signedOut() -> HomeDismissFailure {
        HomeDismissFailure(
            message: L10n.string("Your session has ended. Sign in again to remove items from Continue Watching."),
            statusCode: nil, code: "no_scope"
        )
    }

    static func cardMissing(cardID: String, surface: String) -> HomeDismissFailure {
        let surfaceName = surfaceTitle(surface)
        return HomeDismissFailure(
            message: L10n.string(
                "This item is no longer in {surface}. Refresh the page and try again.",
                arguments: ["surface": surfaceName]
            ),
            statusCode: nil, code: "not_in_row"
        )
    }

    /// Silo sent neither a `progress_updated_at` nor a `series_id` for the
    /// card, so neither documented dismissal surface can represent it.
    static func unsupported(surface: String) -> HomeDismissFailure {
        let surfaceName = surfaceTitle(surface)
        return HomeDismissFailure(
            message: L10n.string(
                "Your server didn't send enough detail about this title to remove it from {surface}.",
                arguments: ["surface": surfaceName]
            ),
            statusCode: nil, code: "unsupported_item"
        )
    }

    /// A failure in the terms the person can act on, with the server's detail
    /// and field-level reasons. Its status and problem code are kept beside it.
    static func error(_ error: Error, surface: String) -> HomeDismissFailure {
        let surfaceName = surfaceTitle(surface)
        switch error as? SiloAPIError {
        case .problem(let problem):
            let explanation = problem.explanation
            let detail = explanation.isEmpty ? problem.title : explanation
            let message = L10n.string(
                "Your server couldn't remove this from {surface}. {detail}",
                arguments: ["surface": surfaceName, "detail": detail]
            )
            return failure(message, statusCode: problem.status, code: problem.code)
        case .malformedProblem(let statusCode):
            let message = L10n.string(
                "Your server couldn't remove this from {surface}, and didn't say why. Try again.",
                arguments: ["surface": surfaceName]
            )
            return failure(message, statusCode: statusCode, code: "malformed_problem")
        case .network(let urlError):
            let message = L10n.string(
                "{transport} The item was not removed from {surface}.",
                arguments: ["transport": Self.transportMessage(urlError), "surface": surfaceName]
            )
            return failure(message, statusCode: nil, code: "network_error")
        case .decodingFailed(let statusCode, _):
            let message = L10n.string(
                "Astrid couldn't read your server's answer, so this may still be in {surface}.",
                arguments: ["surface": surfaceName]
            )
            return failure(message, statusCode: statusCode, code: "decoding_failed")
        case .undecodableResponse:
            let message = L10n.string(
                "Astrid couldn't read your server's answer, so this may still be in {surface}.",
                arguments: ["surface": surfaceName]
            )
            return failure(message, statusCode: nil, code: "decoding_failed")
        case .serializationFailed:
            let message = L10n.string(
                "This couldn't be removed from {surface}. Try again.", arguments: ["surface": surfaceName])
            return failure(message, statusCode: nil, code: "serialization_failed")
        case nil:
            let message = L10n.string(
                "The item could not be removed from {surface}: {detail}",
                arguments: ["surface": surfaceName, "detail": error.localizedDescription]
            )
            return failure(message, statusCode: nil, code: "unknown_error")
        }
    }

    /// The localized title of a home surface's row, for failure messages.
    private static func surfaceTitle(_ surface: String) -> String {
        surface == "next_up" ? L10n.string("Next Up") : L10n.string("Continue Watching")
    }

    /// A transport failure in plain language, keyed on the URL error code so
    /// the wording is stable and actionable.
    private static func failure(
        _ message: String,
        statusCode: Int?,
        code: String
    ) -> HomeDismissFailure {
        HomeDismissFailure(message: message, statusCode: statusCode, code: code)
    }

    private static func transportMessage(_ error: URLError) -> String {
        switch error.code {
        case .timedOut:
            L10n.string("The request timed out.")
        case .cannotConnectToHost:
            L10n.string("Nothing answered at the server.")
        case .cannotFindHost, .dnsLookupFailed:
            L10n.string("The server's address could not be found.")
        case .notConnectedToInternet, .networkConnectionLost:
            L10n.string("The network connection was lost.")
        case .secureConnectionFailed, .serverCertificateUntrusted, .serverCertificateHasBadDate,
             .serverCertificateNotYetValid, .serverCertificateHasUnknownRoot, .clientCertificateRejected:
            L10n.string("The server's certificate is not trusted.")
        case .appTransportSecurityRequiresSecureConnection:
            L10n.string("macOS blocked an unencrypted request to this address.")
        case .cancelled:
            L10n.string("The request was cancelled.")
        default:
            error.localizedDescription
        }
    }
}
