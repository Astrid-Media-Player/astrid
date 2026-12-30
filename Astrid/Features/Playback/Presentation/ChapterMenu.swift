import AppKit
import SwiftUI

struct ChapterBounds: PreferenceKey {
    static var defaultValue: [Int: Anchor<CGRect>] { [:] }
    static func reduce(value: inout [Int: Anchor<CGRect>], nextValue: () -> [Int: Anchor<CGRect>]) {
        value.merge(nextValue(), uniquingKeysWith: { _, new in new })
    }
}

/// Use one player event monitor for the visible rows, including in very long books.
struct ChapterMenu: View {
    let book: AudiobookTimeline
    let current: Int?
    let unavailable: Bool
    let stage: PlaybackStage
    let model: PlayerModel
    let frames: [Int: CGRect]
    let size: CGSize
    @Binding var target: Int?
    @State private var pointer: CGPoint?
    @State private var menuSize = CGSize(width: 224, height: 192)
    @Environment(\.isEnabled) private var enabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var anchor: CGPoint? {
        guard let target, let frame = frames[target] else { return nil }
        return pointer ?? CGPoint(x: frame.minX + 12, y: frame.maxY)
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.clear.allowsHitTesting(false)
            if let target, book.chapters.indices.contains(target), let anchor {
                let origin = PlayerStatsMenu.origin(at: anchor, in: size, size: menuSize)
                VStack(spacing: 0) {
                    ForEach(rows(for: target)) { row in
                        if row.id == "title" {
                            Rectangle().fill(AstridTokens.border).frame(height: 1)
                                .padding(.horizontal, 6).padding(.vertical, 4)
                        }
                        AstridMenuDialogRow(row: row)
                    }
                }
                .padding(6)
                .frame(width: 224)
                .background(AstridTokens.surfaceOverlay, in: .rect(cornerRadius: AstridTokens.radiusLg))
                .shadow(color: .black.opacity(0.4), radius: 12, y: 4)
                .onGeometryChange(for: CGSize.self) { $0.size } action: { menuSize = $0 }
                .dialogKeyboard(onDismiss: dismiss)
                .offset(x: origin.x, y: origin.y)
                .transition(reduceMotion ? .identity : .opacity.combined(with: .scale(scale: 0.96, anchor: .topLeading)))
            }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: target != nil)
        .background {
            if enabled {
                PlayerMenuEvents(anchor: Binding(get: { anchor }, set: { point in
                    pointer = point
                    target = point.flatMap { point in frames.first { $0.value.contains(point) }?.key }
                }), menuSize: menuSize).allowsHitTesting(false)
            }
        }
        .onChange(of: target) { if target == nil { pointer = nil } }
        .onChange(of: enabled) { if !enabled { dismiss() } }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in dismiss() }
    }

    private func dismiss() {
        target = nil
        pointer = nil
    }

    func rows(for index: Int) -> [AstridMenuRowModel] {
        let chapter = book.chapters[index]
        let active = index == current
        var rows = [AstridMenuRowModel]()
        func add(_ id: String, _ title: String, icon: PhosphorIcon.Name, enabled: Bool = true, action: @escaping () -> Void) {
            rows.append(AstridMenuRowModel(id: id, title: title, detail: nil, isSelected: false, isEnabled: enabled, icon: icon) {
                dismiss()
                action()
            })
        }
        if active, !model.wantsToPlay {
            add("resume", L10n.string("Resume Chapter"), icon: .play, enabled: !unavailable) {
                if !model.wantsToPlay { model.togglePlayback() }
            }
        }
        add("play", active ? L10n.string("Play from Beginning") : L10n.string("Play Chapter"),
            icon: active ? .arrowCounterClockwise : .play, enabled: !unavailable) {
            if !active, stage.listeningTimer.chapterEnd != nil { stage.listeningTimer.cancel() }
            stage.seekInBook(to: chapter.start, play: true)
        }
        if active, let duration = chapter.duration, duration > 0 {
            let end = chapter.start + duration
            let timer = stage.listeningTimer
            if timer.chapterEnd == end {
                add("cancel", L10n.string("Cancel Sleep Timer"), icon: .xmark) { timer.cancel() }
            } else {
                add("stop", L10n.string("Stop After This Chapter"), icon: .timer, enabled: !unavailable) {
                    timer.untilChapterEnds(at: end)
                }
            }
        }
        add("title", L10n.string("Copy Chapter Title"), icon: .copy) { copy(.title, index: index) }
        add("timestamp", L10n.string("Copy Timestamp"), icon: .clock) { copy(.timestamp, index: index) }
        return rows
    }

    private func copy(_ field: ChapterCopyField, index: Int) {
        if !field.copy(book.chapters[index], index: index) { NSSound.beep() }
    }
}
