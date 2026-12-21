//
//  SubtitleBrowseDialog+Components.swift
//  Astrid
//

import SwiftUI

// MARK: - Settings-style section

/// The section label of the Settings pages as the Settings modal draws it:
/// a small plain caption directly above its content on the dialog surface —
/// no nested card box inside the dialog's own card.
struct SettingsSectionTitle: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .font(AstridFont.primary(size: 13, weight: .medium))
            .foregroundStyle(AstridTokens.textSecondary)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A small plain icon control inside the dialog (clear the search field,
/// dismiss an error): the hover wash and pointing hand the dialog close
/// control uses, on a smaller frame so it sits inside a row.
struct DialogIconButton: View {
    var systemName: String?
    var icon: PhosphorIcon.Name?
    let size: CGFloat
    let frame: CGFloat
    let label: String
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Group {
                if let icon {
                    PhosphorIcon(name: icon)
                } else if let systemName {
                    Image(systemName: systemName)
                        .font(.system(size: size, weight: .medium))
                }
            }
            .foregroundStyle(isHovered ? AstridTokens.textPrimary : AstridTokens.textTertiary)
            .frame(width: size * 1.4, height: size * 1.4)
            .frame(width: frame, height: frame)
            .background(
                RoundedRectangle(cornerRadius: AstridTokens.radiusSm, style: .continuous)
                    .fill(isHovered ? AstridTokens.pressedWash : .clear)
            )
            .contentShape(RoundedRectangle(cornerRadius: AstridTokens.radiusSm, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .pointingHand()
        .animation(.easeInOut(duration: 0.12), value: isHovered)
        .help(label)
        .accessibilityLabel(label)
    }
}
