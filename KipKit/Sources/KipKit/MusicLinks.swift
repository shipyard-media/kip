import Foundation

/// A Spotify or Apple Music link Kip wrote in a reply, for the card under it (kip#200).
public struct MusicLink: Hashable, Sendable, Identifiable {
    public enum Service: Hashable, Sendable {
        case spotify, appleMusic
    }

    public let service: Service
    /// The song, album or playlist, as its service numbers it.
    public let item: String
    /// The web page, without what came along with the link, such as who shared it.
    public let url: URL
    /// The same thing in the service's own Mac app. iPhone and iPad go there from `url`.
    public let appURL: URL

    public var id: URL { url }

    private static let spotifyKinds: Set<String> = ["track", "album", "playlist", "artist", "episode", "show"]
    private static let appleKinds: Set<String> = ["song", "album", "playlist", "artist", "music-video", "station"]

    /// nil for anything but one item's page on open.spotify.com or music.apple.com.
    public init?(_ link: URL) {
        guard let parts = URLComponents(url: link, resolvingAgainstBaseURL: false),
              parts.scheme?.lowercased() == "https", parts.user == nil, parts.password == nil, parts.port == nil else { return nil }
        var path = parts.percentEncodedPath.split(separator: "/").map(String.init)
        switch parts.host?.lowercased() {
        case "open.spotify.com":
            // "intl-de" only picks the page's language.
            if path.first?.hasPrefix("intl-") == true { path.removeFirst() }
            guard path.count == 2, Self.spotifyKinds.contains(path[0]), Self.isID(path[1]), path[1].count == 22,
                  let page = URL(string: "https://open.spotify.com/\(path[0])/\(path[1])"),
                  let app = URL(string: "spotify:\(path[0]):\(path[1])") else { return nil }
            service = .spotify
            item = path[1]
            url = page
            appURL = app
        case "music.apple.com":
            // us/album/a-name/310730204, where the country and the name can be missing. Without
            // a digit it's only the name, from a link that was cut short.
            let kindAt = path.first?.count == 2 ? 1 : 0
            guard path.count > kindAt + 1, path.count <= kindAt + 3, Self.appleKinds.contains(path[kindAt]),
                  let last = path.last, Self.isID(last), last.contains(where: \.isNumber) else { return nil }
            // One song on an album's page.
            let song = parts.queryItems?.first { $0.name == "i" }?.value.flatMap { Self.isID($0) ? $0 : nil }
            let rest = "music.apple.com/" + path.joined(separator: "/") + (song.map { "?i=\($0)" } ?? "")
            guard let page = URL(string: "https://" + rest), let app = URL(string: "music://" + rest) else { return nil }
            service = .appleMusic
            item = song ?? last
            url = page
            appURL = app
        default:
            return nil
        }
    }

    /// Letters, digits, and the "." and "-" of Apple's playlists ("pl.u-76oNlqGuv8o").
    private static func isID(_ text: String) -> Bool {
        !text.isEmpty && text.count <= 80 && text.unicodeScalars.allSatisfy {
            ($0.isASCII && CharacterSet.alphanumerics.contains($0)) || $0 == "." || $0 == "-"
        }
    }

    /// More than this in one reply is a list to read, not a stack of cards.
    static let most = 5

    /// The music links in a reply, in order, each once. Code blocks are left out.
    public static func find(in reply: String) -> [MusicLink] {
        // Nearly every reply ends here.
        guard reply.contains("open.spotify.com/") || reply.contains("music.apple.com/") else { return [] }
        var found: [MusicLink] = []
        for text in texts(in: reply) {
            var rest = Substring(text)
            while let start = rest.range(of: "https://") {
                let end = rest[start.upperBound...].firstIndex { $0.isWhitespace || "()[]<>\"'`*|".contains($0) } ?? rest.endIndex
                var link = String(rest[start.lowerBound..<end])
                while let last = link.last, ".,;:!?_".contains(last) { link.removeLast() }
                rest = rest[end...]
                if let music = URL(string: link).flatMap(MusicLink.init), !found.contains(where: { $0.item == music.item }) {
                    found.append(music)
                    if found.count == most { return found }
                }
            }
        }
        return found
    }

    private static func texts(in reply: String) -> [String] {
        Markdown.blocks(reply).flatMap { block -> [String] in
            switch block {
            case .heading(_, let text), .paragraph(let text), .quote(let text): return [text]
            case .list(let items): return items.map(\.text)
            case .table(let header, let rows, _): return header + rows.flatMap { $0 }
            case .code, .rule: return []
            }
        }
    }

    /// The title for the card from the title its page gave, or nil when that page isn't this
    /// link's: a song that's gone sends you to the service's front page.
    public func title(from given: String?, page: URL?) -> String? {
        guard let page, let landed = MusicLink(page), landed.service == service, landed.item == item else { return nil }
        // Apple's titles start with a mark that shows as nothing.
        let marks = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "\u{200E}\u{200F}"))
        var title = (given ?? "").trimmingCharacters(in: marks)
        for ending in [" on Apple Music", " - Apple Music", " | Spotify"] where title.hasSuffix(ending) {
            title = String(title.dropLast(ending.count)).trimmingCharacters(in: marks)
        }
        let nameless = ["", "spotify", "apple music", "spotify \u{2013} web player", "spotify - web player", "apple music - web player"]
        return nameless.contains(title.lowercased()) ? nil : title
    }
}
