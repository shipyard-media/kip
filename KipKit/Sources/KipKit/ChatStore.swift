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

    private var service: (any AgentService)?
    private var streamTask: Task<Void, Never>?
    private let saved: AddressStore?
    private var opened: Set<String> = []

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
        let client = AgentClient(address: address)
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
        let address = try await AgentClient.pair(invite, name: deviceName)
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
    }

    /// Reloads the conversation list, the approvals and every open conversation.
    public func refresh() async {
        guard let service else { return }
        do {
            if agent == nil { agent = try await service.health() }
            async let list = service.conversations()
            async let waiting = service.approvals()
            let (convs, pending) = try await (list, waiting)
            // The agent keeps your own order, like channels: new conversations on top, and a
            // reply never moves one.
            conversations = convs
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

    /// Sends a message, starting a conversation first when `conv` is nil. Returns the
    /// conversation it went to.
    @discardableResult
    public func send(_ text: String, in conv: String?) async -> String? {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, let service else { return conv }
        var target = conv
        if target == nil {
            do {
                let id = try await service.createConversation()
                conversations.insert(ConversationSummary(id: id, title: String(text.prefix(60)), updated: Date()), at: 0)
                opened.insert(id)
                messages[id] = []
                target = id
            } catch {
                alert = message(for: error)
                return nil
            }
        }
        guard let target else { return nil }
        let local = ChatMessage(id: "local-\(UUID().uuidString)", role: .user, text: text, date: Date(), status: .sending)
        messages[target, default: []].append(local)
        runErrors[target] = nil
        bump(target, title: text)
        do {
            let run = try await service.send(text, to: target)
            update(local.id, in: target) {
                $0.status = .sent
                $0.run = run
            }
            if activeRuns[target] == nil { activeRuns[target] = run }
        } catch {
            update(local.id, in: target) { $0.status = .failed(self.message(for: error)) }
        }
        return target
    }

    /// Sends a message that failed again.
    public func retry(_ message: ChatMessage, in conv: String) async {
        messages[conv]?.removeAll { $0.id == message.id }
        await send(message.text, in: conv)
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

    // MARK: Renaming, deleting and arranging

    /// Names a conversation on every device. A blank name goes back to the agent's name for it.
    public func rename(_ conv: String, to name: String) async {
        guard let service, let i = conversations.firstIndex(where: { $0.id == conv }) else { return }
        let name = name.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        let before = conversations[i]
        let unchanged = name.isEmpty ? !before.renamed : (before.renamed && before.title == name)
        if unchanged { return }
        if !name.isEmpty {
            conversations[i].title = name
            conversations[i].renamed = true
        }
        do {
            let now = try await service.renameConversation(conv, to: name.isEmpty ? nil : name)
            if let j = conversations.firstIndex(where: { $0.id == conv }) {
                conversations[j].title = now.title
                conversations[j].renamed = now.renamed
            }
        } catch {
            if let j = conversations.firstIndex(where: { $0.id == conv }) {
                conversations[j].title = before.title
                conversations[j].renamed = before.renamed
            }
            alert = message(for: error)
        }
    }

    /// Deletes a conversation from your Mac and every device, stopping anything running in it
    /// first. It leaves the list at once and comes back if your Mac says no.
    public func delete(_ conv: String) async {
        guard let service, let i = conversations.firstIndex(where: { $0.id == conv }) else { return }
        let row = conversations[i]
        forget(conv)
        do {
            try await service.deleteConversation(conv)
        } catch AgentError.server(404, _) {
            // Already gone: deleted on another device.
        } catch {
            if !conversations.contains(where: { $0.id == conv }) {
                conversations.insert(row, at: min(i, conversations.count))
            }
            alert = message(for: error)
        }
    }

    /// Moves conversations in the list (SwiftUI's `onMove`) and saves the order for every device.
    public func move(fromOffsets source: IndexSet, toOffset destination: Int) async {
        guard let service else { return }
        let before = conversations
        conversations = Self.moving(conversations, fromOffsets: source, toOffset: destination)
        guard conversations.map(\.id) != before.map(\.id) else { return }
        do {
            let saved = try await service.reorderConversations(conversations.map(\.id))
            arrange(saved.map(\.id))
        } catch {
            conversations = before
            alert = message(for: error)
        }
    }

    /// SwiftUI's `move(fromOffsets:toOffset:)`, which KipKit can't import: the rows at `source`
    /// go, in order, before the row that was at `destination` (the end when it's the count).
    static func moving<T>(_ list: [T], fromOffsets source: IndexSet, toOffset destination: Int) -> [T] {
        let moved = source.filter { $0 < list.count }.map { list[$0] }
        var rest: [T] = []
        var insertAt = 0
        for (i, item) in list.enumerated() where !source.contains(i) {
            if i < destination { insertAt += 1 }
            rest.append(item)
        }
        rest.insert(contentsOf: moved, at: min(insertAt, rest.count))
        return rest
    }

    /// Puts the list in this order; conversations it doesn't name stay on top.
    private func arrange(_ order: [String]) {
        let placed = Dictionary(order.enumerated().map { ($1, $0) }, uniquingKeysWith: { a, _ in a })
        let unplaced = conversations.filter { placed[$0.id] == nil }
        let ordered = conversations.filter { placed[$0.id] != nil }.sorted { placed[$0.id]! < placed[$1.id]! }
        conversations = unplaced + ordered
    }

    /// Drops everything kept about a conversation that no longer exists.
    private func forget(_ conv: String) {
        conversations.removeAll { $0.id == conv }
        messages[conv] = nil
        opened.remove(conv)
        activeRuns[conv] = nil
        activity[conv] = nil
        runErrors[conv] = nil
        approvals.removeAll { $0.conv == conv }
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
        case .notify(let conv, let run, let text):
            guard let conv else { return }
            messages[conv, default: []].append(
                ChatMessage(id: "note-\(UUID().uuidString)", role: .assistant, text: text, run: run, date: Date())
            )
        case .lagged:
            Task { await refresh() }
        case .conversationRenamed(let conv, let title, let renamed):
            if let i = conversations.firstIndex(where: { $0.id == conv }) {
                conversations[i].title = title
                conversations[i].renamed = renamed
            }
        case .conversationDeleted(let conv):
            forget(conv)
        case .conversationsReordered(let order):
            arrange(order)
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

    /// Notes new activity in a conversation. It keeps its place in the list, which is yours to
    /// arrange; one the list doesn't have yet goes on top.
    private func bump(_ conv: String, title: String?) {
        if let i = conversations.firstIndex(where: { $0.id == conv }) {
            conversations[i].updated = Date()
            if conversations[i].title == nil, let title { conversations[i].title = String(title.prefix(60)) }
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
