import KipKit
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// Something you picked, dropped or pasted, before Kip has read it.
enum IncomingItem: @unchecked Sendable {
    case photo(PhotosPickerItem)
    case file(URL)
    case provider(NSItemProvider)
    case data(Data, name: String?, type: UTType?)
}

/// A video picked from Photos, copied somewhere Kip can read it while it's exported.
struct PickedMovie: Transferable {
    let url: URL
    /// The name Photos gave it, such as IMG_1234.MOV.
    let name: String

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(contentType: .movie) { movie in
            SentTransferredFile(movie.url)
        } importing: { received in
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Picked", isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let copy = folder.appendingPathComponent(UUID().uuidString + "-" + received.file.lastPathComponent)
            try FileManager.default.copyItem(at: received.file, to: copy)
            return Self(url: copy, name: received.file.lastPathComponent)
        }
    }
}

/// Reads what you picked and gets it ready to send: photos resized and stripped of their
/// location, videos made into 720p MP4s without their location, files checked against the
/// limits. Runs off the main thread.
enum AttachmentIntake {
    /// What was read: bytes to prepare, or a video file to export.
    private enum Found {
        case bytes(Data, String?, UTType?)
        /// `temporary` is a copy Kip made and removes once it's exported.
        case movie(URL, name: String?, temporary: Bool)
    }

    /// Ready attachments, and the first problem met, if any.
    static func prepare(_ items: [IncomingItem]) async -> ([OutgoingAttachment], AttachmentProblem?) {
        var ready: [OutgoingAttachment] = []
        var problem: AttachmentProblem?
        for item in items {
            do {
                guard let found = try await read(item) else { continue }
                switch found {
                case .bytes(let data, let filename, let type):
                    let prepared = try await Task.detached(priority: .userInitiated) {
                        try AttachmentPreparer.prepare(data: data, filename: filename, type: type)
                    }.value
                    ready.append(prepared)
                case .movie(let url, let filename, let temporary):
                    defer { if temporary { try? FileManager.default.removeItem(at: url) } }
                    let scoped = !temporary && url.startAccessingSecurityScopedResource()
                    defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                    ready.append(try await VideoPreparer.prepare(fileAt: url, filename: filename))
                }
            } catch let error as AttachmentProblem {
                problem = problem ?? error
            } catch {
                problem = problem ?? .unreadable(name(of: item))
            }
        }
        return (ready, problem)
    }

    private static func name(of item: IncomingItem) -> String {
        switch item {
        case .file(let url): return url.lastPathComponent
        case .provider(let provider): return provider.suggestedName ?? String(localized: "File")
        case .data(_, let name, _): return name ?? String(localized: "File")
        case .photo(let photo):
            let isMovie = photo.supportedContentTypes.contains(where: { $0.conforms(to: .movie) })
            return isMovie ? String(localized: "Video") : String(localized: "Photo")
        }
    }

