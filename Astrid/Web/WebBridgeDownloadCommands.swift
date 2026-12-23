//
//  WebBridgeDownloadCommands.swift
//  Astrid
//
//  The downloads bridge command names, kept beside the other bridge
//  definitions but split out to keep `WebBridgeMessages.swift` within the
//  file-length limit.
//

import Foundation

nonisolated extension WebBridgeCommands {
    /// What the acting profile, and one loaded title, may be offered for download.
    static let downloadsCapability = "downloads.capability"
    static let downloadsEligibility = "downloads.eligibility"
    /// The local download library, monitors, storage totals and sync state.
    static let downloadsLibrary = "downloads.library"
    /// Creates a movie, episode, season or whole-series download.
    static let downloadsCreate = "downloads.create"
    /// Reads the authoritative quality choices for an existing download.
    static let downloadsQualityOptions = "downloads.qualityOptions"
    /// Replaces an existing completed download with another quality.
    static let downloadsChangeQuality = "downloads.changeQuality"
    /// Cancels an active quality replacement, keeping the original copy.
    static let downloadsCancelQualityChange = "downloads.cancelQualityChange"
    /// Deletes a local download and its server entry.
    static let downloadsDelete = "downloads.delete"
    /// Retries a failed or paused local transfer.
    static let downloadsRetry = "downloads.retry"
    /// Pauses an active or queued transfer, keeping partial bytes.
    static let downloadsPause = "downloads.pause"
    /// Resumes a paused transfer from its partial bytes.
    static let downloadsResume = "downloads.resume"
    /// Pauses every active or queued transfer, keeping partial bytes.
    static let downloadsPauseAll = "downloads.pauseAll"
    /// Resumes every paused transfer within the concurrency limit.
    static let downloadsResumeAll = "downloads.resumeAll"
    /// Moves one waiting transfer to the front of the queue.
    static let downloadsPrioritize = "downloads.prioritize"
    /// Removes every local download and its server entry.
    static let downloadsDeleteAll = "downloads.deleteAll"
    /// Plays a completed local download with the native player.
    static let downloadsPlay = "downloads.play"
    /// Reveals a completed local download in Finder.
    static let downloadsReveal = "downloads.reveal"
    /// Reads cached local artwork for a download card as a data URL.
    static let downloadsArtwork = "downloads.artwork"
    /// Opens the native folder picker for the download library location.
    static let downloadsChooseDirectory = "downloads.chooseDirectory"
    /// Saves the chosen folder, optionally moving existing downloads there.
    static let downloadsSetDirectory = "downloads.setDirectory"
    /// Discards a pending folder picker choice without changing the location.
    static let downloadsCancelDirectoryChoice = "downloads.cancelDirectoryChoice"
    /// Selects Astrid's built-in Application Support download folder.
    static let downloadsResetDirectory = "downloads.resetDirectory"
    /// Reveals the current download folder in Finder.
    static let downloadsRevealDirectory = "downloads.revealDirectory"
    /// Creates, edits or removes a series download monitor.
    static let downloadsSubscriptionCreate = "downloads.subscriptionCreate"
    static let downloadsSubscriptionUpdate = "downloads.subscriptionUpdate"
    static let downloadsSubscriptionDelete = "downloads.subscriptionDelete"
}
