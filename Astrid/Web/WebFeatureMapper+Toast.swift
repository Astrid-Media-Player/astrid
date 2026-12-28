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
        case rating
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
                message: L10n.string("“{title}” has been added to your favourites.", arguments: title))
        case .favoriteRemoved:
            return WebToast(
                kind: "favoriteRemoved",
                message: L10n.string("“{title}” has been removed from your favourites.", arguments: title))
        case .watchlistAdded:
            return WebToast(
                kind: "watchlistAdded",
                message: L10n.string("“{title}” has been added to your watchlist.", arguments: title))
        case .watchlistRemoved:
            return WebToast(
                kind: "watchlistRemoved",
                message: L10n.string("“{title}” has been removed from your watchlist.", arguments: title))
        case .failed(let failure):
            return WebToast(kind: "failed", message: refusal(attempt) + " " + failure.message.asSentence)
        }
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
        case .rating: L10n.string("Could not save your rating of “{title}”.", arguments: title)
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
