import KipKit
import SwiftUI
import WebKit
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// How Kip's viewer gets files from the project folder on your Mac (or a single HTML
/// attachment): pages ask for `kip-preview://files/…`, `kip-preview://chat-…/…` for a
/// conversation's own folder, or `kip-preview://attachment/…`, and
/// this fetches bytes over Kip's own connection with this device's token. The token never
/// appears in an address, so the page can't see or keep it.
@MainActor
final class ProjectFileSchemeHandler: NSObject, WKURLSchemeHandler {
    private static let contentSecurityPolicy =
        "default-src 'self' kip-preview: https: data: blob:; " +
        "script-src 'self' kip-preview: https: 'unsafe-inline' 'unsafe-eval' 'wasm-unsafe-eval' blob:; " +
        "style-src 'self' kip-preview: https: 'unsafe-inline' data: blob:; " +
        "img-src 'self' kip-preview: https: data: blob:; " +
        "font-src 'self' kip-preview: https: data: blob:; " +
        "connect-src 'self' kip-preview: https: data: blob:; " +
        "media-src 'self' kip-preview: https: data: blob:; " +
        "base-uri 'self' kip-preview:; " +
        "form-action 'self' kip-preview: https:; " +
        "object-src 'none'; " +
        "frame-ancestors 'none'"

    private let store: ChatStore
    /// The top-level document URL currently opened by this viewer.
    var entryURL: URL?
    /// For attachments that also have a project path: fall back to stored attachment bytes
    /// for the main document only if the project file was moved or deleted.
    var attachmentFallback: (conversationID: String, attachmentID: String, projectPath: String)?
    /// Called when the page itself (not a picture or script in it) couldn't open, with why.
    var onProblem: ((String) -> Void)?
    private var running: [ObjectIdentifier: Task<Void, Never>] = [:]
    /// What the page is made of, to tell whether Kip has changed it since.
    private var served = ServedFiles()

    /// Whether any file the page uses is different on your Mac now. False when it can't be asked.
    func hasChanged() async -> Bool {
        guard let entryURL, case .project(_, let conv) = PreviewURL.route(of: entryURL) else { return false }
        let before = served
        for path in before.paths {
            guard let file = try? await store.projectFile(path, in: conv, range: nil) else { return false }
            if before.isChanged(path, file.problem == nil ? file.data : nil) { return true }
        }
        return false
    }

    /// The page loads anew.
    func forgetServed() { served.forget() }

    init(store: ChatStore) {
        self.store = store
    }

