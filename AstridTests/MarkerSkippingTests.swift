//
//  MarkerSkippingTests.swift
//  AstridTests
//

@testable import Astrid
import Foundation
import Testing

struct MarkerSkippingTests {
    private func skipper(
        _ intro: MarkerSkipSettings.IntroMode = .ask, recaps: Bool = false
    ) throws -> MarkerSkipper {
        let watch = try WatchState(data: Data(#"""
        {"content_id":"e","type":"episode","versions":[{"file_id":"1","marker_segments":[
          {"kind":"recap","start_seconds":0,"end_seconds":30},
          {"kind":"intro","start_seconds":40,"end_seconds":100},
          {"kind":"credits","start_seconds":1000,"end_seconds":1100},
          {"kind":"commercial","start_seconds":500,"end_seconds":560}],
          "chapters":[{"index":2,"title":"","start_seconds":300},{"index":1,"title":"Opening","start_seconds":0}]}]}
        """#.utf8))
        let version = try #require(watch.versions.first)
        #expect(version.markers.count == 4)
        #expect(version.chapters.map(\.title) == ["Opening", ""])
        var skipper = MarkerSkipper()
        skipper.markers = version.markers
        skipper.settings = MarkerSkipSettings(intro: intro, skipsRecaps: recaps)
        return skipper
    }

    @Test
    func aCorrectedIntroIsNotSkippedTwice() throws {
        var skipper = try skipper(.always)
        #expect(skipper.move(to: 41, duration: 1200) == 100)
        skipper.markers = [try #require(MarkerSpan(dictionary: ["kind": "intro", "start": 45, "end": 110]))]
        #expect(skipper.move(to: 50, duration: 1200) == nil)
        #expect(skipper.offer?.undoes == false)
    }

    @Test
    func anIntroIsOfferedWhileItPlays() throws {
        var skipper = try skipper()
        #expect(skipper.move(to: 41, duration: 1200) == nil)
        #expect(skipper.offer?.kind == .intro)
        let opened = skipper.offer
        #expect(skipper.move(to: 60, duration: 1200) == nil)
        #expect(skipper.offer == opened)
        #expect(opened?.isProminent(at: 45) == true)
        #expect(opened?.isProminent(at: 60) == false)
        #expect(skipper.take() == 100)
        #expect(skipper.move(to: 100, duration: 1200) == nil)
        #expect(skipper.offer == nil)
    }

    @Test
    func anAutomaticSkipHappensOnceAndCanBeUndone() throws {
        var skipper = try skipper(.always)
        #expect(skipper.move(to: 40, duration: 1200) == 100)
        #expect(skipper.move(to: 101, duration: 1200) == nil)
        #expect(skipper.offer?.undoes == true)
        #expect(skipper.take() == 40)
        // Back in the intro by choice: offered, never skipped again.
        #expect(skipper.move(to: 41, duration: 1200) == nil)
        #expect(skipper.offer?.undoes == false)
    }

    @Test
    func theUndoGoesAwayByItself() throws {
        var skipper = try skipper(recaps: true)
        #expect(skipper.move(to: 0, duration: 1200) == 30)
        _ = skipper.move(to: 34, duration: 1200)
        #expect(skipper.offer?.undoes == true)
        _ = skipper.move(to: 36, duration: 1200)
        #expect(skipper.offer == nil)
    }

    @Test
    func whatIsNotOfferedIsLeftAlone() throws {
        var skipper = try skipper(.never)
        for position in [50.0, 510, 99.5] {
            #expect(skipper.move(to: position, duration: 1200) == nil)
            #expect(skipper.offer == nil)
        }
        // Something follows these credits; nothing follows them in the second.
        _ = skipper.move(to: 1010, duration: 1200)
        #expect(skipper.offer?.kind == .credits)
        _ = skipper.move(to: 1010, duration: 1102)
        #expect(skipper.offer == nil)
    }

    @Test
    func theProfileDecides() {
        let settings = EffectiveSettings(items: [
            EffectiveSettingValue(key: "playback.intro_skip_mode", value: .string("always"), source: "profile", scope: nil),
            EffectiveSettingValue(key: "playback.auto_skip_recap", value: .bool(true), source: "profile", scope: nil)
        ])
        #expect(settings.markerSkips == MarkerSkipSettings(intro: .always, skipsRecaps: true))
        #expect(EffectiveSettings(items: []).markerSkips == MarkerSkipSettings())
    }
}
