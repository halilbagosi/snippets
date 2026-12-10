import SwiftData
import XCTest
@testable import Snippets

final class SnippetShareLinkTests: XCTestCase {
    private let date = Date(timeIntervalSince1970: 1_800_000_000)

    private func snippet(_ title: String, id: UUID = UUID(), collections: [UUID] = [], dependencies: [UUID] = [],
                         favorite: Bool = false, copies: Int = 0) -> SnippetArchive.SnippetRecord {
        .init(id: id, title: title, description: "d", language: "JavaScript", code: "console.log('\(title)')",
              createdAt: date, updatedAt: date, isFavorite: favorite, copyCount: copies,
              collectionIDs: collections, dependencyIDs: dependencies, paramConfigs: [],
              activeParamConfigID: nil, media: [])
    }

    private func collection(_ name: String, id: UUID = UUID(), parent: UUID? = nil) -> SnippetArchive.CollectionRecord {
        .init(id: id, name: name, colorHex: "#FFFFFF", colorHexDark: nil, iconName: "folder",
              parentID: parent, isFavorite: true, createdAt: date, updatedAt: date)
    }

    private func archive(_ collections: [SnippetArchive.CollectionRecord], _ snippets: [SnippetArchive.SnippetRecord]) -> SnippetArchive {
        SnippetArchive(exportedAt: date, appVersion: "2.0", collections: collections, snippets: snippets)
    }

    // MARK: Round trip

    func test_link_roundTripsThroughTheWebURLAndTheAppScheme() throws {
        let original = archive([collection("Web")], [snippet("A"), snippet("B")])
        let url = try SnippetShareLink.url(for: original)
        XCTAssertTrue(url.absoluteString.hasPrefix("https://snippets.halilbagosi.com/share/#v1."))
        XCTAssertNil(url.query, "the payload must stay in the fragment, which never reaches a server")
        XCTAssertEqual(try SnippetShareLink.archive(from: url), original)

        let handOff = try XCTUnwrap(URL(string: "snippets://share#" + url.fragment!))
        XCTAssertEqual(try SnippetShareLink.archive(from: handOff), original)
    }

    func test_link_compressesRepetitiveCode() throws {
        var big = snippet("Big")
        big.code = String(repeating: "const value = compute(input);\n", count: 2_000)
        let url = try SnippetShareLink.url(for: archive([], [big]))
        XCTAssertLessThan(url.absoluteString.count, big.code.count / 10)
    }

    func test_link_tooLongToShare_isRefused() {
        var noise = snippet("Noise")
        noise.code = (0..<120_000).map { _ in UUID().uuidString }.joined()
        XCTAssertThrowsError(try SnippetShareLink.url(for: archive([], [noise]))) {
            XCTAssertEqual($0 as? SnippetShareLink.LinkError, .tooLarge)
        }
    }

    // MARK: Reading

    func test_isShareLink_acceptsOnlyTheSharePageAndTheAppScheme() {
        XCTAssertTrue(SnippetShareLink.isShareLink(URL(string: "https://snippets.halilbagosi.com/share/#v1.x")!))
        XCTAssertTrue(SnippetShareLink.isShareLink(URL(string: "snippets://share#v1.x")!))
        XCTAssertFalse(SnippetShareLink.isShareLink(URL(string: "https://snippets.halilbagosi.com/support/#v1.x")!))
        XCTAssertFalse(SnippetShareLink.isShareLink(URL(string: "https://evil.example/share/#v1.x")!))
        XCTAssertFalse(SnippetShareLink.isShareLink(URL(fileURLWithPath: "/tmp/a.snippets")))
    }

    func test_brokenLinks_failCleanly() {
        func error(_ link: String) -> SnippetShareLink.LinkError? {
            do { _ = try SnippetShareLink.archive(from: URL(string: link)!); return nil } catch {
                return error as? SnippetShareLink.LinkError
            }
        }
        XCTAssertEqual(error("https://snippets.halilbagosi.com/share/"), .notAShareLink)
        XCTAssertEqual(error("https://snippets.halilbagosi.com/share/#v9.abc"), .damaged)
        XCTAssertEqual(error("https://snippets.halilbagosi.com/share/#v1.@@@@"), .damaged)
        XCTAssertEqual(error("https://snippets.halilbagosi.com/share/#v1.AAAA"), .damaged)
        // Valid DEFLATE of something that isn't an archive.
        let notJSON = SnippetShareLink.base64URL(SnippetShareLink.deflate(Data("hello".utf8))!)
        XCTAssertEqual(error("https://snippets.halilbagosi.com/share/#v1." + notJSON), .damaged)
        XCTAssertEqual(error("https://example.com/share/#v1." + notJSON), .notAShareLink)
    }

    func test_truncatedLink_isDamaged() throws {
        let url = try SnippetShareLink.url(for: archive([], [snippet("A")]))
        let cut = String(url.absoluteString.dropLast(12))
        XCTAssertThrowsError(try SnippetShareLink.archive(from: URL(string: cut)!))
    }

    func test_decompressionBomb_isRefused() {
        let bomb = SnippetShareLink.deflate(Data(count: SnippetShareLink.maxDecodedByteCount + 1))!
        let link = "https://snippets.halilbagosi.com/share/#v1." + SnippetShareLink.base64URL(bomb)
        XCTAssertThrowsError(try SnippetShareLink.archive(from: URL(string: link)!)) {
            XCTAssertEqual($0 as? SnippetShareLink.LinkError, .tooLarge)
        }
    }

