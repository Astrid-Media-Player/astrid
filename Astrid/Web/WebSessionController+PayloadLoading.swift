//
//  WebSessionController+PayloadLoading.swift
//  Astrid
//
//  The per-model loading-state mapping used by the snapshot payload builders.
//  Kept apart from `WebSessionController+Payloads.swift` so each file stays a
//  focused, lintable size.
//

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
}
