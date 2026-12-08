import Foundation
import Observation
import SwiftData

enum SnippetEditorMode {
    /// `draftCode` seeds a new snippet from captured clipboard code. It stays
    /// unsaved: the user still has to name it and press save, so a bad capture
    /// leaves nothing behind.
    case create(preselectedCollectionID: PersistentIdentifier? = nil, draftCode: String? = nil)
    case edit(Snippet)
}

@MainActor
@Observable
final class SnippetEditorViewModel {
    var title: String = "" {
        didSet { updateTitleCaches() }
    }
    var snippetDescription: String = "" {
        didSet { trimmedSnippetDescription = snippetDescription.trimmingCharacters(in: .whitespacesAndNewlines) }
    }
    var code: String = "" {
        didSet { updateCodeCaches() }
    }
    var detectedLanguage: SupportedLanguage = .unknown
    var manualLanguage: SupportedLanguage?
    var mediaItems: [MediaItem] = []
    var selectedCollectionIDs: Set<PersistentIdentifier> = []
    /// Snippets this one depends on for combined previews, in user order.
    var dependencies: [Snippet] = []
    var saveErrorMessage: String?

    /// Attachments added in this editing session. Their files already exist in
    /// the media directory (the picker copies on import) but no saved snippet
    /// refers to them yet, so Discard must delete them.
    @ObservationIgnored private var attachedThisSession: [MediaItem] = []
    /// File names of saved attachments the user removed in this session. Their
    /// files are deleted only once the removal is saved, so Discard loses
    /// nothing. Names, not models: save() deletes the models from the context,
    /// and reading a deleted-and-saved SwiftData model can trap.
    @ObservationIgnored private var removedFileNamesThisSession: [String] = []

    private var hasLoaded = false
    private var trimmedTitle = ""
    private var trimmedCode = ""
    private var trimmedSnippetDescription = ""
    private var titleSlug = ""
    private(set) var lineCount: Int = 1

    var effectiveLanguage: SupportedLanguage {
        manualLanguage ?? detectedLanguage
    }

    var canSave: Bool {
        !trimmedTitle.isEmpty && !trimmedCode.isEmpty
    }

    func hasUnsavedData(mode: SnippetEditorMode) -> Bool {
        switch mode {
        case .create:
            return !trimmedTitle.isEmpty
                || !trimmedCode.isEmpty
                || !trimmedSnippetDescription.isEmpty
                || !mediaItems.isEmpty
        case .edit(let original):
            return title != original.title
                || snippetDescription != original.snippetDescription
                || code != original.code
                || mediaItems != original.mediaItems
                || dependencies.map(\.persistentModelID) != original.dependencies.map(\.persistentModelID)
        }
    }

    func load(mode: SnippetEditorMode) {
        guard !hasLoaded else { return }
        hasLoaded = true

        if case .edit(let snippet) = mode {
            title = snippet.title
            snippetDescription = snippet.snippetDescription
            code = snippet.code
            mediaItems = snippet.mediaItems
            selectedCollectionIDs = Set(snippet.collections.map(\.persistentModelID))
            dependencies = snippet.dependencies

            if let language = SupportedLanguage(rawValue: snippet.language) {
                manualLanguage = language
                detectedLanguage = language
            } else {
                detectedLanguage = LanguageDetector.detect(code: snippet.code)
            }
        } else {
            if case .create(let preselectedCollectionID, let draftCode) = mode {
                if let id = preselectedCollectionID { selectedCollectionIDs.insert(id) }
                if let draftCode { code = draftCode }
            }
            // Derived from `code` below, so a captured language needs no
            // separate channel — the detector reaches the same answer.
            detectedLanguage = LanguageDetector.detect(code: code)
        }
    }

    func updateDetectedLanguage(for newCode: String) {
        detectedLanguage = LanguageDetector.detect(code: newCode)
    }

    func selectManualLanguage(_ language: SupportedLanguage) {
        manualLanguage = language
    }

    func resetManualLanguage() {
        manualLanguage = nil
        // Typing doesn't re-detect while a language is picked by hand, so
        // `detectedLanguage` may be stale by now.
        detectedLanguage = LanguageDetector.detect(code: code)
    }

    func toggleCollection(_ collection: SnippetCollection) {
        let id = collection.persistentModelID
        if selectedCollectionIDs.contains(id) {
            selectedCollectionIDs.remove(id)
        } else {
            selectedCollectionIDs.insert(id)
        }
    }

    func addDependency(_ snippet: Snippet) {
        guard !dependencies.contains(where: { $0.persistentModelID == snippet.persistentModelID }) else { return }
        dependencies.append(snippet)
    }

    func removeDependency(_ snippet: Snippet) {
        dependencies.removeAll { $0.persistentModelID == snippet.persistentModelID }
    }

    /// Whether `snippet` can be offered in the connections picker: not the
    /// snippet being edited and not already a dependency.
    func isDependencyCandidate(_ snippet: Snippet, mode: SnippetEditorMode) -> Bool {
        if case .edit(let original) = mode,
           original.persistentModelID == snippet.persistentModelID {
            return false
        }
        return !dependencies.contains { $0.persistentModelID == snippet.persistentModelID }
    }

    func attachMedia(using mediaManager: any MediaManaging) {
        let added = mediaManager.pickAndImport()
        attachedThisSession.append(contentsOf: added)
        mediaItems.append(contentsOf: added)
    }

