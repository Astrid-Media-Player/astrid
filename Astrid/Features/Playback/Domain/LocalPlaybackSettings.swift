import Foundation

/// Changes are local to the current viewing session and survive a route reload.
nonisolated struct LocalPlaybackSettings: Equatable {
    enum PictureFit { case off, scanning, fitted, noBars, insufficientFrames }

    var dialogueEnhanced = false
    var delaySteps = 0
    var audioDelay: Double { Double(delaySteps) / 10 }
    var pictureFit: PictureFit = .off
    var canAdjustAudio = false
    var canDetectBars = false
    var videoDecoder: String?
    var audioPipeline: String?
    var frameRate: Double?
    var interlaced = false

    mutating func setDelaySteps(_ value: Int) {
        delaySteps = min(20, max(-20, value))
    }
}
