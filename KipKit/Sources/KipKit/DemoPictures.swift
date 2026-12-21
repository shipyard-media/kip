import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif
#if canImport(CoreText)
import CoreText
#endif
#if canImport(ImageIO)
import ImageIO
#endif
#if canImport(UniformTypeIdentifiers)
import UniformTypeIdentifiers
#endif

#if canImport(CoreGraphics)
/// Pictures and documents for the demo agent's conversation, drawn here so screenshots have
/// something real to show without shipping sample files.
enum DemoPictures {
    #if canImport(ImageIO) && canImport(UniformTypeIdentifiers)
    /// A weather radar: rain bands over the bay.
    static func radar() -> Data? {
        let width = 640, height = 480
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        let bounds = CGRect(x: 0, y: 0, width: width, height: height)
        // Sea and land.
        context.setFillColor(CGColor(red: 0.11, green: 0.20, blue: 0.31, alpha: 1))
        context.fill(bounds)
        context.setFillColor(CGColor(red: 0.20, green: 0.27, blue: 0.24, alpha: 1))
        let land = CGMutablePath()
        land.move(to: CGPoint(x: 300, y: 0))
        land.addCurve(to: CGPoint(x: 360, y: 480), control1: CGPoint(x: 250, y: 180), control2: CGPoint(x: 420, y: 300))
        land.addLine(to: CGPoint(x: 640, y: 480))
        land.addLine(to: CGPoint(x: 640, y: 0))
        land.closeSubpath()
        context.addPath(land)
        context.fillPath()
        // Rain, light to heavy.
        let bands: [(CGRect, CGFloat, CGFloat, CGFloat)] = [
            (CGRect(x: 40, y: 250, width: 330, height: 190), 0.20, 0.70, 0.35),
            (CGRect(x: 110, y: 290, width: 200, height: 110), 0.95, 0.85, 0.20),
            (CGRect(x: 170, y: 315, width: 90, height: 55), 0.95, 0.45, 0.20),
            (CGRect(x: 420, y: 60, width: 170, height: 110), 0.20, 0.70, 0.35),
        ]
        for (rect, red, green, blue) in bands {
            context.setFillColor(CGColor(red: red, green: green, blue: blue, alpha: 0.7))
            context.fillEllipse(in: rect)
        }
        // A grid, as radar maps have.
        context.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.12))
        context.setLineWidth(1)
        for x in stride(from: 0, through: width, by: 80) {
            context.move(to: CGPoint(x: x, y: 0))
            context.addLine(to: CGPoint(x: x, y: height))
        }
        for y in stride(from: 0, through: height, by: 80) {
            context.move(to: CGPoint(x: 0, y: y))
            context.addLine(to: CGPoint(x: width, y: y))
        }
        context.strokePath()
        guard let image = context.makeImage() else { return nil }
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else {
            return nil
        }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return data as Data
    }
    #endif

    #if canImport(CoreText)
    /// A one-page PDF: the tennis club's booking rules.
    static func rules() -> Data? {
        let data = NSMutableData()
        var page = CGRect(x: 0, y: 0, width: 612, height: 792)
        guard let consumer = CGDataConsumer(data: data as CFMutableData),
              let context = CGContext(consumer: consumer, mediaBox: &page, nil) else { return nil }
        context.beginPDFPage(nil)
        func line(_ text: String, size: CGFloat, bold: Bool = false, at y: CGFloat) {
            let font = CTFontCreateWithName((bold ? "Helvetica-Bold" : "Helvetica") as CFString, size, nil)
            let attributes = [kCTFontAttributeName: font] as CFDictionary
            guard let string = CFAttributedStringCreate(nil, text as CFString, attributes) else { return }
            context.textPosition = CGPoint(x: 72, y: y)
            CTLineDraw(CTLineCreateWithAttributedString(string), context)
        }
        line("Golden Gate Tennis", size: 26, bold: true, at: 700)
        line("Court booking rules", size: 16, at: 672)
        let rules = [
            "1. Courts can be booked up to 7 days ahead, from 8 AM.",
            "2. Each booking is 60 minutes; doubles may book 90.",
            "3. Cancel at least 24 hours ahead to avoid a fee.",
            "4. Please arrive 10 minutes early and check in at the desk.",
        ]
        for (i, rule) in rules.enumerated() {
            line(rule, size: 12, at: 620 - CGFloat(i) * 24)
        }
        context.endPDFPage()
        context.closePDF()
        return data as Data
    }
    #endif
}
#endif
