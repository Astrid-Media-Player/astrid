//
//  AetherPlaybackEngine+Live.swift
//  Astrid
//

import AetherEngine
import Foundation

extension AetherPlaybackEngine {
    /// Clears what belonged to the previous load and names the new one. A
    /// previous load is superseded, not stopped abruptly mid-flight: the engine
    /// cancels the older `load()` with CancellationError.
    func beginLoad() -> UInt64 {
        generation &+= 1
        delayTask?.cancel()
        resetPictureFit()
        onSettings?(nil)
        embeddedIndex = nil
        loadedStartPosition = nil
        failedForCurrentLoad = false
        forgetFirstFrame()
        lastEmittedPosition = -1
        activeSeekID = nil
        readMeter = UpstreamReadMeter()
        emit(.preparing)
        return generation
    }

    /// Opens a live TV session's playlist through the same remote HLS route.
    /// `window` is how far back the viewer may go, or nil for the live edge only.
    func loadLive(_ url: URL, window: Double?) async throws {
        guard let engine else {
            throw EngineLoadError.itemFailed(L10n.string("Astrid's player couldn't start. Restart Astrid and try again."))
        }
        let loadGeneration = beginLoad()
        var options = LoadOptions()
        options.nativeRemoteHLS = true
        options.isLive = true
        options.dvrWindowSeconds = window
        options.autoplay = false
        loadedStartPosition = 0
        do {
            _ = try await engine.load(url: url, options: options)
            guard loadGeneration == generation else { throw CancellationError() }
            emit(.ready)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            guard loadGeneration == generation else { throw error }
            loadedStartPosition = nil
            if !failedForCurrentLoad {
                failedForCurrentLoad = true
                emit(.failed(.failedToLoad, beforeFirstFrame: !hasShownFrame, message: nil))
            }
            throw error
        }
    }
}
