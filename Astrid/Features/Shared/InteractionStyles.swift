//
//  InteractionStyles.swift
//  Astrid
//

import AppKit
import SwiftUI

/// Points the system pointer at a control under it, the way AppKit does for
/// native buttons.
///
/// SwiftUI's `.buttonStyle(.plain)` and tap gestures leave the arrow cursor in
/// place, which makes a clickable row, card or icon feel inert before it is
/// pressed. This installs a hover area that pushes the pointing hand while the
/// pointer is inside the view and restores the previous cursor when it leaves.
/// A disabled or non-interactive view keeps the standard arrow.
///
/// The modifier goes on the interactive control itself — a button, a row that
/// responds to a click — never on a container that holds non-interactive
/// content, so the hand appears only where a click does something.
struct PointingHandCursor: ViewModifier {
    @Environment(\.isEnabled) private var isEnabled
    private var enabledOverride: Bool?

    init(enabledOverride: Bool? = nil) {
        self.enabledOverride = enabledOverride
    }

    /// A copy whose enabled state is forced, for plain-view rows.
    func enabled(_ value: Bool) -> PointingHandCursor {
        var copy = self
        copy.enabledOverride = value
        return copy
    }

    func body(content: Content) -> some View {
        content.background(PointingHandArea(enabled: enabledOverride ?? isEnabled))
    }
}

private struct PointingHandArea: NSViewRepresentable {
    let enabled: Bool

    func makeNSView(context: Context) -> CursorView { CursorView() }

    func updateNSView(_ nsView: CursorView, context: Context) {
        nsView.enabled = enabled
    }
}

/// A transparent view that owns only the pointer shape, never a click.
final class CursorView: NSView {
    var enabled = true {
        didSet {
            guard oldValue != enabled else { return }
            if !enabled {
                CursorStack.pop(self)
            } else if isPointerInside(self) {
                // AppKit sends no `mouseEntered` when the pointer is already
                // here, such as when a dialog above this area closes.
                CursorStack.push(self)
            }
            window?.invalidateCursorRects(for: self)
        }
    }
    private let isPointerInside: @MainActor (CursorView) -> Bool
    private var trackingArea: NSTrackingArea?

    init(isPointerInside: @escaping @MainActor (CursorView) -> Bool = { $0.containsPointer }) {
        self.isPointerInside = isPointerInside
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = true
    }

    override func resetCursorRects() {
        if enabled { addCursorRect(bounds, cursor: .pointingHand) }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("CursorView is created in code") }

    /// Whether the pointer is over this view, with no other window covering it.
    private var containsPointer: Bool {
        guard NSApp.isActive, let window,
              NSWindow.windowNumber(at: NSEvent.mouseLocation, belowWindowWithWindowNumber: 0) == window.windowNumber
        else { return false }
        return bounds.intersection(visibleRect).contains(convert(window.mouseLocationOutsideOfEventStream, from: nil))
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea { removeTrackingArea(trackingArea) }
        let options: NSTrackingArea.Options = [
            .mouseEnteredAndExited, .mouseMoved, .activeInActiveApp, .inVisibleRect
        ]
        let area = NSTrackingArea(rect: .zero, options: options, owner: self, userInfo: nil)
        addTrackingArea(area)
        trackingArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        guard enabled else { return }
        CursorStack.push(self)
    }

    /// Entry alone is not enough: AppKit skips it when the area appears under
    /// the pointer, and the web view beneath the player can set its own cursor
    /// afterwards.
    override func mouseMoved(with event: NSEvent) {
        guard enabled else { return }
        CursorStack.push(self)
    }

    override func mouseExited(with event: NSEvent) {
        CursorStack.pop(self)
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow == nil { CursorStack.pop(self) }
        super.viewWillMove(toWindow: newWindow)
    }
}

/// Keeps the pointer coherent when interactive areas nest — a play disc over a
/// card, a link inside a row.
///
/// Each area pushes the pointing hand while the pointer is inside it and pops
/// on exit; the stack makes leaving an inner area fall back to the one beneath
/// it rather than the arrow. No global event monitor is involved: each
/// area sets the cursor again as the pointer moves over it.
@MainActor
enum CursorStack {
    private static var areas: [ObjectIdentifier] = []

    static func contains(_ area: CursorView) -> Bool {
        areas.contains(ObjectIdentifier(area))
    }

    static func push(_ area: CursorView) {
        let key = ObjectIdentifier(area)
        areas.removeAll { $0 == key }
        areas.append(key)
        NSCursor.pointingHand.set()
    }

    static func pop(_ area: CursorView) {
        let key = ObjectIdentifier(area)
        guard let index = areas.firstIndex(of: key) else { return }
        areas.remove(at: index)
        if !areas.isEmpty {
            NSCursor.pointingHand.set()
        } else {
            NSCursor.arrow.set()
        }
    }
}

extension View {
    /// Shows the pointing hand while the pointer is over this interactive
    /// control.
    func pointingHand() -> some View {
        modifier(PointingHandCursor())
    }

    /// Shows the pointing hand only when `enabled` is true. For interactive
    /// areas built from plain views (a row with a tap gesture) that are not
    /// SwiftUI controls, so `\.isEnabled` cannot express their disabled state.
    func pointingHand(_ enabled: Bool) -> some View {
        modifier(PointingHandCursor().enabled(enabled))
    }
}

/// The shared hover, pressed, selected and focused treatment for plain
/// surfaces.
///
/// It draws only inside the view's own bounds, so hovering never shifts the
/// layout: a soft wash, a hairline accent edge, and a focus ring when the
/// control has keyboard focus.
struct HoverHighlight: ViewModifier {
    let isHovered: Bool
    let isPressed: Bool
    var cornerRadius: CGFloat = 8
    var isSelected: Bool = false
    var isFocused: Bool = false

    func body(content: Content) -> some View {
        content
            .background {
                RoundedRectangle(cornerRadius: cornerRadius)
                    .fill(fill)
                    .overlay {
                        if isHovered && !isSelected && !isPressed {
                            RoundedRectangle(cornerRadius: cornerRadius)
                                .strokeBorder(Color.primary.opacity(0.08))
                        }
                    }
            }
            .overlay {
                if isFocused {
                    RoundedRectangle(cornerRadius: cornerRadius)
                        .strokeBorder(AstridTokens.accent.opacity(0.85), lineWidth: 2)
                }
            }
    }

    private var fill: Color {
        if isPressed { return Color.primary.opacity(0.14) }
        if isSelected { return AstridTokens.accent.opacity(0.22) }
        return isHovered ? Color.primary.opacity(0.08) : .clear
    }
}

extension View {
    /// Applies the shared hover, pressed and selected treatment.
    func hoverHighlight(
        isHovered: Bool,
        isPressed: Bool = false,
        cornerRadius: CGFloat = 8,
        isSelected: Bool = false,
        isFocused: Bool = false
    ) -> some View {
        modifier(HoverHighlight(
            isHovered: isHovered,
            isPressed: isPressed,
            cornerRadius: cornerRadius,
            isSelected: isSelected,
            isFocused: isFocused))
    }
}
