//
//  SubtitleBrowseMemory.swift
//  Astrid
//

import Foundation

/// Remembers the subtitle browser's search field and language per media, so
/// reopening the dialog for the same title keeps what the viewer typed, and a
/// different title starts from its own title.
///
/// Keyed by server + profile + media file id (the file the search and
/// download act on), never across profiles or servers. In-memory only: it
/// describes the current app session's dialog state, not a preference.
@MainActor
final class SubtitleBrowseMemory {
    static let shared = SubtitleBrowseMemory()

    struct Entry: Equatable {
        let query: String
        /// The language the viewer explicitly picked in the dialog, if any.
        /// Nil means they never changed it, so reopening follows Silo's
        /// preferred subtitle language rather than a remembered default.
        let chosenLanguage: SubtitleBrowseModel.LanguageFilter?
    }

    private var entries: [String: Entry] = [:]

    init() {}

    func key(scope: ProfileScope?, mediaFileID: String) -> String {
        let base = scope?.baseURL.absoluteString ?? ""
        let profile = scope?.profileID ?? ""
        return "\(base)|\(profile)|\(mediaFileID)"
    }

    func entry(for key: String) -> Entry? { entries[key] }

    func remember(_ entry: Entry, for key: String) {
        entries[key] = entry
        if entries.count > 64 {
            // Bounded: keep the most recent few dozen; the dialog state is
            // cheap to discard and nothing here is a preference.
            entries.removeAll()
            entries[key] = entry
        }
    }

}

/// A token identifying one subtitle operation's origin: the media file and
/// the playback session that started it. Every asynchronous subtitle result
/// is checked against the live session before it can touch the player or the
/// dialog, so a stale callback from an earlier media file or a replaced
/// playback session is discarded.
nonisolated struct SubtitleOperationToken: Equatable, Sendable {
    let mediaFileID: String
    let sessionID: String
    let playbackAttemptID: String

    /// Whether this token still describes the given live session state.
    func matches(mediaFileID: String, sessionID: String, attemptID: String) -> Bool {
        self.mediaFileID == mediaFileID
            && self.sessionID == sessionID
            && self.playbackAttemptID == attemptID
    }
}
