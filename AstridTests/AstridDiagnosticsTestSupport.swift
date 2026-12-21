//
//  AstridDiagnosticsTestSupport.swift
//  AstridTests
//
//  Builders and shared assertions for Astrid Diagnostics tests.
//

import Foundation
import Testing

@testable import Astrid

enum AstridDiagnosticsTestSupport {
    static func normalSnapshot() -> AstridDiagnosticSnapshot {
        let environment = AstridDiagnosticsEnvironment(
            appVersion: "0.3.2", appBuild: "5", osVersion: "26.2", architecture: .arm64)
        let server = AstridDiagnosticsServerState(
            connection: .connected,
            authentication: .valid,
            apiCompatibility: .compatible(major: 2),
            serverVersion: "0.9.0")
        let playback = AstridDiagnosticsPlaybackState(
            engine: .aetherEngine,
            state: .playing,
            method: .directPlay,
            container: "mkv",
            videoCodec: "hevc",
            audioCodec: "aac",
            hardwareDecoding: .active)
        let client = AstridDiagnosticsClientState(
            nativeBridge: .operational,
            webView: .operational,
            persistence: .operational,
            frontend: .bundled)
        return AstridDiagnosticSnapshot(
            environment: environment, server: server, playback: playback, client: client)
    }

    static func record(
        operation: String = "getHomeLayout",
        kind: SiloDiagnosticKind = .httpFailure,
        status: Int? = 404,
        timestamp: String = SiloDiagnostics.timestamp(Date()),
        failure: SiloDiagnosticFailure? = nil,
        artwork: SiloDiagnosticArtwork? = nil
    ) -> SiloDiagnosticRecord {
        let context = SiloDiagnosticContext(
            server: SiloRedactor.placeholder,
            profileID: nil,
            hasAccessToken: false,
            hasProfileToken: false,
            client: "api")
        return SiloDiagnosticRecord(
            id: "req-test",
            operationID: "op-test",
            operation: operation,
            timestamp: timestamp,
            durationMilliseconds: 1,
            request: .metadata(method: "GET"),
            context: context,
            kind: kind,
            httpStatus: status,
            responseBody: nil,
            responseByteCount: nil,
            responseOmitted: true,
            failure: failure,
            artwork: artwork
        )
    }

    static func playbackPlan() -> PlaybackPlan {
        PlaybackPlan(
            planID: "plan-secret-id",
            planAttemptKey: "attempt-secret-key",
            sessionID: "session-secret-id",
            expiresAt: "2030-01-01T00:00:00Z",
            delivery: .originalHTTP,
            stream: PlaybackStream(
                url: "https://alice:password@example.test/stream/secret-title.mkv?token=secret",
                protocolName: "http_progressive",
                container: "mp4",
                mimeType: "video/mp4",
                headers: [:],
                headerRefresh: .none),
            timeline: PlaybackTimeline(
                sourceStartSeconds: 0, streamOriginSeconds: 0, playerStartSeconds: 0,
                timelineOffsetSeconds: 0, canSeekAnywhere: true,
                seekRestoration: .playerPosition, seekWindowStartSeconds: nil,
                seekWindowEndSeconds: nil),
            selectedTracks: SelectedTracks(audio: nil, subtitle: nil),
            effectiveRecipe: EffectiveRecipe(
                videoCodec: "h264", audioCodec: "aac", width: 1920, height: 1080,
                frameRate: 24, bitrateKbps: 8000, dynamicRange: "sdr",
                audioChannels: 2, audioLayout: "stereo"),
            claims: nil,
            subtitle: SubtitleDecision(
                mode: .off, trackID: nil, artifact: nil, embedded: nil,
                hlsRendition: nil, inventory: []),
            subtitleFidelityPolicy: .allowSimplifiedRendering,
            availableQualities: [],
            activeQuality: nil,
            degradationWarnings: [],
            decisionReason: "validated_original_playback",
            requestedMediaFileID: 1,
            effectiveMediaFileID: 1,
            source: MediaSource(
                mediaFileID: 1, container: "mp4", videoCodec: "h264", width: 3840,
                height: 2160, bitrateKbps: 20_000, dynamicRange: "hdr10", durationSeconds: 7200),
            bandwidthLimit: nil,
            mediaTransport: .regular,
            playbackMethod: nil,
            adaptationReasons: [])
    }

