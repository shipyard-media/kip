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
    /// The conversation it's in, for what you asked. Nil where that isn't known.
    var conv: String?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var picture: Image?
    @State private var loadedTitle: String?
    @State private var turned = false

    private var isWide: Bool { preview.kind == .page }

    private var displayTitle: String {
        loadedTitle ?? preview.title
    }

    /// What you asked for, on the back.
    private var request: ChatMessage? {
        guard let conv, let run = preview.run else { return nil }
        return store.request(for: run, in: conv)
    }
    /// Something with a picture arrives like a postcard; the rest keeps the plain card.
    private var isPostcard: Bool { picture != nil && request != nil }

    var body: some View {
        HStack {
            front
                .modifier(Turn(angle: turned ? 180 : 0, side: 0, fades: reduceMotion))
                .overlay {
                    if isPostcard, let request {
                        back(request)
                            .modifier(Turn(angle: turned ? 180 : 0, side: 180, fades: reduceMotion))
                    }
                }
                .contextMenu { menu }
                // One element that reads like a link in Messages, or as what you asked for once
                // it's turned over. Folding it into one drops the buttons, so the card names its
                // actions itself: activate opens it, and the actions menu has the rest.
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(turned ? Text("You asked: \(request?.text ?? "")") : Text("\(preview.kindName): \(displayTitle)"))
                .accessibilityValue(Text(turned ? "" : preview.checkSummary ?? ""))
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

    private var front: some View {
        VStack(alignment: .leading, spacing: 0) {
            thumbnail
                .clipShape(RoundedRectangle(cornerRadius: isPostcard ? 9 : 0, style: .continuous))
                .overlay(alignment: .topTrailing) {
                    if isPostcard {
                        Stamp(date: preview.date ?? request?.date, isSmall: shortPane || !isWide)
                            .padding(10)
                    }
                }
                .padding(isPostcard ? 7 : 0)
            details
        }
        .modifier(CardShape(isWide: isWide, highlighted: highlighted))
        // The buttons on it take their own taps.
        .onTapGesture { open() }
    }

    /// Your own words, and who it's from. No address of any kind.
    private func back(_ request: ChatMessage) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 14) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("You asked")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text(verbatim: request.text)
                        .font(.subheadline)
                        .lineLimit(6)
                        .multilineTextAlignment(.leading)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                Divider()
                VStack(alignment: .leading, spacing: 6) {
                    Stamp(date: preview.date ?? request.date, isSmall: shortPane || !isWide)
                        .frame(maxWidth: .infinity, alignment: .trailing)
                    Spacer(minLength: 0)
                    if let name = store.profile?.displayName, !name.isEmpty {
                        addressLine(Text(verbatim: name))
                    }
                    addressLine(Text("From Kip"))
                }
                .frame(width: isWide ? 150 : 100)
            }
            .padding(16)
            .frame(maxHeight: .infinity)
            HStack {
                Spacer(minLength: 0)
                turnButton
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 9)
        }
        .modifier(CardShape(isWide: isWide, highlighted: false))
    }

    private func addressLine(_ text: Text) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            text
                .font(.footnote.weight(.medium))
                .lineLimit(1)
            Divider()
        }
    }

    private var turnButton: some View {
        Button {
            withAnimation(reduceMotion ? .easeInOut(duration: 0.2) : .easeInOut(duration: 0.6)) { turned.toggle() }
        } label: {
            Text("Turn Over")
        }
        .buttonStyle(PillButton())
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
            if isPostcard { turnButton }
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
        if isPostcard {
            Button("Turn Over", systemImage: "arrow.triangle.2.circlepath") { turned.toggle() }
        }
        #if os(macOS)
        if preview.kind == .page, preview.isProjectBacked, store.canShareLinks {
            Button("Share Link…", systemImage: "link") { opener.share(preview) }
        }
        #endif
    }

    /// The menu's other actions, for VoiceOver's actions rotor; Open is the card's own action.
    @ViewBuilder
    private var accessibilityMenu: some View {
        if isPostcard {
            Button("Turn over") { turned.toggle() }
        }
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

/// One side of a card that turns over: it shows only while it faces you, so the other side is out
/// of reach of taps as well as out of sight.
private struct Turn: ViewModifier, Animatable {
    var angle: Double
    let side: Double
    /// With Reduce Motion, one side fades into the other.
    let fades: Bool

    var animatableData: Double {
        get { angle }
        set { angle = newValue }
    }

    func body(content: Content) -> some View {
        let isFront = side == 0
        let faces = isFront ? angle < 90 : angle >= 90
        content
            .rotation3DEffect(.degrees(fades ? 0 : angle + side), axis: (x: 0, y: 1, z: 0), perspective: 0.4)
            .opacity(fades ? (isFront ? 1 - angle / 180 : angle / 180) : (faces ? 1 : 0))
            .allowsHitTesting(faces)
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

/// Kip's stamp, with a postmark that says when it was made.
private struct Stamp: View {
    let date: Date?
    let isSmall: Bool

    private var width: CGFloat { isSmall ? 34 : 44 }

    var body: some View {
        Image("KipMark")
            .resizable()
            .interpolation(.high)
            .aspectRatio(contentMode: .fill)
            .frame(width: width, height: width * 1.16)
            .clipped()
            .padding(3)
            .background(.white)
            .overlay {
                // The perforated edge.
                Rectangle()
                    .strokeBorder(Color.black.opacity(0.22), style: StrokeStyle(lineWidth: 1, dash: [2, 2]))
            }
            .shadow(color: .black.opacity(0.2), radius: 1.5, y: 1)
            .rotationEffect(.degrees(2))
            .overlay(alignment: .bottomLeading) {
                if let date, !isSmall {
                    postmark(date)
                        .offset(x: -30, y: 12)
                }
            }
            .accessibilityHidden(true)
    }

    private func postmark(_ date: Date) -> some View {
        VStack(spacing: 0) {
            Text(date, format: .dateTime.month(.abbreviated).day())
                .fontWeight(.bold)
            Text(date, format: .dateTime.hour().minute())
        }
        .font(.system(size: 8.5, design: .rounded))
        .foregroundStyle(.black)
        .frame(width: 50, height: 50)
        .overlay { Circle().strokeBorder(.black, lineWidth: 1.2) }
        .overlay { Circle().inset(by: 5).strokeBorder(.black, lineWidth: 0.8) }
        // Ink on a light ground, so it reads on a dark picture too.
        .background(.white.opacity(0.55), in: Circle())
        .opacity(0.75)
        .rotationEffect(.degrees(-14))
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
    var sharing: AgentPreview?

    func share(_ preview: AgentPreview) {
        sharing = preview
    }
}
