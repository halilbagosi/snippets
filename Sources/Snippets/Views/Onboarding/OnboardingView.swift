import AVFoundation
import SwiftUI
import VideoToolbox

/// The welcome tour, and What's New: a Mac on a card that zooms toward each
/// feature in turn, with the copy and screenshot blurring across on every
/// page. Pages turn on their own as their recording ends or their still has
/// been up a while (``OnboardingAutoplay``).
struct OnboardingView: View {
    /// Which pages, and the wording around them.
    var tour: OnboardingTourKind = .welcome
    /// Ends the tour. The presenter animates the card away and records the
    /// tour as seen.
    var onFinish: () -> Void = {}
    /// The Mac drawn on the card: the one this is running on, unless a
    /// preview picks another.
    var device: OnboardingDevice = .current
    /// Its colour; nil follows the appearance.
    var deviceFinish: OnboardingFinish? = OnboardingDevice.currentFinish
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOverEnabled
    @Environment(\.appearsActive) private var appearsActive
    @Environment(\.colorScheme) private var colorScheme

    @State private var pager: OnboardingPager
    /// The current page's time, which fills its dot and turns the page.
    @State private var clock = OnboardingPageClock(pageID: "")

    init(
        tour: OnboardingTourKind = .welcome,
        onFinish: @escaping () -> Void = {},
        device: OnboardingDevice = .current,
        deviceFinish: OnboardingFinish? = OnboardingDevice.currentFinish
    ) {
        self.tour = tour
        self.onFinish = onFinish
        self.device = device
        self.deviceFinish = deviceFinish
        _pager = State(initialValue: OnboardingPager(pageCount: tour.pages.count))
    }

    private var pages: [OnboardingPage] { tour.pages }
    private var page: OnboardingPage { pages[pager.index] }

    private enum Layout {
        static let cardSize = CGSize(width: 540, height: 620)
        /// The room for the Mac at rest. A laptop fills its width; an iMac
        /// or a display on a stand fills its height.
        static let deviceBox = CGSize(width: 530, height: 324)
        static let deviceTop: CGFloat = 54
        /// The width of the screen the zoom levels were tuned on. Zoomed
        /// pages magnify every Mac's screen to the size this one reached, so
        /// a feature comes out the same however much frame surrounds it.
        static let tunedScreenWidth: CGFloat = 462.7
        /// The stage runs under the copy, so a zoomed screen can fade out
        /// behind the title rather than stop at a hard edge.
        static let stageHeight: CGFloat = 470
        /// Where a page's controls sit: under a Mac shrunk to make room,
        /// above the page dots.
        static let controlsTop: CGFloat = 290
        static let controlsHeight: CGFloat = 136
        /// The top bar's buttons: `.glass` circles, 28pt across around their
        /// 20pt symbols, inset by the bar's padding.
        static let cornerButtonDiameter: CGFloat = 28
        static let cornerButtonInset: CGFloat = DSToken.Spacing.md
        /// The blur under the top bar on zoomed pages: the bar's height
        /// and as much again to fade out in.
        static let topBlurHeight: CGFloat = (cornerButtonInset * 2 + cornerButtonDiameter) * 1.5
    }

    /// Concentric with the top bar's buttons: each circle's centre is its
    /// corner arc's centre (radius = inset + button radius). A system sheet's
    /// corners are far tighter and not adjustable, which is why the tour is an
    /// in-window card rather than a sheet.
    static let cornerRadius: CGFloat = Layout.cornerButtonInset + Layout.cornerButtonDiameter / 2

