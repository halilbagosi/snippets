import SwiftUI

/// Saves and switches preview parameter configurations. Sits beside the
/// code/preview toggle and morphs: a save button until configs exist, a
/// dropdown afterwards.
struct PreviewConfigControl: View {
    let configs: [PreviewParamConfig]
    let activeID: UUID?
    let isDirty: Bool
    let accent: Color
    let theme: Theme
    let onSave: (String) -> Void
    let onUpdate: (UUID) -> Void
    let onSelect: (UUID) -> Void
    let onDelete: (UUID) -> Void

    @State private var isNaming = false

    private var activeConfig: PreviewParamConfig? {
        configs.first { $0.id == activeID }
    }

    var body: some View {
        if isNaming {
            nameField
        } else if configs.isEmpty {
            if isDirty {
                FilterTag(
                    label: "save config", icon: "square.and.arrow.down",
                    accent: accent, isSelected: false
                ) {
                    beginNaming()
                }
            }
        } else {
            dropdown
        }
    }

    private var nameField: some View {
        ConfigNameField(
            initialName: "", accent: accent, theme: theme,
            onSave: { name in
                onSave(name)
                isNaming = false
            },
            onCancel: { isNaming = false }
        )
    }

    private var dropdown: some View {
        DSGlassMenu(labelValue: LabelState(activeID: activeID, isDirty: isDirty)) {
            ForEach(configs) { config in
                Button {
                    onSelect(config.id)
                } label: {
                    Label(config.name, systemImage: config.id == activeID ? "checkmark" : "")
                }
            }
            if isDirty {
                Divider()
                if let active = activeConfig, !active.isDefault {
                    Button("Update \"\(active.name)\"") { onUpdate(active.id) }
                }
                Button("Save as new config…") { beginNaming() }
            }
            let deletable = configs.filter { !$0.isDefault }
            if !deletable.isEmpty {
                Divider()
                Menu("Delete") {
                    ForEach(deletable) { config in
                        Button(config.name, role: .destructive) { onDelete(config.id) }
                    }
                }
            }
        } label: {
            Group {
                Image(systemName: "slider.horizontal.3")
                    .font(Mono.font(size: 10, weight: .semibold))
                Text(activeConfig?.name ?? "config")
                    .font(Mono.font(size: 11, weight: .semibold))
                if isDirty {
                    Circle().fill(accent).frame(width: 5, height: 5)
                }
            }
            .foregroundStyle(theme.safeAccentText(accent))
        }
        .controlSize(.small)
    }

    /// What the dropdown's label shows: the active config and the unsaved dot.
    private struct LabelState: Hashable {
        let activeID: UUID?
        let isDirty: Bool
    }

    private func beginNaming() {
        isNaming = true
    }
}

/// The inline "config name" field with save / cancel, shared by the parameter
/// control and the efficiency panel's Apply. `initialName` is read only at
/// init: callers must key the view with `.id(...)` to re-seed it.
struct ConfigNameField: View {
    let initialName: String
    let accent: Color
    let theme: Theme
    let onSave: (String) -> Void
    let onCancel: () -> Void

    @State private var draftName: String

    init(
        initialName: String, accent: Color, theme: Theme,
        onSave: @escaping (String) -> Void, onCancel: @escaping () -> Void
    ) {
        self.initialName = initialName
        self.accent = accent
        self.theme = theme
        self.onSave = onSave
        self.onCancel = onCancel
        _draftName = State(initialValue: initialName)
    }

    private var trimmedName: String {
        draftName.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    @FocusState private var isFocused: Bool

    private var canSave: Bool { !trimmedName.isEmpty }

    /// Matches `FilterTag`'s chips, so the field sits level with the
    /// save chip and the code/preview toggle beside it.
    private static let height: CGFloat = 24

    var body: some View {
        HStack(spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: "slider.horizontal.3")
                    .font(Mono.font(size: 10, weight: .semibold))
                    .foregroundStyle(theme.safeAccentText(accent))
                TextField(
                    "config name", text: $draftName,
                    prompt: Text("config name").foregroundStyle(theme.textFaint)
                )
                .textFieldStyle(.plain)
                .font(Mono.font(size: 11, weight: .semibold))
                .foregroundStyle(theme.text)
                .focused($isFocused)
                .onSubmit(commit)
                .onExitCommand(perform: onCancel)
            }
            .padding(.horizontal, 10)
            .frame(width: 168, height: Self.height)
            .liquidGlassSurface(
                in: Capsule(),
                borderOpacity: 0,
                shadowRadius: 0,
                shadowY: 0,
                glassTint: accent.opacity(0.08),
                drawsFills: false
            )
            // The focus ring: the accent rim says where typing goes.
            .overlay {
                Capsule()
                    .strokeBorder(accent.opacity(isFocused ? 0.6 : 0.25), lineWidth: 1)
            }
            .animation(DSToken.Motion.selection, value: isFocused)

            FilterTag(
                label: "save", icon: "checkmark",
                accent: accent, isSelected: canSave, isCapsule: true,
                action: commit
            )
            .disabled(!canSave)
            .opacity(canSave ? 1 : 0.5)

            Button(action: onCancel) {
                Image(systemName: "xmark")
                    .font(Mono.font(size: 9, weight: .bold))
                    .foregroundStyle(theme.textMuted)
                    .frame(width: Self.height, height: Self.height)
                    .liquidGlassSurface(
                        in: Circle(),
                        interactive: true,
                        borderOpacity: 0,
                        shadowRadius: 0,
                        shadowY: 0,
                        glassTint: theme.textMuted.opacity(0.08),
                        drawsFills: false
                    )
                    .contentShape(Circle())
            }
            .buttonStyle(GlassPressButtonStyle())
            .help("Cancel (esc)")
            .accessibilityLabel("Cancel")
        }
        .onAppear { isFocused = true }
    }

    private func commit() {
        let name = trimmedName
        guard !name.isEmpty else { return }
        onSave(name)
    }
}
