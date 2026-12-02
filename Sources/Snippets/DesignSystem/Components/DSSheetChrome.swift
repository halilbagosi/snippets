import SwiftUI

/// Shared geometry and chrome for the app's floating cards: the snippet
/// detail card, the new/edit snippet and collection sheets, and the move
/// sheet.
///
/// Everything is derived from one rule — corners are concentric. The round
/// corner buttons sit `buttonInset` from the card's edges, so the card's
/// corner arc shares its centre with theirs (radius = inset + button radius).
/// A panel inset `contentInset` from the card takes the card radius less that
/// inset, which with the inset equal to `buttonInset` is exactly the button's
/// radius: its corner traces the same circle as a corner button would.
enum DSSheet {
    /// Diameter of the round corner buttons (close, back, confirm).
    static let buttonSize: CGFloat = 30
    /// Distance from the card's edges to those buttons.
    static let buttonInset: CGFloat = 14
    /// The card radius, concentric with the corner buttons.
    static let cornerRadius: CGFloat = buttonInset + buttonSize / 2
    /// Inset from the card's edges to its content panels.
    static let contentInset: CGFloat = buttonInset
    /// A panel's radius at `contentInset`, concentric with the card.
    static let panelRadius: CGFloat = cornerRadius - contentInset

    /// The card's outline.
    static var cardShape: RoundedRectangle {
        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
    }

    /// A content panel's outline.
    static var panelShape: RoundedRectangle {
        RoundedRectangle(cornerRadius: panelRadius, style: .continuous)
    }

    /// A radius concentric with a circle of `diameter` set `padding` in from
    /// the container's edges.
    static func concentricRadius(padding: CGFloat, around diameter: CGFloat) -> CGFloat {
        padding + diameter / 2
    }
}

/// A round Liquid Glass button for a card's corners — the same 30pt circle
/// as the detail card's close button.
struct DSSheetCornerButton: View {
    @Environment(\.colorScheme) private var colorScheme

    let systemImage: String
    /// Fills the glass with this colour (the confirm button's state).
    var tint: Color? = nil
    var isDimmed: Bool = false
    let accessibilityLabel: String
    let action: () -> Void

    var body: some View {
        let theme = Theme.current(colorScheme)
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(tint != nil ? Color.white : (isDimmed ? theme.textFaint : theme.text))
                .contentTransition(.symbolEffect(.replace))
                .frame(width: DSSheet.buttonSize, height: DSSheet.buttonSize)
                .contentShape(Circle())
                .liquidGlassSurface(
                    in: Circle(),
                    interactive: true,
                    borderOpacity: 0,
                    shadowRadius: 0,
                    shadowY: 0,
                    glassTint: tint,
                    drawsFills: false
                )
        }
        .buttonStyle(GlassPressButtonStyle())
        .help(accessibilityLabel)
        .accessibilityLabel(accessibilityLabel)
        .animation(DSToken.Motion.toggle, value: tint != nil)
    }
}

/// A card's top row: a round close button on the leading corner, the title
/// centred on the card, and an optional round confirm button on the trailing
/// corner. Both buttons sit `DSSheet.buttonInset` from the card's edges, so
/// they are concentric with its corners.
struct DSSheetHeader<Title: View, Confirm: View>: View {
    let onClose: () -> Void
    var closeLabel: String = "Cancel"
    @ViewBuilder let title: () -> Title
    @ViewBuilder let confirm: () -> Confirm

    var body: some View {
        ZStack {
            title()
                .lineLimit(1)
                .truncationMode(.tail)
                // Kept clear of both corner buttons so it stays centred on
                // the card however long it gets.
                .padding(.horizontal, DSSheet.buttonSize + 12)
                .frame(maxWidth: .infinity)

            HStack(spacing: 0) {
                DSSheetCornerButton(
                    systemImage: "xmark",
                    accessibilityLabel: closeLabel,
                    action: onClose
                )
                .keyboardShortcut(.cancelAction)
                Spacer(minLength: 0)
                confirm()
            }
        }
        .frame(height: DSSheet.buttonSize)
        .padding(.horizontal, DSSheet.buttonInset)
        .padding(.top, DSSheet.buttonInset)
    }
}

extension DSSheetHeader where Confirm == EmptyView {
    init(onClose: @escaping () -> Void, closeLabel: String = "Close", @ViewBuilder title: @escaping () -> Title) {
        self.onClose = onClose
        self.closeLabel = closeLabel
        self.title = title
        self.confirm = { EmptyView() }
    }
}

