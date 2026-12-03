import SwiftUI
import Observation
#if canImport(AppKit)
import AppKit
#endif

/// Stores user appearance preferences, persisted via UserDefaults.
@MainActor
@Observable
final class AppearanceSettings {

    // MARK: - Persisted Keys

    private enum Key {
        static let colorScheme       = "settings.colorScheme"
        static let focusedMode       = "settings.focusedMode"
        static let clearMode         = "settings.clearMode"
        static let disableHover      = "settings.disableHoverEffects"
        static let themeColorHex     = "settings.themeColorHex"
        static let confirmSnippetDeletion = "settings.confirmSnippetDeletion"
        static let collectionDeletionBehavior = "settings.collectionDeletionBehavior"
    }

    /// Accent for a fresh install: system blue, which is also the icon's blue layer.
    nonisolated static let defaultThemeColorHex = "#0A84FF"

    private let defaults: UserDefaults

    // MARK: - Published State

    /// "system", "light", or "dark".
    var preferredColorScheme: String {
        didSet {
            defaults.set(preferredColorScheme, forKey: Key.colorScheme)
            applyAppAppearance()
        }
    }

    /// When true, the animated gradient background is hidden behind a plain
    /// canvas. Turning it on turns Clear Mode off: the two are alternative
    /// gallery backgrounds.
    var focusedMode: Bool {
        didSet {
            defaults.set(focusedMode, forKey: Key.focusedMode)
            if focusedMode, clearMode { clearMode = false }
        }
    }

    /// When true, the gallery's background is a blur of the desktop behind
    /// the window instead of the animated gradient. Turning it on turns
    /// Focused Mode off.
    var clearMode: Bool {
        didSet {
            defaults.set(clearMode, forKey: Key.clearMode)
            if clearMode, focusedMode { focusedMode = false }
        }
    }

    /// The gallery background these settings pick.
    var galleryBackground: DotGridBackground.Mode {
        if clearMode { return .clear }
        if focusedMode { return .focused }
        return .animated
    }

    /// When true, snippet card hover effects are suppressed.
    var disableHoverEffects: Bool {
        didSet { defaults.set(disableHoverEffects, forKey: Key.disableHover) }
    }

    /// Hex string for the user-chosen theme accent colour (e.g. "#0A84FF").
    var themeColorHex: String {
        didSet {
            defaults.set(themeColorHex, forKey: Key.themeColorHex)
            Theme.userAccent = Color(hex: themeColorHex)
        }
    }

    /// Whether to ask for confirmation when deleting a snippet.
    var confirmSnippetDeletion: Bool {
        didSet { defaults.set(confirmSnippetDeletion, forKey: Key.confirmSnippetDeletion) }
    }

    /// Behavior for deleting collections: "ask", "collectionOnly", "collectionAndContents".
    var collectionDeletionBehavior: String {
        didSet { defaults.set(collectionDeletionBehavior, forKey: Key.collectionDeletionBehavior) }
    }

    // MARK: - Computed Helpers

    var themeColor: Color {
        Color(hex: themeColorHex) ?? Color(hex: Self.defaultThemeColorHex)!
    }

    #if canImport(AppKit)
    /// AppKit appearance override for a stored preference; nil follows the system.
    nonisolated static func appearanceName(for preference: String) -> NSAppearance.Name? {
        switch preference {
        case "light": return .aqua
        case "dark":  return .darkAqua
        default:      return nil
        }
    }
    #endif

    /// Applies the preference at the AppKit level. SwiftUI's
    /// `preferredColorScheme(nil)` alone doesn't re-read the system appearance
    /// until the window is next activated, so switching to "system" would lag
    /// behind by one click; `NSApp.appearance = nil` takes effect immediately.
    private func applyAppAppearance() {
        #if canImport(AppKit)
        NSApp.appearance = Self.appearanceName(for: preferredColorScheme)
            .flatMap { NSAppearance(named: $0) }
        #endif
    }

    // MARK: - Init

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.preferredColorScheme = defaults.string(forKey: Key.colorScheme) ?? "system"
        let storedFocused = defaults.bool(forKey: Key.focusedMode)
        self.focusedMode          = storedFocused
        // Exclusive with Focused Mode; should both ever be stored on,
        // Focused wins, as the older setting.
        self.clearMode            = defaults.bool(forKey: Key.clearMode) && !storedFocused
        self.disableHoverEffects  = defaults.bool(forKey: Key.disableHover)
        self.themeColorHex        = defaults.string(forKey: Key.themeColorHex) ?? Self.defaultThemeColorHex

        if defaults.object(forKey: Key.confirmSnippetDeletion) == nil {
            self.confirmSnippetDeletion = true
        } else {
            self.confirmSnippetDeletion = defaults.bool(forKey: Key.confirmSnippetDeletion)
        }
        self.collectionDeletionBehavior = defaults.string(forKey: Key.collectionDeletionBehavior) ?? "ask"

        // Apply stored accent and appearance on launch.
        Theme.userAccent = Color(hex: self.themeColorHex)
        applyAppAppearance()
    }
}
