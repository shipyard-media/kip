import KipKit
import SwiftUI
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// Something the agent made, on the agent's side of the conversation: a picture of it when
/// your Mac took one, what it is, and a tap to open it, like a link in Messages.
struct PreviewCard: View {
    @Environment(ChatStore.self) private var store
    @Environment(PreviewOpener.self) private var opener
    #if os(macOS)
    @Environment(\.openWindow) private var openWindow
    #endif
    let preview: AgentPreview

    @State private var picture: Image?
    @State private var loadedTitle: String?

    private var displayTitle: String {
        loadedTitle ?? preview.title
    }

    var body: some View {
        HStack {
            Button {
                open()
            } label: {
                VStack(alignment: .leading, spacing: 0) {
                    thumbnail
                    details
                }
                .frame(width: 280, alignment: .leading)
                .background(.background.secondary)
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .strokeBorder(.separator)
                }
                .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            }
            .buttonStyle(.plain)
            .contextMenu { menu }
            // One element that reads like a link in Messages. Folding the picture and the text
            // into it drops the button's own action, so the card names its actions itself:
            // VoiceOver's activate opens it, and the actions menu adds Share Link on the Mac.
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text("\(preview.kindName): \(displayTitle)"))
            .accessibilityValue(Text(preview.checkSummary ?? ""))
            .accessibilityHint(Text("Opens it in Kip."))
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { open() }
            .accessibilityActions { accessibilityMenu }
            #if os(macOS)
            .help("Open \(displayTitle)")
            #endif
            Spacer(minLength: 0)
        }
        // Tries again once the Mac is back, so a card shown while offline fills in.
        .task(id: "\(preview.id)|\(preview.hasPicture)|\(store.isConnected)") {
            guard picture == nil, let data = await store.picture(for: preview) else { return }
            picture = Self.image(data)
        }
        .task(id: "\(preview.id)|\(preview.title)|\(store.isConnected)") {
            guard preview.kind == .page, preview.title == preview.fileName, loadedTitle == nil else { return }
            loadedTitle = await store.htmlTitle(for: preview)
        }
    }

    private var thumbnail: some View {
        ZStack {
            Rectangle().fill(.quaternary)
            if let picture {
                picture
                    .resizable()
                    .aspectRatio(contentMode: .fill)
            } else {
                Image(systemName: preview.symbol)
                    .font(.system(size: 34, weight: .light))
                    .foregroundStyle(.secondary)
            }
        }
        .frame(width: 280, height: preview.kind == .page || preview.kind == .image || picture != nil ? 158 : 96)
        .clipped()
    }

    private var details: some View {
        HStack(spacing: 8) {
            words
            Spacer(minLength: 0)
            // Looks like a button; the whole card is one.
            Text("Open")
                .font(.footnote.weight(.medium))
                .foregroundStyle(.primary)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(.fill.tertiary, in: Capsule())
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
    }

    private var words: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(displayTitle)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.primary)
                .lineLimit(2)
            Text(subtitle)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            if let summary = preview.checkSummary {
                Label(summary, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(Color("Sunset"))
                    .lineLimit(1)
                    .padding(.top, 2)
            }
        }
    }

    /// "Web Page · demo"
    private var subtitle: String {
        if let folder = preview.folder {
            return "\(preview.kindName) · \(folder)"
        }
        return preview.kindName
    }

    @ViewBuilder
    private var menu: some View {
        Button("Open", systemImage: "arrow.up.forward.app") { open() }
        #if os(macOS)
        if preview.kind == .page, preview.isProjectBacked, store.canShareLinks {
            Button("Share Link…", systemImage: "link") { opener.share(preview) }
        }
        #endif
    }

    /// The menu's other actions, for VoiceOver's actions rotor; Open is the card's own action.
    @ViewBuilder
    private var accessibilityMenu: some View {
        #if os(macOS)
        if preview.kind == .page, preview.isProjectBacked, store.canShareLinks {
            Button("Share Link…") { opener.share(preview) }
        }
        #endif
    }

    private func open() {
        #if os(macOS)
        openWindow(value: preview)
        #else
        opener.presented = preview
        #endif
    }

    static func image(_ data: Data) -> Image? {
        #if os(macOS)
        return NSImage(data: data).map(Image.init(nsImage:))
        #else
        return UIImage(data: data).map(Image.init(uiImage:))
        #endif
    }
}

/// What's open from the conversation: the viewer on iPhone and iPad (the Mac gives each its
/// own window), and the page whose share link is showing.
@Observable
@MainActor
final class PreviewOpener {
    var presented: AgentPreview?
    var sharing: AgentPreview?

    func share(_ preview: AgentPreview) {
        sharing = preview
    }
}
