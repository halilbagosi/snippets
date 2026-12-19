import SwiftData
import XCTest
@testable import Snippets

/// Covers what the pure ranking types cannot: the fetch itself.
@MainActor
final class QuickCopyViewModelTests: XCTestCase {

    /// A throwaway defaults suite, so running the suite never touches the
    /// user's remembered scope.
    private func makeDefaults() -> UserDefaults {
        let suite = "QuickCopyViewModelTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        addTeardownBlock { UserDefaults.standard.removePersistentDomain(forName: suite) }
        return defaults
    }

    private func makeInMemoryContainer() throws -> ModelContainer {
        try ModelContainer(
            for: Snippet.self, MediaItem.self, SnippetCollection.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
    }

    /// A trashed snippet must never be offered for copying, in any scope.
    func test_trashedSnippetsAreNeverListed() throws {
        let container = try makeInMemoryContainer()
        let context = container.mainContext
        context.insert(Snippet(title: "Live", code: "a"))
        context.insert(Snippet(title: "Trashed", code: "b", deletedAt: .now))
        try context.save()

        let model = QuickCopyViewModel(context: context, defaults: makeDefaults())
        model.scope = .recent

        XCTAssertEqual(model.flatResults.map(\.title), ["Live"])
    }

    func test_copySelected_bumpsCopyCountOfTheSelectedSnippet() throws {
        let container = try makeInMemoryContainer()
        let context = container.mainContext
        context.insert(Snippet(title: "Only", code: "a"))
        try context.save()

        let model = QuickCopyViewModel(context: context, defaults: makeDefaults())
        model.scope = .recent
        model.move(by: 1)
        let copied = model.copySelected()

        XCTAssertEqual(copied?.title, "Only")
        XCTAssertEqual(copied?.copyCount, 1)
    }

    // MARK: Selection

    fileprivate func makeModel(titles: [String]) throws -> (QuickCopyViewModel, ModelContainer) {
        let container = try makeInMemoryContainer()
        let context = container.mainContext
        for title in titles { context.insert(Snippet(title: title, code: title)) }
        try context.save()
        let model = QuickCopyViewModel(context: context, defaults: makeDefaults())
        model.scope = .all
        return (model, container)
    }

    /// The panel opens on a browse list, not on a decision: no row is
    /// highlighted until the user points at one or presses an arrow key.
    func test_openingWithNoQuery_highlightsNothing() throws {
        let (model, container) = try makeModel(titles: ["Alpha", "Beta"])
        _ = container
        model.reload()
        XCTAssertNil(model.selectedSnippet)
    }

    func test_changingScope_highlightsNothing() throws {
        let (model, container) = try makeModel(titles: ["Alpha", "Beta"])
        _ = container
        model.move(by: 1)
        model.scope = .recent
        XCTAssertNil(model.selectedSnippet)
    }

    /// A typed query is a request for the best match, so ⏎ copies it.
    func test_typingAQuery_highlightsTheTopResult() throws {
        let (model, container) = try makeModel(titles: ["Alpha", "Beta"])
        _ = container
        model.query = "bet"
        XCTAssertEqual(model.selectedSnippet?.title, "Beta")
    }

    func test_clearingTheQuery_highlightsNothingAgain() throws {
        let (model, container) = try makeModel(titles: ["Alpha", "Beta"])
        _ = container
        model.query = "bet"
        model.query = ""
        XCTAssertNil(model.selectedSnippet)
    }

    func test_firstArrowPress_highlightsTheFirstRow() throws {
        let (model, container) = try makeModel(titles: ["Alpha", "Beta"])
        _ = container
        model.move(by: 1)
        XCTAssertEqual(model.selectedSnippet, model.flatResults.first)
    }

    /// A store change while the panel is open must not invent a highlight.
    func test_reload_withNothingHighlighted_keepsNothingHighlighted() throws {
        let (model, container) = try makeModel(titles: ["Alpha", "Beta"])
        _ = container
        model.reload()
        model.reload()
        XCTAssertNil(model.selectedSnippet)
    }

    func test_reload_keepsAnExistingHighlight() throws {
        let (model, container) = try makeModel(titles: ["Alpha", "Beta"])
        _ = container
        model.move(by: 1)
        model.move(by: 1)
        let highlighted = model.selectedSnippet
        model.reload()
        XCTAssertEqual(model.selectedSnippet, highlighted)
    }

    func test_copySelected_withNothingHighlighted_copiesNothing() throws {
        let (model, container) = try makeModel(titles: ["Alpha"])
        _ = container
        XCTAssertNil(model.copySelected())
    }

    func test_clearSelection_removesTheHighlight() throws {
        let (model, container) = try makeModel(titles: ["Alpha"])
        _ = container
        model.move(by: 1)
        model.clearSelection()
        XCTAssertNil(model.selectedSnippet)
    }
}

extension QuickCopyViewModelTests {
    /// The model outlives the panel, so a highlight left from the last open
    /// must not greet the user the next time.
    func test_prepareForOpen_dropsALeftoverHighlight() throws {
        let (model, container) = try makeModel(titles: ["Alpha", "Beta"])
        _ = container
        model.move(by: 1)
        model.prepareForOpen()
        XCTAssertNil(model.selectedSnippet)
    }

    func test_prepareForOpen_withAQueryStillTyped_highlightsTheTopHit() throws {
        let (model, container) = try makeModel(titles: ["Alpha", "Beta"])
        _ = container
        model.query = "alp"
        model.move(by: 1)
        model.prepareForOpen()
        XCTAssertEqual(model.selectedSnippet?.title, "Alpha")
    }
}
