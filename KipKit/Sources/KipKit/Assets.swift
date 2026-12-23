import Foundation

/// What `?kind=` asks `GET /v1/conversations/{id}/assets` for.
public enum AssetQueryKind: String, Sendable, CaseIterable {
    case image, pdf, file, link
}

/// A picture, PDF, page, video or other file shared in a conversation, for the inspector's
/// Media & Files: one item of `media_and_files` from `GET /v1/conversations/{id}/assets`, or
/// found in the conversation on this device when your Mac is too old to list them
/// (`AssetExtractor`).
public struct ConversationAsset: Identifiable, Hashable, Sendable, Decodable {
    public enum Kind: Hashable, Sendable {
        case image, pdf, file
        /// A kind this Kip doesn't know yet.
        case other(String)

        public init(raw: String) {
            switch raw.lowercased() {
            case "image": self = .image
            case "pdf": self = .pdf
            case "file": self = .file
            default: self = .other(raw)
            }
        }

        public var rawValue: String {
            switch self {
            case .image: return "image"
            case .pdf: return "pdf"
            case .file: return "file"
            case .other(let raw): return raw
            }
        }
    }

    public enum Source: Hashable, Sendable {
        /// You sent it.
        case upload
        /// The agent made it, or sent it to you.
        case generated
        /// It's in the project folder on your Mac.
        case workspace
        /// A source this Kip doesn't know yet.
        case other(String)

        public init(raw: String) {
            switch raw.lowercased() {
            case "upload": self = .upload
            case "generated": self = .generated
            case "workspace": self = .workspace
            default: self = .other(raw)
            }
        }

        public var rawValue: String {
            switch self {
            case .upload: return "upload"
            case .generated: return "generated"
            case .workspace: return "workspace"
            case .other(let raw): return raw
            }
        }
    }

    /// How the inspector groups it, in the order the groups show.
    public enum Category: String, CaseIterable, Sendable {
        case image, video, pdf, page, file
    }

    public var id: String
    public var kind: Kind
    public var source: Source
    /// "receipt.png"
    public var name: String
    public var mimeType: String?
    public var sizeBytes: Int?
    /// From the project folder: `.kip/uploads/receipt.png`.
    public var relativePath: String?
    /// Where it is on your Mac's disk.
    public var absolutePath: String?
    /// Where your Mac serves it: `/v1/conversations/{id}/attachments/{att}`.
    public var url: String?
    public var messageID: String?
    public var runID: String?
    public var createdAt: Date?
    /// The card it came from, when Kip found it in what the agent showed you. Local only.
    public var preview: AgentPreview?

    enum CodingKeys: String, CodingKey {
        case id, kind, source, name, url
        case mimeType = "mime_type"
        case sizeBytes = "size_bytes"
        case relativePath = "relative_path"
        case absolutePath = "absolute_path"
        case messageID = "message_id"
        case runID = "run_id"
        case createdAt = "created_at"
    }

    public init(id: String, kind: Kind, source: Source, name: String, mimeType: String? = nil, sizeBytes: Int? = nil,
                relativePath: String? = nil, absolutePath: String? = nil, url: String? = nil, messageID: String? = nil,
                runID: String? = nil, createdAt: Date? = nil, preview: AgentPreview? = nil) {
        self.id = id
        self.kind = kind
        self.source = source
        self.name = name
        self.mimeType = mimeType
        self.sizeBytes = sizeBytes
        self.relativePath = relativePath
        self.absolutePath = absolutePath
        self.url = url
        self.messageID = messageID
        self.runID = runID
        self.createdAt = createdAt
        self.preview = preview
    }