    func webView(_ webView: WKWebView, start task: any WKURLSchemeTask) {
        let key = ObjectIdentifier(task)
        guard let url = task.request.url else {
            task.didFailWithError(URLError(.badURL))
            return
        }
        let method = (task.request.httpMethod ?? "GET").uppercased()
        if method == "OPTIONS" {
            respond(task, url: url, status: 204, headers: [:], body: Data(), includeBody: false)
            return
        }
        guard method == "GET" || method == "HEAD" else {
            respond(task, url: url, status: 405, headers: ["Content-Type": "text/plain; charset=utf-8"], body: Data(), includeBody: false)
            return
        }
        let includeBody = (method != "HEAD")

        guard let route = PreviewURL.route(of: url) else {
            if url.scheme?.lowercased() == PreviewURL.scheme && url.host()?.lowercased() == "attachment" {
                respond(task, url: url, status: 404, headers: ["Content-Type": "text/plain; charset=utf-8"], body: Data(), includeBody: false)
            } else {
                task.didFailWithError(URLError(.badURL))
            }
            return
        }

        switch route {
        case .project(let path, let conv):
            if let entryURL, let entry = PreviewURL.route(of: entryURL), !entry.sharesFolder(with: route) {
                respond(task, url: url, status: 404, headers: ["Content-Type": "text/plain; charset=utf-8"], body: Data(), includeBody: false)
                return
            }
            let range = task.request.value(forHTTPHeaderField: "Range")
            let isPage = (entryURL != nil && url == entryURL) || task.request.mainDocumentURL == url
            let fallback = attachmentFallback
            running[key] = Task { @MainActor [weak self] in
                guard let self else { return }
                let result: Result<ProjectFile, Error>
                do {
                    result = .success(try await store.projectFile(path, in: conv, range: range))
                } catch {
                    result = .failure(error)
                }
                guard running[key] != nil else { return }
                if case .success(let file) = result, file.problem == nil || file.status == 416 {
                    // WebKit raises if a stopped task hears anything more.
                    guard running.removeValue(forKey: key) != nil else { return }
                    if range == nil, file.problem == nil { served.add(path, file.data) }
                    respond(task, url: url, status: file.status, headers: file.headers, body: file.data, includeBody: includeBody)
                    return
                }
                let fallbackData: Data?
                if isPage, let fallback, path == fallback.projectPath {
                    fallbackData = try? await store.attachmentData(fallback.attachmentID, in: fallback.conversationID)
                } else {
                    fallbackData = nil
                }
                // WebKit raises if a stopped task hears anything more.
                guard running.removeValue(forKey: key) != nil else { return }
                if let fallbackData {
                    respond(task, url: url, status: 200, headers: ["Content-Type": Self.htmlContentType(for: path)], body: fallbackData, includeBody: includeBody)
                    return
                }
                switch result {
                case .success(let file):
                    if isPage { onProblem?(file.problem ?? String(localized: "Your Mac couldn't open this file.")) }
                    respond(task, url: url, status: file.status, headers: ["Content-Type": "text/plain; charset=utf-8"], body: Data(), includeBody: false)
                case .failure(let error):
                    if isPage { onProblem?((error as? LocalizedError)?.errorDescription ?? error.localizedDescription) }
                    task.didFailWithError(error)
                }
            }

        case .attachment(let conv, let attID, let filename):
            guard let entryURL, PreviewURL.route(of: entryURL) == route else {
                respond(task, url: url, status: 404, headers: ["Content-Type": "text/plain; charset=utf-8"], body: Data(), includeBody: false)
                return
            }
            running[key] = Task { @MainActor [weak self] in
                guard let self else { return }
                let result: Result<Data, Error>
                do {
                    result = .success(try await store.attachmentData(attID, in: conv))
                } catch {
                    result = .failure(error)
                }
                guard running.removeValue(forKey: key) != nil else { return }
                switch result {
                case .success(let data):
                    respond(task, url: url, status: 200, headers: ["Content-Type": Self.htmlContentType(for: filename)], body: data, includeBody: includeBody)
                case .failure(let error):
                    onProblem?((error as? LocalizedError)?.errorDescription ?? error.localizedDescription)
                    task.didFailWithError(error)
                }
            }
        }
    }

    func webView(_ webView: WKWebView, stop task: any WKURLSchemeTask) {
        running.removeValue(forKey: ObjectIdentifier(task))?.cancel()
    }

    private func respond(
        _ task: any WKURLSchemeTask,
        url: URL,
        status: Int,
        headers: [String: String],
        body: Data,
        includeBody: Bool
    ) {
        var fields = headers
        fields["Access-Control-Allow-Origin"] = "*"
        fields["Access-Control-Allow-Methods"] = "GET, HEAD, OPTIONS"
        fields["Access-Control-Allow-Headers"] = "*"
        fields["Access-Control-Max-Age"] = "600"
        fields["Cache-Control"] = "no-store"
        fields["X-Content-Type-Options"] = "nosniff"
        if let contentType = fields.first(where: { $0.key.caseInsensitiveCompare("Content-Type") == .orderedSame })?.value,
           HTMLContent.isHTMLMIME(contentType),
           fields["Content-Security-Policy"] == nil {
            fields["Content-Security-Policy"] = Self.contentSecurityPolicy
        }
        if fields["Content-Length"] == nil { fields["Content-Length"] = String(body.count) }
        guard let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: fields) else {
            task.didFailWithError(URLError(.badServerResponse))
            return
        }
        task.didReceive(response)
        if includeBody && !body.isEmpty {
            task.didReceive(body)
        }
        task.didFinish()
    }

    private static func htmlContentType(for path: String) -> String {
        path.lowercased().hasSuffix(".xhtml")
            ? "application/xhtml+xml; charset=utf-8"
            : "text/html; charset=utf-8"
    }
}

