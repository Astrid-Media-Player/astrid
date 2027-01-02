//
//  PlayerChromeStyles.swift
//  Astrid
//

import SwiftUI

/// The centred confirm flash on a play/pause transition: a white play triangle
/// when playback resumes and a white pause glyph when it pauses, held briefly
/// then faded out (~0.4 s). Pointer-events disabled — it is a transient signal.
struct PlayPauseFlashView: View {
    let flash: PlayerModel.PlayPauseFlash?

    @State private var displayed: PlayerModel.PlayPauseFlash?
    @State private var opacity: Double = 0

    var body: some View {
        Group {
            if let displayed {
                PhosphorIcon(name: displayed.isPause ? .pauseFill : .playFill)
                    .frame(width: 96, height: 96)
                    .foregroundStyle(.white)
                    .shadow(color: .black.opacity(0.45), radius: 12, y: 4)
                    .opacity(opacity)
            }
        }
        .onChange(of: flash) { _, newValue in
            guard let newValue else { return }
            displayed = newValue
            opacity = 1
            withAnimation(.easeOut(duration: 0.4).delay(0.15)) {
                opacity = 0
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// The overlay for sidecar and converted subtitles: the cue on screen, placed
/// at the bottom (or wherever the document's cue settings ask) with a legible
/// shadow so it reads over bright and dark frames alike.
struct SubtitleOverlay: View {
    let text: String
    let anchor: SubtitleCueAnchor
    let dynamicRange: String?
    /// Insets from the picture's edges; the full player keeps the cue clear
    /// of the bottom control bar, the mini card uses tight ones.
    var topInset: CGFloat = 96
    var bottomInset: CGFloat = 150
    var horizontalInset: CGFloat = 40
    /// Scales the viewer's preferred subtitle size to the picture's size (the
    /// mini card is smaller than the full player).
    var fontScale: CGFloat = 1
    /// How much of a long cue is drawn before it is cut with an ellipsis.
    var limits: SubtitleCueDisplay.Limits = SubtitleCueDisplay.full

    /// The viewer's remembered size and opacity, applied live to the cue. Read
    /// from the shared holder so the overlay follows a change made from the
    /// native control or the Settings screen without the overlay's call site
    /// changing.
    @State private var appearance = SubtitleAppearance.shared

    var body: some View {
        GeometryReader { bounds in
            let position = appearance.value.position
            let top = position == "top" || (position == "bottom" && anchor == .top)
            let middle = position == "bottom" && anchor == .middle
            let bottom = position == "lower-third" ? max(bottomInset, bounds.size.height / 3) : bottomInset
            cue
                .padding(.top, top ? topInset : 0)
                .padding(.bottom, top || middle ? 0 : bottom)
                .frame(maxWidth: .infinity, maxHeight: .infinity,
                       alignment: top ? .top : middle ? .center : .bottom)
        }
        .padding(.horizontal, horizontalInset)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityIdentifier("player-subtitle-cue")
        .accessibilityLabel(displayText)
    }

    /// The cue text bounded to what the overlay can legibly draw; a very long
    /// raw cue is shown as an excerpt with "…" rather than spilling over the
    /// picture.
    private var displayText: String {
        SubtitleCueDisplay.text(text, limits: limits)
    }

    private var cueFont: Font {
        let size = max(12, appearance.size * fontScale)
        switch appearance.value.fontFamily {
        case "sans-serif": return .system(size: size, weight: .semibold)
        case "serif": return .system(size: size, weight: .semibold, design: .serif)
        case "monospace": return .system(size: size, weight: .semibold, design: .monospaced)
        default: return .custom(appearance.value.fontFamily, size: size).weight(.semibold)
        }
    }

    private var cue: some View {
        let style = appearance.value
        let background = color(style.backgroundColor).opacity(Double(style.backgroundOpacity) / 100)
        let edge = style.textOutline ? color(style.textOutlineColor) : .clear
        let outline = style.backgroundStyle == "outline" ? background : .clear
        return Text(displayText)
            .font(cueFont)
            .foregroundStyle(color(style.fontColor))
            .multilineTextAlignment(.center)
            .lineSpacing(3)
            .modifier(SubtitleStroke(color: edge, width: 1))
            .modifier(SubtitleStroke(color: outline, width: 1.5))
            .shadow(color: style.backgroundStyle == "shadow" ? background : .clear, radius: 3, y: 2)
            .compositingGroup()
            .opacity(appearance.opacity)
            .padding(.horizontal, 12)
            .padding(.vertical, 4)
            .background {
                if appearance.value.backgroundStyle == "box" {
                    RoundedRectangle(cornerRadius: 6).fill(background)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            // The bounds are applied to the text already; these are the layout
            // backstop so no cue can ever grow past what fits.
            .lineLimit(limits.maxLines)
            .truncationMode(.tail)
    }

    private func color(_ hex: String) -> Color {
        let digits = String(hex.dropFirst())
        guard digits.count == 6, let value = UInt64(digits, radix: 16) else { return .white }
        let scale = appearance.brightness.scale(for: dynamicRange) / 255
        return Color(
            red: Double((value >> 16) & 0xff) * scale,
            green: Double((value >> 8) & 0xff) * scale,
            blue: Double(value & 0xff) * scale)
    }
}

private struct SubtitleStroke: ViewModifier {
    let color: Color
    let width: CGFloat

    func body(content: Content) -> some View {
        if color == .clear {
            content
        } else {
            content
                .shadow(color: color, radius: 0, x: width)
                .shadow(color: color, radius: 0, x: -width)
                .shadow(color: color, radius: 0, y: width)
                .shadow(color: color, radius: 0, y: -width)
        }
    }
}

/// A player header line that opens what it names: brightens on hover and
/// shows the pointing hand.
struct PlayerTextLinkButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        PlayerTextLinkBody(configuration: configuration)
    }
}

private struct PlayerTextLinkBody: View {
    let configuration: PlayerTextLinkButtonStyle.Configuration
    @State private var isHovered = false

    var body: some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.6 : (isHovered ? 1 : 0.88))
            .onHover { isHovered = $0 }
            .pointingHand()
            .animation(.easeInOut(duration: 0.12), value: isHovered)
            .animation(.easeInOut(duration: 0.12), value: configuration.isPressed)
    }
}

extension View {
    @ViewBuilder func playerIconStyle(mini: MiniPlayerIconStyle.Appearance?) -> some View {
        if let mini {
            buttonStyle(MiniPlayerIconStyle(appearance: mini)).focusEffectDisabled()
        } else {
            buttonStyle(PlayerIconButtonStyle())
        }
    }
}

/// A mini-player control: a soft round wash under the pointer and the hand.
struct MiniPlayerIconStyle: ButtonStyle {
    enum Appearance { case standard, audiobook, audiobookPlayback }
    var appearance: Appearance = .standard

    func makeBody(configuration: Configuration) -> some View {
        MiniPlayerIconBody(configuration: configuration, appearance: appearance)
    }
}

private struct MiniPlayerIconBody: View {
    let configuration: MiniPlayerIconStyle.Configuration
    let appearance: MiniPlayerIconStyle.Appearance
    @State private var isHovered = false
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.isFocused) private var isFocused
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Group {
            if appearance == .standard {
                configuration.label
                    .background { Circle().fill(background) }
                    .scaleEffect(configuration.isPressed && !reduceMotion ? 0.94 : 1)
            } else {
                let feedback = MiniPlayerFeedback(
                    playback: appearance == .audiobookPlayback, enabled: isEnabled,
                    hovered: isHovered, pressed: configuration.isPressed)
                configuration.label
                    .foregroundStyle(feedback.foreground)
                    .background(feedback.fill, in: Circle())
                    .contentShape(.rect)
                    .opacity(isEnabled ? 1 : 0.45)
                    .overlay {
                        if isEnabled && isFocused {
                            Circle().stroke(AstridTokens.focusRing, lineWidth: 2).padding(-2).allowsHitTesting(false)
                        }
                    }
                    .scaleEffect(configuration.isPressed && isEnabled && !reduceMotion ? 0.92 : 1)
            }
        }
        .onHover { isHovered = $0 }
        .pointingHand()
        .animation(.easeInOut(duration: 0.12), value: isHovered)
        .animation(.easeInOut(duration: 0.12), value: configuration.isPressed)
    }

    private var background: Color {
        if configuration.isPressed { return AstridTokens.pressedWash }
        return isHovered ? AstridTokens.hoverWash : .clear
    }
}

/// The filled Play/Pause disc must change its own colour on hover.
struct MiniPlayerFeedback {
    let foreground: Color
    let fill: Color

    init(playback: Bool, enabled: Bool, hovered: Bool, pressed: Bool) {
        if enabled && pressed {
            foreground = AstridTokens.accentContrast
            fill = AstridTokens.accent.opacity(0.33)
        } else if playback {
            foreground = AstridTokens.background
            fill = enabled && hovered ? AstridTokens.accentText : AstridTokens.textPrimary
        } else {
            foreground = enabled && hovered ? AstridTokens.accentText : AstridTokens.textPrimary
            fill = enabled && hovered ? AstridTokens.accentSoft : .clear
        }
    }
}
