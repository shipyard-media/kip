#if canImport(AVFoundation) && canImport(ImageIO) && canImport(UniformTypeIdentifiers)
import AVFoundation
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Gets a video ready to send, the way Messages does: re-encoded as MP4 at up to 720p, with
/// where it was filmed and the camera's details left out, and its first frame as a preview.
public enum VideoPreparer {
    /// Exports the video at `url` and reads it in. `url` stays as it was; the export is
    /// written to a temporary file and removed again.
    public static func prepare(fileAt url: URL, filename: String?) async throws -> OutgoingAttachment {
        let original = AttachmentNames.clean(filename ?? url.lastPathComponent, fallback: String(localized: "Video"))
        let base = (original as NSString).pathExtension.isEmpty
            ? original : (original as NSString).deletingPathExtension
        let name = AttachmentNames.clean(base, fallback: String(localized: "Video")) + ".mp4"

        let asset = AVURLAsset(url: url)
        guard let session = AVAssetExportSession(asset: asset, presetName: AVAssetExportPreset1280x720) else {
            throw AttachmentProblem.unreadable(original)
        }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Exports", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let out = folder.appendingPathComponent(UUID().uuidString + ".mp4")
        defer { try? FileManager.default.removeItem(at: out) }
        session.outputURL = out
        session.outputFileType = .mp4
        session.shouldOptimizeForNetworkUse = true
        // Leaves out location and anything else that could identify where or by whom it was made.
        session.metadataItemFilter = .forSharing()
        await session.export()
        guard session.status == .completed else { throw AttachmentProblem.unreadable(original) }

        let size = (try? out.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        guard size > 0 else { throw AttachmentProblem.unreadable(original) }
        guard size <= AttachmentLimits.videoBytes else { throw AttachmentProblem.tooLarge(original) }
        let data = try Data(contentsOf: out)
        let poster = await poster(of: out)
        return OutgoingAttachment(name: name, type: "video/mp4", kind: .video, data: data, thumbnail: poster)
    }

    /// The video's first frame as a small JPEG, turned the right way up. nil when it can't be read.
    public static func poster(of url: URL, edge: Int = AttachmentLimits.thumbnailEdge) async -> Data? {
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: edge, height: edge)
        guard let frame = try? await generator.image(at: .zero) else { return nil }
        let image = frame.image
        let out = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(out, UTType.jpeg.identifier as CFString, 1, nil) else {
            return nil
        }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.8] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return out as Data
    }
}
#endif
