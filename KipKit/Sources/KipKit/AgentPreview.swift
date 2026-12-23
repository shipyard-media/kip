import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Something the agent made and put in front of you: a web page, a picture, a PDF, a document.
/// It lives in the agent's project folder on your Mac; Kip opens it from there, on the Mac,
/// iPhone and iPad alike, over the same private connection as the conversation.
public struct AgentPreview: Identifiable, Hashable, Sendable, Codable {
    public enum Kind: String, Hashable, Sendable, Codable {
        case page, image, pdf, video, audio, text, file

        init(lenient raw: String?) {
            self = raw.flatMap(Kind.init(rawValue:)) ?? .file
        }
    }

    public enum Source: Hashable, Sendable, Codable {
        case project
        case attachment(conversationID: String, attachmentID: String, filename: String, projectPath: String?)
    }

    public var id: String
    public var run: String?
    /// From the project folder: `demo/index.html`.
    public var path: String
    /// The conversation whose folder `path` is in. Every conversation has a folder of its own, so
    /// two can each have an `index.html`. nil: the shared folder, all an older Mac has.
    public var conv: String?
    public var title: String
    public var kind: Kind
    /// Kip on the Mac opened it before it was shown.
    public var checked: Bool
    /// When checked: whether it finished loading.
    public var loaded: Bool?
    /// When checked: what the page complained about, in its own words.
    public var errors: [String]
    /// The Mac took a picture of it while checking.
    public var hasPicture: Bool
    public var date: Date?
    public var source: Source

    enum CodingKeys: String, CodingKey {
        case id, run, path, title, kind, checked, loaded, errors, image, ts, source, url
    }

    public init(id: String, run: String? = nil, path: String, conv: String? = nil, title: String, kind: Kind, checked: Bool = false,
                loaded: Bool? = nil, errors: [String] = [], hasPicture: Bool = false, date: Date? = nil,
                source: Source = .project) {
        self.id = id
        self.run = run
        self.path = path
        self.conv = conv
        self.title = title
        self.kind = kind
        self.checked = checked
        self.loaded = loaded
        self.errors = errors
        self.hasPicture = hasPicture
        self.date = date
        self.source = source
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        run = try c.decodeIfPresent(String.self, forKey: .run)
        path = try c.decode(String.self, forKey: .path)
        conv = ProjectAddress.conversation(in: (try? c.decodeIfPresent(String.self, forKey: .url)) ?? nil)
        let name = path.split(separator: "/").last.map(String.init) ?? path
        let title = try c.decodeIfPresent(String.self, forKey: .title)?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.title = (title?.isEmpty ?? true) ? name : title!
        kind = Kind(lenient: try c.decodeIfPresent(String.self, forKey: .kind))
        checked = try c.decodeIfPresent(Bool.self, forKey: .checked) ?? false
        loaded = try c.decodeIfPresent(Bool.self, forKey: .loaded)
        errors = try c.decodeIfPresent([String].self, forKey: .errors) ?? []
        hasPicture = try c.decodeIfPresent(Bool.self, forKey: .image) ?? false
        date = Timestamp.date(try c.decodeIfPresent(String.self, forKey: .ts))
        source = (try? c.decodeIfPresent(Source.self, forKey: .source)) ?? .project
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encodeIfPresent(run, forKey: .run)
        try c.encode(path, forKey: .path)
        if let conv { try c.encode(ProjectAddress.url(for: path, in: conv), forKey: .url) }
        try c.encode(title, forKey: .title)
        try c.encode(kind, forKey: .kind)
        try c.encode(checked, forKey: .checked)
        try c.encodeIfPresent(loaded, forKey: .loaded)
        try c.encode(errors, forKey: .errors)
        try c.encode(hasPicture, forKey: .image)
        if source != .project {
            try c.encode(source, forKey: .source)
        }
    }

    /// `index.html`
    public var fileName: String {
        path.split(separator: "/").last.map(String.init) ?? path
    }

    /// A local copy stays under the previews folder even when the Mac sends a bad id or name.
    public func copyURL(in directory: URL) -> URL? {
        guard Self.isFileComponent(id), Self.isFileComponent(cacheKey), Self.isFileComponent(fileName) else { return nil }
        return directory.appending(component: cacheKey, directoryHint: .isDirectory)
            .appending(component: fileName, directoryHint: .notDirectory)
    }

