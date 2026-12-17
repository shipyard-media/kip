import Foundation

/// planloop writes RFC 3339 times with milliseconds and an offset
/// (`2026-12-17T09:41:00.123-08:00`); exeat's may have no fraction.
public enum Timestamp {
    public static func date(_ text: String?) -> Date? {
        guard let text, !text.isEmpty else { return nil }
        let withFraction = ISO8601DateFormatter()
        withFraction.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = withFraction.date(from: text) { return date }
        let plain = ISO8601DateFormatter()
        plain.formatOptions = [.withInternetDateTime]
        return plain.date(from: text)
    }
}
