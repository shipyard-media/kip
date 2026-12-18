import Foundation
import Observation

/// Everything Kip shows, kept in step with the agent on your Mac: the conversations, the messages of the
/// ones you've opened, what the agent is doing, and what's waiting for you.
@Observable
@MainActor
public final class ChatStore {
    public enum Connection: Equatable {
        /// No agent paired yet.
        case notSetUp
        case connecting
        case connected
        /// Paired, but the agent can't be reached right now.
        case offline(String)
    }

    public private(set) var connection: Connection
    public private(set) var address: AgentAddress?
    public private(set) var agent: AgentHealth?
    public private(set) var conversations: [ConversationSummary] = []
    public private(set) var messages: [String: [ChatMessage]] = [:]
    /// The run each conversation is waiting on.
    public private(set) var activeRuns: [String: String] = [:]
    /// What the agent is doing right now in a conversation ("Using shell.exec").
    public private(set) var activity: [String: String] = [:]
    /// The last run's error, shown under the conversation until you send again.
    public private(set) var runErrors: [String: String] = [:]
    /// Pending approvals and questions, oldest first.
    public private(set) var approvals: [Approval] = []
    /// A failed action to show once (approving after it expired, for instance).
    public var alert: String?
    /// Small previews of photos in conversations, by attachment id.
    public private(set) var previews: [String: Data] = [:]

    /// Kip's own way to reach your Mac from anywhere, when the app has one. Set it before
    /// `start()`.
    public var network: (any PrivateNetwork)? {
        didSet {
            if let address, service is AgentClient {
                service = AgentClient(address: address, network: network)
            }
        }
    }
    private var service: (any AgentService)?
    private var streamTask: Task<Void, Never>?
    private let saved: AddressStore?
    private var opened: Set<String> = []
    /// Photos and files in messages that haven't reached your Mac yet, kept for Try Again.
    private var outgoing: [String: OutgoingAttachment] = [:]
    /// Copies of photos and files opened from a conversation, for Quick Look.
    private var files: [String: URL] = [:]
    private var loadingPreviews: Set<String> = []

    /// A store with no agent and nothing saved: for previews and tests.
    public init(service: (any AgentService)? = nil, address: AgentAddress? = nil) {
        self.service = service
        self.address = address
        self.saved = nil
        connection = service == nil ? .notSetUp : .connecting
    }

    private init(saved: AddressStore) {
        self.saved = saved
        if let address = saved.load() {
            self.address = address
            service = AgentClient(address: address)
            connection = .connecting
        } else {
            connection = .notSetUp
        }
    }

    /// The app's store: the paired agent from the Keychain, or the demo agent when the
    /// environment has `KIP_DEMO=1` (screenshots, previews). The demo screens `pairing` and
    /// `unpaired` start with nothing paired, the way a new iPhone does.
    public static func live(environment: [String: String] = ProcessInfo.processInfo.environment) -> ChatStore {
        if environment["KIP_DEMO"] == "1" {
            if DemoAgent.unpairedScreens.contains(environment["KIP_DEMO_SCREEN"] ?? "") {
                return ChatStore()
            }
            return ChatStore(service: DemoAgent(), address: DemoAgent.address)
        }
        return ChatStore(saved: .shared)
    }

    public var isSetUp: Bool { address != nil }

    public var isConnected: Bool { connection == .connected }

    public var pendingApprovals: [Approval] { approvals.filter(\.isPending) }

    /// Whether your Mac takes photos and files. An older agent doesn't, so Kip doesn't offer them.
    public var canAttach: Bool { agent?.capabilities.contains("attachments") ?? false }

    // MARK: Connecting

    /// Starts listening to the agent and loads the conversation list.
    public func start() {
        guard let service, streamTask == nil else { return }
        connection = .connecting
        let stream = service.events()
        streamTask = Task { [weak self] in
            for await update in stream {
                guard let self else { return }
                self.handle(update)
            }
        }
        Task { await refresh() }
    }

    public func stop() {
        streamTask?.cancel()
        streamTask = nil
    }

    /// Checks the agent answers with this address and token, then saves them and connects.
    public func connect(to address: AgentAddress) async throws {
        let client = AgentClient(address: address, network: network)
        let health = try await client.health()
        stop()
        saved?.save(address)
        self.address = address
        service = client
        agent = health
        conversations = []
        messages = [:]
        opened = []
        approvals = []
        start()
    }

    /// Pairs this device using a one-time code from your Mac's QR code, then connects. The
    /// code becomes this device's own token, which your Mac can remove on its own later.
    public func pair(with invite: PairingInvite, deviceName: String) async throws {
        let address = try await AgentClient.pair(invite, name: deviceName, network: network)
        try await connect(to: address)
    }

    // MARK: Paired devices (your Mac only)

