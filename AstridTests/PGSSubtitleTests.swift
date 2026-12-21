import CoreGraphics
import Foundation
import Testing
@testable import Astrid

/// A tiny SUP with a split object, a cropped redisplay and a clear.
/// The first screen is a four-pixel white run on a 1280 x 720 plane.
nonisolated enum SUPSample {
    static func segment(_ type: UInt8, _ seconds: Int, _ payload: [UInt8]) -> Data {
        var pts = UInt32(seconds * 90_000).bigEndian
        var data = Data([0x50, 0x47])
        withUnsafeBytes(of: &pts) { data.append(contentsOf: $0) }
        data.append(contentsOf: [0, 0, 0, 0, type, 0, UInt8(payload.count)])
        data.append(contentsOf: payload)
        return data
    }

    static func document() -> Data {
        let plane: [UInt8] = [5, 0, 2, 208, 0x10, 0, 0]
        var data = segment(0x16, 600, plane + [128, 0, 0, 1, 0, 1, 0, 0, 0, 20, 2, 88])
        data += segment(0x14, 600, [0, 0, 1, 235, 128, 128, 255])
        data += segment(0x15, 600, [0, 1, 0, 128, 0, 0, 9, 0, 4, 0, 1, 0, 132])
        data += segment(0x15, 600, [0, 1, 0, 64, 1, 0, 0])
        data += segment(0x80, 600, [])
        data += segment(0x16, 602, plane + [0, 0, 0, 1, 0, 1, 0, 128, 0, 40, 2, 88, 0, 1, 0, 0, 0, 2, 0, 1])
        data += segment(0x14, 602, [0, 1, 1, 16, 128, 128, 128])
        data += segment(0x80, 602, [])
        data += segment(0x16, 604, plane + [0, 0, 0, 0])
        data += segment(0x80, 604, [])
        return data
    }
}

struct PGSSubtitleTests {
    @Test
    func decodesFragmentsAndKeepsEarlierPaletteOnBackwardSeek() async throws {
        let timeline = try PGSTimeline(data: SUPSample.document())
        #expect(timeline.index(at: 599.99) == nil)
        #expect(timeline.index(at: 604) == nil)
        let second = try await timeline.render(#require(timeline.index(at: 602)))
        #expect(second.layers.first?.frame == CGRect(x: 40, y: 600, width: 2, height: 1))
        let first = try await timeline.render(#require(timeline.index(at: 600)))
        #expect(first.size == CGSize(width: 1280, height: 720))
        let layer = try #require(first.layers.first)
        #expect(layer.frame == CGRect(x: 20, y: 600, width: 4, height: 1))
        let rgba = try #require(layer.image.dataProvider?.data)
        #expect(rgba as Data == Data(repeating: 255, count: 16))
    }

    @Test
    func rejectsTruncationAndOversizedObjects() {
        #expect(throws: (any Error).self) { try PGSTimeline(data: SUPSample.document().dropLast()) }
        let oversized = SUPSample.segment(0x15, 0, [0, 0, 0, 192, 0, 0, 5, 255, 255, 255, 255, 1])
        #expect(throws: (any Error).self) { try PGSTimeline(data: oversized + SUPSample.document()) }
    }
}
