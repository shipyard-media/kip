import Foundation
#if canImport(ImageIO)
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
#endif
#if canImport(Vision)
import Vision
#endif

/// The part of a picture that fills a conversation's small tile in the list. A whole photo at
/// that size is only a texture, so it's cropped close on its subject.
public enum TileCrop {
    /// The most and the least of the picture's shorter side that a crop takes.
    static let most: CGFloat = 0.62
    static let least: CGFloat = 0.3

    /// The square to keep, in points from the picture's top left.
    /// - Parameter subject: where the eye goes. nil: a tight crop of the middle.
    static func square(in size: CGSize, around subject: CGRect? = nil) -> CGRect {
        let short = min(size.width, size.height)
        guard short > 0 else { return .zero }
        let whole = CGRect(origin: .zero, size: size)
        let subject = subject.map { $0.intersection(whole) }.flatMap { $0.isNull || $0.isEmpty ? nil : $0 }
        // A little air around the subject, but never so much that it's the whole photo again.
        let wanted = subject.map { max($0.width, $0.height) * 1.1 } ?? short * most
        let side = min(max(wanted, short * least), short * most)
        let center = CGPoint(x: (subject ?? whole).midX, y: (subject ?? whole).midY)
        return CGRect(x: min(max(center.x - side / 2, 0), size.width - side),
                      y: min(max(center.y - side / 2, 0), size.height - side),
                      width: side, height: side)
    }

    /// A page starts at its top left, where its name is.
    static func corner(of size: CGSize) -> CGRect {
        let side = min(size.width, size.height) * most
        return CGRect(x: 0, y: 0, width: side, height: side)
    }

    #if canImport(ImageIO)
    /// The tile's picture, `edge` pixels square, as PNG. nil for anything that isn't a picture.
    /// Takes a moment, so call it off the main thread.
    public static func picture(from data: Data, isPage: Bool, edge: Int = 168) -> Data? {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            // Turned the way the photo was taken.
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 1_200,
        ]
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
        else { return nil }
        let size = CGSize(width: image.width, height: image.height)
        let kept = isPage ? corner(of: size) : square(in: size, around: subject(of: image))
        guard kept.width >= 1, let part = image.cropping(to: kept.integral),
              let context = CGContext(data: nil, width: edge, height: edge, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        context.interpolationQuality = .high
        context.draw(part, in: CGRect(x: 0, y: 0, width: edge, height: edge))
        let out = NSMutableData()
        guard let small = context.makeImage(),
              let file = CGImageDestinationCreateWithData(out, UTType.png.identifier as CFString, 1, nil)
        else { return nil }
        CGImageDestinationAddImage(file, small, nil)
        return CGImageDestinationFinalize(file) ? out as Data : nil
    }

    /// Where the eye goes first in a photo, worked out on this device.
    private static func subject(of image: CGImage) -> CGRect? {
        #if canImport(Vision)
        let request = VNGenerateAttentionBasedSaliencyImageRequest()
        try? VNImageRequestHandler(cgImage: image, options: [:]).perform([request])
        guard let found = request.results?.first?.salientObjects?.max(by: { $0.confidence < $1.confidence }) else {
            return nil
        }
        // Vision counts from the bottom left, in parts of the picture.
        let box = found.boundingBox
        let (width, height) = (CGFloat(image.width), CGFloat(image.height))
        return CGRect(x: box.minX * width, y: (1 - box.maxY) * height, width: box.width * width, height: box.height * height)
        #else
        return nil
        #endif
    }
    #endif
}
