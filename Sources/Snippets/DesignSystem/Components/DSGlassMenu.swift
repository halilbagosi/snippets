import SwiftUI

/// The app's dropdown: a native menu opened from a Liquid Glass capsule
/// holding an optional mark, the current value and a chevron — the look of
/// the agent selector in Settings. Every dropdown uses it so they read as
/// one control.
///
/// `controlSize` sets the capsule: regular is 30pt, small and mini 24pt.
struct DSGlassMenu<Label: View, Content: View>: View {
    private let content: Content
    private let label: Label
    /// What the label shows; a change springs the capsule to its new width.
    private let labelValue: AnyHashable?

    @Environment(\.controlSize) private var controlSize
    @Environment(\.isEnabled) private var isEnabled

    init(
        labelValue: AnyHashable? = nil,
        @ViewBuilder content: () -> Content,
        @ViewBuilder label: () -> Label
    ) {
        self.labelValue = labelValue
        self.content = content()
        self.label = label()
    }

    var body: some View {
        let metrics = DSGlassCapsuleMetrics(controlSize)
        Menu {
            content
        } label: {
            HStack(spacing: 6) {
                label
                    // A new value is a new label: the old one leaves quickly
                    // from where it stood and the new one fades in once the
                    // capsule is most of the way to its width. Cross-fading
                    // them through the whole spring drew each at its own width
                    // over a capsule sized for neither — the longer one spilled
                    // over the chevron and past the glass.
                    .id(labelValue)
                    .transition(Self.labelSwap)
                Image(systemName: "chevron.down")
                    .font(.system(size: metrics.fontSize - 3, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            .dsGlassCapsule(metrics, isEnabled: isEnabled)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        // A menu pick arrives without a transaction, so the capsule jumped
        // to the new value's width; this springs it there. (`DSGlassPicker`
        // animates the pick itself, so the layout around the capsule moves
        // with it.)
        .animation(glassMenuMotion, value: labelValue)
    }

    private static var labelSwap: AnyTransition {
        .asymmetric(
            insertion: .opacity.animation(.easeOut(duration: 0.16).delay(0.07)),
            removal: .opacity.animation(.easeOut(duration: 0.07))
        )
    }
}

extension View {
    /// Text beside a dropdown that rewraps as the dropdown changes width:
    /// cross-fades between its one-line and wrapped layouts instead of
    /// sliding its second line up into the first, which ran the words into
    /// each other halfway (“CollectionDeletion Behavior”). The fade is
    /// quicker than the row's spring, so the two layouts overlap only
    /// briefly; the text still moves with the row, which barely shifts it.
    func dsCrossfadesLineBreaks() -> some View {
        contentTransition(.opacity)
            .transaction { transaction in
                if transaction.animation != nil {
                    transaction.animation = .easeInOut(duration: 0.18)
                }
            }
    }
}

/// A value growing or shrinking a dropdown's capsule reflows what sits beside
/// it, so the change takes the reflow curve rather than a quick toggle's.
private let glassMenuMotion = DSToken.Motion.reveal

/// A `DSGlassMenu` that picks one value: the menu lists the options with a
/// checkmark on the current one, as the system's inline picker draws it.
struct DSGlassPicker<Value: Hashable, Options: View, Label: View>: View {
    @Binding var selection: Value
    private let options: Options
    private let label: Label

    init(
        selection: Binding<Value>,
        @ViewBuilder options: () -> Options,
        @ViewBuilder label: () -> Label
    ) {
        _selection = selection
        self.options = options()
        self.label = label()
    }

    var body: some View {
        // The pick is made inside an animation, not just the capsule's
        // redraw: a wider capsule squeezes what sits beside it — a caption
        // wraps onto a second line, its row grows, the rows below move down —
        // and all of that jumped in one frame while only the capsule sprang.
        let selection = $selection
        let animatedSelection = Binding(
            get: { selection.wrappedValue },
            set: { value in
                withAnimation(glassMenuMotion) {
                    selection.wrappedValue = value
                }
            }
        )
        DSGlassMenu(labelValue: AnyHashable(self.selection)) {
            Picker("", selection: animatedSelection) { options }
                .pickerStyle(.inline)
                .labelsHidden()
        } label: {
            label
        }
    }
}

/// Height and type size of a glass capsule control at a `ControlSize`.
struct DSGlassCapsuleMetrics {
    let height: CGFloat
    let fontSize: CGFloat
    /// The square a leading mark (logo or symbol) is fitted into.
    let iconSize: CGFloat = 14

    init(_ controlSize: ControlSize) {
        let isCompact = controlSize == .small || controlSize == .mini
        height = isCompact ? 24 : 30
        fontSize = isCompact ? 12 : 13
    }
}

extension View {
    /// The glass capsule behind a dropdown or a button beside one, so the two
    /// sit at one height: the system draws a glass menu with less padding
    /// than a glass button.
    func dsGlassCapsule(_ metrics: DSGlassCapsuleMetrics, isEnabled: Bool = true) -> some View {
        font(.system(size: metrics.fontSize, weight: .medium))
            .lineLimit(1)
            .padding(.horizontal, metrics.height * 0.42)
            .frame(height: metrics.height)
            .contentShape(Capsule())
            // Glass behind the label, not around it: a label inside
            // `glassEffect` is composited into the glass, and while a label's
            // text or symbol swaps, the swapping content showed as a dark box
            // inside the capsule.
            .background {
                Capsule()
                    .fill(.clear)
                    .glassEffect(.regular.interactive(), in: Capsule())
            }
            .opacity(isEnabled ? 1 : 0.45)
    }
}
