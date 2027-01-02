import SwiftUI

@MainActor @Observable
final class ListeningTimer {
    private(set) var minutes: Int?
    private(set) var chapterEnd: Double?
    @ObservationIgnored private var task: Task<Void, Never>?

    func cancel() {
        task?.cancel()
        task = nil
        minutes = nil
        chapterEnd = nil
    }

    func schedule(minutes: Int, stage: PlaybackStage) {
        cancel()
        self.minutes = minutes
        task = Task { [weak self, weak stage] in
            do { try await Task.sleep(for: .seconds(minutes * 60)) } catch { return }
            self?.cancel()
            if let model = stage?.model, model.wantsToPlay { model.togglePlayback() }
        }
    }

    func untilChapterEnds(at end: Double) {
        cancel()
        chapterEnd = end
    }

    func check(position: Double, model: PlayerModel) {
        guard let chapterEnd, position >= chapterEnd else { return }
        cancel()
        if model.wantsToPlay { model.togglePlayback() }
    }
}

extension PlayerModel {
    func bookSeekTarget(in book: AudiobookTimeline, to position: Double, play: Bool = false) -> NextPart? {
        guard position.isFinite else { return nil }
        let target = max(0, min(position, book.duration?.nextDown ?? position))
        guard let part = book.part(at: target) else { return nil }
        return NextPart(fileID: part.fileID, tracks: nil, position: target - part.offset, wantsToPlay: play || wantsToPlay)
    }
}

extension PlaybackStage {
    func seekInBook(to position: Double, play: Bool = false) {
        guard let model, let request = currentRequest, let book = request.watch.audiobookTimeline,
              let part = model.bookSeekTarget(in: book, to: position, play: play) else { return }
        if part.fileID == request.startRequest.fileID {
            model.seek(toSourcePosition: part.position)
            if play, !model.wantsToPlay { model.togglePlayback() }
        } else {
            continueToPart(part, of: request, model: model)
        }
    }
}

struct AudiobookPlayer: View {
    let stage: PlaybackStage
    let model: PlayerModel
    let book: AudiobookTimeline
    @State private var preview: Double?
    @State private var isFullScreen = false
    @State private var showsChapters = false
    @State private var chapterTarget: Int?
    @State private var menu: ListeningMenu?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    private var position: Double {
        let start = stage.currentRequest?.startRequest.startPositionSeconds
        return model.bookOffset + (model.plan == nil ? start ?? model.positionSeconds : model.positionSeconds)
    }
    private var current: Int? { book.chapterIndex(at: position) }
    private var chapter: AudiobookTimeline.Chapter? { current.map { book.chapters[$0] } }
    private var duration: Double? { book.duration ?? model.scrubbableDuration }
    private var unavailable: Bool {
        if case .failed = model.stage { return true }
        return model.isChangingEpisode || model.plan == nil
    }

    var body: some View {
        Group {
            if stage.mode == .mini {
                mini
            } else {
                full
                    .disabled(menu != nil)
                    .accessibilityHidden(menu != nil)
                    .overlayPreferenceValue(ListeningMenuAnchor.self) { anchor in
                        PlayerFade(isShown: menu != nil && anchor != nil) {
                            if let menu, let anchor {
                                GeometryReader { geometry in
                                    ListeningOptions(menu: menu, stage: stage, model: model, chapter: chapter,
                                                     source: geometry[anchor]) { self.menu = nil }
                                }
                            }
                        }
                    }
            }
        }
        .font(AstridFont.text(.callout))
        .foregroundStyle(AstridTokens.textPrimary)
        .onChange(of: stage.currentRequest?.startRequest.fileID) { preview = nil }
        .onChange(of: stage.mode) {
            menu = nil
            chapterTarget = nil
        }
        .onChange(of: showsChapters) { chapterTarget = nil }
        .onChange(of: position, initial: true) {
            if stage.listeningTimer.chapterEnd != nil {
                stage.listeningTimer.check(position: position, model: model)
            }
        }
    }

