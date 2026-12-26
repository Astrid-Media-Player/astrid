//
//  WebSessionController+MetadataEdit.swift
//  Astrid
//
//  The metadata editor bridge: `metadata.load` reads the item's metadata and
//  capabilities, `metadata.edit` applies the partial metadata edit,
//  and `metadata.matchSearch` /
//  `metadata.matchApply` / `metadata.matchHints` drive provider match repair.
//  Every handler answers the editor's full state so the dialog re-renders
//  from one payload.
//

import Foundation

extension WebSessionController {

    /// The live editor for one title, made on first use and tied to the
    /// profile that opened it.
    func metadataModel(for itemID: String) -> MetadataEditModel {
        if let existing = metadataModels[itemID] { return existing }
        let model = MetadataEditModel(
            itemID: itemID,
            client: metadataClient ?? HomeClient(),
            scope: { [weak self] in
                guard let home = self?.homeModel else { return nil }
                return await home.scope()
            }
        )
        metadataModels[itemID] = model
        return model
    }

    func metadataState(_ model: MetadataEditModel) -> WebMetadataEditState {
        let baseURL = artworkServerBaseURL
        let loading: WebLoadingState = switch model.loading {
        case .idle: .idle
        case .loading: .loading
        case .loaded: .loaded
        case .failed: .failed
        }
        var failure: WebLoadFailure?
        if case .failed(let loadFailure) = model.loading {
            failure = WebLoadFailure(loadFailure)
        }
        let item = model.detail.map { Self.metadataItem($0, baseURL: baseURL) }
        let hint = model.matchHints.map {
            WebMatchHint(title: $0.title, year: $0.year, providerIDs: $0.providerIDs)
        }
        let results = model.matchResults.map { Self.matchResults($0, baseURL: baseURL) }
        return WebMetadataEditState(
            itemID: model.itemID,
            loading: loading,
            failure: failure,
            canCurate: model.canCurate,
            offersReset: model.offersReset,
            offersMatchHints: model.offersMatchHints,
            item: item,
            // What the server holds. The dialog keeps what was typed itself, so
            // a refused save still reads as unsaved.
            draft: model.detail.map { WebMetadataDraft(MetadataEditDraft(detail: $0)) },
            hasChanges: model.hasChanges,
            isSaving: model.isSaving,
            matchPhase: Self.matchPhaseName(model.matchPhase),
            matchHint: hint,
            matchQuery: model.matchQuery,
            matchYear: model.matchYear,
            matchImdbID: model.matchImdbID,
            matchTmdbID: model.matchTmdbID,
            matchTvdbID: model.matchTvdbID,
            matchProviderIDs: model.matchProviderIDs,
            matchResults: results,
            images: metadataImages(model),
            errorMessage: model.errorMessage,
            notice: model.notice,
            appliedContentID: model.appliedContentID
        )
    }

    private static func metadataItem(
        _ detail: MetadataAdminDetail, baseURL: URL?
    ) -> WebMetadataItem {
        WebMetadataItem(
            id: detail.id,
            kind: detail.kind,
            title: detail.title,
            year: detail.year,
            lockedFields: detail.lockedFields,
            seriesID: detail.seriesID,
            seriesTitle: detail.seriesTitle,
            posterURL: ArtworkURLResolver.displayString(detail.posterURL, against: baseURL),
            folderPaths: detail.folderPaths,
            fields: MetadataEditField.stored(forKind: detail.kind).map(\.rawValue),
            fieldLocks: Dictionary(uniqueKeysWithValues: MetadataEditField.stored(forKind: detail.kind).compactMap { field in
                field.lock(forKind: detail.kind).map { (field.rawValue, $0) }
            })
        )
    }

    private static func matchResults(
        _ results: MatchCandidates, baseURL: URL?
    ) -> WebMatchResults {
        WebMatchResults(
            candidates: results.candidates.map { WebMatchCandidate($0, baseURL: baseURL) },
            truncated: results.truncated)
    }