    private static func read(_ item: IncomingItem) async throws -> Found? {
        switch item {
        case .photo(let photo):
            if photo.supportedContentTypes.contains(where: { $0.conforms(to: .movie) }) {
                guard let movie = try await photo.loadTransferable(type: PickedMovie.self) else { return nil }
                return .movie(movie.url, name: movie.name, temporary: true)
            }
            guard let data = try await photo.loadTransferable(type: Data.self) else { return nil }
            let type = photo.supportedContentTypes.first { $0.conforms(to: .image) } ?? photo.supportedContentTypes.first
            return .bytes(data, nil, type)
        case .file(let url):
            return try readFile(url)
        case .data(let data, let name, let type):
            return .bytes(data, name, type)
        case .provider(let provider):
            if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier),
               let url = await fileURL(from: provider) {
                return try readFile(url)
            }
            let types = provider.registeredTypeIdentifiers.compactMap(UTType.init)
            if let movie = types.first(where: { $0.conforms(to: .movie) }),
               let url = await movieCopy(from: provider, type: movie) {
                return .movie(url, name: provider.suggestedName ?? String(localized: "Video"), temporary: true)
            }
            guard let type = types.first(where: { $0.conforms(to: .image) }) ?? types.first(where: { $0.conforms(to: .data) }),
                  let data = await data(from: provider, type: type)
            else { return nil }
            return .bytes(data, provider.suggestedName.map { name in
                name.contains(".") ? name : name + "." + (type.preferredFilenameExtension ?? "")
            }, type)
        }
    }

    /// Reads a file you chose, dropped or pasted, checking its size before reading it in. A
    /// video is left where it is, to be exported.
    private static func readFile(_ url: URL) throws -> Found {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let values = try url.resourceValues(forKeys: [.fileSizeKey, .contentTypeKey, .isDirectoryKey])
        let name = url.lastPathComponent
        // A folder can't be sent as one; the agent's project folder is the place for those.
        if values.isDirectory == true { throw AttachmentProblem.unreadable(name) }
        let type = values.contentType
        // A video is exported smaller first, so it's checked against the limit afterwards.
        if type?.conforms(to: .movie) == true { return .movie(url, name: name, temporary: false) }
        // A photo over 20 MB may still fit once it's resized, so both are read up to 50 MB.
        if let size = values.fileSize, size > AttachmentLimits.fileBytes { throw AttachmentProblem.tooLarge(name) }
        return .bytes(try Data(contentsOf: url, options: .mappedIfSafe), name, type)
    }

    private static func fileURL(from provider: NSItemProvider) async -> URL? {
        await withCheckedContinuation { continuation in
            _ = provider.loadDataRepresentation(forTypeIdentifier: UTType.fileURL.identifier) { data, _ in
                continuation.resume(returning: data.flatMap { URL(dataRepresentation: $0, relativeTo: nil) })
            }
        }
    }

    /// A copy of a dropped or pasted video, made while the provider's own file still exists.
    private static func movieCopy(from provider: NSItemProvider, type: UTType) async -> URL? {
        await withCheckedContinuation { continuation in
            _ = provider.loadFileRepresentation(forTypeIdentifier: type.identifier) { url, _ in
                guard let url else { return continuation.resume(returning: nil) }
                let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Picked", isDirectory: true)
                let copy = folder.appendingPathComponent(UUID().uuidString + "-" + url.lastPathComponent)
                do {
                    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                    try FileManager.default.copyItem(at: url, to: copy)
                    continuation.resume(returning: copy)
                } catch {
                    continuation.resume(returning: nil)
                }
            }
        }
    }

    private static func data(from provider: NSItemProvider, type: UTType) async -> Data? {
        await withCheckedContinuation { continuation in
            _ = provider.loadDataRepresentation(forTypeIdentifier: type.identifier) { data, _ in
                continuation.resume(returning: data)
            }
        }
    }

    /// Adds newly prepared attachments to a message, keeping to the limit and giving each a
    /// name of its own. Returns a problem to show, if any.
    @MainActor
    static func add(_ items: [IncomingItem], to attachments: Binding<[OutgoingAttachment]>) async -> AttachmentProblem? {
        guard !items.isEmpty else { return nil }
        guard attachments.wrappedValue.count < AttachmentLimits.perMessage else { return .tooMany }
        let (ready, problem) = await prepare(items)
        var list = attachments.wrappedValue
        var tooMany = false
        for var attachment in ready {
            guard list.count < AttachmentLimits.perMessage else {
                tooMany = true
                break
            }
            attachment.name = AttachmentNames.unique(attachment.name, among: list.map(\.name))
            list.append(attachment)
        }
        attachments.wrappedValue = list
        return problem ?? (tooMany ? .tooMany : nil)
    }
}

extension Image {
    /// An image from a photo's bytes, or nil when they aren't one.
    init?(data: Data) {
        #if os(macOS)
        guard let image = NSImage(data: data) else { return nil }
        self.init(nsImage: image)
        #else
        guard let image = UIImage(data: data) else { return nil }
        self.init(uiImage: image)
        #endif
    }
}

/// The symbol for a file, by its type, as Files and Finder would pick.
enum FileSymbol {
    static func name(for mime: String) -> String {
        let type = UTType(mimeType: mime)
        if HTMLContent.isHTMLMIME(mime) || type?.conforms(to: .html) == true { return "safari" }
        if type?.conforms(to: .pdf) == true { return "doc.richtext" }
        if type?.conforms(to: .spreadsheet) == true || mime.contains("csv") { return "tablecells" }
        if type?.conforms(to: .presentation) == true { return "rectangle.on.rectangle" }
        if type?.conforms(to: .archive) == true { return "doc.zipper" }
        if type?.conforms(to: .audio) == true { return "waveform" }
        if type?.conforms(to: .movie) == true { return "film" }
        if type?.conforms(to: .sourceCode) == true || type?.conforms(to: .json) == true { return "chevron.left.forwardslash.chevron.right" }
        if type?.conforms(to: .text) == true { return "doc.text" }
        return "doc"
    }
}
