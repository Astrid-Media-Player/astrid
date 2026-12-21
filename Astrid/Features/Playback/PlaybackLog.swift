//
//  PlaybackLog.swift
//  Astrid
//

import AppKit
import Foundation
import OSLog

/// Playback events omit addresses, session identifiers, and free-form failure details.
nonisolated enum PlaybackLog {
    /// One subsystem for every playback category, so a single log filter shows
    /// the whole lifecycle in order.
    private static let subsystem = "com.astrid.playback"

    static let lifecycle = Logger(subsystem: subsystem, category: "lifecycle")
    static let api = Logger(subsystem: subsystem, category: "api")
    private static let engine = Logger(subsystem: subsystem, category: "engine")
    private static let policy = Logger(subsystem: subsystem, category: "recovery")

    // MARK: - Preparing to play

    static func prepareStarted(itemID: String, server: URL) {
        lifecycle.debug("Preparing playback")
    }

    static func watchState(_ watch: WatchState) {
        lifecycle.debug("Watch state: \(watch.versions.count, privacy: .public) version(s)")
    }

    static func watchStateFailed(itemID: String, scope: ProfileScope, error: Error) {
        AstridDiagnosticIssueLog.shared.record(.playbackPreparationFailure)
        lifecycle.error("Watch state refused, profile token attached: \(scope.profileToken != nil, privacy: .public)")
    }

    static func prepareFailed(_ error: Error) {
        AstridDiagnosticIssueLog.shared.record(.playbackPreparationFailure)
        lifecycle.error("Prepare failed")
    }

    // MARK: - The plan

    /// Everything that decides whether the player can open the stream.
    static func planAdopted(_ plan: PlaybackPlan, mediaURL: URL) {
        let timeline = plan.timeline
        lifecycle.debug("Plan adopted: \(plan.delivery.rawValue, privacy: .public)")
        let windowStart = timeline.seekWindowStartSeconds.map { String($0) } ?? "-"
        let windowEnd = timeline.seekWindowEndSeconds.map { String($0) } ?? "open"
        lifecycle.debug(
            """
            Timeline: start=\(timeline.sourceStartSeconds, privacy: .public) \
            origin=\(timeline.streamOriginSeconds, privacy: .public) \
            playerStart=\(timeline.playerStartSeconds, privacy: .public) \
            offset=\(timeline.timelineOffsetSeconds, privacy: .public) \
            seekable=\(timeline.canSeekAnywhere, privacy: .public) \
            window=[\(windowStart, privacy: .public)…\(windowEnd, privacy: .public)]
            """)
        if let source = plan.source {
            let container = source.container ?? "-"
            let codec = source.videoCodec ?? "-"
            let width = source.width ?? 0
            let height = source.height ?? 0
            let duration = source.durationSeconds.map { String($0) } ?? "unknown"
            let size = "\(width)x\(height)"
            lifecycle.debug(
                "Source: \(container, privacy: .public) \(codec, privacy: .public) \(size, privacy: .public)")
            lifecycle.debug("Duration: \(duration, privacy: .public)")
        } else {
            lifecycle.debug("Source: no descriptor, runtime unknown")
        }
        if !plan.degradationWarnings.isEmpty {
            let names = plan.degradationWarnings.map(degradationName).joined(separator: ", ")
            lifecycle.debug("Degradations: \(names, privacy: .public)")
        }
        let subtitleMode = String(describing: plan.subtitle.mode)
        let inventoryCount = plan.subtitle.inventory.count
        lifecycle.debug(
            "Subtitles: mode=\(subtitleMode, privacy: .public) count=\(inventoryCount, privacy: .public)")
        lifecycle.debug("Subtitle selected: \(plan.subtitle.trackID != nil, privacy: .public)")
        logRoute(plan)
    }

    private static func degradationName(_ warning: DegradationWarning) -> String {
        switch warning {
        case .hdrRangeAssumedHDR10: "hdr_range_assumed_hdr10"
        case .dolbyVisionRemoved: "dolby_vision_removed"
        case .hdrToneMapped: "hdr_tone_mapped"
        case .audioConverted: "audio_converted"
        case .subtitleBurnIn: "subtitle_burn_in"
        case .evidenceInsufficientForDirect: "evidence_insufficient_for_direct"
        case .audioTrackUnavailable: "audio_track_unavailable"
        case .subtitleTrackUnavailable: "subtitle_track_unavailable"
        case .other: "other"
        }
    }

    /// A plan presented for a particular phase of the session (`start`,
    /// `replan`, `new attempt`), so the log shows which decision was in force.
    static func sessionPlan(_ plan: PlaybackPlan, stage: String) {
        lifecycle.debug("Session plan received")
    }

    static func planReady() {
        engine.debug("Engine item ready")
    }

    static func engineWait(reason: String?, rebuffering: Bool) {
        let kind = rebuffering ? "rebuffering" : "buffering"
        engine.debug("Engine \(kind, privacy: .public)")
    }

    static func engineStalled() {
        engine.debug("Engine stalled: playbackStalledNotification")
    }

    static func engineFault(_ fault: EngineFault, message: String?, beforeFirstFrame: Bool, action: PlaybackRecoveryAction) {
        AstridDiagnosticIssueLog.shared.record(fault == .lostStream ? .playbackStreamLost : .playbackLoadFailure)
        engine.error("Engine fault, before first frame: \(beforeFirstFrame, privacy: .public)")
    }

    static func replanAdoptedInPlace(_ operation: ReplanOperation) {
        policy.debug("Replan adopted in place: \(operation.rawValue, privacy: .public)")
    }

    static func reconnectStarted(position: Double?) {
        let positionText = position.map { String($0) } ?? "unknown"
        policy.debug("Reconnect cycle started at \(positionText, privacy: .public)")
    }

    static func reconnectAttempt(_ attempt: Int, operation: ReplanOperation, position: Double?) {
        let positionText = position.map { String($0) } ?? "unknown"
        policy.debug(
            "Reconnect attempt \(attempt, privacy: .public): \(operation.rawValue, privacy: .public) at \(positionText, privacy: .public)")
    }

    static func ended() {
        lifecycle.debug("Playback reached the end of the media")
    }

    static func outputChanged(screen: NSScreen?) {
        let hdr = screen.map { "\($0.maximumPotentialExtendedDynamicRangeColorComponentValue)" } ?? "unknown"
        lifecycle.debug("Output changed: screen HDR headroom=\(hdr, privacy: .public)")
    }

    static func subtitleLoaded(cues: Int) {
        engine.debug("Subtitle artifact loaded: \(cues, privacy: .public) cue(s)")
    }

    // MARK: - Subtitle browsing

    static func subtitleBrowseReplanRequested(storedSubtitleID: String) {
        lifecycle.debug("Subtitle browse: replan to select stored subtitle")
    }

    static func subtitleBrowseActivated(storedSubtitleID: String, language: String, trackID: String) {
        lifecycle.debug("Subtitle browse: activated stored subtitle")
    }

    static func subtitleBrowseActivationFailed(_ message: String) {
        AstridDiagnosticIssueLog.shared.record(.playbackSubtitleFailure)
        lifecycle.error("Subtitle browse: activation failed")
    }

    static func subtitlePreferenceFailed() {
        AstridDiagnosticIssueLog.shared.record(.playbackSubtitleFailure)
        api.error("Could not save the series subtitle preference")
    }

    static func subtitleFailed(_ error: Error) {
        AstridDiagnosticIssueLog.shared.record(.playbackSubtitleFailure)
        engine.error("Subtitle artifact failed")
    }

    static func progressFailed(_ error: PlaybackTransportError) {
        AstridDiagnosticIssueLog.shared.record(.playbackProgressFailure)
        api.error("Progress failed")
    }

    static func terminal(_ terminal: PlaybackTerminal) {
        AstridDiagnosticIssueLog.shared.record(.playbackUnavailable)
        lifecycle.error("Playback refused, retryable: \(terminal.isRetryable, privacy: .public)")
    }

    static func mediaURLUnresolved(_ raw: String) {
        AstridDiagnosticIssueLog.shared.record(.playbackLoadFailure)
        lifecycle.error("Media URL could not be resolved")
    }

    // MARK: - The API

    static func request(_ method: String, path: String) {
        api.debug("\(method, privacy: .public)")
    }

    static func refusal(
        _ method: String,
        path: String,
        status: Int,
        problemType: String?,
        detail: String?
    ) {
        api.error("\(method, privacy: .public) refused with HTTP \(status, privacy: .public)")
    }

    static func transportFailure(_ method: String, path: String, error: Error) {
        api.error(
            "\(method, privacy: .public) failed")
    }

    static func requestBuilt(
        _ method: String,
        path: String,
        headers: AttachedHeaders,
        body: [String: Any]?
    ) {
        api.debug("Bearer attached: \(headers.hasBearer, privacy: .public), profile token: \(headers.hasProfileToken, privacy: .public)")
    }

    /// Which credential headers a request carried. Never their contents.
    struct AttachedHeaders: Sendable {
        let hasBearer: Bool
        /// `none` when no profile was named, so an empty header is visible.
        let profile: String
        let hasProfileToken: Bool
    }

    static func capabilities(_ capabilities: PlaybackCapabilities) {
        let supportsV3 = capabilities.supportsProtocolV3
        let available = capabilities.isAvailable
        let featureCount = capabilities.features.count
        api.debug(
            "Capabilities: v3=\(supportsV3, privacy: .public)")
        api.debug(
            "Capabilities: available=\(available, privacy: .public) features=\(featureCount, privacy: .public)")
        api.debug("Capabilities deliveries: \(capabilities.deliveries.count, privacy: .public)")
    }

    static func progress(_ receipt: ProgressReceipt, sequence: Int64, paused: Bool) {
        // Heartbeats are frequent; keeping them at debug keeps the log readable
        // while still showing a session that stops being acknowledged.
        let outcome = switch receipt {
        case .applied: "applied"
        case .staleSample: "stale"
        case .replayed: "replayed"
        }
        api.debug(
            "Progress seq=\(sequence, privacy: .public) paused=\(paused, privacy: .public) -> \(outcome, privacy: .public)")
    }

    static func stop(_ receipt: StopReceipt) {
        lifecycle.debug("Stop: outcome=\(receipt.outcome, privacy: .public)")
    }

    // MARK: - The engine

    static func engineLoaded(delivery: PlaybackDelivery) {
        engine.debug("Engine loaded plan, delivery=\(delivery.rawValue, privacy: .public)")
    }

    static func engineReady() {
        engine.debug("Engine ready")
    }

    static func engineLoadFailed(_ error: Error) {
        AstridDiagnosticIssueLog.shared.record(.playbackLoadFailure)
        engine.error("Engine could not load the item")
    }

    /// Which engine received a plan, and the source container that chose it:
    /// `avfoundation` for the AVPlayer path, `aether` for the FFmpeg-backed
    /// engine that opens Matroska and other containers AVFoundation cannot.
    static func engineRouted(engine engineName: String, container: String) {
        engine.debug("Engine routed: \(engineName, privacy: .public) container=\(container, privacy: .public)")
    }

    static func aetherUnavailable(_ error: Error) {
        AstridDiagnosticIssueLog.shared.record(.playbackEngineUnavailable)
        engine.error("Aether playback engine unavailable")
    }

    /// Engine state changes, at the point they happen, so a stall is visible as
    /// a transition rather than an absence.
    static func engineEvent(_ event: PlaybackEngineEvent) {
        switch event {
        case .preparing, .ready, .firstFrame, .playing, .paused, .resumed, .ended,
             .seeking, .seeked, .stalled, .buffering, .rebuffering:
            let name = String(describing: event).split(separator: "(").first.map(String.init) ?? "?"
            engine.debug("Engine event: \(name, privacy: .public)")
        case .bufferLevel(let ahead, let empty):
            // Buffered depth changes often; only an empty/non-empty transition
            // and a coarse step are worth a line.
            let seconds = ahead.map { String(format: "%.1f", $0) } ?? "unknown"
            engine.debug("Engine buffer: ahead=\(seconds, privacy: .public)s empty=\(empty, privacy: .public)")
        case .failed(_, let beforeFirstFrame, _):
            engine.error("Engine failed, before first frame: \(beforeFirstFrame, privacy: .public)")
        case .position(let seconds):
            // Positions are frequent; only a whole-second change is worth a
            // line, so a position line still marks progress without flooding.
            guard seconds.truncatingRemainder(dividingBy: 30) < 0.5 else { return }
            engine.debug("Engine event: position \(seconds, privacy: .public)s")
        case .subtitleSelection(let track):
            engine.debug("Engine event: subtitle selection \(track != nil, privacy: .public)")
        }
    }

    // MARK: - Recovery

    static func fault(_ fault: PlaybackFault, action: PlaybackRecoveryAction) {
        let describedFault = String(describing: fault)
        let describedAction = String(describing: action)
        policy.debug(
            "Fault \(describedFault, privacy: .public) -> \(describedAction, privacy: .public)")
    }

    static func replanRequested(_ operation: ReplanOperation, quality: String?) {
        let qualityLabel = quality ?? "-"
        policy.debug(
            "Replan: \(operation.rawValue, privacy: .public) quality=\(qualityLabel, privacy: .public)")
    }

    /// A stall-driven downshift, with the evidence the server will record.
    static func downshift(targetKbps: Int, deliveredKbps: Int) {
        policy.debug(
            "Downshift: target=\(targetKbps, privacy: .public) from delivered=\(deliveredKbps, privacy: .public)")
    }

    static func replanFailed(_ error: Error) {
        AstridDiagnosticIssueLog.shared.record(.playbackReplanFailure)
        policy.error("Replan failed")
    }

    // MARK: - Description

    static func describe(url: URL) -> String {
        url.scheme?.lowercased() == "https" ? "HTTPS media" : "Media"
    }
}