    /// The Images tab's payload: the offered slots for the item's kind, the
    /// choices for the selected slot (with the provider/textless filters the
    /// dialog keeps), the current references and the apply/upload state.
    func metadataImages(_ model: MetadataEditModel) -> WebMetadataImages {
        let baseURL = artworkServerBaseURL
        let kind = model.detail?.kind ?? ""
        let slots = ImageSlot.slots(forKind: kind).map(\.rawValue)
        let loading: WebLoadingState = switch model.imagesLoading {
        case .idle: model.imageChoices.isEmpty && model.imagesError == nil ? .idle : .loaded
        case .loading: .loading
        case .loaded: .loaded
        case .failed: .failed
        }
        let choices = model.visibleImageChoices.map { choice in
            WebItemImage(
                providerID: choice.providerID,
                url: ArtworkURLResolver.displayString(choice.url, against: baseURL) ?? choice.url,
                originalURL: choice.originalURL,
                type: choice.type, language: choice.language, width: choice.width,
                height: choice.height, rating: choice.rating
            )
        }
        let providers = model.imageProviders.map { WebImageProviderCount(id: $0.id, count: $0.count) }
        return WebMetadataImages(
            loading: loading,
            slots: slots,
            slot: model.activeImageSlot.rawValue,
            choices: choices,
            providers: providers,
            providerFilter: model.imageProviderFilter,
            textlessOnly: model.imageTextlessOnly,
            current: WebCurrentImages(
                posterURL: model.imageCurrent.posterURL, backdropURL: model.imageCurrent.backdropURL,
                logoURL: model.imageCurrent.logoURL, stillURL: model.imageCurrent.stillURL
            ),
            appliedURL: model.appliedImages[model.activeImageSlot.rawValue],
            selectedURL: model.imageSelectedChoice?.originalURL,
            providerErrors: model.imageProviderErrors,
            isApplying: model.isApplyingImage,
            error: model.imagesError
        )
    }

    private static func matchPhaseName(_ phase: MetadataEditModel.MatchPhase) -> String {
        switch phase {
        case .idle: "idle"
        case .loadingHints: "loadingHints"
        case .searching: "searching"
        case .applying: "applying"
        }
    }

    /// `metadata.capabilities`: whether this account may edit metadata. An
    /// administrator or an account holding `metadata_curation` may. Only an
    /// administrator can read the capability document, so for anyone else the
    /// account's own permissions decide, and `canCurate: false` simply leaves
    /// the actions out of the menus.
    func handleMetadataCapabilities(_ payload: [String: WebJSON]?) async throws -> WebMetadataCapabilities {
        _ = try Self.requireObject(payload, allowed: [])
        guard let home = homeModel, let scope = await home.scope() else {
            throw WebBridgeError(.internalError, "not on the home screen")
        }
        do {
            let capabilities = try await (metadataClient ?? HomeClient()).adminCapabilities(scope)
            return WebMetadataCapabilities(
                canCurate: capabilities.canCurate,
                offersReset: capabilities.itemMetadataReset,
                offersMatchHints: capabilities.itemMatchHints
            )
        } catch let error as SiloAPIError where Self.isNotActingAdministrator(error) {
            let delegated = AdminCatalogCapabilities.delegated
            guard signInModel?.signedInAccount?.canCurateMetadata == true else {
                return WebMetadataCapabilities(canCurate: false, offersReset: false, offersMatchHints: false)
            }
            return WebMetadataCapabilities(
                canCurate: true, offersReset: delegated.itemMetadataReset, offersMatchHints: delegated.itemMatchHints)
        } catch {
            // A server that does not know the capability document may still
            // accept the editor routes (older servers); offer the action and
            // let the editor report what the server says.
            return WebMetadataCapabilities(canCurate: true, offersReset: false, offersMatchHints: false)
        }
    }

    /// `metadata.load`: opens the editor for an item on the server's current
    /// metadata. An editor kept from an earlier visit would show what a refresh,
    /// a scan or another curator has since replaced.
    func handleMetadataLoad(_ payload: [String: WebJSON]?) async throws -> WebMetadataEditState {
        let fields = try Self.requireObject(payload, allowed: ["itemID"])
        let itemID = try Self.stringField(fields, "itemID")
        metadataModels.removeValue(forKey: itemID)
        let model = metadataModel(for: itemID)
        await model.load()
        return metadataState(model)
    }

