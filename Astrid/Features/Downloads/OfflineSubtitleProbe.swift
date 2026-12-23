//
//  OfflineSubtitleProbe.swift
//  Astrid
//
//  Discovers embedded subtitle streams in a downloaded local media file.
//  External and downloaded subtitle assets are named by the Silo manifest and
//  cached beside the media; embedded streams live inside the container itself
//  and are only discoverable by probing that local file. Probe failure is never
//  fatal: the manifest's local subtitles remain available.
//

import AetherEngine
import Foundation

nonisolated struct OfflineEmbeddedSubtitle: Equatable, Sendable {
    /// FFmpeg AVStream id, which AetherEngine also uses to activate an
    /// embedded subtitle track.
    let streamIndex: Int
    let codec: String
    let language: String?
    let label: String?
    let isForced: Bool
    let isDefault: Bool
    let isHearingImpaired: Bool
}

nonisolated protocol OfflineSubtitleProbing: Sendable {
    /// A synchronous, local-file-only probe. Returns no tracks when the file
    /// cannot be probed; it never performs a network request.
    func embeddedSubtitles(in mediaURL: URL) -> [OfflineEmbeddedSubtitle]
}

nonisolated struct AetherOfflineSubtitleProbe: OfflineSubtitleProbing {
    func embeddedSubtitles(in mediaURL: URL) -> [OfflineEmbeddedSubtitle] {
        guard mediaURL.isFileURL,
              let probe = try? AetherEngine.probe(url: mediaURL) else { return [] }
        return probe.subtitleTracks.compactMap { track in
            guard !track.isExternal else { return nil }
            let language = track.language?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let cleanedLanguage = language?.isEmpty == false && language?.lowercased() != "und"
                ? language : nil
            return OfflineEmbeddedSubtitle(
                streamIndex: track.id,
                codec: Self.normalizedCodec(track.codec),
                language: cleanedLanguage,
                label: Self.label(for: track, language: cleanedLanguage),
                isForced: track.isForced,
                isDefault: track.isDefault,
                isHearingImpaired: track.isHearingImpaired)
        }
    }

    private static func normalizedCodec(_ raw: String) -> String {
        switch raw.lowercased() {
        case "subrip", "s_text/utf8": "srt"
        case "hdmv_pgs_subtitle", "pgssub": "pgs"
        case "ass", "ssa": "ass"
        case "webvtt", "text/vtt": "vtt"
        case "mov_text", "tx3g": "mov_text"
        default: raw.lowercased()
        }
    }

    private static func label(
        for track: TrackInfo, language: String?
    ) -> String? {
        let name = track.name.trimmingCharacters(in: .whitespacesAndNewlines)
        let genericSuffix = " (\(track.codec))"
        if !name.isEmpty, !name.lowercased().hasSuffix(genericSuffix.lowercased()) {
            return name
        }
        if let language {
            let display = SubtitleLanguageName.displayName(for: language)
            if !display.isEmpty { return display }
        }
        return name.isEmpty ? nil : name
    }
}
