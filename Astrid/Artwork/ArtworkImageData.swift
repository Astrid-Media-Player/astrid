//
//  ArtworkImageData.swift
//  Astrid
//
//  The decoded result of one artwork fetch, its cache source and the image
//  validation shared by the web scheme handler and the native views.
//

import Foundation
import ImageIO
import UniformTypeIdentifiers

nonisolated enum ArtworkCacheSource: String, Codable, Equatable, Sendable {
    case memoryHit = "memory_hit"
    case diskHit = "disk_hit"
    case miss
}

/// Image bytes validated by ImageIO (or an SVG accepted as a vector image),
/// with the format and dimensions needed to label it and build a response.
nonisolated struct ArtworkImageData: Equatable, Sendable {
    let data: Data
    let mimeType: String
    let pixelWidth: Int?
    let pixelHeight: Int?
    let isVector: Bool
    let resolvedURL: URL
    let cache: ArtworkCacheSource
    var etag: String?

    var cacheHit: Bool { cache != .miss }
    var byteCount: Int { data.count }

    func withCache(_ cache: ArtworkCacheSource, resolvedURL: URL? = nil) -> ArtworkImageData {
        ArtworkImageData(
            data: data, mimeType: mimeType, pixelWidth: pixelWidth,
            pixelHeight: pixelHeight, isVector: isVector,
            resolvedURL: resolvedURL ?? self.resolvedURL, cache: cache, etag: etag
        )
    }
}

nonisolated enum ArtworkImageError: Error, Equatable, Sendable {
    case resolution(ArtworkURLError)
    case cancelled
    case network(String)
    case httpStatus(Int)
    case tooLarge(Int)
    case emptyResponse
    case decodingFailed
    case localFileUnavailable

    var diagnosticCode: String {
        switch self {
        case .resolution(let error): error.code
        case .cancelled: "cancelled"
        case .network(let code): code
        case .httpStatus(let status): "http_\(status)"
        case .tooLarge(let bytes): "too_large_\(bytes)"
        case .emptyResponse: "empty_response"
        case .decodingFailed: "decoding_failed"
        case .localFileUnavailable: "local_file_unavailable"
        }
    }
}

/// What the pipeline needs to know after validating an image body.
nonisolated struct ArtworkDecodedImage: Equatable, Sendable {
    let mimeType: String
    let pixelWidth: Int?
    let pixelHeight: Int?
    let isVector: Bool
}

nonisolated enum ArtworkImageDecoder {
    /// Rejects bodies that are not images. WebP, PNG, JPEG and GIF go through
    /// ImageIO, which is also what backs `NSImage` in the native player; SVG
    /// provider logos are accepted as vector images because WebKit renders
    /// them even when ImageIO does not expose a raster source.
    static func validate(_ data: Data, responseMimeType: String?) -> ArtworkDecodedImage? {
        guard !data.isEmpty else { return nil }
        let responseMIME = responseMimeType?.lowercased()
        if isSVG(data, responseMimeType: responseMIME) {
            return ArtworkDecodedImage(
                mimeType: "image/svg+xml", pixelWidth: nil, pixelHeight: nil, isVector: true)
        }
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              CGImageSourceGetCount(source) > 0,
              CGImageSourceGetStatusAtIndex(source, 0) == .statusComplete,
              CGImageSourceCreateImageAtIndex(source, 0, nil) != nil else {
            return nil
        }
        var width: Int?
        var height: Int?
        if let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] {
            width = (properties[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue
            height = (properties[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue
        }
        let typeIdentifier = CGImageSourceGetType(source) as String?
        let mime = typeIdentifier
            .flatMap { UTType($0)?.preferredMIMEType }
            ?? responseMIME.flatMap { $0.hasPrefix("image/") ? $0 : nil }
            ?? "application/octet-stream"
        return ArtworkDecodedImage(
            mimeType: mime, pixelWidth: width, pixelHeight: height, isVector: false)
    }

    private static func isSVG(_ data: Data, responseMimeType: String?) -> Bool {
        if responseMimeType?.hasPrefix("image/svg+xml") == true { return true }
        let prefix = String(data: data.prefix(512), encoding: .utf8)?.lowercased() ?? ""
        return prefix.contains("<svg")
    }
}

/// The single artwork redirect policy, applied by the pipeline's redirect
/// loop. URLSession's automatic redirect following is disabled per task so
/// every 3xx answer is evaluated here: follow only http(s) targets, never
/// downgrade HTTPS to plain HTTP, cap the chain, and let the next request be
/// built by the pipeline (which attaches Silo credentials only to the acting
/// server, never to an off-server target).
nonisolated enum ArtworkRedirectPolicy {
    static let maximumRedirects = 8

    static func target(for response: HTTPURLResponse, currentURL: URL) -> URL? {
        guard [301, 302, 303, 307, 308].contains(response.statusCode),
              let location = response.value(forHTTPHeaderField: "Location"),
              !location.isEmpty,
              let target = URL(string: location, relativeTo: currentURL)?.absoluteURL else {
            return nil
        }
        return target
    }

    static func allows(_ target: URL, from currentURL: URL) -> Bool {
        guard let scheme = target.scheme?.lowercased(), scheme == "http" || scheme == "https",
              let host = target.host, !host.isEmpty else { return false }
        if currentURL.scheme?.lowercased() == "https", scheme == "http" { return false }
        return true
    }
}

/// Stops URLSession from following a redirect itself. The returned 3xx
/// response goes back to `ArtworkImagePipeline`, which evaluates it through
/// `ArtworkRedirectPolicy` and builds the next request with the right
/// credentials (or none).
nonisolated final class ArtworkNoRedirectDelegate: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }
}
