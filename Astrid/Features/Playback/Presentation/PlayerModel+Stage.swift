//
//  PlayerModel+Stage.swift
//  Astrid
//

import Foundation

extension PlayerModel {
    /// What the window is showing.
    ///
    /// These are distinct states, not synonyms: the server is being asked for
    /// a plan (`connecting`), media is being prepared (`preparing`), the
    /// player is accumulating its first buffer (`buffering`), the item is
    /// ready and the first frame can be shown (`ready`), playback is running
    /// (`playing`), the viewer paused (`paused`), a local seek is settling
    /// (`seeking`), the player ran dry mid-playback (`rebuffering`), the
    /// connection dropped and is being retried (`reconnecting`), the route
    /// failed and another is being planned (`recovering`), the title ended
    /// (`ended`), or playback stopped with a reason (`failed`).
    enum Stage: Equatable {
        case connecting
        case preparing
        case buffering
        case ready
        case playing
        case paused
        case seeking
        case rebuffering
        case reconnecting
        case recovering
        case ended
        case failed(PlaybackNotice)

        /// Whether the playhead is (or is about to be) advancing without the
        /// viewer having to press Play again.
        var isActivePlayback: Bool {
            switch self {
            case .playing, .seeking, .rebuffering, .reconnecting, .recovering, .buffering, .preparing, .ready:
                true
            default:
                false
            }
        }

        /// Whether the spinner/indicator belongs on screen: only while the
        /// player is actually waiting for something it is trying to resolve,
        /// never while paused, stopped or seeking. A seek is the playhead
        /// moving, not a wait: the play/pause button stays usable and the
        /// scrubber already shows the requested position.
        var showsActivity: Bool {
            switch self {
            case .connecting, .preparing, .ready, .buffering, .rebuffering, .reconnecting, .recovering:
                true
            default:
                false
            }
        }
    }
}
