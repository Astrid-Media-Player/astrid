//
//  PlayingNextPresentationTests.swift
//  AstridTests
//

import AetherEngine
import AVFoundation
import Testing

@testable import Astrid

@MainActor
struct PlayingNextPresentationTests {
    @Test
    func repeatedSoftwarePreparationIdentifiesTheSameBinding() {
        let layer = AVSampleBufferDisplayLayer()
        let original = PictureInPictureBinding(route: .software, layer: layer)
        layer.bounds = CGRect(x: 0, y: 0, width: 900, height: 640)
        #expect(original == PictureInPictureBinding(route: .software, layer: layer))
        #expect(original != PictureInPictureBinding(route: .software, layer: AVSampleBufferDisplayLayer()))
        #expect(original != PictureInPictureBinding(route: .loopback, layer: layer))
    }

    @Test(arguments: [CGSize(width: 900, height: 640), CGSize(width: 1920, height: 1080)])
    func compactPictureKeepsTheVideoSurfaceAtFullSize(size: CGSize) {
        let full = PlayingNextPictureLayout(size: size, compact: false)
        let compact = PlayingNextPictureLayout(size: size, compact: true)
        #expect(full.surfaceSize == size)
        #expect(compact.surfaceSize == full.surfaceSize)
        #expect(full.scale == 1)
        #expect(compact.scale > 0 && compact.scale < 1)
        let halfWidth = size.width * compact.scale / 2
        #expect(compact.center.x - halfWidth > 0)
        #expect(compact.center.x + halfWidth < size.width / 2)
    }
}
