import Foundation

/// A series preference describes a track across files, not a reusable ordinal.
nonisolated struct WatchSubtitleSignature: Equatable, Sendable {
    let language: String?
    let source: String?
    let codec: String?
    let label: String?
    let forced: Bool
    let hearingImpaired: Bool

    init?(_ fields: [String: Any]) {
        guard let forced = fields["forced"] as? Bool,
              let hearingImpaired = fields["hearing_impaired"] as? Bool else { return nil }
        self.forced = forced
        self.hearingImpaired = hearingImpaired
        language = fields["language"] as? String
        source = fields["source"] as? String
        codec = fields["codec"] as? String
        label = fields["label"] as? String
    }
}

nonisolated extension WatchState {
    func subtitleLanguage(fallback settings: EffectiveSettings) -> String? {
        // An explicit empty language means None; only an omitted field inherits.
        hasSubtitleLanguagePreference ? effectiveSubtitleLanguage : settings.preferredSubtitleLanguage
    }

    func audioLanguage(for plan: PlaybackPlan) -> String? {
        guard let version = versions.first(where: { $0.fileID == plan.effectiveMediaFileID }) else { return nil }
        let tracks = version.audioTracks
        if let index = plan.selectedTracks.audio?.index ?? version.effectiveAudioTrackIndex {
            return tracks.indices.contains(index) ? tracks[index].language : nil
        }
        return (tracks.first(where: \.isDefault) ?? tracks.first)?.language
    }
}

/// Silo's contracts/playback/subtitle-selection-conformance.json, applied to
/// the actual file and audio track that the server chose for this attempt.
nonisolated struct InitialSubtitlePreference: Sendable {
    enum Mode: String, Sendable { case always, auto, off }
    let mode: Mode
    let showForced: Bool
    let language: String?
    let fallbackLanguage: String?
    let usesFallbackContract: Bool
    let signature: WatchSubtitleSignature?

    init?(watch: WatchState, settings: EffectiveSettings) {
        let raw = watch.effectiveSubtitleMode
            ?? settings.items.first { $0.key == "playback.subtitle_mode" }?.value?.stringValue
        guard let mode = Mode(rawValue: raw ?? "auto") else { return nil }
        self.mode = mode
        showForced = watch.effectiveShowForcedSubtitles
            ?? settings.items.first { $0.key == "playback.show_forced_subtitles" }?.value?.boolValue() ?? true
        signature = watch.effectiveSubtitleSignature
        language = watch.subtitleLanguage(fallback: settings)
        fallbackLanguage = watch.effectiveSubtitleFallbackLanguage
        usesFallbackContract = fallbackLanguage != nil
            || settings.items.contains { $0.key == SubtitleFallbackSetting.key }
    }

    private func code(_ tag: String?) -> Locale.LanguageCode? {
        guard let tag, !tag.isEmpty, tag.lowercased() != "und" else { return nil }
        return Locale.Language(identifier: tag).languageCode
    }

    func track(in inventory: [SubtitleTrack], audioLanguage: String?) -> SubtitleTrack? {
        let playable = inventory.filter { !$0.isUnplayable && !$0.trackID.isEmpty }
        let audio = code(audioLanguage)
        func forced() -> SubtitleTrack? {
            guard showForced, let audio else { return nil }
            return best(playable.filter { $0.isForced && code($0.language) == audio }, tag: audioLanguage)
        }
        if mode == .off { return forced() }
        if let signature, let saved = playable.first(where: {
            $0.isForced == signature.forced && $0.isHearingImpaired == signature.hearingImpaired
                && matchesSignatureLanguage($0.language, signature.language)
                && (signature.source == nil || $0.source.rawValue == signature.source)
                && (signature.codec == nil || $0.codec == signature.codec)
                && (signature.label == nil || $0.label == signature.label)
        }) {
            return saved
        }
        let preferred = code(language)
        if mode == .auto, preferred == nil || preferred == audio { return forced() }
        if usesFallbackContract, preferred == nil { return forced() }
        let matching = playable.filter { preferred != nil && code($0.language) == preferred }
        if let fallback = code(fallbackLanguage), fallback != preferred {
            if !matching.contains(where: { !$0.isForced }), mode == .always || fallback != audio {
                let fallbackTracks = playable.filter {
                    code($0.language) == fallback && (!$0.isForced || matching.isEmpty)
                }
                if let track = best(fallbackTracks, tag: fallbackLanguage) { return track }
            }
        }
        // A track in a requested language can carry the forced flag and still
        // be the best match. The forced setting governs audio-language captions.
        if usesFallbackContract { return best(matching, tag: language) ?? forced() }
        if matching.isEmpty, mode == .auto { return forced() }
        let pool = matching.isEmpty ? playable : matching
        return best(pool.filter { !$0.isForced || showForced }, tag: language) ?? forced()
    }

    private func matchesSignatureLanguage(_ track: String?, _ saved: String?) -> Bool {
        guard let saved else { return true }
        if usesFallbackContract {
            return track.map(SubtitleBrowseLanguageTagFormatter.canonical)
                == SubtitleBrowseLanguageTagFormatter.canonical(saved)
        }
        return code(track) == code(saved)
    }

    private func best(_ tracks: [SubtitleTrack], tag: String?) -> SubtitleTrack? {
        var candidates = tracks
        func prefer(_ matches: (SubtitleTrack) -> Bool) {
            let subset = candidates.filter(matches)
            if !subset.isEmpty { candidates = subset }
        }
        prefer { !$0.isForced }
        if let tag {
            let exact = SubtitleBrowseLanguageTagFormatter.canonical(tag)
            prefer { $0.language.map(SubtitleBrowseLanguageTagFormatter.canonical) == exact }
        }
        prefer { $0.delivery != .burnInOnly }
        prefer { !$0.isHearingImpaired }
        prefer { $0.source == .embedded }
        prefer { $0.source == .external }
        prefer { $0.isDefault }
        return candidates.first
    }
}