    /// `metadata.edit`: saves the draft's changed fields through
    /// `updateAdminItemMetadata`. `lock` and `unlock` carry the locks changed by
    /// hand; an edited field is locked without being named.
    func handleMetadataEdit(_ payload: [String: WebJSON]?) async throws -> WebMetadataEditState {
        let fields = try Self.requireObject(payload, allowed: ["itemID", "draft", "lock", "unlock"])
        let itemID = try Self.stringField(fields, "itemID")
        let model = metadataModel(for: itemID)
        if let rawDraft = fields["draft"] {
            let draft = try Self.metadataDraft(rawDraft)
            model.draft = draft
        }
        let locks = MetadataLockChanges(
            lock: try Self.locks(fields["lock"]), unlock: try Self.locks(fields["unlock"]))
        if await model.save(locks: locks) {
            contentDidChange(itemID: itemID, contentID: itemID)
        }
        return metadataState(model)
    }

    /// `metadata.noticeClear`: dismisses the editor's transient notice or
    /// error (switching tabs, closing a dialog) without touching the draft.
    func handleMetadataNoticeClear(_ payload: [String: WebJSON]?) async throws -> WebMetadataEditState {
        let fields = try Self.requireObject(payload, allowed: ["itemID"])
        let itemID = try Self.stringField(fields, "itemID")
        let model = metadataModel(for: itemID)
        model.clearFeedback()
        return metadataState(model)
    }

    /// `metadata.revert`: drops the draft's edits back to the loaded detail.
    func handleMetadataRevert(_ payload: [String: WebJSON]?) async throws -> WebMetadataEditState {
        let fields = try Self.requireObject(payload, allowed: ["itemID"])
        let itemID = try Self.stringField(fields, "itemID")
        let model = metadataModel(for: itemID)
        model.revert()
        return metadataState(model)
    }

    /// `metadata.matchHints`: reads the scanner's hints for the match form.
    func handleMetadataMatchHints(_ payload: [String: WebJSON]?) async throws -> WebMetadataEditState {
        let fields = try Self.requireObject(payload, allowed: ["itemID", "libraryID"])
        let itemID = try Self.stringField(fields, "itemID")
        let libraryID = fields["libraryID"]?.stringValue
        let model = metadataModel(for: itemID)
        await model.loadMatchHints(libraryID: libraryID)
        return metadataState(model)
    }

    /// `metadata.matchSearch`: searches providers for the match form. The form
    /// sends the title, year and any external provider IDs (IMDb/TMDB/TVDB or
    /// generic provider rows) the user typed.
    func handleMetadataMatchSearch(_ payload: [String: WebJSON]?) async throws -> WebMetadataEditState {
        let fields = try Self.requireObject(payload, allowed: [
            "itemID", "title", "year", "imdbID", "tmdbID", "tvdbID", "providerIDs"
        ])
        let itemID = try Self.stringField(fields, "itemID")
        let model = metadataModel(for: itemID)
        if let title = fields["title"]?.stringValue { model.setMatchQuery(title) }
        if let year = fields["year"]?.stringValue ?? fields["year"]?.numberText() { model.setMatchYear(year) }
        if let imdb = fields["imdbID"]?.stringValue { model.setMatchImdbID(imdb) }
        if let tmdb = fields["tmdbID"]?.stringValue { model.setMatchTmdbID(tmdb) }
        if let tvdb = fields["tvdbID"]?.stringValue { model.setMatchTvdbID(tvdb) }
        if fields["providerIDs"] != nil {
            try Self.applyMatchProviderIDs(fields["providerIDs"], to: model)
        }
        await model.searchMatches()
        return metadataState(model)
    }

    /// Replaces the model's provider-ID fields with the form's provider map
    /// (imdb/tmdb/tvdb land on their own fields; any other provider is a
    /// generic row).
    private static func applyMatchProviderIDs(_ value: WebJSON?, to model: MetadataEditModel) throws {
        model.clearMatchProviderIDs()
        for (key, entry) in try providerIDs(value) {
            switch key {
            case "imdb": model.setMatchImdbID(entry)
            case "tmdb": model.setMatchTmdbID(entry)
            case "tvdb": model.setMatchTvdbID(entry)
            default: model.setMatchProviderID(provider: key, value: entry)
            }
        }
    }

    /// `metadata.images`: loads the item's image choices (every page).
    func handleMetadataImages(_ payload: [String: WebJSON]?) async throws -> WebMetadataEditState {
        let fields = try Self.requireObject(payload, allowed: ["itemID", "slot"])
        let itemID = try Self.stringField(fields, "itemID")
        let model = metadataModel(for: itemID)
        if let slot = fields["slot"]?.stringValue, let parsed = ImageSlot(rawValue: slot) {
            model.selectImageSlot(parsed)
        }
        model.clearFeedback()
        await model.loadImages()
        return metadataState(model)
    }

