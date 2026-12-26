import KipKit
import SwiftUI
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// Something the agent made, on the agent's side of the conversation: a picture of it when
/// your Mac took one, what it is, and a tap to open it, like a link in Messages. A page is the
/// result of the request, so its card is as wide as Kip's words; other files get a small one.
struct PreviewCard: View {
    @Environment(ChatStore.self) private var store
    @Environment(PreviewOpener.self) private var opener
    #if os(macOS)
    @Environment(\.openWindow) private var openWindow
    #endif
    @Environment(\.shortPane) private var shortPane
    @Environment(\.openBeside) private var openBeside
    let preview: AgentPreview
    /// A page Kip changed: there was a card of it before.
    var isUpdate = false
    /// Outlined for a moment, when an older card brought you here.
    var highlighted = false

    @State private var picture: Image?
    @State private var loadedTitle: String?

    private var isWide: Bool { preview.kind == .page }

    private var displayTitle: String {
        loadedTitle ?? preview.title
    }

    var body: some View {
        HStack {
            card
                .contextMenu { menu }
                // One element that reads like a link in Messages. Folding it into one drops the
                // button, so the card names its actions itself: activate opens it, and the actions
                // menu has the rest.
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
            if !isWide { Spacer(minLength: 0) }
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

    private var card: some View {
        VStack(alignment: .leading, spacing: 0) {
            thumbnail
            details
        }
        .modifier(CardShape(isWide: isWide, highlighted: highlighted))
        // The button on it takes its own taps.
        .onTapGesture { open() }
    }

    private var thumbnail: some View {
        // The picture hangs from its top edge, where a page has its heading.
        Rectangle()
            .fill(.quaternary)
            .frame(height: pictureHeight)
            .frame(maxWidth: .infinity)
            .overlay(alignment: .top) {
                if let picture {
                    picture
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                } else {
                    Image(systemName: preview.symbol)
                        .font(.system(size: 34, weight: .light))
                        .foregroundStyle(.secondary)
                        .frame(maxHeight: .infinity)
                }
            }
            .clipped()
    }

    private var pictureHeight: CGFloat {
        guard isWide else { return preview.kind == .image || picture != nil ? 158 : 96 }
        // A page nobody took a picture of has only its symbol to show.
        guard picture != nil || preview.hasPicture else { return 96 }
        if shortPane { return 120 }
        #if os(macOS)
        return 240
        #else
        return 190
        #endif
    }

    private var details: some View {
        HStack(spacing: 8) {
            words
            Spacer(minLength: 0)
            Button("Open") { open() }
                .buttonStyle(PillButton())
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
        if isUpdate { return String(localized: "\(preview.kindName) · Updated") }
        if let folder = preview.folder {
            return "\(preview.kindName) · \(folder)"
        }
        return preview.kindName
    }

    @ViewBuilder
    private var menu: some View {
        Button("Open", systemImage: "arrow.up.forward.app") { open() }
        #if os(macOS)
        if preview.kind == .page, openBeside != nil {
            Button("Open in New Window", systemImage: "macwindow.on.rectangle") { openWindow(value: preview) }
        }
        #endif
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
        if preview.kind == .page, openBeside != nil {
            Button("Open in New Window") { openWindow(value: preview) }
        }
        if preview.kind == .page, preview.isProjectBacked, store.canShareLinks {
            Button("Share Link…") { opener.share(preview) }
        }
        #endif
    }

    /// Beside the conversation where there's room, so you see it change as you ask.
    private func open() {
        if preview.kind == .page, let openBeside {
            openBeside(preview)
            return
        }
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

/// The card's edge and background.
private struct CardShape: ViewModifier {
    let isWide: Bool
    let highlighted: Bool

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: 16, style: .continuous) }

    func body(content: Content) -> some View {
        content
            .frame(maxWidth: isWide ? .infinity : 280, alignment: .leading)
            .background(.background.secondary)
            .background(.background)
            .clipShape(shape)
            .overlay { shape.strokeBorder(.separator) }
            .overlay {
                shape
                    .strokeBorder(Color.accentColor, lineWidth: 3)
                    .opacity(highlighted ? 1 : 0)
            }
            .contentShape(shape)
    }
}

/// Small and quiet, and still 44 points tall to a finger.
private struct PillButton: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.footnote.weight(.medium))
            .foregroundStyle(.primary)
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(.fill.tertiary, in: Capsule())
            .opacity(configuration.isPressed ? 0.6 : 1)
            #if os(iOS)
            .frame(minHeight: 44)
            #endif
            .contentShape(Rectangle())
    }
}

/// What's left of a page's card once Kip has changed the page: a line that takes you to the
/// newest one. It doesn't open anything itself, because there is only the page as it is now.
struct OlderPageLine: View {
    @Environment(ChatStore.self) private var store
    let preview: AgentPreview
    let showNewest: () -> Void

    @State private var picture: Image?

    var body: some View {
        Button(action: showNewest) {
            HStack(spacing: 10) {
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(.quaternary)
                    .frame(width: 44, height: 32)
                    .overlay(alignment: .top) {
                        if let picture {
                            picture
                                .resizable()
                                .aspectRatio(contentMode: .fill)
                        } else {
                            Image(systemName: preview.symbol)
                                .font(.footnote)
                                .frame(maxHeight: .infinity)
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                Text("Before your change")
                    .font(.subheadline)
                Spacer(minLength: 0)
                Image(systemName: "chevron.down")
                    .font(.caption.weight(.semibold))
            }
            .foregroundStyle(.secondary)
            .padding(.leading, 6)
            .padding(.trailing, 12)
            .padding(.vertical, 6)
            .background(.fill.quaternary, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("\(preview.title), before your change"))
        .accessibilityHint(Text("Goes to the newest version."))
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { showNewest() }
        .task(id: "\(preview.id)|\(store.isConnected)") {
            guard picture == nil, let data = await store.picture(for: preview) else { return }
            picture = PreviewCard.image(data)
        }
    }
}

/// What's open from the conversation: the viewer on iPhone and iPad (the Mac gives each its
/// own window), and the page whose share link is showing.
@Observable
@MainActor
final class PreviewOpener {
    var presented: AgentPreview?
    /// A long answer's document, where it can't open beside the conversation.
    var document: DocumentPlace?
    var sharing: AgentPreview?

    func share(_ preview: AgentPreview) {
        sharing = preview
    }
}
