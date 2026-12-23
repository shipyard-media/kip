import KipKit
import SwiftUI
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// The list's two tabs (kip#162).
enum SidebarTab: Hashable {
    case chats, made
}

/// Things Kip made in any conversation, newest first, by how they look: tap one to open it.
struct MadeShelf: View {
    @Environment(ChatStore.self) private var store
    @Environment(Navigator.self) private var navigator
    #if os(macOS)
    @Environment(\.openWindow) private var openWindow
    #else
    @Environment(\.horizontalSizeClass) private var sizeClass
    #endif
    /// What's typed in the search field.
    let words: String

    /// The page open on iPhone and iPad, and the one whose share link is showing.
    @State private var opener = PreviewOpener()
    /// The copy open in Quick Look.
    @State private var looking: URL?

    var body: some View {
        let shown = words.isEmpty ? store.made : store.made.filter { $0.matches(words) }
        ScrollView {
            LazyVGrid(columns: columns, spacing: 14) {
                ForEach(shown) { thing in
                    MadeCell(thing: thing) { open(thing) }
                        .contextMenu { menu(for: thing) }
                        .task {
                            // Reads on when the last one shows; while searching, until enough match.
                            if thing.id == shown.last?.id { await store.loadMoreMade() }
                        }
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
        }
        .overlay {
            if shown.isEmpty, !words.isEmpty {
                ContentUnavailableView.search(text: words)
            }
        }
        // Something older may match: read on while nothing does.
        .task(id: "\(words)|\(store.made.count)") {
            if shown.isEmpty, !words.isEmpty { await store.loadMoreMade() }
        }
        .quickLookPreview($looking)
        #if os(macOS)
        .sheet(item: $opener.sharing) { preview in
            ShareLinkSheet(preview: preview)
                .environment(store)
        }
        #endif
        #if os(iOS)
        .fullScreenCover(item: $opener.presented) { preview in
            NavigationStack {
                PreviewViewer(preview: preview)
            }
            .environment(store)
        }
        #endif
    }

    private var columns: [GridItem] {
        var count = 2
        #if os(iOS)
        if sizeClass != .compact { count = 3 }
        #endif
        return Array(repeating: GridItem(.flexible(), spacing: 12, alignment: .top), count: count)
    }

    private func open(_ thing: MadeThing) {
        switch thing.content {
        case .preview(let preview):
            #if os(macOS)
            openWindow(value: preview)
            #else
            opener.presented = preview
            #endif
        case .file(let file):
            Task {
                if let url = await QuickLookFile.copy(of: file, in: thing.conv, store: store) { looking = url }
            }
        }
    }

    @ViewBuilder
    private func menu(for thing: MadeThing) -> some View {
        Button("Open", systemImage: "arrow.up.forward.app") { open(thing) }
        Button("Go to Chat", systemImage: "bubble.left") {
            navigator.show(.conversation(thing.conv))
        }
        #if os(macOS)
        if case .preview(let preview) = thing.content, preview.kind == .page, preview.isProjectBacked, store.canShareLinks {
            Button("Share Link…", systemImage: "link") { opener.share(preview) }
        }
        #endif
    }
}

private struct MadeCell: View {
    @Environment(ChatStore.self) private var store
    let thing: MadeThing
    let open: () -> Void

    @State private var picture: Image?

    var body: some View {
        Button(action: open) {
            VStack(alignment: .leading, spacing: 5) {
                Color.primary.opacity(0.05)
                    .aspectRatio(4 / 3, contentMode: .fit)
                    .overlay(alignment: .top) {
                        if let picture {
                            picture
                                .resizable()
                                .aspectRatio(contentMode: .fill)
                        } else {
                            Image(systemName: thing.symbol)
                                .font(.title2)
                                .foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(.separator.opacity(0.6))
                    }
                VStack(alignment: .leading, spacing: 1) {
                    Text(thing.title)
                        .font(.subheadline.weight(.medium))
                        .lineLimit(1)
                    if let date = thing.date {
                        Text(RelativeDay.string(for: date))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(spoken))
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { open() }
        #if os(macOS)
        .help(thing.title)
        #endif
        // A page Kip changed has a new picture, and the Mac may only just be back.
        .task(id: "\(pictureID)|\(store.isConnected)") { await load() }
    }

    /// Its name, what it is and when.
    private var spoken: String {
        [thing.title, thing.kindName, thing.date.map { RelativeDay.string(for: $0) }].compactMap { $0 }.joined(separator: ", ")
    }

    private var pictureID: String {
        switch thing.content {
        case .preview(let preview): return preview.id
        case .file(let file): return file.id
        }
    }

    private func load() async {
        switch thing.content {
        case .preview(let preview):
            if let data = await store.picture(for: preview) { picture = PreviewCard.image(data) }
        case .file(let file):
            guard file.isImage || file.isVideo else { return }
            await store.loadPreview(of: file, in: thing.conv)
            if let data = store.thumbnails[file.id] { picture = PreviewCard.image(data) }
        }
    }
}
