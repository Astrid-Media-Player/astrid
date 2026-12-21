//
//  VideoResolutionNameTests.swift
//  AstridTests
//

import Foundation
import Testing

@testable import Astrid

struct VideoResolutionNameTests {
    @Test
    func serverResolutionsMapToFriendlyClasses() {
        let expected: [(String, String)] = [
            ("480p", "SD"),
            ("576p", "SD"),
            ("720p", "HD"),
            ("1080p", "FHD"),
            ("1080i", "FHD"),
            ("1440p", "QHD"),
            ("2160p", "UHD"),
            ("4K", "UHD"),
            ("4320p", "8K")
        ]
        for (resolution, name) in expected {
            #expect(VideoResolutionName.displayName(for: resolution) == name)
        }
    }

    @Test
    func emptyAndUnknownResolutionsArePreserved() {
        #expect(VideoResolutionName.displayName(for: "").isEmpty)
        #expect(VideoResolutionName.displayName(for: "  ").isEmpty)
        #expect(VideoResolutionName.displayName(for: " 2.39:1 ") == "2.39:1")
        #expect(VideoResolutionName.displayName(for: "Original") == "Original")
    }

    @Test
    func aPlayableVersionLabelUsesTheFriendlyResolutionName() throws {
        let watch = try WatchState(data: Data("""
        {"versions":[{"file_id":"42","resolution":"1080p","codec_video":"h264","codec_audio":"aac"}]}
        """.utf8))
        #expect(watch.preferredVersion?.label == "FHD · H264 · AAC")
    }
}
