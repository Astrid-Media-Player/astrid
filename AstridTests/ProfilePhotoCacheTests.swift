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
