/// Silo v3 §3 allows the original-file executor to resolve presentation
/// after delivery. Server-packaged streams still use the measured output.
nonisolated enum LocalHDRPlayback: Equatable {
    case standard, automaticToneMapping, baseLayer, unsupported

    static let compatibilityIDs = [1, 4] // PQ and HLG
    /// Codecs whose independent HDR presentation Astrid has verified. A
    /// decoder entry alone is not enough: AV1, VP9 and H.264 stay out until
    /// their presenter paths are measured end to end.
    static let managedRangeCodecs = ["hevc"]

    /// The canonical codec name shared by the watch document and the plan's
    /// `source.video_codec`, or nil when HDR cannot be managed locally for it.
    static func managedRangeCodec(for codec: String) -> String? {
        let normalized = codec.lowercased()
        let canonical = switch normalized {
        case "h265", "h.265": "hevc"
        default: normalized
        }
        return managedRangeCodecs.contains(canonical) ? canonical : nil
    }

    /// The delivery-scoped claim for a verified codec on servers advertising
    /// `codec_managed_dynamic_range_v1`.
    static func managedRangeClaim(for codec: String) -> String? {
        guard let codec = managedRangeCodec(for: codec) else { return nil }
        return "client_managed_dynamic_range_\(codec)_v1"
    }

    static func supports(container: String, codec: String) -> Bool {
        ["mkv", "matroska", "mp4", "mov", "m4v"].contains(container.lowercased())
            && managedRangeCodec(for: codec) != nil
    }

    static func resolve(reason: String, source: MediaSource?) -> Self {
        let managed = reason == "client_managed_dynamic_range"
        guard managed || reason == "client_dv8_base_layer" else { return .standard }
        guard let source, supports(container: source.container ?? "", codec: source.videoCodec ?? "") else {
            return .unsupported
        }
        switch source.dynamicRange {
        case "hdr10", "hdr10_plus", "hlg":
            return managed ? .automaticToneMapping : .unsupported
        case "dolby_vision":
            // Profile 5 cannot be presented as ordinary HEVC. Require
            // evidence of a compatible base layer before discarding metadata.
            guard source.baseLayerProven, source.dolbyVisionProfile == 8,
                  source.enhancementLayer == "none",
                  let id = source.baseLayerCompatibilityID, compatibilityIDs.contains(id) else {
                return .unsupported
            }
            return .baseLayer
        default:
            return .unsupported
        }
    }
}

nonisolated extension PlaybackPlan {
    var localHDRPlayback: LocalHDRPlayback {
        LocalHDRPlayback.resolve(reason: decisionReason, source: source)
    }
}
