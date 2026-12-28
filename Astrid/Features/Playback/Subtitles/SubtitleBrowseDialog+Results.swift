//
//  SubtitleBrowseDialog+Results.swift
//  Astrid
//

import SwiftUI

extension SubtitleBrowseDialog {
    // MARK: - Results

    func resultsSection(listHeight: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                SettingsSectionTitle(L10n.string("Results"))
                if case .results = browser.phase, !browser.results.isEmpty {
                    Text(browser.results.count == 1 ? L10n.string("1 subtitle") : String(localized: "\(browser.results.count) subtitles"))
                        .font(AstridFont.text(.caption2))
                        .foregroundStyle(AstridTokens.textTertiary)
                }
                Spacer(minLength: 0)
            }
            VStack(alignment: .leading, spacing: 0) {
                if let error = browser.selectionError {
                    selectionErrorBanner(error)
                }
                resultsBody(listHeight: listHeight)
            }
            .clipShape(RoundedRectangle(cornerRadius: AstridTokens.radiusMd, style: .continuous))
        }
    }

    func selectionErrorBanner(_ message: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            PhosphorIcon(name: .warningCircle)
                .frame(width: 15, height: 15)
                .foregroundStyle(AstridTokens.danger)
            Text(message)
                .font(AstridFont.text(.caption2))
                .foregroundStyle(AstridTokens.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            DialogIconButton(icon: .xmark, size: 11, frame: 22, label: L10n.string("Dismiss")) {
                browser.clearSelectionError()
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(AstridTokens.dangerSoft)
        .accessibilityIdentifier("subtitle-browse-selection-error")
    }

    /// What the search is doing, for VoiceOver.
    var spokenStatus: String? {
        if let error = browser.selectionError { return error }
        switch browser.phase {
        case .idle: return nil
        case .searching: return L10n.string("Searching…")
        case .empty: return L10n.string("No subtitles found")
        case .failed(let message): return "\(L10n.string("Search failed")). \(message)"
        case .results:
            let count = browser.resultCount
            return count == 1 ? L10n.string("1 result")
                : L10n.string("{count} results", arguments: ["count": L10nFormat.count(count)])
        }
    }

    @ViewBuilder
    func resultsBody(listHeight: CGFloat) -> some View {
        switch browser.phase {
        case .idle:
            placeholder(
                icon: .subtitles,
                title: L10n.string("Find subtitles"),
                message: L10n.string(
                    "Choose a language, then press Search to find subtitles for this title "
                        + "from the server's connected subtitle providers."
                ),
                height: listHeight)
        case .searching:
            searchingState(height: listHeight)
        case .empty:
            placeholder(
                icon: .info,
                title: L10n.string("No subtitles found"),
                message: browser.emptyMessage,
                height: listHeight,
                retry: true)
        case .failed(let message):
            placeholder(
                icon: .warningCircle,
                title: L10n.string("Search failed"),
                message: message,
                height: listHeight,
                tone: .error,
                retry: true)
        case .results:
            resultsList(listHeight: listHeight)
        }
    }

    func searchingState(height: CGFloat) -> some View {
        VStack(spacing: 10) {
            PhosphorSpinner(size: 26)
                .foregroundStyle(AstridTokens.textSecondary)
            Text(L10n.string("Searching the server's subtitle providers…"))
                .font(AstridFont.text(.caption))
                .foregroundStyle(AstridTokens.textSecondary)
            Text(L10n.string("This can take up to half a minute."))
                .font(AstridFont.text(.caption2))
                .foregroundStyle(AstridTokens.textTertiary)
        }
        .frame(maxWidth: .infinity)
        .frame(height: min(220, height))
        .accessibilityIdentifier("subtitle-browse-searching")
        .accessibilityLabel(L10n.string("Searching"))
    }

    func placeholder(
        icon: PhosphorIcon.Name,
        title: String,
        message: String,
        height: CGFloat,
        tone: PlaceholderTone = .neutral,
        retry: Bool = false
    ) -> some View {
        VStack(spacing: 8) {
            PhosphorIcon(name: icon)
                .frame(width: 28, height: 28)
                .foregroundStyle(tone == .error ? AstridTokens.danger : AstridTokens.textTertiary)
            Text(title)
                .font(AstridFont.text(.callout, weight: .medium))
                .foregroundStyle(AstridTokens.textPrimary)
            Text(message)
                .font(AstridFont.text(.caption2))
                .foregroundStyle(AstridTokens.textSecondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: 420)
            if retry {
                AstridDialogButton(label: L10n.string("Try again"), variant: .standard) {
                    browser.retrySearch()
                }
                .padding(.top, 4)
                .accessibilityIdentifier("subtitle-browse-retry")
            }
        }
        .padding(.horizontal, 24)
        .frame(maxWidth: .infinity)
        .frame(height: min(220, height))
        .accessibilityIdentifier("subtitle-browse-placeholder")
    }

    enum PlaceholderTone { case neutral, error }

    func resultsList(listHeight: CGFloat) -> some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                if !browser.warnings.isEmpty {
                    warningsBanner
                }
                ForEach(browser.visibleRows) { row in
                    SubtitleResultRow(
                        row: row,
                        state: browser.state(for: row),
                        isDisabled: browser.isRowDisabled(row),
                        onSelect: { browser.select(row) }
                    )
                    .onAppear { browser.loadMoreIfNeeded(after: row.index) }
                    if row.index < browser.visibleRows.count - 1 {
                        Rectangle()
                            .fill(AstridTokens.separator)
                            .frame(height: 1)
                            .padding(.horizontal, 8)
                    }
                }
                if browser.hasMoreRows {
                    PhosphorSpinner(size: 18)
                        .foregroundStyle(AstridTokens.textTertiary)
                        .padding(.vertical, 12)
                        .accessibilityLabel(L10n.string("Loading more results"))
                }
            }
        }
        .frame(height: listHeight)
        .accessibilityIdentifier("subtitle-browse-results")
    }

    var warningsBanner: some View {
        HStack(alignment: .top, spacing: 8) {
            PhosphorIcon(name: .warning)
                .frame(width: 14, height: 14)
                .foregroundStyle(AstridTokens.warning)
            Text(browser.warnings.joined(separator: " "))
                .font(AstridFont.text(.caption2))
                .foregroundStyle(AstridTokens.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(AstridTokens.warningSoft)
        .accessibilityIdentifier("subtitle-browse-warnings")
    }
}
