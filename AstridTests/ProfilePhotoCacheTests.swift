import Foundation
import Testing

@testable import Astrid

struct ProfilePhotoCacheTests {
    @Test
    func anUnversionedPhotoSurvivesAnOutageButNotAnExplicitRemoval() async throws {
        let pixel = try #require(Data(base64Encoded:
            "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII="))
        let stub = SiloStubHost([
            SiloStubResponse(status: 200, headers: ["Content-Type": "image/png"], body: pixel),
            SiloStubResponse(transportError: URLError(.notConnectedToInternet)),
            SiloStubResponse(status: 404),
            SiloStubResponse(transportError: URLError(.notConnectedToInternet))
        ])
        let root = URL.temporaryDirectory.appending(path: UUID().uuidString)
        let session = SiloStubProtocol.session()
        defer {
            session.invalidateAndCancel()
            stub.tearDown()
            try? FileManager.default.removeItem(at: root)
        }
        let url = stub.baseURL.appending(path: "profile-avatars/farm-cow.png")
        let cache = ProfilePhotoCache(server: stub.baseURL, root: root, session: session)
        let bytes = try #require(await cache.photo(url))
        #expect(await cache.photo(url) == bytes)
        #expect(await cache.photo(url) == nil)
        #expect(await cache.photo(url) == nil)
    }

    @Test
    func onlyCurrentThumbnailsSurviveAcrossLaunches() async throws {
        let pixel = try #require(Data(base64Encoded:
            "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII="))
        let stub = SiloStubHost([
            SiloStubResponse(status: 200, headers: ["Content-Type": "image/png"], body: pixel),
            SiloStubResponse(transportError: URLError(.notConnectedToInternet))
        ])
        let root = URL.temporaryDirectory.appending(path: UUID().uuidString)
        let session = SiloStubProtocol.session()
        defer {
            session.invalidateAndCancel()
            stub.tearDown()
            try? FileManager.default.removeItem(at: root)
        }
        let original = stub.baseURL.appending(path: "profile-avatars/user/profile/one/w256.webp")
        let replacement = stub.baseURL.appending(path: "profile-avatars/user/profile/two/w256.webp")
        let cache = ProfilePhotoCache(server: stub.baseURL, root: root, session: session)
        let bytes = try #require(await cache.photo(original))
        let reopened = ProfilePhotoCache(server: stub.baseURL, root: root, session: session)
        await reopened.retain([original])
        #expect(await reopened.photo(original) == bytes)
        #expect(stub.captured.count == 1)
        await reopened.retain([replacement])
        #expect(await reopened.photo(replacement) == nil)
        #expect(await reopened.photo(original) == nil)
        #expect(stub.captured.count == 3)
    }
}

extension ProfilePhotoCacheTests {
    @Test
    func revisionSurvivesSignatureRotationAndOfflineRestoreWithoutPersistingTheQuery() async throws {
        let pixel = try #require(Data(base64Encoded:
            "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII="))
        let stub = SiloStubHost([SiloStubResponse(status: 200, headers: ["Content-Type": "image/png"], body: pixel)])
        let root = URL.temporaryDirectory.appending(path: UUID().uuidString)
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer {
            defaults.removePersistentDomain(forName: suite)
            stub.tearDown()
            try? FileManager.default.removeItem(at: root)
        }
        let path = "/api/v2/profile-avatars/farm-cow.5d41402abc4b2a76b9719d911017c592.png"
        let signed = path + "?exp=1&sig=private"
        let json = #"{"id":"p","name":"Laura","avatar_url":"\#(signed)","avatar_source":"preset"}"#
        let profile = try JSONDecoder().decode(AccountProfile.self, from: Data(json.utf8))
        let store = RememberedProfileStore(defaults: defaults)
        store.save(profile, forServerKey: "silo")
        let remembered = try #require(store.profile(forServerKey: "silo")?.resolvedProfilePhotoURL(against: stub.baseURL))
        #expect(remembered.query == nil)
        let original = try #require(profile.resolvedProfilePhotoURL(against: stub.baseURL))
        let rotated = try #require(URL(string: stub.baseURL.absoluteString + path + "?exp=2&sig=new"))
        let cache = ProfilePhotoCache(server: stub.baseURL, root: root, session: SiloStubProtocol.session())
        let bytes = try #require(await cache.photo(original))
        let reopened = ProfilePhotoCache(server: stub.baseURL, root: root, session: SiloStubProtocol.session())
        await reopened.retain([rotated])
        #expect(await reopened.photo(rotated) == bytes)
        #expect(await reopened.photo(remembered) == bytes)
        #expect(stub.captured.count == 1)
        let body = try JSONSerialization.data(withJSONObject: ["items": [["avatar_url": signed, "image_url": signed]]])
        let text = try #require(SiloRedactor.body(body, contentType: "application/json", inRequest: false).text)
        #expect(!text.contains("exp="))
        #expect(!text.contains("private"))
    }

    @Test
    func onlyUploadedPhotosCanUseDirectStorage() throws {
        let base = try #require(URL(string: "https://example.com/silo"))
        let storage = "https://s3.example.test/avatars/1/p-owner/256.jpg"
        #expect(AccountProfile.resolvedPhoto(storage, source: "upload", against: base)?.absoluteString == storage)
        #expect(AccountProfile.resolvedPhoto(storage, source: "preset", against: base) == nil)
    }
}
