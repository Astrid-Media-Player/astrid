import SwiftUI

/// The highlighted option is a preview. Only clicking or submitting changes the search language.
struct SubtitleLanguageOptions {
    typealias Language = SubtitleBrowseModel.LanguageFilter

    let matches: [Language]
    var highlighted: Language?

    init(selection: Language, query: String = "") {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        matches = Language.choices.filter {
            term.isEmpty || $0.displayName.localizedStandardContains(term) || $0.tag.caseInsensitiveCompare(term) == .orderedSame
        }
        highlighted = matches.contains(selection) ? selection : matches.first
    }

    mutating func move(by step: Int) {
        guard let highlighted, let index = matches.firstIndex(of: highlighted) else { return }
        let next = index + step
        if matches.indices.contains(next) { self.highlighted = matches[next] }
    }
}

/// Native counterpart of the browsing interface's searchable select.
struct SubtitleLanguageSelect: View {
    typealias Language = SubtitleBrowseModel.LanguageFilter

    let selection: Language
    let choose: (Language) -> Void
    @Environment(\.colorSchemeContrast) private var contrast
    @State private var open = false
    @State private var hovered = false
    @FocusState private var focused: Bool

    var body: some View {
        let focus = AstridTokens.fieldFocus(contrast)
        let shape = RoundedRectangle(cornerRadius: AstridTokens.radiusMd, style: .continuous)
        Button {
            open.toggle()
        } label: {
            HStack(spacing: 10) {
                Text(selection.displayName)
                    .font(AstridFont.text(.callout))
                    .foregroundStyle(AstridTokens.textPrimary)
                    .lineLimit(1)
                PhosphorIcon(name: .caretDown)
                    .frame(width: 12, height: 12)
                    .foregroundStyle(AstridTokens.textSecondary)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 12)
            .frame(minHeight: 36)
            .background(hovered ? AstridTokens.surfaceRaised : AstridTokens.surfaceInset, in: shape)
            .overlay {
                if focused || open { shape.strokeBorder(focus.color, lineWidth: focus.width) }
            }
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .focused($focused)
        .focusEffectDisabled()
        .onHover { hovered = $0 }
        .pointingHand()
        .onKeyPress(.downArrow) {
            open = true
            return .handled
        }
        .help(L10n.string("Subtitle language"))
        .accessibilityLabel(L10n.string("Subtitle language"))
        .accessibilityValue(selection.displayName)
        .accessibilityIdentifier("subtitle-browse-language")
        .popover(isPresented: $open, arrowEdge: .bottom) {
            LanguagePopup(selection: selection) { choice in
                open = false
                focused = true
                if let choice { choose(choice) }
            }
        }
    }
}

private struct LanguagePopup: View {
    typealias Language = SubtitleBrowseModel.LanguageFilter

    let selection: Language
    let finish: (Language?) -> Void
    @State private var options: SubtitleLanguageOptions
    @State private var query = ""
    @FocusState private var searching: Bool
    @Environment(\.colorSchemeContrast) private var contrast

    init(selection: Language, finish: @escaping (Language?) -> Void) {
        self.selection = selection
        self.finish = finish
        _options = State(initialValue: SubtitleLanguageOptions(selection: selection))
    }

    var body: some View {
        VStack(spacing: 6) {
            search
            if options.matches.isEmpty {
                Text(L10n.string("No matches"))
                    .font(AstridFont.text(.callout))
                    .foregroundStyle(AstridTokens.textSecondary)
                    .padding(8)
            } else {
                list
            }
        }
        .padding(6)
        .frame(width: 250)
        .presentationBackground(AstridTokens.surfaceRaised)
        .onAppear { searching = true }
        .onExitCommand { finish(nil) }
        .announces(options.highlighted?.displayName ?? L10n.string("No matches"))
    }

    private var search: some View {
        let focus = AstridTokens.fieldFocus(contrast)
        let shape = RoundedRectangle(cornerRadius: AstridTokens.radiusMd, style: .continuous)
        return HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(AstridTokens.textSecondary)
                .accessibilityHidden(true)
            TextField(L10n.string("Search…"), text: $query)
                .textFieldStyle(.plain)
                .font(AstridFont.text(.callout))
                .foregroundStyle(AstridTokens.textPrimary)
                .focused($searching)
                .accessibilityLabel(L10n.string("Search options"))
                .onChange(of: query) { _, value in
                    options = SubtitleLanguageOptions(selection: selection, query: value)
                }
                .onKeyPress(.downArrow) {
                    options.move(by: 1)
                    return .handled
                }
                .onKeyPress(.upArrow) {
                    options.move(by: -1)
                    return .handled
                }
                .onKeyPress(.home) {
                    options.highlighted = options.matches.first
                    return .handled
                }
                .onKeyPress(.end) {
                    options.highlighted = options.matches.last
                    return .handled
                }
                .onSubmit {
                    if let highlighted = options.highlighted { finish(highlighted) }
                }
            if !query.isEmpty {
                DialogIconButton(icon: .xmark, size: 11, frame: 24, label: L10n.string("Clear search")) {
                    query = ""
                    searching = true
                }
                .help(L10n.string("Clear search"))
            }
        }
        .padding(.horizontal, 8)
        .frame(minHeight: 30)
        .background(AstridTokens.surfaceInset, in: shape)
        .overlay {
            if searching { shape.strokeBorder(focus.color, lineWidth: focus.width) }
        }
    }

    private var list: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(options.matches, id: \.tag) { language in
                        let row = AstridMenuRowModel(
                            id: language.tag, title: language.displayName, detail: nil,
                            isSelected: selection == language, isEnabled: true,
                            action: { finish(language) })
                        AstridMenuDialogRow(row: row) { EmptyView() }
                            .background {
                                if searching, language == options.highlighted, language != selection {
                                    RoundedRectangle(cornerRadius: AstridTokens.radiusSm)
                                        .fill(AstridTokens.hoverWash)
                                }
                            }
                    }
                }
            }
            .frame(maxHeight: 240)
            .onChange(of: options.highlighted?.tag, initial: true) { _, tag in
                if let tag { proxy.scrollTo(tag) }
            }
        }
    }
}
