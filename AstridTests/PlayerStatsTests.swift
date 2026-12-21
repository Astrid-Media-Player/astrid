import CoreGraphics
import Foundation
import Testing

@testable import Astrid

@MainActor
struct PlayerStatsTests {
    @Test
    func menuFollowsPointerAndStaysInsidePlayer() {
        let bounds = CGSize(width: 800, height: 500)
        let point = CGPoint(x: 124, y: 50)
        #expect(PlayerStatsMenu.origin(at: point, in: bounds) == point)
        #expect(PlayerStatsMenu.origin(at: .zero, in: bounds) == CGPoint(x: 8, y: 8))
        let edge = PlayerStatsMenu.origin(at: CGPoint(x: 799, y: 499), in: bounds)
        #expect(edge.x + PlayerStatsMenu.size.width == bounds.width - 8)
        #expect(edge.y + PlayerStatsMenu.size.height == bounds.height - 8)
    }

    @Test
    func panelStaysInsideAvailableSpaceAfterDraggingOrResizing() {
        let panel = CGSize(width: 320, height: 240)
        let bounds = CGSize(width: 800, height: 500)
        let point = CGPoint(x: 200, y: 150)
        #expect(PlayerStatsPanel.clamp(point, panel: panel, bounds: bounds) == point)
        #expect(PlayerStatsPanel.clamp(CGPoint(x: -50, y: 600), panel: panel, bounds: bounds)
                == CGPoint(x: 0, y: 260))
        #expect(PlayerStatsPanel.clamp(point, panel: panel, bounds: CGSize(width: 400, height: 200))
                == CGPoint(x: 80, y: 0))
    }

    @Test
    func clipboardUsesCurrentVisibleStatsAndOmitsUnavailableValues() {
        let model = PlayerModel(title: "Private title", subtitle: nil)
        model.positionSeconds = 75
        model.bufferedAheadSeconds = .nan
        let panel = PlayerStatsPanel(model: model, surface: .avPlayer, close: {})
        #expect(panel.stats.first { $0.id == "Playback Position" }?.value == "1:15")
        #expect(!panel.stats.contains { $0.id == "Forward buffer" })
        model.durationSeconds = 3601
        model.bufferedAheadSeconds = 3
        model.isMuted = true
        let text = panel.clipboardText
        #expect(text.contains("1:15 / 1:00:01"))
        #expect(text.contains(L10n.string("Forward buffer")))
        #expect(!text.contains(model.title))
        #expect(panel.stats.first { $0.id == "Volume" }?.value == 0.0.formatted(.percent))
        #expect(text.components(separatedBy: "\n") == panel.stats.map { "\($0.label): \($0.value)" })
    }

    @Test
    func sourceAndDeliveredPictureStayDistinct() {
        let source = MediaSource(mediaFileID: 1, container: "mkv", videoCodec: "hevc",
                                 width: 3840, height: 2160, bitrateKbps: 20000,
                                 dynamicRange: "hdr10", durationSeconds: 600)
        let recipe = EffectiveRecipe(videoCodec: "h264", audioCodec: nil, width: 1280,
                                     height: 720, frameRate: nil, bitrateKbps: 3500,
                                     dynamicRange: nil, audioChannels: nil, audioLayout: nil)
        #expect(PlayerStatsPanel.picture(source) == "HEVC · 3840×2160 · HDR10 · 20000 kbps")
        #expect(PlayerStatsPanel.picture(recipe) == "H264 · 1280×720 · 3500 kbps")
        #expect(PlayerStatsPanel.picture(nil).isEmpty)
    }
}
