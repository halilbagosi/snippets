import Compression
import Foundation

/// Share links: a whole `SnippetArchive`, compressed into the URL itself.
///
///     https://snippets.halilbagosi.com/share/#v1.<base64url(deflate(json))>
///
/// The payload lives in the fragment, which browsers never send to a server,
/// so a shared snippet is not uploaded anywhere — the website's share page
/// decodes it in the visitor's browser, shows the code, and offers
/// `snippets://share#v1.…` (the same payload) to import it into the app.
///
/// What a link carries is narrower than an export: no attachments, no
/// favorites or copy counts, and only the collections that were shared —
/// never the names of the sender's other collections.
enum SnippetShareLink {
    static let webBase = "https://snippets.halilbagosi.com/share/"
    static let webHost = "snippets.halilbagosi.com"
    static let appScheme = "snippets"
    static let payloadPrefix = "v1."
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
        let json = try archive.encoded(pretty: false)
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
        case "https": return url.host()?.lowercased() == webHost && url.path().hasPrefix("/share")
        default: return false
        }
    }

    static func archive(from url: URL) throws -> SnippetArchive {
        guard isShareLink(url) else { throw LinkError.notAShareLink }
        // `fragment` percent-decodes; base64url never needs escaping, so read
        // it raw and tolerate a client that escaped it anyway.
        let fragment = url.fragment(percentEncoded: false) ?? ""
        guard fragment.hasPrefix(payloadPrefix) else {
            throw fragment.isEmpty ? LinkError.notAShareLink : LinkError.damaged
        }
        guard let compressed = data(base64URL: String(fragment.dropFirst(payloadPrefix.count))),
              !compressed.isEmpty
        else { throw LinkError.damaged }
        let json = try inflate(compressed)
        do {
            return try SnippetArchive.decode(json, maxByteCount: maxDecodedByteCount)
        } catch let error as SnippetArchive.ReadError where error == .newerVersion {
            throw error
        } catch {
            throw LinkError.damaged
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
