import Foundation

extension WebSessionController {
    /// React can request only a profile already in this household. It cannot
    /// choose a network address or a file to read.
    func handleProfilePhoto(_ payload: [String: WebJSON]?) async throws -> WebJSON {
        let fields = try Self.requireObject(payload, allowed: ["profileID"])
        let id = try Self.stringField(fields, "profileID")
        guard let model = profileModel,
              let url = model.profiles.first(where: { $0.id == id })?.resolvedProfilePhotoURL(against: model.baseURL)
        else { return .null }
        let bytes: Data?
        switch await model.photoCache.load(url) {
        case .photo(let data):
            bytes = data
        case .expiredPreset:
            // A rolling upgrade can change the revision as well as the signature.
            // Read only the replacement URL, without changing selection or PIN state.
            guard profileModel === model, let credentials = await model.credentials(),
                  let list = try? await model.client.profiles(credentials), profileModel === model,
                  let fresh = list.profiles.first(where: { $0.id == id })?.resolvedProfilePhotoURL(against: model.baseURL),
                  fresh != url else { return .null }
            bytes = await model.photoCache.photo(fresh)
        }
        guard let data = bytes, profileModel === model,
              model.profiles.first(where: { $0.id == id })?.resolvedProfilePhotoURL(against: model.baseURL) == url
        else { return .null }
        return .string("data:image/png;base64," + data.base64EncodedString())
    }

    /// Match by catalog ID so the replacement may have a different revision.
    func refreshedPresetURL(for failed: URL) async -> URL? {
        guard let model = profileModel, ArtworkURLResolver.isSignedPreset(failed) else { return nil }
        let pickerPresets = model.profilePhotoCatalog?.categories.flatMap(\.presets) ?? []
        let settingsPresets = preferencesModel?.profilePhotoCatalog?.categories.flatMap(\.presets) ?? []
        let preset = (pickerPresets + settingsPresets).first {
            ArtworkURLResolver.profilePhotoURL($0.url, against: model.baseURL) == failed
        }
        // Another image may already have refreshed the whole catalog while
        // this request was in flight. Only reuse a URL supplied by the server.
        if preset == nil {
            let id = failed.lastPathComponent.split(separator: ".").first.map(String.init)
            guard let current = pickerPresets.first(where: { $0.id == id }) else { return nil }
            return ArtworkURLResolver.profilePhotoURL(current.url, against: model.baseURL)
        }
        guard let preset else { return nil }
        await model.loadProfilePhotoCatalog(force: true)
        guard profileModel === model,
              let fresh = model.profilePhotoCatalog?.categories.flatMap(\.presets).first(where: { $0.id == preset.id }),
              let url = ArtworkURLResolver.profilePhotoURL(fresh.url, against: model.baseURL),
              url != failed else { return nil }
        return url
    }

    func synchronizeProfilePhotos(_ model: ProfilePickerModel) {
        guard profileModel === model else { return }
        if let previous = rememberedProfileSnapshot() {
            if let current = model.profiles.first(where: { $0.id == previous.id }) {
                rememberedProfiles.save(current, forServerKey: rememberedProfileServerKey)
            } else {
                rememberedProfiles.remove(forServerKey: rememberedProfileServerKey)
            }
        }
        let urls = Set(model.profiles.compactMap { $0.resolvedProfilePhotoURL(against: model.baseURL) })
        Task { await model.photoCache.retain(urls) }
    }
}
