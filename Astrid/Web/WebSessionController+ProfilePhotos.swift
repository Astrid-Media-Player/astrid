import Foundation

extension WebSessionController {
    /// React can request only a profile already in this household. It cannot
    /// choose a network address or a file to read.
    func handleProfilePhoto(_ payload: [String: WebJSON]?) async throws -> WebJSON {
        let fields = try Self.requireObject(payload, allowed: ["profileID"])
        let id = try Self.stringField(fields, "profileID")
        guard let model = profileModel,
              let url = model.profiles.first(where: { $0.id == id })?.resolvedProfilePhotoURL(against: model.baseURL),
              let data = await model.photoCache.photo(url),
              profileModel === model,
              model.profiles.first(where: { $0.id == id })?.resolvedProfilePhotoURL(against: model.baseURL) == url
        else { return .null }
        return .string("data:image/png;base64," + data.base64EncodedString())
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