    /// Only `id` is required; anything else missing or of an unexpected type is left out, so a
    /// newer Mac's item still shows.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        func text(_ key: CodingKeys) -> String? {
            guard let value = try? c.decodeIfPresent(String.self, forKey: key) else { return nil }
            let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        }
        mimeType = text(.mimeType)
        relativePath = text(.relativePath)
        absolutePath = text(.absolutePath)
        url = text(.url)
        messageID = text(.messageID)
        runID = text(.runID)
        sizeBytes = try? c.decodeIfPresent(Int.self, forKey: .sizeBytes)
        createdAt = Timestamp.date(text(.createdAt))
        source = Source(raw: text(.source) ?? "")
        name = text(.name)
            ?? relativePath?.split(separator: "/").last.map(String.init)
            ?? absolutePath?.split(separator: "/").last.map(String.init)
            ?? ""
        if let raw = text(.kind) {
            kind = Kind(raw: raw)
        } else {
            // No kind: what the type says.
            let mime = mimeType?.lowercased() ?? ""
            kind = mime.hasPrefix("image/") ? .image : mime == "application/pdf" ? .pdf : .file
        }
        preview = nil
    }

    // MARK: What it is

    /// "png", from its name or path.
    public var fileExtension: String {
        let fromName = (name as NSString).pathExtension.lowercased()
        if !fromName.isEmpty { return fromName }
        return ((relativePath ?? absolutePath ?? "") as NSString).pathExtension.lowercased()
    }

    private var mediaType: String { HTMLContent.mediaType(of: mimeType ?? "") }

    static let imageExtensions: Set<String> = ["png", "jpg", "jpeg", "gif", "heic", "heif", "webp", "tif", "tiff", "bmp", "svg"]
    static let videoExtensions: Set<String> = ["mp4", "mov", "m4v", "webm", "mkv", "avi", "3gp"]

    /// A web page Kip opens in its own viewer: by its type, or a generic type and a `.html` name.
    public var isHTMLPage: Bool {
        if preview?.kind == .page { return true }
        if let preview, preview.kind != .file { return false }
        if HTMLContent.isHTML(mime: mimeType ?? "", filename: name) { return true }
        if let relativePath, HTMLContent.isHTML(mime: mimeType ?? "", filename: relativePath) { return true }
        return false
    }

    public var isVideo: Bool {
        if let preview { return preview.kind == .video }
        if isHTMLPage { return false }
        if mediaType.hasPrefix("video/") { return true }
        return (mimeType == nil || HTMLContent.isGenericMIME(mediaType)) && Self.videoExtensions.contains(fileExtension)
    }

    public var isImage: Bool {
        if let preview { return preview.kind == .image }
        if isHTMLPage || isVideo { return false }
        if kind == .image || mediaType.hasPrefix("image/") { return true }
        return (mimeType == nil || HTMLContent.isGenericMIME(mediaType)) && Self.imageExtensions.contains(fileExtension)
    }

    public var isPDF: Bool {
        if let preview { return preview.kind == .pdf }
        if isHTMLPage || isVideo || isImage { return false }
        return kind == .pdf || mediaType == "application/pdf" || fileExtension == "pdf"
    }

    public var category: Category {
        if isHTMLPage { return .page }
        if isVideo { return .video }
        if isImage { return .image }
        if isPDF { return .pdf }
        return .file
    }

    /// The name to show; one with no name still reads as something.
    public var displayName: String {
        if !name.isEmpty { return name }
        switch category {
        case .image: return String(localized: "Picture")
        case .video: return String(localized: "Video")
        case .pdf: return String(localized: "PDF Document")
        case .page: return String(localized: "Web Page")
        case .file: return String(localized: "File")
        }
    }

    /// "2.4 MB", when your Mac said.
    public var sizeText: String? {
        sizeBytes.map { ByteCountFormatter.string(fromByteCount: Int64($0), countStyle: .file) }
    }

    // MARK: Where it is

    /// The attachment id in `url` (`/v1/conversations/{id}/attachments/{att}`), for a photo or
    /// file sent in the conversation.
    public var attachmentID: String? {
        if let preview, case .attachment(_, let attachmentID, _, _) = preview.source { return attachmentID }
        guard let url, let path = URLComponents(string: url)?.path else { return nil }
        let parts = path.split(separator: "/").map(String.init)
        guard let i = parts.lastIndex(of: "attachments"), i + 1 < parts.count,
              parts[..<i].contains("conversations") else { return nil }
        return (try? AgentClient.segment(parts[i + 1]))
    }

    /// As a photo, video or file in the conversation, to fetch with `attachmentData`.
    public var attachment: Attachment? {
        guard let attachmentID else { return nil }
        let attachmentKind: Attachment.Kind = isImage ? .image : isVideo ? .video : .file
        let type = mimeType ?? (isHTMLPage ? "text/html" : "application/octet-stream")
        return Attachment(id: attachmentID, name: name, type: type, size: sizeBytes ?? 0, kind: attachmentKind,
                          path: relativePath)
    }

    /// Where it is in the project folder, when Kip may open it from there: not in a hidden
    /// folder like `.kip/uploads`, and nothing that climbs out.
    public var projectPath: String? {
        if let preview, preview.source == .project { return preview.path }
        if let path = Attachment.projectPath(relativePath) { return path }
        if let url, let c = URLComponents(string: url), c.path.hasPrefix("/v1/files/") {
            return Attachment.projectPath(String(c.path.dropFirst("/v1/files/".count)))
        }
        return nil
    }

    /// Whose folder `projectPath` is in, for an item listed in `conv`: that conversation's own,
    /// unless the Mac or its card says it's the shared one (nil).
    func folder(in conv: String) -> String? {
        if let preview { return preview.conv }
        if let url, let path = URLComponents(string: url)?.path, path.hasPrefix("/v1/files/") { return nil }
        return conv
    }

    /// The key its small picture is kept under in `ChatStore.thumbnails`. A file's `id` comes from
    /// its path, so it's the same in every conversation with a file there, and stays the same
    /// when the file changes.
    public func thumbnailKey(in conv: String) -> String {
        if let attachmentID { return attachmentID }
        return [folder(in: conv) ?? "", id, createdAt.map { "\($0.timeIntervalSince1970)" } ?? ""].joined(separator: "|")
    }

    /// A page to open in Kip's viewer, or nil for anything that isn't a web page or that Kip
    /// can't reach.
    public func asAgentPreview(in conv: String) -> AgentPreview? {
        if let preview { return preview.kind == .page ? preview : nil }
        guard isHTMLPage else { return nil }
        if let attachment {
            var page = attachment.asAgentPreview(in: conv, run: runID)
            page.date = createdAt
            return page
        }
        if let path = projectPath {
            let fileName = path.split(separator: "/").last.map(String.init) ?? path
            return AgentPreview(id: AttachmentNames.clean("asset-\(id)", fallback: "asset-page"), run: runID, path: path,
                                conv: folder(in: conv), title: name.isEmpty ? fileName : name, kind: .page, date: createdAt)
        }
        return nil
    }
}

