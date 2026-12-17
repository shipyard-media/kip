import Foundation

/// One server-sent event: the `event:` name (planloop sends none) and its joined `data:` lines.
public struct ServerSentEvent: Hashable, Sendable {
    public var event: String?
    public var data: String
}

/// Splits a text/event-stream into events, a byte at a time.
///
/// `URLSession.AsyncBytes.lines` skips empty lines, and an empty line is what ends an event,
/// so Kip reads raw bytes and does the splitting itself.
public struct ServerSentEventParser: Sendable {
    private var line: [UInt8] = []
    private var dataLines: [String] = []
    private var eventName: String?
    private var lastWasCR = false

    public init() {}

    /// Feeds one byte; returns the event it finished, if any.
    public mutating func feed(_ byte: UInt8) -> ServerSentEvent? {
        // A line ends at LF, CR, or CRLF.
        if byte == 0x0A, lastWasCR {
            lastWasCR = false
            return nil
        }
        lastWasCR = byte == 0x0D
        if byte == 0x0A || byte == 0x0D {
            let text = String(decoding: line, as: UTF8.self)
            line.removeAll(keepingCapacity: true)
            return endLine(text)
        }
        line.append(byte)
        return nil
    }

    /// Feeds a chunk; returns every event it finished.
    public mutating func feed<S: Sequence>(_ bytes: S) -> [ServerSentEvent] where S.Element == UInt8 {
        bytes.compactMap { feed($0) }
    }

    private mutating func endLine(_ text: String) -> ServerSentEvent? {
        if text.isEmpty {
            defer {
                dataLines.removeAll()
                eventName = nil
            }
            guard !dataLines.isEmpty else { return nil }
            return ServerSentEvent(event: eventName, data: dataLines.joined(separator: "\n"))
        }
        if text.hasPrefix(":") { return nil } // a comment: `: connected`, keepalives
        let field: Substring
        var value: Substring
        if let colon = text.firstIndex(of: ":") {
            field = text[..<colon]
            value = text[text.index(after: colon)...]
            if value.first == " " { value = value.dropFirst() }
        } else {
            field = Substring(text)
            value = ""
        }
        switch field {
        case "data": dataLines.append(String(value))
        case "event": eventName = String(value)
        default: break // id, retry: planloop sends neither
        }
        return nil
    }
}
