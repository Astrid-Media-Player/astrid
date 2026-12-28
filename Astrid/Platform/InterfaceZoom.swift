//
//  InterfaceZoom.swift
//  Astrid
//

import SwiftUI

/// How large the browsing interface is drawn, from the View menu. It sits on top
/// of the profile's text size, which stops well short of twice the size.
enum InterfaceZoom {
    static let key = "interfaceZoom"
    static let steps: [Double] = [1, 1.1, 1.25, 1.5, 1.75, 2]

    /// The next step up or down, or nil at the end of the range.
    static func step(from zoom: Double, by direction: Int) -> Double? {
        direction > 0 ? steps.first { $0 > zoom + 0.001 } : steps.last { $0 < zoom - 0.001 }
    }

    /// A stored value the menu never wrote is brought back into the range.
    static func validated(_ zoom: Double) -> Double {
        guard zoom.isFinite else { return 1 }
        return min(max(zoom, 1), 2)
    }
}

struct InterfaceZoomMenuItems: View {
    @AppStorage(InterfaceZoom.key) private var zoom = 1.0

    var body: some View {
        let current = InterfaceZoom.validated(zoom)
        Button(L10n.string("Actual Size")) { zoom = 1 }
            .keyboardShortcut("0")
            .disabled(current == 1)
        item(L10n.string("Zoom In"), to: InterfaceZoom.step(from: current, by: 1))
            .keyboardShortcut("+")
        item(L10n.string("Zoom Out"), to: InterfaceZoom.step(from: current, by: -1))
            .keyboardShortcut("-")
        Divider()
    }

    private func item(_ title: String, to step: Double?) -> some View {
        Button(title) { if let step { zoom = step } }
            .disabled(step == nil)
    }
}
