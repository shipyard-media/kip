import KipKit
import SwiftUI
import UniformTypeIdentifiers
#if os(macOS)
import AppKit
#endif

/// Something the agent made, open in Kip: a page running as it would in a browser, a picture,
/// a PDF, a video. Its own window on the Mac; full screen, with Done, on iPhone and iPad.
struct PreviewViewer: View {
    @Environment(ChatStore.self) private var store
    #if os(iOS)
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    #endif
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    #if os(macOS)
    @Environment(\.openWindow) private var openWindow
    #endif
    let preview: AgentPreview
    /// The conversation it was opened from. On iPhone and iPad its message field is under the
    /// page, so you can ask for a change and watch it happen.
    var conv: String?
    /// Set when it's beside the conversation instead of in a window of its own.
    var onClose: (() -> Void)?

    @State private var reload = 0
    @State private var check = 0
    @State private var isLoading = true
    @State private var loads = 0
    @State private var problem: String?
    @State private var pageTitle: String?
    @State private var sharing = false
    /// The page as a file, ready before you press Share. Always the page that's on screen.
    @State private var sharedCopy: URL?
    @State private var dialogs = WebDialogController()
    @State private var presentedDialogID: UUID?
    @State private var actionProblem: String?
    #if os(iOS)
    @State private var exportingHTML = false
    @State private var htmlDocument = HTMLFileDocument(data: Data())
    @State private var downloadedFile: DownloadedFile?
    #endif

    private var displayTitle: String {
        pageTitle ?? preview.title
    }

    private var attachmentFallback: (conversationID: String, attachmentID: String, projectPath: String)? {
        guard case .attachment(let conv, let attID, _, let projectPath) = preview.source,
              let projectPath else { return nil }
        return (conv, attID, projectPath)
    }

    /// Changes when Kip shows the page again or finishes something in its conversation. A page
    /// is only loaded again when its files really changed; when Kip couldn't finish, it stays.
    private var changes: String {
        guard preview.kind == .page, let owner = conv ?? preview.conv else { return "" }
        let newest = PageCards.newest(of: preview, in: store.previews[owner] ?? []).id
        let failed = store.runErrors[owner] != nil
        return "\(newest)|\(failed || store.isWorking(in: owner) ? "" : store.messages[owner]?.last?.id ?? "")"
    }

    /// The message field is under the page: on iPhone and iPad, when it opened from a
    /// conversation and isn't beside it.
    private var hasMessageField: Bool {
        #if os(iOS)
        onClose == nil && preview.kind == .page && conv != nil
        #else
        false
        #endif
    }

    @ViewBuilder
    private var placed: some View {
        if let onClose {
            VStack(spacing: 0) {
                besideBar(close: onClose)
                Divider()
                content
            }
        } else {
            // The page ends where the message field begins. It used to run on under the field,
            // which hid its last lines, or a bar of its own along the bottom (kip#189).
            VStack(spacing: 0) {
                content
                #if os(iOS)
                if hasMessageField, let conv {
                    PageComposer(conv: conv) { dismiss() }
                }
                #endif
            }
            .navigationTitle(displayTitle)
            #if os(macOS)
            .navigationSubtitle(preview.path)
            .frame(minWidth: 480, minHeight: 360)
            #else
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar { toolbar }
        }
    }

    /// Hands over the file itself. An export made on request is offered as HTML, which counts as
    /// text, so apps such as Messages pasted the page's code; and it kept the sheet waiting.
    @ViewBuilder
    private var shareButton: some View {
        if let sharedCopy {
            ShareLink(item: sharedCopy)
        } else {
            Button("Share\u{2026}", systemImage: "square.and.arrow.up") {}
                .disabled(true)
        }
    }

    /// Makes the copy as the page opens, and again each time it has loaded: a page Kip changed
    /// loads again in place.
    private func prepareSharedCopy() async {
        guard preview.kind == .page, problem == nil, store.isConnected else { return }
        do {
            // The same place each time, replaced in one step, so an open share sheet stays open.
            sharedCopy = try await store.localHTMLCopy(for: preview)
        } catch {
            // The copy from before may be an older page.
            if !Task.isCancelled { sharedCopy = nil }
        }
    }

