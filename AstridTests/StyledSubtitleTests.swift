import CoreGraphics
import Foundation
import Testing
@testable import Astrid

struct StyledSubtitleTests {
    @Test
    func styledScriptRendersThenClears() async throws {
        let script = #"""
        [Script Info]
        ScriptType: v4.00+
        PlayResX: 640
        PlayResY: 360
        [V4+ Styles]
        Format: Name, Fontname, Fontsize, PrimaryColour, SecondaryColour, OutlineColour, BackColour, Bold, Italic, Underline, StrikeOut, ScaleX, ScaleY, Spacing, Angle, BorderStyle, Outline, Shadow, Alignment, MarginL, MarginR, MarginV, Encoding
        Style: Default,Helvetica,30,&H00FFFFFF,&H00FFFFFF,&H00000000,&H00000000,0,0,0,0,100,100,0,0,1,2,0,2,10,10,10,1
        [Events]
        Format: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text
        Dialogue: 0,0:00:01.00,0:00:03.00,Default,,0,0,0,,{\an8\pos(300,30)}Top
        Dialogue: 1,0:00:01.00,0:00:03.00,Default,,0,0,0,,Bottom
        """#
        let renderer = try #require(StyledSubtitleRenderer(script: Data(script.utf8), fonts: nil, aspect: 16.0 / 9))
        guard case .display(let frame?) = await renderer.render(seconds: 2) else {
            Issue.record("Expected styled subtitles")
            return
        }
        #expect(frame.layers.contains { $0.frame.midY < frame.size.height / 2 })
        #expect(frame.layers.contains { $0.frame.midY > frame.size.height / 2 })
        guard case .display(nil) = await renderer.render(seconds: 4) else {
            Issue.record("Expected subtitle clear")
            return
        }
    }

    @Test
    func overlappingUnicodeCuesSurviveShorterCues() throws {
        let text = "1\n00:00:00,000 --> 00:00:06,000\n日本語\n\n2\n00:00:02,000 --> 00:00:03,000\nHej"
        let data = try #require(text.data(using: .utf16))
        let timeline = SubtitleTimeline(cues: SubtitleDocument.cues(in: SubtitleDocument.decode(data)))
        #expect(timeline.cue(at: 2.5)?.lines == ["日本語", "Hej"])
        #expect(timeline.cue(at: 5)?.lines == ["日本語"])
    }
}
