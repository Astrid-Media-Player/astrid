//
//  SubtitleBrowseModel+Selection.swift
//  Astrid
//

import Foundation

extension SubtitleBrowseModel {
    // MARK: - Selection

    /// The viewer picked a result. The row shows a spinner while the session
    /// downloads it and activates it; the dialog only closes after the player
    /// has loaded and selected the subtitle. A failure keeps the dialog open
    /// with the reason and lets the viewer try again or pick another result.
    func select(_ row: ResultRow) {
        guard !isRowDisabled(row) else { return }
        selectionError = nil
        rememberQuery()
        let key = row.id
        retrievingKey = key
        resultStates[key] = .retrieving
        let result = row.result
        let mediaFileID = identity.mediaFileID
        let identity = self.identity
        // The token pins this retrieval to the media and session that
        // started it: the session refuses to activate against another one,
        // and a late callback for a superseded retrieval is ignored here.
        let generation = searchGeneration
        selectionTask = Task { [weak self] in
            let outcome = await self?.actor.addSubtitle(mediaFileID: mediaFileID, result: result, identity: identity)
            guard let self, let outcome else { return }
            guard !Task.isCancelled, retrievingKey == key, generation == searchGeneration, !isDismissed else { return }
            retrievingKey = nil
            switch outcome {
            case .activated(let language):
                resultStates[key] = .idle
                // Close first, then confirm: the dialog goes away the moment
                // the subtitle is active in the player.
                let message = String(localized: "Subtitle added: \(SubtitleLanguageName.displayName(for: language))")
                if !isDismissed {
                    model?.closeSubtitleBrowser()
                    showToast(SubtitleBrowseToast(kind: .success, message: message))
                }
            case .activationFailed(let message):
                resultStates[key] = .activationFailed(message)
                selectionError = message
            case .unknownOutcome(let reason):
                let uncertainty = L10n.string(
                    "The server did not confirm whether this subtitle was added. "
                        + "If it was, it will be available the next time you play this title."
                )
                selectionError = reason.isEmpty ? uncertainty : reason + " " + uncertainty
                // `downloadSubtitle` is non-retryable: a result whose answer
                // was lost may have been stored, so it is not sent again.
                resultStates[key] = .unconfirmed
            case .failed(let message):
                resultStates[key] = .idle
                phaseError(message)
            }
        }
    }

    func phaseError(_ message: String) {
        selectionError = message
    }

    func clearSelectionError() {
        if selectionError != nil { selectionError = nil }
    }

    /// Publishes a confirmation through the player's notice slot (the same
    /// notice bar the player shows its own messages in) and clears it after a
    /// few seconds.
    func showToast(_ toast: SubtitleBrowseToast) {
        model?.show(subtitleToast: toast)
        SubtitleToastTimer.shared.scheduleClear(for: toast, on: model)
    }
}
