//
//  InWindowPlayer.swift
//  Astrid
//

import AetherEngine
import AppKit
import AVFoundation
import SwiftUI

/// The player as it appears inside the app window.
///
/// Two shapes of one player: the full view while watching, and a mini bar once
/// the person goes back to browsing. Both host the app's single `AVPlayerLayer`,
/// so moving between them never restarts the stream.
struct InWindowPlayer: View {
    @Bindable var stage: PlaybackStage
    /// Opens a catalogue item, so the header is a way into what is playing
    /// rather than a label. Opening collapses to the mini bar: the picture
    /// keeps playing while the person reads the page it came from.
    var openItem: (String) -> Void = { _ in }

    var body: some View {
        if let model = stage.model {
            if let request = stage.currentRequest, let book = request.watch.audiobookTimeline, stage.mode != .hidden {
                AudiobookPlayer(stage: stage, model: model, request: request, book: book)
            } else {
                switch stage.mode {
                case .hidden:
                    EmptyView()
                case .full:
                    fullPlayer(model)
                case .mini:
                    PictureInPicturePlayer(stage: stage, model: model)
                }
            }
        }
    }

    private func fullPlayer(_ model: PlayerModel) -> some View {
        FullPlayerView(stage: stage, model: model, openItem: openItem)
    }
}

private struct FullPlayerView: View {
    @Bindable var stage: PlaybackStage
    let model: PlayerModel
    let openItem: (String) -> Void

    /// Last pointer position on screen. Hiding the window's title bar shifts
    /// the player, which re-reports the pointer at a new local point;
    /// comparing screen positions keeps that from counting as a move.
    @State private var lastPointerLocation: CGPoint?
    /// Whether the window is in, or entering, full screen.
    @State private var isFullScreen = false

