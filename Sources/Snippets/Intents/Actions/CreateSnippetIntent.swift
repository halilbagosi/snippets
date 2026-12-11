import AppIntents
import SwiftData

struct CreateSnippetIntent: AppIntent {
    static let title: LocalizedStringResource = "Create Snippet"
    static let description = IntentDescription("Creates a new snippet in Snippets.")
    static let openAppWhenRun = false

    @Parameter(title: "Title")
    var title: String

    @Parameter(title: "Code")
    var code: String

    @Parameter(title: "Language", default: "Unknown")
    var language: String

    @Parameter(title: "Collection")
    var collection: SnippetCollectionEntity?

    static var parameterSummary: some ParameterSummary {
        Summary("Create snippet \(\.$title)") {
            \.$code
            \.$language
            \.$collection
        }
    }

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<SnippetEntity> & ProvidesDialog {
        let context = SnippetsData.sharedModelContainer.mainContext
        let snippet = try Self.execute(
            title: title, code: code, language: language,
            collectionID: collection?.id, in: context
        )

        let name = title.isEmpty ? "Untitled" : title
        return .result(value: SnippetEntity(snippet), dialog: "Created \(name).")
    }

    /// Core logic, context-injected for tests. `description` lets callers
    /// other than Shortcuts (agents) store one in the same save.
    @MainActor
    static func execute(
        title: String, code: String, language: String,
        collectionID: UUID?, in context: ModelContext,
        description: String = "",
        dependencies: [Snippet] = []
    ) throws -> Snippet {
        let snippet = Snippet(
            title: title,
            snippetDescription: description,
            language: language,
            code: code
        )
        context.insert(snippet)

        if let collectionID {
            guard let target = try SnippetStore.collection(uuid: collectionID, in: context) else {
                throw SnippetIntentError.collectionNotFound
            }
            snippet.collections.append(target)
            target.updatedAt = .now
        }
        if !dependencies.isEmpty {
            snippet.dependencies = dependencies
            // Like the editor: filing a snippet files its connections with it.
            SnippetEditorViewModel.placeConnections(of: snippet, in: snippet.collections)
        }
        try context.save()
        return snippet
    }
}
