//
//  SubtitleFileValidator.swift
//  Astrid
//

import Foundation

/// Reads and validates a subtitle file from disk.
nonisolated enum SubtitleFileValidator {
    static func validate(fileURL: URL) -> Result<ValidatedSubtitleFile, SubtitleFileValidationError> {
        let filename = fileURL.lastPathComponent
        let ext = fileURL.pathExtension.lowercased()
        guard let format = SubtitleFileFormat(filename: filename) else {
            return .failure(.unsupportedExtension(ext))
        }
        // Sandboxed file access: a URL from the open panel or a Finder drop
        // may carry a security scope. Access is held only while the file is
        // read, and released before returning so nothing leaks.
        let didStartScope = fileURL.startAccessingSecurityScopedResource()
        defer { if didStartScope { fileURL.stopAccessingSecurityScopedResource() } }
        // Size first, so an enormous file is never read into memory.
        let size: Int?
        do {
            let values = try fileURL.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
            size = values.fileSize
            if values.isRegularFile == false {
                return .failure(.unreadable(L10n.string("it is not a regular file")))
            }
        } catch {
            return .failure(.unreadable(Self.describeReadFailure(error)))
        }
        if let size, size > SubtitleUpload.maximumBytes {
            return .failure(.tooLarge(bytes: size))
        }
        let data: Data
        do {
            data = try Data(contentsOf: fileURL)
        } catch {
            return .failure(.unreadable(Self.describeReadFailure(error)))
        }
        return validate(data: data, filename: filename, format: format)
    }

    /// A readable reason a file could not be read: a file that was moved,
    /// deleted or is not permitted says so plainly.
    static func describeReadFailure(_ error: Error) -> String {
        let cocoaError = error as NSError
        if cocoaError.domain == NSCocoaErrorDomain {
            switch cocoaError.code {
            case NSFileNoSuchFileError, NSFileReadNoSuchFileError:
                return L10n.string("the file no longer exists")
            case NSFileReadNoPermissionError:
                return L10n.string("Astrid does not have permission to read it")
            case NSFileReadUnknownError:
                return L10n.string("the file could not be read")
            default:
                break
            }
        }
        return cocoaError.localizedDescription
    }

    /// Validates in-memory bytes with the file's name and format.
    static func validate(
        data: Data, filename: String, format: SubtitleFileFormat
    ) -> Result<ValidatedSubtitleFile, SubtitleFileValidationError> {
        guard !data.isEmpty else { return .failure(.emptyFile) }
        guard data.count <= SubtitleUpload.maximumBytes else {
            return .failure(.tooLarge(bytes: data.count))
        }
        guard let text = decodeText(data) else { return .failure(.notText) }
        let cues = cueCount(in: text, format: format)
        guard cues > 0 else { return .failure(.noCues) }
        return .success(ValidatedSubtitleFile(filename: filename, format: format, data: data, cueCount: cues))
    }

    /// Decodes the file's bytes as text: UTF-8 (with or without BOM), UTF-16
    /// with a BOM (which the server converts to UTF-8), or a legacy single-byte
    /// encoding, which the server also accepts and converts on delivery. Binary
    /// data fails by containing NUL bytes without a UTF-16 BOM.
    static func decodeText(_ data: Data) -> String? {
        if data.starts(with: [0xFF, 0xFE]) || data.starts(with: [0xFE, 0xFF]) {
            if let utf16 = String(data: data, encoding: .utf16) { return stripBOM(utf16) }
            return nil
        }
        if let utf8 = String(data: data, encoding: .utf8) { return stripBOM(utf8) }
        // Binary data has NUL bytes; a text subtitle in a legacy code page
        // does not.
        if data.contains(0) { return nil }
        for encoding in [String.Encoding.windowsCP1252, .isoLatin1] {
            if let text = String(data: data, encoding: encoding) { return stripBOM(text) }
        }
        return nil
    }

    /// Removes a leading byte-order mark so the first cue or timing line
    /// parses cleanly.
    private static func stripBOM(_ text: String) -> String {
        if text.unicodeScalars.first?.value == 0xFEFF {
            return String(text.unicodeScalars.dropFirst())
        }
        return text
    }

    /// Counts cues the format can carry, using the same shape rules the
    /// server's content check uses: SRT/WebVTT need a timing line followed by
    /// text, ASS/SSA a displayed `Dialogue:` event, SUB a MicroDVD/SubViewer
    /// cue.
    static func cueCount(in text: String, format: SubtitleFileFormat) -> Int {
        let normalized = text.replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        switch format {
        case .vtt:
            return WebVTTParser.parse(normalized).count
        case .srt:
            // WebVTT's timestamp uses a period; SubRip uses a comma. Cue
            // documents with neither pass get the explicit SubRip count.
            let vttCues = WebVTTParser.parse(normalized).count
            return vttCues > 0 ? vttCues : srtCueCount(in: normalized)
        case .ass, .ssa:
            return normalized.split(separator: "\n").filter { line in
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                guard trimmed.lowercased().hasPrefix("dialogue:") else { return false }
                // A displayed Dialogue line has at least one field after the
                // nine comma-separated event fields and non-empty text.
                let fields = trimmed.split(separator: ",", maxSplits: 9, omittingEmptySubsequences: false)
                guard fields.count >= 10 else { return false }
                let textField = fields[9].trimmingCharacters(in: .whitespaces)
                return !textField.isEmpty
            }.count
        case .sub:
            return normalized.split(separator: "\n").filter { line in
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                if trimmed.hasPrefix("{"), trimmed.contains("}{") {
                    // MicroDVD: {start}{end}text — needs the cue text too.
                    let afterEnd = trimmed.split(separator: "}", maxSplits: 2, omittingEmptySubsequences: false)
                    return afterEnd.count >= 3 && !afterEnd[2].trimmingCharacters(in: .whitespaces).isEmpty
                }
                // SubViewer: "hh:mm:ss.cc,hh:mm:ss.cc" followed by a comma.
                let parts = trimmed.split(separator: ",", maxSplits: 2, omittingEmptySubsequences: false)
                return parts.count >= 3
                    && parts[0].contains(":")
                    && parts[1].contains(":")
                    && !parts[2].trimmingCharacters(in: .whitespaces).isEmpty
            }.count
        }
    }

    /// SRT timing lines use a comma for milliseconds (`00:00:01,000`), which
    /// WebVTT's parser does not read; count blocks with a timing line and text.
    private static func srtCueCount(in text: String) -> Int {
        let blocks = text.components(separatedBy: "\n\n")
        return blocks.filter { block in
            let lines = block.split(separator: "\n", omittingEmptySubsequences: false)
                .map { $0.trimmingCharacters(in: .whitespaces) }
            guard let timingIndex = lines.firstIndex(where: { $0.contains("-->") }) else { return false }
            let timing = lines[timingIndex]
            let fields = timing.components(separatedBy: "-->")
            guard fields.count == 2,
                  let start = parseSRTTimestamp(fields[0].trimmingCharacters(in: .whitespaces)),
                  let endField = fields[1].trimmingCharacters(in: .whitespaces)
                    .split(separator: " ").first.map(String.init),
                  let end = parseSRTTimestamp(endField),
                  end >= start else { return false }
            return lines[(timingIndex + 1)...].contains { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        }.count
    }

    private static func parseSRTTimestamp(_ value: String) -> Double? {
        let fields = value.split(separator: ":", omittingEmptySubsequences: false).map(String.init)
        guard fields.count == 3,
              let hours = Double(fields[0]),
              let minutes = Double(fields[1]) else { return nil }
        let seconds = fields[2].replacingOccurrences(of: ",", with: ".")
        guard let secs = Double(seconds) else { return nil }
        return hours * 3600 + minutes * 60 + secs
    }
}
