import SwiftUI

public struct DSGlassModifier<S: Shape>: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme

    public let shape: S
    public let tint: Color?
    public let interactive: Bool
    public let borderOpacity: Double?
    public let shadowRadius: CGFloat
    public let shadowY: CGFloat
    public let glassID: String?
    public let glassNamespace: Namespace.ID?
    /// Tints the system glass itself. Unlike `tint` (an overlay drawn by
    /// SwiftUI on the static frame) it is part of the material, so it
    /// follows the glass as it morphs — and it reads far more saturated.
    public let glassTint: Color?
    /// Whether to draw the white and `tint` fills over the glass. Off for
    /// controls whose glass morphs: those fills are static layers that stay
    /// put while the material moves, and read as a box under the button.
    public let drawsFills: Bool

    public init(shape: S, tint: Color? = nil, interactive: Bool = false, borderOpacity: Double? = nil, shadowRadius: CGFloat = DSToken.Shadow.liquidRadius, shadowY: CGFloat = DSToken.Shadow.liquidY, glassID: String? = nil, glassNamespace: Namespace.ID? = nil, glassTint: Color? = nil, drawsFills: Bool = true) {
        self.shape = shape
        self.glassTint = glassTint
        self.drawsFills = drawsFills
        self.tint = tint
        self.interactive = interactive
        self.borderOpacity = borderOpacity
        self.shadowRadius = shadowRadius
        self.shadowY = shadowY
        self.glassID = glassID
        self.glassNamespace = glassNamespace
    }

    public func body(content: Content) -> some View {
        let isDark = colorScheme == .dark
        let resolvedBorderOpacity = borderOpacity ?? (isDark ? 0.18 : 0.42)

        return decorated(
            identified(content.glassEffect(material, in: shape)),
            borderOpacity: resolvedBorderOpacity,
            isDark: isDark
        )
    }

    private var material: Glass {
        var glass = Glass.regular
        if let glassTint { glass = glass.tint(glassTint) }
        return interactive ? glass.interactive() : glass
    }

    /// Give the glass a stable identity inside its `GlassEffectContainer`.
    ///
    /// Without one, a surface that is inserted or removed is a brand-new shape
    /// to the container: it re-resolves the merged glass geometry on its own
    /// schedule, while the stroke and shadow below are drawn by SwiftUI
    /// immediately. The two land on different frames and the rim shows up
    /// before the material fills it in. With an ID the container morphs the
    /// member as one piece.
    @ViewBuilder
    private func identified<V: View>(_ view: V) -> some View {
        if let glassID, let glassNamespace {
            view.glassEffectID(glassID, in: glassNamespace)
        } else {
            view
        }
    }

    private func decorated<V: View>(_ view: V, borderOpacity: Double, isDark: Bool) -> some View {
        view
            .overlay {
                if drawsFills {
                    shape
                        .fill(DSToken.Color.LiquidGlass.fill(isDark: isDark))
                        .allowsHitTesting(false)
                }
            }
            .overlay {
                if drawsFills, let tint {
                    shape
                        .fill(DSToken.Color.LiquidGlass.tintFill(tint: tint, isDark: isDark))
                        .allowsHitTesting(false)
                }
            }
            .overlay {
                if borderOpacity > 0 {
                    shape
                        .stroke(.white.opacity(borderOpacity), lineWidth: 1)
                        .allowsHitTesting(false)
                }
            }
            .shadow(
                color: (shadowRadius > 0 || shadowY > 0) ? DSToken.Color.LiquidGlass.shadow(isDark: isDark) : .clear,
                radius: shadowRadius,
                x: 0,
                y: shadowY
            )
    }
}