    var body: some View {
        ZStack(alignment: .top) {
            stage
            controls
            VStack(spacing: 0) {
                Spacer(minLength: 0)
                copy
            }
            topBar
        }
        .frame(width: Layout.cardSize.width, height: Layout.cardSize.height)
        .background(Color(nsColor: .windowBackgroundColor))
        .clipShape(RoundedRectangle(cornerRadius: Self.cornerRadius, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: Self.cornerRadius, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.12), lineWidth: 1)
        }
        .onChange(of: pager.index, initial: true) { startClock() }
        .onChange(of: appearsActive) { _, isActive in
            if isActive { clock.resume(at: .now) } else { clock.pause(at: .now) }
        }
        // Restarted whenever the clock starts, pauses or resumes, so it
        // always sleeps for exactly what is left.
        .task(id: ClockKey(clock)) { await runClock() }
    }

    // MARK: Stage

    private var stage: some View {
        ZStack(alignment: .top) {
            framedDevice
                .id(reduceMotion ? page.id : "device")
                .transition(.opacity)
        }
        .frame(width: Layout.cardSize.width, height: Layout.stageHeight, alignment: .top)
        .clipped()
        .overlay(alignment: .bottom) {
            // Fades a magnified screen into the card behind the copy. At 1×
            // the whole Mac is in view and needs no fade.
            LinearGradient(
                stops: [
                    .init(color: .clear, location: 0),
                    .init(color: Color(nsColor: .windowBackgroundColor).opacity(0.92), location: 0.55),
                    .init(color: Color(nsColor: .windowBackgroundColor), location: 1),
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            .frame(height: 230)
            .opacity(page.zoom > 1 ? 1 : 0)
            .allowsHitTesting(false)
        }
        .overlay(alignment: .top) {
            // A magnified screen runs up under the top bar; blurring it
            // there, fading out below the buttons, keeps the bar and the
            // heading readable over busy shots.
            topBlur
                .opacity(page.zoom > 1 ? 1 : 0)
                .allowsHitTesting(false)
        }
        .accessibilityHidden(true)
    }

    /// The top bar's backing: the window's own material, densest behind the
    /// buttons and gone a little below them.
    private var topBlur: some View {
        let fade = LinearGradient(
            stops: [
                .init(color: .black, location: 0),
                .init(color: .black, location: 0.45),
                .init(color: .clear, location: 1),
            ],
            startPoint: .top,
            endPoint: .bottom
        )
        return ZStack {
            Rectangle().fill(.ultraThinMaterial)
            Color(nsColor: .windowBackgroundColor).opacity(0.25)
        }
        .frame(height: Layout.topBlurHeight)
        .mask(fade)
    }

    private var framedDevice: some View {
        let size = device.fittedSize(in: Layout.deviceBox)
        let framing = OnboardingFraming(
            zoom: page.zoom,
            focus: page.focus,
            frameSize: size,
            screen: device.screenRect(in: size, bleed: DeviceFrame<OnboardingDesktop>.bleed),
            tunedScreenWidth: Layout.tunedScreenWidth
        )
        return DeviceFrame(device: device, finish: deviceFinish, size: size) {
            OnboardingDesktop(page: page, isPlaying: appearsActive, onClipStart: clipStarted)
        }
        .scaleEffect(framing.scale, anchor: framing.anchor)
        .padding(.top, Layout.deviceTop)
    }

    // MARK: Controls

    private var controls: some View {
        ZStack {
            if let kind = page.controls {
                OnboardingControls(kind: kind)
                    .id(kind)
                    // Out quickly, in just after: two sets of controls
                    // fading through each other read as one garbled panel,
                    // and coming in late lets the Mac shrink out of the way
                    // first.
                    .transition(.asymmetric(
                        insertion: (reduceMotion
                            ? AnyTransition.opacity
                            : AnyTransition.opacity.combined(with: .offset(y: 14))
                        ).animation(DSToken.Motion.pageTurn.delay(0.16)),
                        removal: AnyTransition.opacity.animation(.easeOut(duration: 0.14))
                    ))
            }
        }
        .frame(width: Layout.cardSize.width, height: Layout.controlsHeight)
        .padding(.top, Layout.controlsTop)
    }

    // MARK: Copy

    private var copy: some View {
        VStack(spacing: DSToken.Spacing.sm) {
            PageDots(
                count: pager.pageCount,
                current: pager.index,
                clock: autoplay == .manual ? nil : clock,
                select: go(to:)
            )
            .padding(.bottom, DSToken.Spacing.xxs)

            VStack(spacing: DSToken.Spacing.xs) {
                Text(page.title)
                    .font(.system(size: 22, weight: .bold))
                Text(page.subtitle)
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .lineSpacing(2)
            }
            .id(page.id)
            .transition(reduceMotion ? AnyTransition.opacity : AnyTransition(.blurReplace))
            .frame(height: 74, alignment: .top)

            Button(action: advance) {
                Text(pager.isLast ? tour.finishTitle : "Continue")
                    .font(.system(size: 14, weight: .semibold))
                    .frame(width: 220)
                    .contentTransition(.opacity)
            }
            .buttonStyle(.glassProminent)
            .buttonBorderShape(.capsule)
            .controlSize(.extraLarge)
            .keyboardShortcut(.defaultAction)
            .padding(.top, DSToken.Spacing.xs)
        }
        .padding(.bottom, DSToken.Spacing.xl)
    }

    // MARK: Top bar

    private var topBar: some View {
        HStack {
            Button {
                if pager.isFirst { finish() } else { goBack() }
            } label: {
                Image(systemName: pager.isFirst ? "xmark" : "chevron.left")
                    .font(.system(size: 12, weight: .semibold))
                    .frame(width: 20, height: 20)
                    .contentTransition(.symbolEffect(.replace))
            }
            .keyboardShortcut(backShortcut)
            .help(leadingLabel)
            .accessibilityLabel(leadingLabel)

            Spacer()

            Button(action: finish) {
                Image(systemName: "checkmark")
                    .font(.system(size: 12, weight: .semibold))
                    .frame(width: 20, height: 20)
            }
            .keyboardShortcut(.cancelAction)
            .help(Text(tour.skipTitle))
            .accessibilityLabel(Text(tour.skipTitle))
        }
        .buttonStyle(.glass)
        .buttonBorderShape(.circle)
        .padding(Layout.cornerButtonInset)
        .overlay {
            if let heading = tour.heading {
                Text(heading)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .accessibilityAddTraits(.isHeader)
            }
        }
    }

    private var leadingLabel: Text {
        pager.isFirst ? Text("Close") : Text("Back")
    }

    /// Left arrow steps back; on the first page there is nothing behind,
    /// and the button there closes instead.
    private var backShortcut: KeyboardShortcut? {
        pager.isFirst ? nil : KeyboardShortcut(.leftArrow, modifiers: [])
    }

    // MARK: Actions

    private var pageTurn: Animation {
        reduceMotion ? .easeInOut(duration: 0.2) : DSToken.Motion.pageTurn
    }

    private func advance() {
        guard !pager.isLast else { return finish() }
        _ = withAnimation(pageTurn) { pager.advance() }
    }

    private func goBack() {
        _ = withAnimation(pageTurn) { pager.goBack() }
    }

    private func go(to page: Int) {
        _ = withAnimation(pageTurn) { pager.go(to: page) }
    }

    private func finish() {
        onFinish()
    }

    // MARK: Autoplay

    private var autoplay: OnboardingAutoplay {
        OnboardingAutoplay.forPage(
            page,
            isLast: pager.isLast,
            playsClip: !reduceMotion && page.windowClip?.url(for: colorScheme) != nil,
            isEnabled: !voiceOverEnabled
        )
    }

    /// A new page: a still's time starts now; a recording's waits for its
    /// first frame (``clipStarted(pageID:duration:)``).
    private func startClock() {
        clock = OnboardingPageClock(pageID: page.id)
        if case .still(let duration) = autoplay {
            clock.start(duration: duration, at: .now, running: appearsActive)
        }
    }

    /// A recording drew its first frame, with this long left to play.
    private func clipStarted(pageID: String, duration: TimeInterval) {
        guard pageID == clock.pageID, autoplay == .clip, !clock.hasStarted else { return }
        clock.start(duration: duration, at: .now, running: appearsActive)
    }

    /// Sleeps out the page's time and turns it. A recording that never
    /// starts falls back to a still's time.
    private func runClock() async {
        let pageID = clock.pageID
        guard clock.hasStarted else {
            guard autoplay == .clip else { return }
            try? await Task.sleep(for: .seconds(OnboardingAutoplay.clipStartTimeout))
            guard !Task.isCancelled, clock.pageID == pageID, !clock.hasStarted else { return }
            clock.start(duration: OnboardingAutoplay.stillDuration, at: .now, running: appearsActive)
            return
        }
        guard clock.isRunning, let remaining = clock.remaining(at: .now) else { return }
        try? await Task.sleep(for: .seconds(remaining))
        guard !Task.isCancelled, clock.pageID == pageID, page.id == pageID, !pager.isLast else { return }
        _ = withAnimation(pageTurn) { pager.advance() }
    }

    /// What `runClock` is restarted on.
    private struct ClockKey: Hashable {
        let pageID: String
        let duration: TimeInterval?
        let resumedAt: Date?

        init(_ clock: OnboardingPageClock) {
            pageID = clock.pageID
            duration = clock.duration
            resumedAt = clock.resumedAt
        }
    }
}

// MARK: - Page dots

/// The current page stretches into a capsule; the rest stay dots. Each dot
/// jumps to its page. On a page that turns by itself the current capsule is a
/// track that fills as the page's time runs.
private struct PageDots: View {
    let count: Int
    let current: Int
    /// The current page's time; nil on a page that waits for Continue.
    let clock: OnboardingPageClock?
    let select: (Int) -> Void

    var body: some View {
        HStack(spacing: 0) {
            ForEach(0..<count, id: \.self) { index in
                let isCurrent = index == current
                Button {
                    select(index)
                } label: {
                    Capsule()
                        .fill(isCurrent && clock == nil ? Color.primary : Color.primary.opacity(0.25))
                        .overlay(alignment: .leading) {
                            if isCurrent, let clock {
                                ProgressFill(clock: clock)
                            }
                        }
                        .frame(width: isCurrent ? 20 : 6, height: 6)
                        // A dot is too small to aim at; the hit area spans
                        // the gap to its neighbours.
                        .padding(.horizontal, 2.5)
                        .padding(.vertical, 6)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .pointerStyle(.link)
                .help(Text("Page \(index + 1)"))
            }
        }
        .padding(.vertical, -6)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Page \(current + 1) of \(count)")
        .accessibilityValue(Text("\(current + 1)"))
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: select(current + 1)
            case .decrement: select(current - 1)
            @unknown default: break
            }
        }
    }
}

