import AetherEngine
import Foundation

extension AetherPlaybackEngine {
    func publishSettings() {
        guard let engine else { return }
        var snapshot = settings
        snapshot.videoDecoder = engine.activeVideoDecoder
        snapshot.audioPipeline = engine.activeAudioDecoder
        snapshot.frameRate = engine.sourceVideoFrameRate
        snapshot.interlaced = engine.sourceVideoScan.isInterlaced
        snapshot.canAdjustAudio = [.streamCopy, .bridged, .decoded].contains(engine.audioDelivery)
        snapshot.canDetectBars = engine.supportsCacheBackedStills
        if snapshot != settings { settings = snapshot }
        onSettings?(snapshot)
    }

    func setDialogueEnhanced(_ enabled: Bool) {
        guard let engine, settings.canAdjustAudio, settings.dialogueEnhanced != enabled else { return }
        settings.dialogueEnhanced = enabled
        // Keep the channel limit negotiated on the original plan.
        var shaping = engine.audioShaping
        shaping.dialogueGainDB = enabled ? 6 : 0
        engine.setAudioShaping(shaping)
        publishSettings()
    }

    func setDelaySteps(_ steps: Int) {
        guard settings.canAdjustAudio else { return }
        settings.setDelaySteps(steps)
        publishSettings()
        // Native audio may need a segment recut. Coalesce a burst of clicks.
        delayTask?.cancel()
        delayTask = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(350)) } catch { return }
            guard let self else { return }
            self.engine?.setAudioDelay(self.settings.audioDelay)
        }
    }

    func resetPictureFit() {
        pictureTask?.cancel()
        pictureTask = nil
        settings.pictureFit = .off
        engine?.setFillPictureArea(nil)
    }

    func setPictureFit(_ enabled: Bool) {
        resetPictureFit()
        guard enabled, let engine, engine.supportsCacheBackedStills else {
            publishSettings()
            return
        }
        settings.pictureFit = .scanning
        publishSettings()
        pictureTask = Task { [weak self, weak engine] in
            guard let engine else { return }
            let area = await Self.pictureArea(engine)
            guard !Task.isCancelled, let self else { return }
            if let area, !area.isFullFrame {
                engine.setFillPictureArea(area.rect, scaling: .fit, animated: true)
                self.settings.pictureFit = .fitted
            } else {
                self.settings.pictureFit = area == nil ? .insufficientFrames : .noBars
            }
            self.publishSettings()
        }
    }

    /// Sample distinct resident frames. A cache miss must never seek playback
    /// or open a second connection to a slow origin.
    private static func pictureArea(_ engine: AetherEngine) async -> PictureArea? {
        let width = Double(engine.sourceVideoWidth) * engine.sourceVideoPixelAspectRatio
        let height = Double(engine.sourceVideoHeight)
        guard width > 0, height > 0 else { return nil }
        let position = engine.clock.currentTime
        var seen = Set<Double>()
        var readings: [PictureAreaReading] = []
        for offset in [0, 4, -4, 8, -8, 12, -12, 16, -16, 20, 24, 28, 32, 36] {
            guard !Task.isCancelled else { return nil }
            let time = position + Double(offset)
            guard time >= 0,
                  let frame = await engine.scrubPreviewFrame(atSeconds: time, refined: false,
                                                              isCancelled: { Task.isCancelled }),
                  seen.insert(frame.actualSeconds).inserted,
                  let reading = PictureAreaDetector.reading(of: frame.image) else { continue }
            readings.append(reading)
            if readings.count >= 8 { break }
        }
        return PictureAreaDetector.combine(readings, displayAspect: width / height)
    }
}
