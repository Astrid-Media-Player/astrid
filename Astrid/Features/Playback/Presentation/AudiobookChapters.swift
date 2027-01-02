import SwiftUI

extension AudiobookTimeline.Chapter {
    func displayName(index: Int) -> String {
        title.isEmpty ? L10n.string("Chapter {number}", arguments: ["number": L10nFormat.count(index + 1)]) : title
    }
}

extension AudiobookTimeline {
    func chapterName(_ index: Int) -> String {
        chapters[index].displayName(index: index)
    }

    func chapterCountLabel(_ index: Int) -> String {
        L10n.string("Chapter {number} of {total}", arguments: [
            "number": L10nFormat.count(index + 1),
            "total": L10nFormat.count(chapters.count)
        ])
    }
}

struct AudiobookChapters: View {
    let book: AudiobookTimeline
    let current: Int?
    let position: Double
    let unavailable: Bool
    let stage: PlaybackStage
    let model: PlayerModel
    @Binding var target: Int?
    @FocusState private var focused: Int?
    let select: (Int) -> Void
    let close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                AstridDialogTitle(L10n.string("Chapters"))
                Spacer()
                AstridDialogCloseButton(onClose: close)
            }
            if let current {
                Text(book.chapterCountLabel(current)).foregroundStyle(AstridTokens.textSecondary)
            }
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 4) {
                        ForEach(book.chapters.indices, id: \.self) { index in
                            row(index)
                        }
                    }
                    .padding(4)
                }
                .disabled(target != nil)
                .accessibilityHidden(target != nil)
                .overlayPreferenceValue(ChapterBounds.self) { bounds in
                    GeometryReader { geometry in
                        ChapterMenu(book: book, current: current, unavailable: unavailable, stage: stage, model: model,
                                    frames: bounds.mapValues { geometry[$0] }, size: geometry.size, target: $target)
                    }
                }
                .onChange(of: target) { previous, next in
                    if next == nil { focused = previous }
                }
                .onChange(of: current, initial: true) {
                    target = nil
                    if let current { proxy.scrollTo(current, anchor: .center) }
                }
            }
        }
        .padding(16)
        .background(AstridTokens.surfaceInset)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(L10n.string("Chapters"))
    }

    private func row(_ index: Int) -> some View {
        let chapter = book.chapters[index]
        return ListeningChapterRow(
            index: index, title: book.chapterName(index), duration: chapter.duration,
            current: current == index, completed: index < (current ?? 0),
            elapsed: index == current ? position - chapter.start : 0,
            targeted: target == index, unavailable: unavailable
        ) { if !unavailable { select(index) } }
        .id(index)
        .focused($focused, equals: index)
        .anchorPreference(key: ChapterBounds.self, value: .bounds) { [index: $0] }
        .onKeyPress(keys: [.return]) { press in
            guard press.modifiers.contains(.control) else { return .ignored }
            target = index
            return .handled
        }
        .accessibilityAction(named: Text(L10n.string("Chapter Options"))) { target = index }
    }
}

private struct ListeningChapterRow: View {
    @Environment(\.colorSchemeContrast) private var contrast
    let index: Int
    let title: String
    let duration: Double?
    let current: Bool
    let completed: Bool
    let elapsed: Double
    let targeted: Bool
    let unavailable: Bool
    let select: () -> Void
    @Environment(\.isEnabled) private var enabled
    @State private var hovered = false

