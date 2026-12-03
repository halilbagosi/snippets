import Foundation

/// How a tour page moves on by itself.
///
/// A recording plays through once and the page turns as it ends; a still
/// turns after ``stillDuration``. Pages that ask for something — controls to
/// set, or the last page's button — wait. The current page dot fills as the
/// time runs, so the turn never comes as a surprise.
enum OnboardingAutoplay: Equatable, Sendable {
    /// Waits for Continue.
    case manual
    /// A still, shown this long.
    case still(TimeInterval)
    /// A recording; the page turns when it has played once.
    case clip

    /// Long enough to read a title and two lines and look at the shot.
    static let stillDuration: TimeInterval = 6

    /// A recording that has not drawn a frame after this long is treated as
    /// a still, so a clip that fails to decode cannot stall the tour.
    static let clipStartTimeout: TimeInterval = 4

    /// - Parameters:
    ///   - playsClip: the page's recording is playing — it has one, it is
    ///     bundled for this appearance, and Reduce Motion is off.
    ///   - isEnabled: false where a page turning on its own gets in the way,
    ///     such as under VoiceOver, which would lose its place.
    static func forPage(_ page: OnboardingPage, isLast: Bool, playsClip: Bool, isEnabled: Bool) -> Self {
        guard isEnabled, !isLast, page.controls == nil else { return .manual }
        return playsClip ? .clip : .still(stillDuration)
    }
}

/// The time spent on one page, held while the window is in the background so
/// a page doesn't turn while nobody is looking.
struct OnboardingPageClock: Equatable {
    let pageID: String
    /// How long the page runs; nil until it starts — never, for a manual
    /// page, and only once its first frame is up, for a recording.
    private(set) var duration: TimeInterval?
    /// Time run before the latest resume.
    private var banked: TimeInterval = 0
    /// When the clock last started running; nil while paused.
    private(set) var resumedAt: Date?

    init(pageID: String) {
        self.pageID = pageID
    }

    var hasStarted: Bool { duration != nil }
    var isRunning: Bool { duration != nil && resumedAt != nil }

    /// Starts the page's time, running or — with the window in the
    /// background — held until ``resume(at:)``.
    mutating func start(duration: TimeInterval, at date: Date, running: Bool) {
        self.duration = max(0, duration)
        banked = 0
        resumedAt = running ? date : nil
    }

    mutating func pause(at date: Date) {
        guard let resumedAt else { return }
        banked += max(0, date.timeIntervalSince(resumedAt))
        self.resumedAt = nil
    }

    /// Does nothing before ``start(duration:at:running:)``: starting picks up
    /// whether the window is active then.
    mutating func resume(at date: Date) {
        guard duration != nil, resumedAt == nil else { return }
        resumedAt = date
    }

    func elapsed(at date: Date) -> TimeInterval {
        banked + (resumedAt.map { max(0, date.timeIntervalSince($0)) } ?? 0)
    }

    /// 0 to 1; 0 before the clock starts.
    func fraction(at date: Date) -> Double {
        guard let duration else { return 0 }
        guard duration > 0 else { return 1 }
        return min(1, elapsed(at: date) / duration)
    }

    /// Time left until the page turns; nil before the clock starts.
    func remaining(at date: Date) -> TimeInterval? {
        duration.map { max(0, $0 - elapsed(at: date)) }
    }
}
