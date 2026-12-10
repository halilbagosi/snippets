import SwiftUI
import SwiftData
#if canImport(AppKit)
import AppKit
#endif

struct SnippetGalleryView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(AppearanceSettings.self) private var appearanceSettings

    let snippets: [Snippet]
    let searchResultCollections: [SnippetCollection]
    let searchResultSnippets: [Snippet]
    let searchQuery: String
    @Binding var searchText: String
    @Binding var showFavoritesOnly: Bool
    @Binding var selectedLanguages: Set<SupportedLanguage>
    @Binding var selectedSearchCollections: Set<PersistentIdentifier>
    @Binding var showUncategorizedOnly: Bool
    let availableLanguages: [SupportedLanguage]
    let availableCollections: [SnippetCollection]
    let subcollections: [SnippetCollection]
    let onSelect: (Snippet) -> Void
    var onSelectCollection: ((SnippetCollection) -> Void)? = nil
    var onCreateCollection: (() -> Void)? = nil
    var onNew: (() -> Void)? = nil
    var onBack: (() -> Void)? = nil
    /// Shared with `topBar`'s `GlassEffectContainer` so the back button's glass
    /// is a named member of it rather than an anonymous one.
    /// Shared by every section header's glass, so a header the language filter
    /// inserts or removes is a known member of one container rather than a new
    /// shape. See ``GallerySectionHeader/glassID``.
    @Namespace private var sectionGlass
    var onClearSelection: (() -> Void)? = nil
    var onEditCollection: ((SnippetCollection) -> Void)? = nil
    var onDeleteCollection: ((SnippetCollection) -> Void)? = nil
    var onEditSnippet: ((Snippet) -> Void)? = nil
    var onDelete: ((Snippet, @escaping () -> Void) -> Void)? = nil
    /// Bulk delete of the current selection: asks for confirmation once and
    /// deletes everything, instead of prompting per item.
    var onDeleteSelection: (([Snippet], [SnippetCollection], @escaping () -> Void) -> Void)? = nil
    /// Restores the last deletion batch; returns whether anything came back.
    var onUndoDelete: (() -> Bool)? = nil
    /// Whether the snippet detail card is open over the gallery. Escape then
    /// belongs to the card (it closes it), so the gallery's key monitor lets
    /// it through instead of clearing or unfocusing the search field. A
    /// closure, not a flag: the monitor is installed once and would only
    /// ever see the value captured then.
    var isDetailCardOpen: (() -> Bool)? = nil
    /// Where each card sits in the window, for the detail card's morph.
    var cardGeometry: GalleryCardGeometry? = nil
    /// A card to hide while the detail card morphs out of (or back into)
    /// it, so the morph reads as that card lifting out of the grid.
    var hiddenSnippetID: PersistentIdentifier? = nil
    /// A card to draw only where the gallery's chrome covers it, as the
    /// morph lands: the morph's copy draws the rest, so no part is drawn
    /// twice — the cards are translucent, and doubled they darken.
    var underChromeSnippetID: PersistentIdentifier? = nil
    var onMoveSnippetToLibrary: ((Snippet) -> Void)? = nil
    var onMoveSnippetToCollection: ((Snippet, SnippetCollection) -> Void)? = nil
    /// Bulk move of the current selection to a target (nil = Library), handled
    /// as one undoable batch with a single toast.
    var onMoveSelection: (([Snippet], [SnippetCollection], SnippetCollection?) -> Void)? = nil
    var onCopySnippetToCollection: ((Snippet, SnippetCollection) -> Void)? = nil
    /// The move sheet opened or closed, so the presenter can blur what lies
    /// outside the gallery (the sidebar) as it does behind its own cards.
    var onMoveSheetPresentedChange: ((Bool) -> Void)? = nil
    var isTrashMode: Bool = false
    var onRestore: ((Snippet) -> Void)? = nil
    var onPermanentDelete: ((Snippet, @escaping () -> Void) -> Void)? = nil
    var onRestoreCollection: ((SnippetCollection) -> Void)? = nil
    var onPermanentDeleteCollection: ((SnippetCollection) -> Void)? = nil

    @FocusState private var searchFocused: Bool
    @State private var isSearchBarPressed = false
    @State private var viewModel = SnippetGalleryViewModel()
    /// Flipped once when the gallery appears, so cards play their staggered
    /// entrance exactly once rather than on every scroll.
    @State private var hasAnimatedCards = false
    @State private var isCollectionsSectionExpanded = true
    @State private var isSnippetsSectionExpanded = true
    /// Cards without their code / attachment preview: just title, description
    /// and footer. One setting for every snippet strip, kept across launches.
    @AppStorage("gallery.compactCards") private var compactCards = false
    @State private var expandedLanguageSections: Set<String> = []
    /// Selected languages are displayed newest-first in the gallery, so the
    /// last filter the user touched stays closest to the top of the sections.
    @State private var languageSelectionOrder: [SupportedLanguage] = []
    @State private var fabHovered = false
    @State private var pressedSnippetID: PersistentIdentifier? = nil
    /// Stack entries whose connected snippets are currently fanned out.
    @State private var expandedStacks: Set<PersistentIdentifier> = []
    @State private var pressedResetTask: Task<Void, Never>? = nil
    @State private var showMoveSheet: Bool = false
    @State private var collectionFilterSearchText = ""
#if canImport(AppKit)
    @State private var keyEventMonitor: Any? = nil
