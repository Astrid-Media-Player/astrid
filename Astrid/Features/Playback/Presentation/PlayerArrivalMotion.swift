import SwiftUI

/// The live video surface moves directly to the arriving view. Only that view
/// is animated, so the departing view can give up the surface immediately.
struct PlayerArrivalMotion: ViewModifier {
    let mode: PlaybackStageMode
    let isAudiobook: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        let arrival = PlayerArrival(mode: mode, isAudiobook: isAudiobook, reduceMotion: reduceMotion)
        content.keyframeAnimator(initialValue: 1.0, trigger: mode) { content, progress in
            let transform = arrival.transform(at: progress)
            content
                .scaleEffect(transform.scale, anchor: arrival.anchor)
                .offset(y: transform.offset)
                .opacity(transform.opacity)
        } keyframes: { _ in
            if arrival == .immediate {
                MoveKeyframe(1.0)
            } else {
                MoveKeyframe(0.0)
                LinearKeyframe(1.0, duration: 0.26, timingCurve: .bezier(
                    startControlPoint: UnitPoint(x: 0.25, y: 0.45),
                    endControlPoint: UnitPoint(x: 0.3, y: 1)
                ))
            }
        }
    }
}

nonisolated enum PlayerArrival: Equatable, Sendable {
    case immediate, fullVideo, fullAudio, miniAudio

    struct Transform: Equatable {
        static let identity = Transform()

        var scale: CGFloat = 1
        var offset: CGFloat = 0
        var opacity: Double = 1
    }

    init(mode: PlaybackStageMode, isAudiobook: Bool, reduceMotion: Bool) {
        if reduceMotion {
            self = .immediate
        } else {
            self = switch (mode, isAudiobook) {
            case (.full, false): .fullVideo
            case (.full, true): .fullAudio
            case (.mini, true): .miniAudio
            default: .immediate
            }
        }
    }

    var anchor: UnitPoint { self == .fullVideo ? .bottomTrailing : .bottom }

    func transform(at progress: Double) -> Transform {
        let remaining = 1 - progress
        switch self {
        case .immediate: return .identity
        case .fullVideo, .fullAudio: return Transform(scale: 1 - 0.06 * remaining, opacity: 1 - 0.4 * remaining)
        case .miniAudio: return Transform(offset: 24 * remaining, opacity: 1 - 0.45 * remaining)
        }
    }
}
