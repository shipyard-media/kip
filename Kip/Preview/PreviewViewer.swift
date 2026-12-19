import KipKit
import SwiftUI
#if os(macOS)
import AppKit
#endif

/// Something the agent made, open in Kip: a page running as it would in a browser, a picture,
/// a PDF, a video. Its own window on the Mac; full screen, with Done, on iPhone and iPad.
struct PreviewViewer: View {
    @Environment(ChatStore.self) private var store
    #if os(iOS)
    @Environment(\.dismiss) private var dismiss
    #endif
    let preview: AgentPreview

    @State private var reload = 0
    @State private var isLoading = true
    @State private var problem: String?
    @State private var sharing = false

    var body: some View {
        content
            .navigationTitle(preview.title)
            #if os(macOS)
            .navigationSubtitle(preview.path)
            .frame(minWidth: 480, minHeight: 360)
            #else
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar { toolbar }
            #if os(macOS)
            .sheet(isPresented: $sharing) {
                ShareLinkSheet(preview: preview)
            }
            #endif
    }

    @ViewBuilder
    private var content: some View {
        if preview.kind == .file {
            FileCopyView(preview: preview)
        } else {
            ProjectWebView(url: preview.viewerURL, store: store, reload: reload, isLoading: $isLoading, problem: $problem)
                .ignoresSafeArea(edges: .bottom)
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
        }
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        #if os(iOS)
        ToolbarItem(placement: .confirmationAction) {
            Button("Done") { dismiss() }
        }
        #endif
        if preview.kind != .file {
            ToolbarItem(placement: .primaryAction) {
                Button("Reload", systemImage: "arrow.clockwise") { reload += 1 }
                    .keyboardShortcut("r")
                    .help("Load it again, with any changes")
            }
        }
        #if os(macOS)
        if preview.kind == .page {
            ToolbarItem(placement: .primaryAction) {
                Button("Share Link…", systemImage: "link") { sharing = true }
                    .disabled(!store.canShareLinks)
                    .help(store.canShareLinks
                          ? "Make a link your other devices can open"
                          : "Turn on Kip's private network in Settings to share links")
            }
        }
        #endif
    }
}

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
            let file = try await store.projectFile(preview.path)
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
