import Foundation

/// A file clock belongs to one playback session. Only the book clock crosses devices.
nonisolated struct AudiobookTimeline: Equatable, Sendable {
    struct Part: Equatable, Sendable {
        let fileID: Int
        let offset: Double
        let duration: Double?
    }

    struct Chapter: Codable, Equatable, Sendable {
        let title: String
        let start: Double
        let duration: Double?
    }

    let parts: [Part]
    let chapters: [Chapter]
    let duration: Double?

    struct Source {
        let id: Int?
        let duration: Double?
        var chapters: [PlaybackChapter] = []
    }

    init?(_ files: [Source]) {
        guard !files.isEmpty else { return nil }
        var parts = [Part]()
        var starts = [PlaybackChapter]()
        var offset = 0.0
        var seen = Set<Int>()
        for file in files {
            guard let id = file.id, id > 0, seen.insert(id).inserted else { return nil }
            let duration = file.duration.flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
            guard duration != nil || files.count == 1 else { return nil }
            parts.append(Part(fileID: id, offset: offset, duration: duration))
            for chapter in file.chapters.sorted(by: { $0.start < $1.start }) {
                guard chapter.start.isFinite, chapter.start >= 0, chapter.start < (duration ?? .infinity),
                      offset + chapter.start > (starts.last?.start ?? -1) else { continue }
                starts.append(PlaybackChapter(id: starts.count, title: chapter.title.trimmingCharacters(in: .whitespacesAndNewlines),
                                              start: offset + chapter.start))
            }
            offset += duration ?? 0
            guard offset.isFinite else { return nil }
        }
        self.parts = parts
        duration = offset > 0 ? offset : nil
        let end = duration
        chapters = starts.enumerated().map { index, chapter in
            let next = index + 1 < starts.count ? starts[index + 1].start : end
            return Chapter(title: chapter.title, start: chapter.start, duration: next.map { $0 - chapter.start })
        }
    }

    func chapterIndex(at position: Double) -> Int? {
        guard position.isFinite else { return nil }
        var lower = 0
        var upper = chapters.count
        while lower < upper {
            let middle = lower + (upper - lower) / 2
            if chapters[middle].start <= position { lower = middle + 1 } else { upper = middle }
        }
        return lower == 0 ? nil : lower - 1
    }

    func part(at position: Double) -> Part? {
        guard position.isFinite, position >= 0, position < (duration ?? .infinity) else { return nil }
        return parts.last { $0.offset <= position }
    }

    static func rewind(after seconds: Double) -> Double {
        guard seconds.isFinite, seconds >= 10 else { return 0 }
        if seconds < 60 { return 3 }
        if seconds < 600 { return 10 }
        return seconds < 3600 ? 20 : 30
    }

    func resumePoint(_ position: Double?, played: Bool?, inProgress: Bool?) -> Double? {
        guard let position, position > 0, part(at: position) != nil, inProgress ?? (played != true) else { return nil }
        return position
    }

    func next(after fileID: Int) -> Part? {
        guard let index = parts.firstIndex(where: { $0.fileID == fileID }), index + 1 < parts.count else { return nil }
        return parts[index + 1]
    }
}