    /// What a copy, a title or a picture of it is kept under. A card made from a path has the same
    /// `id` in every conversation that has a file there, so the conversation is part of it.
    var cacheKey: String { conv.map { "\($0)-\(id)" } ?? id }

    static func isFileComponent(_ part: String) -> Bool {
        let forbidden = CharacterSet(charactersIn: "/\\\0")
        return !part.isEmpty && part != "." && part != ".." && part.rangeOfCharacter(from: forbidden) == nil
    }

    /// True when the page lives in the Mac's project folder (so sibling assets and share links apply).
    public var isProjectBacked: Bool {
        switch source {
        case .project: return true
        case .attachment(_, _, _, let projectPath): return projectPath != nil
        }
    }

    /// Sanitized `.html` filename when saving or sharing a standalone copy.
    public var exportFileName: String {
        let raw: String
        switch source {
        case .project:
            raw = fileName
        case .attachment(_, _, let filename, _):
            raw = filename
        }
        let clean = AttachmentNames.clean(raw, fallback: "page.html")
        let ext = (clean as NSString).pathExtension.lowercased()
        if ext == "html" || ext == "htm" || ext == "xhtml" {
            return clean
        }
        return clean + ".html"
    }

    /// Finish reading the local copy before atomically replacing a file chosen in the save panel.
    public static func saveCopy(from source: URL, to target: URL) throws {
        try Data(contentsOf: source, options: .mappedIfSafe).write(to: target, options: .atomic)
    }

    /// The folder it's in, `demo`, or nil at the top of the project.
    public var folder: String? {
        guard let slash = path.lastIndex(of: "/") else { return nil }
        return String(path[..<slash])
    }

    /// An SF Symbol for the card.
    public var symbol: String {
        switch kind {
        case .page: return "safari"
        case .image: return "photo"
        case .pdf: return "doc.richtext"
        case .video: return "play.rectangle"
        case .audio: return "waveform"
        case .text: return "doc.text"
        case .file: return "doc"
        }
    }

    /// "Web Page", under the card's title.
    public var kindName: String {
        switch kind {
        case .page: return String(localized: "Web Page")
        case .image: return String(localized: "Picture")
        case .pdf: return String(localized: "PDF Document")
        case .video: return String(localized: "Video")
        case .audio: return String(localized: "Audio")
        case .text: return String(localized: "Document")
        case .file: return String(localized: "File")
        }
    }

    /// The Mac opened it and it didn't load, or it complained.
    public var hasProblems: Bool {
        checked && (loaded == false || !errors.isEmpty)
    }

    /// One line on what the check found, or nil when there's nothing to say.
    public var checkSummary: String? {
        guard checked else { return nil }
        if loaded == false { return String(localized: "Didn't finish loading on your Mac") }
        switch errors.count {
        case 0: return nil
        case 1: return String(localized: "Showed 1 error on your Mac")
        default: return String(localized: "Showed \(errors.count) errors on your Mac")
        }
    }

    /// Where Kip's viewer loads it: `kip-preview://files/demo/index.html` for project-backed pages
    /// (with the conversation in place of `files` when it has its own folder),
    /// or `kip-preview://attachment/<conv>/<att>/<name>` for standalone HTML attachments.
    public var viewerURL: URL {
        switch source {
        case .project:
            return PreviewURL.url(for: path, in: conv)
        case .attachment(let conv, let attID, let filename, let projectPath):
            if let projectPath {
                return PreviewURL.url(for: projectPath, in: conv)
            }
            return PreviewURL.attachmentURL(conversationID: conv, attachmentID: attID, filename: filename)
        }
    }
}

/// The addresses the Mac gives for files: `/v1/conversations/{id}/files/{path}` in a conversation's
/// own folder, `/v1/files/{path}` in the shared one.
enum ProjectAddress {
    /// The conversation in an address the Mac sent; nil for the shared folder, or for anything
    /// that isn't one of these, like an address on another computer.
    static func conversation(in url: String?) -> String? {
        guard let url else { return nil }
        let parts = url.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count >= 6, parts[0].isEmpty, parts[1] == "v1", parts[2] == "conversations", parts[4] == "files"
        else { return nil }
        return try? AgentClient.segment(String(parts[3]))
    }

