import SwiftUI
#if canImport(AppKit)
import AppKit
#endif

struct LanguageBadge: View {
    /// Shared chip heights — the card footer's copy and linked chips use
    /// `compactHeight` so the whole row lines up.
    static let compactHeight: CGFloat = 20
    static let regularHeight: CGFloat = 22

    @Environment(\.colorScheme) private var colorScheme
    let language: SupportedLanguage
    var compact: Bool = false

    /// A language chip's colours. The snippet card's copy and linked chips
    /// take theirs from here too, so the footer row reads as one family.
    struct ChipColors {
        /// The saturated language accent: the rim, and the pressed/active
        /// state's fill.
        let accent: Color
        let foreground: Color
        let fill: Color
        let stroke: Color
    }

    static func chipColors(for language: SupportedLanguage, scheme: ColorScheme) -> ChipColors {
        let isDark = scheme == .dark
        let baseAccent = Color(hex: language.accentHex) ?? Theme.current(scheme).accent
        let accent = baseAccent.saturation(3.0).brightness(isDark ? 0.22 : -0.15)
        let fillAccent = (Color(hex: language.accentHexSelectedFill) ?? accent)
            .saturation(2.5)
            .brightness(0.15)
        return ChipColors(
            accent: accent,
            foreground: isDark ? .white : baseAccent.blended(with: .black, ratio: 0.45),
            fill: fillAccent.opacity(isDark ? 0.20 : 0.12),
            stroke: accent.opacity(0.50)
        )
    }

    var body: some View {
        let theme = Theme.current(colorScheme)
        let colors = Self.chipColors(for: language, scheme: colorScheme)
        HStack(spacing: 5) {
            Image(systemName: language.symbolName)
                .symbolRenderingMode(.hierarchical)
                .font(Mono.font(size: compact ? 9 : 10, weight: .semibold))
            Text(language.rawValue.lowercased())
                .font(Mono.font(size: compact ? 10 : 11, weight: .semibold))
                .lineLimit(1)
        }
        .padding(.horizontal, compact ? 7 : 9)
        // A fixed height, not vertical padding: each SF Symbol has its own
        // glyph height, so padded chips with different icons (the card's
        // language badge beside its copy button) came out different sizes.
        .frame(height: compact ? Self.compactHeight : Self.regularHeight)
        .foregroundStyle(colors.foreground)
        .background {
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .fill(colors.fill)
                .overlay {
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .stroke(colors.stroke, lineWidth: 1)
                }
        }
        .accessibilityLabel(language.rawValue)
        .compositingGroup()
        .opacity(theme.scheme == .dark ? 1 : 1)
    }
}

extension Color {
    init?(hex: String) {
        var clean = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        if clean.hasPrefix("#") { clean.removeFirst() }
        guard clean.count == 6, let value = UInt64(clean, radix: 16) else { return nil }
        let r = Double((value >> 16) & 0xFF) / 255.0
        let g = Double((value >> 8) & 0xFF) / 255.0
        let b = Double(value & 0xFF) / 255.0
        self = Color(red: r, green: g, blue: b)
    }

    func hexString(fallback: String = "#0A84FF") -> String {
        #if canImport(AppKit)
        guard let color = NSColor(self).usingColorSpace(.sRGB) else { return fallback }
        let red = Int(round(max(0, min(color.redComponent, 1)) * 255))
        let green = Int(round(max(0, min(color.greenComponent, 1)) * 255))
        let blue = Int(round(max(0, min(color.blueComponent, 1)) * 255))
        return String(format: "#%02X%02X%02X", red, green, blue)
        #else
        return fallback
        #endif
    }

    func blended(with other: Color, ratio: Double) -> Color {
        #if canImport(AppKit)
        guard
            let base = NSColor(self).usingColorSpace(.sRGB),
            let target = NSColor(other).usingColorSpace(.sRGB)
        else { return self }

        let amount = max(0, min(ratio, 1))
        let inverse = 1 - amount
        return Color(
            red: Double(base.redComponent * inverse + target.redComponent * amount),
            green: Double(base.greenComponent * inverse + target.greenComponent * amount),
            blue: Double(base.blueComponent * inverse + target.blueComponent * amount),
            opacity: Double(base.alphaComponent * inverse + target.alphaComponent * amount)
        )
        #else
        return self
        #endif
    }

    /// WCAG relative luminance (0 black … 1 white), or nil when the colour
    /// can't be expressed in sRGB.
    var relativeLuminance: Double? {
        #if canImport(AppKit)
        guard let color = NSColor(self).usingColorSpace(.sRGB) else { return nil }
        func linear(_ component: CGFloat) -> Double {
            let c = Double(max(0, min(component, 1)))
            return c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(color.redComponent)
            + 0.7152 * linear(color.greenComponent)
            + 0.0722 * linear(color.blueComponent)
        #else
        return nil
        #endif
    }
}
