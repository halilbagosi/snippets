import XCTest
@testable import Snippets

/// When What's New shows, and how tour pages turn on their own.
@MainActor
final class WhatsNewTests: XCTestCase {

    /// A throwaway defaults suite, so running the suite never marks the real
    /// app's news as seen.
    private func makeDefaults() -> UserDefaults {
        let suite = "WhatsNewTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        addTeardownBlock { UserDefaults.standard.removePersistentDomain(forName: suite) }
        return defaults
    }

    // MARK: Presentation

    func test_update_presentsOnceForSomeoneWhoTookTheTour() {
        let defaults = makeDefaults()
        let whatsNew = WhatsNew(defaults: defaults, release: "2.0")
        XCTAssertTrue(whatsNew.isUnseen)
        XCTAssertFalse(whatsNew.isPresented, "Nothing presents before the window asks")

        whatsNew.presentIfNeeded(hasCompletedOnboarding: true)
        XCTAssertTrue(whatsNew.isPresented)

        whatsNew.complete()
        XCTAssertFalse(whatsNew.isPresented)
        XCTAssertFalse(whatsNew.isUnseen)

        let relaunch = WhatsNew(defaults: defaults, release: "2.0")
        relaunch.presentIfNeeded(hasCompletedOnboarding: true)
        XCTAssertFalse(relaunch.isPresented, "Once per release")
    }

    /// A first launch takes the welcome tour instead.
    func test_freshInstall_doesNotPresent() {
        let whatsNew = WhatsNew(defaults: makeDefaults(), release: "2.0")

        whatsNew.presentIfNeeded(hasCompletedOnboarding: false)

        XCTAssertFalse(whatsNew.isPresented)
    }

    /// Finishing the welcome tour covers the release's news.
    func test_markSeen_keepsItFromFollowingTheWelcomeTour() {
        let defaults = makeDefaults()
        WhatsNew(defaults: defaults, release: "2.0").markSeen()

        let relaunch = WhatsNew(defaults: defaults, release: "2.0")
        relaunch.presentIfNeeded(hasCompletedOnboarding: true)

        XCTAssertFalse(relaunch.isPresented)
        XCTAssertEqual(defaults.string(forKey: WhatsNew.seenReleaseDefaultsKey), "2.0")
    }

    func test_newerRelease_presentsAgain() {
        let defaults = makeDefaults()
        WhatsNew(defaults: defaults, release: "2.0").complete()

        let next = WhatsNew(defaults: defaults, release: "2.1")
        next.presentIfNeeded(hasCompletedOnboarding: true)

        XCTAssertTrue(next.isPresented)
    }

    /// Releases compare as numbers: 2.10 is newer than 2.9.
    func test_releasesCompareNumerically() {
        let defaults = makeDefaults()
        WhatsNew(defaults: defaults, release: "2.9").complete()

        XCTAssertTrue(WhatsNew(defaults: defaults, release: "2.10").isUnseen)
    }

    /// After a downgrade the newer release's news already covered this one,
    /// and marking it seen must not walk the record back.
    func test_olderRelease_countsAsSeen() {
        let defaults = makeDefaults()
        WhatsNew(defaults: defaults, release: "3.0").complete()

        let older = WhatsNew(defaults: defaults, release: "2.0")
        XCTAssertFalse(older.isUnseen)
        older.markSeen()
        XCTAssertEqual(defaults.string(forKey: WhatsNew.seenReleaseDefaultsKey), "3.0")
    }

    /// The Help menu reopens it whatever has been seen.
    func test_present_reopensAfterSeen() {
        let whatsNew = WhatsNew(defaults: makeDefaults(), release: "2.0")
        whatsNew.complete()

        whatsNew.present()

        XCTAssertTrue(whatsNew.isPresented)
    }

    // MARK: Pages

    func test_whatsNewPages_haveUniqueIDsAndEndOnClearMode() {
        let pages = OnboardingTourKind.whatsNew.pages
        XCTAssertEqual(Set(pages.map(\.id)).count, pages.count)
        XCTAssertEqual(pages.last?.controls, .galleryBackground)
        XCTAssertEqual(OnboardingTourKind.welcome.pages.map(\.id), OnboardingPage.all.map(\.id))
    }

