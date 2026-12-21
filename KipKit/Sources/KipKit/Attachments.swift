import Foundation

/// A photo, video or file in a conversation, yours or the agent's, as your Mac describes it: `{id, name, type, size, kind,
/// path?}`. While yours is still on its way, `id` starts with `local-`.
public struct Attachment: Decodable, Identifiable, Hashable, Sendable {
    public enum Kind: String, Hashable, Sendable {
        case image, video, file
    }

    public var id: String
    /// The name it was sent with: "Receipt.pdf", "Photo.jpg".
    public var name: String
    /// Its MIME type.
    public var type: String
    public var size: Int
    public var kind: Kind
    /// Where your Mac put a copy for the agent to work with, inside the project folder.
    public var path: String?

    enum CodingKeys: String, CodingKey { case id, name, type, size, kind, path }

    public init(id: String, name: String, type: String, size: Int, kind: Kind, path: String? = nil) {
        self.id = id
        self.name = name
        self.type = type
        self.size = size
        self.kind = kind
        self.path = path
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        type = try c.decodeIfPresent(String.self, forKey: .type) ?? "application/octet-stream"
        size = try c.decodeIfPresent(Int.self, forKey: .size) ?? 0
        // A kind this Kip doesn't know yet falls back to what the type says.
        let raw = try c.decodeIfPresent(String.self, forKey: .kind)
        kind = raw.flatMap(Kind.init(rawValue:))
            ?? (type.hasPrefix("image/") ? .image : type.hasPrefix("video/") ? .video : .file)
        path = try c.decodeIfPresent(String.self, forKey: .path)
    }

    public var isImage: Bool { kind == .image }
    public var isVideo: Bool { kind == .video }
    public var isHTMLPage: Bool { kind == .file && HTMLContent.isHTML(mime: type, filename: name) }

    /// The project-relative path for loading sibling assets alongside an HTML attachment, or nil
    /// when the file lives in a hidden folder (like `.kip/uploads/`), has no path, or is unsafe.
    public var projectPreviewPath: String? {
        Self.projectPath(path)
    }

    /// `raw` as a path in the project folder Kip may ask for, or nil when it's in a hidden
    /// folder (like `.kip/uploads/`), empty, a folder, or unsafe.
    static func projectPath(_ raw: String?) -> String? {
        guard let raw = raw?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty,
              !raw.hasSuffix("/") else {
            return nil
        }
        let parts = raw.split(separator: "/", omittingEmptySubsequences: false)
        guard !parts.isEmpty,
              parts.allSatisfy({ part in
                  !part.isEmpty && part != "." && part != ".." && !part.hasPrefix(".")
                      && !part.contains("\\") && !part.contains("\0")
              }),
              AgentClient.filePath(raw) != nil else {
            return nil
        }
        return parts.joined(separator: "/")
    }

    public func asAgentPreview(in conv: String, run: String?, title: String? = nil) -> AgentPreview {
        let projectPath = projectPreviewPath
        let cleaned = AttachmentNames.clean(name, fallback: "page.html")
            .replacingOccurrences(of: "\\", with: "_")
            .replacingOccurrences(of: "/", with: "_")
        let filename = AgentPreview.isFileComponent(cleaned) ? cleaned : "page.html"
        let previewPath = projectPath ?? filename
        let fileName = previewPath.split(separator: "/").last.map(String.init) ?? previewPath
        let cleanedTitle = title?.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedTitle = (cleanedTitle?.isEmpty == false) ? cleanedTitle! : fileName
        let safeID = AttachmentNames.clean("att-\(id)", fallback: "att-page")
        return AgentPreview(
            id: safeID,
            run: run,
            path: previewPath,
            title: resolvedTitle,
            kind: .page,
            source: .attachment(conversationID: conv, attachmentID: id, filename: filename, projectPath: projectPath)
        )
    }

    /// Not uploaded yet: the bytes are still only on this device.
    public var isLocal: Bool { id.hasPrefix(OutgoingAttachment.localPrefix) }

    /// "2.4 MB"
    public var sizeText: String {
        ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file)
    }

    /// The name to show; a file the agent sent back with no name still reads as something.
    public var displayName: String {
        if !name.isEmpty { return name }
        switch kind {
        case .image: return String(localized: "Photo")
        case .video: return String(localized: "Video")
        case .file: return String(localized: "File")
        }
    }
}

/// A photo, video or file you've added to a message and not sent yet, ready to upload: photos
/// and videos are already resized and stripped of their location (`AttachmentPreparer`,
/// `VideoPreparer`).
public struct OutgoingAttachment: Identifiable, Hashable, Sendable {
    static let localPrefix = "local-"

    public let id: String
    public var name: String
    public var type: String
    public var kind: Attachment.Kind
    public var data: Data
    /// A small JPEG for the composer and your sent bubble: the photo, or a video's first frame.
    public var thumbnail: Data?

