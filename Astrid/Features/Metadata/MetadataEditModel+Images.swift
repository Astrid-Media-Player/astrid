//
//  MetadataEditModel+Images.swift
//  Astrid
//
//  The metadata editor's Images tab: the item's artwork choices from the
//  providers and local sidecars (`listAdminItemImages`), choosing one image for
//  a slot (`applyAdminItemImage`) and uploading a local one
//  (`uploadAdminItemImage`). Seasons take poster and backdrop; episodes take a
//  still; films and series take poster, backdrop and logo.
//

import Foundation

/// The image slots an item offers, in tab order.
nonisolated enum ImageSlot: String, CaseIterable, Sendable {
    case poster, backdrop, logo, still

    static func slots(forKind kind: String) -> [ImageSlot] {
        switch kind {
        case "season": [.poster, .backdrop]
        case "episode": [.still]
        default: [.poster, .backdrop, .logo]
        }
    }
}

extension MetadataEditModel {
    /// Whether the item's image list is being read.
    var isLoadingImages: Bool { imagesLoading == .loading }
    /// The slot whose choices the Images tab shows.
    var activeImageSlot: ImageSlot {
        get { imageSlot }
        set { imageSlot = Self.validSlot(newValue, kind: detail?.kind ?? "") }
    }
    /// The choices for the active slot, filtered by the provider/textless
    /// filters, in the server's order.
    var visibleImageChoices: [ItemImageChoice] {
        imageChoices.filter { choice in
            guard choice.type == imageSlot.rawValue else { return false }
            if imageTextlessOnly && imageSlot != .logo && imageSlot != .still {
                guard choice.language.isEmpty else { return false }
            }
            if let provider = imageProviderFilter { return choice.providerID == provider }
            return true
        }
    }
    /// The providers offering the active slot, with how many each offers.
    var imageProviders: [(id: String, count: Int)] {
        var order: [String] = []
        var counts: [String: Int] = [:]
        for choice in imageChoices where choice.type == imageSlot.rawValue {
            if counts[choice.providerID] == nil { order.append(choice.providerID) }
            if imageTextlessOnly && imageSlot != .logo && imageSlot != .still && !choice.language.isEmpty { continue }
            counts[choice.providerID, default: 0] += 1
        }
        return order.map { ($0, counts[$0] ?? 0) }
    }
    /// The choice currently applied to the active slot this session, when one
    /// was applied (so the grid and "current" marker reflect it at once).
    var appliedImageURL: String? {
        appliedImages[imageSlot.rawValue]
    }

    /// Keeps the selected slot valid for the item's kind.
    nonisolated static func validSlot(_ slot: ImageSlot, kind: String) -> ImageSlot {
        let allowed = ImageSlot.slots(forKind: kind)
        return allowed.contains(slot) ? slot : (allowed.first ?? .poster)
    }

    /// Reads every page of the item's image choices, joining a read already in
    /// flight so every caller returns with an answer. A failure keeps the
    /// error for the Images tab and leaves previous choices in place.
    func loadImages() async {
        if let imagesLoad {
            await imagesLoad.value
            return
        }
        let load = Task {
            await readImages()
            imagesLoad = nil
        }
        imagesLoad = load
        await load.value
    }

    private func readImages() async {
        // Only the first read reports loading. A re-read keeps the last answer
        // until the new one arrives.
        if imagesLoading == .idle { imagesLoading = .loading }
        guard let scope = await scope() else {
            let failure = LoadFailure(kind: .signedOut)
            imagesError = failure.message
            imagesLoading = .failed(failure)
            return
        }
        imagesError = nil
        var collected: [ItemImageChoice] = []
        var cursor: String?
        var current = CurrentItemImages()
        var providerErrors: [String: String] = [:]
        var first = true
        // The provider list is bounded; a hard cap stops a runaway cursor.
        for _ in 0..<20 {
            do {
                let page = try await client.itemImages(itemID: itemID, cursor: cursor, limit: 200, scope)
                collected.append(contentsOf: page.items)
                if first {
                    current = page.current
                    providerErrors = page.providerErrors
                    first = false
                }
                guard let next = page.nextCursor, !next.isEmpty else { break }
                cursor = next
            } catch {
                imagesError = Self.describe(error)
                imagesLoading = .failed(LoadFailure.describe(error))
                return
            }
        }
        imageChoices = collected
        imageCurrent = current
        imageProviderErrors = providerErrors
        if let detail {
            imageSlot = Self.validSlot(imageSlot, kind: detail.kind)
        }
        imagesLoading = .loaded
    }

