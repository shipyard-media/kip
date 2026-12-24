import ImageIO
import KipKit
import LinkPresentation
import SwiftUI
import UniformTypeIdentifiers

/// A card for each Spotify and Apple Music link in a reply (kip#200), with its cover and title.
/// A tap opens it in the music app, or on the web without the app. A link whose page can't be
/// loaded gets nothing here, and stays the link it is in the words above.
struct MusicCards: View {
    @Environment(ChatStore.self) private var store
    let message: ChatMessage
    /// What shows of the reply: a link behind More gets no card.
    let text: String
    let conv: String?

    @State private var cards: [MusicCard] = []

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if cards.isEmpty {
                // An empty view never appears, so its task would never run.
                Color.clear
                    .frame(width: 0, height: 0)
                    .accessibilityHidden(true)
            } else {
                ForEach(cards) { MusicCardView(card: $0) }
            }
        }
        .padding(.bottom, cards.isEmpty ? 0 : 10)
        // Tries again once the Mac is back, which is when the internet usually is too.
        .task(id: "\(isWritten)|\(store.isConnected)|\(text)") {
            guard isWritten else { return }
            // Together, so the conversation only moves once.
            let loading = MusicLink.find(in: text).map { link in Task { await MusicPages.card(for: link) } }
            var loaded: [MusicCard] = []
            for one in loading {
                if let card = await one.value { loaded.append(card) }
            }
            guard !Task.isCancelled, loaded.map(\.id) != cards.map(\.id) else { return }
            cards = loaded
        }
    }

    /// Once the whole reply is there, so nothing jumps while you read.
    private var isWritten: Bool {
        guard let conv, let run = message.run, store.isWorking(in: conv) else { return true }
        return store.activeRuns[conv] != run
    }
}

// A CGImage never changes, so it can go anywhere.
struct MusicCard: Identifiable, @unchecked Sendable {
    let link: MusicLink
    let title: String
    let cover: CGImage

    var id: URL { link.id }
}

private struct MusicCardView: View {
    @Environment(\.openURL) private var openURL
    let card: MusicCard

    var body: some View {
        Button(action: open) {
            HStack(spacing: 12) {
                Image(decorative: card.cover, scale: 1)
                    .resizable()
                    .scaledToFill()
                    .frame(width: 56, height: 56)
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: card.title)
                        .font(.callout.weight(.semibold))
                        .lineLimit(2)
                    Text(verbatim: service)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                Image(systemName: "arrow.up.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(10)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(.separator.opacity(0.6))
                .allowsHitTesting(false)
        }
        .frame(maxWidth: 400)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: "\(card.title), \(service)"))
        .accessibilityHint(Text("Opens \(service)."))
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { open() }
        #if os(macOS)
        .help("Open in \(service)")
        #endif
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// The services' own names, the same in every language.
    private var service: String {
        switch card.link.service {
        case .spotify: return "Spotify"
        case .appleMusic: return "Apple Music"
        }
    }

    private func open() {
        #if os(macOS)
        // A web link opens the browser on the Mac, even with the app there.
        if NSWorkspace.shared.urlForApplication(toOpen: card.link.appURL) != nil {
            openURL(card.link.appURL)
            return
        }
        #endif
        openURL(card.link.url)
    }
}

/// Loads a link's page from Spotify or Apple for its title and cover, the way Messages does, and
/// remembers it until Kip quits. The link is all that's sent, without who shared it.
@MainActor
private enum MusicPages {
    /// nil inside for a page that loaded and had no such song.
    private static var known: [MusicLink: MusicCard?] = [:]
    private static var loading: [MusicLink: Task<MusicCard?, Never>] = [:]

    static func card(for link: MusicLink) async -> MusicCard? {
        if let answer = known[link] { return answer }
        if let task = loading[link] { return await task.value }
        let task = Task { await load(link) }
        loading[link] = task
        let card = await task.value
        loading[link] = nil
        return card
    }

    private static func load(_ link: MusicLink) async -> MusicCard? {
        // A provider is good for one page.
        let provider = LPMetadataProvider()
        provider.timeout = 15
        let page: LPLinkMetadata? = await withCheckedContinuation { done in
            provider.startFetchingMetadata(for: link.url) { @Sendable page, _ in done.resume(returning: page) }
        }
        // No internet, or too slow: asked again the next time it shows.
        guard let page else { return nil }
        guard let title = link.title(from: page.title, page: page.url ?? link.url), let pictures = page.imageProvider else {
            known.updateValue(nil, forKey: link)
            return nil
        }
        guard let cover = await cover(from: pictures) else { return nil }
        let card = MusicCard(link: link, title: title, cover: cover)
        known.updateValue(card, forKey: link)
        return card
    }

    private static func cover(from pictures: NSItemProvider) async -> CGImage? {
        guard let type = pictures.registeredTypeIdentifiers.first(where: { UTType($0)?.conforms(to: .image) == true }) else { return nil }
        return await withCheckedContinuation { done in
            _ = pictures.loadDataRepresentation(forTypeIdentifier: type) { @Sendable data, _ in
                done.resume(returning: data.flatMap(small))
            }
        }
    }

    /// Enough for the card on any screen. Covers can come much larger.
    private nonisolated static func small(_ data: Data) -> CGImage? {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 320,
        ]
        return CGImageSourceCreateWithData(data as CFData, nil).flatMap { CGImageSourceCreateThumbnailAtIndex($0, 0, options as CFDictionary) }
    }
}