/// The filled part of the current page's capsule. Redrawn on its own
/// timeline, so only the capsule updates as the time runs, not the card.
private struct ProgressFill: View {
    let clock: OnboardingPageClock

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !clock.isRunning)) { context in
            GeometryReader { proxy in
                Rectangle()
                    .fill(Color.primary)
                    .frame(width: proxy.size.width * clock.fraction(at: context.date))
            }
        }
        .clipShape(Capsule())
    }
}

// MARK: - Device

/// A picture of the Mac the tour runs on, with the screen showing through it.
/// The desktop is drawn under the picture, so the bezel's rounded corners
/// and notch sit over it as they do on the real thing.
private struct DeviceFrame<Screen: View>: View {
    @Environment(\.colorScheme) private var colorScheme
    let device: OnboardingDevice
    let finish: OnboardingFinish?
    let size: CGSize
    @ViewBuilder let screen: Screen

    /// How far the desktop runs under the bezel, past the screen's edge, so
    /// the picture's soft inner edge never shows a seam at any zoom.
    static var bleed: CGFloat { 0.5 }

    var body: some View {
        let rect = device.screenRect(in: size, bleed: Self.bleed)

        Image(device.imageName(finish: finish, colorScheme: colorScheme))
            .resizable()
            .interpolation(.high)
            .frame(width: size.width, height: size.height)
            .background(alignment: .topLeading) {
                screen
                    .frame(width: rect.width, height: rect.height)
                    .offset(x: rect.minX, y: rect.minY)
            }
            .compositingGroup()
            .shadow(color: .black.opacity(0.28), radius: 18, y: 10)
    }
}

