import AppKit
import SwiftData
import UniformTypeIdentifiers

/// Runs import and export end to end: save/open panels, file I/O, the
/// Finder-style conflict alert, and the message ContentView shows as a toast.
/// The rules live in the UI-free `SnippetArchive`, `SnippetExporter` and
/// `SnippetImporter`; this type only connects them to AppKit.
@MainActor
@Observable
final class SnippetTransferController {
    static let shared = SnippetTransferController()

    struct Notice: Equatable {
        let id = UUID()
        let message: String
    }

    /// The latest result, for ContentView's toast. Cleared once shown.
    private(set) var notice: Notice?

    /// The app's live trust store (set by `SnippetsApp`). A second instance
    /// would hold stale in-memory approvals, so replaced snippets must be
    /// forgotten through this one.
    @ObservationIgnored var previewTrust: PreviewTrust?

    /// Files waiting for their turn (a multi-file Finder open delivers them
    /// together); drained one at a time so each gets its own conflict dialogs
    /// and result.
    @ObservationIgnored private var pendingURLs: [(url: URL, needsConfirmation: Bool)] = []
    @ObservationIgnored private var isImporting = false

    private var context: ModelContext { SnippetsData.sharedModelContainer.mainContext }
    private var media: MediaManager { .shared }
    private var appVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
    }

    func clearNotice() { notice = nil }

    // MARK: Export

    func exportLibrary() {
        do {
            export(snippets: try context.fetch(FetchDescriptor<Snippet>()),
                   collections: try context.fetch(FetchDescriptor<SnippetCollection>()),
                   suggestedName: "Snippets Library")
        } catch {
            report(error, doing: "export")
        }
    }

    func exportCollection(_ collection: SnippetCollection) {
        export(snippets: [], collections: [collection], suggestedName: collection.name)
    }

    /// Returns whether the archive was written: false when the user cancelled
    /// the save panel or the export failed.
    @discardableResult
    func exportSnippets(_ snippets: [Snippet], collections: [SnippetCollection] = []) -> Bool {
        let name = switch (snippets.count, collections.count) {
        case (1, 0): snippets[0].title
        case (0, 1): collections[0].name
        default: "Snippets"
        }
        return export(snippets: snippets, collections: collections, suggestedName: name)
    }

    @discardableResult
    private func export(snippets: [Snippet], collections: [SnippetCollection], suggestedName: String) -> Bool {
        // Cheap check first: building the archive reads every attachment, so
        // it waits until the user has picked a destination.
        guard snippets.contains(where: { !$0.isDeleted }) || collections.contains(where: { !$0.isDeleted }) else {
            notice = Notice(message: "Nothing to export")
            return false
        }

        let panel = NSSavePanel()
        panel.allowedContentTypes = [.snippetsArchive]
        panel.nameFieldStringValue = Self.fileName(for: suggestedName)
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return false }

        var missingAttachments = 0
        var readAttachments = 0
        let media = media
        let archive = SnippetExporter.archive(snippets: snippets, collections: collections,
                                              appVersion: appVersion) { item in
            let data = media.data(for: item)
            if data == nil { missingAttachments += 1 } else { readAttachments += 1 }
            return data
        }
        // Attachments the archive's own validation dropped (an extension an
        // import would refuse) are as missing as unreadable ones.
        missingAttachments += readAttachments - archive.snippets.reduce(0) { $0 + $1.media.count }
        guard !archive.snippets.isEmpty || !archive.collections.isEmpty else {
            notice = Notice(message: "Nothing to export")
            return false
        }

        do {
            try context.save()   // keeps any uuid the exporter just assigned
            let data = try archive.encoded()
            // The importer refuses files over the cap, so one this big would be
            // an export the user could never bring back.
            guard data.count <= SnippetArchive.maxByteCount else {
                report(Self.tooLargeToReimport, doing: "export")
                return false
            }
            try data.write(to: url, options: .atomic)
            notice = Notice(message: Self.exportMessage(snippetCount: archive.snippets.count,
                                                        missingAttachments: missingAttachments))
            return true
        } catch {
            report(error, doing: "export")
            return false
        }
    }

    /// "Exported 5 snippets", plus " · 2 attachments missing" when files the
    /// library still lists could not be read and so are not in the archive.
    static func exportMessage(snippetCount: Int, missingAttachments: Int) -> String {
        var message = "Exported \(snippetCount) \(snippetCount == 1 ? "snippet" : "snippets")"
        if missingAttachments > 0 {
            message += " · \(missingAttachments) \(missingAttachments == 1 ? "attachment" : "attachments") missing"
        }
        return message
    }

    private struct TooLargeToReimport: LocalizedError {
        var errorDescription: String? {
            "This export is too large to import again (over 500 MB). Export a collection or a selection instead."
        }
    }
    private static let tooLargeToReimport: Error = TooLargeToReimport()

    /// A safe default name for the save panel: no control characters, no path
    /// separators, no leading dots (which would hide the file).
    static func fileName(for suggested: String) -> String {
        var cleaned = String(String.UnicodeScalarView(
            suggested.unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) }
        ))
        .replacingOccurrences(of: "/", with: "-")
        .replacingOccurrences(of: ":", with: "-")
        // Leading dots and spaces together: " . .x" must not leave ".x".
        cleaned = String(cleaned.drop { $0 == "." || $0.isWhitespace })
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return (cleaned.isEmpty ? "Snippets" : cleaned) + ".snippets"
    }

    // MARK: Share links

    /// Copies a share link (see `SnippetShareLink`) for `snippets` — with the
    /// snippets they're connected to, so a multi-file project still runs —
    /// and for `collections`, whole.
    func copyShareLink(snippets: [Snippet], collections: [SnippetCollection] = []) {
        let liveSnippets = snippets.filter { !$0.isDeleted }
        let liveCollections = collections.filter { !$0.isDeleted }
        guard !liveSnippets.isEmpty || !liveCollections.isEmpty else {
            notice = Notice(message: "Nothing to share")
            return
        }
        let (archive, leftOutAttachments) = Self.shareArchive(
            snippets: liveSnippets, collections: liveCollections, appVersion: appVersion
        )
        do {
            try context.save()   // keeps any uuid the exporter just assigned
            let url = try SnippetShareLink.url(for: archive)
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(url.absoluteString, forType: .string)
            notice = Notice(message: Self.shareMessage(snippetCount: archive.snippets.count,
                                                       collectionCount: archive.collections.count,
                                                       leftOutAttachments: leftOutAttachments))
        } catch {
            report(error, doing: "share")
        }
    }

    /// What a link for this selection carries, and whether attachments had
    /// to be left behind. Assigns missing uuids; the caller saves.
    static func shareArchive(
        snippets: [Snippet], collections: [SnippetCollection], appVersion: String
    ) -> (archive: SnippetArchive, leftOutAttachments: Bool) {
        let withConnections = snippets + snippets.flatMap(\.connectedClosure)
        let full = SnippetExporter.archive(snippets: withConnections, collections: collections,
                                           appVersion: appVersion) { _ in nil }
        let archive = SnippetShareLink.shareable(
            full, sharedCollectionIDs: Set(collections.compactMap(\.uuid))
        )
        let included = Set(archive.snippets.map(\.id))
        func subtreeSnippets(_ collection: SnippetCollection) -> [Snippet] {
            collection.snippets + collection.children.flatMap(subtreeSnippets)
        }
        let leftOutAttachments = (withConnections + collections.flatMap(subtreeSnippets)).contains {
            $0.uuid.map(included.contains) == true && !$0.mediaItems.isEmpty
        }
        return (archive, leftOutAttachments)
    }

    /// "Share link copied · 3 snippets", plus a note when attachments were
    /// left behind (links never carry them).
    static func shareMessage(snippetCount: Int, collectionCount: Int, leftOutAttachments: Bool) -> String {
        var message = "Share link copied · \(snippetCount) \(snippetCount == 1 ? "snippet" : "snippets")"
        if collectionCount > 0 {
            message += " in \(collectionCount) \(collectionCount == 1 ? "collection" : "collections")"
        }
        if leftOutAttachments { message += " · attachments not included" }
        return message
    }

    /// A share link opened from the website or pasted into the app. Always
    /// asks first: the code comes from someone else.
    func importShareLink(_ url: URL) {
        importFile(at: url, confirmFirst: true)
    }

    // MARK: Import

    func importWithPanel() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.snippetsArchive]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.prompt = "Import"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        importFile(at: url)
    }

    /// Shared by the open panel and by files opened from Finder or AirDrop.
    /// A file that arrives while another import is running waits its turn.
    /// `confirmFirst` asks before importing; it is for files that came from
    /// outside the app, not for ones the user just picked in an Open panel.
    func importFile(at url: URL, confirmFirst: Bool = false) {
        pendingURLs.append((url, confirmFirst))
        guard !isImporting else { return }
        isImporting = true
        Task {
            defer { isImporting = false }
            while !pendingURLs.isEmpty {
                await importOne(pendingURLs.removeFirst())
            }
        }
    }

    private func importOne(_ item: (url: URL, needsConfirmation: Bool)) async {
        let url = item.url
        // The toast and the conflict sheet both need the main window.
        MainWindowOpener.activate()
        let media = media
        do {
            let archive = try await Self.loadArchive(from: url)
            if item.needsConfirmation, !archive.snippets.isEmpty || !archive.collections.isEmpty {
                let isLink = SnippetShareLink.isShareLink(url)
                guard await confirmImport(archive, fileName: isLink ? nil : url.lastPathComponent) else {
                    notice = Notice(message: "Import cancelled")
                    return
                }
            }
            let importer = SnippetImporter(
                writeMedia: { data, ext in try media.storeImported(data, fileExtension: ext) },
                removeMedia: { name in media.deleteFile(named: name) },
                forgetTrust: { [self] id in previewTrust?.forget(id) }
            )
            let summary = try await importer.apply(archive, to: context) { [self] conflict in
                await ask(conflict)
            }
            notice = Notice(message: summary.message)
        } catch {
            report(error, doing: "import")
        }
    }

    /// "Import 12 snippets from “Team Utils.snippets”?" The file name is
    /// attacker-chosen text shown in a dialog, so control characters are
    /// removed and it is cut to 60 characters.
    static func importConfirmationTitle(snippetCount: Int, collectionCount: Int, fileName: String?) -> String {
        let what = snippetCount == 0 && collectionCount > 0
            ? "\(collectionCount) \(collectionCount == 1 ? "collection" : "collections")"
            : "\(snippetCount) \(snippetCount == 1 ? "snippet" : "snippets")"
        guard let fileName else { return "Import \(what) from a share link?" }
        var name = String(String.UnicodeScalarView(
            fileName.unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) }
        ))
        if name.count > 60 { name = String(name.prefix(60)) + "…" }
        return "Import \(what) from “\(name)”?"
    }

    static let importConfirmationDetail =
        "These snippets come from someone else, not from you. Importing only adds them to your library — "
        + "nothing runs until you open a snippet and its preview runs. Read code you didn’t write before running it."

    private func confirmImport(_ archive: SnippetArchive, fileName: String?) async -> Bool {
        let alert = NSAlert()
        alert.messageText = Self.importConfirmationTitle(snippetCount: archive.snippets.count,
                                                         collectionCount: archive.collections.count,
                                                         fileName: fileName)
        alert.informativeText = Self.importConfirmationDetail
        alert.addButton(withTitle: "Import")
        let cancel = alert.addButton(withTitle: "Cancel")
        cancel.keyEquivalent = "\u{1b}"
        let response: NSApplication.ModalResponse
        if let window = Self.sheetHost() {
            response = await alert.beginSheetModal(for: window)
        } else {
            response = alert.runModal()
        }
        return response == .alertFirstButtonReturn
    }

    /// Reads and validates the file off the main actor: an archive can be
    /// hundreds of MB, and decoding it on main would freeze the UI.
    @concurrent
    private nonisolated static func loadArchive(from url: URL) async throws -> SnippetArchive {
        if SnippetShareLink.isShareLink(url) { return try SnippetShareLink.archive(from: url) }
        // Files opened from Finder arrive security-scoped in the sandbox.
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        guard size <= SnippetArchive.maxByteCount else { throw SnippetArchive.ReadError.tooLarge }
        return try SnippetArchive.decode(try Data(contentsOf: url, options: .mappedIfSafe))
    }

    /// Finder's "an item named … already exists" prompt. Skip is the default
    /// (Return) because it is the one choice that cannot lose anything;
    /// Escape stops.
    private func ask(_ conflict: ImportConflict) async -> ConflictResolution {
        let alert = NSAlert()
        let title = conflict.title.isEmpty ? "Untitled" : conflict.title
        alert.messageText = "A snippet named “\(title)” already exists in your library."
        alert.informativeText = conflict.isInTrash
            ? "It's in Recently Deleted. Replacing it puts the imported version back in your library."
            : "Replacing it overwrites your copy with the imported one."
        alert.addButton(withTitle: "Skip")
        let replace = alert.addButton(withTitle: "Replace")
        replace.hasDestructiveAction = true
        let stop = alert.addButton(withTitle: "Stop")
        stop.keyEquivalent = "\u{1b}"
        alert.showsSuppressionButton = true
        alert.suppressionButton?.title = "Apply to all"

        let response: NSApplication.ModalResponse
        if let window = Self.sheetHost() {
            response = await alert.beginSheetModal(for: window)
        } else {
            response = alert.runModal()
        }
        let choice: ConflictChoice = switch response {
        case .alertFirstButtonReturn: .skip
        case .alertSecondButtonReturn: .replace
        default: .stop
        }
        return ConflictResolution(choice: choice, applyToAll: alert.suppressionButton?.state == .on)
    }

    /// The gallery window — the same filter `MainWindowOpener.activate()` uses,
    /// so Settings or a stray panel is never the host — if it can take a sheet
    /// right now. Otherwise the caller falls back to an app-modal alert.
    private static func sheetHost() -> NSWindow? {
        let galleries = NSApp.windows.filter { window in
            window.canBecomeMain
                && window.identifier?.rawValue.hasPrefix(SnippetsApp.mainWindowID) == true
        }
        guard let window = galleries.first(where: \.isKeyWindow) ?? galleries.first,
              window.isVisible, window.attachedSheet == nil
        else { return nil }
        return window
    }

    private func report(_ error: Error, doing action: String) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = switch action {
        case "import": "Couldn't import snippets"
        case "share": "Couldn't make a share link"
        default: "Couldn't export snippets"
        }
        // Both failure paths are all-or-nothing: a bad file is rejected before
        // anything is written, and a failed apply rolls itself back.
        alert.informativeText = action == "import"
            ? "\(error.localizedDescription)\n\nNothing was changed."
            : error.localizedDescription
        alert.runModal()
    }
}
