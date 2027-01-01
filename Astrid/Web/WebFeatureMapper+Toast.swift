//
//  WebFeatureMapper+Toast.swift
//  Astrid
//
//  The sentence a title page's toast says once an action has settled.
//

import Foundation

/// What a title action set out to do, and to what. A refusal carries only its
/// reason, so the sentence around it comes from here.
nonisolated struct TitleActionAttempt: Equatable, Sendable {
    enum Action: Equatable, Sendable {
        case watched(Bool)
        case favorite(Bool)
        case watchlist(Bool)
        case rating(removing: Bool)
        case notInterested(Bool)
    }

    let action: Action
    /// The title, season or episode the action was for.
    let subject: String
}

extension WebFeatureMapper {
    static func toast(_ toast: TitleDetailModel.Toast?, for attempt: TitleActionAttempt) -> WebToast? {
        guard let toast else { return nil }
        let title = ["title": attempt.subject]
        switch toast {
        case .watched:
            return WebToast(
                kind: "watched",
                message: L10n.string("“{title}” has been marked as watched.", arguments: title))
        case .unwatched:
            return WebToast(
                kind: "unwatched",
                message: L10n.string("“{title}” has been marked as unwatched.", arguments: title))
        case .favoriteAdded:
            return WebToast(
                kind: "favoriteAdded",
                message: L10n.string("Added “{title}” to your favourites.", arguments: title))
        case .favoriteRemoved:
            return WebToast(
                kind: "favoriteRemoved",
                message: L10n.string("Removed “{title}” from your favourites.", arguments: title))
        case .watchlistAdded:
            return WebToast(
                kind: "watchlistAdded",
                message: L10n.string("Added “{title}” to your watchlist.", arguments: title))
        case .watchlistRemoved:
            return WebToast(
                kind: "watchlistRemoved",
                message: L10n.string("Removed “{title}” from your watchlist.", arguments: title))
        case .rating(let rating):
            return ratingToast(rating, for: attempt)
        case .failed(let failure):
            return failedToast(failure, for: attempt)
        }
    }

    private static func ratingToast(
        _ outcome: TitleDetailModel.RatingToast, for attempt: TitleActionAttempt
    ) -> WebToast {
        switch outcome {
        case .saved(let rating):
            let stars = (Double(rating) / 2).formatted(.number.locale(L10nFormat.locale))
            return WebToast(
                kind: "ratingSaved",
                message: L10n.string(
                    "You rated “{title}” {stars} out of 5.", arguments: ["title": attempt.subject, "stars": stars]))
        case .removed:
            return WebToast(
                kind: "ratingRemoved",
                message: L10n.string("Removed your rating for “{title}”.", arguments: ["title": attempt.subject]))
        case .busy:
            return WebToast(
                kind: "failed", message: refusal(attempt),
                detail: L10n.string("Wait for the other change to finish, then try again."))
        }
    }

    private static func failedToast(_ failure: LoadFailure, for attempt: TitleActionAttempt) -> WebToast {
        let message = refusal(attempt)
        let detail = failure.message.asSentence
        if case .rating = attempt.action {
            return WebToast(kind: "failed", message: message, detail: detail)
        }
        return WebToast(kind: "failed", message: message + " " + detail)
    }

    private static func refusal(_ attempt: TitleActionAttempt) -> String {
        let title = ["title": attempt.subject]
        return switch attempt.action {
        case .watched(true): L10n.string("Could not mark “{title}” as watched.", arguments: title)
        case .watched(false): L10n.string("Could not mark “{title}” as unwatched.", arguments: title)
        case .favorite(true): L10n.string("Could not add “{title}” to your favourites.", arguments: title)
        case .favorite(false): L10n.string("Could not remove “{title}” from your favourites.", arguments: title)
        case .watchlist(true): L10n.string("Could not add “{title}” to your watchlist.", arguments: title)
        case .watchlist(false): L10n.string("Could not remove “{title}” from your watchlist.", arguments: title)
        case .rating(false): L10n.string("Could not save your rating for “{title}”.", arguments: title)
        case .rating(true): L10n.string("Could not remove your rating for “{title}”.", arguments: title)
        case .notInterested(true): L10n.string("Could not mark “{title}” as not interested.", arguments: title)
        case .notInterested(false): L10n.string("Could not undo Not Interested for “{title}”.", arguments: title)
        }
    }
}

private extension String {
    /// Ends with punctuation: a server's own title often has none.
    var asSentence: String {
        guard let last, !".!?…".contains(last) else { return self }
        return self + "."
    }
}
