//
//  WebSessionController+Observation.swift
//  Astrid
//
//  The Observation-framework tracking for the session controller: it watches
//  the live native models and re-reports their state as bridge events, and it
//  watches for the sign-in redirect the system hands the app.
//

import AppKit
import Foundation
import Observation
import SwiftData

extension WebSessionController {

    // MARK: - Observation

    func observeConnection() {
        guard let model = connectionModel else { return }
        withObservationTracking {
            _ = model.connectedServer
            _ = model.isConnecting
            _ = model.errorMessage
            _ = model.transportWarning
            _ = model.candidateURLs
            _ = model.attempts
        } onChange: { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.connectionChanged()
                self.observeConnection()
            }
        }
    }

    func connectionChanged() {
        if connectionModel?.connectedServer != nil, signInModel == nil {
            savedServer = readSavedServer()
            enterSignIn()
        }
        reconcile()
        emitConnectionChanged()
    }

    func observeSignIn() {
        guard let model = signInModel else { return }
        withObservationTracking {
            _ = model.stage
            _ = model.errorMessage
            _ = model.offer
        } onChange: { [weak self, weak model] in
            // Observation fires before the mutation. Publish the committed
            // stage on the next actor turn, only for the same server.
            Task { @MainActor [weak self, weak model] in
                guard let self, let model, self.signInModel === model else { return }
                self.observeSignIn()
                self.reconcile()
                self.emitSignInChanged()
            }
        }
    }

    func observeProfiles() {
        guard let model = profileModel else { return }
        withObservationTracking {
            _ = model.stage
            _ = model.profiles
            _ = model.unlocking
            _ = model.pinEntry
            _ = model.pinRejected
            _ = model.isCheckingPIN
            _ = model.errorMessage
            _ = model.restoredProfileNotice
            _ = model.isSigningOut
        } onChange: { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.reconcile()
                self.observeProfiles()
            }
        }
    }

    func observeRedirects() {
        redirectObserver = NotificationCenter.default.addObserver(
            forName: .astridOpenedURL, object: nil, queue: .main
        ) { [weak self] notification in
            MainActor.assumeIsolated {
                guard let self, let url = notification.object as? URL else { return }
                Task { await self.opened(url) }
            }
        }
        commandObserver = NotificationCenter.default.addObserver(
            forName: .astridAppCommand, object: nil, queue: .main
        ) { [weak self] notification in
            MainActor.assumeIsolated {
                guard let self, let command = AppMenuDispatch.command(from: notification) else { return }
                self.emitAppCommand(command)
            }
        }
    }

    /// Forwards a native menu command (Settings, Switch Profile, Sign Out) to
    /// the hosted interface, which owns what each one opens or asks.
    func emitAppCommand(_ command: AppCommand) {
        emitEvent(WebBridgeEvents.command, WebAppCommandPayload(command: command.rawValue))
    }

    func opened(_ url: URL) async {
        await signInModel?.opened(url)
        reconcile()
        emitSignInChanged()
    }

    func observePlayback() {
        withObservationTracking {
            _ = playback.mode
            _ = playback.stateRevision
            if playback.model != nil {
                _ = Self.snapshotRead(playback)
            }
        } onChange: { [weak self] in
            // Observation fires before the mutation. Read the completed change
            // so a final volume or mute adjustment reaches Settings even on pause.
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.themeMusic?.setPlayerCoversPage(self.playback.mode == .full)
                self.emitPlaybackState()
                self.refreshSeasonalDecoration()
                self.observePlayback()
            }
        }
    }

    /// Reads every field of the live model so observation registers on all of
    /// them; building the snapshot is the one place every field is read.
    static func snapshotRead(_ playback: PlaybackStage) -> WebPlaybackStateSnapshot? {
        guard let model = playback.model else { return nil }
        return WebPlaybackStateSnapshot(model: model, mode: playback.mode)
    }

    func emitPlaybackState() {
        let snapshot: WebPlaybackStateSnapshot
        if let model = playback.model {
            snapshot = WebPlaybackStateSnapshot(model: model, mode: playback.mode)
        } else {
            snapshot = .hidden
        }
        emitEvent(WebBridgeEvents.playbackState, snapshot)
    }

}
