//
//  ArtworkImageView.swift
//  Astrid
//
//  A SwiftUI view backed by the shared image pipeline. The load is a
//  structured child task keyed by the request, so leaving the view or changing
//  the artwork cancels the in-flight request through the pipeline's waiter
//  bookkeeping; concurrent views asking for the same URL share one fetch.
//

import AppKit
import OSLog
import SwiftUI

struct ArtworkImageView<Content: View, Placeholder: View>: View {
    private let request: ArtworkImageRequest
    private let pipeline: ArtworkImagePipeline
    private let content: (Image) -> Content
    private let placeholder: () -> Placeholder
    @State private var loaded: NSImage?
    @State private var failed = false

    init(
        request: ArtworkImageRequest,
        pipeline: ArtworkImagePipeline = .shared,
        @ViewBuilder content: @escaping (Image) -> Content,
        @ViewBuilder placeholder: @escaping () -> Placeholder
    ) {
        self.request = request
        self.pipeline = pipeline
        self.content = content
        self.placeholder = placeholder
    }

    var body: some View {
        ZStack {
            if let loaded {
                content(Image(nsImage: loaded))
            } else {
                placeholder()
            }
        }
        .task(id: taskKey) {
            await load()
        }
    }

    private var taskKey: String {
        "\(request.rawURL ?? "")|\(request.kind.rawValue)|\(request.mediaID ?? "")|\(request.server?.identity ?? "")"
    }

    @MainActor
    private func load() async {
        loaded = nil
        failed = false
        do {
            let imageData = try await pipeline.load(request)
            guard !Task.isCancelled else { return }
            guard let image = NSImage(data: imageData.data) else {
                failed = true
                Self.logger.error("artwork image could not become an NSImage (mime=\(imageData.mimeType, privacy: .public))")
                return
            }
            loaded = image
        } catch is CancellationError {
            return
        } catch {
            failed = true
        }
    }

    private static var logger: Logger { Logger(subsystem: "lewislarsen.Astrid", category: "artwork") }
}