nonisolated struct AudiobookDetail: Codable, Equatable, Sendable {
    struct Narration: Codable, Equatable, Sendable {
        let id: String
        let names: [String]
    }

    let authors: [String]
    let narrators: [String]
    let publisher: String?
    let series: String?
    let narrations: [Narration]
    let duration: Double?
    let chapters: [AudiobookTimeline.Chapter]
    private(set) var position: Double?
    private(set) var currentChapter: Int?
    private(set) var remaining: Double?
    let playable: Bool

    mutating func clearResume() {
        position = nil
        remaining = nil
        currentChapter = nil
    }

    @MainActor var creditLines: [String] {
        var lines = [String]()
        if !authors.isEmpty { lines.append(authors.joined(separator: ", ")) }
        if !narrators.isEmpty {
            lines.append(L10n.string("Narrated by {names}", arguments: ["names": narrators.joined(separator: ", ")]))
        }
        return lines
    }

    private enum Keys: String, CodingKey {
        case audiobook, authors, versions
    }

    init(detail decoder: any Decoder, progress: WatchRollup?) throws {
        let container = try decoder.container(keyedBy: Keys.self)
        let metadata = try? container.decode(AudiobookMetadata.self, forKey: .audiobook)
        authors = metadata?.authors?.map(\.name) ?? (try? container.decode([String].self, forKey: .authors)) ?? []
        narrators = metadata?.narrators?.map(\.name) ?? []
        publisher = metadata?.publisher
        series = metadata?.series?.name
        narrations = metadata?.otherNarrations?.compactMap { alternative in
            guard let names = alternative.narrators, !names.isEmpty else { return nil }
            return Narration(id: alternative.id, names: names)
        } ?? []
        let files = (try? container.decode([AudiobookFile].self, forKey: .versions)) ?? []
        let timeline = AudiobookTimeline(files.map { file in
            .init(id: Int(file.fileID), duration: file.duration, chapters: (file.chapters ?? []).enumerated().map { index, chapter in
                PlaybackChapter(id: index, title: chapter.title ?? "", start: chapter.start)
            })
        })
        playable = timeline != nil
        duration = timeline?.duration ?? metadata?.totalDuration ?? progress?.durationSeconds
        chapters = timeline?.chapters ?? []
        position = timeline?.resumePoint(
            progress?.positionSeconds, played: progress?.played, inProgress: progress?.isInProgress)
        let point = position
        currentChapter = point.flatMap { value in timeline?.chapterIndex(at: value) }
        remaining = duration.flatMap { total in point.map { max(0, total - $0) } }
    }
}

private nonisolated struct AudiobookMetadata: Decodable {
    let authors, narrators: [AudiobookCredit]?
    let publisher: String?
    let series: AudiobookCredit?
    let otherNarrations: [AudiobookAlternative]?
    let totalDuration: Double?

    enum CodingKeys: String, CodingKey {
        case authors, narrators, publisher, series
        case otherNarrations = "other_narrations"
        case totalDuration = "total_duration_seconds"
    }
}

private nonisolated struct AudiobookCredit: Decodable {
    let name: String
}

private nonisolated struct AudiobookAlternative: Decodable {
    let id: String
    let narrators: [String]?

    enum CodingKeys: String, CodingKey {
        case id = "content_id"
        case narrators
    }
}

private nonisolated struct AudiobookFile: Decodable {
    let fileID: String
    let duration: Double?
    let chapters: [AudiobookEntry]?

    enum CodingKeys: String, CodingKey {
        case fileID = "file_id"
        case duration, chapters
    }
}

private nonisolated struct AudiobookEntry: Decodable {
    let title: String?
    let start: Double

    enum CodingKeys: String, CodingKey {
        case title
        case start = "start_seconds"
    }
}

nonisolated extension WatchState {
    func openingPosition(
        chapter: Int?, resumeChapter: Bool = false, serverResume: Double?, localAuthoritative: Bool, fallback: Double?
    ) throws -> Double? {
        if let chapter {
            guard let timeline = audiobookTimeline, timeline.chapters.indices.contains(chapter) else {
                throw PlaybackStartError.noVersions
            }
            if resumeChapter, let serverResume, timeline.chapterIndex(at: serverResume) == chapter,
               timeline.part(at: serverResume) != nil { return serverResume }
            return timeline.chapters[chapter].start
        }
        // An explicit reset or completion supersedes an earlier list position.
        let hasProgress = localAuthoritative || userData?.positionSeconds != nil || userData?.isPlayed == true
        let resume = hasProgress ? serverResume : fallback
        // Silo Web restores ten seconds of context on a cold start. Explicit
        // chapter selections above and file-to-file transitions stay exact.
        return isAudiobook ? resume.map { max(0, $0 - 10) } : resume
    }
}

nonisolated extension WatchState {
    func bookOpening(position: Double?, fileID: Int?) throws -> (PlayableVersion, Double?) {
        guard let timeline = audiobookTimeline else { throw PlaybackStartError.noVersions }
        if let fileID {
            guard let file = version(fileID) else { throw PlaybackStartError.noVersions }
            return (file, position ?? 0)
        }
        let seconds = position ?? savedResumePosition ?? 0
        guard let part = timeline.part(at: seconds), let file = version(part.fileID) else {
            throw PlaybackStartError.noVersions
        }
        return (file, seconds - part.offset)
    }
}
