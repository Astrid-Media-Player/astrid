//
//  DownloadPolicyCeilingTests.swift
//  AstridTests
//
//  The capability is per profile, not per title. When the profile's playback
//  quality ceiling and a single item's readable versions are known, an
//  original that every readable version exceeds is withheld; the server still
//  authorizes the create request.
//

import Foundation
import Testing

@testable import Astrid

private func detail(_ json: String) throws -> TitleDetail {
    try JSONDecoder().decode(TitleDetail.self, from: Data(json.utf8))
}

@Suite("Download quality ceiling")
struct DownloadQualityCeilingTests {
    @Test
    func originalIsWithheldWhenEveryReadableVersionIsAboveTheCeiling() throws {
        let movie = try detail(#"""
        {"content_id":"movie:heat","type":"movie","title":"Heat",
         "versions":[{"file_id":"1","resolution":"2160p"}]}
        """#)
        #expect(movie.hasMediaFile == true)
        #expect(movie.minReadableVersionHeight == 2160)
        #expect(movie.maxReadableVersionHeight == 2160)
        let subject = DownloadSubject(
            target: .movie(contentID: movie.id), hasMediaFile: movie.hasMediaFile,
            minReadableVersionHeight: movie.minReadableVersionHeight,
            maxReadableVersionHeight: movie.maxReadableVersionHeight)
        let originalOnly = DownloadPolicy(
            capability: managerCapability { $0.qualityPresets = ["original"] },
            maxOriginalHeight: 1080)
        let refused = originalOnly.eligibility(for: subject)
        #expect(refused.refusal == .qualityUnavailable)
        #expect(refused.qualities.isEmpty)
        #expect(refused.qualityOffers.map(\.unavailableReason) == [.playbackCeiling])

        let withPreset = DownloadPolicy(
            capability: managerCapability(), maxOriginalHeight: 1080)
        let eligibility = withPreset.eligibility(for: subject)
        #expect(eligibility.isEligible)
        #expect(eligibility.qualities.map(\.preset) == ["10mbps"])
    }

    @Test
    func presetsAboveTheSourceOrCeilingAreDisabledWithReasons() throws {
        let source = try detail(#"""
        {"content_id":"movie:heat","type":"movie","title":"Heat",
         "versions":[{"file_id":"1","resolution":"720p"}]}
        """#)
        let subject = DownloadSubject(
            target: .movie(contentID: source.id),
            hasMediaFile: source.hasMediaFile,
            minReadableVersionHeight: source.minReadableVersionHeight,
            maxReadableVersionHeight: source.maxReadableVersionHeight)
        let capability = managerCapability {
            $0.qualityPresets = ["original", "20mbps", "10mbps", "5mbps", "2mbps", "1mbps"]
            $0.qualityOptions = [
                DownloadQualityOption(preset: "original"),
                DownloadQualityOption(preset: "20mbps", bitrateKbps: 20000, maxHeight: 2160),
                DownloadQualityOption(preset: "10mbps", bitrateKbps: 10000, maxHeight: 1080),
                DownloadQualityOption(preset: "5mbps", bitrateKbps: 5000, maxHeight: 1080),
                DownloadQualityOption(preset: "2mbps", bitrateKbps: 2000, maxHeight: 720),
                DownloadQualityOption(preset: "1mbps", bitrateKbps: 1000, maxHeight: 480)
            ]
        }
        let sourceCapped = DownloadPolicy(capability: capability)
        let sourceOffer = sourceCapped.eligibility(for: subject)
        #expect(sourceOffer.isEligible)
        #expect(sourceOffer.qualities.map(\.preset) == ["original", "2mbps", "1mbps"])
        #expect(sourceOffer.qualityOffers.map(\.unavailableReason) == [
            nil, .sourceResolution, .sourceResolution, .sourceResolution, nil, nil
        ])
        #expect(sourceOffer.maxSourceHeight == 720)
        #expect(sourceOffer.refusal == nil)

        let ceilingCapped = DownloadPolicy(capability: capability, maxOriginalHeight: 720)
        #expect(ceilingCapped.profileQualities.map(\.preset) == ["original", "2mbps", "1mbps"])
        let ceilingOffer = ceilingCapped.eligibility(for: subject)
        #expect(ceilingOffer.qualityOffers.map(\.unavailableReason) == [
            nil, .playbackCeiling, .playbackCeiling, .playbackCeiling, nil, nil
        ])
        #expect(ceilingOffer.playbackCeiling == 720)
        #expect(ceilingOffer.qualities.map(\.preset) == ["original", "2mbps", "1mbps"])
    }

    @Test
    func batchPresetsWithoutBulkQualityStayVisibleButDisabled() {
        let policy = DownloadPolicy(capability: managerCapability {
            $0.bulkQuality = false
        })
        let offer = policy.eligibility(for: DownloadSubject(
            target: .season(seriesID: "series:1", seasonNumber: 1), hasMediaFile: nil))
        #expect(offer.isEligible)
        #expect(offer.qualities.map(\.preset) == ["original"])
        #expect(offer.qualityOffers.map(\.unavailableReason) == [nil, .batchQuality])
    }

    @Test
    func originalRemainsWhenAVersionFitsOrTheCeilingIsUnknown() throws {
        let versions = try detail(#"""
        {"content_id":"movie:heat","type":"movie","title":"Heat",
         "versions":[{"file_id":"1","resolution":"2160p"},{"file_id":"2","resolution":"1080p"}]}
        """#)
        #expect(versions.minReadableVersionHeight == 1080)
        #expect(versions.maxReadableVersionHeight == 2160)
        let subject = DownloadSubject(
            target: .movie(contentID: versions.id), hasMediaFile: true,
            minReadableVersionHeight: versions.minReadableVersionHeight,
            maxReadableVersionHeight: versions.maxReadableVersionHeight)
        let policy = DownloadPolicy(
            capability: managerCapability { $0.qualityPresets = ["original"] },
            maxOriginalHeight: 1080)
        #expect(policy.eligibility(for: subject).qualities.map(\.preset) == ["original"])

        let unknown = DownloadSubject(target: .movie(contentID: "movie:other"), hasMediaFile: true)
        #expect(policy.eligibility(for: unknown).qualities.map(\.preset) == ["original"])
        let noCeiling = DownloadPolicy(
            capability: managerCapability { $0.qualityPresets = ["original"] })
        #expect(noCeiling.eligibility(for: subject).qualities.map(\.preset) == ["original"])
    }

    @Test
    func batchPresetsRespectTheAggregatedSourceCapability() {
        let capability = managerCapability {
            $0.qualityPresets = ["original", "20mbps", "10mbps", "5mbps", "2mbps", "1mbps"]
            $0.qualityOptions = [
                DownloadQualityOption(preset: "original"),
                DownloadQualityOption(preset: "20mbps", bitrateKbps: 20000, maxHeight: 2160),
                DownloadQualityOption(preset: "10mbps", bitrateKbps: 10000, maxHeight: 1080),
                DownloadQualityOption(preset: "5mbps", bitrateKbps: 5000, maxHeight: 1080),
                DownloadQualityOption(preset: "2mbps", bitrateKbps: 2000, maxHeight: 720),
                DownloadQualityOption(preset: "1mbps", bitrateKbps: 1000, maxHeight: 480)
            ]
        }
        let policy = DownloadPolicy(capability: capability)
        // Mixed 4K and 1080p episodes: 4K is not possible for every episode,
        // so the batch offers only presets every episode can reach.
        let mixed = DownloadSubject(
            target: .season(seriesID: "series:1", seasonNumber: 1),
            hasMediaFile: true, minReadableVersionHeight: 2160, maxReadableVersionHeight: 1080)
        let mixedOffer = policy.eligibility(for: mixed)
        #expect(mixedOffer.qualities.map(\.preset) == ["original", "10mbps", "5mbps", "2mbps", "1mbps"])
        #expect(mixedOffer.qualityOffers[1].unavailableReason == .sourceResolution)
        #expect(mixedOffer.maxSourceHeight == 1080)

        // All episodes 4K can offer 4K; all episodes 1080p cannot.
        let all4K = DownloadSubject(
            target: .season(seriesID: "series:1", seasonNumber: 1),
            hasMediaFile: true, minReadableVersionHeight: 2160, maxReadableVersionHeight: 2160)
        #expect(policy.eligibility(for: all4K).qualities.map(\.preset) == ["original", "20mbps", "10mbps", "5mbps", "2mbps", "1mbps"])
        let all1080 = DownloadSubject(
            target: .season(seriesID: "series:1", seasonNumber: 1),
            hasMediaFile: true, minReadableVersionHeight: 1080, maxReadableVersionHeight: 1080)
        #expect(policy.eligibility(for: all1080).qualities.map(\.preset) == ["original", "10mbps", "5mbps", "2mbps", "1mbps"])

        let ceilingPolicy = DownloadPolicy(
            capability: managerCapability { $0.qualityPresets = ["original"] },
            maxOriginalHeight: 1080)
        let highCeilingSeason = DownloadSubject(
            target: .season(seriesID: "series:1", seasonNumber: 1),
            hasMediaFile: nil, minReadableVersionHeight: 2160)
        #expect(ceilingPolicy.eligibility(for: highCeilingSeason).refusal == .qualityUnavailable)
        let movie = DownloadSubject(
            target: .movie(contentID: "movie:1"), hasMediaFile: true, minReadableVersionHeight: 2160)
        #expect(ceilingPolicy.eligibility(for: movie).refusal == .qualityUnavailable)
    }

    @Test
    func episodeListingPreservesReadableFileResolutionsForBatchAggregation() throws {
        let episode = try JSONDecoder().decode(EpisodeSummary.self, from: Data(#"""
        {"content_id":"episode:1","season_number":1,"episode_number":1,"title":"Pilot",
         "runtime":42,"files":[
           {"file_id":"1","resolution":"2160p"},
           {"file_id":"2","resolution":"1080p","unreadable":true}
         ]}
        """#.utf8))
        #expect(episode.hasReadableFile)
        #expect(episode.readableFileHeights == [2160])
    }

    @Test
    func unreadableVersionsStayUnknownRatherThanClosed() throws {
        let malformed = try detail(#"""
        {"content_id":"movie:heat","type":"movie","title":"Heat",
         "versions":[{"file_id":"1","resolution":"unknown"}]}
        """#)
        #expect(malformed.hasMediaFile == true)
        #expect(malformed.minReadableVersionHeight == nil)
        let empty = try detail(#"""
        {"content_id":"movie:heat","type":"movie","title":"Heat","versions":[]}
        """#)
        #expect(empty.hasMediaFile == false)
        #expect(empty.minReadableVersionHeight == nil)
    }
}

@Suite("Profile quality ceiling")
struct ProfileQualityCeilingTests {
    @Test
    func profileDecodesItsQualityCeilingAndReplacingKeepsIt() throws {
        let profile = try JSONDecoder().decode(AccountProfile.self, from: Data(#"""
        {"id":"p1","name":"Laura","avatar_url":null,"has_pin":false,
         "is_child":false,"is_primary":true,"max_playback_quality":"1080p"}
        """#.utf8))
        #expect(profile.maxPlaybackQuality == "1080p")
        let updated = profile.replacing(name: "Laura B", profilePhotoURL: nil, hasPIN: false, isChild: false)
        #expect(updated.maxPlaybackQuality == "1080p")

        let none = try JSONDecoder().decode(AccountProfile.self, from: Data(#"""
        {"id":"p1","name":"Laura","max_playback_quality":""}
        """#.utf8))
        #expect(none.maxPlaybackQuality == nil)
        let absent = try JSONDecoder().decode(AccountProfile.self, from: Data(#"{"id":"p1","name":"Laura"}"#.utf8))
        #expect(absent.maxPlaybackQuality == nil)
    }
}

private final class CountingCapabilityReader: DownloadCapabilityReading, @unchecked Sendable {
    private var answers: [DownloadCapability]
    private(set) var reads = 0

    init(_ answers: [DownloadCapability]) { self.answers = answers }

    func downloadCapability(_ scope: ProfileScope) async throws -> DownloadCapability {
        reads += 1
        return answers.count > 1 ? answers.removeFirst() : answers[0]
    }
}

@Suite("Capability policy refresh")
@MainActor
struct DownloadCapabilityPolicyRefreshTests {
    private let base = URL(string: "http://10.0.0.2:8090")!

    @Test
    func ceilingReachesTheModelsPolicy() async throws {
        let reader = CountingCapabilityReader([managerCapability { $0.qualityPresets = ["original"] }])
        let model = DownloadCapabilityModel(
            reader: reader,
            scope: {
                ProfileScope(
                    baseURL: URL(string: "http://10.0.0.2:8090")!,
                    accessToken: "token", profileID: "p1", profileToken: nil)
            },
            originalResolutionCeiling: { 1080 })
        _ = await model.refresh()
        let policy = try #require(await model.currentPolicy())
        let subject = DownloadSubject(
            target: .movie(contentID: "movie:heat"), hasMediaFile: true,
            minReadableVersionHeight: 2160)
        #expect(policy.eligibility(for: subject).refusal == .qualityUnavailable)
    }

    @Test
    func recentPolicyIsReusedAndAStaleOneRefreshes() async throws {
        let reader = CountingCapabilityReader([
            managerCapability(),
            managerCapability { $0.enabled = false; $0.state = "disabled" }
        ])
        let model = DownloadCapabilityModel(
            reader: reader,
            scope: {
                ProfileScope(
                    baseURL: URL(string: "http://10.0.0.2:8090")!,
                    accessToken: "token", profileID: "p1", profileToken: nil)
            })
        let first = await model.policyRefreshing(maxAge: 60)
        #expect(first?.refusal == nil)
        #expect(reader.reads == 1)
        let second = await model.policyRefreshing(maxAge: 60)
        #expect(second?.refusal == nil)
        #expect(reader.reads == 1)
        let refreshed = await model.policyRefreshing(maxAge: -1)
        #expect(refreshed?.refusal == .serverDisabled)
        #expect(reader.reads == 2)
    }
}
