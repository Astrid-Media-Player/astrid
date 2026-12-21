//
//  AstridDialog.swift
//  Astrid
//

import AppKit
import SwiftUI

/// Astrid's dialog design, rendered natively: the twin of the hosted
/// frontend's `.astrid-dialog` card on an `.astrid-dialog-backdrop` scrim.
///
/// The card is `surfaceOverlay`, radius 20 (`--radius-xl`), padding 24, with a
/// title, some content, and a button row — no macOS popover arrow, material,
/// `alert` or `sheet`. It is shown as a full-screen scrim *inside the player
/// view* (above the chrome), so there is no native window and it looks like the
/// React app's dialog.
///
/// The `astridDialog` modifier drives it from a bool binding and a builder.

extension View {
    /// Presents an Astrid dialog over this view when `isPresented` is true.
    /// The dialog is a scrim + card overlay in the same view hierarchy (not a
    /// native `popover`/`alert`/`sheet`).
    func astridDialog<DialogContent: View>(
        isPresented: Binding<Bool>,
        onDismiss: @escaping () -> Void,
        @ViewBuilder content: @escaping () -> DialogContent
    ) -> some View {
        modifier(AstridDialogModifier(isPresented: isPresented, onDismiss: onDismiss, content: content))
    }
}

private struct AstridDialogModifier<DialogContent: View>: ViewModifier {
    @Binding var isPresented: Bool
    let onDismiss: () -> Void
    let content: () -> DialogContent

    func body(content base: Content) -> some View {
        base.overlay {
            if isPresented {
                AstridDialogScrim(
                    onDismiss: {
                        withAnimation(.easeOut(duration: 0.18)) { isPresented = false }
                        onDismiss()
                    },
                    content: { content() }
                )
                .transition(.opacity)
                .zIndex(10)
            }
        }
        .animation(.easeOut(duration: 0.18), value: isPresented)
    }
}

/// The full-area scrim + centred Astrid card.
struct AstridDialogScrim<Content: View>: View {
    let onDismiss: () -> Void
    let content: () -> Content

    init(onDismiss: @escaping () -> Void, @ViewBuilder content: @escaping () -> Content) {
        self.onDismiss = onDismiss
        self.content = content
    }

    var body: some View {
        ZStack {
            // `.astrid-dialog-backdrop`: playerOverlay + blur.
            AstridTokens.playerOverlay
                .background(.ultraThinMaterial.opacity(0.35))
                .contentShape(Rectangle())
                .onTapGesture { onDismiss() }

            VStack(alignment: .leading, spacing: 16) {
                content()
            }
            .padding(24)
            .frame(minWidth: 360, maxWidth: 440, alignment: .leading)
            .background(AstridTokens.surfaceOverlay)
            .clipShape(RoundedRectangle(cornerRadius: AstridTokens.radiusXl, style: .continuous))
            .overlay(alignment: .topTrailing) {
                // The same close control the frontend sheets use
                // (`.astrid-settings__close`): a 28pt rounded disc in the
                // top-right corner with the Phosphor X, hover wash.
                AstridDialogCloseButton(onClose: onDismiss)
                    .padding(12)
            }
            .shadow(color: .black.opacity(0.5), radius: 28, y: 8)
            .shadow(color: .black.opacity(0.3), radius: 7, y: 2)
        }
    }
}

/// The dialog's top-right close control: a 28pt disc with the Phosphor X, the
/// same visual language as the frontend's `.astrid-settings__close` — a low
/// wash at rest, a stronger wash on hover, pointing hand.
struct AstridDialogCloseButton: View {
    let onClose: () -> Void
    @Environment(\.isEnabled) private var isEnabled
    @State private var isHovered = false

    var body: some View {
        Button(action: onClose) {
            PhosphorIcon(name: .xmark)
                .frame(width: 15, height: 15)
                .foregroundStyle(isEnabled && isHovered ? AstridTokens.textPrimary : AstridTokens.textSecondary)
                .frame(width: 28, height: 28)
                .background(
                    RoundedRectangle(cornerRadius: AstridTokens.radiusMd, style: .continuous)
                        .fill(isEnabled && isHovered ? AstridTokens.pressedWash : AstridTokens.whiteSoft)
                )
                .contentShape(RoundedRectangle(cornerRadius: AstridTokens.radiusMd, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .pointingHand()
        // The video surface or web view can reset the cursor after mouse entry.
        .onContinuousHover { phase in
            if case .active = phase, isEnabled { NSCursor.pointingHand.set() }
        }
        .animation(.easeInOut(duration: 0.12), value: isHovered)
        .help(L10n.string("Close"))
        .accessibilityLabel(L10n.string("Close"))
        .accessibilityIdentifier("astrid-dialog-close")
    }
}

/// The dialog title: Nunito 19 semibold, primary text (`.astrid-dialog__title`).
struct AstridDialogTitle: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text)
            .font(AstridFont.primary(size: 19, weight: .semibold))
            .foregroundStyle(AstridTokens.textPrimary)
    }
}

/// The dialog's button row: trailing-aligned, 12pt gap (`.astrid-dialog__actions`).
struct AstridDialogActions<Content: View>: View {
    @ViewBuilder let content: () -> Content
    var body: some View {
        HStack(spacing: 12) {
            Spacer(minLength: 0)
            content()
        }
    }
}

/// The dialog button: the Astrid button — standard, primary (accent), subtle or
/// destructive — matching `.astrid-button`.
struct AstridDialogButton: View {
    enum Variant { case standard, primary, subtle, destructive }

    let label: String
    var variant: Variant = .standard
    let action: () -> Void

    @State private var isHovered = false
    @State private var isPressed = false

    var body: some View {
        Button(action: action) {
            Text(label)
                .font(AstridFont.primary(size: 15, weight: .medium))
                .foregroundStyle(foreground)
                .frame(height: 34)
                .padding(.horizontal, 16)
                .background(RoundedRectangle(cornerRadius: AstridTokens.radiusMd, style: .continuous).fill(background))
                .contentShape(Rectangle())
        }
        .buttonStyle(PressibleButtonStyle())
        .onHover { isHovered = $0 }
        .pointingHand()
        .animation(.easeInOut(duration: 0.12), value: isHovered)
    }

    private var foreground: Color {
        switch variant {
        case .primary: AstridTokens.accentContrast
        case .subtle: AstridTokens.textSecondary
        case .standard, .destructive: AstridTokens.textPrimary
        }
    }

    private var background: Color {
        switch variant {
        case .primary:
            return isHovered ? AstridTokens.accentHover : AstridTokens.accent
        case .subtle:
            return isHovered ? AstridTokens.hoverWash : .clear
        case .destructive:
            return AstridTokens.dangerSoft
        case .standard:
            return isHovered ? AstridTokens.surfaceActive : AstridTokens.surfaceRaised
        }
    }
}

private struct PressibleButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
            .animation(.easeInOut(duration: 0.08), value: configuration.isPressed)
    }
}
