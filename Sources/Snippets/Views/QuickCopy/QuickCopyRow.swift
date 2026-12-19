import SwiftUI

/// One result row: title, a trailing language badge, and the copy affordance.
///
/// Single-line by design — the densest layout that still lets two same-named
/// snippets be told apart.
struct QuickCopyRow: View {
    @Environment(\.colorScheme) private var colorScheme

    let snippet: Snippet
    let isSelected: Bool
    let isConfirming: Bool
    /// Shared with the panel so the highlight slides between rows instead of
    /// cross-fading — the motion points where the selection is heading.
    let namespace: Namespace.ID

    static let height: CGFloat = 30

    private var language: SupportedLanguage {
        SupportedLanguage(rawValue: snippet.language) ?? .unknown
    }

    private var displayTitle: String {
        snippet.title.isEmpty ? "Untitled" : snippet.title
    }

    var body: some View {
        HStack(spacing: DSToken.Spacing.xs) {
            Text(displayTitle)
                .font(.system(size: 13))
                .foregroundStyle(snippet.title.isEmpty ? Color.secondary : Color.primary)
                .lineLimit(1)
                .truncationMode(.middle)

            if snippet.isFavorite {
                Image(systemName: "star.fill")
                    .font(.system(size: 8))
                    .foregroundStyle(.yellow)
                    .accessibilityLabel(Text("Favorite"))
            }

            Spacer(minLength: DSToken.Spacing.xs)

            accessory

            LanguageBadge(language: language, compact: true)
        }
        .padding(.horizontal, DSToken.Spacing.xs + 2)
        .frame(height: Self.height)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            if isSelected {
                RoundedRectangle(cornerRadius: DSToken.Radius.sm, style: .continuous)
                    .fill(Color.accentColor.opacity(colorScheme == .dark ? 0.30 : 0.16))
                    .matchedGeometryEffect(id: "quickCopySelection", in: namespace)
            }
        }
        .contentShape(Rectangle())
        // The token's own doc names "copy confirmations" as its use.
        .animation(DSToken.Motion.toggle, value: isConfirming)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text(displayTitle))
        .accessibilityHint(Text("Copies the snippet"))
        .accessibilityAddTraits(isSelected ? [.isSelected, .isButton] : .isButton)
    }

    /// What ⏎ (or a click) will do, shown only on the lit row so the list
    /// itself stays quiet; it turns into the confirmation once copied.
    @ViewBuilder
    private var accessory: some View {
        if isConfirming {
            Label("Copied", systemImage: "checkmark")
                .labelStyle(.titleAndIcon)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.green)
                .transition(.opacity.combined(with: .scale(scale: 0.9)))
        } else if isSelected {
            Image(systemName: "doc.on.doc")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
                .transition(.opacity)
        }
    }
}

/// A keycap and what it does, for the panel's footer.
struct KeyHint: View {
    let keys: String
    let label: String

    var body: some View {
        HStack(spacing: DSToken.Spacing.xxs) {
            Text(keys)
                .font(.system(size: 10, weight: .semibold, design: .rounded))
                .padding(.horizontal, 4)
                .frame(minWidth: 18, minHeight: 16)
                .background {
                    RoundedRectangle(cornerRadius: DSToken.Radius.xs, style: .continuous)
                        .fill(Color.primary.opacity(0.07))
                }
                .overlay {
                    RoundedRectangle(cornerRadius: DSToken.Radius.xs, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.1), lineWidth: 0.5)
                }
            Text(label)
                .font(.system(size: 11))
        }
        .foregroundStyle(.secondary)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("\(label): \(keys)"))
    }
}

/// A small icon button for the panel's footer, with a hover wash.
struct FooterIconButton: View {
    let systemName: String
    let label: String
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(isHovered ? Color.primary : Color.secondary)
                .frame(width: 26, height: 24)
                .background {
                    RoundedRectangle(cornerRadius: DSToken.Radius.xs + 2, style: .continuous)
                        .fill(Color.primary.opacity(isHovered ? 0.08 : 0))
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .animation(DSToken.Motion.hover, value: isHovered)
        .help(label)
        .accessibilityLabel(Text(label))
    }
}
