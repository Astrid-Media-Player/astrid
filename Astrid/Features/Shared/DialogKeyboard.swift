//
//  DialogKeyboard.swift
//  Astrid
//

import AppKit
import SwiftUI

/// Keyboard focus inside a dialog drawn over the player.
///
/// macOS moves Tab focus to buttons only when Keyboard Navigation is on, and
/// such a dialog is no window of its own that could take focus. This hands
/// focus to its controls when it opens and moves it with the arrow keys.
@MainActor
@Observable
final class DialogFocus {
    struct Control: Equatable, Sendable {
        let id: UUID
        /// Takes focus first, such as the row that is selected.
        let isPreferred: Bool
    }

    /// The control that has, or is asked to take, keyboard focus.
    private(set) var target: UUID?
    /// A dialog opened with the pointer shows no ring until a key is pressed.
    private(set) var showsRing = false
    /// The controls that can be used, from top to bottom.
    @ObservationIgnored var controls: [Control] = []

    func start() {
        // SwiftUI may have focused the first control already.
        target = (controls.first(where: \.isPreferred) ?? controls.first)?.id
    }

    func move(by step: Int) {
        guard !controls.isEmpty else { return }
        showsRing = true
        guard let index = controls.firstIndex(where: { $0.id == target }) else {
            target = (step > 0 ? controls.first : controls.last)?.id
            return
        }
        target = controls[(index + step + controls.count) % controls.count].id
    }

    /// Focus arrived another way, such as Tab.
    func note(_ id: UUID, byKeyboard: Bool) {
        target = id
        if byKeyboard { showsRing = true }
    }
}

private struct DialogControls: PreferenceKey {
    static let defaultValue: [DialogFocus.Control] = []
    static func reduce(value: inout [DialogFocus.Control], nextValue: () -> [DialogFocus.Control]) {
        value += nextValue()
    }
}

/// Makes a view modal for VoiceOver and gives its controls the keyboard.
private struct DialogKeyboard: ViewModifier {
    let onDismiss: () -> Void
    @State private var focus = DialogFocus()

    func body(content: Content) -> some View {
        content
            .environment(focus)
            .onPreferenceChange(DialogControls.self) { [focus] controls in
                MainActor.assumeIsolated { focus.controls = controls }
            }
            .onKeyPress(.downArrow) {
                focus.move(by: 1)
                return .handled
            }
            .onKeyPress(.upArrow) {
                focus.move(by: -1)
                return .handled
            }
            .onExitCommand(perform: onDismiss)
            .accessibilityElement(children: .contain)
            .accessibilityAddTraits(.isModal)
            .onAppear {
                // The controls must be in the responder chain first.
                DispatchQueue.main.async { focus.start() }
            }
    }
}

private struct DialogControl: ViewModifier {
    let isPreferred: Bool
    let cornerRadius: CGFloat
    let action: () -> Void

    @Environment(DialogFocus.self) private var focus: DialogFocus?
    @Environment(\.isEnabled) private var isEnabled
    @State private var id = UUID()
    @FocusState private var isFocused: Bool

    func body(content: Content) -> some View {
        if let focus {
            content
                // With Keyboard Navigation on, the button takes focus by itself.
                .focusable(isEnabled && !NSApp.isFullKeyboardAccessEnabled)
                .focused($isFocused)
                .focusEffectDisabled()
                .onKeyPress(keys: [.space, .return]) { _ in
                    guard isEnabled else { return .ignored }
                    action()
                    return .handled
                }
                .overlay {
                    if isFocused, focus.showsRing {
                        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                            .strokeBorder(AstridTokens.focusRing, lineWidth: 2)
                            .allowsHitTesting(false)
                    }
                }
                .preference(
                    key: DialogControls.self,
                    value: isEnabled ? [DialogFocus.Control(id: id, isPreferred: isPreferred)] : [])
                .onChange(of: focus.target) { _, target in
                    if target == id { isFocused = true }
                }
                .onChange(of: isFocused) { _, focused in
                    if focused { focus.note(id, byKeyboard: NSApp.currentEvent?.type == .keyDown) }
                }
        } else {
            content
        }
    }
}

extension View {
    /// Everything behind the view is out of reach for VoiceOver, and its
    /// `dialogControl`s answer the arrow keys, Return and Space.
    func dialogKeyboard(onDismiss: @escaping () -> Void) -> some View {
        modifier(DialogKeyboard(onDismiss: onDismiss))
    }

    /// Lets a button in a `dialogKeyboard` dialog take keyboard focus.
    func dialogControl(
        prefersFocus: Bool = false, cornerRadius: CGFloat = AstridTokens.radiusMd, action: @escaping () -> Void
    ) -> some View {
        modifier(DialogControl(isPreferred: prefersFocus, cornerRadius: cornerRadius, action: action))
    }

    /// Has VoiceOver read out something that appears or changes by itself.
    func announces(_ message: String?) -> some View {
        onChange(of: message, initial: true) { _, message in
            if let message, !message.isEmpty { VoiceOver.announce(message) }
        }
    }
}

/// Speaks what a sighted viewer sees happen. It does nothing without VoiceOver.
@MainActor
enum VoiceOver {
    static func announce(_ message: String) {
        var text = AttributedString(message)
        text.accessibilitySpeechAnnouncementPriority = .high
        AccessibilityNotification.Announcement(text).post()
    }
}

/// The dimmed picture behind a dialog. Reduce Transparency makes it solid.
struct DialogBackdrop: View {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        Group {
            if reduceTransparency {
                AstridTokens.background
            } else {
                AstridTokens.playerOverlay.background(.ultraThinMaterial.opacity(0.35))
            }
        }
        .contentShape(Rectangle())
        .accessibilityHidden(true)
    }
}
