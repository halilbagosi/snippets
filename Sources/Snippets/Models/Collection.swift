import Foundation
import SwiftData


@Model
final class SnippetCollection {
    static let defaultColorHex = "#0A84FF"
    static let defaultIconName = "curlybraces"

    var name: String
    var colorHex: String = SnippetCollection.defaultColorHex
    var colorHexDark: String?
    var iconName: String = SnippetCollection.defaultIconName
    var createdAt: Date
    var updatedAt: Date
    var deletedAt: Date?
    var isFavorite: Bool = false
    var uuid: UUID?

    var snippets: [Snippet]

    var parent: SnippetCollection?

    @Relationship(deleteRule: .cascade, inverse: \SnippetCollection.parent)
    var children: [SnippetCollection]

    var allDescendantIDs: Set<PersistentIdentifier> {
        var ids = Set([self.persistentModelID])
        for child in children {
            ids.formUnion(child.allDescendantIDs)
        }
        return ids
    }

    var isDeleted: Bool {
        deletedAt != nil
    }

    /// Where "Move to" can put this collection: any live collection in `all`
    /// except itself, its own subcollections (that would make a cycle) and the
    /// parent it is already in, sorted by name. Moving to the top level is
    /// offered separately, when the collection has a parent.
    func moveTargets(among all: [SnippetCollection]) -> [SnippetCollection] {
        let excluded = allDescendantIDs
        return all
            .filter { target in
                !target.isDeleted
                    && !excluded.contains(target.persistentModelID)
                    && target.persistentModelID != parent?.persistentModelID
            }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// Live snippets in this collection and its live subcollections, each
    /// counted once. A trashed subcollection keeps its parent link, so it is
    /// skipped explicitly — its snippets are in Recently Deleted, not here.
    /// A collection that is itself in the trash took its subcollections with
    /// it, so its card in Recently Deleted still counts them.
    var activeSnippetCount: Int {
        var seenIDs = Set<PersistentIdentifier>()
        let includesTrashedChildren = isDeleted

        func collect(from collection: SnippetCollection) {
            for snippet in collection.snippets where snippet.deletedAt == nil {
                seenIDs.insert(snippet.persistentModelID)
            }
            for child in collection.children where includesTrashedChildren || !child.isDeleted {
                collect(from: child)
            }
        }

        collect(from: self)
        return seenIDs.count
    }

    var daysUntilPermanentDeletion: Int {
        guard let deletedAt else { return 30 }
        let elapsed = Calendar.current.dateComponents([.day], from: deletedAt, to: Date.now).day ?? 0
        return max(30 - elapsed, 0)
    }

    init(
        uuid: UUID? = UUID(),
        name: String,
        colorHex: String = SnippetCollection.defaultColorHex,
        colorHexDark: String? = nil,
        iconName: String = SnippetCollection.defaultIconName,
        createdAt: Date = .now,
        updatedAt: Date = .now,
        deletedAt: Date? = nil,
        isFavorite: Bool = false,
        snippets: [Snippet] = [],
        parent: SnippetCollection? = nil,
        children: [SnippetCollection] = []
    ) {
        self.uuid = uuid
        self.name = name
        self.colorHex = colorHex
        self.colorHexDark = colorHexDark
        self.iconName = iconName
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.deletedAt = deletedAt
        self.isFavorite = isFavorite
        self.snippets = snippets
        self.parent = parent
        self.children = children
    }

    func resolvedColorHex(isDark: Bool) -> String {
        if isDark, let darkHex = colorHexDark {
            return darkHex
        }
        return colorHex
    }
}
