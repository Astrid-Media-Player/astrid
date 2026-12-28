//
//  AstridPlayerMenu.swift
//  Astrid
//

import SwiftUI

/// The subtitles / settings menu content, drawn as an Astrid dialog card
/// (surfaceOverlay, radius 20, padding 24) over the picture.
///
/// Settings expands one choice list at a time. Subtitles keeps track details visible in
/// a scrollable list with the timing and browse actions outside the scroll.
struct AstridPlayerMenu: View {
    let menu: PlayerModel.PlayerMenu
    @Bindable var model: PlayerModel
    private enum Setting { case quality, audio, chapters, speed, sound, delay, picture }
    @State private var expanded: Setting?

    var body: some View {
        AstridDialogTitle(title)
            .padding(.trailing, 28)
        switch menu {
        case .subtitles:
            if model.channel?.isLive == true { PlayerCaptionList(model: model, pick: pick) } else { subtitles }
        case .settings:
            settings
        case .channels:
            PlayerChannelList(model: model, pick: pick)
        case .browseSubtitles, .episodes:
            // Drawn by `SubtitleBrowseDialog` and `EpisodeSwitcherPanel`.
            EmptyView()
        }
    }

    private var title: String {
        switch menu {
        case .subtitles: L10n.string("Subtitles")
        case .settings: L10n.string("Settings")
        case .channels: L10n.string("Channels")
        case .browseSubtitles: L10n.string("Browse Subtitles")
        case .episodes: L10n.string("Episodes")
        }
    }

    // MARK: - Subtitles

    @ViewBuilder
    private var subtitles: some View {
        VStack(alignment: .leading, spacing: 12) {
            ViewThatFits(in: .vertical) {
                tracks.fixedSize(horizontal: false, vertical: true)
                ScrollView { tracks }
                    .scrollBounceBehavior(.basedOnSize)
            }
            if model.selectedSubtitle != nil {
                separator
                delaySection
            }
            if !model.isOfflinePlayback {
                separator
                AstridDialogActions {
                    AstridDialogButton(label: L10n.string("Browse Subtitles…")) {
                        model.openSubtitleBrowser()
                    }
                }
            }
        }
        .accessibilityIdentifier("player-subtitle-menu")
    }

    private var tracks: some View {
        VStack(spacing: 2) {
            ForEach(offRows + subtitleRows) { row in
                AstridMenuDialogRow(row: row)
            }
        }
    }

