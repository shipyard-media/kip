#if os(macOS)
import Foundation
import MessagesReading

/// What Kip for Mac needs to know to set up its Messages reader.
public enum MessagesSetup {
    public enum History: Hashable, Sendable {
        /// Kip can read the messages in this Mac login.
        case ready
        /// macOS doesn't let it, or hasn't started the reader.
        case locked
        /// Nobody has used Messages in this Mac login.
        case empty
    }

    /// Asks the reader, which really tries to open the history. Never on the main thread.
    public static func history(seconds: Double) -> History {
        switch MessagesReaderClient().status(seconds: seconds) {
        case .success(.granted): return .ready
        case .success(.empty): return .empty
        default: return .locked
        }
    }

    /// Signed by a developer team. The reader answers only programs it can check.
    public static var isSigned: Bool { MessagesReader.team != nil }

    /// The name launchd knows the reader by; nil outside an app.
    public static var serviceName: String? { MessagesReader.hostIdentifier().map(MessagesReader.serviceName) }

    /// The reader's app, in Kip.app/Contents/Helpers.
    public static var appName: String { MessagesReader.appName }
}
#endif