// MARK: - Desktop

/// What is on the Mac's screen: wallpaper, menu bar, the app window and an
/// optional menu bar panel, laid out in the points they were captured at.
/// A screen of another shape spreads them as ``OnboardingScreenLayout``
/// says: window centred, status item and panel at the trailing end.
private struct OnboardingDesktop: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @Environment(AppearanceSettings.self) private var appearanceSettings

    let page: OnboardingPage
    /// False while the window is in the background: the recording holds its
    /// frame, as the page's clock does.
    var isPlaying = true
    /// A recording drew its first frame: the page it belongs to, and how long
    /// it has left to play.
    var onClipStart: (_ pageID: String, _ duration: TimeInterval) -> Void = { _, _ in }

    private static let menuBarHeight: CGFloat = 33
    /// A floating window centred on the screen, with wallpaper around it —
    /// a full-screen window leaves nothing to say "this is a Mac" at the
    /// tour's scale.
    private static let windowFrame = CGRect(x: 148, y: 105, width: 1216, height: 772)
    /// The quick-copy panel as it sat on screen, under the status item.
    ///
    /// Captured from the screen over a full-screen copy of this desktop —
    /// ``Wallpaper`` with the gallery shot at ``windowFrame`` — because the
    /// panel's material only renders its frosted blur against what is really
    /// behind it; captured on its own it comes out flat grey. The capture is
    /// then cut to the panel's rounded shape, so nothing of the real desktop
    /// shows at its corners, and the shadow is drawn here. Change the
    /// wallpaper, the window frame or the gallery shot and these need retaking.
    private static let panelFrame = CGRect(x: 1047, y: 37, width: 340, height: 420)
    private static let accentDissolve: Animation = .easeInOut(duration: 0.45)
    /// The agent session drawn over the window on the agents page.
    private static let terminalFrame = CGRect(x: 660, y: 330, width: 760, height: 470)

    var body: some View {
        GeometryReader { proxy in
            let layout = OnboardingScreenLayout(aspectRatio: proxy.size.width / proxy.size.height)
            let scale = proxy.size.width / layout.size.width
            let windowFrame = layout.place(Self.windowFrame, .centre)
            let terminalFrame = layout.place(Self.terminalFrame, .centre)
            let panelFrame = layout.place(Self.panelFrame, .trailing)

            ZStack(alignment: .topLeading) {
                Wallpaper()

                // Its own stack, so ``Dissolve``'s z-order only sorts one
                // shot against the one it replaces.
                ZStack(alignment: .topLeading) {
                    screenshot(windowImage, clip: page.windowClip, in: windowFrame, scale: scale)
                }
                // One layer, one shadow. Without the group SwiftUI shadows
                // each layer on its own, and a clip laid over the shot casts
                // a rectangular shadow across the window it sits in. The
                // group also keeps the shadow steady while one shot
                // dissolves into the next.
                .compositingGroup()
                .shadow(color: .black.opacity(0.45), radius: 30 * scale, y: 14 * scale)
                // Picking an accent swaps the whole shot. The swatch's own
                // spring is a quick press response, which makes the swap read
                // as a cut; the shots dissolve on a slower curve instead.
                .animation(Self.accentDissolve, value: appearanceSettings.themeColorHex)
                .animation(Self.accentDissolve, value: appearanceSettings.galleryBackground)

                if page.controls == .agents {
                    AgentSession(scale: scale)
                        .frame(width: terminalFrame.width * scale, height: terminalFrame.height * scale)
                        .shadow(color: .black.opacity(0.4), radius: 26 * scale, y: 12 * scale)
                        .offset(x: terminalFrame.minX * scale, y: terminalFrame.minY * scale)
                        .transition(.opacity.combined(with: .offset(y: 24 * scale)))
                }

                MenuBar(scale: scale, statusItemCenter: panelFrame.midX, isStatusItemOpen: page.panelImage != nil)
                    .frame(width: proxy.size.width, height: Self.menuBarHeight * scale)

                ZStack(alignment: .topLeading) {
                    if let panel = page.panelImage {
                        screenshot(panel, in: panelFrame, scale: scale, isPanel: true)
                    }
                }
                .compositingGroup()
                .shadow(color: .black.opacity(0.35), radius: 22 * scale, y: 10 * scale)
            }
            .frame(width: proxy.size.width, height: proxy.size.height, alignment: .topLeading)
        }
    }

    /// The appearance page shows the gallery in the accent you pick: one shot
    /// per preset, and the nearest of them for a custom colour. What's New's
    /// Clear Mode page shows the background you pick.
    private var windowImage: String {
        switch page.controls {
        case .appearance:
            OnboardingPage.accentWindowImage(forHex: appearanceSettings.themeColorHex)
        case .galleryBackground:
            OnboardingPage.galleryBackgroundWindowImage(for: appearanceSettings.galleryBackground)
        case .agents, nil:
            page.windowImage
        }
    }

    private func screenshot(
        _ name: String,
        clip: OnboardingClip? = nil,
        in frame: CGRect,
        scale: CGFloat,
        isPanel: Bool = false
    ) -> some View {
        Image(name)
            .resizable()
            .interpolation(.high)
            .frame(width: frame.width * scale, height: frame.height * scale)
            .overlay(alignment: .topLeading) {
                if let clip, !reduceMotion, let url = clip.url(for: colorScheme) {
                    let pageID = page.id
                    LoopingClip(url: url, loops: clip.loops, isPlaying: isPlaying) { duration in
                        onClipStart(pageID, duration)
                    }
                        // A new appearance is a different recording.
                        .id(url)
                        .frame(width: clip.frame.width * scale, height: clip.frame.height * scale)
                        .offset(x: clip.frame.minX * scale, y: clip.frame.minY * scale)
                }
            }
            .offset(x: frame.minX * scale, y: frame.minY * scale)
            // Keyed by image, so pages that share a shot keep it still while
            // the zoom moves, and only a real change dissolves across.
            .id(name)
            .transition(Dissolve.transition(holdingUntilCovered: !isPanel))
    }
}

