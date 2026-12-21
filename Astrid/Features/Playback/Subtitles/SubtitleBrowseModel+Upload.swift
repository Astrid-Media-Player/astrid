//
//  SubtitleBrowseModel+Upload.swift
//  Astrid
//

import Foundation

extension SubtitleBrowseModel {
    // MARK: - Local file upload

    /// The viewer dropped file URLs onto the dialog.
    ///
    /// One subtitle file at a time is explicit: the upload contract and the
    /// single activation handoff handle one file per request, so a drop that
    /// carries several files adds the first and says plainly that only one
    /// file was added. A file with an unsupported extension is reported by
    /// the validator rather than ignored.
    func dropFiles(_ urls: [URL]) {
        guard !isBusy, let first = urls.first else { return }
        if urls.count > 1 {
            multipleFilesNotice = String(localized: "Only one subtitle file can be added at a time. Adding “\(first.lastPathComponent)”.")
        } else {
            multipleFilesNotice = nil
        }
        upload(first)
    }

    /// Called by a file drop that carries non-URL content (for example plain
    /// text dragged from another app): reported clearly instead of ignored.
    func dropUnsupportedContent() {
        guard !isBusy else { return }
        uploadState = .failed(L10n.string("Drop a subtitle file from Finder: SRT, VTT, ASS, SSA or SUB."))
    }

    func setDropTargeted(_ targeted: Bool) {
        guard isDropTargeted != targeted else { return }
        isDropTargeted = targeted
    }

    func clearUploadError() {
        if case .failed = uploadState { uploadState = .idle }
    }

    /// Validates the file and sends it to Silo, then activates it in the
    /// player. The dialog closes only after the subtitle is active; a failure
    /// leaves it open with the reason.
    func upload(_ url: URL) {
        guard !isBusy else { return }
        selectionError = nil
        let filename = url.lastPathComponent
        uploadState = .uploading(filename: filename, phase: .preparing, fraction: nil)
        uploadTask = Task { [weak self] in
            // Reading and validating the file off the main actor keeps the
            // dialog responsive for a 5 MB file.
            let validation = await Task.detached { SubtitleFileValidator.validate(fileURL: url) }.value
            guard let self, !Task.isCancelled, !isDismissed else { return }
            switch validation {
            case .failure(let error):
                uploadState = .failed(error.message)
            case .success(let file):
                await performUpload(file)
            }
        }
    }

    func performUpload(_ file: ValidatedSubtitleFile) async {
        guard !isDismissed else { return }
        uploadState = .uploading(filename: file.filename, phase: .uploading, fraction: nil)
        let identity = self.identity
        let outcome = await actor.uploadSubtitle(
            mediaFileID: identity.mediaFileID, file: file, identity: identity,
            progress: { [weak self] fraction in
                guard let self, !isDismissed else { return }
                uploadState = .uploading(filename: file.filename, phase: .uploading, fraction: fraction)
            },
            phase: { [weak self] next in
                guard let self, !isDismissed else { return }
                uploadState = .uploading(filename: file.filename, phase: next, fraction: nil)
            })
        guard !isDismissed else { return }
        switch outcome {
        case .activated(let language):
            uploadState = .idle
            let message = String(localized: "Subtitle added: \(SubtitleLanguageName.displayName(for: language))")
            model?.closeSubtitleBrowser()
            showToast(SubtitleBrowseToast(kind: .success, message: message))
        case .activationFailed(let message):
            uploadState = .failed(message)
        case .unknownOutcome:
            uploadState = .failed(L10n.string(
                "The server could not confirm the upload. "
                    + "If it was saved, it will be available the next time you play this title."
            ))
        case .failed(let message):
            uploadState = .failed(message)
        }
    }

    // MARK: - Search

    /// The viewer pressed Search (or Return in the search field). Replaces any
    /// search in flight: the older answer is cancelled and its result ignored.
    func search() {
        guard canSearch else { return }
        selectionError = nil
        rememberQuery()
        // The provider probe may still be running when Search is pressed
        // straight after opening: wait for its answer in the search task.
        let providerTask = statusTask
        searchGeneration &+= 1
        let generation = searchGeneration
        searchTask?.cancel()
        clearResults()
        phase = .searching
        let languages: [String] = [language.tag]
        searchedLanguages = languages
        let query = trimmedQuery
        let mediaFileID = identity.mediaFileID
        // The token identifies the media file the search belongs to; a
        // response whose token no longer matches the dialog (the media
        // changed, the dialog closed, a newer search started) is discarded.
        activeSearchToken = actor.currentSearchToken()
        let token = activeSearchToken
        searchTask = Task { [weak self] in
            guard let self else { return }
            if await waitForProviderProbe(providerTask, generation: generation) == false { return }
            if let message = providerBlockingMessage() {
                phase = .failed(message)
                return
            }
            selectionError = nil
            do {
                let response = try await actor.search(mediaFileID: mediaFileID, languages: languages, query: query)
                guard !Task.isCancelled, searchGeneration == generation, !isDismissed,
                      token == activeSearchToken,
                      actor.isCurrentSearchToken(token, mediaFileID: mediaFileID) else { return }
                storedKeys = response.storedKeys
                results = response.results
                ranked = SubtitleResultRanking.rank(response.results, for: identity)
                warnings = response.warnings
                visibleCount = Self.pageSize
                phase = response.results.isEmpty ? .empty : .results
            } catch let error as SiloAPIError where error.isCancellation {
                return
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled, searchGeneration == generation, !isDismissed,
                      token == activeSearchToken,
                      actor.isCurrentSearchToken(token, mediaFileID: mediaFileID) else { return }
                phase = .failed(SubtitleBrowseErrorText.message(
                    for: error, fallback: L10n.string("The subtitle search failed. Check your connection, then try again.")))
            }
        }
    }

    /// Waits for the provider probe when Search is pressed while it is still
    /// running; false when the search was superseded, cancelled or dismissed.
    func waitForProviderProbe(_ providerTask: Task<Void, Never>?, generation: UInt64) async -> Bool {
        guard providerState == .checking, let providerTask else { return true }
        await providerTask.value
        return !Task.isCancelled && searchGeneration == generation && !isDismissed
    }

    /// The message that blocks a search when the server says the viewer may
    /// not search or has no provider configured; nil when a search may run.
    func providerBlockingMessage() -> String? {
        switch providerState {
        case .notConfigured(let message), .notAllowed(let message): message
        case .available, .unknown, .checking: nil
        }
    }

    /// Retry after a failed search.
    func retrySearch() {
        guard !isSearching else { return }
        search()
    }

    /// The viewer chose another language filter: the rows on screen belong to
    /// the previous choice, so they go and Search is pressed again for the
    /// new one (never automatically).
    func setLanguage(_ filter: LanguageFilter) {
        guard filter != language else { return }
        language = filter
        chosenLanguage = filter
        rememberQuery()
        searchGeneration &+= 1
        searchTask?.cancel()
        searchTask = nil
        clearResults()
        selectionError = nil
    }

    func clearResults() {
        results = []
        ranked = []
        warnings = []
        visibleCount = Self.pageSize
        activeSearchToken = nil
        if phase != .idle { phase = .idle }
    }

    /// Whether the server's own answer may change once a provider is
    /// configured: the not-configured/not-allowed messages stay informative.
    var providerMessage: String? {
        switch providerState {
        case .notAllowed(let message), .notConfigured(let message): return message
        case .checking, .available, .unknown: return nil
        }
    }
}
