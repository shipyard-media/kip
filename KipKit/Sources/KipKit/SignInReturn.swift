import Foundation
import Network

/// Where a service's sign-in page sends the browser back to: an address on this device only,
/// `http://localhost:<port>/callback`, open while the page is. Services take that kind of
/// address from any app, and it works the same on iPhone and the Mac.
///
/// The page's answer is kept in `callback` for the Mac that runs the agent, which finishes the
/// sign-in; this device can't use it. The browser is then sent on to `scheme`, which closes the
/// system's sign-in sheet.
public final class SignInReturn: @unchecked Sendable {
    /// What the sign-in sheet waits for.
    public static let scheme = "com.toddw.kip.signin"
    static let path = "/callback"
    private static let longestRequest = 32 * 1024

    private let queue = DispatchQueue(label: "com.toddw.Kip.signin")
    private let lock = NSLock()
    private var listener: NWListener?
    private var port: UInt16?
    private var received: String?

    public init() {}

    deinit { listener?.cancel() }

    /// The whole address the browser came back to, once it has.
    public var callback: String? { lock.withLock { received } }

    /// Starts listening, and returns the address to give the service.
    public func start() async throws -> URL {
        let port = try await listen(on: .any)
        lock.withLock { self.port = port }
        guard let url = URL(string: Self.address(port: port)) else { throw AgentError.badResponse }
        return url
    }

    /// iPhone and iPad close an app's listeners while it's in the background, for example when
    /// you look up a sign-in code in Mail. Coming back opens the same address again.
    public func reopen() async {
        let (port, done) = lock.withLock { (self.port, received != nil) }
        guard let port, !done, let same = NWEndpoint.Port(rawValue: port) else { return }
        stop()
        // The port can take a moment to come free again.
        for _ in 0..<5 {
            if (try? await listen(on: same)) != nil { return }
            try? await Task.sleep(for: .milliseconds(200))
        }
    }

    public func stop() {
        let old = lock.withLock { () -> NWListener? in
            defer { listener = nil }
            return listener
        }
        old?.cancel()
    }

    static func address(port: UInt16) -> String { "http://localhost:\(port)\(path)" }

    private func listen(on port: NWEndpoint.Port) async throws -> UInt16 {
        let params = NWParameters(tls: nil, tcp: NWProtocolTCP.Options())
        // This device only: nothing on the network can reach it.
        params.requiredLocalEndpoint = NWEndpoint.hostPort(host: .ipv4(.loopback), port: port)
        params.allowLocalEndpointReuse = true
        let listener = try NWListener(using: params)
        listener.newConnectionHandler = { [weak self] connection in
            guard let self else { connection.cancel(); return }
            connection.start(queue: self.queue)
            self.read(connection, so: Data())
        }
        lock.withLock { self.listener = listener }
        let once = Once()
        return try await withCheckedThrowingContinuation { continuation in
            listener.stateUpdateHandler = { [weak listener] state in
                switch state {
                case .ready:
                    if let port = listener?.port?.rawValue, once.claim() {
                        continuation.resume(returning: port)
                    }
                case .failed(let error), .waiting(let error):
                    listener?.cancel()
                    if once.claim() { continuation.resume(throwing: error) }
                case .cancelled:
                    if once.claim() { continuation.resume(throwing: CancellationError()) }
                default:
                    break
                }
            }
            listener.start(queue: queue)
        }
    }

    private func read(_ connection: NWConnection, so far: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 8 * 1024) { [weak self] data, _, complete, error in
            var all = far
            if let data { all.append(data) }
            if all.range(of: Data("\r\n\r\n".utf8)) != nil {
                self?.answer(connection, String(decoding: all, as: UTF8.self))
            } else if complete || error != nil || self == nil || all.count > Self.longestRequest {
                connection.cancel()
            } else {
                self?.read(connection, so: all)
            }
        }
    }

    private func answer(_ connection: NWConnection, _ request: String) {
        let port = lock.withLock { self.port } ?? 0
        let found = Self.callback(in: request, port: port)
        if let found {
            // The first answer counts. The Mac checks that it belongs to this sign-in.
            lock.withLock { if received == nil { received = found } }
        }
        connection.send(content: Data(Self.reply(found: found != nil).utf8), contentContext: .finalMessage,
                        isComplete: true, completion: .contentProcessed { _ in connection.cancel() })
    }

    /// The address in a browser's request for the return page, or nil for any other request
    /// (a page's icon, say).
    static func callback(in request: String, port: UInt16) -> String? {
        let line = request.components(separatedBy: "\r\n").first ?? ""
        let parts = line.split(separator: " ")
        guard parts.count == 3, parts[0] == "GET", parts[1].hasPrefix(path + "?") else { return nil }
        return address(port: port) + String(parts[1].dropFirst(path.count))
    }

    static func reply(found: Bool) -> String {
        guard found else {
            return "HTTP/1.1 404 Not Found\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
        }
        let words = String(localized: "You can close this page and go back to Kip.")
        let page = "<!doctype html><meta charset=\"utf-8\"><meta name=\"viewport\" content=\"width=device-width\"><title>Kip</title><p style=\"font: -apple-system-body; text-align: center; margin-top: 20vh\">\(words)</p>"
        return "HTTP/1.1 302 Found\r\nLocation: \(scheme)://done\r\nContent-Type: text/html; charset=utf-8\r\n"
            + "Cache-Control: no-store\r\nContent-Length: \(page.utf8.count)\r\nConnection: close\r\n\r\n\(page)"
    }
}

/// Lets one of several callbacks through.
private final class Once: @unchecked Sendable {
    private let lock = NSLock()
    private var used = false

    func claim() -> Bool {
        lock.withLock {
            defer { used = true }
            return !used
        }
    }
}
