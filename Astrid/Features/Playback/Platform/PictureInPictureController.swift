//
//  PlaybackStage.swift + PictureInPicture
//  Astrid
//

import AppKit
import AVKit

/// Wraps `AVPictureInPictureController` for the one `AVPlayerLayer` the app
/// hosts, publishing the two facts the controls need: whether Picture in
/// Picture can start now, and whether it is showing.
///
/// PiP needs a layer whose player has a video track and which is attached to
/// a window. The controller is created lazily once the layer is on screen; a
/// controller created against a layer that is not yet in a window reports
/// `isPictureInPicturePossible == false` until the window attaches, which is
/// why the possibility is observed rather than read once.
@MainActor
final class PictureInPictureController: NSObject, AVPictureInPictureControllerDelegate {
    private let layer: AVPlayerLayer
    private var controller: AVPictureInPictureController?
    private var observations: [NSKeyValueObservation] = []

    /// Called when `isPictureInPicturePossible` or `isPictureInPictureActive`
    /// changes.
    var onChange: ((_ possible: Bool, _ active: Bool) -> Void)?

    var isPossible: Bool { controller?.isPictureInPicturePossible ?? false }
    var isActive: Bool { controller?.isPictureInPictureActive ?? false }

    init(layer: AVPlayerLayer) {
        self.layer = layer
        super.init()
    }

    deinit {
        observations.forEach { $0.invalidate() }
    }

    /// Creates the controller once the layer is hosted by a view in a window.
    /// Safe to call repeatedly: a controller that reports PiP is not yet
    /// possible is simply re-checked the next time.
    func prepare() {
        guard AVPictureInPictureController.isPictureInPictureSupported(),
              layer.superlayer != nil else { return }
        if controller == nil {
            let created = AVPictureInPictureController(playerLayer: layer)
            created?.delegate = self
            controller = created
            if let created {
                observations = [
                    created.observe(\.isPictureInPicturePossible, options: [.new]) { [weak self] _, _ in
                        Task { @MainActor [weak self] in self?.publish() }
                    },
                    created.observe(\.isPictureInPictureActive, options: [.new]) { [weak self] _, _ in
                        Task { @MainActor [weak self] in self?.publish() }
                    }
                ]
            }
        }
        publish()
    }

    func toggle() {
        prepare()
        guard let controller else { return }
        if controller.isPictureInPictureActive {
            controller.stopPictureInPicture()
        } else if controller.isPictureInPicturePossible {
            controller.startPictureInPicture()
        }
    }

    func stop() {
        controller?.stopPictureInPicture()
    }

    private func publish() {
        onChange?(isPossible, isActive)
    }

    // MARK: - AVPictureInPictureControllerDelegate

    nonisolated func pictureInPictureControllerDidStartPictureInPicture(_ controller: AVPictureInPictureController) {
        Task { @MainActor [weak self] in self?.publish() }
    }

    nonisolated func pictureInPictureControllerDidStopPictureInPicture(_ controller: AVPictureInPictureController) {
        Task { @MainActor [weak self] in self?.publish() }
    }

    nonisolated func pictureInPictureController(
        _ controller: AVPictureInPictureController,
        failedToStartPictureInPictureWithError error: Error
    ) {
        Task { @MainActor [weak self] in self?.publish() }
    }
}
