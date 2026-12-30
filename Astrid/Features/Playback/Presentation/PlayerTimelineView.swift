//
//  PlayerTimelineView.swift
//  Astrid
//

import SwiftUI

/// The scrubber, buffered range and elapsed, finish and remaining times.
///
/// The scrubber is a custom drag surface rather than a stock `Slider`: a 4 pt
/// capsule track (empty and buffered), an accent progress line, and a round
/// visible thumb that grows under the pointer when motion is enabled. A drag
/// shows the position; a release seeks once (a seek per pixel would reanchor
/// with the server on every frame of the drag, §5).
struct PlayerTimelineView: View {
    @Environment(\.colorSchemeContrast) private var contrast
    @Bindable var model: PlayerModel
    let controls: PlayerControlsVisibility
    @Binding var scrubbing: Double?

    var body: some View {
        VStack(spacing: 4) {
            if let range = model.scrubbableRange {
                PlayerScrubber(
                    model: model, range: range, position: model.positionSeconds, scrubbing: $scrubbing,
                    spokenPosition: model.spokenPosition, controls: controls, seek: model.seek(toSourcePosition:))
            } else if let now = model.channel?.now {
                programmeProgress(now)
            } else {
                // The server did not say how long the title is. A movable thumb
                // would imply a length nobody knows, so the bar stays empty.
                Capsule()
                    .fill(AstridTokens.scrubberTrack)
                    .frame(height: 4)
                    .accessibilityElement()
                    .accessibilityLabel(L10n.string("Seeking is unavailable"))
            }
            HStack(alignment: .firstTextBaseline) {
                if model.channel?.isLive == true {
                    Text(liveLabel)
                } else {
                    Text(PlayerControls.clock(scrubbing ?? model.positionSeconds))
                }
                Spacer()
                if let duration = model.scrubbableDuration {
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        TimelineView(.periodic(from: .now, by: 1)) { context in
                            if let finish = model.finishTime(now: context.date, previewPosition: scrubbing),
                               finish > context.date {
                                let time = model.timeFormat.format(finish)
                                Text(ActiveLanguage.current == "en"
                                    ? "Finishes at \(time)"
                                    : L10n.string("Ends {time}", arguments: ["time": time]))
                                    .lineLimit(1)
                            }
                        }
                        .font(AstridFont.text(.caption2, weight: .medium).monospacedDigit())
                        Text(PlayerControls.remaining(
                            position: scrubbing ?? model.positionSeconds,
                            duration: duration))
                    }
                }
            }
            .font(AstridFont.text(.callout, weight: .medium).monospacedDigit())
            .foregroundStyle(.white)
            // The scrubber reads the same times out in words.
            .accessibilityHidden(model.scrubbableRange != nil && model.channel?.isLive != true)
        }
    }

    /// How far through the programme a channel with no rewind is. Nothing to drag.
    private func programmeProgress(_ slot: PlayerChannel.Slot) -> some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let length = max(1, slot.end.timeIntervalSince(slot.start))
            let progress = min(max(context.date.timeIntervalSince(slot.start) / length, 0), 1)
            GeometryReader { geometry in
                Capsule().fill(AstridTokens.scrubberTrack)
                    .overlay(alignment: .leading) {
                        Capsule().fill(AstridTokens.playbackProgress(contrast)).frame(width: geometry.size.width * progress)
                    }
            }
            .frame(height: 4)
            .accessibilityElement()
            .accessibilityLabel(L10n.string("Programme progress"))
            .accessibilityValue(progress.formatted(.percent.precision(.fractionLength(0))))
        }
        .frame(height: 24)
    }

    private var liveLabel: String {
        guard let channel = model.channel, let window = channel.window else { return L10n.string("Live") }
        let behind = scrubbing.map { window.end - $0 } ?? window.behind
        if scrubbing == nil, window.isAtEdge { return L10n.string("Live") }
        return PlayerControls.remaining(position: 0, duration: behind)
    }

}

struct PlayerScrubber: View {
    let model: PlayerModel
    let range: ClosedRange<Double>
    let position: Double
    @Binding var scrubbing: Double?
    let spokenPosition: String
    var controls: PlayerControlsVisibility?
    let seek: (Double) -> Void
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false

    var body: some View {
        GeometryReader { geometry in
            let width = geometry.size.width
            let preview = scrubbing ?? position
            let length = range.upperBound - range.lowerBound
            let fraction = { (value: Double) in min(max((value - range.lowerBound) / length, 0), 1) }
            let progress = fraction(preview)
            let thumbDiameter: CGFloat = !reduceMotion && (isHovered || scrubbing != nil) ? 14 : 10

            ZStack(alignment: .leading) {
                // The empty track.
                Capsule()
                    .fill(AstridTokens.scrubberTrack)
                    .frame(height: 4)
                // The buffered range ahead of the playhead, when the engine
                // reports a depth.
                if let ahead = model.bufferedAheadSeconds, ahead > 0 {
                    let startFraction = fraction(position)
                    let endFraction = fraction(position + ahead)
                    Capsule()
                        .fill(AstridTokens.scrubberBuffered)
                        .frame(width: max(0, width * (endFraction - startFraction)), height: 4)
                        .offset(x: width * startFraction)
                }
                // The progress line.
                Capsule()
                    .fill(AstridTokens.playbackProgress(contrast))
                    .frame(width: max(0, width * progress), height: 4)
                // The thumb, centred on the playhead.
                Circle()
                    .fill(.white)
                    .frame(width: thumbDiameter, height: thumbDiameter)
                    .offset(x: thumbOffset(progress: progress, width: width, diameter: thumbDiameter))
            }
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(scrubGesture(range: range, width: width))
            .onHover { over in
                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.12)) { isHovered = over }
            }
        }
        .frame(height: 24)
        .pointingHand()
        .accessibilityElement()
        .accessibilityIdentifier("player-scrubber")
        .accessibilityLabel(L10n.string("Playback position"))
        .accessibilityValue(spokenPosition)
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: model.skipForward()
            case .decrement: model.skipBack()
            @unknown default: break
            }
        }
    }

    /// The thumb's leading-edge offset, clamped so it never leaves the track.
    private func thumbOffset(progress: Double, width: CGFloat, diameter: CGFloat) -> CGFloat {
        guard width > diameter else { return 0 }
        return min(max(width * progress - diameter / 2, 0), width - diameter)
    }

    private func scrubGesture(range: ClosedRange<Double>, width: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                guard width > 0 else { return }
                let fraction = min(max(value.location.x / width, 0), 1)
                scrubbing = range.lowerBound + fraction * (range.upperBound - range.lowerBound)
                controls?.setScrubbing(true)
                controls?.reveal()
            }
            .onEnded { value in
                guard width > 0 else { return }
                let fraction = min(max(value.location.x / width, 0), 1)
                let target = range.lowerBound + fraction * (range.upperBound - range.lowerBound)
                scrubbing = nil
                controls?.setScrubbing(false)
                seek(target)
            }
    }
}
