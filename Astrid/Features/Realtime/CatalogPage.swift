//
//  CatalogPage.swift
//  Astrid
//

import Foundation

/// A page of catalog cards that can be read again without disturbing the one
/// on screen: the fresh copy replaces it only once it is complete.
@MainActor
protocol CatalogPage: AnyObject {
    var isLoaded: Bool { get }
    /// Why the page could not be read, or nil when nothing failed.
    var failure: LoadFailure? { get }
    /// Reads the same page into a new model, at least as far as this one has
    /// been read. Nil when a later part of it could not be read.
    func reread() async -> Self?
}

/// A page that arrives in parts as it is scrolled.
@MainActor
protocol PagedCatalogPage: CatalogPage {
    var items: [CatalogCard] { get }
    var canLoadMore: Bool { get }
    func loadMoreIfNeeded() async
}

extension PagedCatalogPage {
    /// Reads on until `self` lists as many cards as `shown` does, so replacing
    /// it does not shorten the page under the viewer. False when a part failed.
    func extend(toCover shown: Self) async -> Bool {
        while items.count < shown.items.count, canLoadMore {
            let count = items.count
            await loadMoreIfNeeded()
            guard items.count > count, !Task.isCancelled else { return false }
        }
        return true
    }
}

extension LibraryModel: CatalogPage {
    var isLoaded: Bool { loading == .loaded }
    var failure: LoadFailure? {
        guard case .failed(let failure) = loading else { return nil }
        return failure
    }
}

extension LibraryCollectionsModel: CatalogPage {
    var isLoaded: Bool { loading == .loaded }
    var failure: LoadFailure? {
        guard case .failed(let failure) = loading else { return nil }
        return failure
    }
}

extension ForYouModel: CatalogPage {
    var isLoaded: Bool { loading == .loaded }
    var failure: LoadFailure? {
        guard case .failed(let failure) = loading else { return nil }
        return failure
    }
}

extension LibraryCatalogModel: PagedCatalogPage {
    var isLoaded: Bool { loading == .loaded }
    var failure: LoadFailure? {
        guard case .failed(let failure) = loading else { return nil }
        return failure
    }
}

extension SectionBrowserModel: PagedCatalogPage {
    var isLoaded: Bool { loading == .loaded }
    var failure: LoadFailure? {
        guard case .failed(let failure) = loading else { return nil }
        return failure
    }
}

extension BrowseGridModel: PagedCatalogPage {
    var isLoaded: Bool { loading == .loaded }
    var failure: LoadFailure? {
        guard case .failed(let failure) = loading else { return nil }
        return failure
    }
}
