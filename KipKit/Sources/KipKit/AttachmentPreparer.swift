#if canImport(ImageIO) && canImport(UniformTypeIdentifiers)
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Turns what you picked, dropped or pasted into something ready to send.
///
/// Photos are redrawn: no bigger than `AttachmentLimits.photoEdge` on the long edge, turned
/// the right way up, and with nothing but the pixels kept, so where and when a photo was
/// taken never leaves your device. HEIC and other formats become JPEG; PNGs stay PNG so
/// screenshots stay sharp; GIFs are sent as they are so they still move. Anything else is
/// sent as a file, untouched.
public enum AttachmentPreparer {
    public static func prepare(data: Data, filename: String?, type: UTType?) throws -> OutgoingAttachment {
        let fallback = (type?.conforms(to: .image) ?? false) ? String(localized: "Photo") : String(localized: "File")
        var name = AttachmentNames.clean(filename, fallback: fallback)
        if name == fallback, let ext = type?.preferredFilenameExtension {
            name += ".\(ext)"
        }
        guard !data.isEmpty else { throw AttachmentProblem.empty(name) }

        let kind = imageKind(data: data, type: type)
        switch kind {
        case .gif:
            guard data.count <= AttachmentLimits.photoBytes else { throw AttachmentProblem.tooLarge(name) }
            return OutgoingAttachment(name: renamed(name, ext: "gif"), type: "image/gif", kind: .image,
                                      data: data, thumbnail: thumbnail(of: data))
        case .still(let source, let keepPNG):
            guard let redrawn = redraw(source, as: keepPNG ? .png : .jpeg, edge: AttachmentLimits.photoEdge) else {
                throw AttachmentProblem.unreadable(name)
            }
            guard redrawn.count <= AttachmentLimits.photoBytes else { throw AttachmentProblem.tooLarge(name) }
            return OutgoingAttachment(
                name: renamed(name, ext: keepPNG ? "png" : "jpg"),
                type: keepPNG ? "image/png" : "image/jpeg",
                kind: .image,
                data: redrawn,
                thumbnail: redraw(source, as: .jpeg, edge: AttachmentLimits.thumbnailEdge)
            )
        case nil:
            guard data.count <= AttachmentLimits.fileBytes else { throw AttachmentProblem.tooLarge(name) }
            let mime = type?.preferredMIMEType
                ?? UTType(filenameExtension: (name as NSString).pathExtension)?.preferredMIMEType
                ?? "application/octet-stream"
            return OutgoingAttachment(name: name, type: mime, kind: .file, data: data)
        }
    }

    /// A small JPEG of an image, for previews. nil for anything that isn't one.
    public static func thumbnail(of data: Data, edge: Int = AttachmentLimits.thumbnailEdge) -> Data? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil), CGImageSourceGetCount(source) > 0 else {
            return nil
        }
        return redraw(source, as: .jpeg, edge: edge)
    }

    // MARK: Plumbing

    private enum ImageKind {
        case gif
        case still(CGImageSource, keepPNG: Bool)
    }

    /// Whether this is a picture Kip should send as a photo. PDFs and other documents that
    /// ImageIO could draw are still files.
    private static func imageKind(data: Data, type: UTType?) -> ImageKind? {
        if let type, !type.conforms(to: .image) || type.conforms(to: .pdf) || type.conforms(to: .svg) {
            return nil
        }
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              CGImageSourceGetCount(source) > 0,
              let identifier = CGImageSourceGetType(source),
              let found = UTType(identifier as String),
              found.conforms(to: .image), !found.conforms(to: .pdf)
        else { return nil }
        if found.conforms(to: .gif) { return .gif }
        return .still(source, keepPNG: found.conforms(to: .png))
    }

    private static func redraw(_ source: CGImageSource, as type: UTType, edge: Int) -> Data? {
        let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        let width = props?[kCGImagePropertyPixelWidth] as? Int ?? edge
        let height = props?[kCGImagePropertyPixelHeight] as? Int ?? edge
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: max(1, min(edge, max(width, height))),
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        let out = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(out, type.identifier as CFString, 1, nil) else {
            return nil
        }
        // Only the pixels: no location, camera or date from the original.
        var properties: [CFString: Any] = [:]
        if type == .jpeg { properties[kCGImageDestinationLossyCompressionQuality] = 0.85 }
        CGImageDestinationAddImage(destination, image, properties as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return out as Data
    }

    private static func renamed(_ name: String, ext: String) -> String {
        let current = (name as NSString).pathExtension.lowercased()
        if current == ext || (ext == "jpg" && current == "jpeg") { return name }
        let base = current.isEmpty ? name : String(name.dropLast(current.count + 1))
        return "\(base).\(ext)"
    }
}
#endif