    /// Subtitle delay for the overlay-drawn subtitles (sidecar, converted,
    /// downloaded and uploaded text). Native AVPlayer tracks are drawn by the
    /// system renderer and are not retimed here, said plainly rather than
    /// showing controls that would do nothing.
    @ViewBuilder
    private var delaySection: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(L10n.string("Delay"))
                .font(AstridFont.text(.caption2, weight: .medium))
                .foregroundStyle(AstridTokens.textSecondary)
                .padding(.horizontal, 8)
            if model.isSubtitleDelaySupported {
                HStack(spacing: 8) {
                    DelayStepButton(icon: .minus, label: L10n.string("Subtitles earlier")) {
                        model.changeSubtitleDelay(by: -0.5)
                    }
                    Text(Self.delayLabel(model.subtitleDelaySeconds))
                        .font(AstridFont.text(.caption).monospacedDigit())
                        .foregroundStyle(AstridTokens.textPrimary)
                        .frame(minWidth: 74)
                        .accessibilityLabel(L10n.string(
                            "Subtitle delay {delay}",
                            arguments: ["delay": Self.delayLabel(model.subtitleDelaySeconds)]))
                    DelayStepButton(icon: .plus, label: L10n.string("Subtitles later")) {
                        model.changeSubtitleDelay(by: 0.5)
                    }
                    Spacer(minLength: 0)
                    if model.subtitleDelaySeconds != 0 {
                        AstridDialogButton(label: L10n.string("Reset"), variant: .subtle) {
                            model.onSubtitleDelayReset()
                        }
                    }
                }
                .padding(.horizontal, 8)
                .accessibilityIdentifier("player-subtitle-delay")
            } else {
                Text(L10n.string("The timing of these subtitles can't be changed."))
                    .font(AstridFont.text(.caption2))
                    .foregroundStyle(AstridTokens.textTertiary)
                    .padding(.horizontal, 8)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var offRows: [AstridMenuRowModel] {
        [AstridMenuRowModel(
            id: "off",
            title: L10n.string("Off"),
            detail: nil,
            isSelected: model.selectedSubtitle == nil,
            isEnabled: true,
            action: { pick { model.select(subtitle: nil) } }
        )]
    }

    private var subtitleRows: [AstridMenuRowModel] {
        model.subtitleChoices.map { choice in
            let disabled = (choice.track.delivery == .burnInOnly && !choice.track.isNativelySelectable && choice.detail == nil)
                || choice.track.isUnplayable
            return AstridMenuRowModel(
                id: choice.id,
                title: choice.title,
                detail: choice.detail ?? (disabled ? L10n.string("Unavailable") : nil),
                isSelected: choice.isSelected,
                isEnabled: !disabled,
                action: { pick { model.select(subtitle: choice.track) } }
            )
        }
    }

    // MARK: - Settings

    @ViewBuilder
    private var settings: some View {
        ViewThatFits(in: .vertical) {
            settingGroups.fixedSize(horizontal: false, vertical: true)
            ScrollView { settingGroups }
        }
        .accessibilityIdentifier("player-settings-menu")
    }

    private var settingGroups: some View {
        let quality = qualityRows
        let audio = audioRows
        return VStack(spacing: 8) {
            if !quality.isEmpty {
                qualitySetting(rows: quality)
                separator
            }
            if !audio.isEmpty {
                setting(.audio, label: L10n.string("Audio"), rows: audio)
                separator
            }
            if model.chapters.count > 1 {
                setting(.chapters, label: L10n.string("Chapters"), rows: model.chapterRows)
                separator
            }
            if model.channel == nil { setting(.speed, label: L10n.string("Speed"), rows: speedRows) }
            if let local = model.localPlayback { localSettings(local) }
        }
    }

    @ViewBuilder
    private func localSettings(_ local: LocalPlaybackSettings) -> some View {
        if local.canAdjustAudio {
            separator
            setting(.sound, label: L10n.string("Sound mode"), rows: [
                AstridMenuRowModel(id: "original", title: L10n.string("Original sound"), detail: nil,
                    isSelected: !local.dialogueEnhanced, isEnabled: true,
                    action: { model.onDialogueEnhancement(false) }),
                AstridMenuRowModel(id: "dialogue", title: L10n.string("Enhance dialogue"), detail: nil,
                    isSelected: local.dialogueEnhanced, isEnabled: true,
                    action: { model.onDialogueEnhancement(true) })
            ])
            separator
            PlayerSettingHeader(label: L10n.string("Audio delay"), value: Self.delayLabel(local.audioDelay),
                                expanded: expanded == .delay) {
                expanded = expanded == .delay ? nil : .delay
            }
            if expanded == .delay {
                HStack(spacing: 8) {
                    DelayStepButton(icon: .minus, label: L10n.string("Audio earlier")) {
                        model.onAudioDelaySteps(local.delaySteps - 1)
                    }
                    .disabled(local.delaySteps <= -20)
                    Text(Self.delayLabel(local.audioDelay))
                        .font(AstridFont.text(.caption).monospacedDigit())
                        .frame(minWidth: 74)
                    DelayStepButton(icon: .plus, label: L10n.string("Audio later")) {
                        model.onAudioDelaySteps(local.delaySteps + 1)
                    }
                    .disabled(local.delaySteps >= 20)
                    Spacer()
                    AstridDialogButton(label: L10n.string("Reset"), variant: .subtle) {
                        model.onAudioDelaySteps(0)
                    }
                    .disabled(local.delaySteps == 0)
                }
                .padding(.horizontal, 8)
            }
        }
        if local.canDetectBars || local.pictureFit != .off {
            separator
            let detail: String? = switch local.pictureFit {
            case .scanning: L10n.string("Scanning picture…")
            case .noBars: L10n.string("No black bars detected")
            case .insufficientFrames: L10n.string("Try again after more video has buffered.")
            default: nil
            }
            setting(.picture, label: L10n.string("Crop black bars"), rows: [
                AstridMenuRowModel(id: "off", title: L10n.string("Off"), detail: nil,
                    isSelected: local.pictureFit == .off, isEnabled: true,
                    action: { model.onPictureFit(false) }),
                AstridMenuRowModel(id: "fit", title: L10n.string("On"), detail: detail,
                    isSelected: local.pictureFit != .off, isEnabled: local.pictureFit != .scanning,
                    action: { model.onPictureFit(true) })
            ])
        }
    }

    private func setting(_ key: Setting, label: String, rows: [AstridMenuRowModel]) -> some View {
        VStack(spacing: 2) {
            PlayerSettingHeader(label: label, value: rows.first(where: \.isSelected)?.title,
                                expanded: expanded == key) {
                expanded = expanded == key ? nil : key
            }
            if expanded == key {
                ForEach(rows) { row in AstridMenuDialogRow(row: row) }
            }
        }
    }

    /// Quality shows the viewer's selected preset in the header and the
    /// server's actual dimensions and bitrate underneath, so a server encode
    /// that had to fit decoder limits never reads as the preset's nominal
    /// values.
    private func qualitySetting(rows: [AstridMenuRowModel]) -> some View {
        VStack(spacing: 2) {
            PlayerSettingHeader(
                label: L10n.string("Quality"),
                value: model.selectedQualityTitle,
                expanded: expanded == .quality
            ) {
                expanded = expanded == .quality ? nil : .quality
            }
            if let output = model.deliveredQualitySummary {
                Text(L10n.string("Playing at {output}", arguments: ["output": output]))
                    .font(AstridFont.text(.caption2))
                    .foregroundStyle(AstridTokens.textTertiary)
                    .padding(.horizontal, 8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("player-quality-output")
            }
            if expanded == .quality {
                ForEach(rows) { row in AstridMenuDialogRow(row: row) }
            }
        }
    }

    private var qualityRows: [AstridMenuRowModel] {
        guard !model.qualityChoices.isEmpty else { return [] }
        let selectedID = model.selectedQualityOptionID
        var rows = [AstridMenuRowModel(
            id: "auto",
            title: L10n.string("Auto"),
            detail: nil,
            isSelected: selectedID == "auto",
            isEnabled: true,
            action: { pick { model.select(quality: "auto") } }
        )]
        rows += model.qualityChoices.map { rung in
            AstridMenuRowModel(
                id: rung.label,
                title: rung.displayName ?? rung.label,
                detail: PlayerModel.qualityBitrateLabel(rung.bitrateKbps),
                isSelected: rung.label == selectedID,
                isEnabled: true,
                action: { pick { model.select(quality: rung.label) } }
            )
        }
        return rows
    }

    private var audioRows: [AstridMenuRowModel] {
        model.audioChoices.map { option in
            AstridMenuRowModel(
                id: "\(option.index)-\(option.id)",
                title: option.name,
                detail: nil,
                isSelected: option.isSelected,
                isEnabled: true,
                action: { pick { model.select(audio: TrackIdentity(id: option.id, index: option.index)) } }
            )
        }
    }

    private var speedRows: [AstridMenuRowModel] {
        model.speedChoices.map { rate in
            AstridMenuRowModel(
                id: String(rate),
                title: PlayerSpeedStore.label(for: rate),
                detail: nil,
                isSelected: model.isCurrentSpeed(rate),
                isEnabled: true,
                action: { pick { model.setSpeed(rate) } }
            )
        }
    }

    // MARK: - Shared pieces

    private func pick(_ action: () -> Void) {
        action()
        model.closeMenu()
    }

    private var separator: some View {
        Rectangle()
            .fill(AstridTokens.separator)
            .frame(height: 1)
            .padding(.horizontal, 8)
    }
}

extension AstridPlayerMenu {
    static func delayLabel(_ seconds: Double) -> String {
        if seconds == 0 { return L10n.string("0.0 s") }
        let sign = seconds > 0 ? "+" : "−"
        return String(format: "%@%.1f s", sign, abs(seconds))
    }
}

private struct PlayerSettingHeader: View {
    let label: String
    let value: String?
    let expanded: Bool
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Text(label)
                    .font(AstridFont.text(.callout, weight: .medium))
                    .foregroundStyle(AstridTokens.textPrimary)
                    .layoutPriority(1)
                Spacer(minLength: 0)
                Text(value ?? L10n.string("Automatic"))
                    .font(AstridFont.text(.caption))
                    .lineLimit(1)
                PhosphorIcon(name: .caretDown)
                    .frame(width: 14, height: 14)
                    .rotationEffect(.degrees(expanded ? 180 : 0))
                    .accessibilityHidden(true)
            }
            .foregroundStyle(AstridTokens.textSecondary)
            .padding(8)
            .background(isHovered ? AstridTokens.hoverWash : .clear,
                        in: RoundedRectangle(cornerRadius: AstridTokens.radiusSm))
            .contentShape(.rect)
        }
        .buttonStyle(PlayerTrackStyle())
        .onHover { isHovered = $0 }
        .pointingHand()
        .accessibilityValue(expanded ? L10n.string("Expanded") : L10n.string("Collapsed"))
    }
}