    @State private var statsAnchor: CGPoint?
    @State private var showsStats = false

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityVoiceOverEnabled) private var usesVoiceOver
    @Environment(\.accessibilitySwitchControlEnabled) private var usesSwitchControl

    private var controls: PlayerControlsVisibility { model.controls }

    private let chromeAnimation = Animation.easeOut(duration: 0.12)

    var body: some View {
        ZStack {
            Color.black
            if model.showsPlayingNext {
                PlayingNextBackdrop(model: model)
                    .transition(.opacity)
            }
            picture
            // Dim only the picture while the controls are visible.
            Color.black
                .opacity(controls.isShown ? 0.12 : 0)
                .animation(chromeAnimation, value: controls.isShown)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
                .zIndex(0.5)

            // Keep the rendering surface mounted underneath the loading artwork.
            if model.isWaitingForPlayback {
                PlayerLoadingBackdrop(url: model.backdropURL, server: model.artworkServer,
                                      mediaID: model.itemID, title: model.title,
                                      status: model.stage.spinnerLabel, progress: model.startupFraction)
                    .overlay(alignment: .topTrailing) {
                        PlayerFullScreenButton(isFullScreen: isFullScreen, onToggleFullScreen: toggleFullScreen)
                            .padding(24)
                    }
                    .transition(.opacity)
                    .zIndex(6)
            } else if let channel = model.channel, let message = channel.message {
                PlayerChannelMessage(channel: channel, message: message)
                    .transition(.opacity)
                    .zIndex(3.2)
            } else if model.wantsToPlay, model.stage.showsActivity {
                // No artwork to show: the restrained state indicator over the
                // black surface while connecting, preparing or buffering.
                PlayerStateIndicator(stage: model.stage)
                    .transition(.opacity)
                    .zIndex(1)
            }

            PlayerOutageNotice(model: model)
                .frame(maxHeight: .infinity, alignment: .top)
                .padding(.top, 30)
                .zIndex(7)

            // The centred confirm flash on a play/pause transition, over the
            // picture and under the chrome. It never takes clicks.
            PlayPauseFlashView(flash: model.playPauseFlash)
                .zIndex(2.5)

            if showsStats {
                PlayerStatsPanel(model: model, surface: stage.playerSurface) {
                    showsStats = false
                }
                .padding(.horizontal, 24)
                .padding(.top, 80)
                .padding(.bottom, 116)
                .zIndex(3.8)
            }

            // An open player menu (subtitles / settings) is drawn as an Astrid
            // dialog over the picture: scrim + surfaceOverlay card, not a native
            // popover. It sits above the chrome so its scrim covers the bars.
            if let menu = model.openMenu, menu.isCompactMenu {
                AstridDialogScrim(onDismiss: dismissMenu) {
                    AstridPlayerMenu(menu: menu, model: model)
                }
                .transition(.opacity)
                .zIndex(4)
            } else if model.openMenu == .browseSubtitles, let browser = model.subtitleBrowser {
                // The subtitle browser: a large standalone Astrid dialog over
                // the picture (sections like a Settings page).
                // The menu value is treated as open by the chrome and the
                // keyboard handling, so playback shortcuts stay suppressed.
                SubtitleBrowseDialog(title: model.title, browser: browser, onDismiss: dismissMenu)
                    .id(ObjectIdentifier(browser))
                    .transition(.opacity)
                    .zIndex(4)
            }

            // A click on the picture closes the episode panel instead of
            // pausing. The controls above this stay live.
            if model.openMenu == .episodes {
                Color.clear
                    .contentShape(.rect)
                    .onTapGesture { model.closeEpisodes() }
                    .accessibilityHidden(true)
                    .zIndex(2.9)
            }

            // The chrome: the header above, the controls below, over the
            // picture. It fades as one; hidden, it takes no clicks and the
            // picture is the whole player.
            VStack(spacing: 0) {
                PlayerHeader(model: model, stage: stage, isFullScreen: isFullScreen,
                             onToggleFullScreen: toggleFullScreen)
                // The empty space between the header and the bar is
                // click-through: a click on the picture still plays/pauses (the
                // surface underneath owns that gesture), and a pointer over the
                // picture never pins the controls.
                Spacer(minLength: 0)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    // Follow the actual bar heights, including wrapped controls.
                    .pointingHand(!model.isWaitingForPlayback && model.openMenu == nil && statsAnchor == nil)
                    .allowsHitTesting(false)
                    .overlay(alignment: .bottomTrailing) { EpisodeSwitcherLayer(model: model) }
                    .zIndex(1)
                PlayerControls(model: model,
                               onToggleFullScreen: toggleFullScreen,
                               onOpenItem: openItem,
                               onMenuOpen: { isOpen in
                                   controls.setMenuOpen(isOpen)
                                   if !isOpen { controls.reveal() }
                               },
                               onMenuClose: { controls.setMenuOpen(false); controls.reveal() })
            }
            .opacity(controls.isShown && !model.isWaitingForPlayback ? 1 : 0)
            .allowsHitTesting(controls.isShown && !model.isWaitingForPlayback)
            .accessibilityHidden(!controls.isShown || model.isWaitingForPlayback || model.openMenu != nil)
            .animation(chromeAnimation, value: controls.isShown)
            .zIndex(3)

            if let offer = model.skipper.offer, !model.showsPlayingNext, !model.isWaitingForPlayback,
               model.openMenu != .episodes,
               controls.isShown || offer.isProminent(at: model.positionSeconds) {
                PlayerMarkerButton(model: model, offer: offer)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                    .padding(.trailing, 32)
                    .padding(.bottom, controls.isShown ? 150 : 48)
                    .animation(chromeAnimation, value: controls.isShown)
                    .transition(.opacity)
                    .zIndex(3.4)
            }

            if model.showsPlayingNext, model.openMenu != .episodes, let next = model.playingNext {
                GeometryReader { proxy in
                    PlayerPlayingNextCard(model: model, item: next)
                        .frame(width: min(520, proxy.size.width * 0.43), height: max(0, proxy.size.height - 224))
                        .position(x: proxy.size.width * 0.73, y: proxy.size.height / 2)
                }
                .transition(reduceMotion ? .opacity : .opacity.combined(with: .offset(y: 20)))
                .zIndex(3.5)
            }
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.45), value: model.showsPlayingNext)
        // The player always fills the window. A state overlay appearing over
        // the picture (the buffering spinner, the artwork backdrop) must never
        // size the player: the frame pins it to the window and clips anything
        // that would draw outside.
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipped()
        .overlay {
            if model.openMenu == nil {
                PlayerStatsMenu(anchor: $statsAnchor, showsStats: $showsStats)
            }
        }
        .onChange(of: model.openMenu) { statsAnchor = nil }
        .onChange(of: statsAnchor != nil) { _, open in
            controls.setMenuOpen(open || model.openMenu != nil)
            controls.reveal()
        }
        .animation(.easeInOut(duration: 0.25), value: model.isWaitingForPlayback)
        .animation(.easeInOut(duration: 0.18), value: model.stage.showsActivity)
        // Escape closes an open menu dialog first, then leaves native full
        // screen, then dismisses the player.
        .onExitCommand {
            if model.isWaitingForPlayback {
                stage.stop()
            } else if statsAnchor != nil {
                statsAnchor = nil
            } else if model.openMenu == .episodes {
                model.stepBackFromEpisodes()
            } else if model.openMenu != nil {
                dismissMenu()
            } else if model.showsPlayingNext {
                model.dismissPlayingNext()
            } else if isFullScreen {
                toggleFullScreen()
            } else {
                stage.minimise()
            }
        }
        .accessibilityIdentifier("player-full")
        // Every mouse move over the player brings the controls up and
        // re-arms the quiet period; `onHover` only reports the pointer
        // entering the window.
        .onContinuousHover { phase in
            switch phase {
            case .active:
                let location = NSEvent.mouseLocation
                guard location != lastPointerLocation else { return }
                lastPointerLocation = location
                controls.reveal()
            case .ended:
                // Keep the last position: leaving the window does not count as
                // a move, and the quiet period continues.
                controls.pointerLeftPlayer()
            }
        }
        // Hide the pointer with the controls, like a native player; the next
        // move brings both back.
        .onChange(of: controls.isShown) { _, showing in
            if !showing { NSCursor.setHiddenUntilMouseMoves(true) }
        }
        // In full screen the title bar and toolbar come and go with the
        // controls, so the picture has the screen to itself while hidden. In a
        // window, when the controls are hidden the title bar returns as the
        // plain "Astrid" title.
        .background(PlayerFullScreenBridge(hidesToolbar: !controls.isShown) { fullScreen in
            isFullScreen = fullScreen
        })
        .onAppear { controls.reveal() }
        .onChange(of: usesVoiceOver || usesSwitchControl, initial: true) { _, isOn in
            controls.setAssistiveNavigation(isOn)
        }
        // The countdown to the next episode has to be seen to be stopped.
        .onChange(of: model.showsPlayingNext && model.stage == .ended) { _, isCountingDown in
            if isCountingDown { model.closeEpisodes() }
        }
        .onDisappear {
            model.closeEpisodes()
            if statsAnchor != nil { controls.setMenuOpen(false) }
        }
    }

    /// Keep the engine mounted as the picture and captions move together.
    private var picture: some View {
        GeometryReader { proxy in
            let compact = model.showsPlayingNext
            let size = proxy.size
            let layout = PlayingNextPictureLayout(size: size, compact: compact)
            ZStack {
                Color.black
                PlayerSurfaceView(stage: stage)
                    .disabled(model.isWaitingForPlayback)
                    .contentShape(.rect)
                    .onTapGesture {
                        controls.reveal()
                        model.togglePlayback()
                    }
                    .accessibilityLabel(model.playbackToggleLabel)
                    .accessibilityAddTraits(model.canTogglePlayback ? .isButton : [])
                    .accessibilityHidden(model.openMenu != nil)
                    .accessibilityIdentifier("player-surface")
                if let channel = model.channel, channel.showsScreenLogo, let logo = channel.screenLogo {
                    PlayerScreenLogo(model: model, channel: channel, logo: logo, bounds: layout.surfaceSize, isCovered: controls.isShown)
                        .zIndex(3)
                }
                if model.isOverlaySubtitleActive, let frame = model.pgsFrame {
                    PGSOverlay(frame: frame, aspect: model.pictureAspect, bottomInset: controls.isShown && !compact ? 112 : 0)
                        .zIndex(3.75)
                } else if model.isOverlaySubtitleActive {
                    ForEach(model.captions) { caption in
                        SubtitleOverlay(text: caption.text, anchor: caption.anchor,
                                        dynamicRange: model.plan?.effectiveRecipe?.dynamicRange ?? model.plan?.source?.dynamicRange)
                            .allowsHitTesting(false)
                            .zIndex(3.75)
                    }
                }
            }
            // Animate the composite, never the AVKit display layer's bounds.
            .frame(width: layout.surfaceSize.width, height: layout.surfaceSize.height)
            .scaleEffect(layout.scale)
            .frame(width: layout.surfaceSize.width * layout.scale, height: layout.surfaceSize.height * layout.scale)
            .clipShape(RoundedRectangle(cornerRadius: compact ? 16 : 0, style: .continuous))
            .overlay {
                if compact {
                    RoundedRectangle(cornerRadius: 16).strokeBorder(AstridTokens.border)
                }
            }
            .position(layout.center)
        }
    }

    private func toggleFullScreen() {
        NSApp.keyWindow?.toggleFullScreen(nil)
    }

    /// Closes an open menu dialog and re-arms the quiet period. The picker
    /// rows themselves close the dialog via `model.closeMenu()`; this is the
    /// scrim-tap path, which also relents the chrome's menu-open pin.
    private func dismissMenu() {
        if model.openMenu == .browseSubtitles {
            // The viewer closed the browse dialog: the provider probe and any
            // search in flight are cancelled. A download already sent is
            // never replayed; the session still finishes its handoff and
            // the confirmation is shown by the player's notice bar.
            model.subtitleBrowser?.dismiss()
            model.closeSubtitleBrowser()
            return
        }
        model.closeMenu()
        controls.setMenuOpen(false)
        controls.reveal()
    }
}