/// Brings a shot in over the one it replaces, which stays opaque underneath
/// until the new one has covered it.
///
/// A plain cross-fade (or `.blurReplace`) fades both shots at once, so
/// halfway through neither covers the window and the wallpaper flashes
/// through it on every page turn. So the incoming shot fades in on top, and
/// the outgoing one is held, fully opaque and below it, until the fade is
/// over: its removal animation waits out ``holdDuration`` and then cuts.
///
/// No blur: magnified by the zoom, a blurred shot smears the window's edge
/// into the wallpaper, and the whole window goes to a pale haze for the
/// first frames of the turn.
private enum Dissolve {
    /// Longer than any fade it covers: the page turn's spring and the accent
    /// swap both settle well inside it.
    static let holdDuration: TimeInterval = 0.9

    /// The window always has a shot, so one leaving is always being
    /// covered. A menu bar panel can leave for nothing — the page after the
    /// last panel has none — and held, it would sit there whole for the
    /// length of the hold and then vanish. So a panel only waits long enough
    /// for a replacement to cover most of it, then fades.
    @MainActor
    static func transition(holdingUntilCovered: Bool) -> some Transition {
        AsymmetricTransition(
            insertion: Reveal(),
            removal: Hold().animation(
                holdingUntilCovered
                    ? .linear(duration: 0.01).delay(holdDuration)
                    : .easeOut(duration: 0.25).delay(0.2)
            )
        )
    }

    private struct Reveal: Transition {
        func body(content: Content, phase: TransitionPhase) -> some View {
            content
                .zIndex(1)
                .opacity(phase.isIdentity ? 1 : 0)
        }
    }

    private struct Hold: Transition {
        func body(content: Content, phase: TransitionPhase) -> some View {
            content
                .zIndex(0)
                .opacity(phase.isIdentity ? 1 : 0)
        }
    }
}

/// Plays a bundled clip on a loop — or once, holding its last frame — drawn as
/// SwiftUI images rather than through an `AVPlayerLayer`.
///
/// The tour blurs, zooms, clips and fades this shot. An AppKit-hosted player
/// would sit outside all of that: it flashes white when a transition
/// rasterises it, and paints over the fade at the bottom of the stage.
private struct LoopingClip: View {
    let url: URL
    var loops = true
    var isPlaying = true
    /// Called once, when the first frame is up, with the time the recording
    /// has left to play.
    var onStart: (TimeInterval) -> Void = { _ in }

