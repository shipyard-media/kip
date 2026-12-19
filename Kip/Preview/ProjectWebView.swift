import KipKit
import SwiftUI
import WebKit
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// How Kip's viewer gets files from the project folder on your Mac: pages ask for
/// `kip-preview://files/…`, and this fetches each file over Kip's own connection, with this
/// device's token. The token never appears in an address, so the page can't see or keep it.
@MainActor
final class ProjectFileSchemeHandler: NSObject, WKURLSchemeHandler {
    private let store: ChatStore
    /// Called when the page itself (not a picture or script in it) couldn't open, with why.
    var onProblem: ((String) -> Void)?
    private var running: [ObjectIdentifier: Task<Void, Never>] = [:]

    init(store: ChatStore) {
        self.store = store
    }

    func webView(_ webView: WKWebView, start task: any WKURLSchemeTask) {
        let key = ObjectIdentifier(task)
        guard let url = task.request.url, let path = PreviewURL.path(of: url) else {
            task.didFailWithError(URLError(.badURL))
            return
        }
        let range = task.request.value(forHTTPHeaderField: "Range")
        let isPage = task.request.mainDocumentURL == url
        running[key] = Task { @MainActor [weak self] in
            guard let self else { return }
            let result: Result<ProjectFile, Error>
            do {
                result = .success(try await store.projectFile(path, range: range))
            } catch {
                result = .failure(error)
            }
            // WebKit raises if a stopped task hears anything more.
            guard running.removeValue(forKey: key) != nil else { return }
            switch result {
            case .success(let file) where file.problem == nil || file.status == 416:
                respond(task, url: url, status: file.status, headers: file.headers, body: file.data)
            case .success(let file):
                if isPage { onProblem?(file.problem ?? String(localized: "Your Mac couldn't open this file.")) }
                respond(task, url: url, status: file.status, headers: ["Content-Type": "text/plain; charset=utf-8"], body: Data())
            case .failure(let error):
                if isPage { onProblem?((error as? LocalizedError)?.errorDescription ?? error.localizedDescription) }
                task.didFailWithError(error)
            }
        }
    }

    func webView(_ webView: WKWebView, stop task: any WKURLSchemeTask) {
        running.removeValue(forKey: ObjectIdentifier(task))?.cancel()
    }

    private func respond(_ task: any WKURLSchemeTask, url: URL, status: Int, headers: [String: String], body: Data) {
        var fields = headers
        fields["Cache-Control"] = "no-store"
        fields["X-Content-Type-Options"] = "nosniff"
        if fields["Content-Length"] == nil { fields["Content-Length"] = String(body.count) }
        guard let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: fields) else {
            task.didFailWithError(URLError(.badServerResponse))
            return
        }
        task.didReceive(response)
        task.didReceive(body)
        task.didFinish()
    }
}

/// Opens a link the page leads to outside the project in your browser, never in Kip.
@MainActor
enum ExternalLink {
    static func open(_ url: URL) {
        guard url.scheme == "https" || url.scheme == "http" || url.scheme == "mailto" else { return }
        #if os(macOS)
        NSWorkspace.shared.open(url)
        #else
        UIApplication.shared.open(url)
        #endif
    }
}

/// The viewer's web view in SwiftUI.
struct ProjectWebView {
    let url: URL
    let store: ChatStore
    /// Change it to load the page again.
    var reload: Int
    @Binding var isLoading: Bool
    @Binding var problem: String?

    @MainActor
    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate {
        var parent: ProjectWebView
        let handler: ProjectFileSchemeHandler
        var webView: WKWebView?
        private var preparing = false
        var reload: Int
        var loaded: URL?

        init(_ parent: ProjectWebView) {
            self.parent = parent
            reload = parent.reload
            handler = ProjectFileSchemeHandler(store: parent.store)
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
            guard let webView else { return }
            parent.problem = nil
            parent.isLoading = true
            loaded = parent.url
            webView.load(URLRequest(url: parent.url))
        }

        func update(_ next: ProjectWebView, in container: WebContainer) {
            parent = next
            if next.reload != reload || (webView != nil && loaded != next.url) {
                reload = next.reload
                // Not while SwiftUI is updating the view.
                Task { @MainActor in
                    if webView == nil { load(into: container) } else { start() }
                }
            }
        }

        // Links: the project's own files stay here; anything else goes to your browser.
        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
            guard let url = action.request.url else { return .cancel }
            if url.scheme == PreviewURL.scheme || url.scheme == "about" || url.scheme == "data" || url.scheme == "blob" {
                return .allow
            }
            // A frame inside the page may show something from the web, as on any page.
            if action.targetFrame?.isMainFrame == false, url.scheme == "https" || url.scheme == "http" {
                return .allow
            }
            if action.navigationType == .linkActivated || action.targetFrame?.isMainFrame == true {
                ExternalLink.open(url)
            }
            return .cancel
        }

        func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                     for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
            if let url = action.request.url {
                if url.scheme == PreviewURL.scheme {
                    webView.load(action.request)
                } else {
                    ExternalLink.open(url)
                }
            }
            return nil
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            parent.isLoading = false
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
}
#endif
