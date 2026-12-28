//
//  PlaybackOutputProbe.swift
//  Astrid
//

import AppKit
import AVFoundation
import Foundation

/// The display the player will actually be on, as the protocol wants it.
///
/// Native HDR presentation is decided against the *output*, not the decoder
/// (protocol §3): `hdr_details` is decoder ∩ display, and `display` records the
/// raw panel facts with an evidence tier so the server can tell a confirmed SDR
/// panel from a failed probe.
///
/// The format claim needs two answers. `AVPlayer.eligibleForHDRPlayback` says
/// the Mac can present HDR on some display, but not which one. EDR headroom says
/// this display can get brighter, but not which HDR formats it accepts. Either
/// alone would let the planner promise HDR that this display cannot present.
nonisolated struct PlaybackOutputProbe: Equatable, Sendable {
    /// Extended dynamic range headroom the panel reports. `1.0` is no headroom
    /// at all: a confirmed SDR panel.
    let maximumEDR: Double
    /// The maximum the panel can reach for HDR content.
    let maximumPotentialEDR: Double
    let referenceEDR: Double
    /// A stable identity for the panel, so an output change is detectable.
    let displayID: String?
    /// Whether AVFoundation reports that this machine can present HDR here.
    /// `nil` means the platform could not be asked.
    let isEligibleForHDRPlayback: Bool?

    /// Whether the panel can present extended dynamic range at all.
    var hasExtendedDynamicRange: Bool { maximumPotentialEDR > 1.0 }

    /// The evidence tier for `display.hdr_evidence` (§3).
    var evidence: HDRDisplayEvidence {
        guard displayID != nil, isEligibleForHDRPlayback != nil else { return .unknown }
        return .exact
    }

    init(
        maximumEDR: Double,
        maximumPotentialEDR: Double,
        referenceEDR: Double,
        displayID: String?,
        isEligibleForHDRPlayback: Bool? = nil
    ) {
        self.maximumEDR = maximumEDR
        self.maximumPotentialEDR = maximumPotentialEDR
        self.referenceEDR = referenceEDR
        self.displayID = displayID
        self.isEligibleForHDRPlayback = isEligibleForHDRPlayback
    }

    /// Measures a screen. Read once the player is on its display, so the answer
    /// belongs to the panel the person is watching.
    @MainActor
    static func measure(_ screen: NSScreen?) -> PlaybackOutputProbe {
        guard let screen else {
            // No display: the honest answer is that nothing is known.
            return PlaybackOutputProbe(maximumEDR: 0, maximumPotentialEDR: 0,
                                       referenceEDR: 0, displayID: nil,
                                       isEligibleForHDRPlayback: nil)
        }
        let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber
        return PlaybackOutputProbe(
            maximumEDR: Double(screen.maximumExtendedDynamicRangeColorComponentValue),
            maximumPotentialEDR: Double(screen.maximumPotentialExtendedDynamicRangeColorComponentValue),
            referenceEDR: Double(screen.maximumReferenceExtendedDynamicRangeColorComponentValue),
            displayID: number.map { $0.stringValue },
            isEligibleForHDRPlayback: AVPlayer.eligibleForHDRPlayback)
    }

    /// What to send for a decoder on this panel.
    ///
    /// When the platform confirms HDR playback is available, the format claim
    /// is the decoder's ∩ the output's: HEVC 10-bit is the only hardware HDR
    /// decoder AVFoundation exposes on this Mac, so HDR10 and HLG are claimed
    /// alongside it. Dolby Vision is not claimed: `AVPlayer` on this Mac does
    /// not report native Dolby Vision output support and the engine does not
    /// strip or convert DV metadata (`effectiveForHDR` alone is not evidence of
    /// a DV decoder). On an SDR output (or a failed probe) the honest answer is
    /// an explicit no, which the server uses to tone-map rather than promise
    /// HDR a panel cannot show.
    func output(decoder: DecodeCapabilities) -> PlaybackOutput {
        guard let eligible = isEligibleForHDRPlayback else {
            // The platform could not be asked: claim nothing.
            return PlaybackOutput(hdrDetails: nil, display: nil)
        }
        let supportsTenBitHEVC = decoder.videoDecodeEntries.contains {
            $0.codec == "hevc" && $0.bitDepths.contains(10)
        }
        // Eligibility covers every display attached to the Mac. Headroom says
        // whether this one can go beyond SDR.
        let supportsHDR = eligible && hasExtendedDynamicRange && supportsTenBitHEVC
        let details = HDRDetails(hdr10: supportsHDR, hlg: supportsHDR)
        // The display record is sent only with a confirmed panel: an exact
        // record is a real measurement, never inferred from headroom.
        let display: DisplayEvidence? = displayID.map { id in
            DisplayEvidence(hdrEvidence: .exact, hdrTypes: details, displayID: id)
        }
        return PlaybackOutput(hdrDetails: details, display: display)
    }
}

/// The parts of `client_playback_context.output` Astrid can honestly populate.
nonisolated struct PlaybackOutput: Equatable, Sendable {
    let hdrDetails: HDRDetails?
    let display: DisplayEvidence?
}

nonisolated enum HDRDisplayEvidence: String, Sendable {
    /// The platform answered. An empty HDR set is then a confirmed SDR panel.
    case exact
    /// It could not: no display, unsupported API, or a probe failure.
    case unknown
}

/// `output.display` (§3).
nonisolated struct DisplayEvidence: Equatable, Sendable {
    let hdrEvidence: HDRDisplayEvidence
    let hdrTypes: HDRDetails
    let displayID: String?

    func encoded() -> [String: Any] {
        var body: [String: Any] = [
            "hdr_evidence": hdrEvidence.rawValue,
            "hdr_types": hdrTypes.encoded()
        ]
        if let displayID { body["display_id"] = displayID }
        return body
    }
}
