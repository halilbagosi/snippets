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

    /// What a recipient sees, independent of ids and dates: each snippet's
    /// content, the collections it's in and the snippets it's connected to.
    private struct Seen: Equatable {
        var title, description, language, code: String
        var collections: [String]
        var connections: [String]
    }

    private func seen(_ archive: SnippetArchive) -> [Seen] {
        let names = Dictionary(uniqueKeysWithValues: archive.collections.map { ($0.id, $0.name) })
        let titles = Dictionary(uniqueKeysWithValues: archive.snippets.map { ($0.id, $0.title) })
        return archive.snippets.map {
            Seen(title: $0.title, description: $0.description, language: $0.language, code: $0.code,
                 collections: $0.collectionIDs.compactMap { names[$0] },
                 connections: $0.dependencyIDs.compactMap { titles[$0] })
        }
    }

    func test_link_roundTripsThroughTheWebURLAndTheAppScheme() throws {
        let web = collection("Web")
        let helper = snippet("helper")
        let original = archive([web], [snippet("A", collections: [web.id], dependencies: [helper.id]), helper])
        let url = try SnippetShareLink.url(for: original)
        XCTAssertTrue(url.absoluteString.hasPrefix("https://snippets.halilbagosi.com/s/#1."))
        XCTAssertNil(url.query, "the payload must stay in the fragment, which never reaches a server")
        let decoded = try SnippetShareLink.archive(from: url)
        XCTAssertEqual(seen(decoded), seen(original))
        XCTAssertEqual(decoded.collections.map(\.name), ["Web"])

        let handOff = try XCTUnwrap(URL(string: "snippets://share#" + url.fragment!))
        let handedOff = try SnippetShareLink.archive(from: handOff)
        XCTAssertEqual(seen(handedOff), seen(decoded))
        XCTAssertEqual(handedOff.snippets.map(\.id), decoded.snippets.map(\.id))
    }

    func test_link_keepsSubcollectionsAndPreviewConfigs() throws {
        let top = collection("Shaders")
        let child = collection("Noise", parent: top.id)
        var a = snippet("A", collections: [child.id])
        let config = PreviewParamConfig(id: UUID(), name: "Warm", values: [:], isDefault: false)
        a.paramConfigs = [config]
        a.activeParamConfigID = config.id
        let decoded = try SnippetShareLink.archive(from: SnippetShareLink.url(for: archive([top, child], [a])))
        let decodedTop = try XCTUnwrap(decoded.collections.first { $0.name == "Shaders" })
        XCTAssertEqual(decoded.collections.first { $0.name == "Noise" }?.parentID, decodedTop.id)
        XCTAssertEqual(decoded.snippets.first?.paramConfigs.map(\.name), ["Warm"])
        XCTAssertEqual(decoded.snippets.first?.activeParamConfigID, config.id)
    }

    func test_sameLink_givesTheSameIdentities_soReopeningItFindsTheImport() throws {
        let url = try SnippetShareLink.url(for: archive([collection("Web")], [snippet("A"), snippet("B")]))
        let first = try SnippetShareLink.archive(from: url)
        let second = try SnippetShareLink.archive(from: url)
        XCTAssertEqual(first.snippets.map(\.id), second.snippets.map(\.id))
        XCTAssertEqual(first.collections.map(\.id), second.collections.map(\.id))
        XCTAssertEqual(Set(first.snippets.map(\.id)).count, 2)

        let other = try SnippetShareLink.archive(from: SnippetShareLink.url(for: archive([], [snippet("C")])))
        XCTAssertTrue(Set(other.snippets.map(\.id)).isDisjoint(with: first.snippets.map(\.id)))
    }

    func test_link_isMuchShorterThanTheExportFormat() throws {
        let web = collection("Web")
        let snippets = (0..<4).map { snippet("Snippet \($0)", collections: [web.id]) }
        let original = archive([web], snippets)
        let exportSized = try SnippetShareLink.deflate(original.encoded(pretty: false))!.count
        let url = try SnippetShareLink.url(for: original)
        let payload = try XCTUnwrap(SnippetShareLink.data(base64URL: String(url.fragment!.dropFirst(2))))
        XCTAssertLessThan(payload.count, exportSized / 2)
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
        XCTAssertTrue(SnippetShareLink.isShareLink(URL(string: "https://snippets.halilbagosi.com/s/#1.x")!))
        XCTAssertTrue(SnippetShareLink.isShareLink(URL(string: "https://snippets.halilbagosi.com/s#1.x")!))
        XCTAssertTrue(SnippetShareLink.isShareLink(URL(string: "snippets://share#1.x")!))
        XCTAssertFalse(SnippetShareLink.isShareLink(URL(string: "https://snippets.halilbagosi.com/support/#1.x")!))
        XCTAssertFalse(SnippetShareLink.isShareLink(URL(string: "https://snippets.halilbagosi.com/swift/#1.x")!))
        XCTAssertFalse(SnippetShareLink.isShareLink(URL(string: "https://evil.example/s/#1.x")!))
        XCTAssertFalse(SnippetShareLink.isShareLink(URL(fileURLWithPath: "/tmp/a.snippets")))
    }

    func test_brokenLinks_failCleanly() {
        func error(_ link: String) -> SnippetShareLink.LinkError? {
            do { _ = try SnippetShareLink.archive(from: URL(string: link)!); return nil } catch {
                return error as? SnippetShareLink.LinkError
            }
        }
        let base = "https://snippets.halilbagosi.com/s/"
        XCTAssertEqual(error(base), .notAShareLink)
        XCTAssertEqual(error(base + "#v1.abc"), .damaged)
        XCTAssertEqual(error(base + "#1.@@@@"), .damaged)
        XCTAssertEqual(error(base + "#1.AAAA"), .damaged)
        // Valid DEFLATE of something that isn't a payload.
        let notJSON = SnippetShareLink.base64URL(SnippetShareLink.deflate(Data("hello".utf8))!)
        XCTAssertEqual(error(base + "#1." + notJSON), .damaged)
        XCTAssertEqual(error("https://example.com/s/#1." + notJSON), .notAShareLink)
    }

    func test_linkFromANewerFormat_saysSo() {
        XCTAssertThrowsError(try SnippetShareLink.archive(from: URL(string: "https://snippets.halilbagosi.com/s/#2.AAAA")!)) {
            XCTAssertEqual($0 as? SnippetArchive.ReadError, .newerVersion)
        }
    }

    func test_indexesThatPointNowhere_areDropped() throws {
        let json = Data(##"{"c":[{"n":"Web","h":"#FFF","i":"folder","p":7}],"s":[{"t":"A","l":"JavaScript","x":"a","k":[0,5,-1],"r":[3],"a":2}]}"##.utf8)
        let link = "https://snippets.halilbagosi.com/s/#1." + SnippetShareLink.base64URL(SnippetShareLink.deflate(json)!)
        let decoded = try SnippetShareLink.archive(from: URL(string: link)!)
        XCTAssertNil(decoded.collections.first?.parentID)
        XCTAssertEqual(decoded.snippets.first?.collectionIDs, decoded.collections.map(\.id))
        XCTAssertEqual(decoded.snippets.first?.dependencyIDs, [])
        XCTAssertNil(decoded.snippets.first?.activeParamConfigID)
    }

    func test_truncatedLink_isDamaged() throws {
        let url = try SnippetShareLink.url(for: archive([], [snippet("A")]))
        let cut = String(url.absoluteString.dropLast(12))
        XCTAssertThrowsError(try SnippetShareLink.archive(from: URL(string: cut)!))
    }

    func test_decompressionBomb_isRefused() {
        let bomb = SnippetShareLink.deflate(Data(count: SnippetShareLink.maxDecodedByteCount + 1))!
        let link = "https://snippets.halilbagosi.com/s/#1." + SnippetShareLink.base64URL(bomb)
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
        // And the connection survives the link.
        let decoded = try SnippetShareLink.archive(from: SnippetShareLink.url(for: archive))
        XCTAssertEqual(decoded.snippets.map(\.code), archive.snippets.map(\.code))
        let decodedHelper = try XCTUnwrap(decoded.snippets.first { $0.title == "quad.vert" })
        XCTAssertEqual(decoded.snippets.first { $0.title == "main.js" }?.dependencyIDs, [decodedHelper.id])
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
