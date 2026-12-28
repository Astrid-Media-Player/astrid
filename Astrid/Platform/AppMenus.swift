//
//  AppMenus.swift
//  Astrid
//
//  The menu bar's session and playback items. Each item reads the window's
//  session, so it is dimmed while it has nothing to act on.
//

import SwiftUI

extension FocusedValues {
    /// The session behind the main window.
    @Entry var sessionController: WebSessionController?
}

struct AppMenus: Commands {
    var body: some Commands {
        CommandGroup(replacing: .appSettings) {
            CommandMenuItem(title: L10n.string("Settings…"), command: .settings)
                .keyboardShortcut(",")
            Divider()
            CommandMenuItem(title: L10n.string("Switch Profile…"), command: .switchProfile)
            CommandMenuItem(title: L10n.string("Sign Out…"), command: .signOut)
        }
        CommandGroup(replacing: .textEditing) {
            CommandMenuItem(title: L10n.string("Search"), command: .search)
                .keyboardShortcut("f")
        }
        CommandGroup(before: .toolbar) {
            CommandMenuItem(title: L10n.string("Back"), command: .back)
                .keyboardShortcut("[")
            Divider()
        }
        CommandMenu(L10n.string("Playback")) {
            PlaybackMenuItems()
        }
    }
}

private struct CommandMenuItem: View {
    let title: String
    let command: AppCommand
    @FocusedValue(\.sessionController) private var controller

    var body: some View {
        Button(title) { controller?.perform(command) }
            .disabled(controller?.accepts(command) != true)
    }
}

private struct PlaybackMenuItems: View {
    @FocusedValue(\.sessionController) private var controller

    var body: some View {
        if let playback = controller?.playback, let model = playback.model {
            // The arrow shortcuts also move the caret in a text field, so they
            // belong to the player only while it covers the page and no dialog
            // of its own is open.
            PlayingMenuItems(model: model, hasShortcuts: playback.mode == .full && model.openMenu == nil)
        } else {
            Button(L10n.string("Play")) {}.disabled(true)
        }
    }
}

private struct PlayingMenuItems: View {
    let model: PlayerModel
    let hasShortcuts: Bool

    var body: some View {
        item(model.playbackToggleLabel) { $0.togglePlayback() }
            .disabled(!model.canTogglePlayback)
        item(L10n.string("Stop")) { $0.stopPlayback() }
        Divider()
        item(model.skipBackLabel) { $0.skipBack() }
        item(model.skipForwardLabel) { $0.skipForward() }
        item(L10n.string("Previous Episode"), shortcut: .leftArrow) { $0.goToPreviousEpisode() }
            .disabled(!model.canGoToPreviousEpisode)
        item(L10n.string("Next Episode"), shortcut: .rightArrow) { $0.goToNextEpisode() }
            .disabled(!model.canGoToNextEpisode)
        Divider()
        item(L10n.string("Increase Volume"), shortcut: .upArrow) { $0.stepVolume(by: 0.1) }
        item(L10n.string("Decrease Volume"), shortcut: .downArrow) { $0.stepVolume(by: -0.1) }
        item(L10n.string(model.audibleVolume == 0 ? "Unmute" : "Mute")) { $0.toggleMute() }
        Divider()
        Picker(L10n.string("Playback Speed"), selection: speed) {
            ForEach(model.speedChoices, id: \.self) { Text(PlayerSpeedStore.label(for: $0)).tag($0) }
        }
        // A live session has one speed.
        .disabled(model.channel?.isLive == true)
    }

    private var speed: Binding<Double> {
        Binding(get: { model.speed }, set: { model.setSpeed($0) })
    }

    private func item(
        _ title: String, shortcut: KeyEquivalent? = nil, action: @escaping @MainActor (PlayerModel) -> Void
    ) -> some View {
        Button(title) {
            action(model)
            model.controls.reveal()
        }
        .keyboardShortcut(shortcut.flatMap { hasShortcuts ? KeyboardShortcut($0, modifiers: .command) : nil })
    }
}
