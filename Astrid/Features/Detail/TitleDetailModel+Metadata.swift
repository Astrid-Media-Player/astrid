//
//  TitleDetailModel+Metadata.swift
//  Astrid
//
//  Episode metadata the server keeps on the parent series, and the title
//  model's shared error classification.
//

import Foundation

extension TitleDetailModel {
    /// An episode detail carries no content rating of its own: Silo stores an
    /// episode's age rating on its series. Fill it from the parent series when
    /// the episode has none, so the episode page can still show the show's
    /// rating. A failed parent read leaves the page standing without one.
    func inheritParentSeriesContentRating(scope: ProfileScope) async {
        guard var current = detail, current.isEpisode, current.contentRating.isEmpty,
              let seriesID = current.seriesID, !seriesID.isEmpty
        else { return }
        guard let series = try? await client.item(
            itemID: seriesID, scope, posterWidth: nil, backdropWidth: nil
        ), !series.contentRating.isEmpty else { return }
        current.contentRating = series.contentRating
        detail = current
    }

    static func isCancellation(_ error: Error) -> Bool {
        if error is CancellationError { return true }
        if case .network(let urlError)? = error as? SiloAPIError, urlError.code == .cancelled { return true }
        return false
    }

    /// The failure in the terms the screen shows it.
    static func failure(for error: Error) -> LoadFailure {
        LoadFailure.describe(error)
    }
}
