#if os(macOS)
import AppKit
import KipKit
import os
import WebKit

/// Kip on the Mac opens pages the agent made, out of sight, before the agent shows them: did
/// it load, what errors did it show, and a picture of it for the card. The agent asks; this
/// answers, one page at a time, while Kip is open.
@MainActor
final class PageChecker: NSObject, WKNavigationDelegate {
    static let log = Logger(subsystem: "com.toddw.Kip", category: "PageChecker")

    private weak var store: ChatStore?
    private var loop: Task<Void, Never>?
    private var finished: CheckedContinuation<Bool, Never>?

    /// Starts taking checks. Safe to call again.
    func start(with store: ChatStore) {
        self.store = store
        guard loop == nil, ProcessInfo.processInfo.environment["KIP_DEMO"] != "1" else { return }
        loop = Task { [weak self] in await self?.run() }
    }

    func stop() {
        loop?.cancel()
        loop = nil
    }

    private func run() async {
        while !Task.isCancelled {
            guard let store, store.isConnected else {
                try? await Task.sleep(for: .seconds(5))
                continue
            }
            do {
                if let request = try await store.nextPageCheck() {
                    await check(request)
                }
            } catch AgentError.notAllowed, AgentError.needsUpdate {
                // Only the Mac that runs the agent checks pages, and only a new enough one.
                try? await Task.sleep(for: .seconds(10 * 60))
            } catch {
                try? await Task.sleep(for: .seconds(5))
            }
        }
    }

    // MARK: One page

    /// Errors the page reports, collected from before its first script runs.
    private static let watchErrors = """
    (() => {
      const seen = [];
      const note = (m) => { if (seen.length < 20) seen.push(String(m).slice(0, 300)); };
      window.addEventListener('error', (e) => {
        if (e.target && e.target !== window && (e.target.src || e.target.href)) {
          note("Couldn't load " + (e.target.src || e.target.href));
        } else {
          note(e.message || 'Error');
        }
      }, true);
      window.addEventListener('unhandledrejection', (e) => {
        note('Unhandled rejection: ' + ((e.reason && e.reason.message) || e.reason));
      });
      const original = console.error;
      console.error = function (...args) { note(args.map(String).join(' ')); return original.apply(console, args); };
      Object.defineProperty(window, '__kipErrors', { value: () => seen.slice() });
    })();
    """

    private func check(_ request: PageCheckRequest) async {
        guard let store else { return }
        let started = Date()
        let size = CGSize(width: max(320, min(request.width, 2560)), height: max(240, min(request.height, 1600)))
        let url = PreviewURL.url(for: request.path)
        let handler = ProjectFileSchemeHandler(store: store)
        handler.entryURL = url
        var pageProblem: String?
        handler.onProblem = { pageProblem = $0 }
        guard let config = await ProjectWebViewConfiguration.make(handler: handler) else {
            let result = PageCheckResult(loaded: false, errors: [ProjectWebViewConfiguration.unavailable])
            await report(request, result: result, picture: nil, to: store)
            return
        }
        config.userContentController.addUserScript(
            WKUserScript(source: Self.watchErrors, injectionTime: .atDocumentStart, forMainFrameOnly: true))

        // A window on the screen but all but invisible: WebKit pauses animation, requestAnimationFrame
        // and WebGL in a window that is off every screen or covered, which left pictures of
        // animated pages showing only their first frame. This one sits in the corner of the main
        // screen above other windows, at 1% opacity, clicks pass through it, and screen sharing and
        // screenshots leave it out.
        let screen = NSScreen.main?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
        let window = NSWindow(contentRect: CGRect(origin: CGPoint(x: screen.minX, y: screen.minY), size: size),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.ignoresMouseEvents = true
        window.alphaValue = 0.01
        window.isOpaque = false
        window.hasShadow = false
        window.level = .floating
        window.sharingType = .none
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .transient, .fullScreenAuxiliary]
        let web = WKWebView(frame: CGRect(origin: .zero, size: size), configuration: config)
        web.navigationDelegate = self
        window.contentView = web
        window.orderFrontRegardless()
        defer {
            web.stopLoading()
            web.navigationDelegate = nil
            window.orderOut(nil)
            window.close()
        }

        web.load(URLRequest(url: url))
        let loaded = await waitForLoad(timeout: .seconds(15))
        // Give scripts and animations a moment to draw, then wait for frames that were actually
        // painted, so the picture shows the page as it looks rather than before it drew.
        if loaded {
            try? await Task.sleep(for: .milliseconds(1500))
            await Self.waitForFrames(in: web)
        }

        var errors: [String] = []
        if let found = try? await web.evaluateJavaScript("window.__kipErrors ? window.__kipErrors() : []") as? [String] {
            errors = found
        }
        if let pageProblem { errors.insert(pageProblem, at: 0) }
        let title = (web.title?.isEmpty == false) ? web.title : nil

        var picture: Data?
        if loaded {
            let snap = WKSnapshotConfiguration()
            snap.snapshotWidth = NSNumber(value: min(Double(size.width), 960))
            if let image = try? await web.takeSnapshot(configuration: snap) {
                picture = Self.png(image)
            }
        }

        let result = PageCheckResult(loaded: loaded && pageProblem == nil, title: title, errors: errors,
                                     ms: Int(Date().timeIntervalSince(started) * 1000))
        await report(request, result: result, picture: picture, to: store)
    }

    private func report(_ request: PageCheckRequest, result: PageCheckResult, picture: Data?, to store: ChatStore) async {
        do {
            try await store.reportPageCheck(request.id, result: result, picture: picture)
            Self.log.notice("Checked a page: loaded \(result.loaded), \(result.errors.count) errors")
        } catch {
            Self.log.error("Couldn't report a page check: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// Two animation frames in a row, which means the page has painted since it was last asked.
    /// Gives up after two seconds, for a page that never paints (or a WebKit that won't run it).
    private static func waitForFrames(in web: WKWebView) async {
        let script = """
        await new Promise((done) => {
          const stop = setTimeout(done, 2000);
          requestAnimationFrame(() => requestAnimationFrame(() => { clearTimeout(stop); done(); }));
        });
        return true;
        """
        _ = try? await web.callAsyncJavaScript(script, arguments: [:], in: nil, contentWorld: .page)
    }

    private func waitForLoad(timeout: Duration) async -> Bool {
        let timer = Task { [weak self] in
            try? await Task.sleep(for: timeout)
            self?.resume(false)
        }
        defer { timer.cancel() }
        return await withCheckedContinuation { finished = $0 }
    }

    private func resume(_ loaded: Bool) {
        finished?.resume(returning: loaded)
        finished = nil
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        resume(true)
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        resume(false)
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        resume(false)
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        // The page stays put: no following links or redirects out of the project.
        let decision = PreviewNavigation.decide(
            url: action.request.url,
            isLinkActivated: false,
            isMainFrame: action.targetFrame?.isMainFrame ?? false,
            isNewWindow: action.targetFrame == nil
        )
        return decision == .allow ? .allow : .cancel
    }

    private static func png(_ image: NSImage) -> Data? {
        guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        let rep = NSBitmapImageRep(cgImage: cg)
        return rep.representation(using: .png, properties: [:])
    }
}
#endif