    public init(name: String, type: String, kind: Attachment.Kind, data: Data, thumbnail: Data? = nil) {
        id = Self.localPrefix + UUID().uuidString
        self.name = name
        self.type = type
        self.kind = kind
        self.data = data
        self.thumbnail = thumbnail
    }

    /// How it shows in your message until your Mac has it.
    public var attachment: Attachment {
        Attachment(id: id, name: name, type: type, size: data.count, kind: kind)
    }
}

/// What Kip lets you send in one message. Your Mac checks the same limits.
public enum AttachmentLimits {
    public static let perMessage = 10
    public static let photoBytes = 20 * 1024 * 1024
    public static let fileBytes = 50 * 1024 * 1024
    /// Videos are sent as MP4 at up to 720p, which keeps a minute or two well under this.
    public static let videoBytes = 100 * 1024 * 1024
    /// A video in a conversation up to this size is fetched for its preview frame straight
    /// away; a bigger one waits until you tap it.
    public static let videoPreviewBytes = 25 * 1024 * 1024
    /// Photos are sent no larger than this on their long edge: plenty for the agent to read
    /// a receipt or a screenshot, and quick over a phone's connection.
    public static let photoEdge = 2048
    /// The composer's and the bubbles' small previews.
    public static let thumbnailEdge = 400
    /// The longest side of a picture on a preview card the agent sent.
    public static let cardPictureEdge = 900
}

/// Why something couldn't be added to a message, in plain words.
public enum AttachmentProblem: LocalizedError, Equatable, Sendable {
    case tooMany
    case tooLarge(String)
    case empty(String)
    case unreadable(String)

    public var errorDescription: String? {
        switch self {
        case .tooMany:
            return "You can send up to \(AttachmentLimits.perMessage) photos and files in one message."
        case .tooLarge(let name):
            return "“\(name)” is too big to send. Photos can be up to 20 MB, videos up to 100 MB and other files up to 50 MB."
        case .empty(let name):
            return "“\(name)” is empty."
        case .unreadable(let name):
            return "Kip couldn't open “\(name)”."
        }
    }
}

public enum AttachmentNames {
    /// "Photo.jpg" becomes "Photo 2.jpg" when the message already has a "Photo.jpg", so you
    /// and the agent can tell them apart.
    public static func unique(_ name: String, among taken: [String]) -> String {
        let lowered = Set(taken.map { $0.lowercased() })
        guard lowered.contains(name.lowercased()) else { return name }
        let ext = (name as NSString).pathExtension
        let base = ext.isEmpty ? name : String(name.dropLast(ext.count + 1))
        var n = 2
        while true {
            let candidate = ext.isEmpty ? "\(base) \(n)" : "\(base) \(n).\(ext)"
            if !lowered.contains(candidate.lowercased()) { return candidate }
            n += 1
        }
    }

    /// The last part of a path, without anything that can't be in a file name.
    public static func clean(_ name: String?, fallback: String) -> String {
        let last = (name ?? "").split(separator: "/").last.map(String.init) ?? ""
        let kept = last.unicodeScalars.filter {
            !CharacterSet.controlCharacters.contains($0) && $0 != ":" && $0 != "\\" && $0 != "/"
        }
        let trimmed = String(String.UnicodeScalarView(kept)).trimmingCharacters(in: .whitespaces)
        return trimmed.isEmpty || trimmed == "." || trimmed == ".." ? fallback : trimmed
    }
}

/// Files pasted into the message field. A Mac text field pastes copied files as their paths;
/// Kip takes the files as attachments instead and leaves the text as it was.
public enum PastedFiles {
    /// The text from before the paste, when the change from `old` to `new` only added `files`
    /// written out as text (their paths, `file://` addresses or names, as one paste); nil for
    /// anything else, like typing or pasting words.
    public static func textWithout(_ files: [URL], old: String, new: String) -> String? {
        guard !files.isEmpty, new.count > old.count else { return nil }
        for written in forms(of: files) {
            var start = new.startIndex
            while let found = new.range(of: written, range: start..<new.endIndex) {
                if new.replacingCharacters(in: found, with: "") == old { return old }
                start = new.index(after: found.lowerBound)
            }
        }
        return nil
    }

    /// How a text field may write out copied files, longest first so a path wins over its name.
    static func forms(of files: [URL]) -> [String] {
        let lists = [
            files.map { $0.isFileURL ? $0.path(percentEncoded: false) : $0.absoluteString },
            files.map(\.absoluteString),
            files.map(\.lastPathComponent),
        ]
        var forms: [String] = []
        for list in lists {
            for separator in ["\n", "\r", " ", ", "] {
                let joined = list.joined(separator: separator)
                for form in [joined, joined + "\n"] where !form.isEmpty && !forms.contains(form) {
                    forms.append(form)
                }
            }
        }
        return forms.sorted { $0.count > $1.count }
    }
}
