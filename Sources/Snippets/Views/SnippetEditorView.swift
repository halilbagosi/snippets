import SwiftUI
import SwiftData
#if canImport(AppKit)
import AppKit
#endif

struct SnippetEditorView: View {
    typealias Mode = SnippetEditorMode

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    let mode: Mode
    let availableCollections: [SnippetCollection]
    let availableSnippets: [Snippet]
    let onSave: (Snippet) throws -> Void
    var onRequestDismiss: (() -> Void)? = nil
    private let mediaManager: any MediaManaging

    @State private var viewModel = SnippetEditorViewModel()

    @FocusState private var focus: Field?
    @State private var codeFocused: Bool = false
    @State private var isPresentingCancelConfirm: Bool = false
    @State private var languageDetectionTask: Task<Void, Never>? = nil
    @State private var showValidationFeedback: Bool = false
    @State private var validationShake: Bool = false
    @State private var isAddingConnection: Bool = false
    @State private var connectionSearch: String = ""
    @State private var showsAllCollections: Bool = false

    enum Field: Hashable { case title, description }

    init(
        mode: Mode,
        availableCollections: [SnippetCollection],
        availableSnippets: [Snippet] = [],
        mediaManager: any MediaManaging = MediaManager.shared,
        onRequestDismiss: (() -> Void)? = nil,
        onSave: @escaping (Snippet) throws -> Void
    ) {
        self.mode = mode
        self.availableCollections = availableCollections
        self.availableSnippets = availableSnippets
        self.mediaManager = mediaManager
        self.onRequestDismiss = onRequestDismiss
        self.onSave = onSave
    }

    private var isEditingAnyField: Bool { focus != nil || codeFocused }