/// Liquid Glass chrome for a panel whose *content pixels are the point* — a
/// running preview, a shader canvas, a rendered page.
///
/// `DSGlassModifier` composites its material and two full-area fills **above**
/// the content: in light mode that is `.white.opacity(0.16)` plus the tint over
/// every pixel, and the system glass backdrop paints after the content as well.
/// For chrome that is the intended look. Over a live preview it is a veil — the
/// panel reads as a washed-out bright rectangle, most obviously in the window
/// between the preview mounting and its engine's first frame, where the veil is
/// the brightest thing on screen.
///
/// This variant keeps the identical material recipe but places all of it
/// *behind* the content, so only the hairline rim and the drop shadow sit on
/// top. A preview that has started shows true pixels; one that has not shows
/// its own opaque backdrop rather than glass.
public struct DSGlassWellModifier<S: Shape>: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme

    public let shape: S
    public let tint: Color?
    public let borderOpacity: Double?
    public let shadowRadius: CGFloat
    public let shadowY: CGFloat

    public init(
        shape: S,
        tint: Color? = nil,
        borderOpacity: Double? = nil,
        shadowRadius: CGFloat = DSToken.Shadow.liquidRadius,
        shadowY: CGFloat = DSToken.Shadow.liquidY
    ) {
        self.shape = shape
        self.tint = tint
        self.borderOpacity = borderOpacity
        self.shadowRadius = shadowRadius
        self.shadowY = shadowY
    }

    public func body(content: Content) -> some View {
        let isDark = colorScheme == .dark
        let resolvedBorderOpacity = borderOpacity ?? (isDark ? 0.18 : 0.42)

        return content
            .background { material(isDark: isDark) }
            .clipShape(shape)
            .overlay {
                shape
                    .stroke(.white.opacity(resolvedBorderOpacity), lineWidth: 1)
                    .allowsHitTesting(false)
            }
            .shadow(
                color: (shadowRadius > 0 || shadowY > 0) ? DSToken.Color.LiquidGlass.shadow(isDark: isDark) : .clear,
                radius: shadowRadius,
                x: 0,
                y: shadowY
            )
    }

    @ViewBuilder
    private func material(isDark: Bool) -> some View {
        Color.clear
            .glassEffect(.regular, in: shape)
            .overlay {
                shape.fill(DSToken.Color.LiquidGlass.fill(isDark: isDark))
            }
            .overlay {
                if let tint {
                    shape.fill(DSToken.Color.LiquidGlass.tintFill(tint: tint, isDark: isDark))
                }
            }
            .allowsHitTesting(false)
    }
}

/// Chrome-bar Liquid Glass for window-edge strips (search header, status bar).
///
/// Mirrors how Xcode and Finder render their bars: the same glass material as
/// the rest of the chrome, but with a subtle darker tint so the strip reads as
/// window chrome rather than content, separated by a hairline system divider.
public struct DSGlassBarModifier<S: Shape>: ViewModifier {
    public typealias DividerEdge = DSGlassBar.DividerEdge

    public let dividerEdge: DividerEdge?
    public let shape: S

    public init(dividerEdge: DividerEdge? = nil, shape: S) {
        self.dividerEdge = dividerEdge
        self.shape = shape
    }

    public func body(content: Content) -> some View {
        content
            .background {
                DSGlassBarSurface(shape: shape, dividerEdge: dividerEdge)
                    .ignoresSafeArea()
            }
    }
}

extension DSGlassBarModifier where S == Rectangle {
    public init(dividerEdge: DividerEdge? = nil) {
        self.init(dividerEdge: dividerEdge, shape: Rectangle())
    }
}

/// What every chrome bar shares.
public enum DSGlassBar {
    /// Which edge of the bar faces the content, and gets the separator.
    public enum DividerEdge {
        case top
        case bottom
    }

    /// Darker tint, similar to the bottom bar in Xcode or the path bar in
    /// Finder.
    public static func tint(isDark: Bool) -> SwiftUI.Color {
        .black.opacity(isDark ? 0.34 : 0.08)
    }

    /// The height the bar's glass is laid out at, at least.
    ///
    /// Liquid Glass thickens with its size: a tall pane frosts nearly opaque
    /// while a thin strip stays clear enough for the content under it to show
    /// through as coloured smudges. The gallery's top bar is tall, its status
    /// bar is one line, so with the same recipe the two read as different
    /// materials. Every bar's glass is therefore laid out this tall, running
    /// on past the bar's outer edge, and clipped back to the bar — so a
    /// one-line strip frosts exactly like the top bar.
    static let minimumGlassHeight: CGFloat = 400

    /// How far the bar's glass runs past the bar on each side, so its edge
    /// highlight falls outside the clip.
    static let edgeBleed: CGFloat = 40
}

