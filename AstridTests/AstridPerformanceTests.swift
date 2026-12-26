//
//  AstridPerformanceTests.swift
//  AstridTests
//
//  Created by Lewis Larsen on 13/12/2026.
//

import XCTest

@testable import Astrid

// Performance tests remain on XCTest because Swift Testing does not provide
// performance measurement. See TESTING.md.
final class AstridPerformanceTests: XCTestCase {

    func testDecodeDeviceApproval() throws {
        let data = try SiloContractFixture.deviceApproval.data()
        let decoder = JSONDecoder()
        measure {
            do {
                for _ in 0..<100 {
                    _ = try decoder.decode(DevicePoll.self, from: data)
                }
            } catch {
                XCTFail("Could not decode the device approval fixture: \(error)")
            }
        }
    }
}
