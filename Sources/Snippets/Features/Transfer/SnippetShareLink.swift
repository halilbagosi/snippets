import Compression
import CryptoKit
import Foundation

/// Share links: a `SnippetArchive`, compressed into the URL itself.
///
///     https://snippets.halilbagosi.com/s/#1.<base64url(deflate(json))>
///
/// The JSON is a compact form of the archive (`Payload`), not the export
/// format: short keys, no dates, no defaults, and collections and connections
/// referred to by position instead of by UUID. A link's identities are derived
/// from the link itself, so opening the same link twice finds the snippets it
/// already imported.
///
/// The payload lives in the fragment, which browsers never send to a server,
/// so a shared snippet is not uploaded anywhere — the website's share page
/// decodes it in the visitor's browser, shows the code, and offers
/// `snippets://share#1.…` (the same payload) to import it into the app.
///
/// What a link carries is narrower than an export: no attachments, no
/// favorites or copy counts, and only the collections that were shared —
/// never the names of the sender's other collections.
enum SnippetShareLink {
    static let webBase = "https://snippets.halilbagosi.com/s/"
    static let webHost = "snippets.halilbagosi.com"
    static let webPath = "/s"
    static let appScheme = "snippets"
    /// The payload format's version, then a dot.
    static let formatVersion = 1
    static var payloadPrefix: String { "\(formatVersion)." }
    /// A link decompresses to at most this much JSON — a bomb can't do more.
    static let maxDecodedByteCount = 8 * 1024 * 1024
    /// Past this a link is impractical to paste anywhere; export instead.
    static let maxLinkLength = 1_000_000

    enum LinkError: LocalizedError, Equatable {
        case tooLarge, notAShareLink, damaged

        var errorDescription: String? {
            switch self {
            case .tooLarge: "This is too much to share as a link. Export it as a file instead."
            case .notAShareLink: "This isn't a Snippets share link."
            case .damaged: "This share link is incomplete or damaged. Ask for it to be sent again."
            }
        }
    }

    // MARK: Making links

    /// Narrows an export to what a link should carry. `sharedCollectionIDs`
    /// are the collections the user chose to share: their subtrees stay, their
    /// own parents are cut (a recipient gets them top-level), and every other
    /// collection — ones a shared snippet merely also sits in — is dropped.
    static func shareable(_ archive: SnippetArchive, sharedCollectionIDs: Set<UUID>) -> SnippetArchive {
        var children: [UUID: [UUID]] = [:]
        for record in archive.collections {
            if let parent = record.parentID { children[parent, default: []].append(record.id) }
        }
        var kept = Set<UUID>()
        var stack = Array(sharedCollectionIDs)
        while let id = stack.popLast() {
            guard kept.insert(id).inserted else { continue }
            stack += children[id] ?? []
        }

        var copy = archive
        copy.collections = archive.collections.compactMap { record in
            guard kept.contains(record.id) else { return nil }
            var record = record
            if sharedCollectionIDs.contains(record.id) { record.parentID = nil }
            record.isFavorite = false
            return record
        }
        copy.snippets = archive.snippets.map { record in
            var record = record
            record.isFavorite = false
            record.copyCount = 0
            record.media = []
            return record
        }
        return copy.sanitized()
    }

    static func url(for archive: SnippetArchive) throws -> URL {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .withoutEscapingSlashes
        let json = try encoder.encode(Payload(archive))
        guard let compressed = deflate(json) else { throw LinkError.damaged }
        let link = webBase + "#" + payloadPrefix + base64URL(compressed)
        guard link.count <= maxLinkLength else { throw LinkError.tooLarge }
        guard let url = URL(string: link) else { throw LinkError.damaged }
        return url
    }

    // MARK: Reading links

    /// A link the app should import: the website's share page (pasted, or
    /// dropped on the app) or the page's `snippets://` hand-off.
    static func isShareLink(_ url: URL) -> Bool {
        switch url.scheme?.lowercased() {
        case appScheme: return true
        case "https":
            let path = url.path()
            return url.host()?.lowercased() == webHost && (path == webPath || path.hasPrefix(webPath + "/"))
        default: return false
        }
    }

    static func archive(from url: URL) throws -> SnippetArchive {
        guard isShareLink(url) else { throw LinkError.notAShareLink }
        // `fragment` percent-decodes; base64url never needs escaping, so read
        // it raw and tolerate a client that escaped it anyway.
        let fragment = url.fragment(percentEncoded: false) ?? ""
        guard !fragment.isEmpty else { throw LinkError.notAShareLink }
        guard let dot = fragment.firstIndex(of: "."), let version = Int(fragment[..<dot]) else {
            throw LinkError.damaged
        }
        guard version <= formatVersion else { throw SnippetArchive.ReadError.newerVersion }
        guard version == formatVersion,
              let compressed = data(base64URL: String(fragment[fragment.index(after: dot)...])),
              !compressed.isEmpty
        else { throw LinkError.damaged }
        let json = try inflate(compressed)
        guard let payload = try? JSONDecoder().decode(Payload.self, from: json) else { throw LinkError.damaged }
        return payload.archive(seed: Data(SHA256.hash(data: compressed)), now: .now).sanitized()
    }

    // MARK: Payload

    /// The archive as a link carries it. Optional fields are left out when
    /// empty or default; `k` (collections), `r` (connections) and `p`
    /// (parent) are indexes into the payload's own arrays.
    struct Payload: Codable, Equatable {
        var c: [CollectionEntry]?
        var s: [SnippetEntry]

        struct CollectionEntry: Codable, Equatable {
            var n: String           // name
            var h: String           // colour
            var hd: String?         // dark-mode colour
            var i: String           // icon
            var p: Int?             // parent
        }

