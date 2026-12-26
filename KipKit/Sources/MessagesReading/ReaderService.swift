#if os(macOS)
import Foundation
import Security

// How Kip and its Messages reader talk.
//
// The reader is an app of its own inside Kip ("Kip Messages"), which launchd starts when it's
// asked something and which quits when it's idle. That's what lets macOS give the Messages
// history to it alone, and to nothing else in Kip. It takes questions only from programs signed
// by the same developer as itself, and the asker checks the same about the reader.

/// The one call: a `MessagesRequest` in, a `MessagesAnswer` out, both as JSON.
@objc public protocol MessagesReaderCalls {
    func answer(_ request: Data, reply: @escaping (Data) -> Void)
}

public enum MessagesReader {
    /// The reader's app, in Kip.app/Contents/Helpers.
    public static let appName = "Kip Messages.app"

    /// The id of the app this program is part of: `com.toddw.Kip` for Kip itself and for
    /// everything inside it. A test copy of Kip with another id gets a reader of its own.
    public static func hostIdentifier(of executable: URL? = Bundle.main.executableURL) -> String? {
        guard let host = hostApp(of: executable) else { return nil }
        return Bundle(url: host)?.bundleIdentifier
    }

    /// The outermost app around this program.
    static func hostApp(of executable: URL?) -> URL? {
        guard var url = executable?.resolvingSymlinksInPath().standardizedFileURL else { return nil }
        var app: URL?
        while url.path != "/", !url.path.isEmpty {
            if url.pathExtension == "app" { app = url }
            url.deleteLastPathComponent()
        }
        return app
    }

    /// The name launchd knows the reader by. scripts/bundle-daemons.sh writes the same name into
    /// Kip.app/Contents/Library/LaunchAgents.
    public static func serviceName(host: String) -> String { host + ".Messages" }

    /// The Apple developer team this program is signed by; nil for a build without one.
    public static let team: String? = {
        var code: SecCode?
        guard SecCodeCopySelf([], &code) == errSecSuccess, let code else { return nil }
        var still: SecStaticCode?
        guard SecCodeCopyStaticCode(code, [], &still) == errSecSuccess, let still else { return nil }
        var info: CFDictionary?
        guard SecCodeCopySigningInformation(still, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess,
              let team = (info as? [String: Any])?[kSecCodeInfoTeamIdentifier as String] as? String
        else { return nil }
        return MessagesReader.signedBy(team: team) == nil ? nil : team
    }()

    /// "Signed by this team, with a certificate from Apple."
    static func signedBy(team: String) -> String? {
        guard team.count == 10, team.allSatisfy({ $0.isASCII && ($0.isNumber || $0.isUppercase) }) else { return nil }
        return "anchor apple generic and certificate leaf[subject.OU] = \"\(team)\""
    }

    /// What a program has to be signed as, to ask or to answer. Nil in a build without a team:
    /// then there's no telling who is asking, so the reader doesn't run at all.
    public static var requirement: String? { team.flatMap { signedBy(team: $0) } }
}

/// Asks the reader. Each question has a connection of its own.
public struct MessagesReaderClient: Sendable {
    public enum Failure: Error, Equatable {
        /// Not set up in this Mac login, or turned off in Login Items.
        case notRunning
        /// It took too long.
        case timedOut
        /// This copy of Kip isn't signed by a developer team.
        case unsigned
    }

    private let service: String?

    public init(host: String? = MessagesReader.hostIdentifier()) {
        service = host.map(MessagesReader.serviceName)
    }

    /// Asks, and waits for the answer. Never on the main thread.
    public func ask(_ request: MessagesRequest, seconds: Double = 20) throws -> MessagesAnswer {
        guard let service else { throw Failure.notRunning }
        guard let requirement = MessagesReader.requirement else { throw Failure.unsigned }
        let question = try JSONEncoder().encode(request)
        let connection = NSXPCConnection(machServiceName: service)
        connection.setCodeSigningRequirement(requirement)
        connection.remoteObjectInterface = NSXPCInterface(with: MessagesReaderCalls.self)
        let box = AnswerBox()
        connection.interruptionHandler = { box.finish(nil) }
        connection.invalidationHandler = { box.finish(nil) }
        connection.resume()
        defer { connection.invalidate() }
        let reader = connection.remoteObjectProxyWithErrorHandler { _ in box.finish(nil) } as? MessagesReaderCalls
        guard let reader else { throw Failure.notRunning }
        reader.answer(question) { box.finish($0) }
        guard box.done.wait(timeout: .now() + seconds) == .success else { throw Failure.timedOut }
        guard let data = box.answer, let answer = try? JSONDecoder().decode(MessagesAnswer.self, from: data) else { throw Failure.notRunning }
        return answer
    }

    /// Whether the reader can open the history now.
    public func status(seconds: Double = 3) -> Result<MessagesAnswer.Access, Failure> {
        do {
            return .success(try ask(.status, seconds: seconds).access)
        } catch let failure as Failure {
            return .failure(failure)
        } catch {
            return .failure(.notRunning)
        }
    }
}

/// The first answer or failure wins.
private final class AnswerBox: @unchecked Sendable {
    let done = DispatchSemaphore(value: 0)
    private let lock = NSLock()
    private var finished = false
    private(set) var answer: Data?

    func finish(_ data: Data?) {
        lock.lock()
        defer { lock.unlock() }
        guard !finished else { return }
        finished = true
        answer = data
        done.signal()
    }
}

/// The reader's side: answers one question at a time, and quits when nobody has asked for a
/// while.
public final class MessagesReaderServer: NSObject, NSXPCListenerDelegate, MessagesReaderCalls {
    static let idleSeconds: TimeInterval = 30

    private let archive: MessagesArchive
    private let queue = DispatchQueue(label: "com.toddw.Kip.Messages.reader")
    private var lastAsked = Date()
    private var idle: DispatchSourceTimer?

    public init(archive: MessagesArchive = MessagesArchive()) { self.archive = archive }

    /// Never returns.
    public static func run() -> Never {
        guard let host = MessagesReader.hostIdentifier(), let requirement = MessagesReader.requirement else { exit(1) }
        let listener = NSXPCListener(machServiceName: MessagesReader.serviceName(host: host))
        listener.setConnectionCodeSigningRequirement(requirement)
        let server = MessagesReaderServer()
        listener.delegate = server
        listener.resume()
        server.quitWhenIdle()
        withExtendedLifetime((listener, server)) { dispatchMain() }
    }

    public func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        connection.exportedInterface = NSXPCInterface(with: MessagesReaderCalls.self)
        connection.exportedObject = self
        connection.resume()
        return true
    }

    public func answer(_ request: Data, reply: @escaping (Data) -> Void) {
        queue.async { [self] in
            lastAsked = Date()
            let answer: MessagesAnswer
            if request.count <= 16_384, let question = try? JSONDecoder().decode(MessagesRequest.self, from: request) {
                answer = archive.answer(question)
            } else {
                answer = MessagesAnswer(problem: "That can't be asked.")
            }
            reply((try? JSONEncoder().encode(answer)) ?? Data())
            lastAsked = Date()
            if answer.access == .denied {
                // macOS tells a program about new access only when it starts again.
                queue.asyncAfter(deadline: .now() + 0.5) { exit(0) }
            }
        }
    }

    private func quitWhenIdle() {
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + 10, repeating: 10)
        timer.setEventHandler { [self] in
            if Date().timeIntervalSince(lastAsked) > Self.idleSeconds { exit(0) }
        }
        timer.resume()
        idle = timer
    }
}
#endif