    static func url(for path: String, in conv: String) -> String {
        "/v1/conversations/\(conv)/files/" + (AgentClient.filePath(path) ?? "")
    }
}

/// Kip's own address for files in the project folder and HTML attachments, which only Kip's viewer answers.
public enum PreviewURL {
    public static let scheme = "kip-preview"
    static let host = "files"
    static let attachmentHost = "attachment"
    /// Then the conversation's id in hex: an id has capitals, which a host may lose.
    static let conversationPrefix = "chat-"

    public enum Route: Hashable, Sendable {
        /// `conv` is the conversation whose folder it's in, nil for the shared one.
        case project(String, conv: String?)
        case attachment(conversationID: String, attachmentID: String, filename: String)

        /// Whether a page opened at this route may load `other`: files from the same folder, or
        /// for an attachment only itself.
        public func sharesFolder(with other: Route) -> Bool {
            switch (self, other) {
            case (.project(_, let mine), .project(_, let theirs)): return mine == theirs
            case (.attachment, .attachment): return self == other
            case (.project, .attachment), (.attachment, .project): return false
            }
        }
    }

    public static func url(for path: String, in conv: String? = nil) -> URL {
        var c = URLComponents()
        c.scheme = scheme
        c.host = conv.map { conversationHost(for: $0) } ?? host
        let joined = path.split(separator: "/").joined(separator: "/")
        if joined.isEmpty {
            c.path = "/"
        } else {
            c.path = "/" + joined + (path.hasSuffix("/") ? "/" : "")
        }
        return c.url ?? URL(string: "\(scheme)://\(host)/")!
    }

    static func conversationHost(for conv: String) -> String {
        conversationPrefix + conv.utf8.map { byte in
            (byte < 16 ? "0" : "") + String(byte, radix: 16)
        }.joined()
    }

    /// The conversation a viewer host stands for, or nil when it isn't one.
    static func conversation(host: String) -> String? {
        guard host.hasPrefix(conversationPrefix) else { return nil }
        let hex = Array(host.dropFirst(conversationPrefix.count))
        guard !hex.isEmpty, hex.count.isMultiple(of: 2) else { return nil }
        var bytes: [UInt8] = []
        for i in stride(from: 0, to: hex.count, by: 2) {
            guard let byte = UInt8(String(hex[i...(i + 1)]), radix: 16) else { return nil }
            bytes.append(byte)
        }
        guard let conv = String(bytes: bytes, encoding: .utf8) else { return nil }
        return try? AgentClient.segment(conv)
    }

    public static func attachmentURL(conversationID: String, attachmentID: String, filename: String) -> URL {
        var c = URLComponents()
        c.scheme = scheme
        c.host = attachmentHost
        c.path = "/\(conversationID)/\(attachmentID)/\(filename)"
        return c.url ?? URL(string: "\(scheme)://\(attachmentHost)/")!
    }

    public static func route(of url: URL) -> Route? {
        guard url.scheme?.lowercased() == scheme, let host = url.host()?.lowercased() else { return nil }
        if host == Self.host {
            return path(of: url).map { .project($0, conv: nil) }
        }
        if let conv = conversation(host: host) {
            return path(of: url).map { .project($0, conv: conv) }
        }
        if host == attachmentHost {
            let raw = url.path(percentEncoded: false)
            guard !raw.hasSuffix("/") else { return nil }
            let parts = raw.split(separator: "/", omittingEmptySubsequences: false).dropFirst().map(String.init)
            guard parts.count == 3, parts.allSatisfy(AgentPreview.isFileComponent) else { return nil }
            return .attachment(conversationID: parts[0], attachmentID: parts[1], filename: parts[2])
        }
        return nil
    }

    /// The project path a viewer URL asks for, or nil for anything else. `..` and `.` parts are
    /// refused here too; the Mac refuses them again.
    public static func path(of url: URL) -> String? {
        guard url.scheme?.lowercased() == scheme, let from = url.host()?.lowercased(),
              from == host || conversation(host: from) != nil else { return nil }
        let raw = url.path(percentEncoded: false)
        let parts = raw.split(separator: "/", omittingEmptySubsequences: false).dropFirst()
        if parts.contains(where: { $0 == ".." || $0 == "." }) { return nil }
        var path = parts.joined(separator: "/")
        if raw.hasSuffix("/"), !path.hasSuffix("/"), !path.isEmpty { path += "/" }
        return path
    }
}

