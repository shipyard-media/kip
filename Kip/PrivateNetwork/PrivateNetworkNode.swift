import Foundation
import KipKit
import Network
import os
#if canImport(Libtailscale)
import Libtailscale
#endif

/// Kip's own node on your private network (Tailscale's tsnet, run inside the app). It needs
/// no VPN and no other app: only Kip's own connections use it.
///
/// - Its sign-in lives in `Application Support/PrivateNetwork`, never in Documents, and is left
///   out of backups. Signing out deletes it.
/// - Requests from Kip go through the node's SOCKS5 proxy on 127.0.0.1 (`session()`).
/// - On the Mac, the node also answers on the network's port 80 and passes each connection to
///   the agent's own port on this Mac (`forward(to:)`), so a phone reaches the Mac at
///   `http://kip-<mac>.<tailnet>.ts.net`. Only that one port is passed on: the agent's sign-in
///   routes listen on another loopback port, which nothing on the network can reach.
/// - With dictation on, the Mac also answers on `DictationWire.networkPort`, passed to Kip's
///   own dictation listener, which checks each phone's token with the agent first.
///
/// Built without the library (`scripts/build-libtailscale.sh` hasn't run), it says so and does
/// nothing else.
final class PrivateNetworkNode: PrivateNetwork, @unchecked Sendable {
    /// The network port the Mac answers phones on.
    static let port = 80

    static var isAvailable: Bool {
        #if canImport(Libtailscale)
        true
        #else
        false
        #endif
    }

    private let lock = NSLock()
    private var handle: Int32 = 0
    private var cached: (session: URLSession, proxyPort: UInt16)?
    #if os(macOS)
    /// The open doors, by the network port each answers on.
    private var forwarders: [Int: Forwarder] = [:]
    #endif

