import Foundation

/// planloop writes RFC 3339 times with milliseconds and an offset
/// (`2026-12-17T09:41:00.123-08:00`); exeat's may have no fraction, or nanoseconds
/// (`2026-12-17T04:46:12.744135535+00:00`), which are cut to milliseconds before parsing.
public enum Timestamp {
    public static func date(_ text: String?) -> Date? {
        guard var text, !text.isEmpty else { return nil }
        text = millisecondsOnly(text)
        let withFraction = ISO8601DateFormatter()
        withFraction.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = withFraction.date(from: text) { return date }
        let plain = ISO8601DateFormatter()
        plain.formatOptions = [.withInternetDateTime]
        return plain.date(from: text)
    }

    /// Drops fraction digits past the third, which ISO8601DateFormatter may not read.
    static func millisecondsOnly(_ text: String) -> String {
        guard let dot = text.firstIndex(of: ".") else { return text }
        let digits = text[text.index(after: dot)...].prefix { $0.isASCII && $0.isNumber }
        guard digits.count > 3 else { return text }
        return String(text[...dot]) + digits.prefix(3) + text[digits.endIndex...]
    }
}
