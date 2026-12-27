//
//  PlayerScreenLogo.swift
//  Astrid
//
//  A scheduled channel's logo in the corner of its picture (`docs/tv-api.md`,
//  "On-screen logo"). The server says how it looks and when it shows.
//

import SwiftUI

/// It follows the position in the file, so every viewer sees it over the same
/// pictures, and hides while controls cover the picture.
struct PlayerScreenLogo: View {
    let model: PlayerModel
    let channel: PlayerChannel
    let logo: PlayerChannel.ScreenLogo
    let bounds: CGSize
    let isCovered: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if let area = Self.area(of: logo.style, in: bounds, pictureAspect: model.pictureAspect) {
            TimelineView(.periodic(from: .now, by: 1)) { context in
                let isUp = isUp(at: context.date)
                // Always there and faded, so that it is loaded before it is due.
                image(in: area, shift: Self.shift(at: context.date))
                    .opacity(isUp ? logo.style.opacityPercent / 100 : 0)
                    .animation(reduceMotion ? nil : .easeInOut(duration: 0.8), value: isUp)
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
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
            .shadow(color: .black.opacity(0.45), radius: area.width * 0.0015)
            .padding(isLeft ? .leading : .trailing, area.width * style.marginXPercent / 100)
            .padding(isTop ? .top : .bottom, area.width * style.marginYPercent / 100)
            .frame(width: area.width, height: area.height, alignment: alignment)
            .offset(x: shift.width * area.width, y: shift.height * area.width)
            .position(x: area.midX, y: area.midY)
    }

    private func isUp(at now: Date) -> Bool {
        let position = model.positionSeconds
        guard model.hasVideo, !isCovered else { return false }
        if logo.style.showOnTune, !Self.isQuiet(logo.style, position: position, markers: channel.markers) {
            // Counted from when it can first be seen, once for each tune.
            if channel.logoTunedAt == nil, model.isPlaying { channel.logoTunedAt = now }
            if let tuned = channel.logoTunedAt, now.timeIntervalSince(tuned) < logo.style.showSeconds { return true }
        }
        return Self.isDue(logo.style, position: position, markers: channel.markers)
    }

    /// The fitted picture, or the whole player. Nil until the aspect is known,
    /// and for a placement this build does not know.
    nonisolated static func area(of style: TVOnScreenLogo, in bounds: CGSize, pictureAspect: CGFloat) -> CGRect? {
        guard ["top_left", "top_right", "bottom_left", "bottom_right"].contains(style.corner),
              ["color", "white"].contains(style.style), bounds.width > 0, bounds.height > 0 else { return nil }
        switch style.anchor {
        case "screen": return CGRect(origin: .zero, size: bounds)
        case "picture":
            guard pictureAspect > 0 else { return nil }
            let width = min(bounds.width, bounds.height * pictureAspect)
            let height = width / pictureAspect
            return CGRect(x: (bounds.width - width) / 2, y: (bounds.height - height) / 2, width: width, height: height)
        default: return nil
        }
    }

    /// Whether the logo keeps off an intro, a recap, credits or a preview now.
    nonisolated static func isQuiet(_ style: TVOnScreenLogo, position: Double, markers: [MarkerSpan]) -> Bool {
        style.avoidCredits && markers.contains { $0.contains(position) }
    }

    /// One showing for each period of the file. One due inside a marker comes up
    /// when that ends, unless its period is over by then.
    nonisolated static func isDue(_ style: TVOnScreenLogo, position: Double, markers: [MarkerSpan] = []) -> Bool {
        guard position >= 0, !isQuiet(style, position: position, markers: markers) else { return false }
        if style.everySeconds <= 0 { return true }
        var start = (position / style.everySeconds).rounded(.down) * style.everySeconds
        if style.avoidCredits {
            for marker in markers where marker.contains(start) { start = marker.end }
        }
        return position >= start && position < start + style.showSeconds
    }

    /// Moves the logo a little every few minutes, by the device's clock, so its
    /// edges never rest on the same pixels for long. In shares of the picture's width.
    nonisolated static func shift(at now: Date) -> CGSize {
        let steps: [(CGFloat, CGFloat)] = [(0, 0), (1, 0), (1, 1), (0, 1), (-1, 1), (-1, 0), (-1, -1), (0, -1), (1, -1)]
        let step = steps[Int(max(0, now.timeIntervalSince1970) / 180) % steps.count]
        return CGSize(width: step.0 * 0.002, height: step.1 * 0.002)
    }
}
