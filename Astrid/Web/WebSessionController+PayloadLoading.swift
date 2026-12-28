//
//  WebSessionController+PayloadLoading.swift
//  Astrid
//
//  The per-model loading-state mapping used by the snapshot payload builders.
//  Kept apart from `WebSessionController+Payloads.swift` so each file stays a
//  focused, lintable size.
//

import AppKit
import Foundation

extension WebSessionController {

    static func loadingState(_ loading: HomeModel.Loading) -> WebLoadingState {
        switch loading {
        case .idle: .idle
        case .loading: .loading
        case .loaded: .loaded
        case .failed: .failed
        }
    }

    static func loadingState(_ loading: LibraryModel.Loading) -> WebLoadingState {
        switch loading {
        case .idle: .idle
        case .loading: .loading
        case .loaded: .loaded
        case .failed: .failed
        }
    }

    static func loadingState(_ loading: BrowseGridModel.Loading) -> WebLoadingState {
        switch loading {
        case .idle: .idle
        case .loading: .loading
        case .loaded: .loaded
        case .failed: .failed
        }
    }

    static func loadingState(_ loading: SectionBrowserModel.Loading) -> WebLoadingState {
        switch loading {
        case .idle: .idle
        case .loading: .loading
        case .loaded: .loaded
        case .failed: .failed
        }
    }

    static func loadingState(_ loading: TitleDetailModel.Loading) -> WebLoadingState {
        switch loading {
        case .idle: .idle
        case .loading: .loading
        case .loaded: .loaded
        case .failed: .failed
        }
    }

    static func loadingState(_ loading: ForYouModel.Loading) -> WebLoadingState {
        switch loading {
        case .idle: .idle
        case .loading: .loading
        case .loaded: .loaded
        case .failed: .failed
        }
    }

    static var posterWidthInPixels: Int? {
        guard let scale = NSScreen.main?.backingScaleFactor else { return nil }
        return Int((150 * scale).rounded())
    }

    /// A harmless fallback for error paths that need a base URL but have no
    /// saved server; never used to make a request.
    static let fallbackBaseURL = URL(string: "http://127.0.0.1:8090") ?? URL(fileURLWithPath: "/")
}