    private var mini: some View {
        HStack(spacing: 12) {
            artwork(size: 54)
            VStack(alignment: .leading, spacing: 4) {
                Text(model.title).font(AstridFont.text(.headline, weight: .bold)).help(model.title)
                if let message = model.notice?.message ?? activity ?? current.map(book.chapterName) {
                    Text(message).foregroundStyle(AstridTokens.textSecondary).help(message)
                }
            }
            .lineLimit(1)
            .frame(maxWidth: .infinity, alignment: .leading)
            if model.canRetry { retry }
            transport.fixedSize()
            Text(PlayerControls.clock(position)).monospacedDigit().fixedSize()
            control(.arrowsOut, L10n.string("Return to the player"), stage.expand)
            control(.xmark, L10n.string("Stop"), showsHelp: false, stage.stop)
        }
        .padding(12)
        .background(AstridTokens.surfaceOverlay, in: RoundedRectangle(cornerRadius: AstridTokens.radiusLg))
        .shadow(radius: 12)
        .padding(16)
        .frame(maxHeight: .infinity, alignment: .bottom)
    }

    private var full: some View {
        VStack(spacing: 0) {
            HStack {
                Button(action: stage.minimise) {
                    HStack {
                        PhosphorIcon(name: .caretDown).frame(width: 20, height: 20)
                        Text(L10n.string("Back to browsing"))
                    }.frame(height: 44).contentShape(.rect)
                }.buttonStyle(PlayerTextLinkButtonStyle())
                Spacer()
                control(.stopFill, L10n.string("Stop"), stage.stop)
                PlayerFullScreenButton(isFullScreen: isFullScreen) { (stage.hostWindow ?? NSApp.keyWindow)?.toggleFullScreen(nil) }
                    .keyboardShortcut("f", modifiers: [])
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 10)
            .background(AstridTokens.surfaceInset)
            HStack(spacing: 0) {
                GeometryReader { area in
                    let width = area.size.width
                    HStack(spacing: 40) {
                        if width >= 780 {
                            artwork(size: min(460, width * 0.32, area.size.height * 0.8))
                        }
                        details.frame(maxWidth: 500)
                    }
                    .padding(.horizontal, 32)
                    .frame(width: width, height: area.size.height)
                }
                if showsChapters {
                    AudiobookChapters(book: book, current: current, position: position,
                                      unavailable: unavailable, stage: stage, model: model, target: $chapterTarget, select: select,
                                      close: { showsChapters = false })
                        .frame(width: 360)
                        .transition(reduceMotion ? .identity : .move(edge: .trailing))
                }
            }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: showsChapters)
        }
        .background {
            AstridTokens.background
            if !reduceTransparency {
                RadialGradient(colors: [AstridTokens.surfaceActive, .clear], center: .leading,
                               startRadius: 0, endRadius: 960)
            }
        }
        .background(PlayerFullScreenBridge(hidesToolbar: false) { isFullScreen = $0 })
        .onExitCommand {
            if chapterTarget != nil {
                chapterTarget = nil
            } else if showsChapters {
                showsChapters = false
            } else {
                stage.minimise()
            }
        }
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(model.title).font(AstridFont.text(.title, weight: .bold))
                .lineLimit(2).help(model.title).accessibilityAddTraits(.isHeader)
            let credits = stage.currentRequest?.audiobookCredits.joined(separator: " · ") ?? ""
            Text(credits).foregroundStyle(AstridTokens.textSecondary)
                .lineLimit(2, reservesSpace: true).help(credits).accessibilityHidden(credits.isEmpty)
            feedback.frame(height: 42).announces(model.notice?.message ?? activity)
            if let current {
                Text(book.chapterCountLabel(current))
                    .font(AstridFont.text(.caption)).foregroundStyle(AstridTokens.textSecondary)
                let name = book.chapterName(current)
                Text(name).font(AstridFont.text(.title3, weight: .semibold))
                    .lineLimit(2, reservesSpace: true).help(name)
            }
            timeline
            transport.frame(maxWidth: .infinity)
            options.frame(maxWidth: .infinity)
            if let duration {
                ListeningRemaining(seconds: Int(saturating: max(0, duration - position).rounded(.up)))
                    .equatable()
                    .frame(maxWidth: .infinity)
            }
        }
    }

    private var activity: String? {
        switch model.stage {
        case .buffering, .rebuffering: L10n.string("Buffering…")
        case .reconnecting, .recovering: L10n.string("Reconnecting…")
        case .connecting, .preparing, .ready: L10n.string("Loading audiobook…")
        default: nil
        }
    }

    private var feedback: some View {
        HStack {
            if let activity {
                LoadingSpinner(size: .inline)
                Text(activity)
            } else if let notice = model.notice {
                Text(notice.message).lineLimit(2).help(notice.message)
                if let label = notice.actionLabel {
                    AstridDialogButton(label: label, action: model.performNoticeAction)
                }
                if let label = notice.secondaryActionLabel {
                    AstridDialogButton(label: label, action: model.performNoticeSecondaryAction)
                }
            }
            if model.canRetry { retry }
        }
        .foregroundStyle(AstridTokens.textSecondary)
    }

    private var retry: some View {
        AstridDialogButton(label: L10n.string("Try Again"), variant: .primary) { model.retry() }
    }

    private func artwork(size: CGFloat) -> some View {
        AstridTokens.surfaceRaised
            .frame(width: size, height: size)
            .overlay {
                if let url = stage.currentRequest?.artwork?.url ?? model.backdropURL {
                    ArtworkImageView(
                        request: ArtworkImageRequest(url: url, kind: .poster, mediaID: model.itemID, server: model.artworkServer),
                        content: { $0.resizable().scaledToFill() },
                        placeholder: { fallback })
                } else { fallback }
            }
            .clipShape(RoundedRectangle(cornerRadius: AstridTokens.radiusLg))
            .shadow(radius: 16)
            .accessibilityHidden(true)
    }

    private var fallback: some View {
        PhosphorIcon(name: .speakerHigh).frame(maxWidth: 56, maxHeight: 56).padding(12)
    }

    private var timeline: some View {
        let lower = chapter?.start ?? 0
        let upper = chapter == nil ? book.chapters.first?.start ?? duration : chapter?.duration.map { lower + $0 } ?? duration
        let value = max(lower, min(preview ?? position, upper ?? position))
        let elapsed = PlayerControls.clock(value - lower)
        return VStack(spacing: 4) {
            if let upper, upper > lower {
                PlayerScrubber(model: model, range: lower...upper, position: position, scrubbing: $preview,
                               spokenPosition: PlayerModel.spokenPosition(value - lower, duration: upper - lower)) { target in
                    stage.seekInBook(to: min(target, upper.nextDown))
                }
                .disabled(unavailable)
                .opacity(unavailable ? 0.5 : 1)
            } else {
                Capsule().fill(AstridTokens.scrubberTrack).frame(height: 4).frame(height: 16)
                    .accessibilityLabel(L10n.string("Seeking is unavailable"))
            }
            HStack {
                Text(elapsed)
                Spacer()
                if let upper { Text(PlayerControls.remaining(position: value, duration: upper)) }
            }.monospacedDigit().foregroundStyle(AstridTokens.textSecondary)
        }
    }

    private var iconAppearance: MiniPlayerIconStyle.Appearance? {
        stage.mode == .mini ? .audiobook : nil
    }

    private var transport: some View {
        let size: CGFloat = stage.mode == .mini ? 44 : 60
        return HStack(spacing: stage.mode == .mini ? 4 : 16) {
            if !book.chapters.isEmpty {
                control(.skipBack, L10n.string("Previous chapter")) { select((current ?? 0) - 1) }
                    .disabled((current ?? 0) == 0)
            }
            PlayerSkipButton(model: model, direction: .back, appearance: iconAppearance)
                .keyboardShortcut(stage.mode == .mini || chapterTarget != nil ? nil : KeyboardShortcut(.leftArrow, modifiers: []))
            Button(action: model.togglePlayback) {
                PhosphorIcon(name: model.wantsToPlay ? .pauseFill : .playFill)
                    .frame(width: 26, height: 26)
                    .frame(width: size, height: size)
                    .background {
                        if stage.mode != .mini { Circle().fill(AstridTokens.textPrimary) }
                    }
            }
            .foregroundStyle(AstridTokens.background)
            .playerIconStyle(mini: stage.mode == .mini ? .audiobookPlayback : nil)
            .help(model.playbackToggleLabel)
            .accessibilityLabel(model.playbackToggleLabel)
            .keyboardShortcut(chapterTarget == nil ? KeyboardShortcut(.space, modifiers: []) : nil)
            PlayerSkipButton(model: model, direction: .forward, appearance: iconAppearance)
                .keyboardShortcut(stage.mode == .mini || chapterTarget != nil ? nil : KeyboardShortcut(.rightArrow, modifiers: []))
            if !book.chapters.isEmpty {
                control(.skipForward, L10n.string("Next chapter")) { select((current ?? -1) + 1) }
                    .disabled((current ?? -1) + 1 >= book.chapters.count)
            }
        }.disabled(unavailable)
    }

    private var options: some View {
        HStack(spacing: 12) {
            AstridDialogButton(label: model.speedLabel, icon: .gauge) { menu = .speed }
                .anchorPreference(key: ListeningMenuAnchor.self, value: .bounds) { menu == .speed ? $0 : nil }
                .disabled(stage.currentRequest == nil)
                .help(L10n.string("Playback speed"))
                .accessibilityLabel(L10n.string("Playback speed"))
                .accessibilityValue(model.speedLabel)
            if !book.chapters.isEmpty {
                AstridDialogButton(label: L10n.string("Chapters"), icon: .listBullets, variant: showsChapters ? .primary : .standard) {
                    showsChapters.toggle()
                }.accessibilityAddTraits(showsChapters ? .isSelected : [])
            }
            AstridDialogButton(label: stage.listeningTimer.label) { menu = .timer }
                .anchorPreference(key: ListeningMenuAnchor.self, value: .bounds) { menu == .timer ? $0 : nil }
                .disabled(stage.currentRequest == nil)
                .help(L10n.string("Sleep Timer"))
                .accessibilityLabel(L10n.string("Sleep Timer"))
                .accessibilityValue(stage.listeningTimer.label)
        }
    }

    private func select(_ index: Int) {
        guard book.chapters.indices.contains(index) else { return }
        stage.seekInBook(to: book.chapters[index].start)
    }
}

private extension AudiobookPlayer {
    @ViewBuilder
    func control(
        _ icon: PhosphorIcon.Name,
        _ label: String,
        showsHelp: Bool = true,
        _ action: @escaping () -> Void
    ) -> some View {
        let button = Button(action: action) {
            PhosphorIcon(name: icon).frame(width: 24, height: 24).frame(width: 44, height: 44).contentShape(.rect)
        }.playerIconStyle(mini: iconAppearance).accessibilityLabel(label)
        if showsHelp {
            button.help(label)
        } else {
            button
        }
    }
}

private struct ListeningRemaining: View, Equatable {
    let seconds: Int

    var body: some View {
        if let time = L10nFormat.listeningDuration(Double(seconds)) {
            Text(L10n.string("{time} left in book", arguments: ["time": time]))
                .foregroundStyle(AstridTokens.textSecondary).monospacedDigit()
        } else {
            Text(L10n.string("Finished"))
        }
    }
}
