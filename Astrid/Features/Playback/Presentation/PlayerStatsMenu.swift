import AppKit
import SwiftUI

/// The player sits above WebKit. Mirror the React context menu's pointer
/// anchor, eight-point inset and outside-press dismissal here.
struct PlayerStatsMenu: View {
    @Binding var anchor: CGPoint?
    @Binding var showsStats: Bool
    @State private var hovering = false

    static let size = CGSize(width: 210, height: 44)

    static func origin(at point: CGPoint, in bounds: CGSize, size: CGSize = PlayerStatsMenu.size) -> CGPoint {
        CGPoint(x: max(8, min(point.x, bounds.width - size.width - 8)),
                y: max(8, min(point.y, bounds.height - size.height - 8)))
    }

    var body: some View {
        GeometryReader { geometry in
            PlayerFade(isShown: anchor != nil) {
                if let anchor {
                    let origin = Self.origin(at: anchor, in: geometry.size)
                    Button {
                        showsStats.toggle()
                        self.anchor = nil
                    } label: {
                        HStack(spacing: 8) {
                            PhosphorIcon(name: showsStats ? .check : .info)
                                .frame(width: 16, height: 16)
                            Text(verbatim: L10n.string("Playback Stats"))
                                .font(AstridFont.text(.caption))
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 8)
                        .frame(maxHeight: .infinity)
                        .background(hovering ? AstridTokens.hoverWash : Color.clear, in: .rect(cornerRadius: AstridTokens.radiusSm))
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(AstridTokens.textPrimary)
                    .accessibilityValue(showsStats ? L10n.string("On") : L10n.string("Off"))
                    .onHover { hovering = $0 }
                    .pointingHand()
                    .animation(.easeInOut(duration: 0.12), value: hovering)
                    .onDisappear { hovering = false }
                    .padding(6)
                    .frame(width: Self.size.width, height: Self.size.height)
                    .background(AstridTokens.surfaceOverlay, in: .rect(cornerRadius: AstridTokens.radiusLg))
                    .shadow(color: .black.opacity(0.4), radius: 12, y: 4)
                    .offset(x: origin.x, y: origin.y)
                }
            }
        }
        .background(PlayerMenuEvents(anchor: $anchor).allowsHitTesting(false))
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in
            anchor = nil
        }
    }
}

/// Observe only events in this player without taking left clicks away from
/// the native video surfaces, controls or the stats panel.
struct PlayerMenuEvents: NSViewRepresentable {
    @Binding var anchor: CGPoint?

    var menuSize = PlayerStatsMenu.size

    func makeNSView(context: Context) -> NSView {
        let view = EventArea()
        let coordinator = context.coordinator
        coordinator.monitor = NSEvent.addLocalMonitorForEvents(
            matching: [.rightMouseDown, .leftMouseDown, .scrollWheel]
        ) { [weak view, weak coordinator] event in
            guard let view, let coordinator, let window = view.window, event.window === window else { return event }
            return coordinator.events.handle(event, in: view)
        }
        return view
    }

    private func handle(_ event: NSEvent, in view: NSView) -> NSEvent? {
        let local = view.convert(event.locationInWindow, from: nil)
        let point = CGPoint(x: local.x, y: view.bounds.height - local.y)
        guard view.bounds.contains(local) else {
            if anchor != nil { anchor = nil }
            return event
        }
        if event.type == .rightMouseDown ||
            (event.type == .leftMouseDown && event.modifierFlags.contains(.control)) {
            anchor = point
            return nil
        }
        if let anchor {
            let origin = PlayerStatsMenu.origin(at: anchor, in: view.bounds.size, size: menuSize)
            if event.type == .scrollWheel || !CGRect(origin: origin, size: menuSize).contains(point) {
                self.anchor = nil
                return nil
            }
        }
        return event
    }

    final class EventArea: NSView {
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }

    final class Coordinator {
        var monitor: Any?
        var events: PlayerMenuEvents
        init(_ events: PlayerMenuEvents) { self.events = events }
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func updateNSView(_ view: NSView, context: Context) { context.coordinator.events = self }

    static func dismantleNSView(_ view: NSView, coordinator: Coordinator) {
        if let monitor = coordinator.monitor { NSEvent.removeMonitor(monitor) }
    }
}
