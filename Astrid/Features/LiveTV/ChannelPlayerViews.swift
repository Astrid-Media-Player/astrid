//
//  ChannelPlayerViews.swift
//  Astrid
//
//  The parts of the player's chrome that belong to a TV channel.
//

import SwiftUI

/// The channel's logo on a plate that suits its art, or its initials when it
/// has none: the mark the browsing screens draw (`ChannelLogo.tsx`).
struct PlayerChannelBadge: View {
    let mark: PlayerChannel.Mark
    let server: ArtworkServerContext?
    var size: CGFloat = 40

    var body: some View {
        ZStack {
            if let url = mark.logoURL {
                ArtworkImageView(
                    request: ArtworkImageRequest(url: url, kind: .logo, mediaID: mark.id, server: server),
                    content: { image in
                        image.resizable().scaledToFit().padding(4)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            // Dark art needs a light plate. Light art reads on the dark one.
                            .background(mark.logoTone == "dark" ? AstridTokens.textPrimary : .clear)
                    },
                    placeholder: { initials })
            } else {
                initials
            }
        }
        .frame(width: size * 1.4, height: size)
        .background(plate)
        .clipShape(.rect(cornerRadius: AstridTokens.radiusSm))
        .accessibilityHidden(true)
    }

    private var initials: some View {
        Text(mark.initials)
            .font(AstridFont.primary(size: 14, weight: .semibold))
            .foregroundStyle(AstridTokens.textPrimary)
            .lineLimit(1)
            .minimumScaleFactor(0.6)
            .padding(.horizontal, 4)
    }

    private var plate: Color {
        guard let hue = AstridTokens.channelHue(mark.color) else { return AstridTokens.surfaceRaised }
        return AstridTokens.surfaceRaised.mix(with: hue, by: 0.7)
    }
}

/// The now-playing block for a channel: what is on, then the channel and what follows.
struct PlayerChannelDetails: View {
    let model: PlayerModel
    let channel: PlayerChannel

    var body: some View {
        HStack(spacing: 12) {
            PlayerChannelBadge(mark: channel.mark, server: model.artworkServer)
            VStack(alignment: .leading, spacing: 2) {
                Text(channel.now?.title ?? channel.name)
                    .font(AstridFont.primary(size: 16, weight: .semibold))
                    .foregroundStyle(AstridTokens.textPrimary)
                Text(channelLine)
                    .font(AstridFont.primary(size: 13))
                    .foregroundStyle(AstridTokens.textSecondary)
                if let next = channel.next {
                    Text(L10n.string("Next: {title}", arguments: ["title": next.title]))
                        .font(AstridFont.primary(size: 13))
                        .foregroundStyle(AstridTokens.textSecondary)
                }
            }
            .lineLimit(1)
        }
        .frame(maxWidth: 300, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("player-channel")
    }

    private var channelLine: String {
        guard let now = channel.now else {
            return channel.number.map { L10n.string("Channel {number}", arguments: ["number": $0]) } ?? ""
        }
        let name = [channel.number, channel.name].compactMap { $0 }.joined(separator: " ")
        return "\(name) · \(model.timeFormat.format(now.start)) – \(model.timeFormat.format(now.end))"
    }
}

/// Says whether the picture is at live, and goes there when it is not.
struct PlayerLiveButton: View {
    let model: PlayerModel
    let channel: PlayerChannel

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { _ in
            let atLive = channel.isAtLive(position: model.positionSeconds)
            Button {
                goLive()
            } label: {
                HStack(spacing: 6) {
                    Circle()
                        .fill(atLive ? AstridTokens.danger : AstridTokens.textTertiary)
                        .frame(width: 8, height: 8)
                    Text(L10n.string("Live"))
                        .font(AstridFont.primary(size: 13, weight: .semibold))
                }
                .fixedSize()
                .padding(.horizontal, 10)
                .frame(height: 44)
                .contentShape(.rect)
            }
            .buttonStyle(PlayerIconButtonStyle())
            // Not disabled: at live it is a sign, and a dimmed one would read as off.
            .allowsHitTesting(!atLive)
            .help(atLive ? L10n.string("You're watching live") : L10n.string("Go to live"))
            .accessibilityLabel(atLive ? L10n.string("You're watching live") : L10n.string("Go to live"))
            .accessibilityIdentifier("player-live")
        }
    }

    private func goLive() {
        if let live = channel.livePosition?() {
            model.seek(toSourcePosition: live)
            if !model.wantsToPlay { model.togglePlayback() }
        } else {
            channel.onGoLive()
        }
    }
}

/// Why a channel shows no picture, over the black surface.
struct PlayerChannelMessage: View {
    let channel: PlayerChannel
    let message: ChannelMessage

