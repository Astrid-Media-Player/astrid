//
//  PlaybackLog+Route.swift
//  Astrid
//

import Foundation
import OSLog

/// The route facts a plan carries, logged where a failure can be followed.
nonisolated extension PlaybackLog {
    /// The playback method and adaptation facts the server returned, so the
    /// log answers "did this actually direct-play, and if not, why" without a
    /// debugger. Values only — never a URL's signed token.
    static func logRoute(_ plan: PlaybackPlan) {
        let method = plan.playbackMethod?.effective ?? plan.playbackMode.rawValue
        let outputProtocol = plan.playbackMethod?.outputProtocol ?? plan.stream.protocolName ?? "-"
        let outputContainer = plan.playbackMethod?.outputContainer ?? plan.stream.container ?? "-"
        let reasons = plan.adaptationReasons.isEmpty
            ? plan.decisionReason
            : plan.adaptationReasons.joined(separator: ",")
        lifecycle.debug(
            """
            Route: method=\(method, privacy: .public) \
            delivery=\(plan.delivery.rawValue, privacy: .public) \
            output_protocol=\(outputProtocol, privacy: .public) \
            output_container=\(outputContainer, privacy: .public) \
            reasons=\(reasons, privacy: .public)
            """)
        let sourceWidth = plan.source?.width ?? 0
        let sourceHeight = plan.source?.height ?? 0
        let outputWidth = plan.effectiveRecipe?.width ?? 0
        let outputHeight = plan.effectiveRecipe?.height ?? 0
        let sourceSize = "\(sourceWidth)x\(sourceHeight)"
        let outputSize = "\(outputWidth)x\(outputHeight)"
        let videoCodec = plan.effectiveRecipe?.videoCodec ?? plan.source?.videoCodec ?? "-"
        let audioCodec = plan.effectiveRecipe?.audioCodec ?? "-"
        lifecycle.debug(
            """
            Video: source=\(sourceSize, privacy: .public) output=\(outputSize, privacy: .public) \
            codec=\(videoCodec, privacy: .public) audio=\(audioCodec, privacy: .public)
            """)
    }

}
