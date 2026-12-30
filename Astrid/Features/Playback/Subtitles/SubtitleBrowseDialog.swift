//
//  SubtitleBrowseDialog.swift
//  Astrid
//

import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// The **Browse Subtitles…** dialog: a dedicated, generous Astrid dialog
/// drawn over the player picture. Its sections sit straight on the dialog, each
/// under a small label, like a Settings page.
///
/// Layout: a title, a fixed search section (title + year/episode context, the
/// search field with a language filter and a Search button) that stays put
/// while the results scroll, and a results list that fills the rest of the
/// dialog. Large result sets scroll inside the list; the rows reveal a page
/// at a time as the list approaches its end.
///
/// It holds no player and no networking: every action goes through the
/// model, which forwards to the playback session.
struct SubtitleBrowseDialog: View {
    let title: String
    @Bindable var browser: SubtitleBrowseModel
    let onDismiss: () -> Void

    @Environment(\.colorSchemeContrast) private var contrast
    @FocusState private var isSearchFocused: Bool
    @State private var isSearchHovered = false
    @State private var isLanguageHovered = false
    @State var isBrowseFilesHovered = false
    /// Whether the system file picker is open (so a second click doesn't
    /// stack pickers).
    @State var isFilePickerOpen = false
    @Environment(\.accessibilityReduceMotion) var reduceMotion

    /// The dialog's generous default width; it narrows to fit a small player
    /// window (never below a usable minimum) rather than clipping.
    static let width: CGFloat = 720
    static let minimumWidth: CGFloat = 520
    static let listHeight: CGFloat = 400
    static let minimumListHeight: CGFloat = 220

    var body: some View {
        GeometryReader { geometry in
            let dialogWidth = min(Self.width, max(Self.minimumWidth, geometry.size.width - 64))
            // The list gives up height first when the window is short.
            let listHeight = max(Self.minimumListHeight, min(Self.listHeight, geometry.size.height - 360))
            ZStack {
                DialogBackdrop()
                    .onTapGesture {
                        // An operation that is activating a subtitle is not
                        // abandoned by a stray click on the scrim; the close
                        // control stays available for it.
                        if !browser.isBusy { onDismiss() }
                    }

                VStack(alignment: .leading, spacing: 16) {
                    header
                    searchSection
                    ZStack {
                        VStack(alignment: .leading, spacing: 16) {
                            resultsSection(listHeight: listHeight)
                            uploadSection
                        }
                        if browser.isDropTargeted {
                            dropOverlay
                                .transition(.opacity)
                        }
                    }
                }
                .padding(24)
                .frame(width: dialogWidth, alignment: .leading)
                .background(AstridTokens.surfaceDialog)
                .clipShape(RoundedRectangle(cornerRadius: AstridTokens.radiusXl, style: .continuous))
                .overlay(alignment: .topTrailing) {
                    AstridDialogCloseButton(onClose: requestDismiss)
                        .disabled(browser.isBusy)
                        .padding(12)
                }
                .shadow(color: .black.opacity(0.5), radius: 28, y: 8)
                .shadow(color: .black.opacity(0.3), radius: 7, y: 2)
                .accessibilityElement(children: .contain)
                .accessibilityAddTraits(.isModal)
                .announces(spokenStatus)
            }
        }
        .onAppear {
            DispatchQueue.main.async { isSearchFocused = true }
        }
        // Escape closes the dialog, like the player's other dialogs; it is
        // handled here so the player's own Escape never fires underneath.
        .onExitCommand { requestDismiss() }
        // A subtitle file dropped anywhere on the dialog joins the current
        // title; the whole dialog is the drop target and its hit area says so
        // while a file is over it. Targeting here (not in the inner zone)
        // keeps the content stable under the pointer during the drag.
        .onDrop(
            of: [UTType.fileURL.identifier, UTType.plainText.identifier],
            isTargeted: Binding(
                get: { browser.isDropTargeted },
                set: { targeted in
                    browser.setDropTargeted(targeted && !browser.isBusy)
                }
            )
        ) { providers in
            handleDrop(providers)
        }
        .animation(.easeInOut(duration: 0.15), value: browser.isDropTargeted)
        .onChange(of: browser.isDropTargeted) { _, targeted in
            if targeted { isSearchFocused = false }
        }
        .accessibilityIdentifier("subtitle-browse-dialog")
    }