    private var theme: Theme { Theme.current(colorScheme) }
    private var effectiveLanguage: SupportedLanguage { viewModel.effectiveLanguage }
    private var isEditing: Bool { if case .edit = mode { return true }; return false }
    private var canSave: Bool { viewModel.canSave }
    private var lineCount: Int { viewModel.lineCount }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                titleSection
                descriptionSection
                languageSection
                collectionsSection
                connectionsSection
                codeSection
                mediaSection
            }
            .padding(.horizontal, DSSheet.contentInset)
            .padding(.top, 14)
            .padding(.bottom, DSSheet.contentInset)
            .dsSheetBarInset()
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .contentMargins(.trailing, 3, for: .scrollIndicators)
        // Both bars are Liquid Glass the content scrolls under, as under a
        // window's toolbar and status bar. (See `dsSheetScrollHeader`.)
        .dsSheetScrollFooter {
            editorStatusBar
        }
        .dsSheetScrollHeader {
            editorChrome
        }
        .frame(minWidth: 640, minHeight: 480)
        .onAppear {
            viewModel.load(mode: mode)
            // An edited snippet filed under a collection past the collapsed
            // rows opens expanded, so its selection is never hidden.
            showsAllCollections = availableCollections
                .dropFirst(Self.collapsedCollectionCount)
                .contains { viewModel.selectedCollectionIDs.contains($0.persistentModelID) }
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(50))
                // Only a new snippet starts in its title. Focusing a field
                // that already has text selects all of it, and AppKit then
                // scrolls the selection "into view" — under the floating
                // header bar, where the sheet opened scrolled past its title.
                if !isEditing { focus = .title }
            }
        }
        .onChange(of: viewModel.code) { _, newValue in
            debounceLanguageDetection(for: newValue)
        }
        .alert("Could not save snippet", isPresented: Binding(
            get: { viewModel.saveErrorMessage != nil },
            set: { if !$0 { viewModel.saveErrorMessage = nil } }
        )) {
            Button("OK", role: .cancel) { viewModel.saveErrorMessage = nil }
        } message: {
            Text(viewModel.saveErrorMessage ?? "Unknown error")
        }
        .interactiveDismissDisabled(viewModel.hasUnsavedData(mode: mode))
        .onReceive(NotificationCenter.default.publisher(for: .init("AttemptDismissEditor"))) { _ in
            requestClose()
        }
        .onDisappear {
            languageDetectionTask?.cancel()
        }
    }

    private var headerTitle: String {
        let trimmed = viewModel.title.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { return trimmed }
        return isEditing ? "Edit Snippet" : "New Snippet"
    }

    private func requestClose() {
        if viewModel.hasUnsavedData(mode: mode) {
            isPresentingCancelConfirm = true
        } else if let onRequestDismiss {
            onRequestDismiss()
        } else {
            dismiss()
        }
    }

    private func attemptSave() {
        if canSave {
            save()
        } else {
            withAnimation(DSToken.Motion.reveal) { showValidationFeedback = true }
            validationShake.toggle()
            if viewModel.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                focus = .title
            } else if viewModel.code.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                codeFocused = true
            }
        }
    }

    /// Round close on the leading corner, the snippet's live title in the
    /// middle, round confirm on the trailing corner — the detail card's
    /// corner-button geometry, so the sheet reads as the same family.
    private var editorChrome: some View {
        VStack(spacing: 6) {
            DSSheetHeader(onClose: requestClose, closeLabel: "Cancel") {
                HStack(spacing: 7) {
                    Image(systemName: effectiveLanguage.symbolName)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Color(hex: effectiveLanguage.accentHex) ?? theme.accent)
                    Text(headerTitle)
                        .font(Sans.font(size: 14, weight: .semibold))
                        .foregroundStyle(viewModel.title.isEmpty ? theme.textMuted : theme.text)
                }
            } confirm: {
                DSSheetCornerButton(
                    systemImage: "checkmark",
                    tint: canSave ? theme.accent : nil,
                    isDimmed: !canSave,
                    accessibilityLabel: isEditing ? "Save (⌘⏎)" : "Create (⌘⏎)",
                    action: attemptSave
                )
                .keyboardShortcut(.return, modifiers: .command)
            }
            .confirmationDialog(
                "Discard changes?",
                isPresented: $isPresentingCancelConfirm,
                titleVisibility: .visible
            ) {
                Button("Discard", role: .destructive) {
                    viewModel.discardMediaChanges(using: mediaManager)
                    if let onRequestDismiss {
                        onRequestDismiss()
                    } else {
                        dismiss()
                    }
                }
                Button("Keep editing", role: .cancel) { }
            } message: {
                Text("Your snippet has unsaved content. Discard it?")
            }

            if showValidationFeedback && !canSave {
                Text("Title and code are required to save.")
                    .font(Sans.font(size: 12, weight: .semibold))
                    .foregroundStyle(.red)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
    }

    private var titleSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionHeader("title")
            TextField("e.g. Procedural Noise Shader", text: $viewModel.title)
                .textFieldStyle(.plain)
                .focused($focus, equals: .title)
                .font(Sans.font(size: 18, weight: .semibold))
                .foregroundStyle(theme.text)
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
                .background(fieldBackground(focused: focus == .title))
                .contentShape(Rectangle())
                .onTapGesture { focus = .title }
        }
        .validationShake(
            trigger: validationShake,
            active: !reduceMotion && viewModel.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        )
    }

    private var descriptionSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionHeader("description")
            TextField("What does this snippet do?", text: $viewModel.snippetDescription, axis: .vertical)
                .textFieldStyle(.plain)
                .focused($focus, equals: .description)
                .lineLimit(2...5)
                .font(Sans.font(size: 14))
                .foregroundStyle(theme.text)
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
                .background(fieldBackground(focused: focus == .description))
                .contentShape(Rectangle())
                .onTapGesture { focus = .description }
        }
    }

    /// The language menu's value: nil is auto-detect.
    private var manualLanguageSelection: Binding<SupportedLanguage?> {
        Binding(
            get: { viewModel.manualLanguage },
            set: { language in
                if let language {
                    viewModel.selectManualLanguage(language)
                } else {
                    viewModel.resetManualLanguage()
                }
            }
        )
    }

    private var languageSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionHeader("language")
            HStack(spacing: 10) {
                DSGlassPicker(selection: manualLanguageSelection) {
                    Label("Auto-detect", systemImage: "wand.and.stars")
                        .tag(Optional<SupportedLanguage>.none)
                    Divider()
                    ForEach(SupportedLanguage.allCases) { language in
                        Label(language.rawValue, systemImage: language.symbolName)
                            .tag(Optional(language))
                    }
                } label: {
                    Image(systemName: effectiveLanguage.symbolName)
                        .symbolRenderingMode(.hierarchical)
                        .foregroundStyle(LanguageBadge.chipColors(for: effectiveLanguage, scheme: colorScheme).accent)
                        .frame(width: 14, height: 14)
                    Text(effectiveLanguage.rawValue.lowercased())
                        .font(Mono.font(size: 12, weight: .semibold))
                    if viewModel.manualLanguage == nil {
                        Text("auto-detect")
                            .font(Mono.font(size: 11, weight: .medium))
                            .foregroundStyle(theme.textMuted)
                    }
                }
                .accessibilityLabel("Language")
                .accessibilityValue(Text(effectiveLanguage.rawValue))

                if viewModel.manualLanguage != nil {
                    Button {
                        viewModel.resetManualLanguage()
                    } label: {
                        Text("reset to auto")
                            .font(Mono.font(size: 11, weight: .semibold))
                            .foregroundStyle(theme.textMuted)
                            .dsGlassCapsule(DSGlassCapsuleMetrics(.regular))
                    }
                    .buttonStyle(.plain)
                }

                Spacer()
            }
        }
    }

    private var codeSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionHeader("code") {
                HStack(spacing: 6) {
                    Image(systemName: effectiveLanguage.symbolName)
                        .font(Mono.font(size: 10, weight: .semibold))
                    Text(effectiveLanguage.rawValue.lowercased())
                        .font(Mono.font(size: 10, weight: .semibold))
                }
                .foregroundStyle(Color(hex: effectiveLanguage.accentHex) ?? theme.accent)
            }
            ZStack(alignment: .topLeading) {
                // No padding here: an inset would hold the line-number gutter's
                // square corners away from the rounded clip below, so they
                // wouldn't follow the container's radius. Flush = clip rounds them.
                CodeEditor(
                    text: $viewModel.code,
                    isFocused: $codeFocused,
                    language: effectiveLanguage,
                    theme: theme,
                    fontSize: 13,
                    minHeight: 160
                )
                .frame(minHeight: 180)

                if viewModel.code.isEmpty && !codeFocused {
                    Text("// paste or type your code here…")
                        .font(Mono.font(size: 13))
                        .foregroundStyle(theme.comment)
                        .padding(.leading, 56)
                        .padding(.top, 12)
                        .allowsHitTesting(false)
                }
            }
            .clipShape(DSSheet.panelShape)
            .liquidGlassSurface(
                in: DSSheet.panelShape,
                tint: (Color(hex: effectiveLanguage.accentHex) ?? theme.accent).opacity(0.06),
                borderOpacity: codeFocused ? 0.45 : nil,
                shadowRadius: 8,
                shadowY: 4
            )
            .overlay {
                if codeFocused {
                    DSSheet.panelShape
                        .stroke(theme.accent.opacity(0.5), lineWidth: 1)
                }
            }
        }
        .validationShake(
            trigger: validationShake,
            active: !reduceMotion && viewModel.code.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        )
    }

    private var collectionsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionHeader("collections")
            if availableCollections.isEmpty {
                Text("No collections yet. Create one from the sidebar.")
                    .font(Mono.font(size: 11))
                    .foregroundStyle(theme.textMuted)
                    .padding(.horizontal, 4)
                    .padding(.vertical, 2)
            } else {
                LazyVGrid(
                    columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: Self.collectionColumns),
                    spacing: 8
                ) {
                    ForEach(visibleCollections) { collection in
                        let isSelected = viewModel.selectedCollectionIDs.contains(collection.persistentModelID)
                        let collectionColor = collection.displayColor
                        Button {
                            viewModel.toggleCollection(collection)
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(collectionColor)
                                CollectionIconView(
                                    iconName: collection.displayIconName,
                                    color: collectionColor,
                                    size: 14,
                                    isSelected: isSelected
                                )
                                Text(collection.name.lowercased())
                                    .lineLimit(1)
                                Spacer(minLength: 0)
                            }
                            .font(Mono.font(size: 11, weight: .semibold))
                            .foregroundStyle(isSelected ? collectionColor : theme.textMuted)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .contentShape(Capsule(style: .continuous))
                            .liquidGlassSurface(
                                in: Capsule(style: .continuous),
                                tint: isSelected ? collectionColor.opacity(colorScheme == .dark ? 0.5 : 0.35) : nil,
                                interactive: true,
                                borderOpacity: isSelected ? 0.5 : nil,
                                shadowRadius: 3,
                                shadowY: 1
                            )
                        }
                        .buttonStyle(GlassPressButtonStyle())
                    }
                }

                if availableCollections.count > Self.collapsedCollectionCount {
                    Button {
                        withAnimation(DSToken.Motion.reveal) { showsAllCollections.toggle() }
                    } label: {
                        // A glass capsule in the accent colour, so it reads as a
                        // control and not as one more muted section label.
                        HStack(spacing: 5) {
                            Image(systemName: showsAllCollections ? "chevron.up" : "chevron.down")
                                .font(.system(size: 9, weight: .bold))
                            Text(showsAllCollections ? "view less" : "view \(hiddenCollectionCount) more")
                                .font(Mono.font(size: 11, weight: .semibold))
                                .contentTransition(.opacity)
                        }
                        .foregroundStyle(theme.safeAccentText(theme.accent))
                        .dsGlassCapsule(DSGlassCapsuleMetrics(.small))
                    }
                    .buttonStyle(GlassPressButtonStyle())
                    .padding(.top, 2)
                }
            }
        }
    }

    /// Three columns × three rows show before the picker collapses behind "view more".
    private static let collectionColumns = 3
    private static let collapsedCollectionCount = collectionColumns * 3

    private var visibleCollections: [SnippetCollection] {
        showsAllCollections ? availableCollections : Array(availableCollections.prefix(Self.collapsedCollectionCount))
    }

    private var hiddenCollectionCount: Int {
        showsAllCollections ? 0 : max(0, availableCollections.count - Self.collapsedCollectionCount)
    }

    /// How to author snippets so combined previews actually run — written
    /// from the preview engine's real constraints (see WebPreviewHTMLBuilder).
    private var connectionsHint: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text("connections run before this snippet in one shared preview:")
            Text("• reference a connection by the name it defines — import lines are ignored")
            Text("• keep a component's css as its own connected css snippet (import \"./x.css\" is dropped)")
            Text("• npm packages (framer-motion, gsap…) load on demand from esm.sh")
            #if APP_STORE
            Text("• web languages link with web entries; glsl with glsl")
            #else
            Text("• web languages link with web entries; swift with swift; glsl with glsl")
            #endif
        }
        .font(Mono.font(size: 10))
        .foregroundStyle(theme.textMuted)
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            DSSheet.panelShape
                .fill(theme.surface.opacity(0.6))
                .overlay {
                    DSSheet.panelShape
                        .strokeBorder(theme.border, lineWidth: 1)
                }
        }
    }

    private func connectionLanguage(_ snippet: Snippet) -> SupportedLanguage {
        SupportedLanguage(rawValue: snippet.language) ?? .unknown
    }

    private func connectionContributes(_ snippet: Snippet) -> Bool {
        SnippetLinker.canContribute(connectionLanguage(snippet), toEntry: viewModel.effectiveLanguage)
    }

    /// What each connection does in this snippet's combined preview.
    private func connectionRole(_ snippet: Snippet) -> String {
        let entry = viewModel.effectiveLanguage
        let dep = connectionLanguage(snippet)
        guard SnippetLinker.canContribute(dep, toEntry: entry) else {
            return "won't join the preview (\(dep.rawValue.lowercased()) ↛ \(entry.rawValue.lowercased()))"
        }
        switch dep {
        case .css: return entry == .css ? "layers in as extra styles" : "injected as styles"
        case .html: return entry == .css ? "used as the preview markup" : "prepended as markup"
        case .javascript, .typescript, .react: return "runs before this snippet"
        case .swift: return "compiled together with this snippet"
        case .glsl where entry != .glsl: return "available to scripts as a shader"
        case .glsl where WebPreviewHTMLBuilder.isVertexShader(snippet.code): return "used as the vertex shader"
        case .glsl, .metal: return "concatenated into the shader"
        default: return "included in the preview"
        }
    }

    /// Explains, per connection, its role in the preview — and flags when a
    /// connection looks more like the preview root than the edited snippet,
    /// so users learn which side should own the connection.
    private var connectionRolesInfo: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text("this snippet is the preview root (\(viewModel.effectiveLanguage.rawValue.lowercased())):")
            ForEach(viewModel.dependencies) { dependency in
                Text("• \(dependency.title.lowercased()) — \(connectionRole(dependency))")
            }
            if let better = SnippetLinker.strongerEntry(
                thanEntryOf: viewModel.effectiveLanguage, among: viewModel.dependencies
            ) {
                Label(
                    "“\(better.title.lowercased())” (\(better.language.lowercased())) looks like the better preview root — consider opening it and connecting this snippet there instead",
                    systemImage: "arrow.triangle.swap"
                )
                .foregroundStyle(Color.orange)
            }
        }
        .font(Mono.font(size: 10))
        .foregroundStyle(theme.textMuted)
        .padding(.horizontal, 4)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Snippets this one depends on for combined previews (see SnippetLinker).
    private var connectionsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionHeader("connections") {
                Text("optional")
                    .font(Mono.font(size: 10, weight: .medium))
                    .foregroundStyle(theme.textMuted)
            }

            if !viewModel.dependencies.isEmpty {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 8)], spacing: 8) {
                    ForEach(viewModel.dependencies) { dependency in
                        let accent = connectionContributes(dependency) ? theme.accent : Color.orange
                        Button {
                            viewModel.removeDependency(dependency)
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: connectionContributes(dependency) ? "link" : "exclamationmark.triangle")
                                    .font(Mono.font(size: 9, weight: .semibold))
                                Text(dependency.title.lowercased())
                                    .lineLimit(1)
                                Text(dependency.language.lowercased())
                                    .font(Mono.font(size: 9))
                                    .opacity(0.7)
                                Spacer(minLength: 0)
                                Image(systemName: "xmark")
                                    .font(Mono.font(size: 8, weight: .bold))
                            }
                            .font(Mono.font(size: 11, weight: .semibold))
                            .foregroundStyle(accent)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 8)
                            .background {
                                Capsule(style: .continuous)
                                    .fill(accent.opacity(colorScheme == .dark ? 0.22 : 0.12))
                                    .overlay {
                                        Capsule(style: .continuous)
                                            .strokeBorder(accent.opacity(0.4), lineWidth: 1)
                                    }
                            }
                        }
                        .buttonStyle(.plain)
                        .help(connectionContributes(dependency)
                            ? "Remove connection"
                            : "Won't join the preview — \(dependency.language.lowercased()) can't feed a \(viewModel.effectiveLanguage.rawValue.lowercased()) preview. Click to remove.")
                    }
                }
                connectionRolesInfo
            }

            if isAddingConnection {
                VStack(alignment: .leading, spacing: 6) {
                    connectionsHint
                    TextField("search snippets", text: $connectionSearch)
                        .textFieldStyle(.plain)
                        .font(Mono.font(size: 12))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .background {
                            Capsule(style: .continuous)
                                .fill(theme.surface)
                                .overlay {
                                    Capsule(style: .continuous)
                                        .strokeBorder(theme.border, lineWidth: 1)
                                }
                        }
                    if connectionCandidates.isEmpty {
                        Text("no matching snippets")
                            .font(Mono.font(size: 11))
                            .foregroundStyle(theme.textMuted)
                            .padding(.horizontal, 4)
                    } else {
                        ScrollView {
                            VStack(alignment: .leading, spacing: 2) {
                                ForEach(connectionCandidates.prefix(20)) { candidate in
                                    Button {
                                        viewModel.addDependency(candidate)
                                        connectionSearch = ""
                                    } label: {
                                        HStack(spacing: 8) {
                                            Image(systemName: "plus.circle")
                                                .foregroundStyle(theme.accent)
                                            Text(candidate.title)
                                                .lineLimit(1)
                                            Spacer(minLength: 8)
                                            Text(candidate.language.lowercased())
                                                .foregroundStyle(theme.textMuted)
                                        }
                                        .font(Mono.font(size: 11))
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 6)
                                        .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                        .frame(maxHeight: 160)
                    }
                }
            }

            Button {
                isAddingConnection.toggle()
                if !isAddingConnection { connectionSearch = "" }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: isAddingConnection ? "chevron.up" : "plus")
                    Text(isAddingConnection ? "done" : "add connection")
                }
                .font(Mono.font(size: 11, weight: .semibold))
                .foregroundStyle(theme.textMuted)
            }
            .buttonStyle(.plain)
        }
    }

    private var connectionCandidates: [Snippet] {
        let base = availableSnippets.filter { viewModel.isDependencyCandidate($0, mode: mode) }
        guard !connectionSearch.isEmpty else { return base }
        return base.filter { $0.title.localizedCaseInsensitiveContains(connectionSearch) }
    }

    private var mediaSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionHeader("attachments") {
                Text("optional")
                    .font(Mono.font(size: 10, weight: .medium))
                    .foregroundStyle(theme.textFaint)
            }

            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 10) {
                    Button {
                        viewModel.attachMedia(using: mediaManager)
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "plus")
                                .font(Mono.font(size: 11, weight: .bold))
                            Text("attach image / video")
                                .font(Mono.font(size: 12, weight: .semibold))
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                    }
                    .buttonStyle(.plain)
                    .liquidGlassSurface(
                        in: Capsule(style: .continuous),
                        interactive: true,
                        shadowRadius: 4,
                        shadowY: 2
                    )

                    if !viewModel.mediaItems.isEmpty {
                        Text("\(viewModel.mediaItems.count) attached")
                            .font(Mono.font(size: 11))
                            .foregroundStyle(theme.textMuted)
                    }
                }

                if !viewModel.mediaItems.isEmpty {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 120), spacing: 12)], spacing: 12) {
                        ForEach(viewModel.mediaItems) { item in
                            MediaThumbnail(item: item) {
                                viewModel.removeMediaItem(item, using: mediaManager)
                            }
                        }
                    }
                }
            }
        }
    }

    private var editorStatusBar: some View {
        StatusBar(segments: [
            .init(icon: "circle.fill", label: isEditingAnyField ? "editing" : "idle", tint: isEditingAnyField ? theme.accent : theme.textFaint),
            .init(label: "ln \(lineCount)"),
            .init(label: "col 1"),
            .init(label: effectiveLanguage.rawValue.lowercased(), tint: Color(hex: effectiveLanguage.accentHex)),
            .init(icon: "paperclip", label: "\(viewModel.mediaItems.count)"),
            .init(icon: "folder", label: "\(viewModel.selectedCollectionIDs.count)")
        ], barShape: AnyShape(DSSheet.footerBarShape))
    }

    private func fieldBackground(focused: Bool) -> some View {
        ZStack {
            DSSheet.panelShape
                .fill(.clear)
                .liquidGlassSurface(
                    in: DSSheet.panelShape,
                    borderOpacity: focused ? 0.5 : nil,
                    shadowRadius: focused ? 6 : 3,
                    shadowY: focused ? 3 : 1
                )
            if focused {
                DSSheet.panelShape
                    .stroke(theme.accent.opacity(0.5), lineWidth: 1)
            }
        }
    }

    private func save() {
        let didSave = viewModel.save(
            mode: mode,
            availableCollections: availableCollections,
            modelContext: modelContext,
            onSave: onSave
        )

        if didSave {
            viewModel.commitMediaChanges(using: mediaManager)
            if let onRequestDismiss {
                onRequestDismiss()
            } else {
                dismiss()
            }
        }
    }

    private func debounceLanguageDetection(for code: String) {
        languageDetectionTask?.cancel()

        // A hand-picked language wins, so detecting would be wasted work;
        // `resetManualLanguage()` re-detects when auto-detect comes back.
        guard viewModel.manualLanguage == nil else { return }

        if code.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            viewModel.updateDetectedLanguage(for: code)
            return
        }

        languageDetectionTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
            // Detection runs ~170 regexes and takes ~15ms on a large snippet —
            // off the main thread, so the typing pause that triggered it
            // can't stall the next keystroke.
            let detected = await Task.detached(priority: .userInitiated) {
                LanguageDetector.detect(code: code)
            }.value
            guard !Task.isCancelled else { return }
            viewModel.detectedLanguage = detected
        }
    }
}

