//
//  ArtworkDiagnostics.swift
//  Astrid
//
//  Artwork delivery records share `SiloDiagnostics` with the API exchanges:
//  same bounded report, same console logging and same redaction rules. An
//  artwork record adds only image-specific metadata — URL resolution, cache
//  outcome, dispatch/completion, status, redirects, MIME type, byte count and
//  decoding result — with every sensitive query value already replaced.
//

import Foundation
import OSLog

nonisolated enum ArtworkDiagnostics {
    static func redactedURL(_ raw: String?) -> String? {
        guard let raw, !raw.isEmpty else { return nil }
        return SiloRedactor.redactedURL(raw)
    }

    static func redactedURLs(_ urls: [String]) -> [String] {
        urls.map(SiloRedactor.redactedURL)
    }

    static func httpStatusError(_ status: Int) -> String {
        "http_\(status)"
    }

    static func transportErrorCode(_ error: URLError) -> String {
        switch error.code {
        case .appTransportSecurityRequiresSecureConnection:
            return "urlerror_\(error.code.rawValue)_app_transport_security"
        case .cancelled:
            return "urlerror_\(error.code.rawValue)_cancelled"
        default:
            return "urlerror_\(error.code.rawValue)"
        }
    }

    static func transportFailure(error: URLError, status: Int? = nil) -> SiloDiagnosticFailure {
        let translated = SiloDiagnosticExchange.transportKind(for: error.code)
        return SiloDiagnosticFailure(
            kind: .transportFailure,
            httpStatus: status,
            code: transportErrorCode(error),
            problemType: nil,
            title: nil,
            detail: nil,
            message: nil,
            fieldErrors: [],
            transport: translated,
            underlyingDomain: NSURLErrorDomain,
            underlyingCode: error.code.rawValue
        )
    }

    static func decodingFailure(status: Int, detail: String) -> SiloDiagnosticFailure {
        SiloDiagnosticFailure(
            kind: .decodingFailure,
            httpStatus: status,
            code: "decoding_failed",
            problemType: nil,
            title: nil,
            detail: detail,
            message: nil,
            fieldErrors: [],
            transport: nil,
            underlyingDomain: nil,
            underlyingCode: nil
        )
    }

    static func resolutionFailure(error: ArtworkURLError) -> SiloDiagnosticFailure {
        SiloDiagnosticFailure(
            kind: .resolutionFailure,
            httpStatus: nil,
            code: error.code,
            problemType: nil,
            title: nil,
            detail: nil,
            message: nil,
            fieldErrors: [],
            transport: nil,
            underlyingDomain: nil,
            underlyingCode: nil
        )
    }

    static func httpFailure(status: Int) -> SiloDiagnosticFailure {
        SiloDiagnosticFailure(
            kind: .httpFailure,
            httpStatus: status,
            code: httpStatusError(status),
            problemType: nil,
            title: nil,
            detail: nil,
            message: nil,
            fieldErrors: [],
            transport: nil,
            underlyingDomain: nil,
            underlyingCode: nil
        )
    }
}

extension SiloDiagnostics {
    /// What the unified log keeps. Any administrator of the Mac can read it and
    /// a sysdiagnose includes it, so artwork addresses, the server and media
    /// identifiers stay in the in-memory record only.
    static func consoleMessage(_ record: SiloDiagnosticRecord) -> String {
        describe(record.withoutArtworkIdentifiers)
    }

    /// Records one artwork delivery attempt. The record is redacted by
    /// `SiloDiagnostics.record`, like every other record; `artwork` already
    /// contains only redacted URLs and safe error summaries.
    func recordArtwork(
        artwork: SiloDiagnosticArtwork,
        kind: SiloDiagnosticKind,
        httpStatus: Int? = nil,
        failure: SiloDiagnosticFailure? = nil,
        durationMilliseconds: Int = 0,
        operation: SiloDiagnosticOperation? = nil,
        operationName: String = "artwork.fetch",
        context: SiloDiagnosticContext? = nil
    ) {
        let resolvedOperation = SiloDiagnosticOperation.resolve(operation, default: operationName)
        let diagnosticRecord = SiloDiagnosticRecord(
            id: "art-" + UUID().uuidString.prefix(8).lowercased(),
            operationID: resolvedOperation.id,
            operation: resolvedOperation.name,
            timestamp: Self.timestamp(Date()),
            durationMilliseconds: max(0, durationMilliseconds),
            request: .metadata(method: "GET"),
            context: context ?? SiloDiagnosticContext(
                baseURL: URL(string: artwork.serverOrigin ?? "https://invalid") ?? URL(fileURLWithPath: "/"),
                client: "artwork"
            ),
            kind: kind,
            httpStatus: httpStatus,
            responseBody: nil,
            responseByteCount: artwork.byteCount,
            responseOmitted: true,
            failure: failure,
            artwork: artwork
        )
        record(diagnosticRecord)
    }
}

private extension SiloDiagnosticRecord {
    nonisolated var withoutArtworkIdentifiers: Self {
        guard let artwork else { return self }
        return Self(
            id: id, operationID: operationID, operation: operation, timestamp: timestamp,
            durationMilliseconds: durationMilliseconds, request: request, context: context,
            kind: kind, httpStatus: httpStatus, responseBody: responseBody,
            responseByteCount: responseByteCount, responseOmitted: responseOmitted, failure: failure,
            artwork: .init(
                kind: artwork.kind, mediaID: nil, originalURL: nil, resolvedURL: nil, serverOrigin: nil,
                cache: artwork.cache, dispatched: artwork.dispatched, completed: artwork.completed,
                redirects: nil, mimeType: artwork.mimeType, byteCount: artwork.byteCount, error: artwork.error)
        )
    }
}