/// A link shared in a conversation, by you, the agent or a tool: one item of `links` from
/// `GET /v1/conversations/{id}/assets`, or found in the conversation's messages.
public struct ConversationLink: Identifiable, Hashable, Sendable, Decodable {
    public enum Sender: Hashable, Sendable {
        case user, assistant, tool
        /// A sender this Kip doesn't know yet.
        case other(String)

        public init(raw: String) {
            switch raw.lowercased() {
            case "user": self = .user
            case "assistant": self = .assistant
            case "tool": self = .tool
            default: self = .other(raw)
            }
        }

        public var rawValue: String {
            switch self {
            case .user: return "user"
            case .assistant: return "assistant"
            case .tool: return "tool"
            case .other(let raw): return raw
            }
        }
    }

    public var id: String
    public var url: String
    /// "github.com"
    public var domain: String
    /// From a Markdown link, `[title](url)`. Kip never fetches one.
    public var title: String?
    public var sender: Sender
    public var messageID: String?
    public var runID: String?
    public var createdAt: Date?

    enum CodingKeys: String, CodingKey {
        case id, url, domain, title, sender
        case messageID = "message_id"
        case runID = "run_id"
        case createdAt = "created_at"
    }

    public init(id: String, url: String, domain: String? = nil, title: String? = nil, sender: Sender,
                messageID: String? = nil, runID: String? = nil, createdAt: Date? = nil) {
        self.id = id
        self.url = url
        self.domain = domain ?? LinkNormalizer.domain(of: url)
        let title = title?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.title = title?.isEmpty == false ? title : nil
        self.sender = sender
        self.messageID = messageID
        self.runID = runID
        self.createdAt = createdAt
    }

    /// `url` is required; an item without an `id` goes by its address.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func text(_ key: CodingKeys) -> String? {
            guard let value = try? c.decodeIfPresent(String.self, forKey: key) else { return nil }
            let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        }
        guard let url = text(.url) else {
            throw DecodingError.keyNotFound(CodingKeys.url, .init(codingPath: c.codingPath, debugDescription: "No url"))
        }
        self.init(id: text(.id) ?? url, url: url, domain: text(.domain)?.lowercased(), title: text(.title),
                  sender: Sender(raw: text(.sender) ?? ""), messageID: text(.messageID), runID: text(.runID),
                  createdAt: Timestamp.date(text(.createdAt)))
    }

    /// The address to open: only `http` and `https`.
    public var destination: URL? {
        guard let url = URL(string: url), let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https" else { return nil }
        return url
    }

    /// The same address however it was written: see `LinkNormalizer.key(for:)`.
    public var normalizedURL: String { LinkNormalizer.key(for: url) }

    /// Its path, made easy to read: "shipyard-media/kip/pull/31"; the domain for a home page.
    public var displayPath: String {
        guard let c = URLComponents(string: url) else { return domain }
        let path = (c.path.removingPercentEncoding ?? c.path).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        return path.isEmpty ? (domain.isEmpty ? url : domain) : path
    }

    /// The title from the message, or the path.
    public var displayTitle: String { title ?? displayPath }
}

