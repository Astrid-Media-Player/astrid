//
//  PlayerTimelineView.swift
//  Astrid
//

import SwiftUI

/// The scrubber, buffered range and elapsed, finish and remaining times.
///
/// The scrubber is a custom drag surface rather than a stock `Slider`: a 4 pt
/// capsule track (empty and buffered), an accent progress line, and a round
/// thumb that is invisible at rest and grows in under the pointer. A drag
/// shows the position; a release seeks once (a seek per pixel would reanchor
/// with the server on every frame of the drag, §5).
struct PlayerTimelineView: View {
    @Bindable var model: PlayerModel
    let controls: PlayerControlsVisibility
    @Binding var scrubbing: Double?

    /// Whether the pointer rests on the scrubber, which brings the thumb up.
    @State private var isHovered = false

    var body: some View {
        VStack(spacing: 4) {
            if let duration = model.scrubbableDuration, duration > 0 {
                scrubber(duration: duration)
            } else {
                // The server did not say how long the title is. A movable thumb
                // would imply a length nobody knows, so the bar stays empty.
                Capsule()
                    .fill(AstridTokens.scrubberTrack)
                    .frame(height: 4)
                    .accessibilityLabel(L10n.string("Seeking is unavailable"))
            }
            HStack(alignment: .firstTextBaseline) {
                Text(PlayerControls.clock(scrubbing ?? model.positionSeconds))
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
                        .font(AstridFont.primary(size: 13, weight: .medium).monospacedDigit())
                        Text(PlayerControls.remaining(
                            position: scrubbing ?? model.positionSeconds,
                            duration: duration))
                    }
                }
            }
            .font(AstridFont.primary(size: 17, weight: .medium).monospacedDigit())
            .foregroundStyle(AstridTokens.textSecondary)
        }
    }

    private func scrubber(duration: Double) -> some View {
        GeometryReader { geometry in
            let width = geometry.size.width
            let position = scrubbing ?? model.positionSeconds
            let progress = min(max(position / duration, 0), 1)
            let thumbDiameter: CGFloat = isHovered || scrubbing != nil ? 14 : 10

            ZStack(alignment: .leading) {
                // The empty track.
                Capsule()
                    .fill(AstridTokens.scrubberTrack)
                    .frame(height: 4)
                // The buffered range ahead of the playhead, when the engine
                // reports a depth.
                if let ahead = model.bufferedAheadSeconds, ahead > 0 {
                    let startFraction = min(max(model.positionSeconds / duration, 0), 1)
                    let endFraction = min(max((model.positionSeconds + ahead) / duration, 0), 1)
                    Capsule()
                        .fill(AstridTokens.scrubberBuffered)
                        .frame(width: max(0, width * (endFraction - startFraction)), height: 4)
                        .offset(x: width * startFraction)
                }
                // The progress line.
                Capsule()
                    .fill(AstridTokens.accent)
                    .frame(width: max(0, width * progress), height: 4)
                // The thumb, centred on the playhead.
                Circle()
                    .fill(.white)
                    .frame(width: thumbDiameter, height: thumbDiameter)
                    .offset(x: thumbOffset(progress: progress, width: width, diameter: thumbDiameter))
                    .opacity(isHovered || scrubbing != nil ? 1 : 0)
            }
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(scrubGesture(duration: duration, width: width))
            .onHover { over in
                withAnimation(.easeInOut(duration: 0.12)) { isHovered = over }
            }
        }
        .frame(height: 16)
        .pointingHand()
        .accessibilityIdentifier("player-scrubber")
        .accessibilityLabel(L10n.string("Playback position"))
    }

    /// The thumb's leading-edge offset, clamped so it never leaves the track.
    private func thumbOffset(progress: Double, width: CGFloat, diameter: CGFloat) -> CGFloat {
        guard width > diameter else { return 0 }
        return min(max(width * progress - diameter / 2, 0), width - diameter)
    }

    private func scrubGesture(duration: Double, width: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                guard width > 0 else { return }
                let fraction = min(max(value.location.x / width, 0), 1)
                scrubbing = fraction * duration
                controls.setScrubbing(true)
                controls.reveal()
            }
            .onEnded { value in
                guard width > 0 else { return }
                let fraction = min(max(value.location.x / width, 0), 1)
                let target = fraction * duration
                scrubbing = nil
                controls.setScrubbing(false)
                model.seek(toSourcePosition: target)
            }
    }
}