    @State private var player = LoopingClipPlayer()

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !isPlaying)) { context in
            if let frame = player.frame(at: context.date) {
                Image(decorative: frame, scale: 1)
                    .resizable()
                    .interpolation(.high)
            }
        }
        .onAppear {
            player.onFirstFrame = onStart
            player.play(url, loops: loops)
            player.setPlaying(isPlaying)
        }
        .onChange(of: isPlaying) { _, playing in player.setPlaying(playing) }
        .onDisappear { player.stop() }
    }
}

/// An `AVPlayer` looping one item (or playing it once), read back a frame at
/// a time.
@MainActor
private final class LoopingClipPlayer {
    private let player = AVPlayer()
    private let output = AVPlayerItemVideoOutput(pixelBufferAttributes: [
        kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
    ])
    private var loopObserver: NSObjectProtocol?
    /// The last frame decoded, held while the player has nothing newer.
    private var current: CGImage?
    /// Told once, when the first frame decodes, how long is left to play.
    /// Called after the frame is drawn, not during it: the view it reports
    /// to changes state in response.
    var onFirstFrame: ((TimeInterval) -> Void)?

    func play(_ url: URL, loops: Bool) {
        guard player.currentItem == nil else { return }
        let item = AVPlayerItem(url: url)
        item.add(output)
        player.isMuted = true
        player.preventsDisplaySleepDuringVideoPlayback = false
        // Played once, the player stops on the last frame and ``frame(at:)``
        // keeps returning it.
        player.actionAtItemEnd = loops ? .none : .pause
        player.replaceCurrentItem(with: item)
        guard loops else { return player.play() }
        // Each looping clip's end already dissolves into its start, so a
        // plain seek back loops it without a seam.
        loopObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime,
            object: item,
            queue: .main
        ) { [player] _ in
            player.seek(to: .zero)
        }
        player.play()
    }

    func setPlaying(_ playing: Bool) {
        guard player.currentItem != nil else { return }
        if playing { player.play() } else { player.pause() }
    }

    func stop() {
        onFirstFrame = nil
        player.pause()
        if let loopObserver { NotificationCenter.default.removeObserver(loopObserver) }
        loopObserver = nil
        player.currentItem?.remove(output)
        player.replaceCurrentItem(with: nil)
        current = nil
    }

    func frame(at date: Date) -> CGImage? {
        let time = output.itemTime(forHostTime: CACurrentMediaTime())
        guard output.hasNewPixelBuffer(forItemTime: time),
              let buffer = output.copyPixelBuffer(forItemTime: time, itemTimeForDisplay: nil)
        else { return current }
        var image: CGImage?
        VTCreateCGImageFromCVPixelBuffer(buffer, options: nil, imageOut: &image)
        if let image {
            if current == nil, let onFirstFrame, let item = player.currentItem {
                self.onFirstFrame = nil
                let total = item.duration.seconds
                let left = total.isFinite ? max(0, total - time.seconds) : OnboardingAutoplay.stillDuration
                Task { @MainActor in onFirstFrame(left) }
            }
            current = image
        }
        return current
    }
}

/// A deep blue-violet field in the spirit of the macOS 26 wallpaper.
private struct Wallpaper: View {
    var body: some View {
        MeshGradient(
            width: 3,
            height: 3,
            points: [
                [0, 0], [0.5, 0], [1, 0],
                [0, 0.55], [0.6, 0.45], [1, 0.6],
                [0, 1], [0.45, 1], [1, 1],
            ],
            colors: [
                Color(red: 0.12, green: 0.08, blue: 0.55), Color(red: 0.30, green: 0.14, blue: 0.80), Color(red: 0.16, green: 0.22, blue: 0.85),
                Color(red: 0.32, green: 0.24, blue: 0.92), Color(red: 0.52, green: 0.62, blue: 0.98), Color(red: 0.22, green: 0.30, blue: 0.86),
                Color(red: 0.10, green: 0.10, blue: 0.48), Color(red: 0.36, green: 0.40, blue: 0.92), Color(red: 0.14, green: 0.12, blue: 0.58),
            ]
        )
    }
}

/// The macOS menu bar, drawn to scale: app menus on the left, the Snippets
/// status item and the system extras on the right.
private struct MenuBar: View {
    let scale: CGFloat
    /// Where the status item sits, in screen points — the panel hangs from it.
    let statusItemCenter: CGFloat
    let isStatusItemOpen: Bool

