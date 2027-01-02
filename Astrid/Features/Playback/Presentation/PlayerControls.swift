//
//  PlayerControls.swift
//  Astrid
//

import SwiftUI

/// The player's in-window controls: transport, scrubber with buffered range,
/// volume, and the subtitle and settings menus.
///
/// SwiftUI draws it, but it holds no player, no transport and no policy. Every
/// intent goes through `PlayerModel`, which forwards to the session
/// (PLAYBACK.md §4.1).
///
/// The full-width timeline sits above the transport and track controls.
struct PlayerControls: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Bindable var model: PlayerModel
    var onToggleFullScreen: () -> Void = {}
    /// Navigates to an item's page from the now-playing block (the shell
    /// minimises the player first, so playback keeps its position).
    var onOpenItem: (String) -> Void = { _ in }
    /// Fired when a menu dialog opens/closes, so the chrome keeps itself up
    /// while the dialog is open (replacing the old `NSMenu` tracking). The
    /// subtitle browser dialog is opened from inside the subtitles menu, so
    /// the latch follows the model's menu state rather than the two buttons.
    var onMenuOpen: (Bool) -> Void = { _ in }
    var onMenuClose: () -> Void = {}

    /// The scrub position while a drag is in progress.
    ///
    /// Dragging must not move the playhead on every pixel, and the reported
    /// position must not drag the thumb back mid-gesture. The value is source
    /// time, so it matches the plan's timeline (§5).
    @State private var scrubbing: Double?
    /// Keyboard focus for the whole control surface, so the transport shortcuts
    /// (Space, arrows, M, F, PgUp/PgDn) work before the viewer has clicked.
    /// Focus is given when the player appears and released when it goes, so the
    /// browsing `WKWebView` never loses first responder to the player.
    @FocusState private var isFocused: Bool

    var controls: PlayerControlsVisibility { model.controls }

    var body: some View {
        VStack(spacing: 0) {
            if let notice = model.notice, !(model.isServerUnavailable && notice == .reconnecting) {
                PlayerNoticeBar(notice: notice, onAction: model.performNoticeAction,
                                onSecondaryAction: model.performNoticeSecondaryAction,
                                dismiss: notice.isSubtitleFeedback ? { model.show(nil) } : nil)
                .transition(reduceMotion ? .identity : .opacity.combined(with: .offset(y: 6)))
                .frame(maxWidth: 640)
                .padding(.bottom, 12)
            }
            controlBar
        }
        // Include notice actions, but exclude the shortcut focus target added below.
        .focusedValue(\.playerControl, true)
        .animation(reduceMotion ? nil : .easeOut(duration: model.notice == nil ? 0.12 : 0.16), value: model.notice)
        .padding(.horizontal, 16)
        .padding(.top, 6)
        .padding(.bottom, 14)
        .frame(maxWidth: .infinity, alignment: .bottom)
        .background {
            LinearGradient(
                stops: [
                    .init(color: .clear, location: 0),
                    .init(color: AstridTokens.playerOverlay, location: 0.45),
                    .init(color: Color.black.opacity(0.88), location: 1)
                ],
                startPoint: .top, endPoint: .bottom)
                .padding(.top, -32)
                .allowsHitTesting(false)
        }
        // The bar stays for as long as the pointer is on it.
        .onHover { over in
            controls.setPointerOverControls(over)
        }
        // Keyboard control while the player has focus (macOS media-player
        // conventions): space toggles, arrows skip or change volume, M mutes,
        // F toggles full screen, and Escape is handled by the player view.
        // Focus rests on an empty view behind the controls, so that a button that
        // takes it with Keyboard Navigation on still draws its own ring.
        .background {
            Color.clear
                .focusable(model.openMenu == nil || model.openMenu == .episodes)
                .focused($isFocused)
                .focusEffectDisabled()
                .accessibilityHidden(true)
        }
        // Tab may land on a control that has faded out.
        .onKeyPress(.tab) {
            controls.revealForKeyboard()
            return .ignored
        }
        // While a menu dialog is open, the transport shortcuts must not fire
        // underneath it: a key pass returns `.ignored` (unhandled) only when no
        // menu is showing, so the dialog owns the keyboard until it closes.
        .onKeyPress { press in
            // The episode panel takes its own keys and leaves the rest, such
            // as Space and F, to the player it sits over.
            if model.openMenu == .episodes { return model.handleEpisodeKey(press.key) ? .handled : .ignored }
            return model.openMenu == nil ? .ignored : .handled
        }
        .onChange(of: model.openMenu == .episodes) { isFocused = true }
        // The subtitle browser dialog owns the keyboard while it is open (its
        // search field takes Return). Binding the menu-open latch to the open
        // state keeps the chrome from fading out under the dialog.
        .onChange(of: model.openMenu != nil) { _, isOpen in
            if isOpen {
                onMenuOpen(true)
            } else {
                onMenuClose()
                isFocused = true
            }
        }
        .onKeyPress(.space) {
            controls.reveal()
            model.togglePlayback()
            return .handled
        }
        .onKeyPress(.leftArrow) {
            controls.reveal()
            model.skipBack()
            return .handled
        }
        .onKeyPress(.rightArrow) {
            controls.reveal()
            model.skipForward()
            return .handled
        }
        .onKeyPress(.upArrow) {
            model.stepVolume(by: 0.1)
            VoiceOver.announce(model.spokenVolume)
            controls.reveal()
            return .handled
        }
        .onKeyPress(.downArrow) {
            model.stepVolume(by: -0.1)
            VoiceOver.announce(model.spokenVolume)
            controls.reveal()
            return .handled
        }
        .onKeyPress("m") {
            model.toggleMute()
            VoiceOver.announce(model.spokenVolume)
            controls.reveal()
            return .handled
        }
        .onKeyPress("f") {
            onToggleFullScreen()
            return .handled
        }
        .onKeyPress(.pageUp) {
            if let channel = model.channel { switchChannel(channel.nextChannel) } else { model.skip(by: 60) }
            return .handled
        }
        .onKeyPress(.pageDown) {
            if let channel = model.channel { switchChannel(channel.previousChannel) } else { model.skip(by: -60) }
            return .handled
        }
        // Take keyboard focus when the player appears, so the shortcuts fire
        // without a prior click. The controls exist only while the player is up
        // in full view; minimising or stopping removes this view and SwiftUI
        // hands focus back, so the browsing WKWebView is not disturbed.
        .onAppear {
            // Defer to the next main-queue turn: the view must be in the
            // window's responder chain before focus can be handed to it.
            DispatchQueue.main.async {
                isFocused = true
            }
        }
    }

    private var controlBar: some View {
        VStack(spacing: 2) {
            if !showsChannelMessage { timeline }
            // One row when the window is wide enough; the controls wrap onto a
            // second row when it is not. `ViewThatFits` prefers the full row and
            // falls back to the wrapped rows only when the full row overflows.
            // Equal side columns keep the transport centred on the player's
            // true horizontal centreline regardless of either side's width.
            ViewThatFits(in: .horizontal) {
                wideControls
                wrappedControls
            }
        }
        .foregroundStyle(.white)
    }

    private var wideControls: some View {
        HStack(spacing: 16) {
            HStack(spacing: 0) {
                nowPlayingDetails
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            transportControls.fixedSize()
            HStack(spacing: 0) {
                Spacer(minLength: 0)
                secondaryControls
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
    }

    /// The title / episode block at the far left of the bottom bar.
    @ViewBuilder
    private var nowPlayingDetails: some View {
        if let channel = model.channel {
            PlayerChannelDetails(model: model, channel: channel)
        } else {
            PlayerNowPlayingDetails(model: model, onOpenItem: onOpenItem)
        }
    }

    /// The primary transport, always one centred group in this order:
    /// previous episode, skip back, play/pause, skip forward, next episode,
    /// stop. On a TV channel the episode pair changes channel instead.
    private var transportControls: some View {
        // Six controls and a full-width title still share one row at the
        // minimum window width.
        HStack(spacing: 10) {
            if let channel = model.channel { previousChannelButton(channel) } else { previousEpisodeButton }
            PlayerSkipButton(model: model, direction: .back)
            playButton.playerControlDisabled(showsChannelMessage || !model.canTogglePlayback)
            PlayerSkipButton(model: model, direction: .forward)
            if let channel = model.channel { nextChannelButton(channel) } else { nextEpisodeButton }
            stopButton
        }
    }

    /// Stops playback and leaves the player entirely (not the mini player: the
    /// whole session ends).
    private var stopButton: some View {
        Button {
            model.stopPlayback()
        } label: {
            PhosphorIcon(name: .stopFill)
                .frame(width: 22, height: 22)
                .frame(width: 48, height: 48)
                .contentShape(.rect)
        }
        .buttonStyle(PlayerIconButtonStyle())
        .help(L10n.string("Stop watching"))
        .accessibilityLabel(L10n.string("Stop watching"))
        .accessibilityIdentifier("player-stop-button")
    }

    /// The right-hand cluster contains retry, volume, subtitles and settings.
    private var secondaryControls: some View {
        HStack(spacing: 12) {
            if model.canRetry { retryButton }
            if let channel = model.channel {
                if channel.message == nil { PlayerLiveButton(model: model, channel: channel) }
                favouriteButton(channel)
                menuButton(.channels, icon: .listBullets, label: L10n.string("Channels"))
            }
            volumeControl
            if model.episodeSwitcher != nil { episodesButton }
            if hasSubtitleMenu { subtitleMenu }
            if model.offersSettingsMenu { settingsMenu }
        }
    }

    /// The narrow-window fallback: the now-playing block leads, the transport
    /// stays centred on the first row and secondary controls wrap below.
    private var wrappedControls: some View {
        VStack(alignment: .leading, spacing: 6) {
            // Equal side columns again: a long title truncates instead of
            // running under the transport.
            HStack(spacing: 16) {
                nowPlayingDetails.frame(maxWidth: .infinity, alignment: .leading)
                transportControls.fixedSize()
                Color.clear.frame(maxWidth: .infinity, maxHeight: 0)
            }
            HStack(spacing: 12) {
                secondaryControls
                Spacer(minLength: 0)
            }
        }
    }

    // MARK: - Transport

    /// The play/pause control: white, on a soft dark disc so the white glyph
    /// reads over any picture. Dips a touch while pressed.
    private var playButton: some View {
        Button {
            model.togglePlayback()
        } label: {
            PhosphorIcon(name: model.wantsToPlay ? .pauseFill : .playFill)
                .frame(width: 34, height: 34)
                .foregroundStyle(.white)
                .frame(width: 56, height: 56)
                .background(Circle().fill(Color.black.opacity(0.35)))
        }
        .buttonStyle(PlayerPlayButtonStyle())
        .frame(width: 56, height: 56)
        .contentShape(.rect)
        .help(model.canTogglePlayback ? "\(model.playbackToggleLabel) (Space)" : model.playbackToggleLabel)
        .accessibilityIdentifier("player-play-button")
        .accessibilityLabel(model.playbackToggleLabel)
    }

    private var previousEpisodeButton: some View {
        episodeButton(
            .skipBack,
            label: L10n.string("Previous episode"),
            identifier: "player-previous-button",
            enabled: model.canGoToPreviousEpisode
        ) {
            model.goToPreviousEpisode()
        }
    }

    private var nextEpisodeButton: some View {
        episodeButton(
            .skipForward,
            label: L10n.string("Next episode"),
            identifier: "player-next-button",
            enabled: model.canGoToNextEpisode
        ) {
            model.goToNextEpisode()
        }
    }

    func episodeButton(
        _ icon: PhosphorIcon.Name,
        label: String,
        identifier: String,
        enabled: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            PhosphorIcon(name: icon)
                .frame(width: 26, height: 26)
                .frame(width: 48, height: 48)
                .contentShape(.rect)
        }
        .buttonStyle(PlayerIconButtonStyle())
        .disabled(!enabled)
        .help(label)
        .accessibilityLabel(label)
        .accessibilityIdentifier(identifier)
    }

    // MARK: - Volume

    /// The retry control, offered only after a failure that can be retried.
    private var retryButton: some View {
        Button {
            model.retry()
        } label: {
            PhosphorIcon(name: .arrowClockwise)
                .frame(width: 26, height: 26)
                .frame(width: 44, height: 44)
                .contentShape(.rect)
        }
        .buttonStyle(PlayerIconButtonStyle())
        .help(L10n.string("Try Again"))
        .accessibilityLabel(L10n.string("Try Again"))
        .accessibilityIdentifier("player-retry")
    }

    /// Picture in Picture is not offered in the chrome: the in-app mini player
    /// (`PictureInPicturePlayer`, the `.mini` mode) is Astrid's collapse. The
    /// OS-level PiP controllers and the model's `togglePictureInPicture` intent
    /// stay in place (still reachable through the bridge and Now Playing), but
    /// no control-bar button drives them.
    private var volumeControl: some View {
        PlayerVolumeControl(model: model, controls: controls)
    }

    // MARK: - Scrubber

    private var timeline: some View {
        PlayerTimelineView(model: model, controls: controls, scrubbing: $scrubbing)
    }

    // MARK: - Menus

    /// The subtitles trigger: opens the subtitles dialog (an Astrid dialog over
    /// the picture, not a native popover).
    private var subtitleMenu: some View {
        menuButton(.subtitles, icon: .subtitles, label: L10n.string("Subtitles"))
    }

    /// The settings trigger: one dialog with Quality, Audio and Speed sections.
    private var settingsMenu: some View {
        menuButton(.settings, icon: .gearSix, label: L10n.string("Settings"))
    }

    func menuButton(_ menu: PlayerModel.PlayerMenu, icon: PhosphorIcon.Name, label: String) -> some View {
        Button {
            openMenu(menu)
        } label: {
            PhosphorIcon(name: icon)
                .frame(width: 26, height: 26)
                .frame(width: 44, height: 44)
                .contentShape(.rect)
        }
        .buttonStyle(PlayerIconButtonStyle())
        .help(label)
        .accessibilityLabel(label)
        .accessibilityIdentifier("player-\(menu == .subtitles ? "subtitle" : menu.rawValue)-menu")
    }

    private func openMenu(_ menu: PlayerModel.PlayerMenu) {
        controls.reveal()
        model.openMenu(menu)
    }

}

extension PlayerControls {
    /// Opens and closes the episode panel, for an episode only.
    private var episodesButton: some View {
        episodeButton(
            .queue, label: L10n.string("Episodes"), identifier: "player-episodes-button", enabled: true
        ) {
            controls.reveal()
            model.toggleEpisodes()
        }
        .accessibilityAddTraits(model.openMenu == .episodes ? .isSelected : [])
    }

}

extension PlayerControls {
    /// A media clock: hours only when there are hours to show.
    static func clock(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds >= 0 else { return "0:00" }
        let total = Int(saturating: seconds.rounded())
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let rest = total % 60
        return hours > 0
            ? String(format: "%d:%02d:%02d", hours, minutes, rest)
            : String(format: "%d:%02d", minutes, rest)
    }

    /// The time from `position` to `duration`, written as a count-down with a
    /// leading minus (e.g. "-12:34"), so the timeline reads "elapsed — left".
    /// Never negative: a position past the end reads "-0:00", not a negative
    /// runtime.
    static func remaining(position: Double, duration: Double) -> String {
        "-" + clock(max(0, duration - position))
    }
}

/// The play/pause control: an accent-filled circle with a white glyph. No wash
/// — the circle is the control. Dips a touch while pressed.
private struct PlayerPlayButtonStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.94 : 1)
            .pointingHand()
            .animation(.easeInOut(duration: 0.12), value: configuration.isPressed)
    }
}

/// A player icon control: brightens on a soft wash under the pointer, dips a
/// touch while pressed, and shows the pointing hand.
struct PlayerIconButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        PlayerIconBody(configuration: configuration, isEnabled: isEnabled)
    }
}

private struct PlayerIconBody: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let configuration: PlayerIconButtonStyle.Configuration
    let isEnabled: Bool
    @State private var isHovered = false

    var body: some View {
        configuration.label
            .background {
                Circle()
                    .fill(background)
                    .padding(4)
            }
            .scaleEffect(configuration.isPressed && !reduceMotion && isEnabled ? 0.92 : 1)
            .opacity(isEnabled ? (isHovered ? 1 : 0.92) : 0.45)
            .onHover { isHovered = $0 }
            .pointingHand()
            .animation(.easeInOut(duration: 0.12), value: isHovered)
            .animation(.easeInOut(duration: 0.12), value: configuration.isPressed)
    }

    /// The wash follows Astrid's hover/pressed tokens, not `white.opacity`.
    private var background: Color {
        if !isEnabled { return .clear }
        if configuration.isPressed { return AstridTokens.pressedWash }
        return isHovered ? AstridTokens.hoverWash : .clear
    }
}
