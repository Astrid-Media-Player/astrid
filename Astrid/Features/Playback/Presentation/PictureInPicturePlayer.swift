//
//  PictureInPicturePlayer.swift
//  Astrid
//
//  The collapsed player: a large floating Picture in Picture card in the
//  bottom-right corner over the browsing screen, like Plex's floating player.
//

import AppKit
import SwiftUI

/// The collapsed player, Picture in Picture style like Plex: a large floating
/// card anchored in the bottom-right corner over the browsing screen instead
/// of a strip at the top.
///
/// The picture fills the card (16:9), with rounded corners and a shadow. A
/// hover scrim carries the title, a play/pause control, a way back to the full
/// player and a close button; clicking the picture itself returns to the full
/// player. The chrome fades in and out with the pointer so the picture is
/// unobstructed while watching. The same `AVPlayerLayer`/Aether surface is
/// re-parented here, so collapsing never restarts the stream.
struct PictureInPicturePlayer: View {
    @Bindable var stage: PlaybackStage
    let model: PlayerModel

    /// The floating card's size: large enough to actually watch, scaled down
    /// for smaller windows so it never covers the whole screen.
    static let defaultWidth: CGFloat = 480
    static let minimumWidth: CGFloat = 320
    static let margin: CGFloat = 20

    @FocusedValue(\.playerControl) private var playerControl
    @State private var isHovered = false
    @Environment(\.accessibilityVoiceOverEnabled) private var usesVoiceOver
    @Environment(\.accessibilitySwitchControlEnabled) private var usesSwitchControl

    private var next: PlayingNextItem? {
        model.stage == .ended && model.showsPlayingNext ? model.playingNext : nil
    }

    private var showsChrome: Bool {
        isHovered || usesVoiceOver || usesSwitchControl || playerControl == true ||
            NSApp.isFullKeyboardAccessEnabled || model.controls.isShown || next != nil
    }

    var body: some View {
        GeometryReader { geometry in
            let width = min(Self.defaultWidth, max(Self.minimumWidth, geometry.size.width * 0.4))
            let height = width * 9 / 16
            ZStack(alignment: .topLeading) {
                picture(width: width, height: height)
                    .frame(width: width, height: height)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .strokeBorder(.white.opacity(0.14), lineWidth: 1))
                    .shadow(color: .black.opacity(0.45), radius: 24, y: 12)
                    .shadow(color: .black.opacity(0.25), radius: 4, y: 2)
                    // A click on the picture returns to the full player, as
                    // Plex's floating player does.
                    .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .onTapGesture { stage.expand() }
                    .help(L10n.string("Return to the player"))
                    .accessibilityLabel(L10n.string("Return to the player"))
                    .accessibilityAddTraits(.isButton)
                    .accessibilityIdentifier("player-mini-picture")

                chrome(width: width, height: height)
                    .frame(width: width, height: height)
                    .focusedValue(\.playerControl, true)
                    .opacity(showsChrome ? 1 : 0)
                    .allowsHitTesting(showsChrome)
                    .accessibilityHidden(!showsChrome)
                    .animation(.easeOut(duration: 0.18), value: showsChrome)
                    .zIndex(2)
            }
            // Hover is tracked on the card itself, not the whole window: the
            // GeometryReader fills the window, and the chrome must appear only
            // when the pointer is over the floating picture.
            .onHover { over in
                isHovered = over
                model.controls.reveal()
            }
            .onChange(of: playerControl, initial: true) { model.controls.setControlFocus(playerControl == true) }
            .onChange(of: usesVoiceOver || usesSwitchControl, initial: true) { _, enabled in
                model.controls.setAssistiveNavigation(enabled)
            }
            // Bottom-right corner of the window, clear of the edges.
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
            .padding(Self.margin)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(L10n.string("Mini player, {title}", arguments: ["title": model.title]))
        .accessibilityIdentifier("player-mini")
    }

    /// The video itself, with the title's backdrop standing in before the
    /// first frame so the card is never black while it loads. Subtitles the
    /// app draws itself (sidecar, converted, downloaded and uploaded text)
    /// sit in the same stack directly over the picture surface, exactly as
    /// in the full player — a sibling layer outside the picture's stack can
    /// end up behind the AppKit-hosted video view.
    private func picture(width: CGFloat, height: CGFloat) -> some View {
        ZStack {
            Color.black
            PlayerSurfaceView(stage: stage)
                .zIndex(0)
            if let channel = model.channel, channel.showsScreenLogo, let logo = channel.screenLogo {
                PlayerScreenLogo(
                    model: model, channel: channel, logo: logo, bounds: CGSize(width: width, height: height),
                    isCovered: showsChrome)
                    .zIndex(0.75)
            }
            if !model.hasVideo, let url = model.backdropURL {
                ArtworkImageView(
                    request: ArtworkImageRequest(
                        url: url, kind: .backdrop, mediaID: model.itemID,
                        server: model.artworkServer),
                    content: { image in
                        image.resizable().scaledToFill()
                    },
                    placeholder: {
                        Color.black
                    }
                )
                .zIndex(0.5)
            }
            if let message = model.channel?.message {
                Text(message.title)
                    .font(AstridFont.text(.caption, weight: .medium))
                    .foregroundStyle(AstridTokens.textPrimary)
                    .multilineTextAlignment(.center)
                    .padding(20)
                    .zIndex(1)
            }
            if model.isOverlaySubtitleActive, let frame = model.pgsFrame {
                PGSOverlay(frame: frame, aspect: model.pictureAspect, bottomInset: 0)
                    .zIndex(1)
            } else if model.isOverlaySubtitleActive {
                ForEach(model.captions) { caption in
                    SubtitleOverlay(
                        text: caption.text,
                        anchor: caption.anchor,
                        dynamicRange: model.plan?.effectiveRecipe?.dynamicRange ?? model.plan?.source?.dynamicRange,
                        topInset: 24,
                        bottomInset: 24,
                        horizontalInset: 14,
                        fontScale: min(1, width / Self.defaultWidth) * 0.62,
                        limits: SubtitleCueDisplay.compact)
                        .allowsHitTesting(false)
                        .zIndex(1)
                }
            }
        }
    }

