#if os(macOS)
import Darwin
import Foundation

/// One HTTP/1.1 request to exeat's own Unix socket on this Mac, for the few things that must
/// never cross the network or pass through the agent, like a connector's access token.
/// Blocking: call it off the main actor.
enum ExeatSocket {
    enum Failure: Error {
        case unreachable
        case badAnswer
    }

    /// The status and body of `method path` with an optional JSON body.
    static func request(method: String, path: String, body: Data?, socketPath: String,
                        timeout: Int = 15) throws -> (Int, Data) {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw Failure.unreachable }
        defer { close(fd) }

        var noSigPipe: Int32 = 1
        _ = setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &noSigPipe, socklen_t(MemoryLayout<Int32>.size))
        var limit = timeval(tv_sec: timeout, tv_usec: 0)
        withUnsafePointer(to: &limit) { ptr in
            _ = setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, ptr, socklen_t(MemoryLayout<timeval>.size))
            _ = setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, ptr, socklen_t(MemoryLayout<timeval>.size))
        }

        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let pathBytes = Array(socketPath.utf8)
        guard pathBytes.count < MemoryLayout.size(ofValue: addr.sun_path) else { throw Failure.unreachable }
        withUnsafeMutableBytes(of: &addr.sun_path) { raw in
            raw.copyBytes(from: pathBytes)
            raw[pathBytes.count] = 0
        }
        let connected = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard connected == 0 else { throw Failure.unreachable }

        var head = "\(method) \(path) HTTP/1.1\r\nHost: exeat\r\nConnection: close\r\n"
        let payload = body ?? Data()
        if body != nil { head += "Content-Type: application/json\r\n" }
        head += "Content-Length: \(payload.count)\r\n\r\n"
        var request = Data(head.utf8)
        request.append(payload)
        let sentAll = request.withUnsafeBytes { raw -> Bool in
            guard let base = raw.baseAddress else { return false }
            var offset = 0
            while offset < raw.count {
                let n = send(fd, base + offset, raw.count - offset, 0)
                if n <= 0 { return false }
                offset += n
            }
            return true
        }
        guard sentAll else { throw Failure.unreachable }

        var answer = Data()
        var buffer = [UInt8](repeating: 0, count: 16 * 1024)
        while answer.count < 4 * 1024 * 1024 {
            let n = recv(fd, &buffer, buffer.count, 0)
            if n <= 0 { break }
            answer.append(buffer, count: n)
        }
        return try parse(answer)
    }

    /// The status code and body of a whole `Connection: close` answer.
    static func parse(_ answer: Data) throws -> (Int, Data) {
        guard let end = answer.range(of: Data("\r\n\r\n".utf8)) else { throw Failure.badAnswer }
        let head = String(decoding: answer[answer.startIndex..<end.lowerBound], as: UTF8.self)
        let statusLine = head.components(separatedBy: "\r\n").first ?? ""
        let parts = statusLine.split(separator: " ")
        guard parts.count >= 2, let status = Int(parts[1]) else { throw Failure.badAnswer }
        return (status, Data(answer[end.upperBound...]))
    }
}
#endif