/// What `GET /v1/conversations/{id}/assets` answers: media and files, and links, newest first.
public struct ConversationAssets: Hashable, Sendable, Decodable {
    public var conversationID: String?
    public var mediaAndFiles: [ConversationAsset]
    public var links: [ConversationLink]

    enum CodingKeys: String, CodingKey {
        case conversationID = "conversation_id"
        case mediaAndFiles = "media_and_files"
        case links
    }

    public init(conversationID: String? = nil, mediaAndFiles: [ConversationAsset] = [], links: [ConversationLink] = []) {
        self.conversationID = conversationID
        self.mediaAndFiles = mediaAndFiles
        self.links = links
    }

    /// One item that doesn't decode is left out, never the whole list.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        conversationID = try? c.decodeIfPresent(String.self, forKey: .conversationID)
        let files = try? c.decodeIfPresent([Lenient<ConversationAsset>].self, forKey: .mediaAndFiles)
        mediaAndFiles = files?.compactMap(\.value) ?? []
        let links = try? c.decodeIfPresent([Lenient<ConversationLink>].self, forKey: .links)
        self.links = links?.compactMap(\.value) ?? []
    }

    public var isEmpty: Bool { mediaAndFiles.isEmpty && links.isEmpty }

    /// Adds what's new: a file with the same `id`, or a link with the same `id` or address
    /// (`LinkNormalizer`), is replaced by the newer one, which keeps the older's title when it
    /// has none. Newest first afterwards.
    public mutating func merge(files: [ConversationAsset], links added: [ConversationLink]) {
        if !files.isEmpty {
            var incoming: [ConversationAsset] = []
            for file in files where !incoming.contains(where: { $0.id == file.id }) {
                incoming.append(file)
            }
            let ids = Set(incoming.map(\.id))
            mediaAndFiles = Self.newestFirst(incoming + mediaAndFiles.filter { !ids.contains($0.id) }, date: \.createdAt)
        }
        if !added.isEmpty {
            var list = links
            var incoming: [ConversationLink] = []
            for var link in added {
                let id = link.id
                let key = link.normalizedURL
                let same: (ConversationLink) -> Bool = { $0.id == id || $0.normalizedURL == key }
                if link.title == nil {
                    link.title = (incoming.filter(same) + list.filter(same)).lazy.compactMap(\.title).first
                }
                incoming.removeAll(where: same)
                list.removeAll(where: same)
                incoming.append(link)
            }
            links = Self.newestFirst(incoming + list, date: \.createdAt)
        }
    }

    public mutating func merge(_ other: ConversationAssets) {
        merge(files: other.mediaAndFiles, links: other.links)
    }

    /// Newest first; items with the same time (or none) keep their order.
    static func newestFirst<T>(_ items: [T], date: (T) -> Date?) -> [T] {
        items.enumerated().sorted { a, b in
            let da = date(a.element) ?? .distantPast
            let db = date(b.element) ?? .distantPast
            return da != db ? da > db : a.offset < b.offset
        }.map(\.element)
    }
}

/// Telling whether two addresses are the same link.
public enum LinkNormalizer {
    /// The address without its `#fragment` or trailing `/`, with its scheme and host in lower
    /// case: `HTTPS://GitHub.com/kip/#readme` and `https://github.com/kip` are the same link.
    public static func key(for url: String) -> String {
        let trimmed = url.trimmingCharacters(in: .whitespacesAndNewlines)
        guard var c = URLComponents(string: trimmed), let host = c.percentEncodedHost, !host.isEmpty else {
            var plain = trimmed
            if let hash = plain.firstIndex(of: "#") { plain = String(plain[..<hash]) }
            while plain.hasSuffix("/") { plain.removeLast() }
            return plain
        }
        c.fragment = nil
        c.scheme = c.scheme?.lowercased()
        c.percentEncodedHost = host.lowercased()
        var path = c.percentEncodedPath
        while path.hasSuffix("/") { path.removeLast() }
        c.percentEncodedPath = path
        return c.string ?? trimmed
    }

