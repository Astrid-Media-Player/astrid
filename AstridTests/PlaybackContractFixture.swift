//
//  PlaybackContractFixture.swift
//  AstridTests
//

import Foundation

/// Silo Server's own playback protocol v3 golden fixtures and Schemas.
///
/// Vendored unmodified from the upstream repository; see `Fixtures/Playback/
/// PROVENANCE.txt` for the revision. These are part of the normative contract, so a
/// test that disagrees with one is testing Astrid wrongly.
enum PlaybackContractFixture: String, CaseIterable {
    // Decisions
    case decision = "decision_response"
    case directDecision = "direct-decision_response"
    case nativeDecision = "native-decision_response"
    case hlsRenditionDecision = "hls-subtitle-rendition-decision_response"
    case hlsRenditionsAllDecision = "hls-subtitle-renditions-all-decision_response"
    case learnedLimitDecision = "learned-limit-decision_response"
    // Requests
    case startRequest = "start_request"
    case directStartRequest = "direct-start_request"
    case bufferingStartRequest = "buffering-start_request"
    case replanRequest = "replan_request"
    case bufferingReplanRequest = "buffering-replan_request"
    // Other bodies
    case routeEvent = "route_event"
    case planSummaryEvent = "plan-summary-route_event"
    case capabilities = "capability_response"
    case subtitleInventory = "subtitle_inventory"
    case attemptKeys = "attempt_keys"

    /// Every decision body, for tests that hold across all route shapes.
    static let decisions: [Self] = [
        .decision, .directDecision, .nativeDecision,
        .hlsRenditionDecision, .hlsRenditionsAllDecision, .learnedLimitDecision
    ]

    func data() throws -> Data {
        try FixtureFile.data(rawValue, folder: "Playback")
    }

    static func schema(_ name: String) throws -> Data {
        try FixtureFile.data(name, folder: "PlaybackSchemas", fileExtension: "schema")
    }
}

/// Locating a fixture in the test bundle. A missing fixture is a broken test
/// bundle, not a network condition.
enum FixtureFile {
    static func data(
        _ name: String,
        folder: String,
        fileExtension: String = "json"
    ) throws -> Data {
        let bundle = Bundle(for: PlaybackFixtureBundleMarker.self)
        // The test target copies its synchronized folder flat, so fixtures sit
        // at the bundle root without their source folders.
        guard let url = bundle.url(forResource: name, withExtension: fileExtension) else {
            throw FixtureError.missing("\(folder)/\(name).\(fileExtension)")
        }
        return try Data(contentsOf: url)
    }

    enum FixtureError: Error {
        case missing(String)
    }
}

/// A type in this file only, so `Bundle(for:)` resolves to the test bundle.
private final class PlaybackFixtureBundleMarker {}
