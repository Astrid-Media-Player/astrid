import Foundation

/// A watch-state track describes the source, never a playback ordinal.
nonisolated struct TitleSubtitle: Equatable, Sendable {
    let source: SubtitleSource
    let language: String
    let title: String
    let codec: String
    let forced: Bool
    let hearingImpaired: Bool
    let streamIndex: Int?

    init?(_ fields: [String: Any]) {
        if let value = fields["source"] as? String {
            guard value == "embedded" || value == "external" else { return nil }
            source = value == "embedded" ? .embedded : .external
        } else {
            source = fields["external"] as? Bool == true ? .external : .embedded
        }
        language = fields["language"] as? String ?? ""
        title = fields["title"] as? String ?? fields["embedded_title"] as? String ?? ""
        codec = fields["codec"] as? String ?? ""
        forced = fields["forced"] as? Bool ?? false
        hearingImpaired = fields["hearing_impaired"] as? Bool ?? false
        streamIndex = fields["index"] as? Int
    }

    var label: String {
        let parts = [SubtitleLanguageName.displayName(for: language), title, codec.uppercased(),
                     forced ? L10n.string("Forced") : "", hearingImpaired ? "SDH" : ""]
        return parts.filter { !$0.isEmpty }.joined(separator: " · ")
    }

    func match(in inventory: [SubtitleTrack]) -> SubtitleTrack? {
        let candidates = inventory.filter {
            $0.source == source && $0.isForced == forced && $0.isHearingImpaired == hearingImpaired
                && (language.isEmpty || $0.language == language ||
                    Locale.Language(identifier: $0.language ?? "und").languageCode == Locale.Language(identifier: language).languageCode)
        }
        if source == .embedded, let streamIndex,
           let exact = candidates.first(where: { $0.streamIndex == streamIndex }) { return exact }
        if candidates.count == 1 { return candidates.first }
        let named = candidates.filter { !title.isEmpty && $0.label == title }
        return named.count == 1 ? named.first : nil
    }
}

nonisolated struct TitleTrackChoice: Sendable {
    enum Subtitle: Sendable {
        case off
        case scanned(TitleSubtitle)
        case stored(String)
        case playbackID(String)

        func match(in inventory: [SubtitleTrack]) -> SubtitleTrack? {
            let track: SubtitleTrack?
            switch self {
            case .off: return nil
            case .playbackID(let id): track = inventory.first { $0.trackID == id }
            case .stored(let id): track = PlayerSession.activateableTrack(for: id, in: inventory)
            case .scanned(let source): track = source.match(in: inventory)
            }
            guard let track, !track.isUnplayable, !track.trackID.isEmpty else { return nil }
            return track
        }
    }

    let fileID: Int
    let audio: Int?
    let subtitle: Subtitle?
    /// The viewer picked this file, so no other version may stand in for it.
    var pinsFile = false

    func audioSelection(in version: PlayableVersion) -> TrackSelection? {
        guard version.fileID == fileID, let audio, version.audioTracks.indices.contains(audio) else { return nil }
        return TrackSelection(id: nil, index: audio)
    }
}