    var body: some View {
        Button(action: select) {
            HStack(spacing: 10) {
                Group {
                    if current || completed {
                        PhosphorIcon(name: current ? .speakerHigh : .check).frame(width: 18, height: 18)
                    } else {
                        Text(L10nFormat.count(index + 1)).monospacedDigit()
                    }
                }
                .frame(width: 36)
                .foregroundStyle(current ? AstridTokens.accentText : AstridTokens.textSecondary)
                VStack(alignment: .leading, spacing: 6) {
                    Text(title).font(AstridFont.text(.callout, weight: .semibold)).lineLimit(2)
                    if current, let duration, duration > 0 {
                        ProgressView(value: min(duration, max(0, elapsed)), total: duration)
                            .progressViewStyle(.linear).tint(AstridTokens.playbackProgress(contrast))
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if let duration {
                    Text(PlayerControls.clock(duration)).font(AstridFont.text(.caption).monospacedDigit())
                        .foregroundStyle(AstridTokens.textSecondary).fixedSize()
                }
            }
            .padding(.horizontal, 8)
            .frame(minHeight: 52)
            .background(background, in: RoundedRectangle(cornerRadius: AstridTokens.radiusMd))
            .contentShape(.rect)
        }
        .buttonStyle(PlayerTrackStyle())
        .opacity(unavailable ? 0.5 : 1)
        .pointingHand(enabled && !unavailable)
        .onHover { hovered = $0 }
        .animation(.easeInOut(duration: 0.12), value: hovered)
        .help(title)
        .accessibilityLabel(title)
        .accessibilityValue(accessibilityStatus)
        .accessibilityAddTraits(current ? .isSelected : [])
    }

    private var accessibilityStatus: String {
        let state = current ? L10n.string("Current chapter") : completed ? L10n.string("Finished") : nil
        return [state, duration.map { PlayerControls.clock($0) }].compactMap { $0 }.joined(separator: ", ")
    }

    private var background: Color {
        if targeted || (enabled && hovered && !unavailable) { return current ? AstridTokens.accent.opacity(0.3) : AstridTokens.hoverWash }
        return current ? AstridTokens.accentSoft : .clear
    }
}

enum ListeningMenu { case speed, timer }

extension ListeningTimer {
    var label: String {
        if let minutes { return L10n.string("{number} min", arguments: ["number": L10nFormat.count(minutes)]) }
        return chapterEnd == nil ? L10n.string("Sleep Timer") : L10n.string("End of Chapter")
    }
}

struct ListeningMenuAnchor: PreferenceKey {
    static var defaultValue: Anchor<CGRect>? { nil }
    static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) {
        value = value ?? nextValue()
    }
}

struct ListeningOptions: View {
    let menu: ListeningMenu
    let stage: PlaybackStage
    let model: PlayerModel
    let chapter: AudiobookTimeline.Chapter?
    let source: CGRect
    let dismiss: () -> Void

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.clear.contentShape(.rect).onTapGesture(perform: dismiss)
            VStack(spacing: 2) {
                ForEach(menu == .speed ? model.speedRows(dismiss: dismiss) : timerRows) { row in
                    AstridMenuDialogRow(row: row)
                }
            }
            .padding(8)
            .frame(width: 220)
            .background(AstridTokens.surfaceOverlay, in: RoundedRectangle(cornerRadius: AstridTokens.radiusLg))
            .overlay {
                RoundedRectangle(cornerRadius: AstridTokens.radiusLg).strokeBorder(AstridTokens.border)
            }
            .shadow(radius: 16)
            .dialogKeyboard(onDismiss: dismiss)
            .frame(height: max(0, source.minY - 8), alignment: .bottom)
            .offset(x: max(8, source.midX - 110))
        }
    }

    private var timerRows: [AstridMenuRowModel] {
        let timer = stage.listeningTimer
        var rows = [AstridMenuRowModel(
            id: "off", title: L10n.string("Off"), detail: nil,
            isSelected: timer.minutes == nil && timer.chapterEnd == nil, isEnabled: true
        ) {
            timer.cancel()
            dismiss()
        }]
        for minutes in [15, 30, 45, 60] {
            rows.append(AstridMenuRowModel(
                id: String(minutes), title: L10n.string("{number} minutes", arguments: ["number": L10nFormat.count(minutes)]),
                detail: nil, isSelected: timer.minutes == minutes, isEnabled: true
            ) {
                timer.schedule(minutes: minutes, stage: stage)
                dismiss()
            })
        }
        if let chapter, let duration = chapter.duration {
            let end = chapter.start + duration
            rows.append(AstridMenuRowModel(
                id: "chapter", title: L10n.string("End of Chapter"), detail: nil,
                isSelected: timer.chapterEnd == end, isEnabled: true
            ) {
                timer.untilChapterEnds(at: end)
                dismiss()
            })
        }
        return rows
    }
}
