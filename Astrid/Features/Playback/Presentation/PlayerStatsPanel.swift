import AppKit
import SwiftUI

struct PlayerStatsPanel: View {
    let model: PlayerModel
    let surface: PlaybackEngineRouter.Surface
    let close: () -> Void

    @State private var origin = CGPoint.zero
    @State private var panelSize = CGSize.zero
    @GestureState private var drag = CGSize.zero
    @State private var toast: PlaybackNotice?
    @State private var copyCount = 0

    var body: some View {
        GeometryReader { geometry in
            let start = Self.clamp(origin, panel: panelSize, bounds: geometry.size)
            let point = Self.clamp(CGPoint(x: start.x + drag.width, y: start.y + drag.height),
                                   panel: panelSize, bounds: geometry.size)
            panel(start: start, bounds: geometry.size)
                .onGeometryChange(for: CGSize.self) { $0.size } action: { panelSize = $0 }
                .offset(x: point.x, y: point.y)
        }
    }

    static func clamp(_ point: CGPoint, panel: CGSize, bounds: CGSize) -> CGPoint {
        CGPoint(x: max(0, min(point.x, bounds.width - panel.width)),
                y: max(0, min(point.y, bounds.height - panel.height)))
    }

    private func panel(start: CGPoint, bounds: CGSize) -> some View {
        VStack(spacing: 8) {
            HStack {
                Text(verbatim: L10n.string("Playback stats"))
                    .font(.headline)
                    .frame(maxWidth: .infinity, minHeight: 24, alignment: .leading)
                    .contentShape(.rect)
                    .help(L10n.string("Drag to move playback stats"))
                    .gesture(DragGesture(coordinateSpace: .global)
                        .updating($drag) { value, state, _ in state = value.translation }
                        .onEnded { value in
                            let end = CGPoint(x: start.x + value.translation.width,
                                              y: start.y + value.translation.height)
                            origin = Self.clamp(end, panel: panelSize, bounds: bounds)
                        })
                Button(L10n.string("Copy"), action: copyStats)
                    .buttonStyle(PlayerTextLinkButtonStyle())
                Button(action: close) {
                    PhosphorIcon(name: .xmark)
                        .frame(width: 14, height: 14)
                        .frame(width: 24, height: 24)
                        .contentShape(.rect)
                }
                .buttonStyle(MiniPlayerIconStyle())
                .help(L10n.string("Hide playback stats"))
                .accessibilityLabel(L10n.string("Hide playback stats"))
            }
            Divider()
            let entries = stats
            ViewThatFits(in: .vertical) {
                rows(entries).fixedSize(horizontal: false, vertical: true)
                ScrollView { rows(entries) }
            }
        }
        .padding(14)
        .frame(width: 320)
        .foregroundStyle(.white)
        .background(.black.opacity(0.82), in: .rect(cornerRadius: 14))
        .overlay(alignment: .bottom) {
            if let toast {
                PlayerNoticeBar(notice: toast, dismiss: { self.toast = nil })
                    .padding(8)
            }
        }
        .task(id: copyCount) {
            guard toast?.kind == .success, let duration = NotificationTone.success.durationMS else { return }
            try? await Task.sleep(for: .milliseconds(duration))
            if !Task.isCancelled { toast = nil }
        }
        .accessibilityIdentifier("player-stats")
    }

    struct Entry: Identifiable {
        let id: String
        let value: String
        var label: String { L10n.string(id) }
    }

