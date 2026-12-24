import KipKit
import QuickLook
import SwiftUI
import UniformTypeIdentifiers
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// Which of the inspector's lists is showing.
enum InspectorTab: String, Hashable, CaseIterable, Identifiable {
    case media, links

    var id: Self { self }

    var title: String {
        switch self {
        case .media: return String(localized: "Media & Files")
        case .links: return String(localized: "Links")
        }
    }
}

/// Beside a conversation on the Mac and iPad, and a sheet on iPhone: the model the conversation
/// uses, then the photos, PDFs, pages, videos and files shared in it, and its links, newest first, to find again without scrolling
/// back through the conversation.
struct InspectorView: View {
    @Environment(ChatStore.self) private var store
    @Environment(Navigator.self) private var navigator
    #if os(macOS)
    @Environment(\.openWindow) private var openWindow
    #else
    @Environment(\.horizontalSizeClass) private var sizeClass
    #endif
    let conv: String

    @State private var query = ""
    /// The copy open in Quick Look.
    @State private var looking: URL?
    #if os(iOS)
    /// A page open in Kip's viewer. Presented from here, since on iPhone the inspector is
    /// itself a sheet and the conversation can't present over it.
    @State private var presented: AgentPreview?
    #endif

    var body: some View {
        @Bindable var navigator = navigator
        let all = store.assets(in: conv)
        let shown = InspectorSearch.filter(all, query: query)
        VStack(spacing: 0) {
            VStack(spacing: 10) {
                #if os(iOS)
                if sizeClass == .compact { sheetHeader }
                #endif
                ConversationModelRow(conv: conv)
                InspectorTabs(selection: $navigator.inspectorTab,
                              counts: [.media: all.mediaAndFiles.count, .links: all.links.count])
                searchField
            }
            .padding(.horizontal, 12)
            .padding(.top, 10)
            .padding(.bottom, 8)
            Divider()
            content(all: all, shown: shown)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .quickLookPreview($looking)
        #if os(iOS)
        .presentationDetents([.medium, .large])
        .fullScreenCover(item: $presented) { preview in
            NavigationStack {
                PreviewViewer(preview: preview)
            }
            .environment(store)
        }
        #endif
    }

    #if os(iOS)
    /// On iPhone, where the inspector is a sheet: the conversation's name and Done.
    private var sheetHeader: some View {
        HStack {
            Text(store.title(of: conv))
                .font(.headline)
                .lineLimit(1)
            Spacer()
            Button("Done") { navigator.showingInspector = false }
                .fontWeight(.semibold)
        }
        .padding(.top, 6)
    }
    #endif

    private var searchField: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            TextField(navigator.inspectorTab == .media ? "Search Media & Files" : "Search Links", text: $query)
                .textFieldStyle(.plain)
                .autocorrectionDisabled()
                #if os(iOS)
                .textInputAutocapitalization(.never)
                #endif
            if !query.isEmpty {
                Button {
                    query = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.tertiary)
                }
                .buttonStyle(.plain)
                .help("Clear")
                .accessibilityLabel("Clear Search")
            }
        }
        .font(.callout)
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(.fill.tertiary, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    // MARK: Lists

    @ViewBuilder
    private func content(all: ConversationAssets, shown: ConversationAssets) -> some View {
        if !store.hasLoadedAssets(conv) {
            ProgressView()
                .controlSize(.small)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            switch navigator.inspectorTab {
            case .media:
                if all.mediaAndFiles.isEmpty {
                    ContentUnavailableView {
                        Label("No Media or Files", systemImage: "photo.on.rectangle.angled")
                    } description: {
                        Text("Photos, PDFs, pages and files shared in this conversation show up here.")
                    }
                } else if shown.mediaAndFiles.isEmpty {
                    ContentUnavailableView.search(text: query)
                } else {
                    mediaList(shown.mediaAndFiles)
                }
            case .links:
                if all.links.isEmpty {
                    ContentUnavailableView {
                        Label("No Links", systemImage: "link")
                    } description: {
                        Text("Links you or Kip share in this conversation show up here.")
                    }
                } else if shown.links.isEmpty {
                    ContentUnavailableView.search(text: query)
                } else {
                    linkList(shown.links)
                }
            }
        }
    }

    private func mediaList(_ assets: [ConversationAsset]) -> some View {
        List {
            ForEach(ConversationAsset.Category.allCases, id: \.self) { category in
                let group = assets.filter { $0.category == category }
                if !group.isEmpty {
                    Section {
                        ForEach(group) { asset in
                            AssetRow(asset: asset, conv: conv) { open(asset) }
                        }
                    } header: {
                        Text(category.groupTitle)
                    }
                }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
    }

    private func linkList(_ links: [ConversationLink]) -> some View {
        List(links) { link in
            LinkRow(link: link)
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
    }

    /// A page in Kip's viewer; anything else in Quick Look.
    private func open(_ asset: ConversationAsset) {
        if let page = asset.asAgentPreview(in: conv) {
            #if os(macOS)
            openWindow(value: page)
            #else
            presented = page
            #endif
            return
        }
        Task {
            if let url = await QuickLookFile.copy(of: asset, in: conv, store: store) { looking = url }
        }
    }
}

/// Media & Files and Links, each with how many there are: like a segmented control, with
/// room for the counts.
private struct InspectorTabs: View {
    @Binding var selection: InspectorTab
    let counts: [InspectorTab: Int]

    var body: some View {
        HStack(spacing: 2) {
            ForEach(InspectorTab.allCases) { tab in
                let selected = selection == tab
                let count = counts[tab] ?? 0
                Button {
                    withAnimation(.snappy(duration: 0.2)) { selection = tab }
                } label: {
                    HStack(spacing: 5) {
                        Text(tab.title)
                            .lineLimit(1)
                        if count > 0 {
                            Text(count, format: .number)
                                .font(.caption2.weight(.semibold))
                                .monospacedDigit()
                                .padding(.horizontal, 6)
                                .padding(.vertical, 1)
                                .background(selected ? AnyShapeStyle(Color.accentColor.opacity(0.18)) : AnyShapeStyle(.fill.secondary),
                                            in: Capsule())
                        }
                    }
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(selected ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 5)
                    .background {
                        if selected {
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .fill(Color.accentColor.opacity(0.12))
                        }
                    }
                    .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(count > 0 ? Text("\(tab.title), \(count)") : Text(tab.title))
                .accessibilityAddTraits(selected ? [.isSelected] : [])
            }
        }
        .padding(2)
        .background(.fill.quaternary, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
    }
}

// MARK: Media & Files

private struct AssetRow: View {
    @Environment(ChatStore.self) private var store
    let asset: ConversationAsset
    let conv: String
    var open: () -> Void

    @State private var hovering = false

    var body: some View {
        HStack(spacing: 8) {
            Button(action: open) {
                HStack(spacing: 10) {
                    AssetThumbnail(asset: asset, conv: conv)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(verbatim: asset.displayName)
                            .font(.callout.weight(.medium))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        HStack(spacing: 6) {
                            SourceBadge(source: asset.source)
                            if let details {
                                Text(details)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                        }
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .combine)
            .accessibilityHint(asset.category == .page ? Text("Opens it in Kip.") : Text("Opens it in Quick Look."))
            #if os(macOS)
            Menu {
                AssetActions(asset: asset, conv: conv, open: open)
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .opacity(hovering ? 1 : 0)
            .help("More")
            .accessibilityLabel("More Actions")
            #endif
        }
        .padding(.vertical, 2)
        .onHover { hovering = $0 }
        .contextMenu {
            AssetActions(asset: asset, conv: conv, open: open)
        }
        #if os(macOS)
        .help(asset.relativePath ?? asset.displayName)
        #endif
    }

    /// "482 KB · 9 min. ago"
    private var details: String? {
        let parts = [asset.sizeText, asset.createdAt.map(InspectorTime.text)].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}

/// What can be done with a file: open it, show it in Finder, share it, copy its path.
private struct AssetActions: View {
    @Environment(ChatStore.self) private var store
    let asset: ConversationAsset
    let conv: String
    var open: () -> Void

    var body: some View {
        if asset.category == .page {
            Button("Open in Kip", systemImage: "safari", action: open)
        } else {
            Button("Quick Look", systemImage: "eye", action: open)
        }
        #if os(macOS)
        if let local = QuickLookFile.localFile(for: asset) {
            Button("Reveal in Finder", systemImage: "folder") {
                NSWorkspace.shared.activateFileViewerSelecting([local])
            }
            // The file itself is here, so there's nothing to fetch.
            ShareLink(item: local) {
                Label("Share…", systemImage: "square.and.arrow.up")
            }
        } else {
            shareFetched
        }
        #else
        shareFetched
        #endif
        if let path = asset.absolutePath ?? asset.relativePath {
            Button("Copy Path", systemImage: "doc.on.doc") { Clipboard.copy(path) }
        }
    }

    private var shareFetched: some View {
        ShareLink(item: SharedAsset(asset: asset, conv: conv, store: store),
                  preview: SharePreview(asset.displayName)) {
            Label("Share…", systemImage: "square.and.arrow.up")
        }
    }
}

/// A file from the inspector for Share, fetched only once you pick where it goes.
private struct SharedAsset: Transferable, Sendable {
    let asset: ConversationAsset
    let conv: String
    let store: ChatStore

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(exportedContentType: .data) { shared in
            guard let url = await QuickLookFile.copy(of: shared.asset, in: shared.conv, store: shared.store) else {
                throw CocoaError(.fileReadUnknown)
            }
            return SentTransferredFile(url)
        }
    }
}

/// A photo or a video's first frame, or the symbol for its kind.
private struct AssetThumbnail: View {
    @Environment(ChatStore.self) private var store
    let asset: ConversationAsset
    let conv: String

    var body: some View {
        ZStack {
            Rectangle().fill(.fill.tertiary)
            if let data = store.thumbnail(for: asset, in: conv), let image = Image(data: data) {
                image
                    .resizable()
                    .scaledToFill()
                if asset.isVideo { PlayGlyph(size: 20) }
            } else {
                Image(systemName: Self.symbol(for: asset))
                    .font(.title3)
                    .foregroundStyle(Self.tint(for: asset))
            }
        }
        .frame(width: 44, height: 44)
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .accessibilityHidden(true)
        // Tries again once the Mac is back, so a picture shown while offline fills in.
        .task(id: "\(asset.thumbnailKey(in: conv))|\(store.isConnected)") {
            guard asset.isImage || asset.isVideo || asset.preview?.hasPicture == true else { return }
            await store.loadThumbnail(of: asset, in: conv)
        }
    }

    static func symbol(for asset: ConversationAsset) -> String {
        switch asset.category {
        case .image: return "photo"
        case .video: return "film"
        case .pdf: return "doc.richtext"
        case .page: return "safari"
        case .file:
            let mime = asset.mimeType ?? UTType(filenameExtension: asset.fileExtension)?.preferredMIMEType ?? ""
            return FileSymbol.name(for: mime)
        }
    }

    static func tint(for asset: ConversationAsset) -> Color {
        switch asset.category {
        case .image: return .teal
        case .video: return .purple
        case .pdf: return .red
        case .page: return .blue
        case .file: return .secondary
        }
    }
}

/// Where a file came from: you, Kip, or the project folder.
private struct SourceBadge: View {
    let source: ConversationAsset.Source

    var body: some View {
        if let name {
            Text(name)
                .font(.caption2.weight(.medium))
                .foregroundStyle(tint)
                .padding(.horizontal, 5)
                .padding(.vertical, 1)
                .background(tint.opacity(0.14), in: Capsule())
        }
    }

    private var name: String? {
        switch source {
        case .upload: return String(localized: "Upload", comment: "Badge on a file in the inspector: you sent it")
        case .generated: return String(localized: "Generated", comment: "Badge on a file in the inspector: Kip made it")
        case .workspace: return String(localized: "Workspace", comment: "Badge on a file in the inspector: it's in the project folder")
        case .other(let raw): return raw.isEmpty ? nil : raw.capitalized
        }
    }

    private var tint: Color {
        switch source {
        case .upload: return .blue
        case .generated: return .purple
        case .workspace: return .orange
        case .other: return .secondary
        }
    }
}

private extension ConversationAsset.Category {
    var groupTitle: String {
        switch self {
        case .image: return String(localized: "Images")
        case .video: return String(localized: "Videos")
        case .pdf: return String(localized: "PDFs")
        case .page: return String(localized: "Web Pages")
        case .file: return String(localized: "Files")
        }
    }
}

// MARK: Links

private struct LinkRow: View {
    @Environment(\.openURL) private var openURL
    let link: ConversationLink

    var body: some View {
        Button {
            if let url = link.destination { openURL(url) }
        } label: {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "link")
                    .font(.callout.weight(.medium))
                    .foregroundStyle(.tint)
                    .frame(width: 32, height: 32)
                    .background(Color.accentColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(verbatim: link.displayTitle)
                        .font(.callout.weight(.medium))
                        .foregroundStyle(.primary)
                        .lineLimit(2)
                        .truncationMode(.middle)
                    HStack(spacing: 6) {
                        if !link.domain.isEmpty {
                            Text(verbatim: link.domain)
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(.fill.tertiary, in: Capsule())
                        }
                        Text(details)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.vertical, 2)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(link.destination == nil)
        .accessibilityElement(children: .combine)
        .accessibilityHint(Text("Opens it in your browser."))
        .contextMenu {
            if let url = link.destination {
                Button("Open Link", systemImage: "safari") { openURL(url) }
                Button("Copy Link", systemImage: "doc.on.doc") { Clipboard.copy(link.url) }
                ShareLink(item: url) {
                    Label("Share…", systemImage: "square.and.arrow.up")
                }
            } else {
                Button("Copy Link", systemImage: "doc.on.doc") { Clipboard.copy(link.url) }
            }
        }
        #if os(macOS)
        .help(link.url)
        #endif
    }

    /// "Kip · 4 min. ago"
    private var details: String {
        [senderName, link.createdAt.map(InspectorTime.text)].compactMap { $0 }.joined(separator: " · ")
    }

    private var senderName: String? {
        switch link.sender {
        case .user: return String(localized: "You")
        case .assistant: return "Kip"
        case .tool: return String(localized: "Tool", comment: "Who shared a link in the inspector: one of Kip's tools")
        case .other(let raw): return raw.isEmpty ? nil : raw.capitalized
        }
    }
}

// MARK: Helpers

private enum InspectorTime {
    /// "9 min. ago", "yesterday"
    static func text(_ date: Date) -> String {
        date.formatted(.relative(presentation: .named, unitsStyle: .abbreviated))
    }
}

/// Shows or hides the inspector: in the conversation's toolbar, and as View › Show Inspector
/// (⌥⌘I) on the Mac.
struct InspectorToggle: View {
    @Environment(Navigator.self) private var navigator

    var body: some View {
        Button {
            withAnimation(.snappy) { navigator.showingInspector.toggle() }
        } label: {
            Label(navigator.showingInspector ? "Hide Inspector" : "Show Inspector", systemImage: "sidebar.trailing")
        }
        .help(navigator.showingInspector ? "Hide Inspector" : "Show Inspector")
    }
}
