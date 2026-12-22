//
//  TitleDetailModel+ActionGate.swift
//  Astrid
//
//  Which title-page writes may run at once: an episode's watched write is
//  tracked per episode, while title, season and personal-list writes claim
//  the page and cannot overlap another write.
//

import Foundation

@MainActor
extension TitleDetailModel {
    /// The confirmed outcome of one action and the feedback it produced,
    /// returned per call so overlapping episode writes cannot consume each
    /// other's toast.
    struct ActionResult {
        var changed: Bool
        var toast: Toast?
    }

    /// A write is in flight, so its button cannot be pressed twice.
    var isApplyingAction: Bool {
        isApplyingTitleAction || !pendingWatchedEpisodeIDs.isEmpty
    }

    /// Claims the page for one title, season or personal-list write. Returns
    /// false when another write is already running.
    func beginTitleAction() -> Bool {
        guard !isApplyingAction else { return false }
        isApplyingTitleAction = true
        return true
    }

    /// Releases the write claimed by `beginTitleAction()`.
    func endTitleAction() {
        isApplyingTitleAction = false
    }

    /// Claims one episode's watched write. Another episode's write may run at
    /// the same time, but the same episode cannot be mutated until this one
    /// settles, and a title-level write blocks it.
    func beginEpisodeWatched(_ episodeID: String) -> Bool {
        guard !isApplyingTitleAction, !pendingWatchedEpisodeIDs.contains(episodeID) else {
            return false
        }
        pendingWatchedEpisodeIDs.insert(episodeID)
        return true
    }

    /// Releases the episode watched write claimed by
    /// `beginEpisodeWatched(_:)`.
    func endEpisodeWatched(_ episodeID: String) {
        pendingWatchedEpisodeIDs.remove(episodeID)
    }
}