    /// `metadata.imagesApply`: applies one offered choice as a slot's image.
    func handleMetadataImagesApply(_ payload: [String: WebJSON]?) async throws -> WebMetadataEditState {
        let fields = try Self.requireObject(payload, allowed: ["itemID", "originalURL", "type", "providerID"])
        let itemID = try Self.stringField(fields, "itemID")
        let originalURL = try Self.stringField(fields, "originalURL")
        let type = try Self.stringField(fields, "type")
        let providerID = fields["providerID"]?.stringValue ?? ""
        let model = metadataModel(for: itemID)
        let choice = model.imageChoices.first { $0.originalURL == originalURL && $0.type == type }
            ?? ItemImageChoice(providerID: providerID, url: originalURL, originalURL: originalURL, type: type)
        model.appliedArtwork = nil
        if await model.applyImage(choice) {
            await artworkDidChange(itemID: itemID, model: model)
        }
        return metadataState(model)
    }

    /// `metadata.imagesUpload`: uploads a chosen picture (base64) as the slot's
    /// local artwork.
    func handleMetadataImagesUpload(_ payload: [String: WebJSON]?) async throws -> WebMetadataEditState {
        let fields = try Self.requireObject(payload, allowed: ["itemID", "type", "data", "filename", "contentType"])
        let itemID = try Self.stringField(fields, "itemID")
        let type = try Self.stringField(fields, "type")
        let dataString = try Self.stringField(fields, "data")
        guard let data = Data(base64Encoded: dataString) else {
            throw WebBridgeError.invalidPayload("\"data\" must be base64-encoded image bytes")
        }
        let filename = fields["filename"]?.stringValue ?? "image"
        let contentType = fields["contentType"]?.stringValue ?? "image/png"
        let model = metadataModel(for: itemID)
        if let slot = ImageSlot(rawValue: type) {
            model.selectImageSlot(slot)
        }
        model.appliedArtwork = nil
        if await model.uploadImage(data: data, filename: filename, contentType: contentType) {
            await artworkDidChange(itemID: itemID, model: model)
        }
        return metadataState(model)
    }

    /// `metadata.imagesFilter`: changes the Images tab's provider / textless
    /// filters. The filters are kept on the model so the choices and provider
    /// counts answer the filtered view.
    func handleMetadataImagesFilter(_ payload: [String: WebJSON]?) async throws -> WebMetadataEditState {
        let fields = try Self.requireObject(payload, allowed: ["itemID", "provider", "textless"])
        let itemID = try Self.stringField(fields, "itemID")
        let model = metadataModel(for: itemID)
        if let provider = fields["provider"] {
            model.selectImageProvider(provider.stringValue)
        } else if let textless = fields["textless"]?.boolValue() {
            if textless != model.imageTextlessOnly { model.toggleImageTextless() }
        } else if fields["provider"] != nil {
            model.selectImageProvider(nil)
        }
        model.clearFeedback()
        return metadataState(model)
    }

    /// `metadata.imageSlot`: switches the Images tab's slot (`poster`,
    /// `backdrop`, `logo` or `still`) and clears a stale selection.
    func handleMetadataImageSlot(_ payload: [String: WebJSON]?) async throws -> WebMetadataEditState {
        let fields = try Self.requireObject(payload, allowed: ["itemID", "slot", "selectedURL"])
        let itemID = try Self.stringField(fields, "itemID")
        let model = metadataModel(for: itemID)
        if let slot = fields["slot"]?.stringValue, let parsed = ImageSlot(rawValue: slot) {
            model.selectImageSlot(parsed)
        }
        model.clearFeedback()
        if fields["selectedURL"] != nil {
            let url = fields["selectedURL"]?.stringValue
            model.selectImageChoice(model.imageChoices.first { $0.originalURL == url && $0.type == model.activeImageSlot.rawValue })
        }
        return metadataState(model)
    }

