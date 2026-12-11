import SwiftUI
import WebKit

/// Keeps WebKit's default white backing layer out of sight until the preview
/// document has painted. The SwiftUI preview backdrop is behind `WKWebView`,
/// so it cannot cover the one native frame WebKit may draw while its renderer
/// starts; this cover deliberately sits above that native surface instead.
struct WebPreviewSurface: View {
    let sources: [LinkedSource]
    let flavor: WebPreviewFlavor
    let theme: Theme
    var propOverrides: [String: PreviewParamValue] = [:]
    var policy: WebPreviewHTMLBuilder.Policy = .denied

    @State private var isLoading = true

    var body: some View {
        ZStack {
            WebPreviewView(
                sources: sources, flavor: flavor, theme: theme,
                propOverrides: propOverrides, policy: policy,
                isLoading: $isLoading
            )

            if isLoading {
                // This must be an instant, opaque cover. Animating it would
                // once again blend WebKit's unpainted white frame into view.
                theme.canvasDeep
                    .transition(.identity)
                    .allowsHitTesting(false)
            }
        }
        .animation(nil, value: isLoading)
    }
}

/// Hosts the WKWebView engine for web-family snippet previews. `sources`
/// are the snippet's resolved dependencies plus the entry itself, last.
struct WebPreviewView: NSViewRepresentable {
    let sources: [LinkedSource]
    let flavor: WebPreviewFlavor
    let theme: Theme
    /// Live prop overrides from the preview's parameter controls (react
    /// flavor only). Applied by re-rendering in place — never a reload.
    var propOverrides: [String: PreviewParamValue] = [:]
    /// What this snippet has been granted. Denied unless the user said
    /// otherwise; a change forces a full reload because the policy is
    /// expressed as a CSP in the document head, which cannot be edited in
    /// place once parsed.
    var policy: WebPreviewHTMLBuilder.Policy = .denied
    /// True while a full document reload is waiting for WebKit's first
    /// completed navigation. The owning SwiftUI surface covers the native
    /// view during this interval, preventing its default white backing layer
    /// from appearing before the document's background is drawn.
    @Binding var isLoading: Bool

    func makeCoordinator() -> Coordinator { Coordinator(isLoading: $isLoading) }

    func makeNSView(context: Context) -> WebPreviewHost {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.navigationDelegate = context.coordinator
        // Matches the background the generated document paints. Leaving this
        // clear let the bright Liquid Glass panel behind the web view show
        // through until the first paint landed, flashing on every load.
        webView.underPageBackgroundColor = NSColor(theme.canvasDeep)
        return WebPreviewHost(webView: webView)
    }

