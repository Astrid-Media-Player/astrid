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

    /// A library page answers every title loaded so far, on the main actor. See
    /// the budgets in docs/PERFORMANCE.md.
    func testSendLibraryGridToThePage() throws {
        let card = Data("""
        {"id":"movie:1","kind":"movie","title":"A Film","year":1999,"overview":"\(String(repeating: "Words. ", count: 40))",
         "genres":["Drama","Thriller"],"posterURL":"http://silo.test/poster","headline":"A Film","subtitle":"1999",
         "overlaySummary":{"resolution":"2160p","hdr":"dv"},"isDirectlyPlayable":true,"isSeries":false,
         "isTelevision":false,"isPlayable":true,"isWatched":false,"isInWatchlist":false}
        """.utf8)
        let items = Array(repeating: try JSONDecoder().decode(WebCatalogCard.self, from: card), count: 600)
        let state = WebCatalogGridState(
            loading: .loaded, failure: nil, items: items, total: 600, totalExact: true, hasMore: false, isLoadingMore: false)
        measure {
            let text = try? WebBridgeResponse.success(id: "r1", result: WebJSON.encode(state)).json.javaScriptText
            XCTAssertNotNil(text)
        }
    }
}