    /// The hover chrome: the title line at the top and the transport in the
    /// bottom-right, each over its own gradient so it reads on any picture.
    private func chrome(width: CGFloat, height: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            chromeHeader
            // Only the exposed picture expands the player under this cursor.
            Spacer(minLength: 0)
                .frame(maxWidth: .infinity)
                .pointingHand()
                .allowsHitTesting(false)
            if let next {
                PlayingNextActions(model: model, isMini: true)
                    .padding(14)
                    .announces(model.playingNextAnnouncement(next))
            } else {
                chromeTransport
            }
        }
        .background(next == nil ? Color.clear : AstridTokens.playerOverlay.opacity(0.88))
        .foregroundStyle(.white)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private var chromeHeader: some View {
        HStack(alignment: .top, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(next == nil ? model.title : model.playingNextHeading)
                    .font(AstridFont.text(.caption, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                if let next {
                    HStack {
                        Text(next.title).lineLimit(1)
                        if model.playingNextCountdownSeconds > 0 {
                            Text("\(model.playingNextCountdownSeconds)s")
                                .accessibilityLabel(model.countdownLabel(model.playingNextCountdownSeconds))
                        }
                    }
                    .font(AstridFont.text(.caption2, weight: .medium))
                } else if let subtitle = model.subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(AstridFont.text(.caption2, weight: .medium))
                        .foregroundStyle(Color.white.opacity(0.82))
                        .lineLimit(1)
                }
            }
            // A soft shadow behind the glyphs keeps the text readable over
            // bright or white frames; the gradient below handles the wider area.
            .shadow(color: .black.opacity(0.85), radius: 3, x: 0, y: 1)
            .shadow(color: .black.opacity(0.55), radius: 8, x: 0, y: 2)
            Spacer(minLength: 0)
            Button {
                stage.expand()
            } label: {
                PhosphorIcon(name: .arrowsOut)
                    .frame(width: 14, height: 14)
                    .frame(width: 28, height: 28)
                    .contentShape(.rect)
            }
            .buttonStyle(MiniPlayerIconStyle())
            .help(L10n.string("Return to the player"))
            .accessibilityLabel(L10n.string("Return to the player"))
            .accessibilityIdentifier("mini-player-expand")

            Button {
                stage.stop()
            } label: {
                PhosphorIcon(name: .xmark)
                    .frame(width: 14, height: 14)
                    .frame(width: 28, height: 28)
                    .contentShape(.rect)
            }
            .buttonStyle(MiniPlayerIconStyle())
            .help(L10n.string("Stop watching"))
            .accessibilityLabel(L10n.string("Stop watching"))
            .accessibilityIdentifier("mini-player-stop")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background {
            LinearGradient(
                stops: [
                    .init(color: AstridTokens.playerOverlay.opacity(0.92), location: 0),
                    .init(color: AstridTokens.playerOverlay.opacity(0.55), location: 0.55),
                    .init(color: .clear, location: 1)
                ],
                startPoint: .top,
                endPoint: .bottom)
                .allowsHitTesting(false)
        }
    }

    private var chromeTransport: some View {
        HStack {
            Spacer(minLength: 0)
            Button {
                model.togglePlayback()
            } label: {
                PhosphorIcon(name: model.wantsToPlay ? .pauseFill : .playFill)
                    .frame(width: 16, height: 16)
                    .frame(width: 32, height: 32)
                    .contentShape(.rect)
            }
            .buttonStyle(MiniPlayerIconStyle())
            .help(model.playbackToggleLabel)
            .accessibilityLabel(model.playbackToggleLabel)
            .accessibilityIdentifier("mini-player-toggle")
            .playerControlDisabled(!model.canTogglePlayback)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background {
            LinearGradient(
                stops: [
                    .init(color: .clear, location: 0),
                    .init(color: AstridTokens.playerOverlay.opacity(0.45), location: 0.4),
                    .init(color: AstridTokens.playerOverlay.opacity(0.88), location: 1)
                ],
                startPoint: .top,
                endPoint: .bottom)
                .allowsHitTesting(false)
        }
    }
}
