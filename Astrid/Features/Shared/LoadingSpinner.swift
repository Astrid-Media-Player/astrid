//
//  LoadingSpinner.swift
//  Astrid
//

import SwiftUI

/// Mirrors Spinner.tsx. The surrounding view owns the operation and its label.
struct LoadingSpinner: View {
    enum Size: CGFloat {
        case inline = 14
        case section = 20
        case page = 28

        var stroke: CGFloat {
            switch self {
            case .inline: 1.75
            case .section: 2
            case .page: 2.5
            }
        }
    }

    var size: Size = .section
    var delay: Duration = .milliseconds(200)
    var label: String?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var visible = false

    var body: some View {
        ZStack {
            if visible {
                if reduceMotion {
                    arc
                } else {
                    RotatingArc(content: arc)
                }
            }
        }
        .frame(width: size.rawValue, height: size.rawValue)
        .accessibilityElement()
        .accessibilityLabel(label ?? "")
        .accessibilityHidden(label == nil)
        .task(id: delay) {
            visible = false
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            visible = true
        }
    }

    private var arc: some View {
        Circle()
            .trim(from: 0, to: 0.72)
            .stroke(style: StrokeStyle(lineWidth: size.stroke, lineCap: .round))
            .padding(1 + size.stroke / 2)
            .rotationEffect(.degrees(-40))
    }

    private struct RotatingArc<Content: View>: View {
        let content: Content
        @State private var rotating = false

        var body: some View {
            content
                .rotationEffect(.degrees(rotating ? 360 : 0))
                .onAppear {
                    withAnimation(.linear(duration: 1).repeatForever(autoreverses: false)) {
                        rotating = true
                    }
                }
        }
    }
}