    var stats: [Entry] {
        var entries = [Entry]()
        func row(_ key: String, _ value: String?) {
            if let value, !value.isEmpty { entries.append(Entry(id: key, value: value)) }
        }
        row("Playback status", model.stage.statsLabel)
        if let plan = model.plan {
            row("Engine", surface == .aether ? "AetherEngine" : "AVPlayer")
            if surface == .aether, let local = model.localPlayback {
                row("Video decoder", local.videoDecoder)
                row("Audio processing", local.audioPipeline)
                if let rate = local.frameRate, rate.isFinite, rate > 0 {
                    row("Frame rate", rate.formatted(.number.precision(.fractionLength(0...3)))
                        + (local.interlaced ? "i" : "") + " fps")
                }
                if local.delaySteps != 0 { row("Audio delay", AstridPlayerMenu.delayLabel(local.audioDelay)) }
            }
            row("Delivery", plan.delivery.statsLabel)
            row("Container", plan.stream.container?.uppercased())
            row("Source", PlayerStatsPanel.picture(plan.source))
            if let recipe = plan.effectiveRecipe {
                row("Picture", Self.picture(recipe))
                row("Sound", recipe.audioCodec?.uppercased())
            }
        }
        var position = PlayerControls.clock(model.positionSeconds)
        if let duration = model.scrubbableDuration, duration.isFinite, duration > 0 {
            position += " / " + PlayerControls.clock(duration)
        }
        row("Playback Position", position)
        row("Volume", model.audibleVolume.formatted(.percent.precision(.fractionLength(0))))
        row("Playback rate", "\(model.speed.formatted())×")
        if let ahead = model.bufferedAheadSeconds, ahead.isFinite, ahead >= 0 {
            row("Forward buffer", "\(ahead.formatted(.number.precision(.fractionLength(1)))) s")
        }
        return entries
    }

    var clipboardText: String {
        stats.map { "\($0.label): \($0.value)" }.joined(separator: "\n")
    }

    private func copyStats() {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        let copied = pasteboard.setString(clipboardText, forType: .string)
        toast = PlaybackNotice(kind: copied ? .success : .failure,
                               message: copied ? L10n.string("The playback stats have been copied.")
                                   : L10n.string("Could not copy the playback stats."))
        copyCount += 1
    }

    private func rows(_ entries: [Entry]) -> some View {
        VStack(spacing: 7) {
            ForEach(entries) { entry in
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Text(verbatim: entry.label)
                        .foregroundStyle(.white.opacity(0.7))
                    Spacer(minLength: 0)
                    Text(verbatim: entry.value)
                        .multilineTextAlignment(.trailing)
                        .lineLimit(3)
                }
                .accessibilityElement(children: .combine)
            }
        }
        .font(.system(size: 12))
        .monospacedDigit()
    }

    static func picture(_ source: MediaSource?) -> String {
        picture(codec: source?.videoCodec, width: source?.width, height: source?.height,
                range: source?.dynamicRange, bitrate: source?.bitrateKbps)
    }

    static func picture(_ recipe: EffectiveRecipe) -> String {
        picture(codec: recipe.videoCodec, width: recipe.width, height: recipe.height,
                range: recipe.dynamicRange, bitrate: recipe.bitrateKbps)
    }

    private static func picture(codec: String?, width: Int?, height: Int?, range: String?, bitrate: Int?) -> String {
        var parts = [String]()
        if let codec, !codec.isEmpty { parts.append(codec.uppercased()) }
        if let width, let height, width > 0, height > 0 { parts.append("\(width)×\(height)") }
        if let range, !range.isEmpty { parts.append(range.uppercased()) }
        if let bitrate, bitrate > 0 { parts.append("\(bitrate) kbps") }
        return parts.joined(separator: " · ")
    }
}

private extension PlaybackDelivery {
    var statsLabel: String {
        switch self {
        case .originalHTTP: L10n.string("Original HTTP")
        case .remuxProgressive: L10n.string("Server Remux")
        case .remuxHLS: L10n.string("Server Remux HLS")
        case .transcodeHLS: L10n.string("Server Transcode HLS")
        case .unrecognised: "—"
        }
    }
}

private extension PlayerModel.Stage {
    var statsLabel: String {
        switch self {
        case .seeking: L10n.string("Seeking")
        case .reconnecting: L10n.string("Reconnecting")
        case .playing: L10n.string("Playing")
        case .paused: L10n.string("Paused")
        case .rebuffering: L10n.string("Rebuffering")
        case .ended: L10n.string("Ended")
        case .failed: L10n.string("Error")
        case .connecting: L10n.string("Connecting…")
        case .preparing: L10n.string("Preparing…")
        case .ready: L10n.string("Starting…")
        case .recovering: L10n.string("Recovering…")
        case .buffering: L10n.string("Waiting for playback")
        }
    }
}
