//
//  AetherPlaybackEngine+Seeking.swift
//  Astrid
//

extension AetherPlaybackEngine {
    /// An exact seek. Only skips pass a tolerance.
    func seek(toPlayerPosition seconds: Double) async {
        await seek(toPlayerPosition: seconds, tolerance: 0)
    }
}
