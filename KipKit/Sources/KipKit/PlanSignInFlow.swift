import Foundation
import Observation

/// Signing in to a plan of your own, from any of your devices, one step at a time (kip#137).
///
/// The person approves on the service's own page. The service's own program on the Mac finishes
/// and keeps the sign-in; Kip never sees a password. Some pages give a code to bring back
/// (Claude), others take a code that Kip shows (ChatGPT, Grok).
@MainActor
@Observable
public final class PlanSignInFlow {
    public enum Step: Equatable, Sendable {
        /// Asking the Mac.
        case checking
        /// The Mac is downloading what the plan signs in with.
        case gettingReady
        /// Only the person who set up Kip can add what it needs, on the Mac.
        case needsTheMac
        /// ChatGPT: a setting to turn on first, once.
        case settingFirst
        /// The page gives a code. Ready to open it.
        case approve
        /// The code is copied, or the page was closed: paste it. `refused`: the last one didn't work.
        case paste(refused: Bool)
        /// Kip handed over the code and waits.
        case finishing
        /// The page takes this code.
        case enter(code: String)
        case done
        /// The service closed the sign-in after its 15 minutes.
        case ranOut
        case failed(String)
    }

    public let plan: String
    public let name: String
    public private(set) var step: Step = .checking
    /// The service's page.
    public private(set) var page: URL?
    /// When the service gives up on this sign-in.
    public private(set) var until: Date?

    private let service: any PlanSigning
    private let defaults: UserDefaults?
    private let every: Duration
    private let now: () -> Date
    private var watching: Task<Void, Never>?
    private var closed = false

    private static let settingKey = "chatGPTDeviceCodesOn"

    public init(plan: String, service: any PlanSigning, defaults: UserDefaults? = .standard,
                every: Duration = .seconds(2), now: @escaping () -> Date = Date.init) {
        self.plan = plan
        self.name = ModelPlan.plan(plan)?.name ?? plan
        self.service = service
        self.defaults = defaults
        self.every = every
        self.now = now
    }

    /// Starts, or starts again.
    public func start() {
        closed = false
        page = nil
        until = nil
        step = .checking
        watch { [weak self] in await self?.prepare() }
    }

    /// ChatGPT's setting is on: never asked again on this device.
    public func settingIsOn() {
        defaults?.set(true, forKey: Self.settingKey)
        step = .checking
        watch { [weak self] in await self?.open() }
    }

    /// The page closed, or the code was copied there. Nothing to do for a page that takes a code:
    /// the Mac hears from the service by itself.
    public func pageClosed() {
        if step == .approve { step = .paste(refused: false) }
    }

    /// Hands the code from the page to the Mac, which gives it to the service's own program.
    public func paste(_ text: String) {
        let code = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard case .paste = step else { return }
        // Something else was on the clipboard.
        guard (4...4096).contains(code.count), !code.contains(where: \.isWhitespace) else {
            step = .paste(refused: true)
            return
        }
        step = .finishing
        watch { [weak self] in await self?.finish(code) }
    }

    /// The sheet closed. A sign-in that's still open on the Mac is stopped; one that finished,
    /// and a download, stay.
    public func close() {
        guard !closed else { return }
        closed = true
        watching?.cancel()
        switch step {
        case .approve, .paste, .finishing, .enter:
            Task { [service, plan] in try? await service.cancelPlanSignIn(plan) }
        default:
            break
        }
    }

    /// Kip came back to the front: look at once rather than at the next turn.
    public func lookNow() {
        guard case .enter = step else { return }
        watch { [weak self] in await self?.follow() }
    }

    // MARK: Steps

    private func watch(_ work: @escaping @MainActor () async -> Void) {
        watching?.cancel()
        watching = Task { await work() }
    }

    private func prepare() async {
        do {
            var plans = try await service.readPlans()
            var state = plans.first { $0.id == plan }?.state ?? .unavailable
            if state == .notAdded {
                // Grok's program has to be put on the Mac by hand.
                guard plan != "grok" else { step = .needsTheMac; return }
                try await service.addPlanTool(plan)
                state = .adding
            }
            var misses = 0
            while state == .adding {
                step = .gettingReady
                try await Task.sleep(for: every)
                do {
                    plans = try await service.readPlans()
                    misses = 0
                } catch {
                    // The Mac can be busy for a moment while it downloads.
                    misses += 1
                    if misses >= 15 { throw error }
                    continue
                }
                state = plans.first { $0.id == plan }?.state ?? .unavailable
            }
            try Task.checkCancellation()
            switch state {
            case .ready:
                step = .done
            case .notAdded, .unavailable:
                step = .failed(String(localized: "Kip couldn\u{2019}t get \(name) ready. Try again in a moment."))
            case .signIn, .signInAgain, .adding:
                if plan == "codex", defaults?.bool(forKey: Self.settingKey) != true {
                    step = .settingFirst
                } else {
                    await open()
                }
            }
        } catch {
            fail(error)
        }
    }

