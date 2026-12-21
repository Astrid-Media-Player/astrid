//
//  SignInLog.swift
//  Astrid
//

import Foundation
import OSLog

/// Only fixed events and numeric status codes may reach unified logging.
enum SignInLog {
    private static let logger = Logger(subsystem: "lewislarsen.Astrid", category: "authentication")

    static func offerStarted(server: URL) {
        logger.debug("Reading sign-in methods")
    }

    static func offer(_ offer: SignInFlow.Offer) {
        logger.debug("Received sign-in methods")
    }

    static func offerFailed(_ error: Error) {
        logger.debug("Offer failed: \(describe(error), privacy: .public)")
    }

    static func browserOpened(url: URL) {
        logger.debug("Opened browser")
    }

    static func browserFailed(_ error: Error) {
        logger.debug("Browser did not open: \(describe(error), privacy: .public)")
    }

    /// Arrival and the outcome of every redirect check.
    static func redirectArrived(url: URL) {
        logger.debug("Received callback")
    }

    static func redirectHadNoAttempt(url: URL) {
        logger.debug("Ignored unsolicited callback")
    }

    static func redirectRejected(check: String) {
        logger.debug("Redirect rejected at check: \(check, privacy: .public)")
    }

    static func redirectRefused(reason: String) {
        logger.debug("Provider declined sign-in")
    }

    static func redeemStarted() {
        logger.debug("Redeeming completion code")
    }

    static func redeemSucceeded(accountID: String) {
        logger.debug("Code redeemed")
    }

    static func redeemFailed(_ error: Error) {
        AstridDiagnosticIssueLog.shared.record(.authenticationFailure)
        let description = describe(error)
        logger.debug("Redemption failed: \(description, privacy: .public)")
    }

    static func waitingExpired() {
        logger.debug("Nothing came back from the browser before the wait limit")
    }

    static func refreshed() {
        logger.debug("Access token refreshed; the refresh token was replaced")
    }

    /// A refresh that could not run. The credential was not judged, so the
    /// tokens are kept.
    static func refreshDeferred(_ reason: String) {
        logger.debug("Refresh deferred")
    }

    /// The server refused the refresh: the only answer that ends a session.
    static func sessionEnded(reason: String) {
        AstridDiagnosticIssueLog.shared.record(.sessionExpired)
        logger.debug("Session refused")
    }

    static func signedOut() {
        logger.debug("Signed out; tokens removed from the Keychain")
    }

    static func sessionRestored(accountID: String) {
        logger.debug("Session restored")
    }

    /// The provider's end-session page, opened after the local sign-out.
    static func openingProviderLogout(host: String) {
        logger.debug("Opening provider logout")
    }

    static func signOutStepFailed(_ step: String, error: Error) {
        AstridDiagnosticIssueLog.shared.record(
            step.contains("keychain") ? .credentialStorageFailure : .authenticationFailure)
        let reason = describe(error)
        logger.debug("Sign-out step \(step, privacy: .public) failed: \(reason, privacy: .public)")
    }

    /// A failure as one line: its kind and, for transport errors, the URL error
    /// code, which is what the screen acts on.
    static func describe(_ error: Error) -> String {
        if let signIn = error as? SignInError {
            switch signIn {
            case .transport(.network(let urlError)): return "transport network \(urlError.code.rawValue)"
            case .transport: return "transport"
            case .problem(let problem): return "server problem \(problem.status)"
            case .redirectRejected: return "redirect rejected"
            case .refused: return "refused"
            default: return "authentication failed"
            }
        }
        return "operation failed"
    }
}
