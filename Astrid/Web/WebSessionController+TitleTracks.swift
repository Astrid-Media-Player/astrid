import Foundation
import SwiftData

nonisolated struct WebTrackOption: Encodable {
    let id: String
    let label: String

    init(id: String, label: String) {
        self.id = id
        self.label = label
    }

    init(stored: StoredSubtitle) {
        id = "stored:" + stored.id
        label = [SubtitleLanguageName.displayName(for: stored.language), stored.releaseName,
                 stored.format.uppercased(), stored.hearingImpaired ? "SDH" : ""]
            .filter { !$0.isEmpty }.joined(separator: " · ")
    }
}

nonisolated struct WebTitleTracks: Encodable {
    let fileID: String
    let video: String
    let audio: [String]
    let audioIndex: Int
    let subtitles: [WebTrackOption]
    /// The files to choose between, when there is more than one.
    let versions: [WebTrackOption]
}

extension WebSessionController {
    func handleTitleTracks(_ payload: [String: WebJSON]?) async throws -> WebTitleTracks? {
        let fields = try Self.requireObject(payload, allowed: ["itemID", "browseFileID", "fileID"])
        let itemID = try Self.stringField(fields, "itemID")
        guard let model = titleModels[itemID], case .play(let plan) = model.playResolution,
              let scope = await scope() else { return nil }
        if fields["browseFileID"] != nil {
            let file = try Self.stringField(fields, "browseFileID")
            guard let watch = trackWatches[itemID], let version = watch.versions.first(where: { $0.rawFileID == file }),
                  titleSubtitleBrowser == nil else { throw WebBridgeError.invalidPayload("stale file") }
            openTitleBrowser(watch: watch, version: version, scope: scope)
            return nil
        }
        let client = HomeClient()
        async let effective = try? client.effectiveSettings(scope)
        let watch = try await client.watchState(itemID: plan.targetEpisodeID, scope: scope)
        let picked = fields["fileID"]?.stringValue.flatMap { id in watch.versions.first { $0.rawFileID == id } }
        let recommended = watch.recommendedVersion(quality: await effective?.preferredQuality)
        guard let version = picked ?? recommended, let fileID = version.fileID, fileID > 0 else { return nil }
        let file = version.rawFileID
        let stored = try? await SubtitleBrowseClient().storedSubtitles(mediaFileID: file, scope: scope)
        guard titleModels[itemID] === model, case .play(let current) = model.playResolution,
              current.targetEpisodeID == plan.targetEpisodeID else { return nil }
        trackWatches[itemID] = watch
        var subtitles = version.subtitles.enumerated().map { index, track in
            WebTrackOption(id: "source:\(index)", label: track.label.isEmpty
                ? L10n.string("Track {number}", arguments: ["number": String(index + 1)]) : track.label)
        }
        subtitles += (stored ?? []).filter { $0.mediaFileID == file }.map(WebTrackOption.init(stored:))
        let audio = version.audioTracks.enumerated().map { PlayerSession.audioTrackName($1, index: $0) }
        return WebTitleTracks(
            fileID: file,
            video: [VideoResolutionName.displayName(for: version.resolution), version.codecVideo.uppercased()]
                .filter { !$0.isEmpty }.joined(separator: " · "),
            audio: audio.isEmpty && !version.codecAudio.isEmpty ? [version.codecAudio.uppercased()] : audio,
            audioIndex: EpisodeAudioStore(container: modelContext.container, scope: scope, watch: watch)?.load(version)
                ?? version.effectiveAudioTrackIndex ?? version.audioTracks.firstIndex(where: \.isDefault) ?? 0,
            subtitles: subtitles,
            versions: Self.versionOptions(watch.startingVersions))
    }

    static func versionOptions(_ versions: [PlayableVersion]) -> [WebTrackOption] {
        guard versions.count > 1 else { return [] }
        return versions.map { version in
            WebTrackOption(id: version.rawFileID, label: [
                version.editionName, version.label, version.isHDR ? "HDR" : ""
            ].filter { !$0.isEmpty }.joined(separator: " · "))
        }
    }

    func trackChoice(_ fields: [String: WebJSON], itemID: String) throws -> TitleTrackChoice? {
        guard fields["fileID"] != nil else { return nil }
        let file = try Self.stringField(fields, "fileID")
        guard let version = trackWatches[itemID]?.versions.first(where: { $0.rawFileID == file }),
              let fileID = version.fileID else { return nil }
        var audio: Int?
        if fields["audio"] != nil {
            let value = try Self.stringField(fields, "audio")
            guard let index = Int(value), version.audioTracks.indices.contains(index) else {
                throw WebBridgeError.invalidPayload("invalid audio track")
            }
            audio = index
        }
        var subtitle: TitleTrackChoice.Subtitle?
        if fields["subtitle"] != nil {
            let value = try Self.stringField(fields, "subtitle")
            if value == "off" {
                subtitle = .off
            } else if value.hasPrefix("source:"), let index = Int(value.dropFirst(7)),
                      version.subtitles.indices.contains(index) {
                subtitle = .scanned(version.subtitles[index])
            } else if value.hasPrefix("stored:"), value.count > 7 {
                subtitle = .stored(String(value.dropFirst(7)))
            } else {
                throw WebBridgeError.invalidPayload("invalid subtitle track")
            }
        }
        return TitleTrackChoice(
            fileID: fileID, audio: audio, subtitle: subtitle, pinsFile: fields["pinsFile"]?.boolValue() == true)
    }

    func dismissTitleBrowser() {
        titleSubtitleBrowser?.dismiss()
        titleSubtitleBrowser = nil
    }

    private func openTitleBrowser(watch: WatchState, version: PlayableVersion, scope: ProfileScope) {
        let file = version.rawFileID
        let actor = TitleSubtitleBrowser(scope: scope, file: file)
        let identity = SubtitleMediaIdentity.from(watch: watch, mediaFileID: file,
                                                  fallbackPath: version.filePath, container: version.container)
        let browser = SubtitleBrowseModel(identity: identity, actor: actor, model: nil, memoryScope: scope,
            defaultLanguage: .preferredDefault(profilePreference: watch.effectiveSubtitleLanguage))
        actor.didAdd = { [weak self, weak browser] stored in
            guard let self, let browser, self.titleSubtitleBrowser === browser else { return }
            self.dismissTitleBrowser()
            self.emitEvent(WebBridgeEvents.titleSubtitleAdded, AddedSubtitle(fileID: file, track: WebTrackOption(stored: stored)))
        }
        titleSubtitleBrowser = browser
        browser.prepare()
    }

    private struct AddedSubtitle: Encodable {
        let fileID: String
        let track: WebTrackOption
    }
}