    func removeMediaItem(_ item: MediaItem, using mediaManager: any MediaManaging) {
        guard let index = mediaItems.firstIndex(where: { $0.persistentModelID == item.persistentModelID }) else {
            return
        }
        let removed = mediaItems.remove(at: index)
        if let added = attachedThisSession.firstIndex(where: { $0.persistentModelID == removed.persistentModelID }) {
            // Never saved anywhere: its file can go now.
            attachedThisSession.remove(at: added)
            mediaManager.deleteFile(for: removed)
        } else {
            removedFileNamesThisSession.append(removed.fileName)
        }
    }

    /// Call after a successful save: the removals are now real.
    func commitMediaChanges(using mediaManager: any MediaManaging) {
        removedFileNamesThisSession.forEach(mediaManager.deleteFile(named:))
        removedFileNamesThisSession = []
        attachedThisSession = []
    }

    /// Call when the user discards: additions never reached a saved snippet.
    func discardMediaChanges(using mediaManager: any MediaManaging) {
        attachedThisSession.forEach(mediaManager.deleteFile(for:))
        attachedThisSession = []
        removedFileNamesThisSession = []
    }

    func headerFilename(isEditing: Bool) -> String {
        let base = titleSlug.isEmpty ? (isEditing ? "snippet" : "untitled") : titleSlug
        return base + Self.fileExtension(for: effectiveLanguage)
    }

    func save(
        mode: SnippetEditorMode,
        availableCollections: [SnippetCollection],
        modelContext: ModelContext,
        onSave: (Snippet) throws -> Void
    ) -> Bool {
        guard canSave else { return false }

        switch mode {
        case .create:
            let snippet = Snippet(
                title: trimmedTitle,
                snippetDescription: trimmedSnippetDescription,
                language: effectiveLanguage.rawValue,
                code: code,
                createdAt: .now,
                updatedAt: .now
            )

            for item in mediaItems {
                item.snippet = snippet
            }
            snippet.mediaItems = mediaItems
            let selectedCollections = selectedCollections(from: availableCollections)
            snippet.collections = selectedCollections
            for collection in selectedCollections {
                collection.updatedAt = .now
            }
            snippet.dependencies = dependencies
            Self.placeConnections(of: snippet, in: selectedCollections)

            do {
                try onSave(snippet)
                return true
            } catch {
                saveErrorMessage = error.localizedDescription
                return false
            }

        case .edit(let snippet):
            snippet.title = trimmedTitle
            snippet.snippetDescription = trimmedSnippetDescription
            snippet.language = effectiveLanguage.rawValue
            snippet.code = code
            snippet.updatedAt = .now

            let existingIDs = Set(snippet.mediaItems.map(\.persistentModelID))
            let newIDs = Set(mediaItems.map(\.persistentModelID))

            for item in snippet.mediaItems where !newIDs.contains(item.persistentModelID) {
                modelContext.delete(item)
            }
            for item in mediaItems where !existingIDs.contains(item.persistentModelID) {
                modelContext.insert(item)
                item.snippet = snippet
            }
            snippet.mediaItems = mediaItems

            let selectedCollections = selectedCollections(from: availableCollections)
            let previousCollectionIDs = Set(snippet.collections.map(\.persistentModelID))
            for collection in selectedCollections {
                collection.updatedAt = .now
            }
            // The picker only offers live collections, so memberships of
            // collections in Recently Deleted are kept as they were: putting
            // such a collection back must bring this snippet back with it.
            let trashedMemberships = snippet.collections.filter { collection in
                collection.isDeleted
                    && !selectedCollections.contains { $0.persistentModelID == collection.persistentModelID }
            }
            snippet.collections = selectedCollections + trashedMemberships
            snippet.dependencies = dependencies
            Self.placeConnections(
                of: snippet,
                in: selectedCollections.filter { !previousCollectionIDs.contains($0.persistentModelID) }
            )

            do {
                try modelContext.save()
                try onSave(snippet)
                return true
            } catch {
                saveErrorMessage = error.localizedDescription
                return false
            }
        }
    }

    /// Putting a snippet in a collection puts its connections there too.
    /// Only additions propagate; leaving a collection leaves connections be.
    static func placeConnections(of snippet: Snippet, in added: [SnippetCollection]) {
        guard !added.isEmpty else { return }
        for member in snippet.connectedClosure {
            for collection in added
            where !member.collections.contains(where: { $0.persistentModelID == collection.persistentModelID }) {
                member.collections.append(collection)
                member.updatedAt = .now
            }
        }
    }

    private func selectedCollections(from collections: [SnippetCollection]) -> [SnippetCollection] {
        collections.filter { selectedCollectionIDs.contains($0.persistentModelID) }
    }

    private func updateTitleCaches() {
        trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        titleSlug = title
            .lowercased()
            .replacingOccurrences(of: " ", with: "-")
            .filter { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }
    }

    private func updateCodeCaches() {
        trimmedCode = code.trimmingCharacters(in: .whitespacesAndNewlines)
        lineCount = max(code.utf8.reduce(0) { count, byte in
            count + (byte == 0x0A ? 1 : 0)
        } + 1, 1)
    }

    private static func fileExtension(for language: SupportedLanguage) -> String {
        switch language {
        case .swift: return ".swift"
        case .glsl: return ".glsl"
        case .metal: return ".metal"
        case .hlsl: return ".hlsl"
        case .kotlin: return ".kt"
        case .rust: return ".rs"
        case .go: return ".go"
        case .python: return ".py"
        case .typescript: return ".ts"
        case .javascript: return ".js"
        case .react: return ".jsx"
        case .css: return ".css"
        case .html: return ".html"
        case .json: return ".json"
        case .cpp: return ".cpp"
        case .unknown: return ".txt"
        }
    }
}