    /// "github.com" for `https://www.GitHub.com/kip`.
    public static func domain(of url: String) -> String {
        guard let host = URLComponents(string: url.trimmingCharacters(in: .whitespacesAndNewlines))?.host?.lowercased()
        else { return "" }
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }
}

/// Media, files and links found in a conversation on this device, for a Mac too old to list
/// them: photos and files sent either way, what the agent showed you, and `http`/`https`
/// links in what you and the agent wrote (not in code). Titles come only from Markdown links;
/// nothing is fetched.
public enum AssetExtractor {
    /// A link in a message, with its title when it was written `[title](url)`.
    public struct FoundLink: Hashable, Sendable {
        public var url: String
        public var title: String?

        public init(url: String, title: String? = nil) {
            self.url = url
            self.title = title
        }
    }

    public static func assets(in conv: String, messages: [ChatMessage], previews: [AgentPreview]) -> ConversationAssets {
        var files: [Placed<ConversationAsset>] = []
        var foundLinks: [Placed<ConversationLink>] = []
        var fileIDs = Set<String>()
        var paths = Set<String>()
        var lastIndexOfRun: [String: Int] = [:]
        var dateOfRun: [String: Date] = [:]

        for (i, message) in messages.enumerated() {
            if let run = message.run {
                lastIndexOfRun[run] = i
                if let date = message.date { dateOfRun[run] = date }
            }
            // A reply still arriving may end partway through a link; a message that didn't
            // reach your Mac isn't in the conversation.
            if message.status == .streaming { continue }
            if case .failed = message.status { continue }
            for (j, attachment) in message.attachments.enumerated()
            where !attachment.isLocal && fileIDs.insert(attachment.id).inserted {
                if let path = attachment.path { paths.insert(path) }
                files.append(Placed(item: asset(for: attachment, in: conv, message: message), order: place(i, j)))
            }
            guard hasWords(message), message.text.contains("://") else { continue }
            let sender: ConversationLink.Sender = message.role == .user ? .user : .assistant
            for (j, found) in links(in: message.text).enumerated() {
                let link = ConversationLink(id: "link-" + stableHash(LinkNormalizer.key(for: found.url)), url: found.url,
                                            title: found.title, sender: sender, messageID: message.id, runID: message.run,
                                            createdAt: message.date)
                foundLinks.append(Placed(item: link, order: place(i, j)))
            }
        }

        for preview in previews {
            if case .attachment(_, let attachmentID, _, _) = preview.source, fileIDs.contains(attachmentID) { continue }
            if paths.contains(preview.path) { continue }
            let id = "preview-\(preview.id)"
            guard fileIDs.insert(id).inserted else { continue }
            paths.insert(preview.path)
            // Just after its run's last message: newer than what that message holds.
            let order = (preview.run.flatMap { lastIndexOfRun[$0] }.map(Double.init) ?? Double(messages.count)) * 1000 + 999.5
            let date = preview.date ?? preview.run.flatMap { dateOfRun[$0] }
            let asset = ConversationAsset(id: id, kind: kind(of: preview), source: .generated, name: preview.fileName,
                                          mimeType: preview.kind == .page ? "text/html" : nil, relativePath: preview.path,
                                          messageID: nil, runID: preview.run, createdAt: date, preview: preview)
            files.append(Placed(item: asset, order: order))
        }

        let sortedFiles = newestFirst(files, date: \.createdAt).map(\.item)
        // One row per address: the newest time it was shared, with a title from any time.
        var links: [ConversationLink] = []
        var index: [String: Int] = [:]
        for placed in newestFirst(foundLinks, date: \.createdAt) {
            let link = placed.item
            let key = link.normalizedURL
            if let i = index[key] {
                if links[i].title == nil { links[i].title = link.title }
                continue
            }
            index[key] = links.count
            links.append(link)
        }
        return ConversationAssets(conversationID: conv, mediaAndFiles: sortedFiles, links: links)
    }

    /// Where the `j`th thing in the `i`th message goes: later messages count as newer, and
    /// within one message things keep the order they're written in.
    private static func place(_ i: Int, _ j: Int) -> Double {
        Double(i) * 1000 + Double(999 - min(j, 999))
    }

