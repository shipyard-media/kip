import Foundation

/// A photo or file in a conversation, as your Mac describes it: `{id, name, type, size, kind,
/// path?}`. While yours is still on its way, `id` starts with `local-`.
public struct Attachment: Decodable, Identifiable, Hashable, Sendable {
    public enum Kind: String, Decodable, Hashable, Sendable {
        case image, file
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
        kind = try c.decodeIfPresent(Kind.self, forKey: .kind) ?? (type.hasPrefix("image/") ? .image : .file)
        path = try c.decodeIfPresent(String.self, forKey: .path)
    }

    public var isImage: Bool { kind == .image }

    /// Not uploaded yet: the bytes are still only on this device.
    public var isLocal: Bool { id.hasPrefix(OutgoingAttachment.localPrefix) }

    /// "2.4 MB"
    public var sizeText: String {
        ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file)
    }

    /// The name to show; a file the agent sent back with no name still reads as something.
    public var displayName: String {
        if !name.isEmpty { return name }
        return isImage ? String(localized: "Photo") : String(localized: "File")
    }
}

/// A photo or file you've added to a message and not sent yet, ready to upload: photos are
/// already resized and stripped of their location (`AttachmentPreparer`).
public struct OutgoingAttachment: Identifiable, Hashable, Sendable {
    static let localPrefix = "local-"

    public let id: String
    public var name: String
    public var type: String
    public var kind: Attachment.Kind
    public var data: Data
    /// A small JPEG for the composer and your sent bubble, for photos.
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
    /// Photos are sent no larger than this on their long edge: plenty for the agent to read
    /// a receipt or a screenshot, and quick over a phone's connection.
    public static let photoEdge = 2048
    /// The composer's and the bubbles' small previews.
    public static let thumbnailEdge = 400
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
            return "“\(name)” is too big to send. Photos can be up to 20 MB and other files up to 50 MB."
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
        let kept = last.unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) && $0 != ":" }
        let trimmed = String(String.UnicodeScalarView(kept)).trimmingCharacters(in: .whitespaces)
        return trimmed.isEmpty || trimmed == "." || trimmed == ".." ? fallback : trimmed
    }
}