    var body: some View {
        let font = Font.system(size: 13 * scale)

        ZStack(alignment: .leading) {
            HStack(spacing: 20 * scale) {
                Image(systemName: "apple.logo")
                    .font(.system(size: 14 * scale))
                Text("Snippets").font(.system(size: 13 * scale, weight: .bold))
                ForEach(["File", "Edit", "View", "Window", "Help"], id: \.self) { Text($0) }
            }
            .padding(.leading, 22 * scale)

            Image(systemName: "scissors")
                .font(.system(size: 13 * scale, weight: .medium))
                .frame(width: 30 * scale, height: 22 * scale)
                .background {
                    Capsule()
                        .fill(.white.opacity(isStatusItemOpen ? 0.25 : 0))
                }
                .offset(x: (statusItemCenter - 15) * scale)

            HStack(spacing: 18 * scale) {
                Image(systemName: "battery.100percent")
                Image(systemName: "wifi")
                Image(systemName: "switch.2")
                Text("Wed 14 Oct  9:41")
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
            .padding(.trailing, 18 * scale)
        }
        .font(font)
        .foregroundStyle(.white)
        .lineLimit(1)
        .frame(maxHeight: .infinity)
    }
}

// MARK: - Agent session

/// A terminal with an agent using Snippets over MCP, drawn to scale on the
/// desktop. Drawn, not captured: it stands for any agent, and stays crisp at
/// whatever size the tour shows it.
private struct AgentSession: View {
    let scale: CGFloat

    private struct Line: Identifiable {
        let id: Int
        let text: String
        var color = Color(white: 0.86)
        var indent: CGFloat = 0
    }

    private static let green = Color(red: 0.42, green: 0.85, blue: 0.52)
    private static let violet = Color(red: 0.70, green: 0.62, blue: 1.0)
    private static let muted = Color(white: 0.55)

    private static let lines: [Line] = [
        Line(id: 0, text: "> use my debounce snippet in SearchField.swift", color: .white),
        Line(id: 1, text: "⏺ snippets · find_snippets(\"debounce\")", color: violet),
        Line(id: 2, text: "⎿  Debounce — swift · utilities", color: muted, indent: 22),
        Line(id: 3, text: "⏺ snippets · use_snippet(\"Debounce\")", color: violet),
        Line(id: 4, text: "⎿  14 lines", color: muted, indent: 22),
        Line(id: 5, text: "⏺ Updated SearchField.swift", color: green),
        Line(id: 6, text: "⎿  +14 lines, search now waits 300 ms", color: muted, indent: 22),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8 * scale) {
                Circle().fill(Color(red: 1, green: 0.37, blue: 0.34))
                Circle().fill(Color(red: 1, green: 0.74, blue: 0.18))
                Circle().fill(Color(red: 0.16, green: 0.79, blue: 0.25))
            }
            .frame(height: 13 * scale)
            .padding(.leading, 18 * scale)
            .frame(height: 40 * scale)

            VStack(alignment: .leading, spacing: 13 * scale) {
                ForEach(Self.lines) { line in
                    Text(line.text)
                        .foregroundStyle(line.color)
                        .padding(.leading, line.indent * scale)
                }
            }
            .font(.system(size: 21 * scale, design: .monospaced))
            .lineLimit(1)
            .padding(.horizontal, 26 * scale)
            .padding(.top, 14 * scale)

            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Color(red: 0.09, green: 0.09, blue: 0.11), in: .rect(cornerRadius: 16 * scale, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 16 * scale, style: .continuous)
                .strokeBorder(.white.opacity(0.14), lineWidth: max(0.5, scale))
        }
    }
}

// MARK: - Controls

/// The settings a page lets you change during the tour. They are the real
/// settings, applied as they change — the tour is in the window it styles.
private struct OnboardingControls: View {
    let kind: OnboardingPage.Controls

    var body: some View {
        switch kind {
        case .agents:
            #if !APP_STORE
            AgentControls()
            #else
            EmptyView()
            #endif
        case .appearance:
            VStack(spacing: DSToken.Spacing.sm) {
                ColorSchemePicker(tileSize: CGSize(width: 78, height: 50), spacing: 16)
                AccentColorPicker(spacing: 4)
            }
        case .galleryBackground:
            GalleryBackgroundPicker(tileSize: CGSize(width: 104, height: 68), spacing: 18)
        }
    }
}

#if !APP_STORE
/// Agent access, its status, and the setup to paste into an agent.
private struct AgentControls: View {
    @Environment(AppearanceSettings.self) private var appearanceSettings
    @Environment(\.colorScheme) private var colorScheme

    private var theme: Theme { Theme.current(colorScheme) }
    private var accent: Color { appearanceSettings.themeColor }