#endif

    // Narrower columns keep snippet cards closer to square so the attachment
    // preview reads well for both landscape and portrait media. Collection
    // cards stay a touch wider, matching the ratio they had before.
    private let columns = [GridItem(.adaptive(minimum: 340, maximum: 440), spacing: 20)]
    private let subcollectionColumns = [GridItem(.adaptive(minimum: 360, maximum: 470), spacing: 16)]
    /// Changes whenever the Snippets strip (or the empty state that replaces it)
    /// appears or disappears, so the section itself fades in/out with the same
    /// opacity transition the cards use — e.g. when the last snippet is deleted.
    private var snippetsSectionVisibilityKey: Int {
        var hasher = Hasher()
        hasher.combine(hasAnyGalleryContent)
        hasher.combine(snippets.isEmpty)
        hasher.combine(searchResultSnippets.isEmpty)
        // Picking a collection also takes the Collections strip away, since
        // `hasVisibleSubcollections` requires no collection filter. That is a
        // whole section leaving from above the grid, but none of the flags
        // above move when it happens — `hasAnyGalleryContent` stays true on
        // the strength of the results alone — so the strip used to vanish in
        // one frame and drop everything below it.
        hasher.combine(hasVisibleSubcollections)
        // Which languages are selected, not just whether any are. Adding or
        // removing a language adds or removes a whole strip, and with only the
        // flags above the key sat still on exactly those changes: the strip
        // popped in at full opacity and everything below it jumped in one frame.
        for language in selectedLanguages.map(\.rawValue).sorted() {
            hasher.combine(language)
        }
        // A collection filter swaps the grid's whole membership and, past one
        // collection, adds the cards' collection tags, so it reflows as well.
        hasher.combine(selectedSearchCollections)
        return hasher.finalize()
    }
    private var hasVisibleSubcollections: Bool {
        searchQuery.isEmpty && !subcollections.isEmpty && selectedLanguages.isEmpty && selectedSearchCollections.isEmpty
    }
    private var hasAnyGalleryContent: Bool {
        hasAnyResults || hasVisibleSubcollections
    }
    private var hasAnyResults: Bool {
        viewModel.hasAnyResults(
            snippets: snippets,
            searchResultCollections: searchResultCollections,
            searchResultSnippets: searchResultSnippets,
            searchQuery: searchQuery
        )
    }
    private var displaySnippets: [Snippet] {
        viewModel.displaySnippets(
            snippets: snippets,
            searchResultSnippets: searchResultSnippets,
            searchQuery: searchQuery
        )
    }
    private var collectionFilterQuery: String {
        collectionFilterSearchText.trimmingCharacters(in: .whitespacesAndNewlines)
    }
    private var collectionFilterMatches: [SnippetCollection] {
        guard !collectionFilterQuery.isEmpty else { return availableCollections }
        return availableCollections.filter { collection in
            collection.name.range(of: collectionFilterQuery, options: .caseInsensitive) != nil
        }
    }
    private var collectionFilterSectionCount: Int {
        collectionFilterMatches.isEmpty ? 0 : 1
    }
    private var collectionFilterPopoverWidth: CGFloat {
        380
    }
    private var collectionFilterMaxListHeight: CGFloat {
        360
    }
    private var isFilterSelected: Bool {
        !selectedSearchCollections.isEmpty || showUncategorizedOnly
    }
    /// How many filters the "Clear Selection" footer would clear.
    private var selectedFilterCount: Int {
        selectedSearchCollections.count + (showUncategorizedOnly ? 1 : 0)
    }
    private var collectionFilterPopoverHeight: CGFloat {
        // Obsolete, using fixedSize dynamically in the view instead
        0
    }
    private var collectionFilterListHeight: CGFloat {
        let hasSystemFilters = collectionFilterQuery.isEmpty
        let matchesCount = collectionFilterMatches.count

        if !hasSystemFilters && matchesCount == 0 {
            return 77 // 68 (No matches minHeight) + 9 (bottom padding)
        }

        var contentHeight: CGFloat = 0
        
        if hasSystemFilters {
            contentHeight += 59 // systemFiltersSection height
        }
        
        if matchesCount > 0 {
            if hasSystemFilters {
                contentHeight += 8 // parent VStack spacing
            }
            contentHeight += 22 + CGFloat(matchesCount) * 37 // collectionFilterSection height
        }
        
        contentHeight += 9 // bottom padding
        
        return min(contentHeight, collectionFilterMaxListHeight)
    }
    /// Position only on the way in. Fading glass is what splits the surface:
    /// SwiftUI ramps the rim and shadow smoothly, but the system resolves the
    /// material in its own pass, so the outline is visible for a beat before
    /// the texture fills it. Sliding moves the resolved glass instead of
    /// building it up, and `glassEffectID` keeps the container morphing it as
    /// one member. Removal can still fade — there is nothing left to arrive.
    /// From and back to the leading edge, the direction the search bar
    /// moves to make room — so the two travel together and the field's edge
    /// never slides over the button. (A slide from the trailing edge dragged
    /// the button across the field; appearing in place left it under the
    /// field's still-moving edge for a few frames.)
    private var backButtonTransition: AnyTransition {
        .move(edge: .leading).combined(with: .opacity)
    }

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    // Small spacing: the container is here to give the section
                    // headers a shared identity, not to merge them. Headers sit
                    // hundreds of points apart, and a spacing wide enough to
                    // fuse two of them would be a different look entirely.
                    DSGlassContainer(spacing: 8) {
                        VStack(alignment: .leading, spacing: 22) {
                            if !hasAnyGalleryContent {
                                emptyState
                                    .frame(maxWidth: .infinity)
                                    .padding(.top, 36)
                                    .transition(.opacity)
                            } else if !searchQuery.isEmpty {
                                if !searchResultCollections.isEmpty && selectedLanguages.isEmpty {
                                    GallerySection(
                                        title: "Collections",
                                        count: searchResultCollections.count,
                                        icon: "folder",
                                        tint: theme.accent,
                                        actionIcon: "plus",
                                        action: onCreateCollection,
                                        actionHelp: "New collection",
                                        isExpanded: $isCollectionsSectionExpanded,
                                        animation: DSToken.Motion.collapse
                                    ) {
                                        subcollectionGrid(searchResultCollections)
                                    }
                                }
                                if !searchResultSnippets.isEmpty {
                                    snippetSections(searchResultSnippets)
                                }
                            } else {
                                if hasVisibleSubcollections {
                                    // No `glassID` here, unlike the snippet
                                    // strips below. This header is only ever
                                    // inserted or removed, never retitled, and
                                    // an ID makes the container hold its glass
                                    // shape through the morph while SwiftUI
                                    // fades the chevron, title and count out on
                                    // the transition — an empty pill hanging in
                                    // the layout for a beat. Without one the
                                    // whole header leaves as a single view.
                                    GallerySection(
                                        title: "Collections",
                                        count: subcollections.count,
                                        icon: "folder",
                                        tint: theme.accent,
                                        actionIcon: "plus",
                                        action: onCreateCollection,
                                        actionHelp: "New collection",
                                        isExpanded: $isCollectionsSectionExpanded,
                                        animation: DSToken.Motion.collapse
                                    ) {
                                        subcollectionGrid(subcollections)
                                    }
                                }
                                if !snippets.isEmpty {
                                    // One `ForEach` whether or not a collection
                                    // or language filter is on — the strips are
                                    // described as data and keyed, never
                                    // branched around. Picking a collection used
                                    // to swap this expression for a bare
                                    // `snippetGrid`, and picking a language used
                                    // to swap it for a per-language stack; the
                                    // arms of an `if` are separate view
                                    // identities, so SwiftUI discarded the whole
                                    // strip and built a new one, leaving the
                                    // cards with no previous frame to animate
                                    // from. See `snippetSectionSpecs`.
                                    snippetSections(snippets)
                                }
                            }
                        }
                        .padding(.horizontal, 32)
                        .padding(.top, 16)
                        .padding(.bottom, isTrashMode ? 24 : 112)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .animation(DSToken.Motion.filterReflow, value: snippetsSectionVisibilityKey)
                    }
                }
            }
            .scrollIndicators(.never)
            // The bar lives in the top safe-area inset: it is laid out below
            // the window toolbar automatically (and at the window top in full
            // screen), content scrolls beneath it, and its glass background
            // extends up through the transparent toolbar via ignoresSafeArea.
            .safeAreaInset(edge: .top, spacing: 0) {
                topBar
                    .onGeometryChange(for: CGRect.self) { proxy in
                        proxy.frame(in: .global)
                    } action: { frame in
                        cardGeometry?.topBarFrame = frame
                    }
            }
            // Behind the move sheet the gallery blurs like the window does
            // behind every floating card; the sheet itself stays sharp.
            .dsSheetBackdropBlur(showMoveSheet)

            fab
                .onGeometryChange(for: CGRect.self) { proxy in
                    proxy.frame(in: .global)
                } action: { frame in
                    cardGeometry?.newButtonFrame = frame
                }
                .padding(.trailing, 32)
                .padding(.bottom, 24)
                .dsSheetBackdropBlur(showMoveSheet)

            if showMoveSheet {
                moveToCollectionOverlay
                    .zIndex(9)
            }
        }
        .onGeometryChange(for: CGRect.self) { proxy in
            proxy.frame(in: .global)
        } action: { frame in
            cardGeometry?.galleryFrame = frame
        }
        .onAppear {
            hasAnimatedCards = true
            syncLanguageSelectionOrder()
            #if canImport(AppKit)
            guard keyEventMonitor == nil else { return }
            keyEventMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
                let chars = event.charactersIgnoringModifiers ?? ""
                if event.keyCode == 53, showMoveSheet {
                    showMoveSheet = false
                    return nil
                }
                if event.keyCode == 53, isDetailCardOpen?() == true {
                    return event
                }
            if event.modifierFlags.contains(.command), chars.lowercased() == "z" {
                if onUndoDelete?() == true {
                    return nil
                }
                return event
            }
                if event.modifierFlags.contains(.command), chars.lowercased() == "f", !showMoveSheet {
                    searchFocused = true
                    return nil
                }
                if event.keyCode == 53 {
                    if searchFocused {
                        searchFocused = false
                        return nil
                    }
                    if viewModel.isSelectMode {
                        withAnimation(DSToken.Motion.toggle) {
                            viewModel.clearSelectionAndExitSelectMode()
                        }
                        return nil
                    }
                    if !searchText.isEmpty {
                        searchText = ""
                        return nil
                    }
                }
                return event
            }
            #endif
        }

        .onChange(of: searchQuery) { _, newValue in
            guard !newValue.isEmpty else { return }
            isCollectionsSectionExpanded = true
            isSnippetsSectionExpanded = true
        }
        .onChange(of: selectedLanguages) { _, _ in
            syncLanguageSelectionOrder()
        }
        .onChange(of: selectableIDs) { _, visible in
            viewModel.pruneSelection(toVisible: visible)
        }
        .onDisappear {
            #if canImport(AppKit)
            if let keyEventMonitor {
                NSEvent.removeMonitor(keyEventMonitor)
                self.keyEventMonitor = nil
            }
            #endif
            pressedResetTask?.cancel()
        }
        .animation(DSToken.Motion.overlay, value: showMoveSheet)
        .onChange(of: showMoveSheet) { _, isPresented in
            onMoveSheetPresentedChange?(isPresented)
        }
    }

    private var selectedSnippetsForMove: [Snippet] {
        viewModel.selectedSnippets(from: snippets)
    }

    private var selectedCollectionsForMove: [SnippetCollection] {
        viewModel.selectedCollections(from: subcollections)
    }

    private func moveTargetCollections(
        selectedSnippets: [Snippet],
        selectedCollections: [SnippetCollection]
    ) -> [SnippetCollection] {
        // Excluded targets: the selected collections themselves, any collection
        // already containing a selected snippet, and the current parent of any
        // selected collection. Collected once so the filter below is O(1) per target.
        var excludedIDs = Set(selectedCollections.map(\.persistentModelID))
        for snippet in selectedSnippets {
            for collection in snippet.collections {
                excludedIDs.insert(collection.persistentModelID)
            }
        }
        for collection in selectedCollections {
            if let parentID = collection.parent?.persistentModelID {
                excludedIDs.insert(parentID)
            }
        }

        return availableCollections.filter { !excludedIDs.contains($0.persistentModelID) }
    }

    private func moveShowsLibraryOption(
        selectedSnippets: [Snippet],
        selectedCollections: [SnippetCollection]
    ) -> Bool {
        let allSnippetsInCollections = selectedSnippets.allSatisfy { !$0.collections.isEmpty }
        let allCollectionsAreSubcollections = selectedCollections.allSatisfy { $0.parent != nil }
        let hasAnySelection = !selectedSnippets.isEmpty || !selectedCollections.isEmpty
        return hasAnySelection && allSnippetsInCollections && allCollectionsAreSubcollections
    }

    @ViewBuilder
    private var moveToCollectionOverlay: some View {
        DSSheetBackdrop { showMoveSheet = false }

        GeometryReader { proxy in
            let cardWidth = min(max(proxy.size.width * 0.5, 380), 460)
            let cardHeight = min(max(proxy.size.height * 0.6, 420), 640)
            let selectedSnippets = selectedSnippetsForMove
            let selectedCollections = selectedCollectionsForMove

            MoveToCollectionCard(
                collections: moveTargetCollections(
                    selectedSnippets: selectedSnippets,
                    selectedCollections: selectedCollections
                ),
                showLibraryOption: moveShowsLibraryOption(
                    selectedSnippets: selectedSnippets,
                    selectedCollections: selectedCollections
                ),
                itemCount: selectedSnippets.count + selectedCollections.count,
                onMove: { collection in
                    onMoveSelection?(selectedSnippets, selectedCollections, collection)
                    withAnimation(DSToken.Motion.toggle) {
                        viewModel.clearSelectionAndExitSelectMode()
                    }
                    showMoveSheet = false
                },
                onCancel: { showMoveSheet = false }
            )
            .frame(width: cardWidth, height: cardHeight)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .transition(moveSheetTransition)
        }
    }

    /// Centred sheet, so scaling from the centre is correct. Reduce Motion
    /// keeps the fade and drops the scale.
    private var moveSheetTransition: AnyTransition {
        guard !reduceMotion else { return .opacity }
        return .asymmetric(
            insertion: .opacity.combined(with: .scale(scale: 0.94, anchor: .center)),
            removal: .opacity.combined(with: .scale(scale: 0.97, anchor: .center))
        )
    }

    private var theme: Theme {
        let _ = appearanceSettings.themeColorHex
        return Theme.current(colorScheme)
    }

    /// Deletion just removes the card from the grid; the grid's identity-keyed
    /// animation plays the card's collapse transition, matching what a section
    /// collapse does.
    private func requestDelete(_ snippet: Snippet) {
        onDelete?(snippet) {}
    }

    private func requestPermanentDelete(_ snippet: Snippet) {
        onPermanentDelete?(snippet) {}
    }

    private func subcollectionGrid(_ source: [SnippetCollection]) -> some View {
        let ordered = viewModel.ordered(source)
        // Same identity scheme as the snippet grid — see ``SortedCardID``.
        let ids = ordered.map { sortedCardID($0.persistentModelID) }
        return DSGlassContainer(spacing: 18) {
            LazyVGrid(columns: subcollectionColumns, spacing: 14) {
                ForEach(Array(zip(ids, ordered).enumerated()), id: \.element.0) { index, pair in
                    let collection = pair.1
                    CollapsingSectionItem(index: index, count: ordered.count, hasEntered: hasAnimatedCards) {
                    ZStack {
                        SnippetCollectionCard(
                            collection: collection,
                            isSelected: viewModel.selectedForAction.contains(collection.persistentModelID),
                            inTrashView: isTrashMode,
                            isSelectionMode: viewModel.isSelectMode,
                            onOpen: {
                                if viewModel.isSelectMode || Self.selectionModifierHeld {
                                    handleSelectionClick(collection.persistentModelID)
                                } else {
                                    onSelectCollection?(collection)
                                }
                            },
                            onEdit: {
                                onEditCollection?(collection)
                            },
                            onDelete: {
                                onDeleteCollection?(collection)
                            },
                            onRestore: {
                                onRestoreCollection?(collection)
                            },
                            moveCandidates: availableCollections,
                            onMove: onMoveSelection.map { move in { target in move([], [collection], target) } },
                            onPermanentDelete: {
                                onPermanentDeleteCollection?(collection)
                            }
                        )
                        .overlay {
                            selectionOverlay(for: collection.persistentModelID, cornerRadius: 20)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    }
                    .transition(collectionCellTransition)
                }
            }
            .animation(DSToken.Motion.filterReflow, value: collectionIdentityKey(for: ordered))
            .padding(.horizontal, 18)
            .padding(.top, 18)
            .padding(.bottom, 16)
        }
    }

    /// Identity of one card in a sortable grid — the model, **plus the sort
    /// direction it is being shown in**.
    ///
    /// Folding the direction into the identity is what makes a re-sort animate
    /// like the filter does. With the bare model ID, flipping the sort is a
    /// *move*: SwiftUI keeps each card and animates it to its new slot. That
    /// cannot be drawn correctly in a `LazyVGrid`, which only instantiates the
    /// cells in its visible window — cards arriving from the far end of the
    /// list have no on-screen frame to leave from, so they animate in from
    /// stale geometry, travelling up out of the grid and across the sections
    /// above before dropping into place.
    ///
    /// Carrying the direction makes it a *replacement* instead: every card in
    /// the old order leaves and every card in the new order arrives, each at
    /// its own position, so the grid cross-fades in place exactly the way it
    /// does when a filter changes the set. Nothing travels, so nothing can
    /// travel wrongly, and opacity is bounded — interrupting it mid-flight
    /// re-aims rather than compounding.
    private struct SortedCardID: Hashable {
        let model: PersistentIdentifier
        let oldestFirst: Bool
    }

    private struct StackDisplayItem: Identifiable {
        let snippet: Snippet
        let connectedCount: Int
        let isConnected: Bool
        let id: SortedCardID
    }

    private func sortedCardID(_ model: PersistentIdentifier) -> SortedCardID {
        SortedCardID(model: model, oldestFirst: viewModel.isOldestToNewest)
    }

    /// Flattens the source into display rows: connected snippets are hidden
    /// behind their entry's card (SnippetLinker.stacks) and appear as rows
    /// only while that stack is expanded. Trash stays flat.
    private func stackDisplayItems(_ source: [Snippet]) -> [StackDisplayItem] {
        guard !isTrashMode else {
            return source.map {
                StackDisplayItem(
                    snippet: $0,
                    connectedCount: 0,
                    isConnected: false,
                    id: sortedCardID($0.persistentModelID)
                )
            }
        }
        var added: Set<PersistentIdentifier> = []
        var items: [StackDisplayItem] = []
        for (entry, connected) in SnippetLinker.stacks(in: source) {
            guard added.insert(entry.persistentModelID).inserted else { continue }
            items.append(
                StackDisplayItem(
                    snippet: entry,
                    connectedCount: connected.count,
                    isConnected: false,
                    id: sortedCardID(entry.persistentModelID)
                )
            )
            guard expandedStacks.contains(entry.persistentModelID) else { continue }
            for member in connected where added.insert(member.persistentModelID).inserted {
                items.append(
                    StackDisplayItem(
                        snippet: member,
                        connectedCount: 0,
                        isConnected: true,
                        id: sortedCardID(member.persistentModelID)
                    )
                )
            }
        }
        return items
    }

    private func snippetGrid(_ source: [Snippet]) -> some View {
        let items = stackDisplayItems(source)
        return LazyVGrid(columns: columns, spacing: 18) {
            ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                CollapsingSectionItem(index: index, count: items.count, hasEntered: hasAnimatedCards) {
                    snippetCell(
                        item.snippet,
                        index: index,
                        linkedCount: item.connectedCount,
                        isStackExpanded: expandedStacks.contains(item.snippet.persistentModelID),
                        onToggleStack: { toggleStack(item.snippet.persistentModelID) },
                        isConnected: item.isConnected,
                        collectionTags: collectionTags(for: item.snippet)
                    )
                    .overlay {
                        // Revealed stack members read as part of the group via
                        // a subtle accent ring instead of shapes behind the
                        // glass card (which show through its material).
                        if item.isConnected {
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .strokeBorder(theme.accent.opacity(0.35), lineWidth: 1)
                                .allowsHitTesting(false)
                        }
                    }
                }
                // For cards the filter adds or removes. `CollapsingSectionItem`
                // above covers the two cases it knows about — the one-time
                // gallery entrance, and the section folding shut — but neither
                // fires when the set itself changes underneath, so a filtered-out
                // card simply stopped being rendered.
                .transition(snippetCellTransition)
            }
        }
        .animation(DSToken.Motion.filterReflow, value: snippetIdentityKey(for: source))
        .animation(DSToken.Motion.gridReflow, value: compactCards)
        .padding(.horizontal, 18)
        .padding(.top, 18)
        .padding(.bottom, 18)
    }

    private func snippetCell(
        _ snippet: Snippet,
        index: Int,
        linkedCount: Int = 0,
        isStackExpanded: Bool = false,
        onToggleStack: (() -> Void)? = nil,
        isConnected: Bool = false,
        collectionTags: [SnippetCollection] = []
    ) -> some View {
        ZStack {
                    SnippetCard(
                        snippet: snippet,
                        inTrashView: isTrashMode,
                        isSelectionMode: viewModel.isSelectMode,
                        onRestore: { onRestore?(snippet) },
                        onPermanentDelete: { requestPermanentDelete(snippet) },
                        linkedCount: linkedCount,
                        isStackExpanded: isStackExpanded,
                        onToggleStack: onToggleStack,
                        isConnected: isConnected,
                        collectionTags: collectionTags,
                        isCompact: compactCards
                    )
                    // While selecting, a click anywhere on the card selects it —
                    // its copy, favorite and stack buttons must not catch it.
                    .allowsHitTesting(!viewModel.isSelectMode)
                    // On the card, not the cell: a cell stretches to its row's
                    // tallest card, so a cell-sized ring overshoots shorter cards.
                    .overlay {
                        selectionOverlay(for: snippet.persistentModelID, cornerRadius: 12)
                    }
                }
                .frame(maxWidth: .infinity)
                    // Window position for the detail card's morph. Written to
                    // an unobserved store, so it never re-renders anything.
                    .onGeometryChange(for: CGRect.self) { proxy in
                        proxy.frame(in: .global)
                    } action: { frame in
                        cardGeometry?.entries[snippet.persistentModelID] = .init(
                            frame: frame,
                            linkedCount: linkedCount,
                            isConnected: isConnected,
                            collectionTags: collectionTags
                        )
                    }
                    .opacity(hiddenSnippetID == snippet.persistentModelID ? 0 : 1)
                    .clipShape(
                        UnderChromeClip(cutout: underChromeSnippetID == snippet.persistentModelID
                            ? cardGeometry?.uncoveredRegion(of: snippet.persistentModelID) : nil),
                        style: FillStyle(eoFill: true)
                    )
                    // Hidden and shown in one frame: the morph's copy of the
                    // card takes over exactly where this one stops drawing.
                    .animation(nil, value: hiddenSnippetID == snippet.persistentModelID)
                    .scaleEffect(pressedSnippetID == snippet.persistentModelID ? 0.97 : 1.0)
                    .opacity(pressedSnippetID == snippet.persistentModelID ? 0.92 : 1.0)
                    .zIndex(pressedSnippetID == snippet.persistentModelID ? 2 : 0)
                    // No `.animation(_:value: pressedSnippetID)` here: it would
                    // shadow the tap handler's transactions and flatten the
                    // press/release asymmetry into one symmetric spring.
                    .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .contextMenu {
                        if isTrashMode {
                            Button { onRestore?(snippet) } label: {
                                Label("Put back", systemImage: "arrow.uturn.left")
                            }
                            Button(role: .destructive) { requestPermanentDelete(snippet) } label: {
                                Label("Delete permanently", systemImage: "trash")
                            }
                        } else {
                            Button { onEditSnippet?(snippet) } label: {
                                Label("Edit snippet", systemImage: "pencil")
                            }
                            Menu {
                                if snippet.collections.contains(where: { !$0.isDeleted }) {
                                    Button { onMoveSnippetToLibrary?(snippet) } label: {
                                        Label("All snippets", systemImage: "square.grid.2x2")
                                    }
                                }
                                let targetCollections = availableCollections.filter { target in
                                    !snippet.collections.contains(where: { $0.persistentModelID == target.persistentModelID })
                                }
                                ForEach(targetCollections) { target in
                                    Button { onMoveSnippetToCollection?(snippet, target) } label: {
                                        Label(target.name, systemImage: target.displayIconName)
                                    }
                                }
                            } label: {
                                Label("Move to", systemImage: "folder")
                            }
                            Button { SnippetTransferController.shared.exportSnippets([snippet]) } label: {
                                Label("Export…", systemImage: "square.and.arrow.up")
                            }
                            Button { SnippetTransferController.shared.copyShareLink(snippets: [snippet]) } label: {
                                Label("Copy Share Link", systemImage: "link")
                            }
                            Divider()
                            Button(role: .destructive) { requestDelete(snippet) } label: {
                                Label("Delete snippet", systemImage: "trash")
                            }
                        }
                    }
                    .onTapGesture {
                        if viewModel.isSelectMode || Self.selectionModifierHeld {
                            handleSelectionClick(snippet.persistentModelID)
                            return
                        }
                        
                        // No press animation on open: the detail card opens
                        // over this card at once (and the morph hides it), and
                        // a SwiftUI animation running under the open makes
                        // every glass element in the window refresh per frame.
                        onSelect(snippet)
                    }
    }

    // MARK: - Selection

    /// ⌘ or ⇧ held on click: starts selecting without the "select" chip.
    static var selectionModifierHeld: Bool {
        #if canImport(AppKit)
        !NSEvent.modifierFlags.intersection([.command, .shift]).isEmpty
        #else
        false
        #endif
    }

    /// Everything a selection may hold right now: what select-all picks.
    private var selectableIDs: Set<PersistentIdentifier> {
        Set(displaySnippets.map(\.persistentModelID) + subcollections.map(\.persistentModelID))
    }

    /// Cards in on-screen order — collections first, then each strip's
    /// cards as laid out (stack entries, plus members of expanded stacks) —
    /// for Shift-click ranges.
    private var selectionOrder: [PersistentIdentifier] {
        let collections: [SnippetCollection]
        let snippetSource: [Snippet]
        if searchQuery.isEmpty {
            collections = hasVisibleSubcollections ? subcollections : []
            snippetSource = snippets
        } else {
            collections = selectedLanguages.isEmpty ? searchResultCollections : []
            snippetSource = searchResultSnippets
        }
        return viewModel.ordered(collections).map(\.persistentModelID)
            + snippetSectionSpecs(snippetSource).flatMap { spec in
                stackDisplayItems(spec.snippets).map(\.snippet.persistentModelID)
            }
    }

    private func handleSelectionClick(_ id: PersistentIdentifier) {
        #if canImport(AppKit)
        let extending = NSEvent.modifierFlags.contains(.shift)
        #else
        let extending = false
        #endif
        // Bare: entering select mode animates the top bar through its own
        // scoped `.animation(value: isSelectMode)`, and the badges through
        // theirs. An ambient transaction here would also animate the grid.
        viewModel.handleSelectionClick(id: id, extending: extending, order: selectionOrder)
    }

    /// The select-mode ring and check badge. Always in the hierarchy so it
    /// can fade in with select mode and animate between states, instead of
    /// popping in and out as an `if` would.
    private func selectionOverlay(for id: PersistentIdentifier, cornerRadius: CGFloat) -> some View {
        let isSelected = viewModel.isSelectMode && viewModel.selectedForAction.contains(id)
        return RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            .strokeBorder(theme.accent, lineWidth: 2.5)
            .opacity(isSelected ? 1 : 0)
            .overlay(alignment: .topTrailing) {
                ZStack {
                    Circle()
                        .fill(isSelected ? theme.accent : theme.surfaceElevated.opacity(0.9))
                    Circle()
                        .strokeBorder(isSelected ? Color.clear : theme.textMuted.opacity(0.45), lineWidth: 1.5)
                    Image(systemName: "checkmark")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(.white)
                        .scaleEffect(isSelected ? 1 : 0.4)
                        .opacity(isSelected ? 1 : 0)
                }
                .frame(width: 22, height: 22)
                .padding(DSToken.Spacing.sm)
                .scaleEffect(viewModel.isSelectMode ? 1 : 0.6)
                .opacity(viewModel.isSelectMode ? 1 : 0)
            }
            .allowsHitTesting(false)
            .animation(DSToken.Motion.selection, value: isSelected)
            .animation(DSToken.Motion.toggle, value: viewModel.isSelectMode)
    }

    private func toggleStack(_ entryID: PersistentIdentifier) {
        withAnimation(DSToken.Motion.reveal) {
            if expandedStacks.contains(entryID) {
                expandedStacks.remove(entryID)
            } else {
                expandedStacks.insert(entryID)
            }
        }
    }

    /// Insert/remove transition for a snippet card — the filter adding or
    /// removing one, and, via ``SortedCardID``, the whole grid re-sorting.
    ///
    /// 0.96 and never 0, matching `CollapsingSectionItem`: a card that shrinks
    /// to nothing reads as deletion, where one that recedes slightly reads as
    /// leaving the filter. Reduce Motion keeps the fade and drops the scale.
    private var snippetCellTransition: AnyTransition {
        reduceMotion
            ? .opacity
            : .opacity.combined(with: .scale(scale: 0.96))
    }

    /// Insert/remove transition for a collection card.
    ///
    /// Plain opacity — collection cards are larger and fewer, and the scale the
    /// snippet cards use reads as a pop at that size.
    private var collectionCellTransition: AnyTransition {
        .opacity
    }

    /// Every member, not just count/first/last.
    ///
    /// A collection filter can swap the middle of the grid while leaving the
    /// count and both ends alone — two collections of the same size that share
    /// their first and last card by sort order is not a corner case. Hashing
    /// only the ends left `.animation(_:value:)` seeing no change on exactly
    /// those swaps, so the grid rearranged in one frame. The walk is O(n) over
    /// an array whose cards each cost far more than a hash to lay out.
    private func snippetIdentityKey(for source: [Snippet]) -> Int {
        var hasher = Hasher()
        hasher.combine(source.count)
        for snippet in source {
            hasher.combine(snippet.persistentModelID)
        }
        return hasher.finalize()
    }

    /// Every member, for the reason given on ``snippetIdentityKey(for:)`` — the
    /// ends-only hash this used to be missed exactly the changes that swap the
    /// middle of the strip, and the collections grid is short enough that the
    /// full walk costs nothing next to laying one card out.
    private func collectionIdentityKey(for source: [SnippetCollection]) -> Int {
        var hasher = Hasher()
        hasher.combine(source.count)
        for collection in source {
            hasher.combine(collection.persistentModelID)
        }
        return hasher.finalize()
    }

    /// One strip of the gallery: a header and the grid beneath it.
    ///
    /// The gallery describes its strips as data and renders them from a single
    /// keyed `ForEach`, rather than branching between "flat grid" and
    /// "per-language stack". The arms of an `if` are separate cases of
    /// `_ConditionalContent`, so flipping the language filter used to destroy
    /// the whole strip and build a new one: no card had a previous frame, and
    /// the two trees cross-dissolved on top of each other at different vertical
    /// offsets — a doubled, offset image rather than a reflow.
    private struct SnippetSectionSpec: Identifiable {
        /// What makes a strip survive a filter change.
        ///
        /// ``primary`` belongs only to the unfiltered gallery. Selected
        /// language strips are always keyed by their language, so removing one
        /// leaves the surviving strips intact and lets them reflow into place
        /// instead of changing one strip's title in place.
        enum ID: Hashable {
            case primary
            case language(SupportedLanguage)
        }

        var id: ID
        let title: String
        let icon: String
        let tint: Color
        let isExpanded: Binding<Bool>
        let snippets: [Snippet]

        /// Stable for the lifetime of this strip, so the glass container can
        /// preserve it while neighboring strips are inserted or removed.
        var glassID: String {
            switch id {
            case .primary: "section.primary"
            case .language(let language): "section.language.\(language.rawValue)"
            }
        }
    }

    /// The collections a card names beside its title. A language filter, or a
    /// filter on several collections, pulls snippets out of their collections
    /// and mixes them in one grid, so those are the times the card has to say
    /// where each one lives — and not inside a single collection, where every
    /// card would carry the same tag.
    private func collectionTags(for snippet: Snippet) -> [SnippetCollection] {
        let mixesCollections = !selectedLanguages.isEmpty || selectedSearchCollections.count > 1
        guard mixesCollections, onBack == nil, !isTrashMode else { return [] }
        return snippet.collections
            .filter { !$0.isDeleted }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    private func snippetSectionSpecs(_ source: [Snippet]) -> [SnippetSectionSpec] {
        let ordered = viewModel.ordered(source)

        // Strips split by language only when a language filter asks for them.
        // A collection filter keeps one grid: `lang:` strips appearing on a
        // collection pick read as language filters switching on, and the
        // cards' collection tags already say where each snippet lives.
        guard !selectedLanguages.isEmpty else {
            return [
                SnippetSectionSpec(
                    id: .primary,
                    title: "Snippets",
                    icon: "square.stack.3d.up",
                    tint: theme.textMuted,
                    isExpanded: $isSnippetsSectionExpanded,
                    snippets: ordered
                )
            ]
        }

        return viewModel.languageGroups(ordered, preferredOrder: orderedSelectedLanguages).map { group in
            let language = group.language
            let baseAccent = Color(hex: language.accentHex) ?? theme.accent
            let accent = colorScheme == .dark
                ? baseAccent.saturation(3.0).brightness(0.22)
                : baseAccent.saturation(3.0).brightness(-0.15)

            return SnippetSectionSpec(
                id: .language(language),
                title: "lang:\(language.rawValue.lowercased())",
                icon: language.symbolName,
                tint: accent,
                isExpanded: languageSectionExpansion(language),
                snippets: group.snippets
            )
        }
    }

    private func languageSectionExpansion(_ language: SupportedLanguage) -> Binding<Bool> {
        Binding(
            get: { !expandedLanguageSections.contains(language.rawValue) },
            set: { newValue in
                if newValue {
                    expandedLanguageSections.remove(language.rawValue)
                } else {
                    expandedLanguageSections.insert(language.rawValue)
                }
            }
        )
    }

    /// Keeps external sidebar changes coherent with the gallery's tap order.
    /// The set is still the source of truth for filtering; this array only
    /// supplies a stable visual rank for the selected languages.
    private func syncLanguageSelectionOrder() {
        let retained = languageSelectionOrder.filter { selectedLanguages.contains($0) }
        let retainedSet = Set(retained)
        let additions = selectedLanguages
            .filter { !retainedSet.contains($0) }
            .sorted { $0.rawValue.localizedCaseInsensitiveCompare($1.rawValue) == .orderedAscending }
        languageSelectionOrder = retained + additions
    }

    private var orderedSelectedLanguages: [SupportedLanguage] {
        let retained = languageSelectionOrder.filter { selectedLanguages.contains($0) }
        let retainedSet = Set(retained)
        let additions = selectedLanguages
            .filter { !retainedSet.contains($0) }
            .sorted { $0.rawValue.localizedCaseInsensitiveCompare($1.rawValue) == .orderedAscending }
        return retained + additions
    }

    /// The filter strip keeps the stable catalog order. Tap recency only ranks
    /// the gallery sections, so the controls themselves never move underneath
    /// the user's pointer.
    private var languagesForFilterBar: [SupportedLanguage] {
        availableLanguages
    }

    private func toggleLanguage(_ language: SupportedLanguage) {
        withAnimation(DSToken.Motion.filterReflow) {
            if selectedLanguages.contains(language) {
                selectedLanguages.remove(language)
                languageSelectionOrder.removeAll { $0 == language }
            } else {
                // The all-snippets view starts in the uncategorized-only
                // scope. A language filter is an explicit request to see that
                // language wherever it lives, including inside collections.
                // Clear that implicit scope before the gallery recomputes.
                showUncategorizedOnly = false
                selectedLanguages.insert(language)
                languageSelectionOrder.removeAll { $0 == language }
                // Newest selection first: tapping Metal after HTML puts Metal
                // above HTML in both the filter row and the gallery sections.
                languageSelectionOrder.insert(language, at: 0)
            }
        }
    }

    private func clearLanguageSelection() {
        withAnimation(DSToken.Motion.filterReflow) {
            selectedLanguages.removeAll()
            languageSelectionOrder.removeAll()
        }
    }

    /// Insert/remove transition for a whole strip.
    ///
    /// Asymmetric on purpose. A symmetric fade puts the outgoing strip and the
    /// incoming one at roughly half opacity together for most of the change, and
    /// because they sit at different vertical offsets that reads as one doubled,
    /// smeared gallery. The layout already has an interruptible reflow spring;
    /// the section itself only fades, so its tinted glass is never drawn at a
    /// partially scaled geometry while the cards are settling into place.
    private var sectionStripTransition: AnyTransition {
        guard !reduceMotion else {
            return .opacity.animation(DSToken.Motion.sectionItemExit)
        }
        return .asymmetric(
            insertion: .opacity.animation(DSToken.Motion.entrance),
            removal: .opacity.animation(DSToken.Motion.sectionItemExit)
        )
    }

    @ViewBuilder
    private func snippetSections(_ source: [Snippet]) -> some View {
        let specs = snippetSectionSpecs(source)
        ForEach(specs) { spec in
            GallerySection(
                title: spec.title,
                count: spec.snippets.count,
                icon: spec.icon,
                tint: spec.tint,
                actionIcon: compactCards ? "rectangle.expand.vertical" : "rectangle.compress.vertical",
                // Bare, no `withAnimation`: the grid owns this change with its
                // own scoped `gridReflow` (see `snippetGrid`), and an ambient
                // transaction would put the strip chrome on a different curve
                // from the cards it holds.
                action: { compactCards.toggle() },
                actionHelp: compactCards ? "Show code previews" : "Compact cards",
                isExpanded: spec.isExpanded,
                animation: DSToken.Motion.collapse,
                glassID: spec.glassID,
                glassNamespace: sectionGlass
            ) {
                snippetGrid(spec.snippets)
            }
            .transition(sectionStripTransition)
        }
        .animation(DSToken.Motion.filterReflow, value: specs.map(\.id))
    }

    /// Shown once Sparkle finds an update (on its own daily check or a manual
    /// one) and until the user installs or skips it. Clicking it brings up
    /// Sparkle's update window for that version.
    @ViewBuilder
    private var updateTag: some View {
        #if !APP_STORE
        if !isTrashMode, !viewModel.isSelectMode,
           let version = UpdateController.shared.availableVersion {
            FilterTag(
                label: "update \(version)",
                icon: "arrow.down.circle",
                accent: theme.accent,
                isSelected: true
            ) {
                UpdateController.shared.checkForUpdates()
            }
            .help("Snippets \(version) is available")
            .accessibilityLabel("Update to Snippets \(version)")
            .transition(.opacity)
        }
        #endif
    }

    private var topBar: some View {
        DSGlassContainer(spacing: 10) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 10) {
                    if let onBack {
                        // Its own container, no glass ID: inside the bar's
                        // container the button's glass was morphed out of the
                        // search bar's on the container's schedule — the
                        // chevron surfaced inside the search field and slid
                        // out late while the field jumped. Isolated, the
                        // glass renders with the view, on SwiftUI's curve.
                        DSGlassContainer(spacing: 0) {
                            BackButton(
                                action: onBack,
                                accessibilityLabel: "Back to all snippets",
                                style: .square
                            )
                        }
                        // Horizontal padding only: vertical padding would
                        // make the back button taller than the search bar,
                        // growing the row and shifting the filter tags down
                        // when a collection is open.
                        .padding(.horizontal, DSToken.Spacing.xs)
                        .transition(backButtonTransition)
                    }

                    // Isolated for the same reason as the back button: inside
                    // the bar's container the field's glass and text lagged the
                    // layout by ~13 frames, then jumped into place.
                    DSGlassContainer(spacing: 0) {
                        searchBar
                    }
                    .frame(maxWidth: .infinity)
                    
                    HStack(spacing: 8) {
                        updateTag

                        FilterTag(
                            label: viewModel.isSelectMode ? "done" : "select",
                            icon: viewModel.isSelectMode ? "checkmark.circle" : "checklist",
                            accent: viewModel.isSelectMode ? theme.accent : theme.textMuted,
                            isSelected: viewModel.isSelectMode
                        ) {
                            withAnimation(DSToken.Motion.toggle) {
                                viewModel.toggleSelectMode()
                            }
                        }

                        if viewModel.isSelectMode {
                            let isAllSelected = viewModel.selectedForAction.count == (displaySnippets.count + subcollections.count) && (!displaySnippets.isEmpty || !subcollections.isEmpty)
                            FilterTag(
                                label: isAllSelected ? "deselect all" : "select all",
                                icon: isAllSelected ? "circle.dashed" : "checkmark.circle.fill",
                                accent: theme.textMuted,
                                isSelected: isAllSelected
                            ) {
                                // Bare: the check badges animate on their own
                                // scoped curve (see `selectionOverlay`).
                                viewModel.setAllSelected(
                                    !isAllSelected,
                                    ids: displaySnippets.map(\.persistentModelID) + subcollections.map(\.persistentModelID)
                                )
                            }
                            .transition(.opacity)

                            if isTrashMode {
                                FilterTag(
                                    label: "put back (\(viewModel.selectedForAction.count))",
                                    icon: "arrow.uturn.left",
                                    accent: theme.accent,
                                    isSelected: false
                                ) {
                                    let toRestoreSnippets = viewModel.selectedSnippets(from: displaySnippets)
                                    let toRestoreCollections = viewModel.selectedCollections(from: subcollections)
                                    for snip in toRestoreSnippets { onRestore?(snip) }
                                    for coll in toRestoreCollections { onRestoreCollection?(coll) }
                                    withAnimation(DSToken.Motion.toggle) {
                                        viewModel.clearSelectionAndExitSelectMode()
                                    }
                                }
                                .disabled(viewModel.selectedForAction.isEmpty)
                                .opacity(viewModel.selectedForAction.isEmpty ? 0.5 : 1.0)
                                .transition(.opacity)
                            }

                            if !isTrashMode {
                                FilterTag(
                                    label: "move (\(viewModel.selectedForAction.count))",
                                    icon: "folder",
                                    accent: theme.accent,
                                    isSelected: false
                                ) {
                                    showMoveSheet = true
                                }
                                .disabled(viewModel.selectedForAction.isEmpty)
                                .opacity(viewModel.selectedForAction.isEmpty ? 0.5 : 1.0)
                                .transition(.opacity)
                            }

                            if !isTrashMode {
                                FilterTag(
                                    label: "export (\(viewModel.selectedForAction.count))",
                                    icon: "square.and.arrow.up",
                                    accent: theme.accent,
                                    isSelected: false
                                ) {
                                    let exported = SnippetTransferController.shared.exportSnippets(
                                        viewModel.selectedSnippets(from: displaySnippets),
                                        collections: viewModel.selectedCollections(from: subcollections)
                                    )
                                    if exported {
                                        withAnimation(DSToken.Motion.toggle) {
                                            viewModel.clearSelectionAndExitSelectMode()
                                        }
                                    }
                                }
                                .disabled(viewModel.selectedForAction.isEmpty)
                                .opacity(viewModel.selectedForAction.isEmpty ? 0.5 : 1.0)
                                .transition(.opacity)

                                FilterTag(
                                    label: "share link",
                                    icon: "link",
                                    accent: theme.accent,
                                    isSelected: false
                                ) {
                                    SnippetTransferController.shared.copyShareLink(
                                        snippets: viewModel.selectedSnippets(from: displaySnippets),
                                        collections: viewModel.selectedCollections(from: subcollections)
                                    )
                                }
                                .disabled(viewModel.selectedForAction.isEmpty)
                                .opacity(viewModel.selectedForAction.isEmpty ? 0.5 : 1.0)
                                .transition(.opacity)
                            }

                            FilterTag(
                                label: "delete (\(viewModel.selectedForAction.count))",
                                icon: "trash",
                                accent: .red,
                                isSelected: false
                            ) {
                                let toDeleteSnippets = viewModel.selectedSnippets(from: displaySnippets)
                                let toDeleteCollections = viewModel.selectedCollections(from: subcollections)
                                let exitSelectMode = {
                                    withAnimation(DSToken.Motion.toggle) {
                                        viewModel.clearSelectionAndExitSelectMode()
                                    }
                                }
                                if isTrashMode {
                                    for snip in toDeleteSnippets {
                                        requestPermanentDelete(snip)
                                    }
                                    for coll in toDeleteCollections { onPermanentDeleteCollection?(coll) }
                                    exitSelectMode()
                                } else if let onDeleteSelection {
                                    // Runs only once the delete is confirmed (or
                                    // at once when no dialog is needed): cancelling
                                    // the dialog keeps the selection.
                                    onDeleteSelection(toDeleteSnippets, toDeleteCollections, exitSelectMode)
                                } else {
                                    for snip in toDeleteSnippets {
                                        requestDelete(snip)
                                    }
                                    for coll in toDeleteCollections { onDeleteCollection?(coll) }
                                    exitSelectMode()
                                }
                            }
                            .disabled(viewModel.selectedForAction.isEmpty)
                            .opacity(viewModel.selectedForAction.isEmpty ? 0.5 : 1.0)
                            .transition(.opacity)
                        }

                        if !viewModel.isSelectMode {
                            FilterTag(
                                label: viewModel.isOldestToNewest ? "sort:oldest" : "sort:newest",
                                icon: viewModel.isOldestToNewest ? "arrow.up" : "arrow.down",
                                accent: theme.textMuted,
                                isSelected: false
                            ) {
                                // The row below still animates its own reflow —
                                // the label swaps width between "sort:newest" and
                                // "sort:oldest" — through the scoped
                                // `.animation(_:value:)` on this HStack.
                                viewModel.isOldestToNewest.toggle()
                            }
                            .transition(.opacity)

                            if !isTrashMode {
                                FilterTag(
                                    label: (selectedSearchCollections.isEmpty && !showUncategorizedOnly) ? "collections:all" : (showUncategorizedOnly ? "collections:none" : "collections:\(selectedSearchCollections.count)"),
                                    icon: "folder",
                                    accent: theme.textMuted,
                                    isSelected: !selectedSearchCollections.isEmpty || showUncategorizedOnly,
                                    // Widest of all / none / a two-digit count,
                                    // so opening a collection (none → all)
                                    // doesn't shift select and sort sideways.
                                    reservedLabel: "collections:none"
                                ) {
                                    viewModel.isShowingCollectionFilter.toggle()
                                }
                                .popover(isPresented: $viewModel.isShowingCollectionFilter, arrowEdge: .bottom) {
                                    // No presentationBackground override: the system
                                    // popover already provides native Liquid Glass.
                                    collectionFilterPopover
                                }
                                .transition(.opacity)

                                FilterTag(
                                    label: "favorites",
                                    icon: showFavoritesOnly ? "star.fill" : "star",
                                    accent: Color(red: 1.0, green: 0.80, blue: 0.20),
                                    isSelected: showFavoritesOnly
                                ) {
                                    withAnimation(DSToken.Motion.filterReflow) {
                                        showFavoritesOnly.toggle()
                                    }
                                }
                                .transition(.opacity)
                            }
                        }
                    }
                }
                .animation(DSToken.Motion.reveal, value: onBack != nil)
                .animation(DSToken.Motion.toggle, value: viewModel.isSelectMode)
                .animation(DSToken.Motion.toggle, value: viewModel.isOldestToNewest)
                if !availableLanguages.isEmpty {
                    filterBar
                }
            }
        }
        .padding(.horizontal, 40)
        .padding(.top, 12)
        .padding(.bottom, 12)
        .liquidGlassBar(divider: .bottom)
    }

    private var collectionFilterPopover: some View {
        VStack(alignment: .leading, spacing: 0) {
            collectionFilterSearchField
                .padding(.horizontal, 14)
                .padding(.top, 14)
                .padding(.bottom, 8)

            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    if collectionFilterQuery.isEmpty {
                        systemFiltersSection
                    }
                    if !collectionFilterMatches.isEmpty {
                        collectionFilterSection(
                            "Collections",
                            collections: collectionFilterMatches
                        )
                    }

                    if collectionFilterMatches.isEmpty {
                        HStack(spacing: 8) {
                            Image(systemName: "magnifyingglass")
                            Text(collectionFilterQuery.isEmpty ? "No collections" : "No matches")
                        }
                        .font(Sans.font(size: 13, weight: .medium))
                        .foregroundStyle(theme.textMuted)
                        .frame(maxWidth: .infinity, minHeight: 68)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.bottom, 9)
            }
            .frame(height: collectionFilterListHeight)

            if isFilterSelected {
                VStack(spacing: 0) {
                    Rectangle()
                        .fill(.white.opacity(colorScheme == .dark ? 0.12 : 0.34))
                        .frame(height: 1)

                    Button {
                        guard isFilterSelected else { return }
                        if let onClearSelection = onClearSelection {
                            onClearSelection()
                        } else {
                            selectedSearchCollections.removeAll()
                            showUncategorizedOnly = false
                        }
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "xmark.circle")
                            Text("Clear Selection")
                            Spacer()
                            Text("\(selectedFilterCount)")
                                .monospacedDigit()
                                // The one number in this popover that changes
                                // while the user watches it. Monospaced digits
                                // already hold the width, so the digit can roll
                                // in place instead of teleporting. Keyed on the
                                // count alone: the popover's own
                                // `.animation(_:value: isFilterSelected)` above
                                // only fires when the footer appears or leaves,
                                // never on 1 → 2.
                                .contentTransition(.numericText())
                                .animation(DSToken.Motion.selection, value: selectedFilterCount)
                        }
                        .font(Sans.font(size: 13, weight: .semibold))
                        .foregroundStyle(theme.text)
                        .padding(.horizontal, 14)
                        .frame(height: 53)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(CollectionFilterRowButtonStyle(accent: theme.textMuted, cornerRadius: 0))
                }
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .frame(width: collectionFilterPopoverWidth)
        .fixedSize(horizontal: false, vertical: true)
        .animation(DSToken.Motion.toggle, value: isFilterSelected)
        .animation(DSToken.Motion.toggle, value: collectionFilterMatches.count)
        .onDisappear {
            collectionFilterSearchText = ""
        }
    }

    private var collectionFilterSearchField: some View {
        HStack(spacing: 10) {
            Image(systemName: "line.3.horizontal.decrease.circle")
                .font(Sans.font(size: 13, weight: .semibold))
                .foregroundStyle(theme.textMuted)
                .frame(width: 16)

            TextField("Filter", text: $collectionFilterSearchText)
                .textFieldStyle(.plain)
                .font(Sans.font(size: 15, weight: .semibold))
                .foregroundStyle(theme.text)

            if !collectionFilterSearchText.isEmpty {
                Button {
                    collectionFilterSearchText = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(Sans.font(size: 12, weight: .semibold))
                        .foregroundStyle(theme.textFaint)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 8)
        .frame(height: 30)
        .liquidGlassSurface(
            in: RoundedRectangle(cornerRadius: 8, style: .continuous),
            interactive: true,
            borderOpacity: colorScheme == .dark ? 0.12 : 0.24,
            shadowRadius: 2,
            shadowY: 1
        )
    }

    @ViewBuilder
    private var systemFiltersSection: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text("System")
                .font(Sans.font(size: 13, weight: .semibold))
                .foregroundStyle(theme.textMuted)
                .padding(.horizontal, 12)
                .padding(.top, 2)
                .padding(.bottom, 3)

            Button {
                showUncategorizedOnly.toggle()
                if showUncategorizedOnly {
                    selectedSearchCollections.removeAll()
                }
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: "checkmark")
                        .font(Sans.font(size: 13, weight: .semibold))
                        .foregroundStyle(theme.text)
                        .opacity(showUncategorizedOnly ? 1 : 0)
                        .scaleEffect(showUncategorizedOnly ? 1 : 0.7)
                        .frame(width: 18)

                    CollectionIconView(
                        iconName: "tray",
                        color: theme.textMuted,
                        size: 14,
                        isSelected: false
                    )
                    .frame(width: 22, height: 22)

                    Text("No Collection")
                        .font(Sans.font(size: 14, weight: showUncategorizedOnly ? .semibold : .medium))
                        .foregroundStyle(theme.text)
                        .lineLimit(1)
                        .truncationMode(.tail)

                    Spacer(minLength: 8)
                }
                .padding(.leading, 12)
                .padding(.trailing, 12)
                .frame(height: 34)
                .background {
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(showUncategorizedOnly ? theme.textMuted.opacity(colorScheme == .dark ? 0.18 : 0.12) : Color.clear)
                }
                .contentShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                // Scoped to this row, so the transaction stays inside the
                // popover — see `collectionFilterRow` for why the mutation
                // above stays bare.
                .animation(DSToken.Motion.selection, value: showUncategorizedOnly)
            }
            .buttonStyle(CollectionFilterRowButtonStyle(accent: theme.textMuted))
        }
    }

    private func collectionFilterSection(_ title: String, collections: [SnippetCollection]) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(Sans.font(size: 13, weight: .semibold))
                .foregroundStyle(theme.textMuted)
                .padding(.horizontal, 12)
                .padding(.top, 2)
                .padding(.bottom, 3)

            ForEach(collections) { collection in
                collectionFilterRow(collection)
            }
        }
    }

    /// Picking a collection must **not** wrap the mutation in `withAnimation`,
    /// for the reason spelled out above `filterBar`: this rewrites the whole
    /// gallery sitting behind the popover, and the grid already declares
    /// `filterReflow` on its own identity key. An ambient transaction here would
    /// hand the cards this row's 120ms `selection` curve instead.
    ///
    /// So the row animates itself. The scoped `.animation(_:value: isSelected)`
    /// below stays inside the popover, and covers the two things that used to
    /// change between frames with nothing in between: the fill behind the row,
    /// and the checkmark.
    ///
    /// The checkmark fades *and* scales rather than fading a `.clear`
    /// foreground in and out — a glyph that only fades reads as a smudge
    /// resolving, where one that also grows the last 30% reads as a check
    /// landing. It sits in a fixed 18pt frame, so the scale never reflows the
    /// row next to it.
    private func collectionFilterRow(_ collection: SnippetCollection) -> some View {
        let isSelected = selectedSearchCollections.contains(collection.persistentModelID)
        let accent = collection.displayColor
        let activeCount = collection.snippets.count(where: { $0.deletedAt == nil })

        return Button {
            if isSelected {
                selectedSearchCollections.remove(collection.persistentModelID)
            } else {
                selectedSearchCollections.insert(collection.persistentModelID)
                showUncategorizedOnly = false
            }
        } label: {
            HStack(spacing: 10) {
                Image(systemName: "checkmark")
                    .font(Sans.font(size: 13, weight: .semibold))
                    .foregroundStyle(theme.text)
                    .opacity(isSelected ? 1 : 0)
                    .scaleEffect(isSelected ? 1 : 0.7)
                    .frame(width: 18)

                CollectionIconView(
                    iconName: collection.displayIconName,
                    color: accent,
                    size: 14,
                    isSelected: false
                )
                .frame(width: 22, height: 22)

                Text(collection.name)
                    .font(Sans.font(size: 14, weight: isSelected ? .semibold : .medium))
                    .foregroundStyle(theme.text)
                    .lineLimit(1)
                    .truncationMode(.tail)

                Spacer(minLength: 8)

                Text("\(activeCount)")
                    .font(Mono.font(size: 11, weight: .semibold))
                    .foregroundStyle(theme.textMuted)
                    .monospacedDigit()
            }
            .padding(.leading, 12)
            .padding(.trailing, 12)
            .frame(height: 34)
            .background {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(isSelected ? accent.opacity(colorScheme == .dark ? 0.18 : 0.12) : Color.clear)
            }
            .contentShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
            .animation(DSToken.Motion.selection, value: isSelected)
        }
        .buttonStyle(CollectionFilterRowButtonStyle(accent: accent))
    }

    private var searchBar: some View {
        HStack(spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(Mono.font(size: 10, weight: .semibold))
                Text("snippets")
                    .font(Mono.font(size: 11, weight: .semibold))
            }
            .foregroundStyle(theme.text)
            // Keep the "snippets" label at full width; the flexible text field
            // and its helper placeholder absorb any shrinking as the window
            // narrows, so only the helper text truncates.
            .fixedSize()

            Text(">")
                .font(Mono.font(size: 12, weight: .bold))
                .foregroundStyle(searchFocused ? theme.text : theme.safeAccentText(theme.accent))

            TextField("", text: $searchText)
                .textFieldStyle(.plain)
                .focused($searchFocused)
                .font(Mono.font(size: 13))
                .foregroundStyle(theme.text)
                .tint(searchFocused ? theme.safeAccentText(theme.accent) : theme.accent)
                .overlay(alignment: .leading) {
                    if searchText.isEmpty {
                        Text("search title, description, or code…")
                            .font(Mono.font(size: 13))
                            .foregroundStyle(colorScheme == .dark ? theme.text.opacity(0.72) : theme.textMuted.opacity(0.95))
                            .lineLimit(1)
                            .truncationMode(.tail)
                            .allowsHitTesting(false)
                    }
                }

            if !searchText.isEmpty {
                Button { searchText = "" } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(Mono.font(size: 12))
                        .foregroundStyle(theme.textMuted)
                }
                .buttonStyle(.plain)
            }

            Text(searchFocused ? "esc" : "⌘F")
                .font(Mono.font(size: 10, weight: .semibold))
                .foregroundStyle(searchFocused ? theme.textMuted : theme.text.opacity(0.78))
        }
        .padding(.horizontal, 14)
        .frame(height: 32)
        .liquidGlassSurface(
            in: RoundedRectangle(cornerRadius: 7, style: .continuous),
            interactive: true,
            // Glass only, like the chips beside it: rim, fills and shadow are
            // static layers that stay put while the glass morphs. Focus is
            // shown by tinting the glass itself.
            borderOpacity: 0,
            shadowRadius: 0,
            shadowY: 0,
            glassTint: searchFocused ? theme.accent.opacity(colorScheme == .dark ? 0.35 : 0.25) : nil,
            drawsFills: false
        )
        .contentShape(Rectangle())
        // The chips' press, scaled for a full-width bar: 0.95 on something
        // this wide reads as a lurch, so it squeezes by the same few points
        // a chip does instead. A field isn't a Button, so the press comes
        // from a zero-distance drag that runs alongside the field's own clicks.
        .scaleEffect(isSearchBarPressed ? 0.985 : 1)
        .animation(DSToken.Motion.press, value: isSearchBarPressed)
        .simultaneousGesture(
            DragGesture(minimumDistance: 0)
                .onChanged { _ in if !isSearchBarPressed { isSearchBarPressed = true } }
                .onEnded { _ in isSearchBarPressed = false }
        )
        .onTapGesture { searchFocused = true }
    }

    /// Selecting a language and changing favorite visibility update the whole
    /// gallery, so the filter row and the card reflow share one interruptible
    /// spring. This keeps the header, glass frame, and cards on the same path
    /// when filters are tapped again before the previous transition settles.
    private var filterBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            DSGlassContainer(spacing: 8) {
                HStack(spacing: 8) {
                    FilterTag(
                        label: "lang:all",
                        icon: "asterisk",
                        accent: theme.accent,
                        selectedFillAccent: theme.accent.blended(with: .black, ratio: 0.1),
                        isSelected: selectedLanguages.isEmpty
                    ) {
                        clearLanguageSelection()
                    }
                    ForEach(languagesForFilterBar) { language in
                        let baseAccent = Color(hex: language.accentHex) ?? theme.accent
                        let accent = colorScheme == .dark 
                            ? baseAccent.saturation(3.0).brightness(0.22)
                            : baseAccent.saturation(3.0).brightness(-0.15)
                        let selectedAccent = (Color(hex: language.accentHexSelectedFill) ?? accent)
                            .saturation(2.5)
                            .brightness(0.15)
                        FilterTag(
                            label: "lang:\(language.rawValue.lowercased())",
                            icon: language.symbolName,
                            accent: accent,
                            foregroundAccent: colorScheme == .dark ? .white : accent.blended(with: .black, ratio: 0.18),
                            selectedFillAccent: selectedAccent,
                            isSelected: selectedLanguages.contains(language)
                        ) {
                            toggleLanguage(language)
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 6)
                .animation(DSToken.Motion.filterReflow, value: selectedLanguages)
            }
            .padding(.vertical, 6)
        }
        .scrollClipDisabled()
        .frame(height: 48)
    }

    private var emptyState: some View {
        VStack(spacing: 16) {
            Text(isTrashMode ? "// trash is empty" : "// no snippets yet")
                .font(Mono.font(size: 13, weight: .semibold))
                .foregroundStyle(theme.comment)
            if !isTrashMode {
                Button { onNew?() } label: {
                    Text("new snippet")
                        .font(Mono.font(size: 13, weight: .semibold))
                        .padding(.horizontal, 18)
                        .padding(.vertical, 10)
                        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(theme.surface))
                }
                .buttonStyle(.plain)
            }
        }
        .frame(maxWidth: 480)
        .padding(DSToken.Spacing.xl)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(theme.surface.opacity(0.6)))
    }

    @ViewBuilder
    private var fab: some View {
        if !isTrashMode {
            Button(action: { onNew?() }) {
                HStack(spacing: 8) {
                    Image(systemName: "plus")
                        .font(Mono.font(size: 14, weight: .bold))
                    Text("new snippet")
                        .font(Mono.font(size: 13, weight: .semibold))
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 11)
                .foregroundStyle(colorScheme == .dark ? .white : theme.text)
                .liquidGlassSurface(
                    in: RoundedRectangle(cornerRadius: 12, style: .continuous),
                    tint: theme.accent,
                    interactive: true,
                    borderOpacity: colorScheme == .dark ? 0.26 : 0.46,
                    shadowRadius: fabHovered ? 16 : 10,
                    shadowY: fabHovered ? 8 : 5
                )
                .overlay {
                    if colorScheme == .light {
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(theme.accent.opacity(0.12))
                            .allowsHitTesting(false)
                    }
                }
            }
            .buttonStyle(.plain)
            .keyboardShortcut("n", modifiers: .command)
            .disabled(showMoveSheet)
            // Hover is high-frequency: a small, well-damped lift reads as
            // responsive. The old 0.6 damping overshot and wobbled, which is
            // the wrong personality for the rest of the glass chrome.
            .scaleEffect(fabHovered && !reduceMotion ? 1.03 : 1.0)
            .animation(DSToken.Motion.hover, value: fabHovered)
            .onHover { fabHovered = $0 }
        }
    }

}

