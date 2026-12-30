import AppKit
import Foundation

enum ChapterCopyField: String {
    case title, timestamp

    func text(for chapter: AudiobookTimeline.Chapter, index: Int) -> String {
        switch self {
        case .title: chapter.displayName(index: index)
        case .timestamp: PlayerControls.clock(chapter.start)
        }
    }

    @discardableResult
    func copy(_ chapter: AudiobookTimeline.Chapter, index: Int, to pasteboard: NSPasteboard = .general) -> Bool {
        pasteboard.clearContents()
        return pasteboard.setString(text(for: chapter, index: index), forType: .string)
    }
}

extension WebSessionController {
    // Resolve the metadata locally so the bridge cannot write arbitrary text.
    func handleCopyChapter(_ payload: [String: WebJSON]?) throws {
        let fields = try Self.requireObject(payload, allowed: ["itemID", "chapterIndex", "field"])
        let itemID = try Self.stringField(fields, "itemID")
        guard let chapters = titleModels[itemID]?.detail?.audiobook?.chapters,
              let index = fields["chapterIndex"]?.intValue, chapters.indices.contains(index),
              let field = ChapterCopyField(rawValue: try Self.stringField(fields, "field")) else {
            throw WebBridgeError.invalidPayload("invalid chapter or field")
        }
        guard field.copy(chapters[index], index: index) else {
            throw WebBridgeError(.internalError, "clipboard unavailable")
        }
    }
}

nonisolated struct WebAudiobookGroups: Encodable {
    struct Item: Encodable {
        let name: String
        let count: Int
        let durationLabel: String?
        let cover: String?
    }

    let items: [Item]
    let nextCursor: String?
}

extension WebSessionController {
    func handleAudiobookGroups(_ payload: [String: WebJSON]?) async throws -> WebAudiobookGroups {
        let fields = try Self.requireObject(payload, allowed: ["libraryID", "axis", "sort", "search", "cursor"])
        let id = try Self.stringField(fields, "libraryID")
        guard let home = homeModel,
              home.libraries.contains(where: { $0.id == id && $0.kind == .audiobooks }),
              let axis = AudiobookGroupPage.Axis(rawValue: try Self.stringField(fields, "axis")),
              let sort = AudiobookGroupPage.Sort(rawValue: try Self.stringField(fields, "sort")),
              let scope = await home.scope() else { throw WebBridgeError.invalidPayload("invalid audiobook group") }
        let result = try await HomeClient().audiobookGroups(
            AudiobookGroupQuery(libraryID: id, axis: axis, sort: sort, search: fields["search"]?.stringValue,
            cursor: fields["cursor"]?.stringValue), scope: scope)
        return WebAudiobookGroups(items: result.items.map { group in
            WebAudiobookGroups.Item(
                name: group.name, count: group.count, durationLabel: L10nFormat.listeningDuration(group.duration),
                cover: ArtworkURLResolver.displayString(group.covers.first.flatMap(URL.init(string:)), against: scope.baseURL))
        }, nextCursor: result.page.nextCursor)
    }
}

nonisolated struct WebAudiobookDetail: Codable, Equatable, Sendable {
    let authors: [String]
    let narrators: [String]
    let publisher: String?
    let series: String?
    let narrations: [AudiobookDetail.Narration]
    let durationLabel: String?
    let remainingLabel: String?
    let hasResume: Bool
    let currentChapter: Int?
    let chapterElapsed: Double?
    let chapterProgress: Double?
    let playable: Bool
    let chapters: [AudiobookTimeline.Chapter]

    init(_ book: AudiobookDetail) {
        authors = book.authors
        narrators = book.narrators
        publisher = book.publisher
        series = book.series
        narrations = book.narrations
        durationLabel = L10nFormat.listeningDuration(book.duration)
        remainingLabel = L10nFormat.listeningDuration(book.remaining)
        hasResume = book.position != nil
        currentChapter = book.currentChapter
        playable = book.playable
        chapters = book.chapters
        if let index = book.currentChapter, let position = book.position {
            let chapter = book.chapters[index]
            let elapsed = max(0, position - chapter.start)
            chapterElapsed = elapsed
            chapterProgress = chapter.duration.flatMap { $0 > 0 ? min(1, elapsed / $0) : nil }
        } else {
            chapterElapsed = nil
            chapterProgress = nil
        }
    }
}
