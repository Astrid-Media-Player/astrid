//
//  MetadataImagesTests.swift
//  Astrid
//
//  The metadata editor's Images tab and the match form's provider-ID inputs:
//  reading every page of choices, slot/provider/textless filters, applying and
//  uploading an image, and sending typed provider IDs with a match search.
//

import Foundation
import Testing

@testable import Astrid

@MainActor
@Suite("Metadata images and match inputs")
struct MetadataImagesTests {
    private let base = URL(string: "http://10.10.0.2:8090")!
    private func scope() -> ProfileScope {
        ProfileScope(baseURL: base, accessToken: "token", profileID: "p-owner", profileToken: nil)
    }

    @Test
    func imageSlotsFollowTheItemKind() {
        #expect(ImageSlot.slots(forKind: "movie") == [.poster, .backdrop, .logo])
        #expect(ImageSlot.slots(forKind: "series") == [.poster, .backdrop, .logo])
        #expect(ImageSlot.slots(forKind: "season") == [.poster, .backdrop])
        #expect(ImageSlot.slots(forKind: "episode") == [.still])
    }

    @Test
    func theImagesTabReadsEveryPageAndFiltersBySlotProviderAndTextless() async {
        let stub = ImageEditStub()
        stub.imagePages = [
            ItemImagesPage(
                items: [
                    ItemImageChoice(
                        providerID: "tmdb", url: "http://img/a.jpg", originalURL: "/a.jpg",
                        type: "poster", language: "en"),
                    ItemImageChoice(
                        providerID: "tmdb", url: "http://img/b.jpg", originalURL: "/b.jpg",
                        type: "poster", language: "")
                ],
                nextCursor: "c2", current: CurrentItemImages(posterURL: "poster.jpg"),
                providerErrors: ["chain": "unavailable"]
            ),
            ItemImagesPage(
                items: [
                    ItemImageChoice(
                        providerID: "local", url: "data:image/webp;base64,AA", originalURL: "file:///p.jpg",
                        type: "poster", language: "")
                ],
                nextCursor: nil
            )
        ]
        let model = MetadataEditModel(itemID: "movie:heat", client: stub, scope: { self.scope() })
        await model.load()
        await model.loadImages()
        #expect(model.imageChoices.count == 3)
        #expect(model.imageCurrent.posterURL == "poster.jpg")
        #expect(model.imageProviderErrors["chain"] == "unavailable")
        #expect(model.visibleImageChoices.count == 3)
        model.toggleImageTextless()
        #expect(model.visibleImageChoices.count == 2)
        model.selectImageProvider("local")
        #expect(model.visibleImageChoices.map(\.providerID) == ["local"])
    }

    @Test
    func applyingAndUploadingAnImageRecordsTheSlot() async {
        let stub = ImageEditStub()
        let choice = ItemImageChoice(
            providerID: "tmdb", url: "http://img/a.jpg", originalURL: "/a.jpg", type: "poster")
        let model = MetadataEditModel(itemID: "movie:heat", client: stub, scope: { self.scope() })
        await model.load()
        let applied = await model.applyImage(choice)
        #expect(applied)
        #expect(stub.lastAppliedImage?.originalURL == "/a.jpg")
        #expect(stub.lastAppliedImage?.type == "poster")
        #expect(stub.lastAppliedImage?.providerID == "tmdb")
        #expect(model.appliedImages["poster"] == "/a.jpg")
        #expect(model.imageCurrent.posterURL == "poster-abc.jpg")

        let uploaded = await model.uploadImage(data: Data([0x89, 0x50]), filename: "pic.png", contentType: "image/png")
        #expect(uploaded)
        #expect(stub.lastUpload?.type == "poster")
        #expect(stub.lastUpload?.filename == "pic.png")
        #expect(stub.lastUpload?.contentType == "image/png")
    }

    @Test
    func matchSearchSendsTheTypedProviderIDs() async {
        let stub = ImageEditStub()
        let model = MetadataEditModel(itemID: "movie:heat", client: stub, scope: { self.scope() })
        await model.load()
        model.setMatchImdbID("tt0113277")
        model.setMatchTmdbID("")
        model.setMatchTvdbID("12345")
        model.setMatchProviderID(provider: "isbn", value: "978")
        let searched = await model.searchMatches()
        #expect(searched)
        #expect(stub.lastSearchBody?.imdbID == "tt0113277")
        #expect(stub.lastSearchBody?.tvdbID == "12345")
        #expect(stub.lastSearchBody?.providerIDs?["isbn"] == "978")
    }