/// The picture surface for the current plan's engine: AVPlayer's layer for
/// the AVFoundation path, AetherEngine's own view for the containers it
/// cannot demux.
struct PlayerSurfaceView: View {
    @Bindable var stage: PlaybackStage

    var body: some View {
        if stage.playerSurface == .aether, let aether = stage.aetherEngine {
            AetherPlayerSurface(engine: aether)
        } else {
            PlayerLayerHost(layer: stage.playerLayer)
        }
    }
}

/// Reports whether the player window is in full screen and hides its toolbar
/// there while `hidesToolbar` is set, mirroring the official macOS player.
///
/// In full screen AppKit moves the title bar and toolbar into a separate strip
/// across the top of the screen; SwiftUI's toolbar visibility modifiers do not
/// reach it, so this hides the window's `NSToolbar` directly and puts it back
/// whenever full screen ends or the player goes.
struct PlayerFullScreenBridge: NSViewRepresentable {
    let hidesToolbar: Bool
    let onFullScreenChange: @MainActor (Bool) -> Void

    func makeNSView(context: Context) -> BridgeView { BridgeView(onFullScreenChange: onFullScreenChange) }

    func updateNSView(_ nsView: BridgeView, context: Context) {
        nsView.onFullScreenChange = onFullScreenChange
        nsView.hidesToolbar = hidesToolbar
    }

