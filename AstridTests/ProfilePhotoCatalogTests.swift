import Foundation
import Testing

@testable import Astrid

struct ProfilePhotoCatalogTests {
    @Test
    func signedUrlsTakePrecedenceWithLegacyFallbackForOlderServers() throws {
        // The legacy preset is from get_avatar_catalog_ok.json at Silo f4dd217.
        // The signed URL is the example in the AvatarPreset OpenAPI schema.
        let data = Data(#"""
        {
          "categories": [{
            "id": "animals",
            "label": "Animals",
            "presets": [
              {
                "id": "farm-cow",
                "label": "Cow",
                "url": "/profile-avatars/farm-cow.png",
                "image_url": "/api/v2/profile-avatars/farm-cow.5d41402abc4b2a76b9719d911017c592.png?exp=1767225600&sig=abc"
              },
              {
                "id": "farm-hen",
                "label": "Hen",
                "url": "/profile-avatars/farm-hen.png"
              }
            ]
          }]
        }
        """#.utf8)
        let catalog = try JSONDecoder().decode(ProfilePhotoCatalog.self, from: data)
        let presets = try #require(catalog.categories.first?.presets)
        let signedURL = "/api/v2/profile-avatars/farm-cow.5d41402abc4b2a76b9719d911017c592.png?exp=1767225600&sig=abc"
        #expect(presets.map(\.id) == ["farm-cow", "farm-hen"])
        #expect(presets.map(\.url) == [signedURL, "/profile-avatars/farm-hen.png"])
    }
}