/// The glass behind a chrome bar: the tinted material at the top bar's
/// density (see `DSGlassBar.minimumGlassHeight`), clipped to `shape`, with a
/// hairline separator on its inner edge.
public struct DSGlassBarSurface<S: Shape>: View {
    @Environment(\.colorScheme) private var colorScheme

    let shape: S
    let dividerEdge: DSGlassBar.DividerEdge?

    public init(shape: S, dividerEdge: DSGlassBar.DividerEdge?) {
        self.shape = shape
        self.dividerEdge = dividerEdge
    }

    public var body: some View {
        // The glass is pinned to the bar's inner edge (the divider's) and
        // grows outward, past the window or card edge, where it is clipped.
        let inner: Alignment = dividerEdge == .top ? .top : .bottom
        Color.clear
            .overlay(alignment: inner) {
                Rectangle()
                    .fill(.clear)
                    .glassEffect(.regular.tint(DSGlassBar.tint(isDark: colorScheme == .dark)), in: Rectangle())
                    // Glass rims its shape with a bright edge highlight. Run
                    // it past the bar on every side so the clip cuts the rim
                    // off — otherwise it traces the bar's top and sides as a
                    // pale outline, plainest on light glass.
                    .padding(-DSGlassBar.edgeBleed)
                    .frame(minHeight: DSGlassBar.minimumGlassHeight)
            }
            .clipShape(shape)
            .overlay(alignment: inner) {
                if dividerEdge != nil {
                    Rectangle()
                        .fill(Color(nsColor: .separatorColor))
                        .frame(height: 1)
                }
            }
            .allowsHitTesting(false)
    }
}

public extension View {
    /// Darker-tinted Liquid Glass chrome bar (Xcode/Finder-style strip).
    func liquidGlassBar(divider edge: DSGlassBar.DividerEdge? = nil) -> some View {
        modifier(DSGlassBarModifier(dividerEdge: edge))
    }

    /// The chrome bar's glass in `shape` — for a bar on a card's edge, whose
    /// outer corners are the card's.
    func liquidGlassBar<S: Shape>(divider edge: DSGlassBar.DividerEdge? = nil, in shape: S) -> some View {
        modifier(DSGlassBarModifier(dividerEdge: edge, shape: shape))
    }

    /// Liquid Glass panel for live content — material strictly behind, only a
    /// hairline rim on top. Use for anything whose own pixels must be shown
    /// faithfully (previews); use `liquidGlassSurface` for chrome.
    func liquidGlassWell<S: Shape>(
        in shape: S,
        tint: Color? = nil,
        borderOpacity: Double? = nil,
        shadowRadius: CGFloat = DSToken.Shadow.liquidRadius,
        shadowY: CGFloat = DSToken.Shadow.liquidY
    ) -> some View {
        modifier(
            DSGlassWellModifier(
                shape: shape,
                tint: tint,
                borderOpacity: borderOpacity,
                shadowRadius: shadowRadius,
                shadowY: shadowY
            )
        )
    }

    /// - Parameters:
    ///   - glassID: Identity for this surface within its enclosing
    ///     `GlassEffectContainer`. Pass one (with `glassNamespace`) whenever the
    ///     surface can be inserted or removed while the container stays on
    ///     screen, so the material and the rim appear on the same frame.
    func liquidGlassSurface<S: Shape>(
        in shape: S,
        tint: Color? = nil,
        interactive: Bool = false,
        borderOpacity: Double? = nil,
        shadowRadius: CGFloat = DSToken.Shadow.liquidRadius,
        shadowY: CGFloat = DSToken.Shadow.liquidY,
        glassID: String? = nil,
        glassNamespace: Namespace.ID? = nil,
        glassTint: Color? = nil,
        drawsFills: Bool = true
    ) -> some View {
        modifier(
            DSGlassModifier(
                shape: shape,
                tint: tint,
                interactive: interactive,
                borderOpacity: borderOpacity,
                shadowRadius: shadowRadius,
                shadowY: shadowY,
                glassID: glassID,
                glassNamespace: glassNamespace,
                glassTint: glassTint,
                drawsFills: drawsFills
            )
        )
    }
}