    /// The page's own bar, when it's beside the conversation.
    private func besideBar(close: @escaping () -> Void) -> some View {
        HStack(spacing: 10) {
            Text(displayTitle)
                .font(.subheadline.weight(.semibold))
                .lineLimit(1)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 8)
            Group {
                Button("Reload", systemImage: "arrow.clockwise") { reload += 1 }
                    .help("Reload")
                #if os(macOS)
                Button("Open in New Window", systemImage: "macwindow.on.rectangle") {
                    openWindow(value: preview)
                    close()
                }
                .help("Open in New Window")
                #else
                shareButton
                #endif
                Button("Close", systemImage: "xmark", action: close)
                    .help("Close")
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.borderless)
            #if os(iOS)
            .frame(minWidth: 44, minHeight: 44)
            #endif
        }
        .padding(.horizontal, 12)
        #if os(macOS)
        .padding(.vertical, 8)
        #endif
        .background(.bar)
    }

    var body: some View {
        placed
            .onChange(of: changes) { check += 1 }
            .task(id: "\(preview.id)|\(loads)|\(store.isConnected)") { await prepareSharedCopy() }
            .alert(actionAlertTitle, isPresented: actionAlertPresented) {
                Button("OK", role: .cancel) { actionProblem = nil }
            } message: {
                if let actionProblem { Text(actionProblem) }
            }
            #if os(macOS)
            .sheet(isPresented: $sharing) {
                ShareLinkSheet(preview: preview)
            }
            #else
            .fileExporter(
                isPresented: $exportingHTML,
                document: htmlDocument,
                contentType: .html,
                defaultFilename: preview.exportFileName
            ) { result in
                if case .failure(let error) = result {
                    actionProblem = error.localizedDescription
                }
            }
            .sheet(item: $downloadedFile) { item in
                DownloadedFileSheet(url: item.url)
            }
            #endif
    }

    private var actionAlertTitle: String {
        String(localized: "Couldn't Complete Action")
    }

    private var actionAlertPresented: Binding<Bool> {
        Binding(
            get: { actionProblem != nil },
            set: { if !$0 { actionProblem = nil } }
        )
    }

    @ViewBuilder
    private var content: some View {
        if preview.kind == .file {
            FileCopyView(preview: preview)
        } else {
            ProjectWebView(
                url: preview.viewerURL,
                store: store,
                attachmentFallback: attachmentFallback,
                reload: reload,
                check: check,
                still: reduceMotion,
                isLoading: $isLoading,
                loads: $loads,
                problem: $problem,
                pageTitle: $pageTitle,
                dialogs: dialogs,
                onDownload: handleDownload
            )
            // With nothing under it, a page goes to the edge of the screen, as in Safari, and
            // WebKit keeps its end clear of the Home indicator.
            .ignoresSafeArea(edges: hasMessageField ? [] : .bottom)
            .overlay {
                if let problem {
                    ContentUnavailableView {
                        Label("Can't Open \(preview.fileName)", systemImage: preview.symbol)
                    } description: {
                        Text(problem)
                    } actions: {
                        Button("Try Again") { reload += 1 }
                    }
                    .background(.background)
                } else if isLoading {
                    ProgressView()
                        .controlSize(.large)
                }
            }
            .alert(dialogAlertTitle, isPresented: $dialogs.isPresented, presenting: dialogs.active) { active in
                switch active.kind {
                case .alert:
                    Button("OK") { dialogs.finishAlert() }
                case .confirm:
                    Button("Cancel", role: .cancel) { dialogs.finishConfirm(false) }
                    Button("OK") { dialogs.finishConfirm(true) }
                case .prompt:
                    TextField("", text: $dialogs.promptText)
                    Button("Cancel", role: .cancel) { dialogs.finishPrompt(nil) }
                    Button("OK") { dialogs.finishPrompt(dialogs.promptText) }
                }
            } message: { active in
                Text(active.message)
            }
            .onChange(of: dialogs.active?.id, initial: true) { _, id in
                if let id { presentedDialogID = id }
            }
            .onChange(of: dialogs.isPresented) { _, presented in
                if !presented {
                    let dismissedID = presentedDialogID
                    presentedDialogID = nil
                    if let dismissedID {
                        dialogs.cancelActive(matching: dismissedID)
                    }
                } else if let id = dialogs.active?.id {
                    presentedDialogID = id
                }
            }
            .onDisappear {
                dialogs.cancelAll()
            }
        }
    }

    private var dialogAlertTitle: String {
        switch dialogs.active?.kind {
        case .confirm: return String(localized: "Confirm")
        case .prompt: return String(localized: "Prompt")
        case .alert, nil: return displayTitle
        }
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        #if os(iOS)
        ToolbarItem(placement: .confirmationAction) {
            Button("Done") { dismiss() }
        }
        if preview.kind == .page {
            ToolbarItem(placement: .primaryAction) {
                shareButton
            }
        }
        if preview.kind != .file {
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    Button("Reload", systemImage: "arrow.clockwise") { reload += 1 }
                        .keyboardShortcut("r")
                    if preview.kind == .page {
                        Button("Save to Files", systemImage: "folder") { prepareSaveToFiles() }
                        Button("Open in Safari", systemImage: "safari") { openInSafari() }
                    }
                } label: {
                    Label("More", systemImage: "ellipsis.circle")
                }
            }
        }
        #else
        if preview.kind != .file {
            ToolbarItem(placement: .primaryAction) {
                Button("Reload", systemImage: "arrow.clockwise") { reload += 1 }
                    .keyboardShortcut("r")
                    .help("Load it again, with any changes")
            }
        }
        if preview.kind == .page {
            ToolbarItem(placement: .primaryAction) {
                shareButton
                    .help("Share this HTML page")
            }
            ToolbarItem(placement: .primaryAction) {
                Button("Save…", systemImage: "square.and.arrow.down") { saveHTML() }
                    .help("Save a standalone HTML copy")
            }
            ToolbarItem(placement: .primaryAction) {
                Button("Open in Safari", systemImage: "safari") { openInSafari() }
                    .help("Open this page in Safari")
            }
            ToolbarItem(placement: .primaryAction) {
                Button("Share Link…", systemImage: "link") { sharing = true }
                    .disabled(!preview.isProjectBacked || !store.canShareLinks)
                    .help(preview.isProjectBacked
                          ? (store.canShareLinks
                             ? "Make a link your other devices can open"
                             : "Turn on Kip's private network in Settings to share links")
                          : "Only project pages can be shared as a link")
            }
        }
        #endif
    }

    @MainActor
    private func handleDownload(_ url: URL) {
        #if os(macOS)
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = url.lastPathComponent
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let target = panel.url else { return }
        do {
            try AgentPreview.saveCopy(from: url, to: target)
        } catch {
            actionProblem = error.localizedDescription
        }
        #else
        downloadedFile = DownloadedFile(url: url)
        #endif
    }

    #if os(macOS)
    private func saveHTML() {
        Task { @MainActor in
            do {
                let source = try await store.localHTMLCopy(for: preview)
                let panel = NSSavePanel()
                panel.allowedContentTypes = [.html]
                panel.nameFieldStringValue = preview.exportFileName
                panel.canCreateDirectories = true
                guard panel.runModal() == .OK, let target = panel.url else { return }
                try AgentPreview.saveCopy(from: source, to: target)
            } catch {
                actionProblem = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            }
        }
    }

    private func openInSafari() {
        Task { @MainActor in
            do {
                if let shareURL = try? await store.safariShareURL(for: preview) {
                    openURLInSafari(shareURL)
                    return
                }
                let localURL = try await store.localHTMLCopy(for: preview)
                openURLInSafari(localURL)
            } catch {
                actionProblem = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            }
        }
    }

    private func openURLInSafari(_ url: URL) {
        if let safari = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Safari") {
            NSWorkspace.shared.open([url], withApplicationAt: safari, configuration: NSWorkspace.OpenConfiguration())
        } else {
            NSWorkspace.shared.open(url)
        }
    }
    #else
    private func prepareSaveToFiles() {
        Task { @MainActor in
            do {
                let data = try await store.htmlBytes(for: preview)
                htmlDocument = HTMLFileDocument(data: data)
                exportingHTML = true
            } catch {
                actionProblem = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            }
        }
    }

    private func openInSafari() {
        Task { @MainActor in
            if let shareURL = try? await store.safariShareURL(for: preview) {
                openURL(shareURL)
            } else {
                actionProblem = String(localized: "Safari can't open this page directly from here. Use Share or Save to Files instead.")
            }
        }
    }
    #endif
}