extension PlaybackLog {
    /// What `GET /playback/connection` says this device has on the connection:
    /// the learned limit, the probe, the playback sample and the Auto budget.
    /// Never any credential; kbps figures and timestamps only.
    static func connection(_ connection: PlaybackConnection) {
        let kind = connection.connection
        let limit = connection.learnedLimit.map { "\($0.kbps) kbps until \($0.expiresAt)" } ?? "none"
        let probe = connection.probe.map {
            let flags = "lowerBound=\($0.lowerBound) transport=\($0.transport ?? "-")"
            return "\($0.kbps) kbps \(flags) at \($0.measuredAt)"
        } ?? "none"
        let sample = connection.playbackSample.map { "\($0.kbps) kbps at \($0.measuredAt)" } ?? "none"
        let budget = connection.autoBudgetKbps.map(String.init) ?? "none"
        let retest = connection.retestAfter ?? "none"
        api.debug(
            """
            Connection: kind=\(kind, privacy: .public) learned_limit=\(limit, privacy: .public) \
            probe=\(probe, privacy: .public) playback_sample=\(sample, privacy: .public) \
            auto_budget_kbps=\(budget, privacy: .public) retest_after=\(retest, privacy: .public)
            """)
    }

    static func learnedLimitReset() {
        lifecycle.debug("Learned limit cleared on the server for this connection")
    }