    /// The close control and Escape: a search may be superseded (closing
    /// cancels it), but while a subtitle is being retrieved/uploaded the
    /// dialog stays open so the activation it is waiting on is not hidden.
    func requestDismiss() {
        if browser.isBusy { return }
        onDismiss()
    }

    // MARK: - Header

    var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            AstridDialogTitle(L10n.string("Browse Subtitles"))
            // The show name hyphenated with its episode numbering for an
            // episode ("Breaking Bad · S2E5"), or the film with its year —
            // never the episode title on its own.
            Text(browser.identity.displayLine)
                .font(AstridFont.text(.caption2))
                .foregroundStyle(AstridTokens.textSecondary)
                .lineLimit(1)
                .truncationMode(.middle)
                .accessibilityIdentifier("subtitle-browse-context")
        }
        .padding(.trailing, 36)
    }

    // MARK: - Search (fixed)

    var searchSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                searchField
                languagePicker
                searchButton
            }
            if let message = browser.providerMessage {
                Text(message)
                    .font(AstridFont.text(.caption2))
                    .foregroundStyle(AstridTokens.warning)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("subtitle-browse-provider-message")
            }
        }
    }

    var searchField: some View {
        let focus = AstridTokens.fieldFocus(contrast)
        return HStack(spacing: 8) {
            TextField(L10n.string("Filename"), text: $browser.queryText)
                .textFieldStyle(.plain)
                .font(AstridFont.text(.callout))
                .foregroundStyle(AstridTokens.textPrimary)
                .focused($isSearchFocused)
                .onSubmit { browser.search() }
                .accessibilityLabel(L10n.string("Search file"))
                .accessibilityIdentifier("subtitle-browse-search-field")
            if !browser.queryText.isEmpty {
                DialogIconButton(systemName: nil, icon: .xmark, size: 11, frame: 24, label: L10n.string("Clear search")) {
                    browser.queryText = ""
                }
                .help(L10n.string("Clear search"))
                .accessibilityIdentifier("subtitle-browse-clear-search")
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 36)
        .frame(maxWidth: .infinity)
        .background(
            RoundedRectangle(cornerRadius: AstridTokens.radiusMd, style: .continuous)
                .fill(AstridTokens.surfaceInset)
        )
        .overlay(
            RoundedRectangle(cornerRadius: AstridTokens.radiusMd, style: .continuous)
                .strokeBorder(
                    isSearchFocused ? focus.color : AstridTokens.border,
                    lineWidth: isSearchFocused ? focus.width : 1)
        )
    }

    var languagePicker: some View {
        Menu {
            ForEach(Array(SubtitleBrowseModel.LanguageFilter.choices.enumerated()), id: \.offset) { _, choice in
                Button {
                    browser.setLanguage(choice)
                } label: {
                    if choice == browser.language {
                        Label(choice.displayName, systemImage: "checkmark")
                    } else {
                        Text(choice.displayName)
                    }
                }
            }
        } label: {
            HStack(spacing: 6) {
                Text(browser.language.displayName)
                    .font(AstridFont.text(.caption, weight: .medium))
                    .foregroundStyle(AstridTokens.textPrimary)
                    .lineLimit(1)
                Image(systemName: "chevron.down")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(isLanguageHovered ? AstridTokens.textSecondary : AstridTokens.textTertiary)
            }
            .padding(.horizontal, 12)
            .frame(height: 36)
            .background(
                RoundedRectangle(cornerRadius: AstridTokens.radiusMd, style: .continuous)
                    .fill(isLanguageHovered ? AstridTokens.surfaceActive : AstridTokens.surfaceRaised)
            )
            .contentShape(RoundedRectangle(cornerRadius: AstridTokens.radiusMd, style: .continuous))
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .onHover { isLanguageHovered = $0 }
        .pointingHand()
        .animation(.easeInOut(duration: 0.12), value: isLanguageHovered)
        .help(L10n.string("Subtitle language"))
        .accessibilityLabel(L10n.string("Subtitle language"))
        .accessibilityValue(browser.language.displayName)
        .accessibilityIdentifier("subtitle-browse-language")
    }

    var searchButton: some View {
        Button {
            browser.search()
        } label: {
            Text(L10n.string("Search"))
                .font(AstridFont.text(.callout, weight: .medium))
                .accessibilityLabel(browser.isSearching ? L10n.string("Searching…") : L10n.string("Search"))
                .foregroundStyle(AstridTokens.accentContrast)
                .padding(.horizontal, 18)
                .frame(height: 36)
                .background(
                    RoundedRectangle(cornerRadius: AstridTokens.radiusMd, style: .continuous)
                        .fill(searchButtonBackground)
                )
        }
        .buttonStyle(.plain)
        .disabled(!browser.canSearch)
        .onHover { isSearchHovered = $0 }
        .pointingHand(browser.canSearch)
        .animation(.easeInOut(duration: 0.12), value: isSearchHovered)
        .accessibilityIdentifier("subtitle-browse-search-button")
    }

    var searchButtonBackground: Color {
        guard browser.canSearch else { return AstridTokens.accent.opacity(0.4) }
        return isSearchHovered ? AstridTokens.accentHover : AstridTokens.accent
    }
}

// MARK: - Result row

struct SubtitleResultRow: View {
    let row: SubtitleBrowseModel.ResultRow
    let state: SubtitleBrowseModel.ResultState
    let isDisabled: Bool
    let onSelect: () -> Void

    @State private var isHovered = false
    @FocusState private var isFocused: Bool

    var result: SubtitleSearchResult { row.result }

    var isSelectable: Bool { !isDisabled }

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            languageBadge
            VStack(alignment: .leading, spacing: 3) {
                Text(primaryTitle)
                    .font(AstridFont.text(.callout))
                    .foregroundStyle(AstridTokens.textPrimary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                HStack(spacing: 6) {
                    if row.isExactReleaseMatch {
                        tag(L10n.string("Exact match"), tone: .match)
                    }
                    if row.isDuplicate {
                        tag(L10n.string("Duplicate"), tone: .neutral)
                    }
                    if !result.format.isEmpty {
                        tag(result.format.uppercased())
                    }
                    if result.hearingImpaired {
                        tag(L10n.string("SDH"), tone: .info)
                    }
                    if result.downloads > 0 {
                        Text(downloadsText)
                            .font(AstridFont.text(.caption2))
                            .foregroundStyle(AstridTokens.textTertiary)
                    }
                    if let provider = providerDisplayName {
                        Text(provider)
                            .font(AstridFont.text(.caption2))
                            .foregroundStyle(AstridTokens.textTertiary)
                            .lineLimit(1)
                    }
                }
            }
            Spacer(minLength: 8)
            trailingState
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(background, in: .rect(cornerRadius: AstridTokens.radiusSm))
        .overlay {
            if isFocused && isSelectable {
                RoundedRectangle(cornerRadius: AstridTokens.radiusSm, style: .continuous)
                    .strokeBorder(AstridTokens.focusRing, lineWidth: 2)
                    .padding(.horizontal, 4)
                    .padding(.vertical, 2)
            }
        }
        .contentShape(Rectangle())
        .onHover { isHovered = $0 }
        .onTapGesture {
            guard isSelectable else { return }
            onSelect()
        }
        .onKeyPress(.space) {
            guard isSelectable else { return .ignored }
            onSelect()
            return .handled
        }
        .onKeyPress(.return) {
            guard isSelectable else { return .ignored }
            onSelect()
            return .handled
        }
        .focusable(isSelectable)
        .focused($isFocused)
        .focusEffectDisabled()
        .pointingHand(isSelectable)
        .animation(.easeInOut(duration: 0.12), value: isHovered)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelectable ? .isButton : [])
        .accessibilityLabel(accessibilityText)
        .accessibilityAction {
            if isSelectable { onSelect() }
        }
        .accessibilityIdentifier("subtitle-result-\(row.index)")
    }

    var background: Color {
        if case .retrieving = state { return AstridTokens.accentSoft }
        if isHovered, !isDisabled { return AstridTokens.hoverWash }
        return .clear
    }

    /// The release name, or a readable stand-in ("English subtitle") when the
    /// provider sent none.
    var primaryTitle: String {
        let release = result.releaseName.trimmingCharacters(in: .whitespacesAndNewlines)
        if !release.isEmpty { return release }
        let language = SubtitleLanguageName.displayName(for: result.language)
        return language.isEmpty ? L10n.string("Subtitle") : String(localized: "\(language) subtitle")
    }

    var providerDisplayName: String? {
        let provider = result.provider.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !provider.isEmpty else { return nil }
        switch provider.lowercased() {
        case "opensubtitles", "opensubtitlescom", "opensubtitles.com": return "OpenSubtitles"
        case "subdl": return "SubDL"
        case "subsource": return "SubSource"
        default: return provider
        }
    }

    var downloadsText: String {
        let count = result.downloads
        return count == 1 ? L10n.string("1 download") : String(localized: "\(count) downloads")
    }

    var languageBadge: some View {
        Text(languageBadgeText)
            .font(AstridFont.text(.caption2, weight: .semibold))
            .foregroundStyle(AstridTokens.textPrimary)
            .frame(minWidth: 38)
            .padding(.horizontal, 7)
            .frame(height: 26)
            .background(
                RoundedRectangle(cornerRadius: AstridTokens.radiusSm, style: .continuous)
                    .fill(AstridTokens.surfaceRaised)
            )
            .accessibilityHidden(true)
    }

    var languageBadgeText: String {
        let tag = result.language.trimmingCharacters(in: .whitespacesAndNewlines)
        if tag.isEmpty { return "—" }
        let base = tag.split(whereSeparator: { $0 == "-" || $0 == "_" }).first.map(String.init) ?? tag
        return base.uppercased()
    }

    func tag(_ text: String, tone: TagTone = .neutral) -> some View {
        Text(text)
            .font(AstridFont.text(.badge, weight: .medium))
            .foregroundStyle(foreground(for: tone))
            .padding(.horizontal, 6)
            .frame(height: 18)
            .background(
                RoundedRectangle(cornerRadius: AstridTokens.radiusSm, style: .continuous)
                    .fill(background(for: tone))
            )
    }

    func foreground(for tone: TagTone) -> Color {
        switch tone {
        case .neutral: AstridTokens.textSecondary
        case .info: AstridTokens.accentText
        case .match: AstridTokens.accentContrast
        }
    }

    func background(for tone: TagTone) -> Color {
        switch tone {
        case .neutral: AstridTokens.surfaceRaised
        case .info: AstridTokens.accentSoft
        case .match: AstridTokens.accent
        }
    }

    enum TagTone { case neutral, info, match }

    @ViewBuilder
    var trailingState: some View {
        switch state {
        case .retrieving:
            LoadingSpinner(size: .inline, label: L10n.string("Adding subtitle"))
                .foregroundStyle(AstridTokens.textPrimary)
        case .stored:
            tag(L10n.string("Already on server"), tone: .neutral)
        case .activationFailed(let message):
            PhosphorIcon(name: .warningCircle)
                .frame(width: 16, height: 16)
                .foregroundStyle(AstridTokens.warning)
                .help(message)
                .accessibilityLabel(message)
        case .unconfirmed:
            PhosphorIcon(name: .warning)
                .frame(width: 16, height: 16)
                .foregroundStyle(AstridTokens.warning)
                .help(Self.unconfirmedText)
        case .idle:
            EmptyView()
        }
    }

    static var unconfirmedText: String {
        L10n.string(
            "The server did not confirm whether this subtitle was added. "
                + "If it was, it will be available the next time you play this title.")
    }

    var accessibilityText: String {
        var parts = [SubtitleLanguageName.displayName(for: result.language), primaryTitle]
        switch state {
        case .stored: parts.append(L10n.string("Already on server"))
        case .retrieving: parts.append(L10n.string("Adding subtitle"))
        case .activationFailed(let message): parts.append(message)
        case .unconfirmed: parts.append(Self.unconfirmedText)
        case .idle: break
        }
        if row.isExactReleaseMatch { parts.append(L10n.string("Exact release match")) }
        if row.isDuplicate { parts.append(L10n.string("Duplicate")) }
        if !result.format.isEmpty { parts.append(result.format.uppercased()) }
        if result.hearingImpaired { parts.append(L10n.string("Hearing impaired")) }
        if let provider = providerDisplayName { parts.append(provider) }
        return parts.filter { !$0.isEmpty }.joined(separator: ", ")
    }
}
