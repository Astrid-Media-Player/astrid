//
//  SubtitleAppearanceControl.swift
//  Astrid
//

import SwiftUI

/// The player's subtitle-appearance control: a compact "captions" button that
/// opens a popover with size and opacity sliders.
///
/// Only available for servers without synced appearance. Profile settings are
/// edited through the Subtitles pane, which can report refused writes.
struct SubtitleAppearanceControl: View {
    let model: PlayerModel
    /// The bottom padding keeps the button clear of the control bar and beside
    /// the subtitle cue, which the overlay draws at the same height.
    var bottomPadding: CGFloat = 150

    @State private var appearance = SubtitleAppearance.shared
    @State private var isPresented = false

    private var shown: Bool { model.controls.isShown && appearance.usesLocalControls }

    var body: some View {
        Button {
            model.controls.reveal()
            isPresented = true
        } label: {
            Image(systemName: "captions.bubble")
                .font(.system(size: 17, weight: .medium))
                .frame(width: 34, height: 34)
                .contentShape(.rect)
        }
        .buttonStyle(PlayerIconButtonStyle())
        .help(L10n.string("Subtitle appearance"))
        .accessibilityLabel(L10n.string("Subtitle appearance"))
        .accessibilityIdentifier("player-subtitle-appearance")
        .popover(isPresented: $isPresented, arrowEdge: .bottom) {
            SubtitleAppearancePopover()
        }
        .opacity(shown ? 1 : 0)
        .allowsHitTesting(shown)
        .accessibilityHidden(!shown)
        .animation(.easeOut(duration: 0.25), value: shown)
        .padding(.bottom, bottomPadding)
        .padding(.trailing, 24)
    }
}

/// The popover's sliders, bound straight to the shared appearance. The `get`
/// closures read the observable and the `set` closures clamp and persist, so
/// dragging a slider updates the overlay immediately and survives a relaunch.
struct SubtitleAppearancePopover: View {
    @State private var appearance = SubtitleAppearance.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(L10n.string("Subtitle appearance"))
                .font(.headline)

            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(L10n.string("Size"))
                        .font(.subheadline)
                    Spacer()
                    Text("\(Int(appearance.size.rounded())) pt")
                        .font(.subheadline.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                Slider(value: sizeBinding, in: PlayerSubtitleStore.sizeRange)
                    .accessibilityLabel(L10n.string("Subtitle text size"))
                    .accessibilityValue("\(Int(appearance.size.rounded())) points")
            }

            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(L10n.string("Opacity"))
                        .font(.subheadline)
                    Spacer()
                    Text("\(Int((appearance.opacity * 100).rounded()))%")
                        .font(.subheadline.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                Slider(value: opacityBinding, in: PlayerSubtitleStore.opacityRange)
                    .accessibilityLabel(L10n.string("Subtitle opacity"))
                    .accessibilityValue("\(Int((appearance.opacity * 100).rounded())) percent")
            }
        }
        .tint(AstridTokens.accent)
        .padding(16)
        .frame(width: 280)
    }

    private var sizeBinding: Binding<Double> {
        Binding(get: { appearance.size }, set: { appearance.setSize($0) })
    }

    private var opacityBinding: Binding<Double> {
        Binding(get: { appearance.opacity }, set: { appearance.setOpacity($0) })
    }
}