    func updateNSView(_ host: WebPreviewHost, context: Context) {
        let webView = host.webView
        host.defersResize = context.environment.defersPreviewEngineResize
        context.coordinator.isLoading = $isLoading
        webView.underPageBackgroundColor = NSColor(theme.canvasDeep)
        // Backstop under the documents' CSP: a WebKit-level rule that drops
        // remote loads whatever the markup asks for. Driven from here rather
        // than `makeNSView` because the list depends on the policy, which can
        // change while the same web view stays mounted. Compilation is async,
        // so it attaches a runloop turn later — the CSP holds the line in the
        // meantime, and the policy change itself forces a full reload below.
        if context.coordinator.installedPolicy != policy {
            context.coordinator.installedPolicy = policy
            PreviewContentRules.install(on: webView, policy: policy)
        }
        let appearance = WebPreviewHTMLBuilder.Appearance(
            isDark: theme.scheme == .dark,
            backgroundHex: theme.canvasDeep.hexString(fallback: "#0E1014"),
            textHex: theme.text.hexString(fallback: "#E6E8EC")
        )
        let overridesChanged = context.coordinator.lastOverrides != propOverrides
        context.coordinator.lastOverrides = propOverrides
        let applyOverrides = {
            webView.evaluateJavaScript(
                WebPreviewHTMLBuilder.propsUpdateScript(overrides: propOverrides)
            )
        }
        switch context.coordinator.classify(
            sources: sources, flavor: flavor, isDark: theme.scheme == .dark, policy: policy
        ) {
        case .none:
            if overridesChanged { applyOverrides() }
            return
        case .themeOnly:
            webView.evaluateJavaScript(WebPreviewHTMLBuilder.themeUpdateScript(appearance: appearance))
            if overridesChanged { applyOverrides() }
        case .sourceOnly:
            if let script = WebPreviewHTMLBuilder.sourceUpdateScript(
                linked: sources, entryFlavor: flavor, policy: policy
            ) {
                let sources = sources, flavor = flavor, policy = policy
                webView.evaluateJavaScript(script) { _, error in
                    guard error != nil else { return }
                    // The incremental path failed (e.g. shell in an unexpected
                    // state) — fall back to a full reload of the same content.
                    context.coordinator.beginLoading()
                    Self.loadFullDocument(
                        webView, sources: sources, flavor: flavor,
                        appearance: appearance, policy: policy
                    )
                }
            } else {
                Self.loadFullDocument(
                    webView, sources: sources, flavor: flavor,
                    appearance: appearance, policy: policy
                )
            }
        case .full:
            context.coordinator.pendingOverrides = propOverrides
            context.coordinator.beginLoading()
            Self.loadFullDocument(
                webView, sources: sources, flavor: flavor,
                appearance: appearance, policy: policy
            )
        }
    }

    private static func loadFullDocument(
        _ webView: WKWebView,
        sources: [LinkedSource],
        flavor: WebPreviewFlavor,
        appearance: WebPreviewHTMLBuilder.Appearance,
        policy: WebPreviewHTMLBuilder.Policy
    ) {
        let document = WebPreviewHTMLBuilder.document(
            linked: sources,
            entryFlavor: flavor,
            appearance: appearance,
            runtime: WebPreviewRuntime.shared,
            policy: policy
        )
        webView.loadHTMLString(document, baseURL: nil)
    }

    enum Change {
        case none, themeOnly, sourceOnly, full
    }

    final class Coordinator: NSObject, WKNavigationDelegate {
        var isLoading: Binding<Bool>
        private var lastSources: [LinkedSource]?
        private var lastFlavor: WebPreviewFlavor?
        private var lastIsDark: Bool?
        private var lastPolicy: WebPreviewHTMLBuilder.Policy?
        var lastOverrides: [String: PreviewParamValue]?
        /// Which policy's rule list is currently attached; nil until the first
        /// install. Distinct from `lastPolicy`, which tracks what was rendered.
        var installedPolicy: WebPreviewHTMLBuilder.Policy?
        /// Overrides to re-apply once a full document load finishes — a
        /// reload resets `window.__snippetPropOverrides`.
        var pendingOverrides: [String: PreviewParamValue] = [:]

        init(isLoading: Binding<Bool>) {
            self.isLoading = isLoading
        }

        func beginLoading() {
            isLoading.wrappedValue = true
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            isLoading.wrappedValue = false
            guard !pendingOverrides.isEmpty else { return }
            webView.evaluateJavaScript(
                WebPreviewHTMLBuilder.propsUpdateScript(overrides: pendingOverrides)
            )
        }

