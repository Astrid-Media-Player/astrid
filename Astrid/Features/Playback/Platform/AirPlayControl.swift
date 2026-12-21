import AVFoundation

/// Shared AirPlay eligibility rule for the player's active native `AVPlayer`.
///
/// The full player no longer draws a Share/Cast route-picker button in its
/// chrome. Routing itself remains native AVPlayer/Aether functionality (the
/// system route picker and Now Playing still reach the eligible player), so
/// this rule stays available for shared playback integration.
enum AirPlayControl {
    static func eligiblePlayer(_ player: AVPlayer?) -> AVPlayer? {
        guard let player, player.allowsExternalPlayback else { return nil }
        return player
    }
}
