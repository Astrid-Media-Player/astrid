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

    func webView(_ webView: WKWebView, start urlSchemeTask: WKURLSchemeTask) {
        guard let url = urlSchemeTask.request.url else {
            urlSchemeTask.didFailWithError(URLError(.badURL))
            return
        }
        let id = ObjectIdentifier(urlSchemeTask as AnyObject)
        let task = Task { @MainActor [weak self, weak urlSchemeTask] in
            guard let self, let urlSchemeTask else { return }
            guard let parsed = ArtworkImageScheme.parse(url) else {
                self.finish(id, task: urlSchemeTask, error: URLError(.badURL))
                return
            }
            let server = await self.controller?.artworkServerContext()
            do {
                let image = try await self.pipeline.load(ArtworkImageRequest(
                    rawURL: parsed.resolvedURL.absoluteString,
                    kind: parsed.kind,
                    mediaID: parsed.mediaID,
                    server: server
                ))
                try Task.checkCancellation()
                self.finish(id, task: urlSchemeTask, image: image)
            } catch {
                self.finish(id, task: urlSchemeTask, error: error)
            }
        }
        tasks[id] = task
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