    var body: some View {
        @Bindable var access = AgentAccess.shared

        VStack(spacing: DSToken.Spacing.sm) {
            HStack(spacing: 12) {
                Image(systemName: "point.3.connected.trianglepath.dotted")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(theme.safeAccentText(accent))
                    .frame(width: 30, height: 30)
                    .liquidGlassSurface(
                        in: RoundedRectangle(cornerRadius: 8, style: .continuous),
                        tint: accent.opacity(0.12),
                        shadowRadius: 3,
                        shadowY: 1
                    )

                VStack(alignment: .leading, spacing: 2) {
                    Text("Allow Agent Access")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(theme.text)
                    Text(status(access))
                        .font(.system(size: 11))
                        .foregroundStyle(theme.textMuted)
                        .contentTransition(.opacity)
                }

                Spacer(minLength: 12)

                Toggle("Allow Agent Access", isOn: $access.isEnabled)
                    .toggleStyle(.switch)
                    .labelsHidden()
                    .controlSize(.small)
                    .tint(accent)
            }
            .padding(.horizontal, DSToken.Spacing.md)
            .padding(.vertical, DSToken.Spacing.sm)
            .frame(width: 400)
            .liquidGlassSurface(
                in: RoundedRectangle(cornerRadius: 12, style: .continuous),
                shadowRadius: 10,
                shadowY: 4
            )

            AgentSetupPicker()
                .controlSize(.regular)
                .disabled(!access.isEnabled)
        }
    }

    /// On with nothing serving behind it must say so, not look healthy.
    private func status(_ access: AgentAccess) -> String {
        if !access.isEnabled { return "Off — nothing listens until you turn it on" }
        if !access.isServing { return access.startProblem ?? "Starting…" }
        return access.allowsEdits
            ? "On — agents can find, use and save snippets"
            : "On — agents can find and use snippets; edits are in Settings"
    }
}
#endif

// MARK: - Presentation

/// The tour is a card laid over the window, not a sheet: a sheet's corners
/// are the system's (about 10pt) and cannot be made concentric with the
/// card's corner buttons. It stays modal the way the sheet was — the shade
/// takes every click, and the card's own buttons carry Return and Escape.
///
/// Shows the welcome tour on a first launch, and What's New on the first
/// launch of a release with news for someone who has taken the tour before.
private struct TourPresenter: ViewModifier {
    @Environment(Onboarding.self) private var onboarding
    @Environment(WhatsNew.self) private var whatsNew
    @Environment(LicenseAgreement.self) private var agreement
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// The welcome tour wins if both are asked for at once; What's New then
    /// follows it only if it was asked for from the Help menu, since
    /// finishing the tour marks the release's news seen.
    private var presented: OnboardingTourKind? {
        if onboarding.isPresented { return .welcome }
        if whatsNew.isPresented { return .whatsNew }
        return nil
    }

    func body(content: Content) -> some View {
        content
            // Until the license is agreed to, its gate starts the tour once
            // its own sheet has gone.
            .task {
                if agreement.isAccepted {
                    onboarding.presentIfNeeded()
                    whatsNew.presentIfNeeded(hasCompletedOnboarding: onboarding.hasCompleted)
                }
            }
            // The window behind the tour blurs like it does behind every
            // floating card — but ContentView applies that blur per column.
            // Blurring this root view (a NavigationSplitView) drops the top
            // safe-area inset the toolbar gives the columns, and the whole
            // window's content jumps up under the title bar.
            .environment(\.isTourPresented, presented != nil)
            .overlay {
                if let tour = presented {
                    ZStack {
                        // Swallows clicks: the tour is finished from its own buttons.
                        DSSheetBackdrop()
                        OnboardingView(tour: tour, onFinish: { finish(tour) })
                            .id(tour)
                            .shadow(color: .black.opacity(colorScheme == .dark ? 0.52 : 0.24), radius: 30, x: 0, y: 18)
                            .transition(cardTransition)
                    }
                }
            }
            .animation(DSToken.Motion.overlay, value: presented)
    }

    private var cardTransition: AnyTransition {
        reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.94))
    }

    private func finish(_ tour: OnboardingTourKind) {
        withAnimation(DSToken.Motion.overlay) {
            switch tour {
            case .welcome:
                onboarding.complete()
                // The tour showed the app as it is now; its news would only
                // repeat it.
                whatsNew.markSeen()
            case .whatsNew:
                whatsNew.complete()
            }
        }
    }
}

extension EnvironmentValues {
    /// The welcome tour or What's New is over the window, so the window
    /// behind it should blur as it does behind a sheet card.
    @Entry var isTourPresented: Bool = false
}

extension View {
    /// Presents the welcome tour on first launch and What's New after an
    /// update, and either whenever the Help menu asks for it. Attach once, at
    /// the app's root.
    func onboardingTour() -> some View {
        modifier(TourPresenter())
    }
}

#Preview {
    OnboardingView()
}

#Preview("MacBook Air") {
    OnboardingView(device: .macBookAir13, deviceFinish: .skyBlue)
}

#Preview("iMac") {
    OnboardingView(device: .iMac, deviceFinish: .orange)
}

#Preview("Studio Display") {
    OnboardingView(device: .studioDisplay)
}

#Preview("What's New") {
    OnboardingView(tour: .whatsNew)
}
