//
//  AstridMenuDialogRow.swift
//  Astrid
//

import SwiftUI

/// A plain menu row model for the dialog list.
struct AstridMenuRowModel: Identifiable {
    let id: String
    let title: String
    let detail: String?
    let isSelected: Bool
    let isEnabled: Bool
    var icon: PhosphorIcon.Name?
    var isAction = false
    var titleLineLimit = 1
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
            .dialogControl(prefersFocus: row.isSelected, cornerRadius: AstridTokens.radiusSm, action: row.action)
    }

    private var contents: some View {
        HStack(spacing: 8) {
            leading
            if let icon = row.icon {
                PhosphorIcon(name: icon)
                    .frame(width: 14, height: 14)
                    .foregroundStyle(row.isEnabled ? AstridTokens.textSecondary : AstridTokens.textTertiary)
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(row.title)
                    .font(AstridFont.text(.callout))
                    .foregroundStyle(titleColor)
                    .lineLimit(row.titleLineLimit)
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
                    .foregroundStyle(AstridTokens.accentText)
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

    private var titleColor: Color {
        guard row.isEnabled else { return AstridTokens.textTertiary }
        return row.isAction ? AstridTokens.accentText : AstridTokens.textPrimary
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
