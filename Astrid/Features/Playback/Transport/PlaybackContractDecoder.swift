//
//  PlaybackContractDecoder.swift
//  Astrid
//

import Foundation

/// Decodes Silo playback protocol v3 bodies.
///
/// Decoding is deliberately partial where the protocol allows it: a field Astrid
/// does not use, or one a newer server adds, must never stop playback. Only a
/// member the protocol says is required, and that Astrid actually needs, throws.
///
/// The decoder works on `Foundation`'s untyped graph rather than `Codable`
/// because the shapes here are deeply optional and the wire vocabulary is
/// snake_case with several "absent means something" rules (§5, §8) that
/// `Codable` expresses only through a lot of boilerplate.
nonisolated enum PlaybackContractDecoder {
    // MARK: - Decision

    /// Decodes `DecisionResponseV3`, from `start` (201) or `replan` (200).
    static func decodeDecision(_ data: Data) throws -> PlaybackDecision {
        let root = try object(from: data)
        switch string(root["outcome"]) {
        case "playable":
            let planObject = try requireObject(root["playback_plan"], named: "playback_plan")
            return .playable(try decodePlan(planObject))
        case "adaptation_unavailable":
            let terminal = try requireObject(root["terminal"], named: "terminal")
            return .unavailable(PlaybackTerminal(
                reason: string(terminal["reason"]) ?? "",
                message: string(terminal["message"]),
                isRetryable: bool(terminal["retryable"]) ?? false))
        case let outcome?:
            throw PlaybackContractError.unknownOutcome(outcome)
        case nil:
            throw PlaybackContractError.missing("outcome")
        }
    }

    static func decodePlan(_ root: [String: Any]) throws -> PlaybackPlan {
        let stream = try requireObject(root["stream"], named: "stream")
        let timeline = try requireObject(root["timeline"], named: "timeline")
        let subtitle = dictionary(root["subtitle"]) ?? [:]

        return PlaybackPlan(
            planID: try requireString(root["plan_id"]),
            planAttemptKey: try requireString(root["plan_attempt_key"]),
            sessionID: string(root["session_id"]) ?? "",
            expiresAt: string(root["expires_at"]) ?? "",
            delivery: PlaybackDelivery(rawValue: string(root["delivery"]) ?? ""),
            stream: PlaybackStream(
                url: try requireMediaURL(stream["url"]),
                protocolName: string(stream["protocol"]),
                container: string(stream["container"]),
                mimeType: string(stream["mime_type"]),
                headers: strings(stream["headers"]),
                headerRefresh: HeaderRefresh(rawValue: string(stream["header_refresh"]))),
            timeline: decodeTimeline(timeline),
            selectedTracks: decodeSelectedTracks(dictionary(root["selected_tracks"]) ?? [:]),
            effectiveRecipe: decodeRecipe(dictionary(root["effective_recipe"]) ?? [:]),
            claims: decodeClaims(dictionary(root["claims"]) ?? [:]),
            subtitle: decodeSubtitle(subtitle),
            subtitleFidelityPolicy: SubtitleFidelityPolicy(
                rawValue: string(root["subtitle_fidelity_policy"]) ?? ""),
            availableQualities: array(root["available_qualities"]).compactMap(decodeQuality),
            activeQuality: string(root["active_quality"]),
            degradationWarnings: array(root["degradation_warnings"]).compactMap(decodeWarning),
            decisionReason: string(root["decision_reason"]) ?? "",
            requestedMediaFileID: integer(root["requested_media_file_id"]) ?? 0,
            effectiveMediaFileID: integer(root["effective_media_file_id"]) ?? 0,
            source: decodeSource(dictionary(root["source"]) ?? [:]),
            bandwidthLimit: decodeBandwidthLimit(dictionary(root["bandwidth_limit"]) ?? [:]),
            mediaTransport: MediaTransport(rawValue: string(root["media_transport"])),
            playbackMethod: decodePlaybackMethod(root),
            adaptationReasons: array(root["adaptation_reasons"]).compactMap(string))
    }

    /// The server's own name for the route and the reasons it was adapted,
    /// when it publishes them. Optional and additive: a server that does not
    /// send them yields `nil`, and the delivery class still says direct, remux
    /// or transcode.
    private static func decodePlaybackMethod(_ root: [String: Any]) -> PlaybackMethod? {
        let effective = string(root["effective_play_method"])
        let container = string(root["output_container"])
        let outputProtocol = string(root["output_protocol"])
        guard effective != nil || container != nil || outputProtocol != nil else { return nil }
        return PlaybackMethod(
            effective: effective, outputContainer: container, outputProtocol: outputProtocol)
    }

    private static func decodeTimeline(_ root: [String: Any]) -> PlaybackTimeline {
        PlaybackTimeline(
            sourceStartSeconds: number(root["source_start_seconds"]) ?? 0,
            streamOriginSeconds: number(root["stream_origin_seconds"]) ?? 0,
            playerStartSeconds: number(root["player_start_seconds"]) ?? 0,
            timelineOffsetSeconds: number(root["timeline_offset_seconds"]) ?? 0,
            canSeekAnywhere: bool(root["can_seek_anywhere"]) ?? false,
            seekRestoration: SeekRestoration(rawValue: string(root["seek_restoration"]) ?? ""),
            seekWindowStartSeconds: number(root["seek_window_start_seconds"]),
            seekWindowEndSeconds: number(root["seek_window_end_seconds"]))
    }

    private static func decodeSelectedTracks(_ root: [String: Any]) -> SelectedTracks {
        SelectedTracks(audio: decodeTrackIdentity(root["audio"]),
                       subtitle: decodeTrackIdentity(root["subtitle"]))
    }

    private static func decodeTrackIdentity(_ value: Any?) -> TrackIdentity? {
        guard let root = dictionary(value),
              let id = string(root["id"]),
              let index = integer(root["index"]) else { return nil }
        return TrackIdentity(id: id, index: index)
    }

    private static func decodeRecipe(_ root: [String: Any]) -> EffectiveRecipe? {
        guard !root.isEmpty else { return nil }
        return EffectiveRecipe(
            videoCodec: string(root["video_codec"]),
            audioCodec: string(root["audio_codec"]),
            width: integer(root["width"]),
            height: integer(root["height"]),
            frameRate: number(root["frame_rate"]),
            bitrateKbps: integer(root["bitrate_kbps"]),
            dynamicRange: string(root["dynamic_range"]),
            audioChannels: integer(root["audio_channels"]),
            audioLayout: string(root["audio_layout"]))
    }

    private static func decodeClaims(_ root: [String: Any]) -> PlanClaims? {
        guard !root.isEmpty else { return nil }
        let video = dictionary(root["video"]) ?? [:]
        let audio = dictionary(root["audio"]) ?? [:]
        let subtitles = dictionary(root["subtitles"])
        return PlanClaims(
            video: VideoClaims(
                hdr10: bool(video["hdr10"]) ?? false,
                hlg: bool(video["hlg"]) ?? false,
                dolbyVision: bool(video["dolby_vision"]) ?? false),
            audio: AudioClaims(
                codec: string(audio["codec"]),
                passthrough: bool(audio["passthrough"]) ?? false),
            subtitles: subtitles.map {
                SubtitleClaims(
                    assStylingPreserved: bool($0["ass_styling_preserved"]) ?? false,
                    bitmapOverlay: bool($0["bitmap_overlay"]) ?? false,
                    bitmapSidecar: bool($0["bitmap_sidecar"]) ?? false)
            })
    }

    private static func decodeSubtitle(_ root: [String: Any]) -> SubtitleDecision {
        let embedded = dictionary(root["embedded"]).flatMap { object -> EmbeddedSubtitle? in
            guard let streamIndex = integer(object["stream_index"]) else { return nil }
            return EmbeddedSubtitle(streamIndex: streamIndex,
                                    containerTrackID: string(object["container_track_id"]))
        }
        let selectedID = string(root["track_id"])
        let rendition = decodeHLSRendition(dictionary(root["hls_rendition"]), index: nil)
        return SubtitleDecision(
            mode: SubtitleMode(rawValue: string(root["mode"]) ?? "off"),
            trackID: selectedID,
            artifact: decodeArtifact(dictionary(root["artifact"]) ?? [:]),
            embedded: embedded,
            hlsRendition: rendition,
            inventory: array(root["inventory"]).compactMap { value in
                // Single-rendition plans name it only on the decision.
                decodeSubtitleTrack(value, selectedID: selectedID, selectedRendition: rendition)
            })
    }

    private static func decodeArtifact(_ root: [String: Any]) -> SubtitleArtifact? {
        guard !root.isEmpty else { return nil }
        return SubtitleArtifact(
            url: string(root["url"]),
            format: string(root["format"]),
            mimeType: string(root["mime_type"]),
            timingOriginSeconds: number(root["timing_origin_seconds"]) ?? 0)
    }

    private static func decodeHLSRendition(_ root: [String: Any]?, index: Int?) -> HLSRendition? {
        guard let root, let groupID = string(root["group_id"]), let name = string(root["name"]) else {
            return nil
        }
        return HLSRendition(
            groupID: groupID,
            name: name,
            format: string(root["format"]),
            mimeType: string(root["mime_type"]),
            index: integer(root["index"]) ?? index)
    }

    static func decodeSubtitleTrack(
        _ value: Any, selectedID: String? = nil, selectedRendition: HLSRendition? = nil
    ) -> SubtitleTrack? {
        guard let root = dictionary(value),
              let trackID = string(root["track_id"]),
              let combinedIndex = integer(root["combined_index"]) else { return nil }
        let hls = dictionary(root["hls_rendition"]).flatMap {
            decodeHLSRendition($0, index: integer($0["index"]))
        }
        return SubtitleTrack(
            trackID: trackID,
            combinedIndex: combinedIndex,
            source: SubtitleSource(wireValue: string(root["source"]) ?? ""),
            codec: string(root["codec"]),
            language: string(root["language"]),
            label: string(root["label"]),
            isForced: bool(root["forced"]) ?? false,
            isDefault: bool(root["default"]) ?? false,
            isHearingImpaired: bool(root["hearing_impaired"]) ?? false,
            delivery: SubtitleDelivery(wireValue: string(root["delivery"]) ?? ""),
            url: string(root["url"]),
            fontBundleURL: string(root["font_bundle_url"]),
            streamIndex: integer(root["stream_index"]),
            containerTrackID: string(root["container_track_id"]),
            isNativelySelectable: bool(root["native_selectable"]) ?? false,
            hlsRendition: hls ?? (trackID == selectedID ? selectedRendition : nil),
            isUnplayable: bool(root["unplayable"]) ?? false,
            // The contract publishes `stored_subtitle_id` as an int64 JSON
            // number; accept a string form too so a string-ID server works.
            storedSubtitleID: Self.storedSubtitleID(root["stored_subtitle_id"]))
    }

    /// `stored_subtitle_id`: int64 on the wire (a JSON number), accepted as a
    /// string too. Normalised to the string ID the stored-row APIs use.
    /// Reads the NSNumber's own 64-bit value rather than going through
    /// `Double`, so IDs above 2^53 (the contract's own example is
    /// 9007199254740993) do not lose precision.
    static func storedSubtitleID(_ value: Any?) -> String? {
        if let text = string(value) { return text.isEmpty ? nil : text }
        if let number = value as? NSNumber, !isBoolean(number) {
            let double = number.doubleValue
            guard double.isFinite else { return nil }
            return String(number.int64Value)
        }
        return nil
    }

    private static func decodeQuality(_ value: Any) -> QualityRung? {
        guard let root = dictionary(value), let label = string(root["label"]) else { return nil }
        return QualityRung(
            label: label,
            displayName: string(root["display_name"]),
            height: integer(root["height"]),
            bitrateKbps: integer(root["bitrate_kbps"]),
            preservesSource: bool(root["preserves_source"]) ?? false)
    }

    private static func decodeWarning(_ value: Any) -> DegradationWarning? {
        // The schema publishes `{code, message}` objects.
        if let root = dictionary(value), let code = string(root["code"]) {
            return DegradationWarning(code: code, message: string(root["message"]))
        }
        // Older plans published bare codes.
        if let code = string(value), !code.isEmpty {
            return DegradationWarning(code: code, message: nil)
        }
        return nil
    }

    private static func decodeSource(_ root: [String: Any]) -> MediaSource? {
        guard let fileID = integer(root["media_file_id"]) else { return nil }
        return MediaSource(
            mediaFileID: fileID,
            container: string(root["container"]),
            videoCodec: string(root["video_codec"]),
            width: integer(root["width"]),
            height: integer(root["height"]),
            bitrateKbps: integer(root["bitrate_kbps"]),
            dynamicRange: string(root["dynamic_range"]),
            durationSeconds: number(root["duration_seconds"]),
            dolbyVisionProfile: integer(root["dolby_vision_profile"]),
            baseLayerCompatibilityID: integer(root["dv_bl_compat_id"]),
            baseLayerProven: bool(root["dv_base_layer_proven"]) ?? false,
            enhancementLayer: string(root["dv_enhancement_layer"]))
    }

    private static func decodeBandwidthLimit(_ root: [String: Any]) -> BandwidthLimit? {
        guard let kbps = integer(root["kbps"]) else { return nil }
        return BandwidthLimit(kbps: kbps,
                              source: string(root["source"]),
                              expiresAt: string(root["expires_at"]))
    }

    // MARK: - Capabilities

    static func decodeCapabilities(_ data: Data) throws -> PlaybackCapabilities {
        let root = try object(from: data)
        // The protocol-v3 capability document uses `enabled`; the v2 envelope
        // adds `installation_id`, `revision` and can answer `not_configured`,
        // so all three are optional here.
        let notConfigured = string(root["state"]) == "not_configured"
        return PlaybackCapabilities(
            installationID: string(root["installation_id"]) ?? "",
            revision: string(root["revision"]),
            state: string(root["state"]),
            isAllowed: (bool(root["allowed"]) ?? bool(root["enabled"]) ?? false) && !notConfigured,
            protocolVersions: array(root["protocol_versions"]).compactMap(integer),
            features: Set(array(root["features"]).compactMap(string)),
            deliveries: Set(array(root["deliveries"]).compactMap(string)),
            bandwidthProbeURL: string(root["bandwidth_probe_url"]),
            bandwidthProbeTargetKbps: integer(root["bandwidth_probe_target_kbps"]),
            bandwidthProbeAutomatic: bool(root["bandwidth_probe_automatic"]) ?? true,
            bandwidthProbeMaxAgeSeconds: integer(root["bandwidth_probe_max_age_seconds"]))
    }

    // MARK: - Small readers

    /// JSON numbers arrive as `NSNumber`, booleans included, so each numeric
    /// read rejects booleans explicitly rather than letting `true` become `1`.
    private static func isBoolean(_ value: Any) -> Bool {
        guard let number = value as? NSNumber else { return false }
        return CFGetTypeID(number) == CFBooleanGetTypeID()
    }

    static func number(_ value: Any?) -> Double? {
        guard let value, !isBoolean(value) else { return nil }
        if let double = value as? Double { return double }
        if let number = value as? NSNumber { return number.doubleValue }
        if let string = value as? String { return Double(string) }
        return nil
    }

    /// Nil for a number no `Int` can hold, which JSON and `Double("nan")` allow.
    static func integer(_ value: Any?) -> Int? {
        number(value).flatMap { Int(exactly: $0.rounded()) }
    }

    private static func bool(_ value: Any?) -> Bool? {
        guard let value else { return nil }
        if let number = value as? NSNumber, isBoolean(number) { return number.boolValue }
        return value as? Bool
    }

    private static func string(_ value: Any?) -> String? {
        value as? String
    }

    private static func dictionary(_ value: Any?) -> [String: Any]? {
        value as? [String: Any]
    }

    private static func array(_ value: Any?) -> [Any] {
        value as? [Any] ?? []
    }

    private static func strings(_ value: Any?) -> [String: String] {
        (dictionary(value) ?? [:]).compactMapValues(string)
    }

    private static func object(from data: Data) throws -> [String: Any] {
        let decoded = try JSONSerialization.jsonObject(with: data)
        guard let root = decoded as? [String: Any] else {
            throw PlaybackContractError.notAnObject
        }
        return root
    }

    private static func requireObject(_ value: Any?, named name: String) throws -> [String: Any] {
        guard let object = dictionary(value) else { throw PlaybackContractError.missing(name) }
        return object
    }

    /// A plan's media is on the server or an http(s) origin it names. The
    /// engine also opens files and FFmpeg's own protocols, which only a local
    /// download may use, and downloads never come through this decoder.
    private static func requireMediaURL(_ value: Any?) throws -> String {
        let text = try requireString(value)
        if let scheme = URLComponents(string: text)?.scheme?.lowercased() {
            guard scheme == "https" || scheme == "http" else { throw PlaybackContractError.unsupportedMediaURL }
        }
        return text
    }

    private static func requireString(_ value: Any?) throws -> String {
        guard let text = string(value) else { throw PlaybackContractError.missing("string member") }
        return text
    }
}

nonisolated enum PlaybackContractError: Error, Equatable {
    case notAnObject
    case missing(String)
    case unknownOutcome(String)
    case unsupportedMediaURL
}