    /// `metadata.matchApply`: applies a chosen candidate's provider IDs.
    func handleMetadataMatchApply(_ payload: [String: WebJSON]?) async throws -> WebMetadataEditState {
        let fields = try Self.requireObject(payload, allowed: ["itemID", "providerIDs", "libraryID"])
        let itemID = try Self.stringField(fields, "itemID")
        let model = metadataModel(for: itemID)
        let providerIDs = try Self.providerIDs(fields["providerIDs"])
        guard !providerIDs.isEmpty else {
            throw WebBridgeError.invalidPayload("\"providerIDs\" must name at least one provider ID")
        }
        let candidate = MatchCandidate(providerIDs: providerIDs)
        let applied = await model.applyMatch(candidate)
        if applied {
            // The match can change the item's title, facts and identity (a
            // `local-` item takes its provider-anchored ID; a corrected match
            // re-anchors, and a series split leaves files on the old ID too).
            // Drop every cached page that may show it and tell the frontend
            // to re-read whatever it is showing.
            let contentID = model.appliedContentID ?? itemID
            contentDidChange(itemID: itemID, contentID: contentID)
        } else {
            forgetSeriesCounts(for: itemID)
        }
        return metadataState(model)
    }

    /// A curation write (match applied, metadata saved) changed a title on
    /// the server. Drops the cached page models that show the item and its
    /// identity so the next visit reads fresh facts, and emits
    /// `catalog.titleChanged` so the visible screen re-reads it now.
    func contentDidChange(itemID: String, contentID: String?) {
        let oldID = itemID
        let newID = contentID ?? itemID
        let ids = Set([oldID, newID])
        for id in ids { forgetSeriesCounts(for: id) }
        // Drop the title pages of both identities (a moved item's old page
        // must not answer with the pre-match facts, and the new page must be
        // built fresh for a fresh ID).
        for id in ids { titleModels.removeValue(forKey: id) }
        invalidateCatalogPages()
        // A moved item's fresh editor is built on the new identity; its old
        // identity's editor model still holds the pre-match detail, so it is
        // dropped. A same-identity write keeps the editor's model: the dialog
        // stays open on it (the server's answer already moved its draft to the
        // new state).
        if oldID != newID { metadataModels.removeValue(forKey: oldID) }
        emitEvent(
            WebBridgeEvents.titleChanged,
            WebTitleChangedPayload(itemID: oldID, contentID: newID == oldID ? nil : newID)
        )
    }

    /// Drops every cached list/grid page so card facts, artwork and
    /// identities follow the server on the next visit. Applied state stays
    /// warm (the model keeps its last rows until the fresh read lands).
    func invalidateCatalogPages() {
        homeModel?.invalidate()
        libraryModels = [:]
        browseModels = [:]
        sectionModels = [:]
        forYouModel = nil
        catalogGridModels = [:]
        libraryCollectionsModels = [:]
        libraryFilterOptions = [:]
        libraryLetterIndexes = [:]
        personModels = [:]
        searchModel = nil
        searchPreviewModel = nil
    }

    /// The draft comes as a full field set; every member must be a string.
    private static func metadataDraft(_ value: WebJSON) throws -> MetadataEditDraft {
        guard case .object(let object) = value else {
            throw WebBridgeError.invalidPayload("\"draft\" must be an object")
        }
        let encoded = try JSONEncoder().encode(object)
        do {
            return try JSONDecoder().decode(WebMetadataDraft.self, from: encoded).draft
        } catch {
            throw WebBridgeError.invalidPayload("\"draft\" is missing a metadata field or has a non-string value")
        }
    }

    private static func locks(_ value: WebJSON?) throws -> Set<Int> {
        guard let value else { return [] }
        guard case .array(let items) = value else {
            throw WebBridgeError.invalidPayload("locks must be an array of integers")
        }
        return try Set(items.map { item in
            guard let text = item.numberText(), let number = Int(text) else {
                throw WebBridgeError.invalidPayload("locks must be an array of integers")
            }
            return number
        })
    }

    private static func providerIDs(_ value: WebJSON?) throws -> [String: String] {
        guard case .object(let object) = value else {
            throw WebBridgeError.invalidPayload("\"providerIDs\" must be an object of strings")
        }
        var result: [String: String] = [:]
        for (key, item) in object {
            guard let string = item.stringValue else {
                throw WebBridgeError.invalidPayload("\"providerIDs.\(key)\" must be a string")
            }
            let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { result[key] = trimmed }
        }
        return result
    }
}

extension WebJSON {
    /// A number rendered as text, for a form field that accepts a typed year.
    func numberText() -> String? {
        if case .number(let value) = self {
            return value.rounded() == value ? String(Int(value)) : String(value)
        }
        return nil
    }
}
