/// Silo v3 §3 allows the original-file executor to resolve presentation
/// after delivery. Server-packaged streams still use the measured output.
nonisolated enum LocalHDRPlayback: Equatable {
    case standard, automaticToneMapping, baseLayer, unsupported

    static let compatibilityIDs = [1, 4] // PQ and HLG

    static func supports(container: String, codec: String) -> Bool {
        ["mkv", "matroska", "mp4", "mov", "m4v"].contains(container.lowercased())
            && ["hevc", "h265", "h.265"].contains(codec.lowercased())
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