    // MARK: What a link carries

    func test_shareable_keepsOnlySharedSubtreesAndDropsPersonalBookkeeping() {
        let parent = collection("Work")
        let shared = collection("Shaders", parent: parent.id)
        let child = collection("Noise", parent: shared.id)
        let unrelated = collection("Clients")
        let a = snippet("A", collections: [shared.id, unrelated.id], favorite: true, copies: 9)
        let b = snippet("B", collections: [child.id])
        let result = SnippetShareLink.shareable(archive([parent, shared, child, unrelated], [a, b]),
                                                sharedCollectionIDs: [shared.id])

        XCTAssertEqual(Set(result.collections.map(\.name)), ["Shaders", "Noise"])
        XCTAssertNil(result.collections.first { $0.id == shared.id }?.parentID, "a shared collection arrives top-level")
        XCTAssertEqual(result.collections.first { $0.id == child.id }?.parentID, shared.id)
        XCTAssertFalse(result.collections.contains { $0.isFavorite })
        let sharedA = result.snippets.first { $0.id == a.id }!
        XCTAssertEqual(sharedA.collectionIDs, [shared.id], "the sender's other collections stay private")
        XCTAssertFalse(sharedA.isFavorite)
        XCTAssertEqual(sharedA.copyCount, 0)
    }

    func test_shareable_snippetsOnly_carriesNoCollections() {
        let work = collection("Work")
        let result = SnippetShareLink.shareable(archive([work], [snippet("A", collections: [work.id])]),
                                                sharedCollectionIDs: [])
        XCTAssertTrue(result.collections.isEmpty)
        XCTAssertEqual(result.snippets.first?.collectionIDs, [])
    }

    // MARK: Messages

    @MainActor
    func test_messages() {
        XCTAssertEqual(SnippetTransferController.importConfirmationTitle(snippetCount: 2, collectionCount: 0, fileName: nil),
                       "Import 2 snippets from a share link?")
        XCTAssertEqual(SnippetTransferController.shareMessage(snippetCount: 1, collectionCount: 0, leftOutAttachments: false),
                       "Share link copied · 1 snippet")
        XCTAssertEqual(SnippetTransferController.shareMessage(snippetCount: 4, collectionCount: 2, leftOutAttachments: true),
                       "Share link copied · 4 snippets in 2 collections · attachments not included")
    }
}

/// The selection → archive step against real models.
@MainActor
final class SnippetShareArchiveTests: XCTestCase {
    private var container: ModelContainer!
    private var context: ModelContext { container.mainContext }

    override func setUp() async throws {
        container = try ModelContainer(
            for: Snippet.self, MediaItem.self, SnippetCollection.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
    }

    override func tearDown() async throws { container = nil }

    func test_sharingASnippet_bringsItsConnectionsButNotItsCollections() throws {
        let secret = SnippetCollection(name: "Client X")
        let helper = Snippet(title: "quad.vert", language: "GLSL", code: "void main() { gl_Position = vec4(0); }")
        let entry = Snippet(title: "main.js", language: "JavaScript", code: "draw()", collections: [secret])
        let photo = MediaItem(fileName: "shot.png", kind: .image)
        context.insert(secret); context.insert(helper); context.insert(entry); context.insert(photo)
        entry.dependencies = [helper]
        entry.mediaItems = [photo]
        try context.save()

        let (archive, leftOut) = SnippetTransferController.shareArchive(snippets: [entry], collections: [], appVersion: "2.0")
        XCTAssertEqual(Set(archive.snippets.map(\.title)), ["main.js", "quad.vert"])
        XCTAssertEqual(archive.snippets.first { $0.title == "main.js" }?.dependencyIDs, [helper.uuid!])
        XCTAssertTrue(archive.collections.isEmpty)
        XCTAssertTrue(archive.snippets.allSatisfy { $0.media.isEmpty })
        XCTAssertTrue(leftOut)
        // And it survives the link.
        // (JSON dates keep milliseconds, so compare content, not timestamps.)
        let decoded = try SnippetShareLink.archive(from: SnippetShareLink.url(for: archive))
        XCTAssertEqual(decoded.snippets.map(\.id), archive.snippets.map(\.id))
        XCTAssertEqual(decoded.snippets.map(\.code), archive.snippets.map(\.code))
        XCTAssertEqual(decoded.snippets.map(\.dependencyIDs), archive.snippets.map(\.dependencyIDs))
    }

    func test_sharingACollection_bringsItsSubtreeTopLevel() throws {
        let parent = SnippetCollection(name: "Work")
        let shared = SnippetCollection(name: "Shaders", parent: parent)
        let child = SnippetCollection(name: "Noise", parent: shared)
        for c in [parent, shared, child] { context.insert(c) }
        let a = Snippet(title: "A", language: "GLSL", code: "a", collections: [shared])
        let b = Snippet(title: "B", language: "GLSL", code: "b", collections: [child])
        let other = Snippet(title: "Other", language: "GLSL", code: "o", collections: [parent])
        for s in [a, b, other] { context.insert(s) }
        try context.save()

        let (archive, leftOut) = SnippetTransferController.shareArchive(snippets: [], collections: [shared], appVersion: "2.0")
        XCTAssertEqual(Set(archive.snippets.map(\.title)), ["A", "B"])
        XCTAssertEqual(Set(archive.collections.map(\.name)), ["Shaders", "Noise"])
        XCTAssertNil(archive.collections.first { $0.name == "Shaders" }?.parentID)
        XCTAssertFalse(leftOut)
    }
}
