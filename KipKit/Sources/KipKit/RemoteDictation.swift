import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Why the Mac can't take dictation right now. Kip then uses this device's own dictation, so
/// none of these is shown as an error.
public enum RemoteDictationError: Error, Equatable, Sendable {
    /// This device doesn't reach the Mac through Kip's own door, or the Mac didn't answer.
    case unreachable
    /// Dictation is turned off in Kip on the Mac.
    case off
    /// The Mac is still getting dictation ready (its first download).
    case preparing
    /// The Mac is already taking as much dictation as it can.
    case busy
    /// The Mac doesn't know this device anymore.
    case unpaired

    init(reason: String?) {
        switch reason {
        case "off": self = .off
        case "preparing": self = .preparing
        case "busy": self = .busy
        case "unpaired": self = .unpaired
        default: self = .unreachable
        }
    }
}

/// One dictation sent to Kip on the Mac (`DictationWire`). Open it, send audio as it comes,
/// then `finish()` for the last words.
public final class RemoteDictation: @unchecked Sendable {
    public enum Update: Equatable, Sendable {
        /// `settled` won't change; `pending` may.
        case text(settled: String, pending: String)
        /// The connection ended before the last words (`finish()` throws then too).
        case lost
    }

    /// How long to wait for the Mac to say it's ready before using this device's own dictation.
    public static let answerTimeout: Duration = .seconds(3)

    public let updates: AsyncStream<Update>
    private let continuation: AsyncStream<Update>.Continuation
    private let task: URLSessionWebSocketTask
    private let outgoing: AsyncStream<URLSessionWebSocketTask.Message>.Continuation
    private let lock = NSLock()
    private var finalText: CheckedContinuation<String, Error>?
    /// How it ended, once it has.
    private var outcome: Result<String, Error>?
    private var isFinishing = false
    private var buffer: [Float] = []

    private init(task: URLSessionWebSocketTask) {
        self.task = task
        (updates, continuation) = AsyncStream.makeStream(of: Update.self, bufferingPolicy: .bufferingNewest(8))
        let (out, outContinuation) = AsyncStream.makeStream(of: URLSessionWebSocketTask.Message.self)
        outgoing = outContinuation
        // One sender, so audio arrives in order.
        Task { [task] in
            for await message in out {
                do { try await task.send(message) } catch { break }
            }
        }
    }

    /// Connects to the Mac paired at `address` and waits for it to be ready. Throws
    /// `RemoteDictationError` when it can't take dictation now.
    public static func open(address: AgentAddress, network: (any PrivateNetwork)?, language: String?) async throws -> RemoteDictation {
        let task = try await connect(address: address, network: network)
        do {
            try await task.send(.string(DictationMessage.hello(token: address.token, language: language).encoded()))
            let answer = try await firstAnswer(from: task)
            guard answer.type == .ready else {
                throw RemoteDictationError(reason: answer.reason)
            }
        } catch {
            task.cancel(with: .goingAway, reason: nil)
            throw (error as? RemoteDictationError) ?? .unreachable
        }
        let dictation = RemoteDictation(task: task)
        dictation.receive()
        return dictation
    }

    /// Asks the Mac whether it would take dictation, without sending any audio.
    public static func check(address: AgentAddress, network: (any PrivateNetwork)?) async -> RemoteDictationError? {
        do {
            let task = try await connect(address: address, network: network)
            defer { task.cancel(with: .normalClosure, reason: nil) }
            try await task.send(.string(DictationMessage.hello(token: address.token, language: nil).encoded()))
            let answer = try await firstAnswer(from: task)
            return answer.type == .ready ? nil : RemoteDictationError(reason: answer.reason)
        } catch {
            return (error as? RemoteDictationError) ?? .unreachable
        }
    }

