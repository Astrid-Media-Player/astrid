//
//  DecodeCapabilityLimitsTests.swift
//  AstridTests
//
//  Every advertised decoder envelope fits the codec limits the entry states.
//

import Foundation
import Testing

@testable import Astrid

struct DecodeCapabilityLimitsTests {
    /// Every H.264 bound fits the level the entry advertises. Silo's planner
    /// fits H.264 encodes to the client's decoder limits and level table, so an
    /// envelope wider, faster or denser than its level would over-promise the
    /// decoder.
    @Test
    func h264EnvelopesFitTheirAdvertisedLevels() throws {
        let decoder = DecodeCapabilities.measure()
        let hardware = try #require(decoder.videoDecodeEntries.first {
            $0.codec == "h264" && $0.hardware
        })
        #expect(hardware.levels == [52])
        #expect(hardware.maxWidth == 3840 && hardware.maxHeight == 2160)
        #expect(hardware.maxFrameRate == 60)
        #expect(hardware.bitDepths == [8])
        #expect(hardware.maxBitrateKbps == 120_000)
        let hardwareMacroblocks = ((hardware.maxWidth + 15) / 16) * ((hardware.maxHeight + 15) / 16)
        #expect(hardwareMacroblocks <= 36_864)
        #expect(Double(hardwareMacroblocks) * hardware.maxFrameRate <= 2_073_600)
        #expect((hardware.maxBitrateKbps ?? 0) <= 150_000)
        #expect(hardware.encoded()["levels"] as? [Int] == [52])

        let software = try #require(decoder.videoDecodeEntries.first {
            $0.codec == "h264" && !$0.hardware
        })
        #expect(software.levels == [40])
        #expect(software.profiles == ["high 10"])
        let softwareMacroblocks = ((software.maxWidth + 15) / 16) * ((software.maxHeight + 15) / 16)
        #expect(softwareMacroblocks <= 8_192)
        #expect(Double(softwareMacroblocks) * software.maxFrameRate <= 245_760)
        #expect((software.maxBitrateKbps ?? 0) <= 15_625)
    }
}
