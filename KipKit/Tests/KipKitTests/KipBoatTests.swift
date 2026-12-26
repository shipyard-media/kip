import CoreGraphics
import Foundation
import ImageIO
import Testing

/// Kip's boat shows with no tile behind it (#66), drawn from a transparent picture. These check the
/// art itself, and that a conversation has one boat (#174), there only while Kip works (#231). How it moves is in BoatMotionTests.
@Suite("Kip's boat")
struct KipBoatTests {
    static let repoRoot = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()  // KipKitTests
        .deletingLastPathComponent()  // Tests
        .deletingLastPathComponent()  // KipKit
        .deletingLastPathComponent()  // repo root

    struct Frame {
        var width: Int
        var height: Int
        /// RGBA, straight (not premultiplied) alpha, 8 bits per channel.
        var pixels: [UInt8]

        func rgba(_ x: Int, _ y: Int) -> (r: Int, g: Int, b: Int, a: Int) {
            let i = (y * width + x) * 4
            return (Int(pixels[i]), Int(pixels[i + 1]), Int(pixels[i + 2]), Int(pixels[i + 3]))
        }
    }

    static func decode(_ name: String) throws -> Frame {
        let url = repoRoot.appendingPathComponent("Kip/Resources/Tugboat/\(name).webp")
        let source = try #require(CGImageSourceCreateWithURL(url as CFURL, nil))
        let image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
        let w = image.width, h = image.height
        var pixels = [UInt8](repeating: 0, count: w * h * 4)
        let context = CGContext(
            data: &pixels, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        context.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        // Un-premultiply so partly transparent edges compare by their own colour.
        for i in stride(from: 0, to: pixels.count, by: 4) {
            let a = Int(pixels[i + 3])
            guard a > 0, a < 255 else { continue }
            for c in 0..<3 { pixels[i + c] = UInt8(min(255, Int(pixels[i + c]) * 255 / a)) }
        }
        return Frame(width: w, height: h, pixels: pixels)
    }

    struct Stats {
        var opaque = 0
        var meanLuminance = 0.0
        var brightShare = 0.0
        var meanSaturation = 0.0
        var hullBlue = (r: 0.0, g: 0.0, b: 0.0)
    }

    static func stats(_ f: Frame) -> Stats {
        var s = Stats()
        var lumSum = 0.0, bright = 0, satSum = 0.0
        var hull = [Double](repeating: 0, count: 3), hullCount = 0
        for y in 0..<f.height {
            for x in 0..<f.width {
                let p = f.rgba(x, y)
                guard p.a >= 250 else { continue }
                s.opaque += 1
                let lum = 0.2126 * Double(p.r) + 0.7152 * Double(p.g) + 0.0722 * Double(p.b)
                lumSum += lum
                if lum > 200 { bright += 1 }
                satSum += Double(max(p.r, p.g, p.b) - min(p.r, p.g, p.b))
                // The blue hull sits in the lower part of the boat.
                if y > f.height / 2, p.b > p.r + 80, p.b > 120 {
                    hull[0] += Double(p.r); hull[1] += Double(p.g); hull[2] += Double(p.b); hullCount += 1
                }
            }
        }
        let n = Double(max(s.opaque, 1))
        s.meanLuminance = lumSum / n
        s.brightShare = Double(bright) / n
        s.meanSaturation = satSum / n
        if hullCount > 0 {
            s.hullBlue = (hull[0] / Double(hullCount), hull[1] / Double(hullCount), hull[2] / Double(hullCount))
        }
        return s
    }

    @Test("The transparent still keeps the boat's full brightness, and clear corners")
    func stillIsBright() throws {
        let name = "kip-still"
        let f = try Self.decode(name)
        #expect(f.width == 288 && f.height == 288)
        for (x, y) in [(2, 2), (285, 2), (2, 285), (285, 285)] {
            #expect(f.rgba(x, y).a == 0, "\(name): corner (\(x), \(y)) should be transparent")
        }
        let s = Self.stats(f)
        #expect(s.opaque > 15_000, "\(name): the boat should fill the frame")
        // The boat built in Blender has about 165 mean luminance, with about 48% of it bright (the
        // white cabin and deck). A dimmed or muddy picture falls well below these.
        #expect(s.meanLuminance > 140, "\(name): mean luminance \(s.meanLuminance)")
        #expect(s.brightShare > 0.22, "\(name): bright share \(s.brightShare)")
        #expect(s.meanSaturation > 65, "\(name): saturation \(s.meanSaturation)")
        #expect(s.hullBlue.b > 150, "\(name): hull blue \(s.hullBlue)")
        #expect(s.hullBlue.b - s.hullBlue.r > 100, "\(name): hull blue \(s.hullBlue)")
    }

    @Test("The boat is drawn at the end of a conversation while Kip works, on the welcome screen, on the empty Family page, and where a family member waits for Kip or picks a plan")
    func oneBoat() throws {
        let views = Self.repoRoot.appendingPathComponent("Kip")
        let files = try #require(FileManager.default.enumerator(at: views, includingPropertiesForKeys: nil))
        var places: [String] = []
        for case let file as URL in files where file.pathExtension == "swift" {
            if try String(contentsOf: file, encoding: .utf8).contains("KipMark(") { places.append(file.lastPathComponent) }
        }
        #expect(places.sorted() == ["FamilyMemberViews.swift", "FamilySection.swift", "OwnPlansSection.swift", "ReplyFoot.swift", "WelcomeView.swift"])
    }

    @Test("A finished reply keeps no boat: it's drawn for work, and only until its fade ends")
    func noBoatOnceDone() throws {
        let source = try String(contentsOf: Self.repoRoot.appendingPathComponent("Kip/Views/ReplyFoot.swift"), encoding: .utf8)
        // Once for the fade, once for the line while Kip works.
        #expect(source.components(separatedBy: "FootBoat(clock:").count - 1 == 2)
        #expect(source.contains("if boat > 0 {"))
        #expect(!source.contains("FinishedWork."), "the time and steps are in the three-dots menu")
    }

    @Test("The line with the boat never draws it inside a disabled button")
    func theLineDoesNotFadeTheBoat() throws {
        let source = try String(contentsOf: Self.repoRoot.appendingPathComponent("Kip/Views/ReplyFoot.swift"), encoding: .utf8)
        // A disabled SwiftUI button fades its whole label, boat included (#75). With nothing to
        // open, the line isn't a button.
        #expect(!source.contains(".disabled("))
    }
}