        /// Classifies what changed since the last render so the view can pick
        /// the cheapest update: retint in place (`themeOnly`), re-run the user
        /// program in the existing shell (`sourceOnly`), or rebuild the
        /// document (`full`). Non-script helpers (CSS/HTML) live in the shell,
        /// so a change to them forces `full` even when the flavor matches.
        ///
        /// A policy change is always `full`: the grant is carried by the CSP in
        /// the document head, and a document already parsed under the closed
        /// policy cannot be widened by any amount of scripting.
        func classify(
            sources: [LinkedSource],
            flavor: WebPreviewFlavor,
            isDark: Bool,
            policy: WebPreviewHTMLBuilder.Policy
        ) -> Change {
            defer {
                (lastSources, lastFlavor, lastIsDark) = (sources, flavor, isDark)
                lastPolicy = policy
            }
            guard let lastSources, let lastFlavor, let lastIsDark, let lastPolicy else { return .full }
            guard policy == lastPolicy else { return .full }

            if sources == lastSources, flavor == lastFlavor {
                return isDark == lastIsDark ? .none : .themeOnly
            }
            guard flavor == lastFlavor, isDark == lastIsDark else { return .full }

            let shellHelpers: ([LinkedSource]) -> [LinkedSource] = { linked in
                linked.dropLast().filter { [.css, .html].contains($0.language) }
            }
            guard shellHelpers(sources) == shellHelpers(lastSources) else { return .full }
            return .sourceOnly
        }

        /// Snippet JS must not navigate the preview anywhere. Only the initial
        /// `loadHTMLString` (which arrives with a nil or `about:` URL) is
        /// allowed; everything else — especially http(s) — is cancelled. This
        /// also constrains full-document passthrough snippets, which bypass the
        /// skeleton CSP; subresource fetches inside such documents remain a
        /// known residual gap.
        func webView(
            _ webView: WKWebView,
            decidePolicyFor navigationAction: WKNavigationAction
        ) async -> WKNavigationActionPolicy {
            guard let url = navigationAction.request.url else { return .allow }
            return url.scheme == "about" ? .allow : .cancel
        }
    }
}

/// The web preview's view: the `WKWebView`, plus what keeps an animated
/// resize from showing WebKit's catch-up.
///
/// WebKit lays a resized page out and repaints it in its own process, and a
/// page with a WebGL canvas takes 50–200 ms to do so. Resized on every frame
/// of the card's expand, the view kept showing its last frame at the old
/// size, pinned top-left with blank page around it, then jumped. So while
/// `defersResize` is set the page keeps the size it had and is scaled, as a
/// layer transform, to fill the moving frame: it goes on animating live,
/// with no layout. When the motion ends the page is resized once, under a
/// snapshot of how it looked, which fades out once the page has drawn a frame
/// at its new size.
final class WebPreviewHost: NSView {
    let webView: WKWebView

    /// The size the page is held at while a resize is deferred.
    private var heldSize: CGSize?
    /// The page as it looked when the motion ended, covering the resize. A
    /// subview rather than a bare sublayer, so AppKit keeps it above the web
    /// view's own layer.
    private var snapshotCover: NSView?
    /// Bumped by every hold and release, so a snapshot or a page that answers
    /// late does not act on a later one.
    private var generation = 0

    /// Longest the snapshot waits for the page; a page that never draws (rAF
    /// stalls in a hidden window) must not keep a stale frame up.
    private static let pageTimeout: TimeInterval = 0.6
    private static let snapshotFade: CFTimeInterval = 0.12
    /// Longest a resize is held, well past any expand or collapse.
    private static let longestHold: TimeInterval = 1.5

    override var isFlipped: Bool { true }