/// Opens a link the page leads to outside the project in your browser, never in Kip.
@MainActor
enum ExternalLink {
    static func open(_ url: URL) {
        guard let scheme = url.scheme?.lowercased(),
              scheme == "https" || scheme == "http" || scheme == "mailto" else { return }
        #if os(macOS)
        NSWorkspace.shared.open(url)
        #else
        UIApplication.shared.open(url)
        #endif
    }
}

/// Bridges `WKUIDelegate` JavaScript dialogs (`alert`, `confirm`, `prompt`) to SwiftUI alerts
/// without ever dropping a WebKit completion handler.
@Observable
@MainActor
final class WebDialogController {
    struct Request: Identifiable {
        enum Kind {
            case alert
            case confirm
            case prompt
        }

        let id = UUID()
        let kind: Kind
        let message: String
        let defaultText: String
        let finishAlert: (@MainActor () -> Void)?
        let finishConfirm: (@MainActor (Bool) -> Void)?
        let finishPrompt: (@MainActor (String?) -> Void)?
    }

    var active: Request?
    var promptText = ""
    var isPresented = false
    private var queue: [Request] = []
    private var advanceTask: Task<Void, Never>?

    func enqueueAlert(_ message: String, completion: @escaping @MainActor () -> Void) {
        enqueue(Request(kind: .alert, message: Self.truncate(message), defaultText: "",
                        finishAlert: completion, finishConfirm: nil, finishPrompt: nil))
    }

    func enqueueConfirm(_ message: String, completion: @escaping @MainActor (Bool) -> Void) {
        enqueue(Request(kind: .confirm, message: Self.truncate(message), defaultText: "",
                        finishAlert: nil, finishConfirm: completion, finishPrompt: nil))
    }

    func enqueuePrompt(_ message: String, defaultText: String?, completion: @escaping @MainActor (String?) -> Void) {
        enqueue(Request(kind: .prompt, message: Self.truncate(message), defaultText: defaultText ?? "",
                        finishAlert: nil, finishConfirm: nil, finishPrompt: completion))
    }

    func finishAlert() {
        guard let current = takeActive() else { return }
        current.finishAlert?()
        scheduleAdvance()
    }

    func finishConfirm(_ confirmed: Bool) {
        guard let current = takeActive() else { return }
        current.finishConfirm?(confirmed)
        scheduleAdvance()
    }

    func finishPrompt(_ result: String?) {
        guard let current = takeActive() else { return }
        current.finishPrompt?(result)
        scheduleAdvance()
    }

    func cancelActive(matching id: UUID) {
        guard active?.id == id, let current = takeActive() else { return }
        cancel(current)
        scheduleAdvance()
    }

    func cancelAll() {
        advanceTask?.cancel()
        advanceTask = nil
        if let current = takeActive() {
            cancel(current)
        }
        let pending = queue
        queue.removeAll()
        for item in pending { cancel(item) }
    }

    private func enqueue(_ request: Request) {
        if active == nil && queue.isEmpty && advanceTask == nil {
            present(request)
        } else if queue.count < 5 {
            queue.append(request)
        } else {
            cancel(request)
        }
    }

    private func present(_ request: Request) {
        active = request
        promptText = request.defaultText
        isPresented = true
    }

    private func takeActive() -> Request? {
        guard let current = active else { return nil }
        active = nil
        isPresented = false
        return current
    }

