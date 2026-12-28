//
//  PlayerStatusViews.swift
//  Astrid
//

import SwiftUI

/// A message above the controls: a degradation warning, or why playback stopped.
///
/// Rendered as an Astrid inline notice: a tone glyph (`Info`/`Warning`/
/// `WarningCircle`), a dark overlay surface, caption text, and the
/// action as a subtle Astrid button rather than a bordered macOS one.
struct PlayerNoticeBar: View {
    let notice: PlaybackNotice
    var onAction: () -> Void = {}
    var onSecondaryAction: () -> Void = {}
    var dismiss: (() -> Void)?

    var body: some View {
        HStack(spacing: 10) {
            PhosphorIcon(name: icon)
                .frame(width: 18, height: 18)
                .foregroundStyle(toneColor)
                .accessibilityHidden(true)
            Text(notice.message)
                .font(AstridFont.text(.callout, weight: .medium))
                .foregroundStyle(AstridTokens.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
            if let label = notice.secondaryActionLabel {
                Button(label, action: onSecondaryAction)
                    .font(AstridFont.text(.caption2, weight: .medium))
                    .foregroundStyle(AstridTokens.textSecondary)
                    .layoutPriority(1)
                    .buttonStyle(PlayerPromptButtonStyle(hoverFill: AstridTokens.surfaceActive,
                                                        baseFill: AstridTokens.surfaceRaised, padded: true))
                    .accessibilityIdentifier("player-notice-secondary-action")
            }
            if let label = notice.actionLabel {
                Button(label, action: onAction)
                    .font(AstridFont.text(.caption2, weight: .medium))
                    .foregroundStyle(AstridTokens.accentContrast)
                    .layoutPriority(1)
                    .buttonStyle(PlayerPromptButtonStyle(hoverFill: AstridTokens.accentHover,
                                                        baseFill: AstridTokens.accent, padded: true))
                    .accessibilityIdentifier("player-notice-action")
            }
            if let dismiss {
                DialogIconButton(icon: .xmark, size: 15, frame: 28, label: L10n.string("Dismiss"), action: dismiss)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background {
            let shape = RoundedRectangle(cornerRadius: AstridTokens.radiusLg, style: .continuous)
            shape.fill(AstridTokens.surfaceOverlay)
                .overlay(shape.strokeBorder(AstridTokens.border, lineWidth: 1))
                .shadow(color: .black.opacity(0.4), radius: 14, y: 5)
        }
        .accessibilityIdentifier("player-notice")
        .onChange(of: notice.message, initial: true) { _, message in
            var announcement = AttributedString(message)
            announcement.accessibilitySpeechAnnouncementPriority = notice.kind == .failure ? .high : .default
            AccessibilityNotification.Announcement(announcement).post()
        }
    }

    private var icon: PhosphorIcon.Name {
        switch notice.kind {
        case .information: .info
        case .success: .check
        case .warning: .warning
        case .failure: .warningCircle
        }
    }

    private var toneColor: Color {
        switch notice.kind {
        case .information: AstridTokens.textSecondary
        case .success: AstridTokens.success
        case .warning: AstridTokens.warning
        case .failure: AstridTokens.danger
        }
    }
}

/// Says the server is down for as long as it is, whether or not the controls
/// are showing. A stream that has given up shows its own failure instead.
struct PlayerOutageNotice: View {
    let model: PlayerModel

    var body: some View {
        ZStack {
            if let message = Self.message(for: model) {
                HStack(spacing: 8) {
                    PhosphorIcon(name: .warning)
                        .frame(width: 16, height: 16)
                        .foregroundStyle(AstridTokens.warning)
                    Text(message)
                        .font(AstridFont.text(.caption2, weight: .medium))
                        .foregroundStyle(AstridTokens.textPrimary)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(Capsule().fill(AstridTokens.surfaceOverlay))
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("player-outage-notice")
                .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.2), value: model.isServerUnavailable)
        .announces(Self.message(for: model))
        .allowsHitTesting(false)
    }

    static func message(for model: PlayerModel) -> String? {
        guard model.isServerUnavailable else { return nil }
        // A channel that says why it has no picture has no video loaded either.
        if model.channel?.message != nil { return L10n.string("Connection lost") }
        switch model.stage {
        case .failed, .ended: return nil
        case .playing, .paused: return L10n.string("Connection lost. Playing the video already loaded.")
        default: return L10n.string("Connection lost")
        }
    }
}

/// The state indicator shown over the picture while the player is not simply
/// playing: connecting, preparing, buffering, seeking, rebuffering, or
/// reconnecting. It never appears while paused, ended or failed so the picture
/// is left alone.
///
/// Buffering is internal playback state: it is shown as a quiet spinner with
/// no words (and only after a short delay, so a momentary wait does not
/// flash), never as a "Buffering…" toast.
struct PlayerStateIndicator: View {
    let stage: PlayerModel.Stage

    var body: some View {
        if stage == .buffering || stage == .rebuffering {
            PlayerBufferingIndicator()
        } else if let label = Self.label(for: stage) {
            HStack(spacing: 8) {
                PhosphorSpinner(size: 14)
                    .foregroundStyle(.white)
                Text(label)
                    .font(AstridFont.text(.callout, weight: .medium))
                    .foregroundStyle(.white)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(Capsule().fill(AstridTokens.surfaceOverlay))
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("player-state-indicator")
            .allowsHitTesting(false)
        }
    }

    /// The words for something the player is actively doing. Buffering is not
    /// one of them: it has no text. Waiting for the route to connect, prepare
    /// or reconnect keeps its short, restrained label.
    static func label(for stage: PlayerModel.Stage) -> String? {
        switch stage {
        case .buffering, .rebuffering, .seeking:
            nil
        default:
            stage.spinnerLabel
        }
    }
}

/// A plain spinner over the picture for buffering and rebuffering: subtle, no
/// capsule and no words, after a short delay so a brief wait does not flash.
struct PlayerBufferingIndicator: View {
    static let showDelay: Duration = .milliseconds(500)

    @State private var isVisible = false

    var body: some View {
        Group {
            if isVisible {
                PhosphorSpinner(size: 16)
                    .foregroundStyle(.white)
                    .shadow(color: .black.opacity(0.5), radius: 8)
                    .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.2), value: isVisible)
        .task {
            try? await Task.sleep(for: Self.showDelay)
            guard !Task.isCancelled else { return }
            isVisible = true
        }
        .allowsHitTesting(false)
        .accessibilityLabel(L10n.string("Waiting for video"))
        .accessibilityIdentifier("player-buffering-indicator")
    }
}
