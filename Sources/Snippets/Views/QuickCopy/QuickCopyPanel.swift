import SwiftUI
import SwiftData
#if canImport(AppKit)
import AppKit
#endif

/// The quick-copy panel: search, scope picker, results, footer.
///
/// Deliberately not animated on query changes — results re-rank on every
/// keystroke, and animating that reflow reads as lag on the one interaction
/// that most needs to feel instant. The highlight animates; the rows do not.
struct QuickCopyPanel: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @FocusState private var searchFocused: Bool
    @Namespace private var selectionNamespace

    @Bindable var model: QuickCopyViewModel

    /// Where the panel grows from, in its own unit space. The controller
    /// computes it from the status item's position so the panel visibly hangs
    /// off the thing that was clicked rather than blooming from its own middle.
    let scaleAnchor: UnitPoint

    /// True when the clipboard monitor opened this panel rather than a click.
    ///
    /// The two paths need different exits. A clicked panel is key, so clicking
    /// away resigns key and `windowDidResignKey` closes it. A capture-opened
    /// panel is deliberately never key — it must not take keystrokes from the
    /// app the user is typing in — so that path is dead for it and nothing
    /// would ever close it.
    let openedByCapture: Bool

    let onDismiss: () -> Void
    /// Passed the snippet to reveal, or nil for a plain "open the app".
    let onOpenMainWindow: (Snippet?) -> Void
    let onQuit: () -> Void
    /// Called when the user accepts a capture; hands the code to the editor.
    let onSaveCapture: (ClipboardCapture.Candidate) -> Void

    @State private var hasEntered = false

    /// Non-nil while a copy confirmation is on screen.
    @State private var confirmingID: PersistentIdentifier?

    /// True while the highlight belongs to the pointer rather than the
    /// keyboard; only then does leaving the list clear it.
    @State private var selectionFollowsPointer = false
    @State private var lastPointerLocation: CGPoint?
    /// Set by arrow keys only; the list scrolls to it.
    @State private var keyboardScrollTarget: PersistentIdentifier?
    /// The local key-down monitor; see `installKeyMonitor()`. Static, so
    /// there is exactly one however many times the panel's view is rebuilt —
    /// each open replaces the previous view's monitor rather than stacking
    /// a second one that would move the highlight twice per key.
    @MainActor private static var keyMonitor: Any?

    static let panelWidth: CGFloat = 360
    static let panelHeight: CGFloat = 440

    /// The panel's content inset; the search field, scope track and row
    /// highlights all align to it.
    private static let inset: CGFloat = 10
    private static let fieldHeight: CGFloat = 32
    private static let fieldRadius: CGFloat = 10
    private static let segmentHeight: CGFloat = 24
    private static let segmentRadius: CGFloat = 7

    var body: some View {
        VStack(spacing: 0) {
            searchField
            scopePicker
            if let capture = model.pendingCapture {
                CaptureBanner(
                    candidate: capture,
                    onSave: {
                        model.pendingCapture = nil
                        onSaveCapture(capture)
                        onDismiss()
                    },
                    onDismiss: { model.pendingCapture = nil }
                )
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
            Divider().opacity(0.6)
            results
            Divider().opacity(0.6)
            footer
        }
        .frame(width: Self.panelWidth, height: Self.panelHeight)
        // No SwiftUI shadow: the window is exactly the panel's size, so a drawn
        // shadow is clipped to a square at the window edge and AppKit's window
        // shadow then traces that square too. The native window shadow alone
        // follows the rounded shape.
        //
        // A well, not a surface: `liquidGlassSurface` lays its material and a
        // white veil OVER the content, which greyed every title and badge in
        // the list. The well keeps the glass strictly behind.
        .liquidGlassWell(
            in: RoundedRectangle(cornerRadius: DSToken.Radius.md, style: .continuous),
            shadowRadius: 0,
            shadowY: 0
        )
        // Reduced motion keeps the opacity change and drops the scale, which is
        // the vestibular part.
        .scaleEffect(hasEntered || reduceMotion ? 1 : 0.96, anchor: scaleAnchor)
        .opacity(hasEntered ? 1 : 0)
        .onAppear {
            model.reload()
            searchFocused = true
            installKeyMonitor()
            withAnimation(reduceMotion ? DSToken.Motion.popoverOut : DSToken.Motion.popover) {
                hasEntered = true
            }
        }
        // The banner grows in place and pushes the list down — `reveal` is
        // exactly that use case.
        .animation(reduceMotion ? nil : DSToken.Motion.reveal, value: model.pendingCapture)
        .task(id: model.pendingCapture) {
            // A capture is a moment, not an inbox: if it is not acted on it
            // goes, so opening the panel later never shows a stale banner.
            guard model.pendingCapture != nil else { return }
            try? await Task.sleep(for: .seconds(6))
            guard !Task.isCancelled else { return }
            model.pendingCapture = nil

            // A clicked panel keeps standing: the user asked for it, is
            // looking at it, and may be mid-search — retiring an ignored
            // banner is no reason to take the surface away.
            //
            // A capture-opened panel has to go. It was never key, so
            // `windowDidResignKey` can never fire for it, and nothing else
            // closes it: it would float at `.statusBar` level over every other
            // app until the user found the status item. Nobody asked for this
            // window, so its welcome expires with the offer that raised it.
            if openedByCapture { onDismiss() }
        }
        .task(id: confirmingID) {
            // The confirmation is visible before the surface leaves. Tied to
            // the view's lifetime, so a reopened panel cancels a stale hold.
            guard confirmingID != nil else { return }
            try? await Task.sleep(for: .milliseconds(350))
            guard !Task.isCancelled else { return }
            confirmingID = nil
            onDismiss()
        }
    }

    // MARK: Regions

    private var searchField: some View {
        HStack(spacing: DSToken.Spacing.xs) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.secondary)
            TextField("Search snippets", text: $model.query)
                .textFieldStyle(.plain)
                .font(.system(size: 14))
                .focused($searchFocused)
                // Arrows, ⏎, ⌘⏎, Esc and ⌘1–⌘4 are handled by `keyMonitor`,
                // not here — see `handleKey(_:)`.
            if !model.query.isEmpty {
                Button {
                    model.query = ""
                    searchFocused = true
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(.tertiary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text("Clear search"))
                .transition(.opacity)
            }
        }
        .padding(.horizontal, DSToken.Spacing.sm - 2)
        .frame(height: Self.fieldHeight)
        .background {
            RoundedRectangle(cornerRadius: Self.fieldRadius, style: .continuous)
                .fill(Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.05))
        }
        .overlay {
            RoundedRectangle(cornerRadius: Self.fieldRadius, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5)
        }
        .animation(reduceMotion ? nil : DSToken.Motion.hover, value: model.query.isEmpty)
        .padding(.horizontal, Self.inset)
        .padding(.top, Self.inset)
        .padding(.bottom, DSToken.Spacing.xs)
    }

    /// A segmented track: equal-width segments so the four scopes read as one
    /// control, with the selection sliding between them.
    private var scopePicker: some View {
        HStack(spacing: 2) {
            ForEach(QuickCopyScope.allCases) { scope in
                let isSelected = model.scope == scope
                Button {
                    model.scope = scope
                } label: {
                    HStack(spacing: DSToken.Spacing.xxs) {
                        Image(systemName: isSelected ? "\(scope.symbolName).fill" : scope.symbolName)
                            .font(.system(size: 10, weight: .medium))
                            .frame(width: 12)
                        Text(scope.title)
                            .font(.system(size: 11, weight: isSelected ? .semibold : .medium))
                    }
                    .foregroundStyle(isSelected ? Color.primary : Color.secondary)
                    .frame(maxWidth: .infinity)
                    .frame(height: Self.segmentHeight)
                    .background {
                        if isSelected {
                            RoundedRectangle(cornerRadius: Self.segmentRadius, style: .continuous)
                                .fill(Color.primary.opacity(colorScheme == .dark ? 0.16 : 0.09))
                                // Sliding indicator, not a cross-fade.
                                .matchedGeometryEffect(id: "quickCopyScope", in: selectionNamespace)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("\(scope.title) (⌘\(scope.shortcutIndex))")
                .accessibilityLabel(Text(scope.title))
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .padding(2)
        .background {
            RoundedRectangle(cornerRadius: Self.segmentRadius + 2, style: .continuous)
                .fill(Color.primary.opacity(colorScheme == .dark ? 0.05 : 0.035))
        }
        .padding(.horizontal, Self.inset)
        .padding(.bottom, Self.inset)
        .animation(reduceMotion ? nil : DSToken.Motion.selection, value: model.scope)
    }

    @ViewBuilder
    private var results: some View {
        if model.flatResults.isEmpty {
            emptyState
        } else {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 1) {
                        ForEach(Array(model.sections.enumerated()), id: \.offset) { index, section in
                            if let heading = section.title {
                                Text(heading.uppercased())
                                    .font(.system(size: 10, weight: .semibold))
                                    .tracking(0.4)
                                    .foregroundStyle(.secondary)
                                    .padding(.horizontal, DSToken.Spacing.xs + 2)
                                    .padding(.top, index == 0 ? DSToken.Spacing.xxs : DSToken.Spacing.sm)
                                    .padding(.bottom, 2)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .accessibilityAddTraits(.isHeader)
                            }
                            ForEach(section.items, id: \.persistentModelID) { snippet in
                                QuickCopyRow(
                                    snippet: snippet,
                                    isSelected: model.selectedSnippet === snippet,
                                    isConfirming: confirmingID == snippet.persistentModelID,
                                    namespace: selectionNamespace
                                )
                                .id(snippet.persistentModelID)
                                .onHover { hovering in
                                    if hovering { pointerEntered(snippet) }
                                }
                                .onTapGesture {
                                    model.select(snippet)
                                    #if canImport(AppKit)
                                    activateSelection(reveal: NSEvent.modifierFlags.contains(.command))
                                    #else
                                    activateSelection(reveal: false)
                                    #endif
                                }
                            }
                        }
                    }
                    .padding(.horizontal, Self.inset - 4)
                    .padding(.vertical, DSToken.Spacing.xxs + 2)
                }
                .scrollIndicators(.automatic)
                // Leaving the list drops a highlight the pointer made, the
                // way a menu does; a keyboard highlight stays put.
                .onHover { hovering in
                    // A copied row keeps its highlight through the confirmation.
                    if !hovering && selectionFollowsPointer && confirmingID == nil {
                        model.clearSelection()
                    }
                }
                .animation(reduceMotion ? nil : DSToken.Motion.selection, value: model.selectedIndex)
                .onChange(of: keyboardScrollTarget) { _, target in
                    // Only keyboard moves scroll: a pointer highlight is
                    // already on screen, and scrolling under the pointer
                    // would hand the highlight to whatever row slid beneath it.
                    guard let target else { return }
                    proxy.scrollTo(target)
                }
            }
        }
    }

    private var emptyState: some View {
        VStack(spacing: DSToken.Spacing.xs) {
            Image(systemName: model.query.isEmpty ? model.scope.symbolName : "magnifyingglass")
                .font(.system(size: 22, weight: .light))
                .foregroundStyle(.tertiary)
            Text(emptyMessage)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.secondary)
            if let hint = emptyHint {
                Text(hint)
                    .font(.system(size: 11))
                    .foregroundStyle(.tertiary)
                    .multilineTextAlignment(.center)
            }
        }
        .padding(.horizontal, DSToken.Spacing.lg)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var footer: some View {
        HStack(spacing: DSToken.Spacing.sm) {
            KeyHint(keys: "⏎", label: "Copy")
            KeyHint(keys: "⌘⏎", label: "Reveal")
            Spacer()
            FooterIconButton(systemName: "macwindow", label: "Open Snippets") {
                onOpenMainWindow(nil)
            }
            FooterIconButton(systemName: "power", label: "Quit Snippets") {
                onQuit()
            }
        }
        .padding(.leading, Self.inset + 2)
        .padding(.trailing, Self.inset - 2)
        .frame(height: 34)
    }

    private var emptyMessage: String {
        if !model.query.isEmpty { return "No matches" }
        switch model.scope {
        case .favorites: return "No favorites yet"
        case .frequent: return "Nothing copied yet"
        case .recent, .all: return "No snippets yet"
        }
    }

    private var emptyHint: String? {
        if !model.query.isEmpty {
            switch model.scope {
            case .favorites, .frequent: return "Try searching All (⌘4)."
            case .recent, .all: return nil
            }
        }
        switch model.scope {
        case .favorites: return "Star a snippet in the gallery to keep it here."
        case .frequent: return "Snippets you copy most will show up here."
        case .recent, .all: return "Save code in the main window to copy it from here."
        }
    }

    // MARK: Selection

    /// Arrow keys take the highlight back from the pointer and scroll to it.
    private func moveFromKeyboard(by delta: Int) {
        selectionFollowsPointer = false
        model.move(by: delta)
        keyboardScrollTarget = model.selectedSnippet?.persistentModelID
    }

    /// Hovering a row highlights it, so mouse and keyboard share one
    /// highlight and ⏎ always copies what is lit.
    ///
    /// A row also "receives" the pointer when the list scrolls beneath a
    /// still cursor (after an arrow-key scroll, say). Those events are
    /// ignored by checking the pointer really moved, or a keyboard
    /// highlight would jump to wherever the cursor happened to be resting.
    private func pointerEntered(_ snippet: Snippet) {
        // The copied row stays lit until the panel leaves.
        guard confirmingID == nil else { return }
        #if canImport(AppKit)
        let location = NSEvent.mouseLocation
        guard location != lastPointerLocation else { return }
        lastPointerLocation = location
        #endif
        selectionFollowsPointer = true
        model.select(snippet)
    }

    // MARK: Actions

    /// ⏎ copies; ⌘⏎ reveals in the main window instead.
    private func activateSelection(reveal: Bool) {
        guard let selected = model.selectedSnippet else { return }

        if reveal {
            onOpenMainWindow(selected)
            onDismiss()
            return
        }

        guard let copied = model.copySelected() else { return }
        // Setting this starts the confirmation hold in `.task(id:)` below,
        // rather than a detached Task: a detached one outlives this view and
        // would dismiss a panel the user had already reopened.
        confirmingID = copied.persistentModelID
    }

    // MARK: Keyboard

    /// The panel's keys go through an app-level monitor rather than SwiftUI.
    ///
    /// The panel is a bare `NSHostingView` in an `NSPanel`, outside any
    /// scene, and SwiftUI's key plumbing does not reach it reliably there:
    /// `.keyboardShortcut` is registered through the scene's command system
    /// (so ⌘1–⌘4 never fired), ⌘⏎ is a key equivalent and never becomes the
    /// field's submit, and `onKeyPress` on the field only runs while the
    /// field holds focus. The monitor sees every key-down aimed at the panel
    /// regardless of focus, and lets everything it does not own through to
    /// the search field.
    private func installKeyMonitor() {
        #if canImport(AppKit)
        removeKeyMonitor()
        Self.keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            // Only the panel's keys: the main window shares this app.
            guard event.window is QuickCopyPanelWindow else { return event }
            return handleKey(event) ? nil : event
        }
        #endif
    }

    private func removeKeyMonitor() {
        #if canImport(AppKit)
        if let monitor = Self.keyMonitor { NSEvent.removeMonitor(monitor) }
        Self.keyMonitor = nil
        #endif
    }

    #if canImport(AppKit)
    /// Returns true when the key was the panel's to handle.
    private func handleKey(_ event: NSEvent) -> Bool {
        // An input method composing text (Japanese, Chinese…) owns ⏎, Esc and
        // the arrows until it commits.
        if let editor = event.window?.firstResponder as? NSTextView, editor.hasMarkedText() {
            return false
        }

        let modifiers = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let command = modifiers.contains(.command)

        switch event.keyCode {
        case 126: // ↑
            moveFromKeyboard(by: -1)
            return true
        case 125: // ↓
            moveFromKeyboard(by: 1)
            return true
        case 36, 76: // ⏎, keypad enter
            activateSelection(reveal: command)
            return true
        case 53: // esc
            if model.handleEscape() == .dismiss { onDismiss() }
            return true
        default:
            break
        }

        guard
            command,
            modifiers.isDisjoint(with: [.option, .control, .shift]),
            let character = event.charactersIgnoringModifiers,
            let index = Int(character),
            let scope = QuickCopyScope.scope(forShortcutIndex: index)
        else { return false }
        model.scope = scope
        return true
    }
    #endif
}
