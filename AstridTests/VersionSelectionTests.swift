//
//  VersionSelectionTests.swift
//  AstridTests
//
//  Which file a normal Play opens, and what a picked one sends.
//

@testable import Astrid
import Foundation
import Testing

struct VersionSelectionTests {
    private struct File {
        let id: String
        let resolution: String
        var edition = ""
        var part: Int?

        init(_ id: String, _ resolution: String, _ edition: String, _ part: Int?) {
            self.id = id
            self.resolution = resolution
            self.edition = edition
            self.part = part
        }
    }

    /// Files in Silo's order; `variants` is its recommended edition order.
    private func watch(
        _ files: [File],
        variants: [String] = [], user: [String: Any] = [:]
    ) throws -> WatchState {
        try WatchState(data: JSONSerialization.data(withJSONObject: [
            "content_id": "movie:1", "type": "movie", "title": "Film",
            "user_data": user,
            "playback_variants": variants.map { ["edition_key": $0] },
            "versions": files.map { file -> [String: Any] in
                var version: [String: Any] = [
                    "file_id": file.id, "resolution": file.resolution, "edition_key": file.edition
                ]
                if let part = file.part {
                    version["presentation_kind"] = "multipart_movie"
                    version["presentation_group_key"] = "g"
                    version["presentation_part_total"] = 2
                    version["presentation_part_index"] = part
                }
                return version
            }
        ]))
    }

    @Test
    func theRecommendedEditionWinsOverTheLargestFile() throws {
        let state = try watch(
            [File("1", "2160p", "extended", nil), File("2", "1080p", "", nil)], variants: ["", "extended"])
        #expect(state.recommendedVersion(quality: nil)?.fileID == 2)
        #expect(state.startingVersions.map(\.rawFileID) == ["2", "1"])
    }

    @Test(arguments: [["last_edition_key": "extended"], ["last_file_id": "1"]])
    func theEditionLastWatchedIsKept(user: [String: String]) throws {
        let state = try watch(
            [File("2", "2160p", "", nil), File("1", "1080p", "extended", nil)], variants: ["", "extended"], user: user)
        #expect(state.recommendedVersion(quality: "auto")?.fileID == 1)
    }

    @Test(arguments: [("1080p", 2), ("auto", 1), ("480p", 3), ("720p", 3)])
    func theQualityLimitPicksWithinTheEdition(quality: String, expected: Int) throws {
        let state = try watch([
            File("1", "2160p", "", nil), File("2", "1080p", "", nil), File("3", "720p", "", nil), File("4", "480p", "other", nil)
        ])
        #expect(state.recommendedVersion(quality: quality)?.fileID == expected)
    }

    @Test
    func aSplitTitleOpensAtItsFirstPartUnlessALaterOneIsBeingWatched() throws {
        let files = [File("2", "2160p", "", 2), File("1", "1080p", "", 1)]
        #expect(try watch(files).recommendedVersion(quality: nil)?.fileID == 1)
        #expect(try watch(files, user: ["last_file_id": "2"]).recommendedVersion(quality: nil)?.fileID == 1)
        let resumed = try watch(files, user: ["last_file_id": "2", "position_seconds": 90])
        #expect(resumed.recommendedVersion(quality: nil)?.fileID == 2)
    }

    /// Silo may swap in another version unless the viewer picked this one.
    @Test(arguments: [(true, true), (true, false), (false, true)])
    func onlyAPickedFileRefusesAlternates(picked: Bool, supported: Bool) async throws {
        let features = supported ? #","fixed_media_file_v1""# : ""
        let client = FakePlaybackClient(
            watch: try watch([File("7", "2160p", "", nil), File("8", "1080p", "", nil)]),
            capabilities: try PlaybackContractDecoder.decodeCapabilities(Data(#"""
            {"state":"available","allowed":true,"installation_id":"i","protocol_versions":[3],
             "features":["playback_plan_v3"\#(features)]}
            """#.utf8)))
        let request = try await PlaybackStarter(client: client).prepare(
            itemID: "movie:1", scope: PlaybackStartingTests.scope, attemptID: "attempt-abcdefgh",
            capabilitiesProbe: PlaybackStartingTests.probe,
            tracks: TitleTrackChoice(fileID: 8, audio: nil, subtitle: nil, pinsFile: picked))
        #expect(request.startRequest.fileID == 8)
        #expect(request.startRequest.allowsAlternateVersions == !(picked && supported))
    }
}