#if os(iOS)
private struct HTMLFileDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.html] }

    var data: Data

    init(data: Data) {
        self.data = data
    }

    init(configuration: ReadConfiguration) throws {
        data = configuration.file.regularFileContents ?? Data()
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

private struct DownloadedFile: Identifiable {
    let id = UUID()
    let url: URL
}

private struct DownloadedFileSheet: View {
    @Environment(\.dismiss) private var dismiss
    let url: URL

    var body: some View {
        NavigationStack {
            ContentUnavailableView {
                Label(url.lastPathComponent, systemImage: "arrow.down.doc")
            } description: {
                Text("This file is ready to save or share.")
            } actions: {
                ShareLink(item: url) {
                    Label("Share or Save", systemImage: "square.and.arrow.up")
                }
                .buttonStyle(.borderedProminent)
            }
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium])
    }
}
#endif

/// A file the viewer can't show: what it is, and a way to keep a copy.
struct FileCopyView: View {
    @Environment(ChatStore.self) private var store
    let preview: AgentPreview

    @State private var copy: URL?
    @State private var problem: String?
    @State private var working = false

    var body: some View {
        ContentUnavailableView {
            Label(preview.fileName, systemImage: preview.symbol)
        } description: {
            Text(problem ?? String(localized: "Kip can't show this kind of file, but you can keep a copy."))
        } actions: {
            if let copy {
                #if os(macOS)
                Button("Save a Copy…") { save(copy) }
                    .buttonStyle(.borderedProminent)
                #else
                ShareLink(item: copy) {
                    Label("Save a Copy", systemImage: "square.and.arrow.up")
                }
                .buttonStyle(.borderedProminent)
                #endif
            } else if working {
                ProgressView()
            } else {
                Button("Try Again") { Task { await fetch() } }
            }
        }
        .task { await fetch() }
    }

