//
//  SubtitleBrowseRequestShapes.swift
//  Astrid
//

import Foundation

// MARK: - Requests

/// `SubtitleSearchBody`. `media_file_id` is an opaque string; the server
/// derives title, year, episode and hash from the file itself, so the client
/// only names the file and the language filters.
nonisolated struct SubtitleSearchBody: Encodable, Equatable, Sendable {
    let mediaFileID: String
    let languages: [String]

    private enum CodingKeys: String, CodingKey {
        case mediaFileID = "media_file_id"
        case languages
    }
}

/// `SubtitleDownloadBody`: echoes the selected result back so the server can
/// fetch the bytes from the provider and persist the row.
nonisolated struct SubtitleDownloadBody: Encodable, Equatable, Sendable {
    let mediaFileID: String
    let provider: String
    let subtitleID: String
    let language: String
    let releaseName: String
    let score: Double
    let hearingImpaired: Bool

    private enum CodingKeys: String, CodingKey {
        case mediaFileID = "media_file_id"
        case provider
        case subtitleID = "subtitle_id"
        case language
        case releaseName = "release_name"
        case score
        case hearingImpaired = "hearing_impaired"
    }

    init(mediaFileID: String, result: SubtitleSearchResult) {
        self.mediaFileID = mediaFileID
        provider = result.provider
        subtitleID = result.id
        language = result.language
        releaseName = result.releaseName
        score = result.score
        hearingImpaired = result.hearingImpaired
    }
}

/// `SubtitleUploadForm`: the multipart body of `uploadSubtitle`
/// (`POST /api/v2/subtitles/upload`). The filename's extension determines the
/// stored format (SRT, VTT, ASS, SSA or SUB); the file part is sent as
/// `application/octet-stream`. The server validates the content, detects or
/// uses the supplied language, and stores the row as a downloaded subtitle of
/// the media file.
nonisolated struct SubtitleUpload: Equatable, Sendable {
    /// The client-side upload limit the contract enforces (5 MiB).
    static let maximumBytes = 5 * 1024 * 1024

    let filename: String
    let data: Data
    /// A BCP 47 tag or ISO 639 code; nil lets the server detect it.
    let language: String?
    let languageOverride: Bool
    let releaseName: String
    let hearingImpaired: Bool
}

// MARK: - Local file validation

/// The subtitle file formats the Silo upload contract accepts
/// (`docs/subtitles-api.md` §"Multipart upload and language detection":
/// "Supported filename extensions are SRT, VTT, ASS, SSA, and SUB. The
/// filename determines format").
nonisolated enum SubtitleFileFormat: String, CaseIterable, Sendable {
    case srt, vtt, ass, ssa, sub

    var displayName: String { rawValue.uppercased() }

    /// The extension list shown in the dialog: "SRT, VTT, ASS, SSA or SUB".
    static var supportedExtensions: String {
        allCases.map(\.displayName).joined(separator: ", ")
    }

    init?(filename: String) {
        let ext = (filename as NSString).pathExtension.lowercased()
        guard let format = SubtitleFileFormat(rawValue: ext) else { return nil }
        self = format
    }
}

/// A local subtitle file the viewer chose or dropped, validated before it is
/// sent to Silo. Validation mirrors what the server enforces so an invalid
/// file is reported in the dialog without a round trip: extension, size (the
/// 5 MiB upload limit), readability, text encoding, and that the document
/// actually contains at least one cue its format can carry.
nonisolated struct ValidatedSubtitleFile: Equatable, Sendable {
    let filename: String
    let format: SubtitleFileFormat
    let data: Data
    let cueCount: Int
}

nonisolated enum SubtitleFileValidationError: Error, Equatable, Sendable {
    case unsupportedExtension(String)
    case emptyFile
    case tooLarge(bytes: Int)
    case unreadable(String)
    case notText
    case noCues

    var message: String {
        switch self {
        case .unsupportedExtension(let ext):
            if ext.isEmpty {
                return L10n.string("Unsupported subtitle file. Use an SRT, VTT, ASS, SSA or SUB file.")
            }
            return String(localized: "Unsupported subtitle file (.\(ext)). Use an SRT, VTT, ASS, SSA or SUB file.")
        case .emptyFile:
            return L10n.string("That subtitle file is empty.")
        case .tooLarge:
            return L10n.string("That subtitle file is larger than the 5 MB limit.")
        case .unreadable(let reason):
            return String(localized: "That subtitle file could not be read: \(reason)")
        case .notText:
            return L10n.string("That file does not contain readable subtitle text.")
        case .noCues:
            return L10n.string("That file does not contain readable subtitles. Use an SRT, VTT, ASS, SSA or SUB subtitle file.")
        }
    }
}

/// A bounded wait around an operation that could otherwise leave a loading
/// indicator up indefinitely: the operation runs in a task group beside a
/// watchdog; when the deadline passes (or the caller is cancelled) the group
/// cancels both children and the operation's URLSession task is cancelled
/// with it. The non-retryable download/upload is never re-sent by this
/// wrapper.
nonisolated enum SubtitleOperationTimeout {
    struct TimedOut: Error, Equatable {}

    static func run<T: Sendable>(
        seconds: Double,
        operation: @escaping @Sendable () async throws -> T
    ) async throws -> T {
        try await withThrowingTaskGroup(of: T.self) { group in
            group.addTask {
                try await operation()
            }
            group.addTask {
                try await Task.sleep(for: .seconds(seconds))
                throw TimedOut()
            }
            defer { group.cancelAll() }
            guard let first = try await group.next() else { throw TimedOut() }
            return first
        }
    }
}