    var body: some View {
        VStack(spacing: 12) {
            if message.isWaiting {
                PhosphorSpinner(size: 26).foregroundStyle(AstridTokens.textSecondary)
            } else {
                PhosphorIcon(name: .warningCircle)
                    .frame(width: 30, height: 30)
                    .foregroundStyle(AstridTokens.textSecondary)
            }
            Text(message.title)
                .font(AstridFont.primary(size: 21, weight: .semibold))
                .foregroundStyle(AstridTokens.textPrimary)
            Text(message.detail)
                .font(AstridFont.primary(size: 15))
                .foregroundStyle(AstridTokens.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            if message.canRetry || message.returnsTo != nil {
                HStack(spacing: 12) {
                    if let back = message.returnsTo {
                        AstridDialogButton(label: L10n.string("Back to {channel}", arguments: ["channel": back.name])) {
                            channel.onWatch(back.id)
                        }
                    }
                    if message.canRetry {
                        AstridDialogButton(label: L10n.string("Try again"), variant: .primary) { channel.onRetry() }
                    }
                }
                .padding(.top, 6)
            }
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: 460)
        .padding(24)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("player-channel-message")
    }
}

/// A scheduled channel's logo over the picture (`docs/tv-api.md`, "On-screen
/// logo"). It follows the position in the file, so every viewer sees it over the
/// same pictures, and hides while the controls show.
struct PlayerScreenLogo: View {
    let model: PlayerModel
    let channel: PlayerChannel
    let logo: PlayerChannel.ScreenLogo
    let bounds: CGSize

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            if let area, isUp(at: context.date) {
                image(in: area, shift: Self.shift(at: context.date))
                    .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.6), value: model.controls.isShown)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func image(in area: CGRect, shift: CGSize) -> some View {
        let style = logo.style
        let side = area.width * style.widthPercent / 100
        let isLeft = style.corner.hasSuffix("left")
        let isTop = style.corner.hasPrefix("top")
        let alignment = Alignment(horizontal: isLeft ? .leading : .trailing, vertical: isTop ? .top : .bottom)
        return ArtworkImageView(
            request: ArtworkImageRequest(url: logo.url, kind: .logo, mediaID: channel.id, server: model.artworkServer),
            content: { image in
                image.renderingMode(style.style == "white" ? .template : .original).resizable().scaledToFit()
            },
            placeholder: { Color.clear })
            .foregroundStyle(.white)
            .frame(width: side, height: side, alignment: alignment)
            .opacity(style.opacityPercent / 100)
            .padding(isLeft ? .leading : .trailing, area.width * style.marginXPercent / 100)
            .padding(isTop ? .top : .bottom, area.width * style.marginYPercent / 100)
            .frame(width: area.width, height: area.height, alignment: alignment)
            .offset(shift)
            .position(x: area.midX, y: area.midY)
    }

    /// The fitted picture, or the whole player. Nil until the aspect is known,
    /// and for a placement this build does not know.
    private var area: CGRect? {
        guard ["top_left", "top_right", "bottom_left", "bottom_right"].contains(logo.style.corner),
              ["color", "white"].contains(logo.style.style) else { return nil }
        switch logo.style.anchor {
        case "screen": return CGRect(origin: .zero, size: bounds)
        case "picture":
            guard model.pictureAspect > 0, bounds.width > 0, bounds.height > 0 else { return nil }
            let width = min(bounds.width, bounds.height * model.pictureAspect)
            let height = width / model.pictureAspect
            return CGRect(x: (bounds.width - width) / 2, y: (bounds.height - height) / 2, width: width, height: height)
        default: return nil
        }
    }

    private func isUp(at now: Date) -> Bool {
        guard model.hasVideo, !model.controls.isShown else { return false }
        if logo.style.showOnTune {
            // Counted from when it can first be seen, once for each tune.
            let tuned = channel.logoTunedAt ?? now
            if channel.logoTunedAt == nil { channel.logoTunedAt = now }
            if now.timeIntervalSince(tuned) < logo.style.showSeconds { return true }
        }
        return Self.isDue(logo.style, position: model.positionSeconds)
    }

    /// One showing at the start of each period of the file.
    nonisolated static func isDue(_ style: TVOnScreenLogo, position: Double) -> Bool {
        guard position >= 0 else { return false }
        if style.everySeconds <= 0 { return true }
        return position.truncatingRemainder(dividingBy: style.everySeconds) < style.showSeconds
    }

    /// Moves the logo a little every few minutes, by the device's clock, so its
    /// edges never rest on the same pixels for long.
    nonisolated static func shift(at now: Date) -> CGSize {
        let steps: [(CGFloat, CGFloat)] = [(0, 0), (1, 0), (1, 1), (0, 1), (-1, 1), (-1, 0), (-1, -1), (0, -1), (1, -1)]
        let step = steps[Int(max(0, now.timeIntervalSinceReferenceDate) / 180) % steps.count]
        return CGSize(width: step.0 * 3, height: step.1 * 3)
    }
}