/// A link for a browser on your other devices: `POST /v1/shares` gives
/// `{id, path: "/s/<token>/index.html", file, expires}`.
public struct SharedLink: Decodable, Hashable, Sendable, Identifiable {
    public var id: String
    public var path: String
    public var file: String?
    public var expires: Date?

    enum CodingKeys: String, CodingKey { case id, path, file, expires }

    public init(id: String, path: String, file: String? = nil, expires: Date? = nil) {
        self.id = id
        self.path = path
        self.file = file
        self.expires = expires
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        path = try c.decode(String.self, forKey: .path)
        file = try c.decodeIfPresent(String.self, forKey: .file)
        expires = Timestamp.date(try c.decodeIfPresent(String.self, forKey: .expires))
    }

    /// The link on `base` (`http://kip-todds-mac.tail1234.ts.net`). Only `/s/…` paths.
    public func url(on base: URL) -> URL? {
        guard path.hasPrefix("/s/"),
              let relative = URLComponents(string: path, encodingInvalidCharacters: false),
              relative.percentEncodedPath == path,
              var c = URLComponents(url: base, resolvingAgainstBaseURL: false) else { return nil }
        c.percentEncodedPath = relative.percentEncodedPath
        c.query = nil
        c.fragment = nil
        return c.url
    }
}

/// A page your Mac's agent wants Kip on the Mac to open and look at: `GET /v1/renders/next`.
public struct PageCheckRequest: Decodable, Hashable, Sendable {
    public var id: String
    public var path: String
    /// Where the Mac says to load it, which names the conversation whose folder it's in.
    public var url: String?
    public var width: Int
    public var height: Int

    public init(id: String, path: String, url: String? = nil, width: Int = 1280, height: Int = 800) {
        self.id = id
        self.path = path
        self.url = url
        self.width = width
        self.height = height
    }

    public var viewerURL: URL { PreviewURL.url(for: path, in: ProjectAddress.conversation(in: url)) }
}

/// What Kip on the Mac saw: `POST /v1/renders/{id}`.
public struct PageCheckResult: Codable, Hashable, Sendable {
    public var loaded: Bool
    public var title: String?
    public var errors: [String]
    public var ms: Int?

    public init(loaded: Bool, title: String? = nil, errors: [String] = [], ms: Int? = nil) {
        self.loaded = loaded
        self.title = title
        self.errors = errors
        self.ms = ms
    }
}

/// A file from the project folder, as the Mac sent it.
public struct ProjectFile: Sendable {
    public var data: Data
    public var status: Int
    /// The headers a viewer needs: Content-Type, Content-Length, Content-Range, Accept-Ranges.
    public var headers: [String: String]

    public init(data: Data, status: Int, headers: [String: String]) {
        self.data = data
        self.status = status
        self.headers = headers
    }

    private var problemCode: String? {
        struct Problem: Decodable { var code: String? }
        return (try? JSONDecoder().decode(Problem.self, from: data))?.code
    }

    /// The agent itself refused, rather than not knowing the address.
    var hasProblemCode: Bool { problemCode != nil }

    /// The agent's refusal in plain words, for a page that couldn't open.
    public var problem: String? {
        guard !(200..<300).contains(status) else { return nil }
        switch problemCode {
        case "hidden": return String(localized: "Hidden files aren't shown.")
        case "secret_file": return String(localized: "Files that hold keys or passwords aren't shown.")
        case "link": return String(localized: "This file is a link to somewhere else, which Kip doesn't follow.")
        case "too_large": return String(localized: "This file is too large to show.")
        case "no_project": return String(localized: "Your Mac has no project folder to show files from.")
        case "not_a_file": return String(localized: "This is a folder with no page in it.")
        default:
            return status == 404
                ? String(localized: "This file isn't in the project anymore. It may have been moved or deleted.")
                : String(localized: "Your Mac couldn't open this file.")
        }
    }
}