    static func dismantleNSView(_ nsView: BridgeView, coordinator: ()) {
        nsView.restoreToolbar()
    }

    final class BridgeView: NSView {
        var onFullScreenChange: @MainActor (Bool) -> Void
        var hidesToolbar = false {
            didSet { if oldValue != hidesToolbar { applyToolbarVisibility() } }
        }
        private var observers: [NSObjectProtocol] = []
        private var isFullScreen = false
        /// This bridge hid the toolbar, so it is ours to show again. A toolbar
        /// the user hid before the player opened stays hidden.
        private var didHideToolbar = false

        init(onFullScreenChange: @escaping @MainActor (Bool) -> Void) {
            self.onFullScreenChange = onFullScreenChange
            super.init(frame: .zero)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

        deinit {
            observers.forEach(NotificationCenter.default.removeObserver)
        }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewWillMove(toWindow newWindow: NSWindow?) {
            if newWindow == nil { restoreToolbar() }
            super.viewWillMove(toWindow: newWindow)
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            observers.forEach(NotificationCenter.default.removeObserver)
            observers = []
            guard let window else { return }
            let center = NotificationCenter.default
            observers = [
                center.addObserver(forName: NSWindow.didEnterFullScreenNotification, object: window, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated { self?.setFullScreen(true) }
                },
                center.addObserver(forName: NSWindow.willExitFullScreenNotification, object: window, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated { self?.setFullScreen(false) }
                }
            ]
            // After SwiftUI finishes the update that placed this view.
            DispatchQueue.main.async { [weak self, weak window] in
                guard let self, let window else { return }
                self.setFullScreen(window.styleMask.contains(.fullScreen))
            }
        }

        /// Puts the toolbar back for the pages behind the player.
        func restoreToolbar() {
            guard didHideToolbar else { return }
            didHideToolbar = false
            if let toolbar = window?.toolbar, !toolbar.isVisible {
                toolbar.isVisible = true
            }
        }

        private func setFullScreen(_ fullScreen: Bool) {
            isFullScreen = fullScreen
            applyToolbarVisibility()
            onFullScreenChange(fullScreen)
        }

        private func applyToolbarVisibility() {
            guard let toolbar = window?.toolbar else { return }
            if isFullScreen && hidesToolbar {
                if toolbar.isVisible {
                    toolbar.isVisible = false
                    didHideToolbar = true
                }
            } else {
                restoreToolbar()
            }
        }
    }
}

/// The line under the player's title: the series and the episode numbering,
/// once. `WatchState.subtitleLine` already names the show for an episode
/// ("The Show · S2E5"), so the series title is not prepended a second time when
/// the subtitle already starts with it.
nonisolated enum PlayerContextLine {
    static func text(seriesTitle: String, subtitle: String?) -> String {
        let subtitle = subtitle?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if subtitle.isEmpty { return seriesTitle }
        if subtitle.hasPrefix(seriesTitle) { return subtitle }
        return "\(seriesTitle) · \(subtitle)"
    }
}
