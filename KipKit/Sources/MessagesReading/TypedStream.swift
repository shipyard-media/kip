import Foundation

/// Reads the words out of a message's `attributedBody`: an old Apple archive ("typedstream") of
/// an attributed string. Since macOS 13 most messages keep their words only there.
///
/// Anyone who can text you chooses these bytes, so this never uses Apple's unarchiver, which
/// would build whatever objects the archive names. It walks the few bytes in front of the first
/// string, checks each one, and gives up on anything it doesn't expect.
public enum TypedStream {
    /// A longer archive isn't a message anyone typed.
    static let maxArchive = 1 << 20

    private static let newMark: UInt8 = 0x84
    private static let nilMark: UInt8 = 0x85

    /// The string, or nil when this isn't an archive of an attributed string.
    public static func string(in data: Data) -> String? {
        guard data.count <= maxArchive else { return nil }
        var reader = Reader(bytes: [UInt8](data))
        return try? reader.attributedString()
    }

    private struct Malformed: Error {}

    private struct Reader {
        let bytes: [UInt8]
        var at = 0
        /// Type names and class names, which later ones point back to.
        var shared: [[UInt8]] = []

        init(bytes: [UInt8]) { self.bytes = bytes }

        mutating func attributedString() throws -> String {
            // The header: version 4, "streamtyped", system version 1000.
            guard try byte() == 4, try take(try length()) == Array("streamtyped".utf8), try length() == 1000 else { throw Malformed() }
            try expectType("@")
            try expectNewObject(of: ["NSAttributedString", "NSMutableAttributedString"])
            try expectType("@")
            try expectNewObject(of: ["NSString", "NSMutableString"])
            try expectType("+")
            let words = try take(try length())
            guard let text = String(bytes: words, encoding: .utf8) else { throw Malformed() }
            return text
        }

        mutating func byte() throws -> UInt8 {
            guard at < bytes.count else { throw Malformed() }
            defer { at += 1 }
            return bytes[at]
        }

        mutating func take(_ count: Int) throws -> [UInt8] {
            guard count >= 0, count <= bytes.count - at else { throw Malformed() }
            defer { at += count }
            return Array(bytes[at..<(at + count)])
        }

        /// A count: one byte, or 0x81 with two more, or 0x82 with four more, the low one first.
        mutating func length() throws -> Int {
            let first = try byte()
            switch first {
            case 0x81:
                let b = try take(2)
                return Int(b[0]) | Int(b[1]) << 8
            case 0x82:
                let b = try take(4)
                return Int(b[0]) | Int(b[1]) << 8 | Int(b[2]) << 16 | Int(b[3]) << 24
            case 0..<0x80:
                return Int(first)
            default:
                throw Malformed()
            }
        }

        /// A type or class name: new here, or a number that points back to an earlier one.
        mutating func name() throws -> [UInt8] {
            let mark = try byte()
            if mark == TypedStream.newMark {
                let n = try length()
                guard n <= 128 else { throw Malformed() }
                let name = try take(n)
                shared.append(name)
                return name
            }
            guard mark >= 0x92, Int(mark) - 0x92 < shared.count else { throw Malformed() }
            return shared[Int(mark) - 0x92]
        }

        mutating func expectType(_ type: String) throws {
            guard try name() == Array(type.utf8) else { throw Malformed() }
        }

        /// A new object whose class is one of these, with the classes it's built on.
        mutating func expectNewObject(of classes: [String]) throws {
            guard try byte() == TypedStream.newMark, try byte() == TypedStream.newMark else { throw Malformed() }
            let own = try name()
            guard classes.contains(where: { Array($0.utf8) == own }) else { throw Malformed() }
            _ = try length() // its version
            for _ in 0..<8 {
                let mark = try byte()
                if mark == TypedStream.newMark {
                    _ = try name()
                    _ = try length()
                } else if mark == TypedStream.nilMark || mark >= 0x92 {
                    return // no more, or one that was already named
                } else {
                    throw Malformed()
                }
            }
            throw Malformed()
        }
    }
}
