//
//  AstridDialog.swift
//  Astrid
//

import AppKit
import SwiftUI

/// Astrid's dialog design, rendered natively: the twin of the hosted
/// frontend's `.astrid-dialog` card on an `.astrid-dialog-backdrop` scrim.
///
/// The card is `surfaceDialog`, radius 20 (`--radius-xl`), padding 24, with a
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
        overlay {
            AstridDialogScrim(isPresented: isPresented.wrappedValue, onDismiss: {
                isPresented.wrappedValue = false
                onDismiss()
            }, content: content)
        }
    }
}

/// Match the hosted dialogs in screens.css. Large sheets travel a little
/// farther but scale less so their edges don't move too far.
struct DialogTransition: Transition {
    enum Size { case compact, sheet }

    let size: Size
    let reduceMotion: Bool

    var exitDuration: Double { reduceMotion ? 0.12 : 0.15 }
    var scrimDuration: Double { reduceMotion ? 0.12 : 0.18 }
    var fadeDuration: Double { reduceMotion ? 0.12 : 0.155 }

    func transform(for phase: TransitionPhase) -> (scale: CGFloat, offset: CGFloat) {
        guard !reduceMotion, !phase.isIdentity else { return (1, 0) }
        if phase == .didDisappear { return (0.985, 4) }
        return size == .sheet ? (0.99, 10) : (0.965, 8)
    }

    func body(content: Content, phase: TransitionPhase) -> some View {
        let exiting = phase == .didDisappear
        let transform = transform(for: phase)
        let movement = exiting
            ? Animation.timingCurve(0.4, 0, 1, 1, duration: exitDuration)
            : Animation.timingCurve(0.22, 1, 0.36, 1, duration: size == .sheet ? 0.26 : 0.24)
        content
            .animation(.easeInOut(duration: exiting ? exitDuration : fadeDuration)) {
                $0.opacity(phase.isIdentity ? 1 : 0)
            }
            .animation(reduceMotion ? nil : movement) {
                $0.scaleEffect(transform.scale).offset(y: transform.offset)
            }
    }
}

/// Keep the layer mounted so the scrim and the card can leave independently.
struct AstridDialogLayer<Content: View>: View {
    let isPresented: Bool
    let size: DialogTransition.Size
    let onDismiss: () -> Void
    @ViewBuilder let content: () -> Content
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let motion = DialogTransition(size: size, reduceMotion: reduceMotion)
        ZStack {
            if isPresented {
                DialogBackdrop()
                    .onTapGesture(perform: onDismiss)
                    .transition(.opacity)
                content()
                    .transition(motion)
                    .zIndex(1)
            }
        }
        .animation(.easeInOut(duration: isPresented ? motion.scrimDuration : motion.exitDuration), value: isPresented)
    }
}

/// The full-area scrim + centred Astrid card.
struct AstridDialogScrim<Content: View>: View {
    let isPresented: Bool
    let onDismiss: () -> Void
    @ViewBuilder let content: () -> Content

    var body: some View {
        AstridDialogLayer(isPresented: isPresented, size: .compact, onDismiss: onDismiss) {
            VStack(alignment: .leading, spacing: 16) {
                content()
            }
            .padding(24)
            .frame(minWidth: 360, maxWidth: 440, alignment: .leading)
            .background(AstridTokens.surfaceDialog)
            .clipShape(RoundedRectangle(cornerRadius: AstridTokens.radiusXl, style: .continuous))
            .overlay(alignment: .topTrailing) {
                // The same close control the frontend sheets use
                // (`.astrid-settings__close`): a plain Phosphor X in
                // the top-right corner with a hover wash.
                AstridDialogCloseButton(onClose: onDismiss)
                    .padding(12)
            }
            .shadow(color: .black.opacity(0.5), radius: 28, y: 8)
            .shadow(color: .black.opacity(0.3), radius: 7, y: 2)
            .dialogKeyboard(onDismiss: onDismiss)
        }
    }
}

/// The dialog's top-right close control: the Phosphor X on a 28pt target,
/// like the frontend's `.astrid-settings__close`: plain at rest, a wash on hover.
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
                        .fill(isEnabled && isHovered ? AstridTokens.hoverWash : .clear)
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
        .accessibilityLabel(L10n.string("Close"))
        .dialogControl(action: onClose)
        .accessibilityIdentifier("astrid-dialog-close")
    }
}

/// The dialog title: 19.5 semibold, primary text (`.astrid-dialog__title`).
struct AstridDialogTitle: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text)
            .font(AstridFont.text(.title3, weight: .semibold))
            .foregroundStyle(AstridTokens.textPrimary)
            .accessibilityAddTraits(.isHeader)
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
    var icon: PhosphorIcon.Name?
    var variant: Variant = .standard
    let action: () -> Void

    @State private var isHovered = false
    @State private var isPressed = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                if let icon {
                    PhosphorIcon(name: icon).frame(width: 18, height: 18).accessibilityHidden(true)
                }
                Text(label)
            }
                .font(AstridFont.text(.callout, weight: .medium))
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
        .dialogControl(action: action)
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
            return isHovered ? AstridTokens.dangerHover : AstridTokens.dangerSoft
        case .standard:
            return isHovered ? AstridTokens.surfaceActive : AstridTokens.surfaceRaised
        }
    }
}

private struct PressibleButtonStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.98 : 1)
            .animation(.easeInOut(duration: 0.08), value: configuration.isPressed)
    }
}
