//
//  MultipartVideo.swift
//  Astrid
//
//  A movie (CD1/CD2) or an episode split over several files is one title whose
//  parts each play on their own clock. With `multipart_item_timeline_v1` Silo
//  opens the part the saved point is in and saves the whole title. Astrid only
//  picks the file a start names, and never adds up part lengths
//  (silo-server `docs/progress-api.md`, "Multipart video").
//

import Foundation

/// The part that follows the one that just ended.
nonisolated struct NextPart: Sendable {
    let fileID: Int
    let tracks: TitleTrackChoice?
    var position: Double = 0
    var wantsToPlay = true
}

nonisolated extension PlayableVersion {
    /// Whether this is one part of a split movie or episode.
    var isVideoPart: Bool {
        partCount > 1 && ["multipart_movie", "split_episode"].contains(presentationKind)
    }

    /// Whether both files belong to one cut that was split the same way.
    func sharesPresentation(with other: PlayableVersion) -> Bool {
        isVideoPart && presentationKind == other.presentationKind && presentationKey == other.presentationKey
            && partCount == other.partCount && editionKey == other.editionKey
    }

    private func looksLike(_ other: PlayableVersion) -> Bool {
        resolution == other.resolution && isHDR == other.isHDR && codecVideo == other.codecVideo
    }

    /// The copy of part `index` that best continues this version. The server's
    /// order decides between equals.
    fileprivate func part(_ index: Int, in versions: [PlayableVersion]) -> PlayableVersion? {
        let copies = versions.filter {
            $0.fileID != nil && $0.partIndex == index && $0.sharesPresentation(with: self)
        }
        return copies.first(where: looksLike) ?? copies.first
    }
}

nonisolated extension WatchState {
    var hasVideoParts: Bool { versions.contains(where: \.isVideoPart) }

    /// The file a start from the beginning names. Silo lists the largest file
    /// first, which can be a later part.
    func firstPart(of version: PlayableVersion) -> PlayableVersion {
        guard version.isVideoPart, version.partIndex != 1 else { return version }
        return version.part(1, in: versions) ?? version
    }

    func part(after fileID: Int) -> PlayableVersion? {
        guard let current = version(fileID), current.isVideoPart, let index = current.partIndex else { return nil }
        return current.part(index + 1, in: versions)
    }

    /// Whether the files are different parts of one title, so a position in one
    /// means nothing in the other.
    func areDifferentParts(_ first: Int, _ second: Int) -> Bool {
        guard let first = version(first), let second = version(second) else { return false }
        return first.sharesPresentation(with: second) && first.partIndex != second.partIndex
    }

    /// The viewer's track choice as it applies to `fileID`: unchanged for its own
    /// file, what still holds for another part, and nil for any other file.
    func trackChoice(_ choice: TitleTrackChoice?, on fileID: Int) -> TitleTrackChoice? {
        guard let choice, choice.fileID != fileID else { return choice }
        guard let source = version(choice.fileID), let target = version(fileID),
              source.sharesPresentation(with: target) else { return nil }
        let audio = choice.audio.flatMap { index in
            source.audioTracks.indices.contains(index) && target.audioTracks.indices.contains(index)
                && source.audioTracks[index].language == target.audioTracks[index].language ? index : nil
        }
        let subtitle: TitleTrackChoice.Subtitle? = switch choice.subtitle {
        case .off: .off
        case .scanned(let track): .scanned(track)
        // These name one file's track.
        case .stored, .playbackID, nil: nil
        }
        return TitleTrackChoice(fileID: fileID, audio: audio, subtitle: subtitle)
    }
}

nonisolated extension StartRequest {
    /// Whether Silo places this attempt's parts and saves the whole title.
    var usesItemTimeline: Bool {
        !isBroadcast && clientFeatures.contains(PlaybackCapabilities.Feature.multipartItemTimeline.rawValue)
    }
}
