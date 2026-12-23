import Foundation

/// Something Kip made in any conversation, for the Made tab (kip#162): a page or file it showed,
/// or one it sent.
public struct MadeThing: Decodable, Identifiable, Hashable, Sendable {
    public enum Content: Hashable, Sendable {
        case preview(AgentPreview)
        case file(Attachment)
    }

    public var conv: String
    /// The conversation's name when the list was read.
    public var conversationTitle: String?
    public var date: Date?
    public var content: Content

    public init(conv: String, conversationTitle: String? = nil, date: Date? = nil, content: Content) {
        self.conv = conv
        self.conversationTitle = conversationTitle
        self.date = date
        self.content = content
    }

    enum CodingKeys: String, CodingKey { case conv, title, run, ts, preview, attachment }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        conv = try c.decode(String.self, forKey: .conv)
        conversationTitle = try? c.decodeIfPresent(String.self, forKey: .title)
        date = Timestamp.date(try? c.decodeIfPresent(String.self, forKey: .ts))
        let run = try? c.decodeIfPresent(String.self, forKey: .run)
        if var preview = try? c.decodeIfPresent(AgentPreview.self, forKey: .preview) {
            if preview.run == nil { preview.run = run }
            content = .preview(preview)
        } else {
            let file = try c.decode(Attachment.self, forKey: .attachment)
            content = file.isHTMLPage ? .preview(file.asAgentPreview(in: conv, run: run)) : .file(file)
        }
    }

    /// The same page changed five times is one thing: it keeps its id, so it moves to the front
    /// instead of being there twice.
    public var id: String {
        switch content {
        case .preview(let preview): return "\(preview.conv ?? conv)/\(preview.path)"
        case .file(let file): return "\(conv)#\(file.id)"
        }
    }

    public var title: String {
        switch content {
        case .preview(let preview): return preview.title
        case .file(let file): return file.name
        }
    }

    /// SF Symbol for when there's no picture.
    public var symbol: String {
        switch content {
        case .preview(let preview): return preview.symbol
        case .file(let file): return file.isImage ? "photo" : file.isVideo ? "film" : "doc"
        }
    }

    /// What it is, in a word: "Web page".
    public var kindName: String {
        switch content {
        case .preview(let preview): return preview.kindName
        case .file(let file):
            if file.isImage { return String(localized: "Picture") }
            return file.isVideo ? String(localized: "Video") : String(localized: "File")
        }
    }

    /// Whether its name, or its conversation's, has the words.
    public func matches(_ words: String) -> Bool {
        title.localizedStandardContains(words) || conversationTitle?.localizedStandardContains(words) == true
    }
}

/// One page of `GET /v1/made`.
public struct MadePage: Decodable, Sendable {
    public var items: [MadeThing]
    /// What to ask for the page after this one. nil: this is the last.
    public var next: String?

    public init(items: [MadeThing], next: String? = nil) {
        self.items = items
        self.next = next
    }

    enum CodingKeys: String, CodingKey { case items, next }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        items = try c.decode([Lenient<MadeThing>].self, forKey: .items).compactMap(\.value)
        next = try c.decodeIfPresent(String.self, forKey: .next)
    }
}
