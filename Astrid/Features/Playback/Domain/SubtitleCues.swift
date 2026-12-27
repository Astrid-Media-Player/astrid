//
//  SubtitleCues.swift
//  Astrid
//

import Foundation

/// Silo can supply an original ASS/SSA inventory sidecar even when a
/// subsequent decision converts the same track to WebVTT. Inspect the bytes
/// so converted cues always use the normal VTT/SubRip path.
nonisolated enum SubtitleDocument {
    /// Prefer Silo's UTF-8 conversion. Older original sidecars may carry
    /// a Unicode BOM or a legacy encoding.
    static func decode(_ data: Data) -> String {
        if data.starts(with: [0xff, 0xfe]) || data.starts(with: [0xfe, 0xff]) {
            return String(data: data, encoding: .utf16) ?? ""
        }
        if let text = String(data: data, encoding: .utf8) {
            return text.hasPrefix("\u{feff}") ? String(text.dropFirst()) : text
        }
        var detected: NSString?
        _ = NSString.stringEncoding(for: data, encodingOptions: nil, convertedString: &detected,
                                    usedLossyConversion: nil)
        return detected as String? ?? String(data: data, encoding: .windowsCP1252) ?? ""
    }

    static func cues(in text: String) -> [SubtitleCue] {
        guard text.range(of: "[Events]", options: .caseInsensitive) != nil,
              !text.hasPrefix("WEBVTT") else { return WebVTTParser.parse(text) }
        var events = false
        var cues: [SubtitleCue] = []
        // Standard ASS and SSA events both put Start and End after the
        // layer/marked field, and Text last. Only Text may contain commas.
        for raw in text.split(whereSeparator: \.isNewline) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("[") {
                events = line.lowercased() == "[events]"
                continue
            }
            guard events, line.prefix(9).lowercased() == "dialogue:" else { continue }
            let fields = line.dropFirst(9).split(separator: ",", maxSplits: 9, omittingEmptySubsequences: false)
            guard fields.count == 10,
                  let start = WebVTTParser.parseTimestamp(fields[1].trimmingCharacters(in: .whitespaces)),
                  let end = WebVTTParser.parseTimestamp(fields[2].trimmingCharacters(in: .whitespaces)),
                  start.isFinite, end.isFinite, start >= 0, end > start else { continue }
            guard let speech = spokenText(in: fields[9]) else { continue }
            let lines = speech
                .replacingOccurrences(of: #"\h"#, with: " ")
                .replacingOccurrences(of: #"\n"#, with: " ")
                .components(separatedBy: #"\N"#)
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
            guard !lines.isEmpty else { continue }
            cues.append(SubtitleCue(start: start, end: end, lines: lines, anchor: .bottom))
        }
        return cues.sorted { $0.start < $1.start }
    }
}

nonisolated extension SubtitleDocument {
    /// An event's text without its `{...}` override blocks, or nil for a vector
    /// drawing (`\p1`), which holds drawing commands instead of speech.
    ///
    /// One pass on purpose: subtitle files come from strangers, and a pattern
    /// that restarts at every `{` takes minutes over a line made of them.
    private static func spokenText(in body: Substring) -> String? {
        var speech = ""
        var rest = body
        while let open = rest.unicodeScalars.firstIndex(of: "{") {
            let close = rest.unicodeScalars[open...].firstIndex(of: "}")
            let block = rest[open..<(close ?? rest.endIndex)]
            guard block.range(of: #"\\p[1-9]"#, options: .regularExpression) == nil else { return nil }
            speech += rest[..<open]
            guard let close else { return speech + block }
            rest = rest[rest.unicodeScalars.index(after: close)...]
        }
        return speech + rest
    }
}

/// One timed subtitle cue, with its text already reduced to what can be drawn.
nonisolated struct SubtitleCue: Equatable, Sendable {
    let start: Double
    let end: Double
    /// Cue text with inline tags stripped; one entry per line.
    let lines: [String]
    /// Cue-level placement hints (`line`, `position`, `align`, `size`), which
    /// the overlay honours when present.
    let anchor: SubtitleCueAnchor
}

nonisolated enum SubtitleCueAnchor: String, Equatable, Sendable {
    case top
    case middle
    case bottom

    init(settingLine: String?) {
        if let value = settingLine?.split(separator: ",").first, value.hasSuffix("%"),
           let percent = Double(value.dropLast()), (0...100).contains(percent) {
            self = percent < 33 ? .top : percent < 67 ? .middle : .bottom
            return
        }
        switch settingLine?.lowercased() {
        case "0%", "0": self = .top
        case let value? where value.hasPrefix("0.") || value == "10%" || value == "20%": self = .top
        case "middle": self = .middle
        default: self = .bottom
        }
    }
}

/// Parses the WebVTT documents the server delivers for sidecar and converted
/// subtitle tracks (protocol §8). Only what the overlay draws is kept: the
/// cues, their timing and their line placement.
///
/// The parser is tolerant by design: a malformed cue is skipped rather than
/// failing the whole track, because losing one cue is far better than showing
/// none.
nonisolated enum WebVTTParser {
    static func parse(_ text: String) -> [SubtitleCue] {
        let normalized = text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let blocks = normalized.components(separatedBy: "\n\n")
        return blocks.compactMap(parseBlock).sorted { $0.start < $1.start }
    }

    private static func parseBlock(_ block: String) -> SubtitleCue? {
        let lines = block.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        guard let timingIndex = lines.firstIndex(where: { $0.contains("-->") }) else { return nil }
        let timing = lines[timingIndex]
        let parts = timing.components(separatedBy: "-->")
        guard parts.count == 2 else { return nil }
        let start = parseTimestamp(parts[0].trimmingCharacters(in: .whitespaces))
        let endField = parts[1].trimmingCharacters(in: .whitespaces).split(separator: " ").map(String.init)
        guard let start, let first = endField.first, let end = parseTimestamp(first), end >= start else {
            return nil
        }
        let settings = endField.dropFirst().joined(separator: " ")
        let settingLine = settings
            .split(separator: " ")
            .first { $0.lowercased().hasPrefix("line:") }
            .map { String($0.dropFirst("line:".count)) }
        let body = lines[(timingIndex + 1)...]
        let textLines = body.map { clean($0) }.filter { !$0.isEmpty }
        guard !textLines.isEmpty else { return nil }
        return SubtitleCue(
            start: start, end: end, lines: textLines,
            anchor: SubtitleCueAnchor(settingLine: settingLine))
    }

    /// `[hh:]mm:ss.mmm`, or `mm:ss.mmm`, with either a period (WebVTT) or a
    /// comma (SubRip) as the millisecond separator.
    ///
    /// The server publishes external and downloaded SRT as the original
    /// SubRip bytes when the client negotiates `subrip_sidecar_v1`
    /// (`original=1`), and that is what the overlay draws — so the parser has
    /// to read SubRip's comma timing as well as WebVTT's period.
    static func parseTimestamp(_ value: String) -> Double? {
        let fields = value.split(separator: ":", omittingEmptySubsequences: false).map(String.init)
        func parseSeconds(_ field: String) -> Double? {
            Double(field.replacingOccurrences(of: ",", with: "."))
        }
        switch fields.count {
        case 2:
            guard let minutes = Double(fields[0]), let seconds = parseSeconds(fields[1]) else { return nil }
            return minutes * 60 + seconds
        case 3:
            guard let hours = Double(fields[0]),
                  let minutes = Double(fields[1]),
                  let seconds = parseSeconds(fields[2]) else { return nil }
            return hours * 3600 + minutes * 60 + seconds
        default:
            return nil
        }
    }

    /// Strips inline timestamp tags and the common WebVTT tags
    /// (`<i>`, `<v Speaker>`, `<c.class>`, `<b>`, `<u>`, `<ruby>`) while keeping
    /// the words they mark up. Unknown entities are kept literal.
    static func clean(_ line: String) -> String {
        var result = ""
        var insideTag = false
        for character in line {
            if character == "<" {
                insideTag = true
                continue
            }
            if character == ">" {
                insideTag = false
                continue
            }
            if !insideTag { result.append(character) }
        }
        return result
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&nbsp;", with: " ")
            .replacingOccurrences(of: "&lrm;", with: "")
            .replacingOccurrences(of: "&rlm;", with: "")
            .trimmingCharacters(in: .whitespaces)
    }
}

/// The cues of the subtitle track currently drawn, and the lookup from a
/// source-time position to the text on screen. Kept as a pure value so it can
/// be tested without a player.
nonisolated struct SubtitleTimeline: Equatable, Sendable {
    let cues: [SubtitleCue]
    private let latestEnd: [Double]

    init(cues: [SubtitleCue] = []) {
        self.cues = cues.sorted { $0.start < $1.start }
        var end = -Double.infinity
        latestEnd = self.cues.map { end = max(end, $0.end); return end }
    }

    var isEmpty: Bool { cues.isEmpty }

    /// The cue on screen at a source position, if any. Two overlapping cues
    /// are shown together.
    func cue(at sourceSeconds: Double) -> SubtitleCue? {
        let active = activeCues(at: sourceSeconds)
        guard let first = active.first else { return nil }
        if active.count == 1 { return first }
        return SubtitleCue(start: first.start, end: active.map(\.end).max() ?? first.end,
                           lines: active.flatMap(\.lines), anchor: first.anchor)
    }

    func activeCues(at sourceSeconds: Double) -> [SubtitleCue] {
        guard !cues.isEmpty else { return [] }
        // Cues are sorted by start; find the last that has started.
        var low = 0
        var high = cues.count - 1
        var candidate = -1
        while low <= high {
            let mid = (low + high) / 2
            if cues[mid].start <= sourceSeconds {
                candidate = mid
                low = mid + 1
            } else {
                high = mid - 1
            }
        }
        guard candidate >= 0 else { return [] }
        var index = candidate
        var active: [SubtitleCue] = []
        while index >= 0 && latestEnd[index] >= sourceSeconds {
            let cue = cues[index]
            if sourceSeconds <= cue.end { active.append(cue) }
            index -= 1
        }
        return active.reversed()
    }
}

/// Bounds the cue text the overlay draws. A subtitle file (or a converted
/// document) can carry a cue whose raw text is enormous — a whole paragraph,
/// a URL, a sign-transcription block — and drawing it unbounded would cover
/// the picture. The overlay shows a bounded excerpt with an ellipsis instead.
///
/// Pure so the limits can be tested without a view.
nonisolated enum SubtitleCueDisplay {
    /// The full player: up to three lines of a comfortable subtitle length.
    static let full = Limits(maxLines: 3, maxCharactersPerLine: 90, maxTotalCharacters: 220)
    /// The mini card: two shorter lines that fit the smaller cue.
    static let compact = Limits(maxLines: 2, maxCharactersPerLine: 52, maxTotalCharacters: 96)

    struct Limits: Equatable, Sendable {
        let maxLines: Int
        let maxCharactersPerLine: Int
        let maxTotalCharacters: Int
    }

    /// The excerpt of `text` to draw: blank lines dropped, each line bounded,
    /// at most `limits.maxLines` lines and `limits.maxTotalCharacters`
    /// characters, with "…" marking where anything was cut.
    static func text(_ text: String, limits: Limits = full) -> String {
        let normalized = text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let rawLines = normalized.split(separator: "\n", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        guard !rawLines.isEmpty else { return "" }

        var cut = rawLines.count > limits.maxLines
        var lines = Array(rawLines.prefix(limits.maxLines))
        for index in lines.indices {
            let line = lines[index]
            if line.count > limits.maxCharactersPerLine {
                let isLastKept = index == lines.count - 1
                lines[index] = truncate(line, to: limits.maxCharactersPerLine)
                if isLastKept { cut = true }
            }
        }
        var result = lines.joined(separator: "\n")
        if result.count > limits.maxTotalCharacters {
            result = truncate(result.replacingOccurrences(of: "\n", with: " "), to: limits.maxTotalCharacters)
            cut = false // the ellipsis is already on the result
        }
        if cut {
            // Mark the cut at the end of the last kept line.
            if result.hasSuffix("…") { return result }
            result += "…"
        }
        return result
    }

    /// Cuts `text` to at most `limit` characters plus "…", preferring a word
    /// boundary when one is near the end of the kept part.
    static func truncate(_ text: String, to limit: Int) -> String {
        guard text.count > limit, limit > 0 else { return text }
        let prefix = String(text.prefix(limit))
        // Prefer the last whitespace in the keep window when it isn't too far
        // back: avoids ending on half a word, without losing much text.
        if let space = prefix.lastIndex(where: { $0.isWhitespace }) {
            let kept = prefix[..<space].trimmingCharacters(in: .whitespaces)
            let minimumKept = max(1, limit * 3 / 4)
            if kept.count >= minimumKept {
                return kept + "…"
            }
        }
        return prefix.trimmingCharacters(in: .whitespaces) + "…"
    }
}