    /// Where the sign-in is kept.
    static var directory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appending(path: "PrivateNetwork", directoryHint: .isDirectory)
    }

    /// Whether this device has signed in before, so the node can start by itself at launch.
    static var hasSignedIn: Bool { PrivateNetworkStateFile.exists(in: directory) }

    /// What Kip's private network writes to the system log (Console, or
    /// `log stream --predicate 'subsystem == "com.toddw.Kip" && category == "PrivateNetwork"'`).
    /// Paths, states and errors only: never keys, sign-in pages or what's sent.
    static let log = Logger(subsystem: "com.toddw.Kip", category: "PrivateNetwork")

    var isRunning: Bool { lock.withLock { handle != 0 } }

    // MARK: Starting and stopping

    /// Starts the node and brings it up in the background. `up` waits for sign-in, so this
    /// returns at once; `status()` says how it's going.
    func start(hostName: String) throws {
        #if canImport(Libtailscale)
        try lock.withLock {
            guard handle == 0 else { return }
            var dir = Self.directory
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try? dir.setResourceValues(values)
            #if os(iOS)
            try? FileManager.default.setAttributes([.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication], ofItemAtPath: dir.path(percentEncoded: false))
            #endif
            // A phone that hangs up mid-reply must not take Kip down with it.
            signal(SIGPIPE, SIG_IGN)
            let folder = dir.path(percentEncoded: false)
            let saved = PrivateNetworkStateFile.size(in: dir).map { "found, \($0) bytes" } ?? "not found"
            Self.log.notice("Starting as \(hostName, privacy: .public) in \(folder, privacy: .public); saved sign-in \(saved, privacy: .public)")
            let h = tailscale_new()
            guard h > 0 else {
                Self.log.error("tailscale_new failed")
                throw NodeError("Kip couldn't start its private network.")
            }
            _ = tailscale_set_logfd(h, -1)
            _ = tailscale_set_dir(h, dir.path(percentEncoded: false))
            _ = tailscale_set_hostname(h, hostName)
            guard tailscale_start(h) == 0 else {
                let why = Self.message(h)
                Self.log.error("tailscale_start failed: \(why, privacy: .public)")
                _ = tailscale_close(h)
                throw NodeError(why)
            }
            handle = h
            Thread.detachNewThread {
                // Returns once signed in and connected, or with an error once closed.
                let result = tailscale_up(h)
                if result == 0 {
                    Self.log.notice("Joined the private network")
                } else {
                    let why = Self.message(h)
                    Self.log.notice("Stopped joining: \(why, privacy: .public)")
                }
            }
        }
        #else
        throw NodeError("This copy of Kip was built without its private network.")
        #endif
    }

    /// Stops the node. Its sign-in stays unless `forget` is set.
    func stop(forget: Bool = false) {
        #if os(macOS)
        let (h, doors) = lock.withLock { () -> (Int32, [Forwarder]) in
            defer { handle = 0; cached = nil; forwarders = [:] }
            return (handle, Array(forwarders.values))
        }
        doors.forEach { $0.stop() }
        #else
        let h = lock.withLock { () -> Int32 in
            defer { handle = 0; cached = nil }
            return handle
        }
        #endif
        #if canImport(Libtailscale)
        if h != 0 { _ = tailscale_close(h) }
        #endif
        let what = forget ? "Stopped, and forgot the sign-in" : "Stopped, sign-in kept"
        Self.log.notice("\(what, privacy: .public)")
        if forget {
            try? FileManager.default.removeItem(at: Self.directory)
        }
    }

    /// The node's state, or nil when it isn't running.
    func status() -> PrivateNetworkStatus? {
        #if canImport(Libtailscale)
        let h = lock.withLock { handle }
        guard h != 0 else { return nil }
        var out: UnsafeMutablePointer<CChar>?
        guard tailscale_status_json(h, &out) == 0, let out else { return nil }
        defer { free(out) }
        return PrivateNetworkStatus(json: Data(bytes: out, count: strlen(out)))
        #else
        return nil
        #endif
    }

    /// iOS can take back the proxy's port while Kip is in the background. When it has, the
    /// node has to start again (its sign-in is kept), and the next request gets a fresh session.
    func needsRestart() -> Bool {
        guard let port = lock.withLock({ cached?.proxyPort }) else { return false }
        return !Self.canConnect(toLoopbackPort: port)
    }

    // MARK: PrivateNetwork

    func session() async throws -> URLSession {
        #if canImport(Libtailscale)
        let (h, existing) = lock.withLock { (handle, cached?.session) }
        if let existing { return existing }
        guard h != 0 else { throw AgentError.privateNetworkOff }
        // Just after launch the node is still joining: give it a few seconds.
        var state = status()?.state
        for _ in 0..<40 where state == .starting || state == nil {
            try await Task.sleep(for: .milliseconds(250))
            state = status()?.state
        }
        guard state == .connected else { throw AgentError.privateNetworkOff }
        var addr = [CChar](repeating: 0, count: 64)
        var proxyCred = [CChar](repeating: 0, count: 33)
        var apiCred = [CChar](repeating: 0, count: 33)
        guard tailscale_loopback(h, &addr, addr.count, &proxyCred, &apiCred) == 0 else {
            Self.log.error("tailscale_loopback failed: \(Self.message(h), privacy: .public)")
            throw AgentError.unreachable("Kip's private network on this device isn't ready. Quit Kip and open it again.")
        }
        let address = String(cString: addr)
        guard let colon = address.lastIndex(of: ":"),
              let port = UInt16(address[address.index(after: colon)...]),
              let nwPort = NWEndpoint.Port(rawValue: port)
        else { throw AgentError.badResponse }
        let proxy = ProxyConfiguration(socksv5Proxy: .hostPort(host: "127.0.0.1", port: nwPort))
        proxy.applyCredential(username: "tsnet", password: String(cString: proxyCred))
        let config = URLSessionConfiguration.ephemeral
        config.proxyConfigurations = [proxy]
        config.timeoutIntervalForRequest = 20
        config.waitsForConnectivity = false
        config.httpAdditionalHeaders = ["Accept": "application/json"]
        let session = URLSession(configuration: config)
        return lock.withLock {
            // Another request may have made one meanwhile, or the node may have stopped.
            if let cached { return cached.session }
            if handle == h { cached = (session, port) }
            return session
        }
        #else
        throw AgentError.privateNetworkOff
        #endif
    }

    // MARK: The Mac's door for phones

    /// Answers on the network's `port` and passes each connection to `127.0.0.1:<target>`.
    /// Calling it again with another target moves the door.
    func forward(to target: UInt16) throws {
        try forward(networkPort: Self.port, to: target)
    }

    /// Answers on the network's `networkPort` and passes each connection to
    /// `127.0.0.1:<target>`: the agent's door (`port`), and dictation's
    /// (`DictationWire.networkPort`), which Kip on this Mac answers itself.
    func forward(networkPort: Int, to target: UInt16) throws {
        #if canImport(Libtailscale) && os(macOS)
        try lock.withLock {
            guard handle != 0 else { throw AgentError.privateNetworkOff }
            if let existing = forwarders[networkPort], existing.target == target { return }
            forwarders[networkPort]?.stop()
            forwarders[networkPort] = nil
            var listener: Int32 = 0
            guard tailscale_listen(handle, "tcp", ":\(networkPort)", &listener) == 0 else {
                throw NodeError(Self.message(handle))
            }
            let f = Forwarder(listener: listener, target: target)
            f.start()
            forwarders[networkPort] = f
        }
        #else
        throw NodeError("Only Kip on the Mac lets other devices in.")
        #endif
    }

    /// Stops answering on the network's `networkPort`.
    func closeDoor(networkPort: Int) {
        #if os(macOS)
        let door = lock.withLock { forwarders.removeValue(forKey: networkPort) }
        door?.stop()
        #endif
    }

    var isForwarding: Bool {
        #if os(macOS)
        lock.withLock { forwarders[Self.port] != nil }
        #else
        false
        #endif
    }

    // MARK: Helpers

    #if canImport(Libtailscale)
    private static func message(_ h: Int32) -> String {
        var buf = [CChar](repeating: 0, count: 512)
        _ = tailscale_errmsg(h, &buf, buf.count)
        let text = String(cString: buf)
        return text.isEmpty ? "Kip's private network stopped." : text
    }
    #endif

    private static func canConnect(toLoopbackPort port: UInt16) -> Bool {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { return false }
        defer { close(fd) }
        var addr = sockaddr_in()
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = port.bigEndian
        addr.sin_addr.s_addr = inet_addr("127.0.0.1")
        return withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) == 0
            }
        }
    }
}

