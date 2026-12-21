//
//  AetherPictureInPictureController.swift
//  Astrid
//

import AetherEngine
import AVKit
import Combine
import Foundation

/// Picture in Picture for the AetherEngine path.
///
/// AetherEngine swaps its presentation layer by route: the native (loopback)
/// route hosts an `AVPlayerLayer`, the software route an
/// `AVSampleBufferDisplayLayer` wrapped in a `SoftwarePiPSource`. The engine
/// publishes whichever one is current, and this controller rebuilds the
/// `AVPictureInPictureController` around the matching one whenever the route
/// or source changes.
///
/// Unlike the AVFoundation engine's controller (which wraps the app's own
/// `AVPlayerLayer`), this one is tied to the engine's session: `prepare()` is
/// called after each load so it picks up the fresh layer, and every delegate
/// callback mirrors the PiP state back into `engine.pictureInPictureActive`,
/// which AetherEngine needs to keep the pipeline alive while the PiP window is
/// showing (on macOS the flag is cleared in `willStop` so the software layer's
/// layout change does not race the PiP window teardown).
@MainActor
final class AetherPictureInPictureController: NSObject, AVPictureInPictureControllerDelegate {
    private let engine: AetherEngine
    private var controller: AVPictureInPictureController?
    private var cancellables: Set<AnyCancellable> = []
    private var observations: [NSKeyValueObservation] = []
    /// Identity of the layer/source the controller was built around, so a
    /// reload that rebuilds the layer triggers a rebuild.
    private var binding: PictureInPictureBinding?

    /// Called when Picture in Picture becomes possible or changes state.
    var onChange: ((_ possible: Bool, _ active: Bool) -> Void)?

    var isPossible: Bool { controller?.isPictureInPicturePossible ?? false }
    var isActive: Bool { controller?.isPictureInPictureActive ?? false }

    init(engine: AetherEngine) {
        self.engine = engine
        super.init()
        engine.$videoRoute
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                MainActor.assumeIsolated { self?.prepare() }
            }
            .store(in: &cancellables)
        engine.$softwarePiPSource
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                MainActor.assumeIsolated { self?.prepare() }
            }
            .store(in: &cancellables)
        engine.$hasFirstFrameReadyForDisplay
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                MainActor.assumeIsolated { self?.prepare() }
            }
            .store(in: &cancellables)
    }

    /// Rebuilds the controller around the engine's current layer or source.
    /// Safe to call repeatedly.
    func prepare() {
        switch engine.videoRoute {
        case .loopback, .remoteBypass:
            guard let layer = engine.nativePlayerLayer else {
                tearDownController()
                return
            }
            prepare(PictureInPictureBinding(route: engine.videoRoute, layer: layer)) {
                AVPictureInPictureController(playerLayer: layer)
            }
        case .software:
            guard let source = engine.softwarePiPSource else {
                tearDownController()
                return
            }
            prepare(PictureInPictureBinding(route: .software, layer: source.layer)) {
                source.makePictureInPictureController()
            }
        case .none, .audio:
            tearDownController()
        @unknown default:
            tearDownController()
        }
    }

    private func prepare(
        _ target: PictureInPictureBinding,
        makeController: () -> AVPictureInPictureController?
    ) {
        // Construction registers AVKit observers and changes Aether's controller
        // reference. Never construct a throwaway controller for a live layer.
        guard binding != target else {
            publish()
            return
        }
        tearDownController()
        guard let made = makeController() else { return }
        made.delegate = self
        controller = made
        binding = target
        observations = [
            made.observe(\.isPictureInPicturePossible, options: [.new]) { [weak self] _, _ in
                Task { @MainActor [weak self] in self?.publish() }
            },
            made.observe(\.isPictureInPictureActive, options: [.new]) { [weak self] _, _ in
                Task { @MainActor [weak self] in self?.publish() }
            }
        ]
        publish()
    }

    private func tearDownController() {
        observations.forEach { $0.invalidate() }
        observations.removeAll()
        controller?.delegate = nil
        controller = nil
        binding = nil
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
        engine.setNativeSubtitleRendering(false)
        engine.pictureInPictureActive = false
    }

    private func publish() {
        onChange?(isPossible, isActive)
    }

    // MARK: - AVPictureInPictureControllerDelegate

    nonisolated func pictureInPictureControllerWillStartPictureInPicture(
        _ controller: AVPictureInPictureController
    ) {
        Task { @MainActor [weak self] in
            self?.engine.pictureInPictureActive = true
            self?.engine.setNativeSubtitleRendering(true)
            self?.publish()
        }
    }

    nonisolated func pictureInPictureControllerDidStartPictureInPicture(
        _ controller: AVPictureInPictureController
    ) {
        Task { @MainActor [weak self] in self?.publish() }
    }

    nonisolated func pictureInPictureControllerWillStopPictureInPicture(
        _ controller: AVPictureInPictureController
    ) {
        // On macOS the flag is cleared at will-stop, not did-stop: the software
        // layer's layout change during the window's teardown can crash PIPAgent.
        Task { @MainActor [weak self] in
            self?.engine.setNativeSubtitleRendering(false)
            self?.engine.pictureInPictureActive = false
            self?.publish()
        }
    }

    nonisolated func pictureInPictureControllerDidStopPictureInPicture(
        _ controller: AVPictureInPictureController
    ) {
        Task { @MainActor [weak self] in
            self?.engine.setNativeSubtitleRendering(false)
            self?.engine.pictureInPictureActive = false
            self?.publish()
        }
    }

    nonisolated func pictureInPictureController(
        _ controller: AVPictureInPictureController,
        failedToStartPictureInPictureWithError error: Error
    ) {
        Task { @MainActor [weak self] in
            self?.engine.setNativeSubtitleRendering(false)
            self?.engine.pictureInPictureActive = false
            self?.publish()
        }
    }
}

struct PictureInPictureBinding: Equatable {
    let route: VideoRoute
    let layerID: ObjectIdentifier

    init(route: VideoRoute, layer: CALayer) {
        self.route = route
        layerID = ObjectIdentifier(layer)
    }
}