    static func learnedLimitPresent(kbps: Int, expiresAt: String) {
        let policy = Self.policy
        policy.notice(
            "Learned limit on this device and connection: \(kbps, privacy: .public) kbps until \(expiresAt, privacy: .public)")
    }

    static func connectionFailed(_ error: Error) {
        api.debug("Connection read failed")
    }

    static func bandwidthLimitApplied(kbps: Int, source: String, expiresAt: String) {
        let policy = Self.policy
        policy.notice(
            "Plan carries a learned bandwidth limit: \(kbps, privacy: .public) kbps source=\(source, privacy: .public)")
    }

    /// One plan's `plan_summary`, with the keys the server learns from.
    static func planSummary(diagnostics: [String: String], adoption: UInt64) {
        let played = diagnostics["played_ms"] ?? "-"
        let stalls = diagnostics["stall_count"] ?? "-"
        let stallTotal = diagnostics["stall_total_ms"] ?? "-"
        let action = diagnostics["buffering_action"] ?? "-"
        let throughput = diagnostics["throughput_kbps"] ?? "omitted"
        let clean = diagnostics["clean_played_ms"] ?? "omitted"
        let headroom = diagnostics["headroom_kbps"] ?? "omitted"
        let summary = "played_ms=\(played) stalls=\(stalls) stall_total_ms=\(stallTotal)"
        let delivery = "action=\(action) throughput_kbps=\(throughput)"
        let recovery = "clean_played_ms=\(clean) headroom_kbps=\(headroom)"
        let line = "Plan summary (#\(adoption)): \(summary) \(delivery) \(recovery)"
        policy.debug("\(line, privacy: .public)")
    }

    static func probe(_ message: String) {
        api.debug("Bandwidth probe")
    }

    static func probeReported(_ result: BandwidthProbeResult) {
        let lower = result.lowerBound
        let manual = result.manual
        let transport = result.transport
        api.debug(
            """
            Bandwidth probe reported: \(result.kbps, privacy: .public) kbps bytes=\(result.bytes, privacy: .public) \
            ms=\(result.durationMilliseconds, privacy: .public) lowerBound=\(lower, privacy: .public) \
            manual=\(manual, privacy: .public) transport=\(transport, privacy: .public)
            """)
    }

    /// A buffering-quality decision: a trigger that lowered, with or without
    /// link evidence, and the estimate it sent.
    static func bufferingLowering(operation: String, estimateKbps: Int, observedKbps: Int?, stallSeconds: Double) {
        let observed = observedKbps.map(String.init) ?? "none"
        let seconds = String(format: "%.2f", stallSeconds)
        let line = "Buffering trigger (\(operation)): estimate=\(estimateKbps) observed=\(observed) stall=\(seconds)s"
        policy.debug("\(line, privacy: .public)")
    }
}