        struct SnippetEntry: Codable, Equatable {
            var t: String                   // title
            var d: String?                  // description
            var l: String                   // language
            var x: String                   // code
            var k: [Int]?                   // collections
            var r: [Int]?                   // connections (dependencies)
            var p: [PreviewParamConfig]?    // preview configs
            var a: Int?                     // active preview config
        }

        init(_ archive: SnippetArchive) {
            let collectionIndex = Dictionary(archive.collections.enumerated().map { ($1.id, $0) },
                                             uniquingKeysWith: { first, _ in first })
            let snippetIndex = Dictionary(archive.snippets.enumerated().map { ($1.id, $0) },
                                          uniquingKeysWith: { first, _ in first })
            func nonEmpty<T>(_ array: [T]) -> [T]? { array.isEmpty ? nil : array }

            c = nonEmpty(archive.collections.map { record in
                CollectionEntry(n: record.name, h: record.colorHex, hd: record.colorHexDark, i: record.iconName,
                           p: record.parentID.flatMap { collectionIndex[$0] })
            })
            s = archive.snippets.map { record in
                SnippetEntry(t: record.title,
                        d: record.description.isEmpty ? nil : record.description,
                        l: record.language,
                        x: record.code,
                        k: nonEmpty(record.collectionIDs.compactMap { collectionIndex[$0] }),
                        r: nonEmpty(record.dependencyIDs.compactMap { snippetIndex[$0] }),
                        p: nonEmpty(record.paramConfigs),
                        a: record.activeParamConfigID.flatMap { id in record.paramConfigs.firstIndex { $0.id == id } })
            }
        }

        /// Rebuilds an archive. Identities come from `seed` (the link's hash),
        /// so the same link always yields the same ids; an index that points
        /// nowhere is dropped.
        func archive(seed: Data, now: Date) -> SnippetArchive {
            func id(_ kind: UInt8, _ index: Int) -> UUID {
                var input = seed
                input.append(kind)
                withUnsafeBytes(of: UInt64(index).littleEndian) { input.append(contentsOf: $0) }
                var bytes = Array(SHA256.hash(data: input).prefix(16))
                bytes[6] = (bytes[6] & 0x0F) | 0x40   // version 4
                bytes[8] = (bytes[8] & 0x3F) | 0x80   // RFC 4122 variant
                return NSUUID(uuidBytes: bytes) as UUID
            }
            let collectionList = c ?? []
            let collectionIDs = collectionList.indices.map { id(0, $0) }
            let snippetIDs = s.indices.map { id(1, $0) }
            func ids(_ indexes: [Int]?, in all: [UUID]) -> [UUID] {
                (indexes ?? []).compactMap { all.indices.contains($0) ? all[$0] : nil }
            }

            return SnippetArchive(
                exportedAt: now,
                appVersion: "",
                collections: collectionList.enumerated().map { index, record in
                    .init(id: collectionIDs[index], name: record.n, colorHex: record.h, colorHexDark: record.hd,
                          iconName: record.i, parentID: ids(record.p.map { [$0] }, in: collectionIDs).first,
                          isFavorite: false, createdAt: now, updatedAt: now)
                },
                snippets: s.enumerated().map { index, record in
                    let configs = record.p ?? []
                    return .init(id: snippetIDs[index], title: record.t, description: record.d ?? "",
                                 language: record.l, code: record.x, createdAt: now, updatedAt: now,
                                 isFavorite: false, copyCount: 0,
                                 collectionIDs: ids(record.k, in: collectionIDs),
                                 dependencyIDs: ids(record.r, in: snippetIDs),
                                 paramConfigs: configs,
                                 activeParamConfigID: record.a.flatMap { configs.indices.contains($0) ? configs[$0].id : nil },
                                 media: [])
                }
            )
        }
    }

    // MARK: Encoding

    /// Raw DEFLATE (RFC 1951) — what the share page's
    /// `DecompressionStream("deflate-raw")` reads.
    static func deflate(_ data: Data) -> Data? {
        guard !data.isEmpty else { return nil }
        let capacity = data.count + 64 * 1024
        var output = Data(count: capacity)
        let written = output.withUnsafeMutableBytes { dst in
            data.withUnsafeBytes { src in
                compression_encode_buffer(
                    dst.bindMemory(to: UInt8.self).baseAddress!, capacity,
                    src.bindMemory(to: UInt8.self).baseAddress!, data.count,
                    nil, COMPRESSION_ZLIB
                )
            }
        }
        guard written > 0 else { return nil }
        return output.prefix(written)
    }

    /// Fails rather than truncating: a result that fills the buffer means the
    /// payload decompresses past the cap.
    static func inflate(_ data: Data) throws -> Data {
        let capacity = maxDecodedByteCount + 1
        var output = Data(count: capacity)
        let written = output.withUnsafeMutableBytes { dst in
            data.withUnsafeBytes { src in
                compression_decode_buffer(
                    dst.bindMemory(to: UInt8.self).baseAddress!, capacity,
                    src.bindMemory(to: UInt8.self).baseAddress!, data.count,
                    nil, COMPRESSION_ZLIB
                )
            }
        }
        guard written > 0 else { throw LinkError.damaged }
        guard written <= maxDecodedByteCount else { throw LinkError.tooLarge }
        return output.prefix(written)
    }

    static func base64URL(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    static func data(base64URL string: String) -> Data? {
        var base64 = string
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        guard base64.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "+" || $0 == "/") }) else {
            return nil
        }
        base64 += String(repeating: "=", count: (4 - base64.count % 4) % 4)
        return Data(base64Encoded: base64)
    }
}
