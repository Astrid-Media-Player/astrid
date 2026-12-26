import Foundation

/// One preset profile photo from `getAvatarCatalog` (the API's `AvatarPreset`).
nonisolated struct ProfilePhotoPreset: Decodable, Equatable, Sendable, Identifiable {
    /// Stable preset ID, saved on a profile as `preset:<id>`.
    let id: String
    let label: String
    private let legacyURL: String
    private let imageURL: String?

    var url: String { imageURL ?? legacyURL }

    private enum CodingKeys: String, CodingKey {
        case id, label
        case legacyURL = "url"
        case imageURL = "image_url"
    }

    init(id: String, label: String, url: String, imageURL: String? = nil) {
        self.id = id
        self.label = label
        legacyURL = url
        self.imageURL = imageURL
    }
}

/// One category of preset profile photos (the API's `AvatarCategory`).
nonisolated struct ProfilePhotoCategory: Decodable, Equatable, Sendable, Identifiable {
    let id: String
    let label: String
    let presets: [ProfilePhotoPreset]
}

/// `getAvatarCatalog`: the preset profile photos grouped by category.
nonisolated struct ProfilePhotoCatalog: Decodable, Equatable, Sendable {
    let categories: [ProfilePhotoCategory]

    /// Only call once the server has advertised `farm_avatars_supported`.
    static func read(_ catalog: @Sendable () async throws -> Self) async throws -> Self {
        do {
            return try await catalog()
        } catch SiloAPIError.problem(let problem) where problem.status == 404 {
            return legacy
        } catch SiloAPIError.malformedProblem(statusCode: 404) {
            return legacy
        }
    }

    /// Original 40 presets supported before Silo added getAvatarCatalog
    /// (Silo b05789f7). Use the published static image paths for these IDs.
    private static var legacy: Self {
        Self(categories: [
            category("animals", L10n.string("Animals"), [
                ("cow", L10n.string("Cow")),
                ("hen", L10n.string("Hen")),
                ("pig", L10n.string("Pig")),
                ("sheep", L10n.string("Sheep")),
                ("horse", L10n.string("Horse")),
                ("sheepdog", L10n.string("Sheepdog")),
                ("cat", L10n.string("Barn cat")),
                ("duck", L10n.string("Duck")),
                ("goat", L10n.string("Goat")),
                ("donkey", L10n.string("Donkey")),
                ("rabbit", L10n.string("Rabbit")),
                ("alpaca", L10n.string("Alpaca"))
            ]),
            category("farmers", L10n.string("Farmers"), [
                ("bea", L10n.string("Bea with a red headband")),
                ("otis", L10n.string("Otis with a white mustache")),
                ("june", L10n.string("June in a straw hat")),
                ("kit", L10n.string("Kit in a teal beanie")),
                ("dev", L10n.string("Dev in a purple turban")),
                ("rosa", L10n.string("Rosa with red glasses")),
                ("max", L10n.string("Max with red curls")),
                ("malik", L10n.string("Malik with locs")),
                ("hana", L10n.string("Hana in a yellow visor")),
                ("samir", L10n.string("Samir with a gray beard")),
                ("lou", L10n.string("Lou with green glasses")),
                ("amina", L10n.string("Amina in an orange hijab")),
                ("tala", L10n.string("Tala with a braid")),
                ("luis", L10n.string("Luis in a cowboy hat")),
                ("mei", L10n.string("Mei with silver hair")),
                ("arun", L10n.string("Arun in a blue cap"))
            ]),
            category("harvest", L10n.string("Harvest"), [
                ("corn", L10n.string("Corn")),
                ("pumpkin", L10n.string("Pumpkin")),
                ("apple", L10n.string("Apple")),
                ("carrot", L10n.string("Carrot"))
            ]),
            category("buildings", L10n.string("Buildings"), [
                ("barn", L10n.string("Barn")),
                ("silo", L10n.string("Grain silo")),
                ("windmill", L10n.string("Windmill")),
                ("farmhouse", L10n.string("Farmhouse"))
            ]),
            category("machines", L10n.string("Machines"), [
                ("tractor", L10n.string("Tractor")),
                ("harvester", L10n.string("Combine harvester")),
                ("pickup", L10n.string("Pickup truck")),
                ("loader", L10n.string("Skid-steer loader"))
            ])
        ])
    }

    private static func category(_ id: String, _ label: String, _ icons: [(String, String)]) -> ProfilePhotoCategory {
        ProfilePhotoCategory(id: id, label: label, presets: icons.map { icon, name in
            let presetID = "farm-\(icon)"
            return ProfilePhotoPreset(id: presetID, label: name, url: "/profile-avatars/\(presetID).png")
        })
    }
}