    init(webView: WKWebView) {
        self.webView = webView
        super.init(frame: .zero)
        wantsLayer = true
        layer?.masksToBounds = true
        addSubview(webView)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    var defersResize = false {
        didSet {
            guard defersResize != oldValue else { return }
            if defersResize { hold() } else { release() }
        }
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if let heldSize {
            webView.frame = CGRect(origin: .zero, size: heldSize)
            layer?.sublayerTransform = Self.fill(heldSize, in: bounds.size)
        } else {
            layer?.sublayerTransform = CATransform3DIdentity
            webView.frame = bounds
        }
        snapshotCover?.frame = bounds
        CATransaction.commit()
    }

    /// Scales `content`, pinned top-left, to cover `container` and centres it:
    /// aspect fill, the way the page would look stretched to the new frame
    /// without distorting it.
    static func fill(_ content: CGSize, in container: CGSize) -> CATransform3D {
        guard content.width > 0, content.height > 0 else { return CATransform3DIdentity }
        let scale = max(container.width / content.width, container.height / content.height)
        return CATransform3DConcat(
            CATransform3DMakeScale(scale, scale, 1),
            CATransform3DMakeTranslation(
                (container.width - content.width * scale) / 2,
                (container.height - content.height * scale) / 2,
                0
            )
        )
    }

    private func hold() {
        generation += 1
        removeSnapshot()
        let size = webView.frame.size
        // Not laid out yet: there is no page to hold, it takes its first size
        // when it gets one.
        guard size.width >= 1, size.height >= 1 else { return }
        heldSize = size
        needsLayout = true
        // Backstop for a release that never comes: a frozen preview is far
        // worse than one that resizes a little early.
        let current = generation
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.longestHold) { [weak self] in
            guard let self, self.generation == current else { return }
            self.release()
        }
    }

    private func release() {
        generation += 1
        guard let held = heldSize else { return }
        let target = bounds.size
        guard abs(held.width - target.width) >= 1 || abs(held.height - target.height) >= 1 else {
            heldSize = nil
            needsLayout = true
            return
        }
        // The page stays held, live and scaled, until its snapshot is in.
        let current = generation
        webView.takeSnapshot(with: nil) { [weak self] image, _ in
            guard let self, self.generation == current else { return }
            self.resize(covering: image, generation: current)
        }
    }

    private func resize(covering image: NSImage?, generation current: Int) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if let image {
            let cover = SnapshotCover(frame: bounds)
            cover.layer?.contents = image
            cover.layer?.contentsScale = window?.backingScaleFactor ?? 2
            addSubview(cover, positioned: .above, relativeTo: webView)
            snapshotCover = cover
        }
        heldSize = nil
        needsLayout = true
        layoutSubtreeIfNeeded()
        CATransaction.commit()
        guard image != nil else { return }