    /// Adds 16 kHz mono samples. They go in pieces of about 100 ms.
    public func send(_ samples: [Float]) {
        let frames: [[Float]] = lock.withLock {
            guard outcome == nil else { return [] }
            buffer += samples
            var out: [[Float]] = []
            while buffer.count >= DictationWire.frameSamples {
                out.append(Array(buffer.prefix(DictationWire.frameSamples)))
                buffer.removeFirst(DictationWire.frameSamples)
            }
            return out
        }
        for frame in frames { outgoing.yield(.data(PCM16.encode(frame))) }
    }

    /// Sends what's left, asks for the last words and waits for them.
    public func finish() async throws -> String {
        let rest: [Float] = lock.withLock {
            isFinishing = true
            defer { buffer = [] }
            return buffer
        }
        if !rest.isEmpty { outgoing.yield(.data(PCM16.encode(rest))) }
        outgoing.yield(.string(DictationMessage.stop.encoded()))
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (c: CheckedContinuation<String, Error>) in
                let already = lock.withLock { () -> Result<String, Error>? in
                    if let outcome { return outcome }
                    finalText = c
                    return nil
                }
                if let already { c.resume(with: already) }
            }
        } onCancel: { [weak self] in
            self?.cancel()
        }
    }

    /// Hangs up without waiting for the last words.
    public func cancel() {
        task.cancel(with: .goingAway, reason: nil)
        end(with: .failure(RemoteDictationError.unreachable))
    }

    // MARK: Plumbing

    private static func connect(address: AgentAddress, network: (any PrivateNetwork)?) async throws -> URLSessionWebSocketTask {
        guard let url = DictationWire.url(for: address), let network, !address.token.isEmpty else {
            throw RemoteDictationError.unreachable
        }
        let session: URLSession
        do {
            session = try await network.session()
        } catch {
            throw RemoteDictationError.unreachable
        }
        var request = URLRequest(url: url)
        request.timeoutInterval = 10
        let task = session.webSocketTask(with: request)
        task.maximumMessageSize = 1 << 20
        task.resume()
        return task
    }

    private static func firstAnswer(from task: URLSessionWebSocketTask) async throws -> DictationMessage {
        try await withThrowingTaskGroup(of: DictationMessage.self) { group in
            group.addTask {
                guard case .string(let text) = try await task.receive(),
                      let message = DictationMessage.decode(text)
                else { throw RemoteDictationError.unreachable }
                return message
            }
            group.addTask {
                try await Task.sleep(for: answerTimeout)
                task.cancel(with: .goingAway, reason: nil)
                throw RemoteDictationError.unreachable
            }
            defer { group.cancelAll() }
            guard let first = try await group.next() else { throw RemoteDictationError.unreachable }
            return first
        }
    }

    private func receive() {
        Task { [weak self, task] in
            while true {
                let message: URLSessionWebSocketTask.Message
                do {
                    message = try await task.receive()
                } catch {
                    self?.end(with: .failure(RemoteDictationError.unreachable))
                    return
                }
                guard let self else { return }
                guard case .string(let text) = message, let m = DictationMessage.decode(text) else { continue }
                switch m.type {
                case .text:
                    continuation.yield(.text(settled: m.text ?? "", pending: m.pending ?? ""))
                case .final:
                    end(with: .success(m.text ?? ""))
                    task.cancel(with: .normalClosure, reason: nil)
                    return
                case .error, .unavailable:
                    end(with: .failure(RemoteDictationError(reason: m.reason)))
                    task.cancel(with: .normalClosure, reason: nil)
                    return
                default:
                    continue
                }
            }
        }
    }

    private func end(with result: Result<String, Error>) {
        let (first, waiting, finishing) = lock.withLock { () -> (Bool, CheckedContinuation<String, Error>?, Bool) in
            guard outcome == nil else { return (false, nil, false) }
            outcome = result
            defer { finalText = nil }
            return (true, finalText, isFinishing)
        }
        guard first else { return }
        // Lost mid-dictation: the caller carries on another way. Once it asked for the last
        // words, `finish()` says so instead.
        if case .failure = result, !finishing { continuation.yield(.lost) }
        continuation.finish()
        outgoing.finish()
        waiting?.resume(with: result)
    }
}