    /// Every shot and recording the pages name is in the app.
    func test_whatsNewMedia_isBundled() {
        for page in OnboardingTourKind.whatsNew.pages {
            XCTAssertNotNil(NSImage(named: page.windowImage), page.windowImage)
            if let clip = page.windowClip {
                XCTAssertNotNil(clip.url(for: .light), "\(clip.name) light")
                XCTAssertNotNil(clip.url(for: .dark), "\(clip.name) dark")
            }
        }
        for mode in [DotGridBackground.Mode.animated, .clear, .focused] {
            let name = OnboardingPage.galleryBackgroundWindowImage(for: mode)
            XCTAssertNotNil(NSImage(named: name), name)
        }
    }

    // MARK: Autoplay

    private let still = OnboardingPage.all.first { $0.windowClip == nil && $0.controls == nil }!
    private let recorded = OnboardingPage.all.first { $0.windowClip != nil }!
    private let withControls = OnboardingPage.appearance

    func test_autoplay_stillTurnsAfterItsTime() {
        XCTAssertEqual(
            OnboardingAutoplay.forPage(still, isLast: false, playsClip: false, isEnabled: true),
            .still(OnboardingAutoplay.stillDuration)
        )
    }

    func test_autoplay_recordingTurnsWhenItEnds() {
        XCTAssertEqual(OnboardingAutoplay.forPage(recorded, isLast: false, playsClip: true, isEnabled: true), .clip)
    }

    /// Under Reduce Motion the recording doesn't play, so its still's time
    /// applies.
    func test_autoplay_recordingNotPlaying_isAStill() {
        XCTAssertEqual(
            OnboardingAutoplay.forPage(recorded, isLast: false, playsClip: false, isEnabled: true),
            .still(OnboardingAutoplay.stillDuration)
        )
    }

    func test_autoplay_waitsOnControlsTheLastPageAndWhenOff() {
        XCTAssertEqual(OnboardingAutoplay.forPage(withControls, isLast: false, playsClip: false, isEnabled: true), .manual)
        XCTAssertEqual(OnboardingAutoplay.forPage(still, isLast: true, playsClip: false, isEnabled: true), .manual)
        XCTAssertEqual(OnboardingAutoplay.forPage(recorded, isLast: false, playsClip: true, isEnabled: false), .manual)
    }

    // MARK: Page clock

    func test_clock_runsToItsDuration() {
        let t0 = Date(timeIntervalSinceReferenceDate: 1000)
        var clock = OnboardingPageClock(pageID: "p")
        XCTAssertFalse(clock.hasStarted)
        XCTAssertEqual(clock.fraction(at: t0), 0)
        XCTAssertNil(clock.remaining(at: t0))

        clock.start(duration: 6, at: t0, running: true)

        XCTAssertTrue(clock.isRunning)
        XCTAssertEqual(clock.fraction(at: t0.addingTimeInterval(3)), 0.5, accuracy: 1e-9)
        XCTAssertEqual(clock.remaining(at: t0.addingTimeInterval(4))!, 2, accuracy: 1e-9)
        XCTAssertEqual(clock.fraction(at: t0.addingTimeInterval(60)), 1, "Caps at full")
        XCTAssertEqual(clock.remaining(at: t0.addingTimeInterval(60)), 0)
    }

    /// Time in the background doesn't count.
    func test_clock_holdsWhilePaused() {
        let t0 = Date(timeIntervalSinceReferenceDate: 1000)
        var clock = OnboardingPageClock(pageID: "p")
        clock.start(duration: 10, at: t0, running: true)

        clock.pause(at: t0.addingTimeInterval(4))
        XCTAssertFalse(clock.isRunning)
        XCTAssertEqual(clock.elapsed(at: t0.addingTimeInterval(100)), 4, accuracy: 1e-9)

        clock.resume(at: t0.addingTimeInterval(100))
        XCTAssertEqual(clock.elapsed(at: t0.addingTimeInterval(103)), 7, accuracy: 1e-9)
        XCTAssertEqual(clock.remaining(at: t0.addingTimeInterval(103))!, 3, accuracy: 1e-9)
    }

    /// Started with the window in the background, it waits for it to come
    /// forward; a resume before it starts does nothing.
    func test_clock_startedInBackground_waitsForResume() {
        let t0 = Date(timeIntervalSinceReferenceDate: 1000)
        var clock = OnboardingPageClock(pageID: "p")
        clock.resume(at: t0)
        XCTAssertNil(clock.resumedAt)

        clock.start(duration: 5, at: t0, running: false)
        XCTAssertFalse(clock.isRunning)
        XCTAssertEqual(clock.elapsed(at: t0.addingTimeInterval(30)), 0)

        clock.resume(at: t0.addingTimeInterval(30))
        XCTAssertEqual(clock.fraction(at: t0.addingTimeInterval(32.5)), 0.5, accuracy: 1e-9)
    }
}