private struct MoveToCollectionCard: View {
    @Environment(\.colorScheme) private var colorScheme
    let collections: [SnippetCollection]
    let showLibraryOption: Bool
    let itemCount: Int
    let onMove: (SnippetCollection?) -> Void
    let onCancel: () -> Void

    @State private var searchText: String = ""
    @State private var hoveredRowID: PersistentIdentifier? = nil
    @State private var isLibraryRowHovered: Bool = false

    private var theme: Theme { Theme.current(colorScheme) }

    private var rows: [CollectionMoveRow] {
        searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? MoveCollectionTree.rows(from: collections)
            : MoveCollectionTree.searchRows(from: collections, matching: searchText)
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                if showLibraryOption {
                    libraryRow
                    if !rows.isEmpty {
                        divider
                    }
                }

                if rows.isEmpty {
                    Text("no matching collections")
                        .font(Mono.font(size: 11, weight: .semibold))
                        .foregroundStyle(theme.textMuted)
                        .frame(maxWidth: .infinity, minHeight: 60)
                } else {
                    ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                        collectionRow(row)
                        if index < rows.count - 1 {
                            divider
                        }
                    }
                }
            }
            // The list sits `DSSheet.contentInset` in from the card's
            // bottom corners, so it takes the concentric panel radius.
            .liquidGlassSurface(
                in: DSSheet.panelShape,
                shadowRadius: 8,
                shadowY: 4
            )
            .clipShape(DSSheet.panelShape)
            .padding(.horizontal, DSSheet.contentInset)
            .padding(.top, 8)
            .dsSheetBarInset()
            .padding(.bottom, DSSheet.contentInset)
        }
        // Keep the scroller on the straight part of the card's edge.
        .contentMargins(.bottom, DSSheet.cornerRadius / 2, for: .scrollIndicators)
        .contentMargins(.trailing, 3, for: .scrollIndicators)
        // Header and filter sit on a Liquid Glass bar the list scrolls up
        // under, as under a window toolbar. (See `dsSheetScrollHeader`.)
        .dsSheetScrollHeader {
            VStack(spacing: 12) {
                DSSheetHeader(onClose: onCancel) {
                    Text(titleText)
                        .font(Sans.font(size: 14, weight: .semibold))
                        .foregroundStyle(theme.text)
                }
                searchField
                    .padding(.horizontal, DSSheet.contentInset)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .dsSheetCard()
    }

    private var titleText: String {
        itemCount == 1 ? "Move 1 Item" : "Move \(itemCount) Items"
    }

    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(Mono.font(size: 10, weight: .semibold))
                .foregroundStyle(theme.textMuted)
            TextField(
                "",
                text: $searchText,
                prompt: Text("filter collections…")
                    .font(Mono.font(size: 11))
                    .foregroundColor(theme.textMuted.opacity(0.85))
            )
            .textFieldStyle(.plain)
            .font(Mono.font(size: 12))
            .foregroundStyle(theme.text)
            .tint(theme.accent)
            if !searchText.isEmpty {
                Button {
                    searchText = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(Mono.font(size: 11))
                        .foregroundStyle(theme.textMuted)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 14)
        .frame(height: 32)
        .liquidGlassSurface(
            in: Capsule(style: .continuous),
            interactive: true,
            shadowRadius: 6,
            shadowY: 3
        )
    }

    private var divider: some View {
        Rectangle()
            .fill(theme.border)
            .frame(height: 1)
    }

    private var libraryRow: some View {
        Button(action: { onMove(nil) }) {
            HStack(spacing: 10) {
                Image(systemName: "square.grid.2x2")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(theme.accent)
                    .frame(width: 22, height: 22)

                Text("All Snippets")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(theme.text)

                Spacer()

                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(theme.textFaint)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .contentShape(Rectangle())
            .background(isLibraryRowHovered ? theme.accent.opacity(colorScheme == .dark ? 0.12 : 0.08) : .clear)
        }
        .buttonStyle(.plain)
        .onHover { isLibraryRowHovered = $0 }
    }

    private func collectionRow(_ row: CollectionMoveRow) -> some View {
        let collection = row.collection
        let snippetCount = collection.snippets.count { $0.deletedAt == nil }
        let isHovered = hoveredRowID == row.id
        return Button(action: { onMove(collection) }) {
            HStack(spacing: 10) {
                // Tree guides: a vertical rule per ancestor level, then an
                // elbow marking this row as a child of the row above it.
                if row.depth > 0 {
                    HStack(spacing: 0) {
                        ForEach(0..<row.depth, id: \.self) { level in
                            Group {
                                if level == row.depth - 1 {
                                    Image(systemName: "arrow.turn.down.right")
                                        .font(.system(size: 10, weight: .semibold))
                                        .foregroundStyle(theme.textFaint)
                                } else {
                                    Rectangle()
                                        .fill(theme.border)
                                        .frame(width: 1, height: 18)
                                }
                            }
                            .frame(width: 18)
                        }
                    }
                }

                Image(systemName: collection.displayIconName)
                    .font(.system(size: row.depth == 0 ? 14 : 12, weight: .semibold))
                    .foregroundStyle(collection.displayColor)
                    .frame(width: 22, height: 22)

                Text(collection.name)
                    .font(.system(size: row.depth == 0 ? 13 : 12.5, weight: .medium))
                    .foregroundStyle(theme.text)

                Spacer()

                Text("\(snippetCount)")
                    .font(Mono.font(size: 10, weight: .semibold))
                    .foregroundStyle(theme.textFaint)

                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(theme.textFaint)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .contentShape(Rectangle())
            .background(isHovered ? collection.displayColor.opacity(colorScheme == .dark ? 0.12 : 0.08) : .clear)
        }
        .buttonStyle(.plain)
        .onHover { hoveredRowID = $0 ? row.id : nil }
    }
}

/// Hover and press feedback for a row in the collections filter popover.
///
/// The rows were `.plain` buttons, which on macOS means no hover highlight and
/// no press response at all — sitting under a `FilterTag` that both tints and
/// scales when you click it, they read as labels rather than as the controls
/// they are. The chip's own answer, `scaleEffect(0.95)`, is wrong at this size:
/// a full-width 34pt row that shrinks inside a fixed-width popover looks like a
/// rendering glitch, not like a press. So the feedback is a fill, the way a
/// native menu row highlights.
///
/// The fill sits *behind* the label, so it stacks under the row's own selection
/// fill rather than replacing it — hovering a selected row deepens it instead
/// of flattening it back to the unselected tint.
private struct CollectionFilterRowButtonStyle: ButtonStyle {
    @Environment(\.colorScheme) private var colorScheme
    let accent: Color
    var cornerRadius: CGFloat = 9

    @State private var isHovering = false

    func makeBody(configuration: Configuration) -> some View {
        // Pressed reads clearly darker than hovered, so the click lands as its
        // own event rather than as more of the same highlight.
        let level: Double = configuration.isPressed ? 0.20 : (isHovering ? 0.10 : 0)
        configuration.label
            .background {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(accent.opacity(colorScheme == .dark ? level : level * 0.7))
            }
            .onHover { isHovering = $0 }
            // Pressing is the user's own action and wants to feel immediate;
            // letting go is the row settling back, so it gets the slower
            // `release`, matching the rest of the app's press feedback.
            .animation(
                configuration.isPressed ? DSToken.Motion.press : DSToken.Motion.release,
                value: configuration.isPressed
            )
            .animation(DSToken.Motion.hover, value: isHovering)
    }
}

/// Where each gallery card sits in the window, and what its footer shows,
/// so the detail card can morph out of the card that was clicked and back
/// into it. A plain class, deliberately not observed: every card writes to it
/// on every layout change, and it is read only when a card opens or closes,
/// so it must never invalidate a view.
@MainActor
final class GalleryCardGeometry {
    struct Entry {
        var frame: CGRect
        var linkedCount: Int
        var isConnected: Bool
        var collectionTags: [SnippetCollection]
    }

    var entries: [PersistentIdentifier: Entry] = [:]

    /// The gallery, its top bar and its new-snippet button, so the morph can
    /// land under the chrome that covers the cards (see `DetailCardLanding`).
    var galleryFrame: CGRect = .zero
    var topBarFrame: CGRect = .zero
    var newButtonFrame: CGRect = .zero
    static let newButtonCornerRadius: CGFloat = 12

    /// What the gallery shows of a card — the part not under its chrome — in
    /// the card's own coordinates.
    func uncoveredRegion(of id: PersistentIdentifier) -> Path? {
        guard let card = entries[id]?.frame, let landing = landing(in: .zero) else { return nil }
        let toCard = { (rect: CGRect) in rect.offsetBy(dx: -card.minX, dy: -card.minY) }
        var path = Path(toCard(landing.viewport))
        for cover in landing.covers {
            path.addRoundedRect(
                in: toCard(cover),
                cornerSize: CGSize(
                    width: min(landing.coverCornerRadius, cover.width / 2),
                    height: min(landing.coverCornerRadius, cover.height / 2)
                )
            )
        }
        return path
    }

    /// What the gallery shows of its cards, in a stage covering `window`.
    func landing(in window: CGRect) -> DetailCardLanding? {
        guard galleryFrame.width > 0, galleryFrame.height > 0 else { return nil }
        let top = max(galleryFrame.minY, topBarFrame.maxY)
        let viewport = CGRect(
            x: galleryFrame.minX, y: top,
            width: galleryFrame.width, height: max(galleryFrame.maxY - top, 0)
        )
        let toStage = { (rect: CGRect) in rect.offsetBy(dx: -window.minX, dy: -window.minY) }
        return DetailCardLanding(
            viewport: toStage(viewport),
            covers: newButtonFrame.isEmpty ? [] : [toStage(newButtonFrame)],
            coverCornerRadius: Self.newButtonCornerRadius
        )
    }
}

/// Clips a card to what lies outside `cutout` — filled even-odd, so the
/// covers inside the cutout show again. With no cutout it clips nothing:
/// the rect reaches well past the card and its shadow.
private struct UnderChromeClip: Shape {
    var cutout: Path?

    func path(in rect: CGRect) -> Path {
        var path = Path(rect.insetBy(dx: -1000, dy: -1000))
        if let cutout { path.addPath(cutout) }
        return path
    }
}