    private func scheduleAdvance() {
        advanceTask?.cancel()
        advanceTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled else { return }
            self?.advance()
        }
    }

    private func advance() {
        advanceTask = nil
        guard active == nil, !queue.isEmpty else { return }
        present(queue.removeFirst())
    }

    private func cancel(_ request: Request) {
        request.finishAlert?()
        request.finishConfirm?(false)
        request.finishPrompt?(nil)
    }

    private static func truncate(_ text: String, limit: Int = 1000) -> String {
        text.count > limit ? String(text.prefix(limit)) + "…" : text
    }
}

/// The viewer's web view in SwiftUI.
struct ProjectWebView {
    let url: URL
    let store: ChatStore
    var attachmentFallback: (conversationID: String, attachmentID: String, projectPath: String)? = nil
    /// Change it to load the page again.
    var reload: Int
    /// Change it to look whether Kip changed the page. Then it loads again in place: it keeps its
    /// scroll position, and what's new is outlined for a moment.
    var check = 0
    /// Reduce Motion: the outline doesn't pulse.
    var still = false
    @Binding var isLoading: Bool
    /// Goes up each time the page has loaded, in place too.
    @Binding var loads: Int
    @Binding var problem: String?
    @Binding var pageTitle: String?
    var dialogs: WebDialogController? = nil
    var onDownload: (@MainActor (URL) -> Void)? = nil

    @MainActor
    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate, WKDownloadDelegate {
        var parent: ProjectWebView
        let handler: ProjectFileSchemeHandler
        var webView: WKWebView?
        private var preparing = false
        var reload: Int
        private var check: Int
        private var checking = false
        /// How the page looked before it loads again in place, until it has.
        private var seen: [String: Any]?
        var loaded: URL?
        private var downloads: [ObjectIdentifier: URL] = [:]

        init(_ parent: ProjectWebView) {
            self.parent = parent
            reload = parent.reload
            check = parent.check
            handler = ProjectFileSchemeHandler(store: parent.store)
            handler.entryURL = parent.url
            handler.attachmentFallback = parent.attachmentFallback
            super.init()
            handler.onProblem = { [weak self] why in self?.parent.problem = why }
        }

        func load(into container: WebContainer) {
            guard !preparing else { return }
            preparing = true
            Task {
                defer { preparing = false }
                guard let config = await ProjectWebViewConfiguration.make(handler: handler) else {
                    parent.isLoading = false
                    parent.problem = ProjectWebViewConfiguration.unavailable
                    return
                }
                let web = WKWebView(frame: container.bounds, configuration: config)
                web.navigationDelegate = self
                web.uiDelegate = self
                #if os(macOS)
                web.autoresizingMask = [.width, .height]
                web.allowsMagnification = true
                #else
                web.autoresizingMask = [.flexibleWidth, .flexibleHeight]
                web.scrollView.contentInsetAdjustmentBehavior = .automatic
                #endif
                web.allowsBackForwardNavigationGestures = true
                container.addSubview(web)
                webView = web
                start()
            }
        }

        func start() {
            parent.dialogs?.cancelAll()
            guard let webView else { return }
            handler.entryURL = parent.url
            handler.attachmentFallback = parent.attachmentFallback
            if loaded != parent.url { parent.pageTitle = nil }
            parent.problem = nil
            parent.isLoading = true
            loaded = parent.url
            seen = nil
            handler.forgetServed()
            webView.load(URLRequest(url: parent.url))
        }

        /// Loads the page again where it is, if Kip changed it.
        private func refresh() async {
            guard !checking, !parent.isLoading, parent.problem == nil, let webView else { return }
            checking = true
            let asked = check
            let changed = await handler.hasChanged()
            // A page that went somewhere else, or is loading by itself, is left alone.
            if changed, !parent.isLoading, webView.url == loaded {
                seen = try? await webView.callAsyncJavaScript(PageChanges.before, contentWorld: .defaultClient) as? [String: Any]
                parent.dialogs?.cancelAll()
                handler.forgetServed()
                webView.reload()
            }
            checking = false
            // Something changed again while it looked.
            if asked != check { await refresh() }
        }

        /// The page is back: its scroll position, and the outline.
        private func showChanges(in webView: WKWebView) {
            guard let seen else { return }
            self.seen = nil
            Task {
                // Pages that draw themselves with a script need a moment.
                try? await Task.sleep(for: .milliseconds(250))
                let arguments = PageChanges.arguments(seen: seen, still: parent.still, color: "#FF9500")
                let result = try? await webView.callAsyncJavaScript(PageChanges.after, arguments: arguments,
                                                                    contentWorld: .defaultClient)
                AccessibilityNotification.Announcement(PageChanges.spoken(result as? [String: Any])).post()
            }
        }

        func update(_ next: ProjectWebView, in container: WebContainer) {
            parent = next
            handler.attachmentFallback = next.attachmentFallback
            if next.check != check {
                check = next.check
                Task { @MainActor in await refresh() }
            }
            if next.reload != reload || (webView != nil && loaded != next.url) {
                reload = next.reload
                // Not while SwiftUI is updating the view.
                Task { @MainActor in
                    if webView == nil { load(into: container) } else { start() }
                }
            }
        }

        func teardown() {
            webView?.stopLoading()
            parent.dialogs?.cancelAll()
        }

        // MARK: Navigation policy

        private func isAllowedPreviewURL(_ url: URL) -> Bool {
            guard url.scheme?.lowercased() == PreviewURL.scheme else { return true }
            guard let targetRoute = PreviewURL.route(of: url),
                  let entryURL = handler.entryURL,
                  let entryRoute = PreviewURL.route(of: entryURL) else {
                return false
            }
            return entryRoute.sharesFolder(with: targetRoute)
        }

        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
            if let url = action.request.url, !isAllowedPreviewURL(url) {
                return .cancel
            }
            if action.shouldPerformDownload {
                return PreviewNavigation.canDownload(url: action.request.url) ? .download : .cancel
            }
            let decision = PreviewNavigation.decide(
                url: action.request.url,
                isLinkActivated: action.navigationType == .linkActivated,
                isMainFrame: action.targetFrame?.isMainFrame ?? false,
                isNewWindow: action.targetFrame == nil
            )
            switch decision {
            case .allow:
                return .allow
            case .openExternally:
                if let url = action.request.url { ExternalLink.open(url) }
                return .cancel
            case .cancel:
                return .cancel
            }
        }