private struct MediaThumbnail: View {
    @Environment(\.colorScheme) private var colorScheme
    let item: MediaItem
    let onRemove: () -> Void
    #if canImport(AppKit)
    @State private var image: NSImage? = nil
    @State private var imageLoadTask: Task<Void, Never>? = nil
    @State private var loadFailed: Bool = false
    #endif

    var body: some View {
        let theme = Theme.current(colorScheme)
        ZStack(alignment: .topTrailing) {
            DSSheet.panelShape
                .fill(theme.surface)
                .overlay {
                    mediaContent
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .clipShape(DSSheet.panelShape)
                .overlay {
                    DSSheet.panelShape
                        .strokeBorder(theme.border, lineWidth: 1)
                }
                .frame(maxWidth: .infinity)
                .frame(height: 96)

            Button(action: onRemove) {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 16))
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(.white, .black.opacity(0.6))
            }
            .buttonStyle(.plain)
            .padding(DSToken.Spacing.xs)
        }
        .frame(maxWidth: .infinity)
        .onAppear(perform: loadThumbnail)
        .onDisappear {
            #if canImport(AppKit)
            imageLoadTask?.cancel()
            #endif
        }
    }

    @ViewBuilder
    private var mediaContent: some View {
        #if canImport(AppKit)
        if let image {
            Image(nsImage: image)
                .resizable()
                .scaledToFill()
        } else if loadFailed {
            VStack {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 24))
                    .foregroundStyle(.secondary)
                Text("Missing File")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        } else if item.kind == .video {
            Image(systemName: "play.rectangle.fill")
                .font(.system(size: 26))
                .foregroundStyle(.secondary)
        } else {
            ProgressView().controlSize(.small)
        }
        #else
        if loadFailed {
            VStack {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 24))
                    .foregroundStyle(.secondary)
                Text("Missing File")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        } else {
            Image(systemName: item.kind == .video ? "play.rectangle.fill" : "photo")
                .font(.system(size: 26))
                .foregroundStyle(.secondary)
        }
        #endif
    }

    private func loadThumbnail() {
        #if canImport(AppKit)
        guard item.kind == .image, image == nil else { return }
        imageLoadTask?.cancel()
        loadFailed = false
        let url = MediaManager.resolvedURL(for: item.fileName)
        imageLoadTask = Task { @MainActor in
            let cgImage = await EditorImageFileLoader.thumbnail(from: url)
            guard !Task.isCancelled else { return }
            if let cgImage {
                image = NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height))
            } else {
                loadFailed = true
            }
        }
        #else
        loadFailed = true // Simulate failure on non-AppKit for missing ImageFileLoader
        #endif
    }
}