/// The floating card's surface: a thin material, so the dimmed window shows
/// through softly behind the glass controls on it, with the detail card's
/// hairline rim and drop shadow.
private struct DSSheetCardModifier: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        let theme = Theme.current(colorScheme)
        let shape = DSSheet.cardShape
        content
            .background { shape.fill(.thinMaterial) }
            .clipShape(shape)
            .overlay {
                shape
                    .strokeBorder(theme.borderStrong, lineWidth: 1)
                    .allowsHitTesting(false)
            }
            // Cast by a plain shape behind the card rather than by the card,
            // so the shadow is not rebuilt from every content pixel. The
            // shape itself is opaque, so it is punched back out: only the
            // shadow outside the card remains, and the material stays thin.
            .background {
                shape
                    .fill(.black)
                    .shadow(color: .black.opacity(colorScheme == .dark ? 0.52 : 0.24), radius: 30, x: 0, y: 18)
                    .mask {
                        Rectangle()
                            .padding(-120)
                            .overlay { shape.fill(.black).blendMode(.destinationOut) }
                            .compositingGroup()
                    }
                    .allowsHitTesting(false)
            }
    }
}

/// The Liquid Glass bar a sheet's header sits on. Content scrolls up under
/// it, the way it does under a window's toolbar in System Settings; the bar
/// spans the card's top edge, so its corners are the card's.
private struct DSSheetHeaderBarModifier: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        let shape = UnevenRoundedRectangle(
            topLeadingRadius: DSSheet.cornerRadius,
            bottomLeadingRadius: 0,
            bottomTrailingRadius: 0,
            topTrailingRadius: DSSheet.cornerRadius,
            style: .continuous
        )
        content
            // Buttons sit as far from the bar's bottom as from its top.
            .padding(.bottom, DSSheet.buttonInset)
            .frame(maxWidth: .infinity)
            // The gallery top bar's recipe (`liquidGlassBar`): glass with a
            // darker tint and a system separator, so the bar is as opaque as
            // that one and the sheets read as the same chrome.
            .background {
                Color.clear
                    .glassEffect(.regular.tint(DSGlassBarModifier.tint(isDark: colorScheme == .dark)), in: shape)
                    .overlay(alignment: .bottom) {
                        Rectangle()
                            .fill(Color(nsColor: .separatorColor))
                            .frame(height: 1)
                    }
                    .allowsHitTesting(false)
            }
    }
}

/// Floats a header bar over a sheet's scroll view, with the scroll content
/// and indicator inset by the bar's measured height so nothing starts under
/// it.
///
/// An overlay rather than `safeAreaBar`: under a safe-area bar, macOS draws
/// the scroll content past the scroll view's top edge, where the card's clip
/// shape does not catch it — fields scrolled up showed above the card. As an
/// overlay the scroll view keeps its ordinary clipping at the card's edge,
/// and the glass bar still refracts the content passing beneath it.
private struct DSSheetScrollHeaderModifier<Header: View>: ViewModifier {
    let header: Header
    @State private var barHeight: CGFloat = DSSheet.buttonInset * 2 + DSSheet.buttonSize

    func body(content: Content) -> some View {
        content
            // Not a `.scrollContent` margin: with a top content inset, a
            // sheet that opened on an existing snippet scrolled its focused
            // title field up under the bar. The content pads itself instead
            // (`dsSheetBarInset`), so the scroll view has no inset to misread.
            .environment(\.dsSheetBarHeight, barHeight)
            .contentMargins(.top, barHeight, for: .scrollIndicators)
            .overlay(alignment: .top) {
                header
                    .modifier(DSSheetHeaderBarModifier())
                    .onGeometryChange(for: CGFloat.self) { proxy in
                        proxy.size.height
                    } action: { height in
                        barHeight = height
                    }
            }
    }
}

extension EnvironmentValues {
    /// Height of the sheet header bar floating over the scroll view.
    @Entry var dsSheetBarHeight: CGFloat = 0
}

private struct DSSheetBarInsetModifier: ViewModifier {
    @Environment(\.dsSheetBarHeight) private var barHeight

    func body(content: Content) -> some View {
        content.padding(.top, barHeight)
    }
}

extension View {
    /// Starts a sheet's scroll content below its floating header bar. Apply
    /// to the content inside the `ScrollView` that `dsSheetScrollHeader`
    /// decorates.
    func dsSheetBarInset() -> some View {
        modifier(DSSheetBarInsetModifier())
    }

    /// Puts a sheet's header on a Liquid Glass bar floating over this scroll
    /// view; the content scrolls up under the glass.
    func dsSheetScrollHeader<Header: View>(@ViewBuilder _ header: () -> Header) -> some View {
        modifier(DSSheetScrollHeaderModifier(header: header()))
    }

    /// Card chrome for a floating sheet: thin material, rim and shadow in the
    /// detail card's concentric radius.
    func dsSheetCard() -> some View {
        modifier(DSSheetCardModifier())
    }
}