/// A plain menu row model for the dialog list.
struct AstridMenuRowModel: Identifiable {
    let id: String
    let title: String
    let detail: String?
    let isSelected: Bool
    let isEnabled: Bool
    let action: () -> Void
}

/// One row of the menu dialog: title + detail leading, a trailing Phosphor
/// check when selected, hover wash, accent-soft when selected.
struct AstridMenuDialogRow<Leading: View>: View {
    let row: AstridMenuRowModel
    @ViewBuilder var leading: Leading
    @State private var isHovered = false

    var body: some View {
        Button(action: row.action) { contents }
            .buttonStyle(PlayerTrackStyle())
            .disabled(!row.isEnabled)
            .onHover { isHovered = $0 }
            .pointingHand(row.isEnabled)
            .animation(.easeInOut(duration: 0.12), value: isHovered)
            .accessibilityAddTraits(row.isSelected ? .isSelected : [])
    }

    private var contents: some View {
        HStack(spacing: 8) {
            leading
            VStack(alignment: .leading, spacing: 1) {
                Text(row.title)
                    .font(AstridFont.text(.callout))
                    .foregroundStyle(row.isEnabled ? AstridTokens.textPrimary : AstridTokens.textTertiary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                if let detail = row.detail {
                    Text(detail)
                        .font(AstridFont.text(.caption2))
                        .foregroundStyle(AstridTokens.textTertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)
            if row.isSelected {
                PhosphorIcon(name: .check)
                    .frame(width: 15, height: 15)
                    .foregroundStyle(AstridTokens.accent)
                    .accessibilityHidden(true)
            }
        }
        .padding(.vertical, 7)
        .padding(.horizontal, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            RoundedRectangle(cornerRadius: AstridTokens.radiusSm, style: .continuous)
                .fill(background)
        }
        .contentShape(RoundedRectangle(cornerRadius: AstridTokens.radiusSm, style: .continuous))
    }

    private var background: Color {
        if row.isSelected { return AstridTokens.accentSoft }
        if isHovered, row.isEnabled { return AstridTokens.hoverWash }
        return .clear
    }
}

extension AstridMenuDialogRow where Leading == EmptyView {
    init(row: AstridMenuRowModel) { self.init(row: row) { EmptyView() } }
}

private struct PlayerTrackStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.opacity(configuration.isPressed ? 0.75 : 1)
    }
}

/// A ±0.5 s delay step in the subtitles menu: hover wash and pointing hand,
/// matching the menu rows and the dialog controls.
private struct DelayStepButton: View {
    let icon: PhosphorIcon.Name
    let label: String
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            PhosphorIcon(name: icon)
                .frame(width: 15, height: 15)
                .foregroundStyle(isHovered ? AstridTokens.textPrimary : AstridTokens.textSecondary)
                .frame(width: 26, height: 26)
                .background(RoundedRectangle(cornerRadius: AstridTokens.radiusMd, style: .continuous)
                    .fill(isHovered ? AstridTokens.hoverWash : .clear))
                .contentShape(RoundedRectangle(cornerRadius: AstridTokens.radiusMd, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .pointingHand()
        .animation(.easeInOut(duration: 0.12), value: isHovered)
        .help(label)
        .accessibilityLabel(label)
    }
}