    /// Applies one offered choice as the active slot's image
    /// (`applyAdminItemImage`, immediate — not affected by Cancel).
    @discardableResult
    func applyImage(_ choice: ItemImageChoice) async -> Bool {
        guard let scope = await scope() else {
            imagesError = LoadFailure(kind: .signedOut).message
            return false
        }
        imagesError = nil
        errorMessage = nil
        notice = nil
        isApplyingImage = true
        defer { isApplyingImage = false }
        do {
            let applied = try await client.applyItemImage(
                itemID: itemID,
                body: ApplyItemImageBody(
                    originalURL: choice.originalURL, type: choice.type,
                    providerID: choice.providerID.isEmpty ? nil : choice.providerID
                ),
                scope
            )
            appliedImages[choice.type] = choice.originalURL
            adoptedAppliedImage(applied, type: choice.type)
            appliedArtwork = AppliedArtwork(type: choice.type, imageURL: applied.imageURL)
            notice = L10n.string("Image applied.")
            return true
        } catch {
            imagesError = Self.describe(error)
            return false
        }
    }

    /// Uploads a local JPEG/PNG/WebP for the active slot
    /// (`uploadAdminItemImage`).
    @discardableResult
    func uploadImage(data: Data, filename: String, contentType: String) async -> Bool {
        guard let scope = await scope() else {
            imagesError = LoadFailure(kind: .signedOut).message
            return false
        }
        imagesError = nil
        errorMessage = nil
        notice = nil
        isApplyingImage = true
        defer { isApplyingImage = false }
        let slot = imageSlot
        do {
            let applied = try await client.uploadItemImage(
                itemID: itemID,
                upload: ItemImageUpload(type: slot.rawValue, data: data, filename: filename, contentType: contentType),
                scope
            )
            appliedImages[slot.rawValue] = "upload://\(slot.rawValue)"
            adoptedAppliedImage(applied, type: slot.rawValue)
            appliedArtwork = AppliedArtwork(type: slot.rawValue, imageURL: applied.imageURL)
            notice = L10n.string("Image uploaded.")
            return true
        } catch {
            imagesError = Self.describe(error)
            return false
        }
    }

    /// Records an applied image on the loaded current references and
    /// re-reads the list so the upload/sidecar choice shows as current.
    private func adoptedAppliedImage(_ applied: AppliedItemImage, type: String) {
        switch type {
        case "poster": imageCurrent = CurrentItemImages(
            posterURL: applied.storedPath, backdropURL: imageCurrent.backdropURL,
            logoURL: imageCurrent.logoURL, stillURL: imageCurrent.stillURL)
        case "backdrop": imageCurrent = CurrentItemImages(
            posterURL: imageCurrent.posterURL, backdropURL: applied.storedPath,
            logoURL: imageCurrent.logoURL, stillURL: imageCurrent.stillURL)
        case "logo": imageCurrent = CurrentItemImages(
            posterURL: imageCurrent.posterURL, backdropURL: imageCurrent.backdropURL,
            logoURL: applied.storedPath, stillURL: imageCurrent.stillURL)
        case "still": imageCurrent = CurrentItemImages(
            posterURL: imageCurrent.posterURL, backdropURL: imageCurrent.backdropURL,
            logoURL: imageCurrent.logoURL, stillURL: applied.storedPath)
        default: break
        }
        Task { [weak self] in
            await self?.loadImages()
        }
    }

    func selectImageSlot(_ slot: ImageSlot) {
        imageSlot = Self.validSlot(slot, kind: detail?.kind ?? "")
        imageSelectedChoice = nil
        imageTextlessOnly = false
        imageProviderFilter = nil
    }
    func selectImageChoice(_ choice: ItemImageChoice?) { imageSelectedChoice = choice }
    func toggleImageTextless() {
        imageTextlessOnly.toggle()
        imageSelectedChoice = nil
    }
    func selectImageProvider(_ provider: String?) {
        let trimmed = provider?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        imageProviderFilter = trimmed.isEmpty ? nil : trimmed
        imageSelectedChoice = nil
    }
}