    /// Starts the sign-in on the Mac and waits for its page.
    private func open() async {
        do {
            var status = try await service.startPlanSignIn(plan)
            while status.progress?.state == .starting || (status.progress?.state == .waiting && status.progress?.url == nil) {
                try await Task.sleep(for: every)
                status = try await service.planSignIn(plan)
            }
            try Task.checkCancellation()
            if show(status) { await follow() }
        } catch {
            fail(error)
        }
    }

    /// Asks every two seconds until the service says it's done, or it runs out.
    private func follow() async {
        while !Task.isCancelled {
            do {
                try await Task.sleep(for: every)
            } catch { return }
            // The phone can lose the Mac for a moment, or be asleep. The sign-in waits on the Mac.
            guard let status = try? await service.planSignIn(plan), !Task.isCancelled else {
                if let until, now() > until { step = .ranOut; return }
                continue
            }
            if !show(status) { return }
        }
    }

    private func finish(_ code: String) async {
        do {
            var status = try await service.finishPlanSignIn(plan, code: code)
            // The service's program takes a few seconds with it.
            for _ in 0..<20 {
                guard !Self.isDone(status), let state = status.progress?.state, state == .starting || state == .waiting else { break }
                try await Task.sleep(for: every)
                status = try await service.planSignIn(plan)
            }
            try Task.checkCancellation()
            if Self.isDone(status) {
                step = .done
            } else if status.progress?.state == .waiting {
                // It asks again: the code wasn't right.
                step = .paste(refused: true)
                await follow()
            } else if ranOut {
                step = .ranOut
            } else {
                step = .paste(refused: true)
            }
        } catch AgentError.server(let status, _) where (400..<500).contains(status) {
            step = ranOut ? .ranOut : .paste(refused: true)
        } catch {
            fail(error)
        }
    }

    /// Signed in, with no newer sign-in still open: one that ended can still read as signed in
    /// while the next one waits.
    private static func isDone(_ status: PlanSignIn) -> Bool {
        status.signedIn && (status.progress == nil || status.progress?.state == .done)
    }

    private var ranOut: Bool { until.map { now() >= $0 } ?? false }

    /// Shows where the sign-in stands. False once there's nothing more to wait for.
    private func show(_ status: PlanSignIn) -> Bool {
        if Self.isDone(status) {
            step = .done
            return false
        }
        guard let progress = status.progress else {
            step = until == nil ? .failed(String(localized: "The sign-in didn\u{2019}t start. Try again.")) : .ranOut
            return false
        }
        switch progress.state {
        case .done:
            step = .done
            return false
        case .cancelled:
            step = .ranOut
            return false
        case .failed:
            if ranOut {
                step = .ranOut
            } else {
                step = .failed(AgentWords.signInError(progress.error ?? "", onThisMac: false))
            }
            return false
        case .starting:
            return true
        case .waiting:
            if let seconds = progress.expiresIn { until = now().addingTimeInterval(TimeInterval(seconds)) }
            guard let url = progress.url else { return true }
            page = url
            if progress.pasteCode {
                // Don't take someone back who's already on the paste step.
                if case .paste = step {} else { step = .approve }
            } else if let code = progress.showCode {
                step = .enter(code: code)
            }
            return true
        }
    }

    private func fail(_ error: Error) {
        guard !(error is CancellationError), !Task.isCancelled else { return }
        if case AgentError.server(_, let raw) = error {
            step = .failed(AgentWords.signInError(raw, onThisMac: false))
        } else {
            step = .failed((error as? LocalizedError)?.errorDescription ?? error.localizedDescription)
        }
    }
}

/// What a sign-in asks of the Mac. The store does; tests use a fake.
@MainActor
public protocol PlanSigning: AnyObject, Sendable {
    func readPlans() async throws -> [OwnPlan]
    func addPlanTool(_ id: String) async throws
    func startPlanSignIn(_ id: String) async throws -> PlanSignIn
    func planSignIn(_ id: String) async throws -> PlanSignIn
    func finishPlanSignIn(_ id: String, code: String) async throws -> PlanSignIn
    func cancelPlanSignIn(_ id: String) async throws
}