private extension View {
    /// Nudges the view side to side once and returns it to rest.
    ///
    /// The previous implementation animated a static `offset(x: 5)` with an
    /// underdamped spring, which oscillated and then *settled* at 5pt — the
    /// field stayed visibly displaced until the next failed save flipped it
    /// back. A keyframe track plays the full shake and always lands on zero.
    func validationShake(trigger: Bool, active: Bool) -> some View {
        modifier(ValidationShakeModifier(trigger: trigger, active: active))
    }
}

/// A `ViewModifier` rather than a method body on `View`: writing the keyframe
/// closure directly in a generic `View` extension captures `Self.Type` in an
/// isolated closure, which the compiler warns about.
private struct ValidationShakeModifier: ViewModifier {
    let trigger: Bool
    let active: Bool

    func body(content: Content) -> some View {
        content.keyframeAnimator(
            initialValue: CGFloat.zero,
            trigger: trigger
        ) { view, offset in
            view.offset(x: active ? offset : 0)
        } keyframes: { _ in
            KeyframeTrack {
                CubicKeyframe(-6, duration: 0.06)
                CubicKeyframe(6, duration: 0.09)
                CubicKeyframe(-4, duration: 0.08)
                CubicKeyframe(0, duration: 0.07)
            }
        }
    }
}

#if canImport(AppKit)
private enum EditorImageFileLoader {
    /// Editor attachment tiles are small; 600px covers them at Retina without
    /// decoding the full-resolution file.
    static func thumbnail(from url: URL) async -> CGImage? {
        await Task.detached(priority: .userInitiated) {
            guard let source = CGImageSourceCreateWithURL(
                url as CFURL,
                [kCGImageSourceShouldCache: false] as CFDictionary
            ) else { return nil }
            let options = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceShouldCacheImmediately: true,
                kCGImageSourceThumbnailMaxPixelSize: 600
            ] as CFDictionary
            return CGImageSourceCreateThumbnailAtIndex(source, 0, options)
        }.value
    }
}
#endif