    @Test
    func imageRoutesAndUploadUseTheDocumentedRequests() async throws {
        let sent = try await WireRecorder.capture { scope in
            let client = HomeClient(session: WireRecorder.session())
            _ = try? await client.itemImages(itemID: "movie:heat", cursor: nil, limit: 200, scope)
        }
        #expect(sent?.httpMethod == "GET")
        #expect(sent?.url?.path == "/api/v2/admin/items/movie:heat/images")
        let items = URLComponents(url: try #require(sent?.url), resolvingAgainstBaseURL: false)?.queryItems ?? []
        #expect(items.first(where: { $0.name == "limit" })?.value == "200")

        let upload = try await WireRecorder.capture { scope in
            let client = HomeClient(session: WireRecorder.session())
            _ = try? await client.uploadItemImage(
                itemID: "season:1",
                upload: ItemImageUpload(type: "poster", data: Data([1, 2]), filename: "a.png", contentType: "image/png"),
                scope
            )
        }
        #expect(upload?.httpMethod == "POST")
        #expect(upload?.url?.path == "/api/v2/admin/items/season:1/images/upload")
        #expect(upload?.value(forHTTPHeaderField: "Content-Type")?.hasPrefix("multipart/form-data") == true)
    }
}

/// A metadata client answering the image and match routes for the tests.
private final class ImageEditStub: MetadataEditClientProtocol, @unchecked Sendable {
    var imagePages: [ItemImagesPage] = []
    private var imagePageIndex = 0
    var lastAppliedImage: ApplyItemImageBody?
    var lastUpload: ItemImageUpload?
    var lastSearchBody: ItemMatchSearchBody?

    private var current = MetadataAdminDetail(testKind: "movie", title: "Heat", year: 1995)

    func adminCapabilities(_ scope: ProfileScope) async throws -> AdminCatalogCapabilities {
        AdminCatalogCapabilities(allowed: true, state: "available", itemMatchHints: true, itemMetadataReset: true)
    }
    func updateMetadata(itemID: String, body: MetadataEditBody, _ scope: ProfileScope) async throws -> MetadataAdminDetail {
        current
    }
    func refreshMetadata(itemID: String, body: MetadataRefreshBody, _ scope: ProfileScope) async throws -> AdminJob {
        AdminJob(id: "job-1", kind: "refresh_metadata", state: "queued", terminal: false, progress: nil)
    }
    func matchHints(itemID: String, libraryID: String?, _ scope: ProfileScope) async throws -> ItemMatchHints {
        ItemMatchHints(title: "", year: 1995, providerIDs: ["tmdb": "949"])
    }
    func searchMatches(itemID: String, body: ItemMatchSearchBody, _ scope: ProfileScope) async throws -> MatchCandidates {
        lastSearchBody = body
        return MatchCandidates(candidates: [], truncated: false)
    }
    func applyMatch(itemID: String, body: ApplyMatchBody, _ scope: ProfileScope) async throws -> AppliedMatch {
        AppliedMatch(contentID: itemID, updated: true)
    }
    func metadataDetail(itemID: String, _ scope: ProfileScope) async throws -> MetadataAdminDetail { current }
    func itemImages(
        itemID: String, cursor: String?, limit: Int, _ scope: ProfileScope
    ) async throws -> ItemImagesPage {
        if imagePageIndex < imagePages.count {
            let page = imagePages[imagePageIndex]
            imagePageIndex += 1
            return page
        }
        return ItemImagesPage(items: [])
    }
    func applyItemImage(
        itemID: String, body: ApplyItemImageBody, _ scope: ProfileScope
    ) async throws -> AppliedItemImage {
        lastAppliedImage = body
        return AppliedItemImage(contentID: itemID, storedPath: "poster-abc.jpg", thumbhash: "hash")
    }
    func uploadItemImage(
        itemID: String, upload: ItemImageUpload, _ scope: ProfileScope
    ) async throws -> AppliedItemImage {
        lastUpload = upload
        return AppliedItemImage(contentID: itemID, storedPath: "upload-abc.png", thumbhash: "hash2")
    }
}
