import CryptoKit
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// One server's private thumbnails. Signed URLs are hashed, never persisted as filenames.
actor ProfilePhotoCache {
    private let directory: URL
    private let serverURL: URL
    private var pending: [String: Task<Data?, Never>] = [:]
    private let pipeline: ArtworkImagePipeline

    init(
        server: URL,
        root: URL = URL.cachesDirectory.appending(path: "Astrid/ProfilePhotos"),
        session: URLSession = URLSession(configuration: .ephemeral, delegate: RedirectRefusal(), delegateQueue: nil)
    ) {
        self.serverURL = server
        self.pipeline = ArtworkImagePipeline(
            session: session, cacheRoot: root.appending(path: "pipeline"))
        directory = root.appending(path: Self.key(server))
    }

    private nonisolated static func key(_ url: URL) -> String {
        SHA256.hash(data: Data(url.absoluteString.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    /// Only a confirmed household list can retire a photo. A late download
    /// must not put a removed revision back into the cache.
    func retain(_ urls: Set<URL>) async {
        let keys = Set(urls.map(Self.key))
        for (key, task) in pending where !keys.contains(key) {
            task.cancel()
            pending[key] = nil
        }
        let files = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        for file in files ?? [] where !keys.contains(file.lastPathComponent) {
            try? FileManager.default.removeItem(at: file)
        }
        // The shared pipeline keeps raw bytes separately from these thumbnails;
        // retire them too so a removed photo does not linger in the cache.
        await pipeline.removeCachedFiles()
    }

    func photo(_ url: URL) async -> Data? {
        guard ["http", "https"].contains(url.scheme?.lowercased() ?? "") else { return nil }
        let key = Self.key(url)
        let file = directory.appending(path: key)
        if let task = pending[key] { return await task.value }
        let cached = (try? Data(contentsOf: file)).flatMap { data in
            CGImageSourceCreateWithData(data as CFData, nil) == nil ? nil : data
        }
        // Silo versions uploads as profile-avatars/user/profile/revision/file.
        // Older paths can change in place, so check them before reusing bytes.
        if let cached, url.pathComponents.dropLast(4).last == "profile-avatars" { return cached }
        let task = Task { await download(url, fallback: cached) }
        pending[key] = task
        let data = await task.value
        guard pending[key] == task else { return nil }
        pending[key] = nil
        if let data {
            try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try? data.write(to: file, options: .atomic)
        } else {
            try? FileManager.default.removeItem(at: file)
        }
        return data
    }

    private func download(_ url: URL, fallback: Data?) async -> Data? {
        let image: ArtworkImageData
        do {
            image = try await pipeline.load(
                ArtworkImageRequest(
                    url: url, kind: .profilePhoto, server: ArtworkServerContext(baseURL: serverURL)),
                cachePolicy: .refresh)
        } catch let error as ArtworkImageError {
            switch error {
            case .httpStatus(let status) where status >= 500:
                return fallback
            case .network:
                return fallback
            case .cancelled:
                return nil
            default:
                return nil
            }
        } catch {
            return Task.isCancelled ? nil : fallback
        }
        guard let source = CGImageSourceCreateWithData(image.data as CFData, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 256
        ]
        let bytes = NSMutableData()
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
              let output = CGImageDestinationCreateWithData(bytes, UTType.png.identifier as CFString, 1, nil)
        else { return nil }
        CGImageDestinationAddImage(output, image, nil)
        return CGImageDestinationFinalize(output) ? bytes as Data : nil
    }
}
