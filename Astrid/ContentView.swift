//
//  ContentView.swift
//  Astrid
//
//  Created by Lewis Larsen on 13/12/2026.
//

import SwiftData
import SwiftUI

private struct AstridLanguageKey: EnvironmentKey {
    static let defaultValue = ""
}

extension EnvironmentValues {
    /// The active interface language tag. Reading it in a view body subscribes
    /// that view to language changes.
    var astridLanguage: String {
        get { self[AstridLanguageKey.self] }
        set { self[AstridLanguageKey.self] = newValue }
    }
}

/// Hosts the React interface and the native playback overlay.
struct ContentView: View {
    @Query private var dockPreferences: [DockProgressPreference]
    var windowDelegate: MainWindowDelegate?
    @Environment(\.modelContext) private var modelContext

    /// The session coordinator for the hosted frontend, created once.
    @State private var webController: WebSessionController?

    /// Reading the observable language subscribes this view (and the native
    /// surfaces below it) to language changes. The hosted web view is never
    /// re-identified: its React tree learns of the change over the bridge.
    private var activeLanguageTag: String { AppLanguageEnvironment.shared.current.tag }

    private var dockProgress: Int? {
        guard dockPreferences.first?.enabled ?? true else { return nil }
        if let playback = PlaybackDock.percent(for: webController?.playback.model) {
            return playback
        }
        return webController?.downloadDockPercent
    }

    var body: some View {
        Group {
            if let controller = webController {
                WebRootView(controller: controller)
                    .onChange(of: controller.reloadServer) { _, reload in
                        guard reload else { return }
                        let runtime = controller.webRuntimeStatus
                        controller.emit = nil
                        controller.resetAppLanguageToDevice()
                        controller.stop()
                        let next = WebSessionController(
                            modelContext: modelContext,
                            openExternal: { url in _ = NSWorkspace.shared.open(url) },
                            updates: windowDelegate?.updates
                        )
                        next.webRuntimeStatus = runtime
                        webController = next
                    }
                    .focusedSceneValue(\.sessionController, controller)
                    .onChange(of: ObjectIdentifier(controller), initial: true) {
                        windowDelegate?.dockController = controller
                    }
                    .onChange(of: dockProgress, initial: true) { _, percent in
                        PlaybackDock.update(percent)
                    }
                    .onDisappear {
                        windowDelegate?.dockController = nil
                        PlaybackDock.update(nil)
                    }
            } else {
                Color.clear
                    .task {
                        if webController == nil {
                            webController = WebSessionController(
                                modelContext: modelContext,
                                openExternal: { url in _ = NSWorkspace.shared.open(url) },
                                updates: windowDelegate?.updates
                            )
                        }
                    }
            }
        }
        .background(AstridTokens.background.ignoresSafeArea())
        .environment(\.astridLanguage, activeLanguageTag)
    }
}

/// The hosted frontend with the native player overlaid. The video surface and
/// the player chrome stay native (SwiftUI); React draws the browsing screens and
/// drives the player through the bridge.
private struct WebRootView: View {
    @Bindable var controller: WebSessionController
    @AppStorage(InterfaceZoom.key) private var zoom = 1.0

    var body: some View {
        ZStack {
            WebAppView(controller: controller, zoom: InterfaceZoom.validated(zoom))
                .ignoresSafeArea()
            if controller.isPlayerPresentationVisible {
                InWindowPlayer(stage: controller.playback, openItem: { controller.openItemFromPlayer($0) })
                SubtitleBrowseOverlay(title: controller.titleSubtitleBrowser?.identity.title ?? "",
                                      browser: controller.titleSubtitleBrowser,
                                      onDismiss: controller.dismissTitleBrowser)
            }
        }
        .overlay(alignment: .top) {
            PlayerFade(isShown: controller.playback.serverNotice != nil) {
                if let notice = controller.playback.serverNotice {
                    PlayerServerBanner(notice: notice) {
                        if controller.playback.serverNotice?.id == notice.id {
                            controller.playback.serverNotice = nil
                        }
                    }
                    .padding(.top, 48)
                }
            }
        }
        .onChange(of: controller.playback.phoneRemote.connected) {
            controller.emitEvent(WebBridgeEvents.phoneRemoteChanged, controller.phoneRemoteSettings)
        }
        .onChange(of: ObjectIdentifier(controller), initial: true) {
            if let container = controller.playback.playbackContainer {
                controller.playback.phoneRemote.restore(from: PhoneRemoteStore(container: container))
            }
        }
        .onChange(of: controller.playback.remoteTarget, initial: true) {
            controller.playback.updatePhoneRemote()
        }
        .modifier(PhoneRemotePrompt(remote: controller.playback.phoneRemote))
        .astridDialog(
            isPresented: Binding(
                get: { controller.playback.pausedTimeoutPrompt != nil },
                set: { if !$0 { controller.playback.pausedTimeoutPrompt = nil } }
            ),
            onDismiss: { controller.playback.pausedTimeoutPrompt = nil },
            content: {
                if let prompt = controller.playback.pausedTimeoutPrompt {
                    PausedTimeoutDialog {
                        Task { await controller.resumeAfterTimeout(prompt) }
                    }
                }
            })
    }
}

#Preview {
    ContentView()
        .modelContainer(for: [SavedServer.self, DockProgressPreference.self, PhoneRemotePreference.self], inMemory: true)
}
