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
    func bookSeekTarget(in book: AudiobookTimeline, to position: Double) -> NextPart? {
        guard position.isFinite else { return nil }
        let target = max(0, min(position, book.duration?.nextDown ?? position))
        guard let part = book.part(at: target) else { return nil }
        return NextPart(fileID: part.fileID, tracks: nil, position: target - part.offset, wantsToPlay: wantsToPlay)
    }
}

extension PlaybackStage {
    func seekInBook(to position: Double) {
        guard let model, let request = currentRequest, let book = request.watch.audiobookTimeline,
              let part = model.bookSeekTarget(in: book, to: position) else { return }
        if part.fileID == request.startRequest.fileID {
            model.seek(toSourcePosition: part.position)
        } else {
            continueToPart(part, of: request, model: model)
        }
    }
}

struct AudiobookPlayer: View {
    let stage: PlaybackStage
    let model: PlayerModel
    let request: PlaybackRequest
    let book: AudiobookTimeline
    @State private var preview: Double?

    private var position: Double { model.bookOffset + model.positionSeconds }
    private var current: Int? { book.chapters.lastIndex { $0.start <= position } }
    private var chapter: AudiobookTimeline.Chapter? { current.map { book.chapters[$0] } }
    private var duration: Double? { book.duration ?? model.scrubbableDuration }

    var body: some View {
        Group {
            if stage.mode == .mini {
                mini
            } else {
                full
            }
        }
        .font(AstridFont.text(.callout))
        .foregroundStyle(.white)
        .id(request.startRequest.fileID)
        .onChange(of: position, initial: true) {
            if stage.listeningTimer.chapterEnd != nil {
                stage.listeningTimer.check(position: position, model: model)
            }
        }
    }

    private var mini: some View {
        HStack(spacing: 16) {
            artwork.frame(width: 54, height: 54)
            VStack(alignment: .leading) {
                Text(model.title).font(AstridFont.text(.headline, weight: .bold))
                if let current { Text(name(current)).foregroundStyle(.secondary) }
            }.lineLimit(1)
            Spacer()
            transport
            Spacer()
            Text(PlayerControls.clock(position)).monospacedDigit()
            control(.arrowsOut, L10n.string("Expand player"), stage.expand)
            control(.xmark, L10n.string("Stop"), stage.stop)
        }
        .padding(12)
        .background(.black.opacity(0.95), in: RoundedRectangle(cornerRadius: 14))
        .padding(16)
        .frame(maxHeight: .infinity, alignment: .bottom)
    }