    /// Something found, and where: see `place(_:_:)`.
    private struct Placed<T> {
        var item: T
        var order: Double
    }

    /// Newest first by date (none counts as oldest), then later in the conversation first.
    private static func newestFirst<T>(_ items: [Placed<T>], date: (T) -> Date?) -> [Placed<T>] {
        items.sorted { a, b in
            let da = date(a.item) ?? .distantPast
            let db = date(b.item) ?? .distantPast
            return da != db ? da > db : a.order > b.order
        }
    }

    /// Rows with words someone wrote: messages, notes, questions and answers.
    private static func hasWords(_ message: ChatMessage) -> Bool {
        switch message.kind {
        case .message, .note, .question, .answer: return true
        case .record, .schedule, .reminder, .stopped: return false
        }
    }

    static func asset(for attachment: Attachment, in conv: String, message: ChatMessage) -> ConversationAsset {
        let mime = HTMLContent.mediaType(of: attachment.type)
        let kind: ConversationAsset.Kind
        if attachment.isImage {
            kind = .image
        } else if mime == "application/pdf" || (attachment.name as NSString).pathExtension.lowercased() == "pdf" {
            kind = .pdf
        } else {
            kind = .file
        }
        return ConversationAsset(
            id: attachment.id, kind: kind, source: message.role == .user ? .upload : .generated,
            name: attachment.displayName, mimeType: attachment.type, sizeBytes: attachment.size,
            relativePath: attachment.path, url: "/v1/conversations/\(conv)/attachments/\(attachment.id)",
            messageID: message.id, runID: message.run, createdAt: message.date
        )
    }

    private static func kind(of preview: AgentPreview) -> ConversationAsset.Kind {
        switch preview.kind {
        case .image: return .image
        case .pdf: return .pdf
        default: return .file
        }
    }

    /// A short id that's the same for the same address every time.
    static func stableHash(_ text: String) -> String {
        let hash = text.utf8.reduce(UInt64(14695981039346656037)) { ($0 ^ UInt64($1)) &* 1099511628211 }
        return String(hash, radix: 16)
    }

    // MARK: Links in text

    /// `http` and `https` links in a message, in the order they appear: Markdown links
    /// `[title](url)` with their titles, and bare addresses without the punctuation after them
    /// (a full stop, or a `)` that closes the sentence's own bracket). Code blocks and code
    /// spans are skipped.
    public static func links(in text: String) -> [FoundLink] {
        guard text.contains("://") else { return [] }
        let masked = NSMutableString(string: withoutCode(text))
        var found: [(location: Int, link: FoundLink)] = []

        for match in markdownLink.matches(in: masked as String, range: NSRange(location: 0, length: masked.length)) {
            let label = masked.substring(with: match.range(at: 1))
            let raw = masked.substring(with: match.range(at: 2))
            if let url = cleaned(raw, trimmingPunctuation: false) {
                let title = plainTitle(label)
                found.append((match.range.location, FoundLink(url: url, title: title == url ? nil : title)))
            }
            masked.replaceCharacters(in: match.range, with: String(repeating: " ", count: match.range.length))
        }

        for match in bareURL.matches(in: masked as String, range: NSRange(location: 0, length: masked.length)) {
            if let url = cleaned(masked.substring(with: match.range), trimmingPunctuation: true) {
                found.append((match.range.location, FoundLink(url: url)))
            }
        }
        return found.sorted { $0.location < $1.location }.map(\.link)
    }

    /// `[label](https://…)` or `![alt](https://…)`, with an optional `"title"`. The address may
    /// hold one level of brackets, as Wikipedia's do.
    private static let markdownLink = try! NSRegularExpression(
        pattern: #"!?\[([^\]\n]*)\]\(\s*<?((?i:https?)://[^\s()<>]*(?:\([^\s()<>]*\)[^\s()<>]*)*)>?(?:\s+"[^"\n]*")?\s*\)"#
    )