        let reveal = { [weak self] in
            guard let self, self.generation == current else { return }
            self.removeSnapshot(fading: true)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.pageTimeout, execute: reveal)
        webView.callAsyncJavaScript(
            Self.awaitFrameScript,
            arguments: ["width": Double(bounds.width), "height": Double(bounds.height)],
            in: nil,
            in: .defaultClient
        ) { _ in reveal() }
    }

    /// Resolves once the page has the new viewport and has drawn a frame at
    /// it: the second animation frame after the size arrives. Gives up after
    /// a while, so a page that never sees the size cannot stall the reveal.
    private static let awaitFrameScript = """
    await new Promise(resolve => {
        const start = performance.now();
        const step = () => {
            const fits = Math.abs(innerWidth - width) <= 1 && Math.abs(innerHeight - height) <= 1;
            if (fits || performance.now() - start > 400) {
                requestAnimationFrame(() => requestAnimationFrame(resolve));
            } else {
                requestAnimationFrame(step);
            }
        };
        requestAnimationFrame(step);
    });
    """

    private func removeSnapshot(fading: Bool = false) {
        guard let cover = snapshotCover else { return }
        snapshotCover = nil
        guard fading else {
            cover.removeFromSuperview()
            return
        }
        // Fading this plain image view is safe; fading the web view itself is
        // what composites WebKit's white frame.
        NSAnimationContext.runAnimationGroup { context in
            context.duration = Self.snapshotFade
            cover.animator().alphaValue = 0
        } completionHandler: {
            cover.removeFromSuperview()
        }
    }

    /// The snapshot, aspect-filled the way the held page was scaled, and
    /// transparent to the mouse.
    private final class SnapshotCover: NSView {
        override init(frame: NSRect) {
            super.init(frame: frame)
            wantsLayer = true
            layer?.contentsGravity = .resizeAspectFill
            layer?.masksToBounds = true
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
}

/// WebKit-level block on remote loads in the preview, under the documents' own
/// CSP.
///
/// The CSP is the primary control and every document path now emits one. This
/// exists because that guarantee lives in string-building code that is edited
/// often: a content rule list is enforced by the networking layer regardless of
/// what the markup says, so a document path that someday forgets the meta tag
/// still cannot reach the network.
///
/// Only http/https/ws/wss are blocked — `about:`, `data:` and `blob:` are left
/// alone so the CSP's `img-src data: blob:` keeps working.
@MainActor
enum PreviewContentRules {
    private static let blockRemote = """
    [{"trigger": {"url-filter": "^https?://", "url-filter-is-case-sensitive": false},
      "action": {"type": "block"}},
     {"trigger": {"url-filter": "^wss?://", "url-filter-is-case-sensitive": false},
      "action": {"type": "block"}}]
    """

    /// Same, minus esm.sh — installed only for a snippet the user granted npm
    /// imports to, so the block list never contradicts the widened CSP.
    private static let blockRemoteExceptCDN = """
    [{"trigger": {"url-filter": "^https?://", "url-filter-is-case-sensitive": false},
      "action": {"type": "block"}},
     {"trigger": {"url-filter": "^wss?://", "url-filter-is-case-sensitive": false},
      "action": {"type": "block"}},
     {"trigger": {"url-filter": "^https://esm\\\\.sh/", "url-filter-is-case-sensitive": false},
      "action": {"type": "ignore-previous-rules"}}]
    """

    private static func identifier(for policy: WebPreviewHTMLBuilder.Policy) -> String {
        policy.allowsCDNModules ? "snippet-preview-allow-esm" : "snippet-preview-block-remote"
    }

    private static func source(for policy: WebPreviewHTMLBuilder.Policy) -> String {
        policy.allowsCDNModules ? blockRemoteExceptCDN : blockRemote
    }

    /// Compiles (WebKit caches by identifier, so this is cheap after the first
    /// call) and attaches the list for `policy`. Best-effort by design: a
    /// compile failure leaves the CSP as the only control, which is the same
    /// position every document was in before this type existed — so it must
    /// never block or fail a preview.
    static func install(on webView: WKWebView, policy: WebPreviewHTMLBuilder.Policy) {
        let store = WKContentRuleListStore.default()
        let identifier = identifier(for: policy)
        let source = source(for: policy)
        store?.compileContentRuleList(
            forIdentifier: identifier, encodedContentRuleList: source
        ) { [weak webView] list, _ in
            // WebKit delivers this callback from a nonisolated context. The
            // web view and its user-content controller are main-actor owned.
            Task { @MainActor [weak webView] in
                guard let list, let webView else { return }
                // The previous policy's list must go, or a revoked grant would
                // leave its esm.sh exception attached.
                webView.configuration.userContentController.removeAllContentRuleLists()
                webView.configuration.userContentController.add(list)
            }
        }
    }
}

/// Loads the vendored preview runtimes (react/react-dom/babel, Tailwind,
/// Bootstrap) from the app bundle once.
enum WebPreviewRuntime {
    static let shared: WebPreviewHTMLBuilder.PreviewRuntime = {
        func asset(_ name: String, _ ext: String, missing: String) -> String {
            guard let url = Bundle.snippetsResources.url(forResource: name, withExtension: ext),
                  let source = try? String(contentsOf: url, encoding: .utf8) else {
                return missing
            }
            return source
        }
        func script(_ name: String) -> String {
            asset(name, "js", missing: "document.body.textContent = 'Missing bundled runtime: \(name).js';")
        }
        return .init(
            react: script("react.production.min"),
            reactDOM: script("react-dom.production.min"),
            babel: script("babel.min"),
            tailwind: script("tailwind.browser.min"),
            bootstrapCSS: asset("bootstrap.min", "css", missing: ""),
            bootstrapJS: script("bootstrap.bundle.min")
        )
    }()
}
