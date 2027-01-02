//
//  WebArtworkSchemeHandler.swift
//  Astrid
//
//  Serves `astrid-artwork://` image requests from the hosted frontend through
//  the shared image pipeline. The scheme is registered on the WKWebView
//  configuration before the view is created; every response is fetched with
//  the acting server's credentials only when the target stays on that server,
//  and is cached and diagnosed by `ArtworkImagePipeline`.
//

import AppKit
import Foundation
import WebKit

@MainActor
final class WebArtworkSchemeHandler: NSObject, WKURLSchemeHandler {
    private weak var controller: WebSessionController?
    private let pipeline: ArtworkImagePipeline
    private var tasks: [ObjectIdentifier: Task<Void, Never>] = [:]

    init(controller: WebSessionController, pipeline: ArtworkImagePipeline = .shared) {
        self.controller = controller
        self.pipeline = pipeline
        super.init()
    }

    func replaceSession(with controller: WebSessionController) {
        tasks.values.forEach { $0.cancel() }
        self.controller = controller
    }

    func webView(_ webView: WKWebView, start urlSchemeTask: WKURLSchemeTask) {
        guard let url = urlSchemeTask.request.url else {
            urlSchemeTask.didFailWithError(URLError(.badURL))
            return
        }
        let id = ObjectIdentifier(urlSchemeTask as AnyObject)
        let task = Task { @MainActor [weak self, weak urlSchemeTask, controller] in
            guard let self, let urlSchemeTask else { return }
            guard let parsed = ArtworkImageScheme.parse(url) else {
                self.finish(id, task: urlSchemeTask, error: URLError(.badURL))
                return
            }
            do {
                try Task.checkCancellation()
                let image = try await self.load(parsed, session: controller)
                try Task.checkCancellation()
                self.finish(id, task: urlSchemeTask, image: image)
            } catch {
                self.finish(id, task: urlSchemeTask, error: error)
            }
        }
        tasks[id] = task
    }

    func load(_ parsed: ArtworkImageScheme.Request) async throws -> ArtworkImageData {
        try await load(parsed, session: controller)
    }

    private func load(_ parsed: ArtworkImageScheme.Request, session: WebSessionController?) async throws -> ArtworkImageData {
        let server = await session?.artworkServerContext()
        try Task.checkCancellation()
        do {
            return try await pipeline.load(ArtworkImageRequest(
                url: parsed.resolvedURL, kind: parsed.kind, mediaID: parsed.mediaID, server: server))
        } catch ArtworkImageError.httpStatus(404) {
            try Task.checkCancellation()
            guard let fresh = await session?.refreshedPresetURL(for: parsed.resolvedURL),
                  let server, ArtworkURLResolver.isSameServer(fresh, as: server.baseURL)
            else { throw ArtworkImageError.httpStatus(404) }
            try Task.checkCancellation()
            return try await pipeline.load(ArtworkImageRequest(
                url: fresh, kind: .presetAvatar, server: ArtworkServerContext(baseURL: server.baseURL)))
        }
    }

    func webView(_ webView: WKWebView, stop urlSchemeTask: WKURLSchemeTask) {
        let id = ObjectIdentifier(urlSchemeTask as AnyObject)
        tasks.removeValue(forKey: id)?.cancel()
    }

    private func finish(_ id: ObjectIdentifier, task: WKURLSchemeTask, image: ArtworkImageData) {
        guard tasks.removeValue(forKey: id) != nil else { return }
        guard let url = task.request.url,
              let response = HTTPURLResponse(
                  url: url,
                  statusCode: 200,
                  httpVersion: "HTTP/1.1",
                  headerFields: [
                      "Content-Type": image.mimeType,
                      "Content-Length": String(image.byteCount),
                      "Cache-Control": "no-store",
                      "Access-Control-Allow-Origin": "*"
                  ]) else {
            task.didFailWithError(URLError(.badServerResponse))
            return
        }
        task.didReceive(response)
        task.didReceive(image.data)
        task.didFinish()
    }

    private func finish(_ id: ObjectIdentifier, task: WKURLSchemeTask, error: Error) {
        guard tasks.removeValue(forKey: id) != nil else { return }
        if error is CancellationError || (error as? URLError)?.code == .cancelled {
            task.didFailWithError(URLError(.cancelled))
        } else if let artworkError = error as? ArtworkImageError {
            task.didFailWithError(ArtworkImageSchemeError(artworkError))
        } else {
            task.didFailWithError(error)
        }
    }
}

/// Bridges `ArtworkImageError` to a `URLError` for `WKURLSchemeTask`, keeping
/// its safe diagnostic code without a server response body.
nonisolated struct ArtworkImageSchemeError: LocalizedError {
    let artworkError: ArtworkImageError

    init(_ artworkError: ArtworkImageError) {
        self.artworkError = artworkError
    }

    var errorDescription: String? { "Artwork could not be loaded (\(artworkError.diagnosticCode))" }
}