    private static let bareURL = try! NSRegularExpression(pattern: #"(?i)\bhttps?://[^\s<>"'`]+"#)

    /// Code blocks (``` or ~~~ fences, until the closing fence or the end) and `code spans`
    /// turned to blanks, keeping every other character where it was.
    static func withoutCode(_ text: String) -> String {
        var lines: [String] = []
        var fence: (char: Character, count: Int)?
        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            let trimmed = line.drop { $0 == " " }
            let indent = line.count - trimmed.count
            let marker = trimmed.first.flatMap { $0 == "`" || $0 == "~" ? $0 : nil }
            let run = marker.map { m in trimmed.prefix { $0 == m }.count } ?? 0
            if let open = fence {
                // A closing fence: the same character, at least as many, nothing after.
                if marker == open.char, run >= open.count, indent < 4,
                   trimmed.dropFirst(run).allSatisfy(\.isWhitespace) {
                    fence = nil
                }
                lines.append("")
            } else if let marker, run >= 3, indent < 4 {
                fence = (marker, run)
                lines.append("")
            } else {
                lines.append(String(line))
            }
        }
        let joined = lines.joined(separator: "\n")
        let spans = NSMutableString(string: joined)
        for match in codeSpan.matches(in: joined, range: NSRange(location: 0, length: spans.length)).reversed() {
            spans.replaceCharacters(in: match.range, with: String(repeating: " ", count: match.range.length))
        }
        return spans as String
    }

    private static let codeSpan = try! NSRegularExpression(pattern: #"(`+)[^\n]*?\1"#)

    /// The address, or nil when it isn't one. Bare addresses lose the punctuation after them:
    /// `.,;:!?*_~'"`, and a `)`, `]` or `}` the address didn't open.
    static func cleaned(_ raw: String, trimmingPunctuation: Bool) -> String? {
        var url = raw
        if trimmingPunctuation {
            let trailing: Set<Character> = [".", ",", ";", ":", "!", "?", "*", "_", "~", "'", "\"", "\u{2019}", "\u{201D}"]
            let pairs: [Character: Character] = [")": "(", "]": "[", "}": "{"]
            while let last = url.last {
                if trailing.contains(last) {
                    url.removeLast()
                } else if let open = pairs[last], url.filter({ $0 == open }).count < url.filter({ $0 == last }).count {
                    url.removeLast()
                } else {
                    break
                }
            }
        }
        guard let c = URLComponents(string: url), let scheme = c.scheme?.lowercased(),
              scheme == "http" || scheme == "https", let host = c.host, !host.isEmpty else { return nil }
        return url
    }

    /// A Markdown link's label as plain words: `**Docs**` reads "Docs".
    private static func plainTitle(_ label: String) -> String? {
        let plain = label.replacingOccurrences(of: "**", with: "")
            .replacingOccurrences(of: "__", with: "")
            .replacingOccurrences(of: "`", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return plain.isEmpty ? nil : plain
    }
}

/// The inspector's search: every word typed has to be in a file's name, type, kind, source or
/// path, or a link's title, domain, address or sender.
public enum InspectorSearch {
    public static func filter(_ assets: ConversationAssets, query: String) -> ConversationAssets {
        let words = terms(query)
        guard !words.isEmpty else { return assets }
        return ConversationAssets(conversationID: assets.conversationID,
                                  mediaAndFiles: assets.mediaAndFiles.filter { matches($0, words: words) },
                                  links: assets.links.filter { matches($0, words: words) })
    }

    public static func matches(_ asset: ConversationAsset, query: String) -> Bool {
        matches(asset, words: terms(query))
    }

    public static func matches(_ link: ConversationLink, query: String) -> Bool {
        matches(link, words: terms(query))
    }

    static func terms(_ query: String) -> [String] {
        query.split(whereSeparator: \.isWhitespace).map(String.init)
    }

    private static func matches(_ asset: ConversationAsset, words: [String]) -> Bool {
        var fields = [asset.displayName, asset.mimeType ?? "", asset.kind.rawValue, asset.source.rawValue,
                      asset.category.rawValue, asset.relativePath ?? "", asset.fileExtension]
        switch asset.category {
        case .page: fields += ["html", "web page"]
        case .image: fields += ["photo", "picture"]
        case .video: fields += ["movie"]
        case .pdf: fields += ["document"]
        case .file: break
        }
        return words.allSatisfy { word in fields.contains { contains($0, word) } }
    }

    private static func matches(_ link: ConversationLink, words: [String]) -> Bool {
        let fields = [link.title ?? "", link.domain, link.url, link.sender.rawValue]
        return words.allSatisfy { word in fields.contains { contains($0, word) } }
    }

    private static func contains(_ field: String, _ word: String) -> Bool {
        field.range(of: word, options: [.caseInsensitive, .diacriticInsensitive]) != nil
    }
}