    private var full: some View {
        VStack {
            HStack {
                control(.caretDown, L10n.string("Back to browsing"), stage.minimise)
                Text(L10n.string("Back to browsing"))
                Spacer()
                control(.stopFill, L10n.string("Stop"), stage.stop)
                control(.arrowsOut, L10n.string("Toggle full screen")) { stage.hostWindow?.toggleFullScreen(nil) }
            }.padding(20)
            Spacer()
            HStack(spacing: 48) {
                artwork.frame(maxWidth: 480, maxHeight: 480)
                VStack(spacing: 18) {
                    Text(model.title).font(AstridFont.text(.title, weight: .bold)).lineLimit(2)
                    ForEach(request.audiobookCredits.indices, id: \.self) { index in
                        Text(request.audiobookCredits[index]).foregroundStyle(.secondary).lineLimit(2)
                    }
                    if let current { Text(name(current)).font(AstridFont.text(.title3, weight: .semibold)).lineLimit(2) }
                    if model.stage.showsActivity { ProgressView().controlSize(.small) }
                    if let notice = model.notice {
                        Text(notice.message)
                        if let label = notice.actionLabel { Button(label, action: model.performNoticeAction) }
                        if let label = notice.secondaryActionLabel { Button(label, action: model.performNoticeSecondaryAction) }
                    }
                    if model.canRetry { Button(L10n.string("Try again")) { model.retry() } }
                    timeline
                    transport
                    options
                    if let duration {
                        Text(L10n.string("{time} left in book", arguments: [
                            "time": PlayerControls.clock(max(0, duration - position))
                        ])).foregroundStyle(.secondary).monospacedDigit()
                    }
                }.multilineTextAlignment(.center).frame(maxWidth: 500)
            }.padding(.horizontal, 48)
            Spacer()
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(RadialGradient(colors: [Color(red: 0.20, green: 0.30, blue: 0.32), .black],
                                   center: .leading, startRadius: 0, endRadius: 1100))
    }

    @ViewBuilder private var artwork: some View {
        Group {
            if let url = request.artwork?.url {
                ArtworkImageView(
                    request: ArtworkImageRequest(url: url, kind: .poster, mediaID: model.itemID, server: model.artworkServer),
                    content: { $0.resizable().scaledToFit() },
                    placeholder: { fallback })
            } else { fallback }
        }
        .aspectRatio(1, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .shadow(radius: 16)
    }

    private var fallback: some View {
        Color.black.opacity(0.25).overlay { PhosphorIcon(name: .speakerHigh).padding(20) }
    }

    @ViewBuilder private var timeline: some View {
        let lower = chapter?.start ?? 0
        let upper = chapter == nil ? book.chapters.first?.start ?? duration : chapter?.duration.map { lower + $0 } ?? duration
        if let upper, upper > lower {
            let value = min(upper, max(lower, preview ?? position))
            VStack {
                Slider(value: Binding(get: { value }, set: { preview = $0 }), in: lower...upper) { editing in
                    if !editing, let preview {
                        stage.seekInBook(to: min(preview, upper.nextDown))
                        self.preview = nil
                    }
                }.accessibilityLabel(L10n.string("Playback position"))
                HStack {
                    Text(PlayerControls.clock(value - lower))
                    Spacer()
                    Text(PlayerControls.remaining(position: value, duration: upper))
                }.monospacedDigit()
            }
        }
    }

    private var transport: some View {
        HStack(spacing: 14) {
            if !book.chapters.isEmpty {
                control(.skipBack, L10n.string("Previous chapter")) { select((current ?? 0) - 1) }
                    .disabled((current ?? 0) == 0)
            }
            PlayerSkipButton(model: model, direction: .back)
            control(model.wantsToPlay ? .pauseFill : .playFill, model.playbackToggleLabel, model.togglePlayback)
                .background(.white.opacity(0.18), in: Circle())
                .keyboardShortcut(.space, modifiers: [])
            PlayerSkipButton(model: model, direction: .forward)
            if !book.chapters.isEmpty {
                control(.skipForward, L10n.string("Next chapter")) { select((current ?? -1) + 1) }
                    .disabled((current ?? -1) + 1 >= book.chapters.count)
            }
        }.disabled(model.isChangingEpisode)
    }

    private var options: some View {
        HStack {
            Menu(model.speedLabel) {
                ForEach(model.speedChoices, id: \.self) { speed in
                    Button(PlayerSpeedStore.label(for: speed)) { model.setSpeed(speed) }
                }
            }
            if !book.chapters.isEmpty {
                Menu(L10n.string("Chapters")) {
                    ForEach(book.chapters.indices, id: \.self) { index in
                        Button(name(index)) { select(index) }
                    }
                }
            }
            let timer = stage.listeningTimer
            Menu(timer.minutes.map { L10n.string("{number} min", arguments: ["number": String($0)]) }
                ?? (timer.chapterEnd == nil ? L10n.string("Sleep timer") : L10n.string("End of chapter"))) {
                Button(L10n.string("Off"), action: timer.cancel)
                ForEach([15, 30, 45, 60], id: \.self) { minutes in
                    Button(L10n.string("{number} minutes", arguments: ["number": String(minutes)])) {
                        timer.schedule(minutes: minutes, stage: stage)
                    }
                }
                if let chapter, let length = chapter.duration {
                    Button(L10n.string("End of chapter")) { timer.untilChapterEnds(at: chapter.start + length) }
                }
            }
        }.fixedSize()
    }

    private func name(_ index: Int) -> String {
        let title = book.chapters[index].title
        return title.isEmpty ? L10n.string("Chapter {number}", arguments: ["number": String(index + 1)]) : title
    }

    private func select(_ index: Int) {
        guard book.chapters.indices.contains(index) else { return }
        stage.seekInBook(to: book.chapters[index].start)
    }

    private func control(_ icon: PhosphorIcon.Name, _ label: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            PhosphorIcon(name: icon).frame(width: 24, height: 24).frame(width: 44, height: 44)
        }.buttonStyle(PlayerIconButtonStyle()).accessibilityLabel(label).help(label)
    }
}
