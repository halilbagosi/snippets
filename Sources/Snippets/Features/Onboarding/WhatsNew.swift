import Foundation
import Observation
import SwiftUI

/// Which tour the welcome card is showing. Both are drawn by
/// `OnboardingView`: the same Mac, zooms, page dots and autoplay, with their
/// own pages and wording.
enum OnboardingTourKind: String, Hashable, Sendable {
    /// The first-launch tour of the whole app.
    case welcome
    /// What a release added, shown once to people who already know the app.
    case whatsNew

    var pages: [OnboardingPage] {
        switch self {
        case .welcome: OnboardingPage.all
        case .whatsNew: OnboardingPage.whatsNew
        }
    }

    /// The last page's button.
    var finishTitle: LocalizedStringResource {
        switch self {
        case .welcome: "Get Started"
        case .whatsNew: "Done"
        }
    }

    /// The top-right button's help, which ends the tour from any page.
    var skipTitle: LocalizedStringResource {
        switch self {
        case .welcome: "Skip the tour"
        case .whatsNew: "Close"
        }
    }

    /// Shown small between the top bar's buttons, so a card that looks like
    /// the welcome tour says why it is back.
    var heading: LocalizedStringResource? {
        switch self {
        case .welcome: nil
        case .whatsNew: "What's New in Snippets \(WhatsNew.release)"
        }
    }
}

/// Whether the What's New card is showing, and the newest release it has
/// been seen for.
///
/// It is for people updating: on a fresh install the welcome tour already
/// shows the app as it is now, so finishing that tour marks the current
/// release seen (``markSeen()``) and What's New never follows it.
@MainActor
@Observable
final class WhatsNew {
    static let seenReleaseDefaultsKey = "whatsNew.seenRelease"

    /// The release ``OnboardingPage/whatsNew`` describes. Bump it together
    /// with those pages, and everyone who has seen an older one sees the new
    /// ones once.
    nonisolated static let release = "2.0"

    /// The newest release whose What's New has been closed, by any route.
    private(set) var seenRelease: String?

    var isPresented = false

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let release: String

    /// `defaults` and `release` are injectable so tests neither mark the real
    /// app's card seen nor depend on the shipping release.
    init(defaults: UserDefaults = .standard, release: String = WhatsNew.release) {
        self.defaults = defaults
        self.release = release
        self.seenRelease = defaults.string(forKey: Self.seenReleaseDefaultsKey)
    }

    /// True until this release's card has been seen. A newer release seen
    /// (after a downgrade) counts as seen: its pages covered this one.
    var isUnseen: Bool {
        guard let seenRelease else { return true }
        return seenRelease.compare(release, options: .numeric) == .orderedAscending
    }

    /// At launch. Only for someone who finished the welcome tour on an
    /// earlier launch — anyone else is about to take that tour instead.
    func presentIfNeeded(hasCompletedOnboarding: Bool) {
        if hasCompletedOnboarding && isUnseen { isPresented = true }
    }

    /// Help ▸ What's New in Snippets.
    func present() {
        isPresented = true
    }

    /// Called when the card is closed, by any route.
    func complete() {
        isPresented = false
        markSeen()
    }

    /// Records this release as seen without showing anything: the welcome
    /// tour already covered it.
    func markSeen() {
        guard isUnseen else { return }
        seenRelease = release
        defaults.set(release, forKey: Self.seenReleaseDefaultsKey)
    }
}

// MARK: - Pages

extension OnboardingPage {
    /// Snippets 2.0: the new look, glass dropdowns and Clear Mode. Shot like
    /// the welcome tour — the demo library, the window floating on the tour's
    /// wallpaper — so the two tours read as one.
    static let whatsNew: [OnboardingPage] = [newLook, glassDropdowns, clearMode]

    /// A snippet opening out of the gallery on its glass card and closing
    /// back into it. The recording starts and ends on the gallery, so the
    /// still under it is the gallery too.
    static let newLook = OnboardingPage(
        id: "new-look",
        title: "A New Look",
        subtitle: "Snippets open on a see-through glass card\nthat floats over your gallery.",
        windowImage: "WhatsNewLook",
        windowClip: OnboardingClip(name: "WhatsNewLook", fileExtension: "mov"),
        panelImage: nil,
        zoom: 1.25,
        focus: .window(CGPoint(x: 756, y: 470))
    )

    /// The language dropdown in the New Snippet sheet, picked through a few
    /// languages so the capsule springs between widths.
    static let glassDropdowns = OnboardingPage(
        id: "glass-dropdowns",
        title: "Glass Dropdowns",
        subtitle: "Every menu is a Liquid Glass capsule that\nresizes smoothly as you pick.",
        windowImage: "WhatsNewDropdowns",
        windowClip: OnboardingClip(
            name: "WhatsNewDropdowns",
            fileExtension: "mp4",
            frame: CGRect(x: 400, y: 320, width: 660, height: 452)
        ),
        panelImage: nil,
        zoom: 1.7,
        focus: .window(CGPoint(x: 708, y: 520))
    )

    /// The gallery's three backgrounds, picked on the spot: the page shows
    /// the shot for the one you pick. See ``galleryBackgroundWindowImage(for:)``.
    static let clearMode = OnboardingPage(
        id: "clear-mode",
        title: "Clear Mode",
        subtitle: "See your desktop, softly blurred, behind the gallery.\nTry it here, or any time in Settings.",
        windowImage: "WhatsNewClear",
        panelImage: nil,
        zoom: 0.7,
        focus: .device(.top),
        controls: .galleryBackground
    )

    /// The gallery shot for a background on the Clear Mode page. The
    /// gradient is the welcome tour's own gallery shot; Clear Mode's was
    /// taken over the tour's wallpaper, so the desktop it blurs is the one
    /// drawn around the window.
    static func galleryBackgroundWindowImage(for mode: DotGridBackground.Mode) -> String {
        switch mode {
        case .animated: "OnboardingGallery"
        case .clear: "WhatsNewClear"
        case .focused: "WhatsNewFocused"
        }
    }
}
