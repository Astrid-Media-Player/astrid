//
//  AstridDiagnosticsRuntime.swift
//  Astrid
//
//  Builds a fresh, read-only snapshot from the live session. The collection
//  path never makes a network request, never changes playback, and only reads
//  fields that the native models already hold.
//

import AppKit
import Foundation
import SwiftData

@MainActor
final class AstridDiagnosticHub {
    static let shared = AstridDiagnosticHub()

    weak var controller: WebSessionController?

    private init() {}
}

@MainActor
enum AstridDiagnosticsRuntime {
    static func makeSnapshot(
        controller: WebSessionController?,
        environment: AstridDiagnosticsEnvironment = AstridDiagnosticsSanitizer.currentEnvironment(),
        serverInfo: AstridServerDiagnosticInfo = ServerDiagnosticStore.shared.current(),
        networkDiagnostics: SiloDiagnostics = .shared,
        issueLog: AstridDiagnosticIssueLog = .shared,
        now: Date = Date()
    ) -> AstridDiagnosticSnapshot {
        var snapshot = AstridDiagnosticSnapshot()
        snapshot.environment = environment
        snapshot.server = serverState(controller: controller, serverInfo: serverInfo)
        snapshot.playback = controller.flatMap(playbackState(for:))
        snapshot.client = clientState(controller: controller, issueLog: issueLog)
        snapshot.issues = AstridDiagnosticIssueMapper.issues(from: networkDiagnostics.snapshot(), now: now)
            + issueLog.snapshot(since: now.addingTimeInterval(-AstridDiagnosticsLimits.recentErrorWindow))
        return snapshot
    }

    // MARK: - Server

    private static func serverState(
        controller: WebSessionController?,
        serverInfo: AstridServerDiagnosticInfo
    ) -> AstridDiagnosticsServerState {
        var state = AstridDiagnosticsServerState()
        guard let controller else { return state }
        state.connection = connectionState(for: controller)
        state.authentication = authenticationState(for: controller)
        state.apiCompatibility = serverInfo.apiCompatibility
        state.serverVersion = serverInfo.serverVersion
        return state
    }

    private static func connectionState(for controller: WebSessionController) -> AstridDiagnosticsConnection {
        if controller.interruption.isInterrupted || controller.interruption.monitor?.isUnavailable == true {
            return .disconnected
        }
        switch controller.currentStage {
        case .connection:
            return controller.connectionModel?.isConnecting == true ? .connecting : .notConfigured
        case .signIn:
            guard let signIn = controller.signInModel else { return .notConfigured }
            if signIn.stage == .loading { return .connecting }
            return signIn.offer == nil ? .disconnected : .connected
        case .profilePicker:
            if controller.profileModel?.serverUnreachable == true
                || controller.profileModel?.listLoadFailed == true {
                return .disconnected
            }
            return .connected
        case .home:
            return .connected
        }
    }

    private static func authenticationState(
        for controller: WebSessionController
    ) -> AstridDiagnosticsAuthentication {
        guard let signIn = controller.signInModel else { return .unauthenticated }
        if signIn.signedInAccount != nil {
            return signIn.coordinator?.state == .ended ? .expired : .valid
        }
        return signIn.stage == .waiting ? .signingIn : .unauthenticated
    }

    // MARK: - Playback

    private static func playbackState(
        for controller: WebSessionController
    ) -> AstridDiagnosticsPlaybackState? {
        let stage = controller.playback
        guard let model = stage.model else { return nil }
        var state = AstridDiagnosticsPlaybackState()
        if stage.engines != nil {
            state.engine = stage.playerSurface == .aether ? .aetherEngine : .avPlayer
        }
        state.state = map(model.stage)
        if let plan = model.plan ?? stage.session?.coordinator.currentPlan {
            state.method = map(plan.playbackMode)
            state.container = plan.stream.container ?? plan.source?.container
            state.videoCodec = plan.effectiveRecipe?.videoCodec ?? plan.source?.videoCodec
            state.audioCodec = plan.effectiveRecipe?.audioCodec ?? plan.claims?.audio.codec
        }
        if state.engine == .aetherEngine {
            state.hardwareDecoding = hardwareDecoding(for: model, stage: stage)
        }
        return state
    }

    private static func hardwareDecoding(
        for model: PlayerModel,
        stage: PlaybackStage
    ) -> AstridDiagnosticsHardwareDecoding? {
        if let decoder = model.localPlayback?.videoDecoder, !decoder.isEmpty {
            return decoder.localizedCaseInsensitiveContains("videotoolbox") ? .active : .software
        }
        if stage.engines?.aetherEngine.isOnSoftwareDecodeRoute == true {
            return .software
        }
        return nil
    }

    private static func map(_ stage: PlayerModel.Stage) -> AstridDiagnosticsPlaybackStateKind {
        switch stage {
        case .connecting: .connecting
        case .preparing: .preparing
        case .buffering: .buffering
        case .ready: .ready
        case .playing: .playing
        default: mapRemaining(stage)
        }
    }

    private static func mapRemaining(_ stage: PlayerModel.Stage) -> AstridDiagnosticsPlaybackStateKind {
        switch stage {
        case .paused: .paused
        case .seeking: .seeking
        case .rebuffering: .rebuffering
        case .reconnecting: .reconnecting
        case .recovering: .recovering
        case .ended: .ended
        case .failed: .failed
        default: .failed
        }
    }

    private static func map(_ mode: PlaybackMode) -> AstridDiagnosticsPlaybackMethod {
        switch mode {
        case .direct: .directPlay
        case .remux: .remux
        case .transcode: .transcode
        case .unknown: .unknown
        }
    }

    // MARK: - Client

    private static func clientState(
        controller: WebSessionController?,
        issueLog: AstridDiagnosticIssueLog
    ) -> AstridDiagnosticsClientState {
        var state = AstridDiagnosticsClientState()
        guard let controller else { return state }
        state.nativeBridge = controller.webRuntimeStatus.nativeBridge
        state.webView = controller.webRuntimeStatus.webView
        state.frontend = controller.webRuntimeStatus.frontend
        state.persistence = persistenceStatus(for: controller.modelContext, issueLog: issueLog)
        return state
    }

    private static func persistenceStatus(
        for context: ModelContext?,
        issueLog: AstridDiagnosticIssueLog
    ) -> AstridDiagnosticsPersistenceState? {
        guard let context else { return nil }
        do {
            _ = try context.fetchCount(FetchDescriptor<SavedServer>())
            return .operational
        } catch {
            issueLog.record(.persistenceUnavailable)
            return .unavailable
        }
    }
}

@MainActor
enum AstridDiagnostics {
    static func currentSnapshot() -> AstridDiagnosticSnapshot {
        AstridDiagnosticsRuntime.makeSnapshot(controller: AstridDiagnosticHub.shared.controller)
    }

    static func currentReport() -> String {
        AstridDiagnosticReport.format(currentSnapshot())
    }

    @discardableResult
    static func copyToPasteboard(_ pasteboard: NSPasteboard = .general) -> Bool {
        AstridDiagnosticsClipboard.copy(snapshot: currentSnapshot(), to: pasteboard)
    }
}

@MainActor
enum AstridDiagnosticsClipboard {
    @discardableResult
    static func copy(snapshot: AstridDiagnosticSnapshot, to pasteboard: NSPasteboard = .general) -> Bool {
        copy(text: AstridDiagnosticReport.format(snapshot), to: pasteboard)
    }

    @discardableResult
    static func copy(text: String, to pasteboard: NSPasteboard = .general) -> Bool {
        pasteboard.clearContents()
        return pasteboard.setString(text, forType: .string)
    }
}