    private func fetch() async {
        working = true
        defer { working = false }
        problem = nil
        let folder = FileManager.default.temporaryDirectory.appending(path: "Previews", directoryHint: .isDirectory)
        guard let url = preview.copyURL(in: folder) else {
            problem = String(localized: "Your Mac sent an invalid file name.")
            return
        }
        do {
            let file = try await store.projectFile(preview.path, in: preview.conv)
            if let why = file.problem {
                problem = why
                return
            }
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try file.data.write(to: url, options: .atomic)
            copy = url
        } catch {
            problem = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    #if os(macOS)
    private func save(_ url: URL) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = url.lastPathComponent
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let target = panel.url else { return }
        do {
            try AgentPreview.saveCopy(from: url, to: target)
        } catch {
            problem = error.localizedDescription
        }
    }
    #endif
}

#if os(macOS)
/// A link to the page for a browser on your other devices. It covers the page's folder, lasts
/// a day, and works only on devices on your private network.
struct ShareLinkSheet: View {
    @Environment(ChatStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let preview: AgentPreview

    @State private var link: SharedLink?
    @State private var url: URL?
    @State private var problem: String?
    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Share “\(preview.title)”")
                .font(.headline)
            if let url {
                Text("Your devices signed in to Tailscale with your account can open this link in a browser. It works until \(expiry) or until you stop sharing.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack {
                    Text(url.absoluteString)
                        .font(.callout.monospaced())
                        .textSelection(.enabled)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(.quaternary, in: RoundedRectangle(cornerRadius: 6))
                    Button(copied ? "Copied" : "Copy Link") {
                        Clipboard.copy(url.absoluteString)
                        copied = true
                    }
                }
            } else if let problem {
                Label(problem, systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.secondary)
            } else {
                ProgressView("Making a link…")
                    .frame(maxWidth: .infinity)
            }
            HStack {
                if link != nil {
                    Button("Stop Sharing", role: .destructive) { stop() }
                }
                Spacer()
                Button("Done") { dismiss() }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 440)
        .task { await make() }
    }

    private var expiry: String {
        (link?.expires ?? Date().addingTimeInterval(24 * 60 * 60)).formatted(date: .abbreviated, time: .shortened)
    }

    private func make() async {
        do {
            let made = try await store.shareLink(for: preview)
            link = made.link
            url = made.url
        } catch {
            problem = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    private func stop() {
        guard let link else { return }
        Task {
            do {
                try await store.stopSharing(link)
                dismiss()
            } catch {
                problem = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
                url = nil
            }
        }
    }
}
#endif