    /// The devices paired with your Mac. Throws `AgentError.notAllowed` anywhere but the Mac
    /// that runs the agent, which is how Settings knows whether to offer pairing.
    public func pairedDevices() async throws -> [PairedDevice] {
        guard let service else { throw AgentError.notConnected }
        return try await service.devices()
    }

    public func newPairingCode() async throws -> PairingOffer {
        guard let service else { throw AgentError.notConnected }
        return try await service.newPairingCode()
    }

    public func removeDevice(_ id: String) async throws {
        guard let service else { throw AgentError.notConnected }
        try await service.removeDevice(id)
    }

    /// Forgets the token and stops listening.
    public func disconnect() {
        stop()
        saved?.clear()
        service = nil
        address = nil
        agent = nil
        connection = .notSetUp
        conversations = []
        messages = [:]
        approvals = []
        activeRuns = [:]
        activity = [:]
        opened = []
        previews = [:]
        outgoing = [:]
        files = [:]
    }

    /// Reloads the conversation list, the approvals and every open conversation.
    public func refresh() async {
        guard let service else { return }
        do {
            if agent == nil { agent = try await service.health() }
            async let list = service.conversations()
            async let waiting = service.approvals()
            let (convs, pending) = try await (list, waiting)
            conversations = convs.sorted { ($0.updated ?? .distantPast) > ($1.updated ?? .distantPast) }
            // exeat's records don't say which conversation is waiting; keep what the event said.
            let known = Dictionary(approvals.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
            approvals = pending.filter(\.isPending).map { a in
                var a = a
                if a.conv == nil { a.conv = known[a.id]?.conv }
                if a.run == nil { a.run = known[a.id]?.run }
                return a
            }.sorted { ($0.created ?? .distantPast) < ($1.created ?? .distantPast) }
            for conv in convs {
                if let run = conv.activeRun { activeRuns[conv.id] = run } else { activeRuns[conv.id] = nil }
            }
            for conv in opened { await load(conv) }
        } catch {
            note(error)
        }
    }

    // MARK: Conversations

    public func title(of conv: String) -> String {
        conversations.first { $0.id == conv }?.title ?? String(localized: "New Message")
    }

    /// Loads a conversation's messages the first time you open it.
    public func open(_ conv: String) async {
        guard !opened.contains(conv) else { return }
        opened.insert(conv)
        await load(conv)
    }

    private func load(_ conv: String) async {
        guard let service else { return }
        do {
            let history = try await service.history(conv)
            let local = (messages[conv] ?? []).filter { $0.status != .sent }
            let saved = history.messages
            // Keep what's still on its way (a reply streaming in, a message being sent).
            messages[conv] = saved + local.filter { m in
                !saved.contains { $0.run == m.run && $0.role == m.role && $0.text == m.text }
            }
            if let run = history.activeRun { activeRuns[conv] = run }
        } catch {
            note(error)
        }
    }

    /// Sends a message, with any photos and files, starting a conversation first when `conv`
    /// is nil. Returns the conversation it went to.
    @discardableResult
    public func send(_ text: String, attachments: [OutgoingAttachment] = [], in conv: String?) async -> String? {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty || !attachments.isEmpty, let service else { return conv }
        let title = text.isEmpty ? attachments.first?.name ?? "" : text
        var target = conv
        if target == nil {
            do {
                let id = try await service.createConversation()
                conversations.insert(ConversationSummary(id: id, title: String(title.prefix(60)), updated: Date()), at: 0)
                opened.insert(id)
                messages[id] = []
                target = id
            } catch {
                alert = message(for: error)
                return nil
            }
        }
        guard let target else { return nil }
        for a in attachments {
            outgoing[a.id] = a
            if let thumbnail = a.thumbnail { previews[a.id] = thumbnail }
        }
        let local = ChatMessage(id: "local-\(UUID().uuidString)", role: .user, text: text, date: Date(),
                                status: .sending, attachments: attachments.map(\.attachment))
        messages[target, default: []].append(local)
        runErrors[target] = nil
        bump(target, title: title)
        await deliver(local.id, in: target)
        return target
    }

    /// Uploads what's still only on this device, then posts the message. A failure leaves
    /// the message to try again, keeping what already reached your Mac.
    private func deliver(_ id: String, in conv: String) async {
        guard let service, let local = messages[conv]?.first(where: { $0.id == id }) else { return }
        do {
            var ids: [String] = []
            for attachment in local.attachments {
                guard attachment.isLocal else {
                    ids.append(attachment.id)
                    continue
                }
                guard let pending = outgoing[attachment.id] else { throw AttachmentProblem.unreadable(attachment.name) }
                let uploaded = try await service.upload(pending, to: conv)
                ids.append(uploaded.id)
                if let preview = previews[attachment.id] { previews[uploaded.id] = preview }
                outgoing[attachment.id] = nil
                update(id, in: conv) { message in
                    if let i = message.attachments.firstIndex(where: { $0.id == attachment.id }) {
                        message.attachments[i] = uploaded
                    }
                }
            }
            let run: String
            if ids.isEmpty {
                run = try await service.send(local.text, to: conv)
            } else {
                run = try await service.send(local.text, attachments: ids, to: conv)
            }
            update(id, in: conv) {
                $0.status = .sent
                $0.run = run
            }
            if activeRuns[conv] == nil { activeRuns[conv] = run }
        } catch {
            update(id, in: conv) { $0.status = .failed(self.message(for: error)) }
        }
    }

    /// Sends a message that failed again.
    public func retry(_ message: ChatMessage, in conv: String) async {
        guard let i = messages[conv]?.firstIndex(where: { $0.id == message.id }) else { return }
        var again = messages[conv]!.remove(at: i)
        again.status = .sending
        again.date = Date()
        messages[conv, default: []].append(again)
        runErrors[conv] = nil
        await deliver(again.id, in: conv)
    }

    // MARK: Photos and files

    /// A small preview of a photo, or a video's first frame, fetched from your Mac the first
    /// time. A big video waits until you open it.
    public func loadPreview(of attachment: Attachment, in conv: String) async {
        guard attachment.isImage || attachment.isVideo, previews[attachment.id] == nil, !attachment.isLocal,
              !loadingPreviews.contains(attachment.id), let service else { return }
        loadingPreviews.insert(attachment.id)
        defer { loadingPreviews.remove(attachment.id) }
        if attachment.isVideo {
            guard attachment.size <= AttachmentLimits.videoPreviewBytes else { return }
            await loadPoster(of: attachment, in: conv)
            return
        }
        guard let data = try? await service.attachmentData(attachment.id, in: conv) else { return }
        #if canImport(ImageIO) && canImport(UniformTypeIdentifiers)
        previews[attachment.id] = AttachmentPreparer.thumbnail(of: data) ?? data
        #else
        previews[attachment.id] = data
        #endif
    }

    /// A video's first frame, from a copy on this device. Also called once a big video has
    /// been opened, so its bubble shows a frame from then on.
    public func loadPoster(of attachment: Attachment, in conv: String) async {
        #if canImport(AVFoundation) && canImport(ImageIO) && canImport(UniformTypeIdentifiers)
        guard attachment.isVideo, previews[attachment.id] == nil,
              let url = try? await file(for: attachment, in: conv) else { return }
        if let poster = await VideoPreparer.poster(of: url) { previews[attachment.id] = poster }
        #endif
    }

    /// A copy of a photo or file on this device, named as it was sent, for Quick Look and
    /// Share. Throws when your Mac can't be reached.
    public func file(for attachment: Attachment, in conv: String) async throws -> URL {
        if let url = files[attachment.id], FileManager.default.fileExists(atPath: url.path) { return url }
        let data: Data
        if let pending = outgoing[attachment.id] {
            data = pending.data
        } else {
            guard let service else { throw AgentError.notConnected }
            data = try await service.attachmentData(attachment.id, in: conv)
        }
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("Attachments", isDirectory: true)
            .appendingPathComponent(attachment.id, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent(AttachmentNames.clean(attachment.name, fallback: attachment.displayName))
        try data.write(to: url, options: .atomic)
        files[attachment.id] = url
        return url
    }

    /// Asks the agent to stop the run in this conversation.
    public func stopRun(in conv: String) async {
        guard let service, let run = activeRuns[conv] else { return }
        do {
            try await service.cancel(run: run)
        } catch {
            alert = message(for: error)
        }
    }

    public func isWorking(in conv: String) -> Bool {
        activeRuns[conv] != nil
    }

    /// True while the agent is working but hasn't started writing its reply.
    public func isThinking(in conv: String) -> Bool {
        guard let run = activeRuns[conv] else { return false }
        return !(messages[conv] ?? []).contains { $0.run == run && $0.role == .assistant && $0.status == .streaming }
    }

    // MARK: Approvals

    public func approvals(in conv: String) -> [Approval] {
        pendingApprovals.filter { $0.conv == conv }
    }

    public func approve(_ approval: Approval) async {
        await decide(approval) { try await $0.approve(approval.id) }
    }

    public func deny(_ approval: Approval) async {
        await decide(approval) { try await $0.deny(approval.id) }
    }

    public func answer(_ approval: Approval, with text: String) async {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        await decide(approval) { try await $0.answer(approval.id, with: text) }
    }

    private func decide(_ approval: Approval, _ call: (any AgentService) async throws -> Void) async {
        guard let service else { return }
        let before = approvals
        approvals.removeAll { $0.id == approval.id }
        do {
            try await call(service)
        } catch {
            approvals = before
            alert = message(for: error)
            if case AgentError.server(404, _) = error {
                approvals.removeAll { $0.id == approval.id }
            }
        }
    }

    // MARK: Events

    func handle(_ update: AgentStreamUpdate) {
        switch update {
        case .connected:
            let wasOffline = connection != .connected
            connection = .connected
            if wasOffline { Task { await refresh() } }
        case .disconnected(let why):
            connection = .offline(why)
        case .event(let event):
            apply(event)
        }
    }

    /// Applies one event from planloopd. Internal so tests can drive it.
    func apply(_ event: AgentEvent) {
        switch event {
        case .run(let run):
            if run.isRunning {
                activeRuns[run.conv] = run.id
                runErrors[run.conv] = nil
                bump(run.conv, title: nil)
            } else {
                if activeRuns[run.conv] == run.id { activeRuns[run.conv] = nil }
                activity[run.conv] = nil
                finish(run: run.id, in: run.conv)
                if run.state == "error" {
                    runErrors[run.conv] = run.error ?? String(localized: "Something went wrong.")
                }
                bump(run.conv, title: nil)
            }
        case .message(let conv, let run, let delta, let content):
            receive(conv: conv, run: run, delta: delta, content: content)
        case .tool(let conv, _, let tool, let state, _, _):
            guard let conv else { return }
            activity[conv] = state == "finished" ? nil : tool
        case .approval(let approval):
            approvals.removeAll { $0.id == approval.id }
            if approval.isPending {
                approvals.append(approval)
            }
        case .file(let conv, let run, let tc, let text, let attachments):
            receiveFile(conv: conv, run: run, tc: tc, text: text, attachments: attachments)
        case .notify(let conv, let run, let text):
            guard let conv else { return }
            messages[conv, default: []].append(
                ChatMessage(id: "note-\(UUID().uuidString)", role: .assistant, text: text, run: run, date: Date())
            )
        case .lagged:
            Task { await refresh() }
        }
    }

    private func receive(conv: String, run: String, delta: String?, content: String?) {
        var list = messages[conv] ?? []
        let streaming = list.lastIndex { $0.run == run && $0.role == .assistant && $0.status == .streaming }
        if let content {
            if let i = streaming {
                list[i].text = content
                list[i].status = .sent
            } else if !list.contains(where: { $0.run == run && $0.role == .assistant && $0.text == content }) {
                list.append(ChatMessage(id: "\(run)-\(list.count)", role: .assistant, text: content, run: run, date: Date()))
            }
        } else if let delta {
            if let i = streaming {
                list[i].text += delta
            } else {
                list.append(ChatMessage(id: "\(run)-\(list.count)", role: .assistant, text: delta, run: run, date: Date(), status: .streaming))
            }
        }
        messages[conv] = list
    }

    /// Something the agent sent you. It goes before the reply it's still writing, which is
    /// where your Mac's history puts it too.
    private func receiveFile(conv: String, run: String?, tc: String?, text: String, attachments: [Attachment]) {
        var list = messages[conv] ?? []
        let id = "file-\(tc ?? UUID().uuidString)"
        guard !list.contains(where: { $0.id == id }) else { return }
        let message = ChatMessage(id: id, role: .assistant, text: text, run: run, date: Date(), attachments: attachments)
        if let run, let i = list.lastIndex(where: { $0.run == run && $0.role == .assistant && $0.status == .streaming }) {
            list.insert(message, at: i)
        } else {
            list.append(message)
        }
        messages[conv] = list
    }

    private func finish(run: String, in conv: String) {
        guard var list = messages[conv] else { return }
        for i in list.indices where list[i].run == run && list[i].status == .streaming {
            list[i].status = .sent
        }
        messages[conv] = list
    }

    // MARK: Helpers

    private func update(_ id: String, in conv: String, _ change: (inout ChatMessage) -> Void) {
        guard let i = messages[conv]?.firstIndex(where: { $0.id == id }) else { return }
        change(&messages[conv]![i])
    }

    /// Moves a conversation to the top of the list.
    private func bump(_ conv: String, title: String?) {
        if let i = conversations.firstIndex(where: { $0.id == conv }) {
            var c = conversations.remove(at: i)
            c.updated = Date()
            if c.title == nil, let title { c.title = String(title.prefix(60)) }
            conversations.insert(c, at: 0)
        } else {
            conversations.insert(ConversationSummary(id: conv, title: title.map { String($0.prefix(60)) }, updated: Date()), at: 0)
        }
    }

    private func note(_ error: Error) {
        if case AgentError.unauthorized = error {
            connection = .offline(message(for: error))
        } else if connection != .connected {
            connection = .offline(message(for: error))
        }
    }

    private nonisolated func message(for error: Error) -> String {
        (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
    }
}