struct NodeError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

#if os(macOS)
/// Passes connections from the private network to a port on this Mac, byte for byte. The
/// agent still checks each device's token on every request.
final class Forwarder: @unchecked Sendable {
    let listener: Int32
    let target: UInt16
    private let lock = NSLock()
    private var stopped = false

    init(listener: Int32, target: UInt16) {
        self.listener = listener
        self.target = target
    }

    func start() {
        let thread = Thread { [self] in acceptLoop() }
        thread.name = "Kip private network door"
        thread.start()
    }

    func stop() {
        lock.withLock { stopped = true }
        close(listener)
    }

    private var isStopped: Bool { lock.withLock { stopped } }

    private func acceptLoop() {
        while !isStopped {
            var p = pollfd(fd: listener, events: Int16(POLLIN), revents: 0)
            let ready = poll(&p, 1, 1000)
            if ready == 0 { continue }
            if ready < 0 || p.revents & Int16(POLLHUP | POLLERR | POLLNVAL) != 0 { break }
            #if canImport(Libtailscale)
            var conn: Int32 = 0
            guard tailscale_accept(listener, &conn) == 0 else { break }
            let target = self.target
            Thread.detachNewThread { Forwarder.join(conn, toLoopbackPort: target) }
            #else
            break
            #endif
        }
    }

    /// Connects `incoming` to `127.0.0.1:<port>` and copies both ways until both are done.
    private static func join(_ incoming: Int32, toLoopbackPort port: UInt16) {
        let outgoing = socket(AF_INET, SOCK_STREAM, 0)
        guard outgoing >= 0 else { close(incoming); return }
        var one: Int32 = 1
        setsockopt(outgoing, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))
        var addr = sockaddr_in()
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = port.bigEndian
        addr.sin_addr.s_addr = inet_addr("127.0.0.1")
        let connected = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(outgoing, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) == 0
            }
        }
        guard connected else { close(outgoing); close(incoming); return }
        setsockopt(incoming, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))
        pump(incoming, outgoing)
        close(incoming)
        close(outgoing)
    }

    /// Copies both ways on one thread until both sides are done. When one side stops sending,
    /// the other is told so (a half close); when that isn't possible, the connection ends.
    private static func pump(_ a: Int32, _ b: Int32) {
        var open = (a: true, b: true)
        var buffer = [UInt8](repeating: 0, count: 64 * 1024)
        while open.a || open.b {
            var fds = [
                pollfd(fd: open.a ? a : -1, events: Int16(POLLIN), revents: 0),
                pollfd(fd: open.b ? b : -1, events: Int16(POLLIN), revents: 0),
            ]
            let ready = poll(&fds, 2, -1)
            if ready < 0 {
                if errno == EINTR { continue }
                return
            }
            for (i, (from, to)) in [(a, b), (b, a)].enumerated() where fds[i].revents != 0 {
                let n = buffer.withUnsafeMutableBytes { read(from, $0.baseAddress, $0.count) }
                if n < 0 && (errno == EINTR || errno == EAGAIN) { continue }
                if n > 0 {
                    guard writeAll(to, buffer, count: n) else { return }
                    continue
                }
                if i == 0 { open.a = false } else { open.b = false }
                guard shutdown(to, SHUT_WR) == 0 else { return }
            }
        }
    }

    private static func writeAll(_ fd: Int32, _ buffer: [UInt8], count: Int) -> Bool {
        var sent = 0
        while sent < count {
            let m = buffer.withUnsafeBytes { write(fd, $0.baseAddress! + sent, count - sent) }
            if m < 0 && errno == EINTR { continue }
            if m <= 0 { return false }
            sent += m
        }
        return true
    }
}
#endif