        func webView(_ webView: WKWebView, decidePolicyFor navigationResponse: WKNavigationResponse) async -> WKNavigationResponsePolicy {
            if let url = navigationResponse.response.url, !isAllowedPreviewURL(url) {
                return .cancel
            }
            if let http = navigationResponse.response as? HTTPURLResponse,
               let disposition = http.value(forHTTPHeaderField: "Content-Disposition")?.lowercased(),
               disposition.hasPrefix("attachment") {
                return PreviewNavigation.canDownload(url: navigationResponse.response.url) ? .download : .cancel
            }
            if !navigationResponse.canShowMIMEType {
                return PreviewNavigation.canDownload(url: navigationResponse.response.url) ? .download : .cancel
            }
            return .allow
        }

        func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                     for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
            if let url = action.request.url, !isAllowedPreviewURL(url) {
                return nil
            }
            let decision = PreviewNavigation.decide(
                url: action.request.url,
                isLinkActivated: action.navigationType == .linkActivated,
                isMainFrame: action.targetFrame?.isMainFrame ?? false,
                isNewWindow: true
            )
            switch decision {
            case .allow:
                if let url = action.request.url,
                   url.scheme?.lowercased() == PreviewURL.scheme,
                   isAllowedPreviewURL(url) {
                    webView.load(action.request)
                }
            case .openExternally:
                if let url = action.request.url { ExternalLink.open(url) }
            case .cancel:
                break
            }
            return nil
        }

        // MARK: JavaScript dialogs

        func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String,
                     initiatedByFrame frame: WKFrameInfo) async {
            guard let dialogs = parent.dialogs else { return }
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                dialogs.enqueueAlert(message) { continuation.resume() }
            }
        }

        func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String,
                     initiatedByFrame frame: WKFrameInfo) async -> Bool {
            guard let dialogs = parent.dialogs else { return false }
            return await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
                dialogs.enqueueConfirm(message) { continuation.resume(returning: $0) }
            }
        }

        func webView(_ webView: WKWebView, runJavaScriptTextInputPanelWithPrompt prompt: String,
                     defaultText: String?, initiatedByFrame frame: WKFrameInfo) async -> String? {
            guard let dialogs = parent.dialogs else { return nil }
            return await withCheckedContinuation { (continuation: CheckedContinuation<String?, Never>) in
                dialogs.enqueuePrompt(prompt, defaultText: defaultText) { continuation.resume(returning: $0) }
            }
        }

        // MARK: Downloads

        func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) {
            download.delegate = self
        }

        func webView(_ webView: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) {
            download.delegate = self
        }

        func download(_ download: WKDownload, willPerformHTTPRedirection response: HTTPURLResponse,
                      newRequest request: URLRequest) async -> WKDownload.RedirectPolicy {
            PreviewNavigation.canDownload(url: request.url) ? .allow : .cancel
        }

        func download(_ download: WKDownload, decideDestinationUsing response: URLResponse,
                      suggestedFilename: String) async -> URL? {
            let safeName = AttachmentNames.clean(suggestedFilename, fallback: "download")
            let folder = FileManager.default.temporaryDirectory
                .appendingPathComponent("Downloads", isDirectory: true)
                .appendingPathComponent(UUID().uuidString, isDirectory: true)
            do {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                let destination = folder.appendingPathComponent(safeName, isDirectory: false)
                downloads[ObjectIdentifier(download)] = destination
                return destination
            } catch {
                return nil
            }
        }

        func downloadDidFinish(_ download: WKDownload) {
            guard let url = downloads.removeValue(forKey: ObjectIdentifier(download)) else { return }
            parent.onDownload?(url)
        }

        func download(_ download: WKDownload, didFailWithError error: Error, resumeData: Data?) {
            downloads.removeValue(forKey: ObjectIdentifier(download))
        }

        // MARK: Load state

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            parent.isLoading = false
            parent.loads += 1
            let title = webView.title?.trimmingCharacters(in: .whitespacesAndNewlines)
            parent.pageTitle = (title?.isEmpty ?? true) ? nil : title
            showChanges(in: webView)
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            finish(with: error)
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            finish(with: error)
        }

        private func finish(with error: Error) {
            parent.isLoading = false
            let code = (error as NSError).code
            // A cancelled load (another one replaced it) isn't a problem; nor is a file the
            // web view hands to the system instead of showing.
            if code == NSURLErrorCancelled || code == 102 { return }
            if parent.problem == nil {
                parent.problem = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            }
        }

        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
            parent.isLoading = false
            parent.problem = String(localized: "This page stopped working. Reload it to try again.")
        }
    }

    @MainActor func makeCoordinator() -> Coordinator { Coordinator(self) }
}

#if os(macOS)
typealias WebContainer = NSView

extension ProjectWebView: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView {
        let container = NSView()
        context.coordinator.load(into: container)
        return container
    }

    func updateNSView(_ view: NSView, context: Context) {
        context.coordinator.update(self, in: view)
    }

    static func dismantleNSView(_ view: NSView, coordinator: Coordinator) {
        coordinator.teardown()
    }
}
#else
typealias WebContainer = UIView

extension ProjectWebView: UIViewRepresentable {
    func makeUIView(context: Context) -> UIView {
        let container = UIView()
        context.coordinator.load(into: container)
        return container
    }

    func updateUIView(_ view: UIView, context: Context) {
        context.coordinator.update(self, in: view)
    }

    static func dismantleUIView(_ view: UIView, coordinator: Coordinator) {
        coordinator.teardown()
    }
}
#endif