    static func sensitiveRecord() -> SiloDiagnosticRecord {
        let artwork = SiloDiagnosticArtwork(
            kind: "poster",
            mediaID: "movie:secret-title",
            originalURL: "https://alice:password@example.test/image.webp?token=secret&sig=signature-secret",
            resolvedURL: "https://alice:password@example.test/image.webp?exp=1&token=secret",
            serverOrigin: "https://alice:password@example.test",
            cache: "miss",
            dispatched: true,
            completed: false,
            redirects: ["https://example.test/redirect?token=secret"],
            mimeType: "image/webp",
            byteCount: 12,
            error: "secret-error"
        )
        let failure = SiloDiagnosticFailure(
            kind: .httpFailure,
            httpStatus: 404,
            code: "https://alice:password@example.test/problem?token=secret",
            problemType: "https://example.test/problems/secret-problem",
            title: "Secret Movie Title",
            detail: "Authorization: Bearer secret-token for alice@example.com",
            message: "Nested error: https://user:password@example.test/nested?token=secret-token",
            fieldErrors: [ProblemError(location: "body.secret_path", code: "secret_code", detail: "secret_detail")],
            transport: .timeout,
            underlyingDomain: "SecretDomain",
            underlyingCode: -1001
        )
        return SiloDiagnosticRecord(
            id: "req-secret-id",
            operationID: "op-secret-id",
            operation: "https://alice:password@example.test/api?token=secret-operation",
            timestamp: SiloDiagnostics.timestamp(Date()),
            durationMilliseconds: 12,
            request: SiloDiagnosticRequestInfo(
                method: "GET", url: "https://alice:password@example.test/api?token=secret",
                path: "/Users/alice/Movies/secret-title.mkv",
                queryParameters: ["token": "secret-token", "q": "secret query"],
                headers: ["Authorization": "Bearer secret-token", "Cookie": "session=secret-cookie"],
                body: "{\"password\":\"secret-password\"}", bodyByteCount: 30, omittedBody: false),
            context: SiloDiagnosticContext(
                server: "https://alice:password@example.test",
                profileID: "profile-secret-id",
                hasAccessToken: true,
                hasProfileToken: true,
                client: "api"),
            kind: .httpFailure,
            httpStatus: 404,
            responseBody: "{\"secret\":\"secret-response\"}",
            responseByteCount: 27,
            responseOmitted: false,
            failure: failure,
            artwork: artwork
        )
    }

    static func assertReportLimits(_ report: String) {
        let lines = report.split(separator: "\n", omittingEmptySubsequences: false)
        #expect(lines.count <= AstridDiagnosticsLimits.maximumReportLines)
        #expect(report.utf8.count <= AstridDiagnosticsLimits.maximumReportBytes)
        #expect(lines.allSatisfy { $0.count <= AstridDiagnosticsLimits.maximumLineLength })
        for line in lines {
            guard let separator = line.firstIndex(of: ":") else { continue }
            let value = line[line.index(after: separator)...].trimmingCharacters(in: .whitespaces)
            #expect(value.count <= AstridDiagnosticsLimits.maximumFieldLength)
        }
    }
}

nonisolated struct EmptyProfileListing: ProfileListing {
    func profiles(_ credentials: ProfileCredentials) async throws -> AccountProfileList {
        throw SiloAPIError.malformedProblem(statusCode: 404)
    }

    func verifyPIN(
        profileID: String,
        pin: String,
        credentials: ProfileCredentials
    ) async throws -> ProfilePINVerification {
        throw SiloAPIError.malformedProblem(statusCode: 404)
    }

    func createProfile(
        name: String,
        isChild: Bool,
        credentials: ProfileCredentials
    ) async throws -> AccountProfile {
        throw SiloAPIError.malformedProblem(statusCode: 404)
    }
}
