#if os(macOS)
import AppKit
import Foundation
import KipKit
import ServiceManagement

/// Supervises Kip's local background helpers (exeat, musterbook, planloopd) and the Mac
/// login item setting. In demo mode (KIP_DEMO=1) it reports a static healthy status without
/// spawning or probing any real processes.
@Observable
@MainActor
final class LocalServicesController {
    private let manager: LocalDaemonManager?
    private let locator: DaemonBinaryLocator?
    let isDemo: Bool
    private nonisolated(unsafe) var terminateObserver: NSObjectProtocol?

    private(set) var demoStatus: LocalServicesStatus = .allRunning
    private(set) var startAtLogin: Bool = false
    private(set) var loginItemError: String?
    private let autoPairer: LocalMacAutoPairer?
    /// Set when Kip in this Mac login joined the Kip another login runs, as a family member:
    /// that login's agent serves this one too, so nothing starts here.
    private let membership = FamilyMembership()
    var joinedAnotherLogin: Bool { membership.joinedAnotherLogin }
    /// Why Kip on this Mac isn't connected to the agent it runs, after an attempt (by itself or
    /// Connect to This Mac) didn't pair. nil once paired, or before any attempt.
    private(set) var pairingProblem: String?
    /// Connect to This Mac is under way.
    private(set) var connecting = false

    var status: LocalServicesStatus {
        if isDemo { return demoStatus }
        return manager?.status ?? .stopped
    }

    /// Whether the agent on this Mac runs, so Kip can pair with it as soon as it does (kip#108).
    var localAgentRunning: Bool {
        status.state(for: .planloopd).isRunning
    }

    /// The agent Kip found was already running when Kip opened, so Kip didn't start it.
    private var localAgentStartedElsewhere: Bool {
        if case .running(ownership: .external) = status.state(for: .planloopd) { return true }
        return false
    }

    /// Whether this Mac can run Kip's agent. On one that can't, Kip starts no services and
    /// offers to link to another Mac.
    let canRunAgent: Bool

    /// Apple's container tool has run on this Mac, so starting it again downloads nothing and
    /// Kip does it without asking.
    var engineRanBefore: Bool { UserDefaults.standard.bool(forKey: Self.engineRanKey) }
    private static let engineRanKey = "workspaceEngineRan"

    func noteEngineRan() {
        if !engineRanBefore { UserDefaults.standard.set(true, forKey: Self.engineRanKey) }
    }

    init(environment: [String: String] = ProcessInfo.processInfo.environment) {
        self.canRunAgent = environment["KIP_DEMO"] == "1" || AgentMac.thisMacCanRunAgent
        let demo = environment["KIP_DEMO"] == "1"
        self.isDemo = demo
        if demo {
            self.manager = nil
            self.locator = nil
            self.autoPairer = nil
            self.startAtLogin = true
            // Screenshots of Connect to This Mac when it couldn't connect.
            let screen = DemoScreen(environment: environment)
            if screen == .pairingProblem || screen == .unpairedProblem {
                self.pairingProblem = LocalMacPairingProblem
                    .addressTakenByAnotherAgent(URL(string: "http://127.0.0.1:7878")!)
                    .message()
            }
        } else {
            let config = DaemonConfiguration.standard(environment: environment)
            let locator = DaemonBinaryLocator(environment: environment)
            let mgr = LocalDaemonManager(configuration: config, locator: locator)
            self.manager = mgr
            self.locator = locator
            self.autoPairer = LocalMacAutoPairer(
                configuration: config,
                planloopd: locator.locate(.planloopd),
                environment: locator.environment
            )
            self.startAtLogin = SMAppService.mainApp.status == .enabled
            self.terminateObserver = NotificationCenter.default.addObserver(
                forName: NSApplication.willTerminateNotification,
                object: nil,
                queue: .main
            ) { [weak mgr] _ in
                MainActor.assumeIsolated {
                    mgr?.stopAllSynchronously()
                }
            }
        }
    }

    deinit {
        if let terminateObserver {
            NotificationCenter.default.removeObserver(terminateObserver)
        }
    }

    /// Where the helpers keep their state, sockets and logs. nil in demo mode.
    var configuration: DaemonConfiguration? { manager?.configuration }

    /// The helpers this copy of Kip can't find, inside the app or anywhere it looks.
    var missingParts: Set<DaemonKind> {
        guard let locator else { return [] }
        return Set(DaemonKind.allCases.filter { locator.locate($0) == nil })
    }

    /// Companion sandbox policies left out because the workspace wouldn't start with them.
    var exeatPoliciesLeftOut: [String] { manager?.exeatPoliciesLeftOut ?? [] }

    /// Where a helper is, or nil.
    func locate(_ kind: DaemonKind) -> URL? { locator?.locate(kind) }

    /// Where each helper was found, for the Doctor's diagnostics.
    var helperLocations: [DaemonKind: String] {
        guard let locator else { return [:] }
        var out: [DaemonKind: String] = [:]
        for kind in DaemonKind.allCases {
            out[kind] = locator.locate(kind)?.path ?? "not found"
        }
        return out
    }

    func start() async {
        guard !isDemo, canRunAgent, let manager, !membership.joinedAnotherLogin else { return }
        await startEngineIfStopped()
        await manager.startAll()
    }

    /// Apple's container tool stops when the Mac restarts, and the workspace can't start
    /// without it. If it has run here before, Kip starts it again.
    private func startEngineIfStopped() async {
        guard engineRanBefore, let configuration, let helper = locate(.exeat) else { return }
        let probe = DoctorMacProbe(configuration: configuration)
        guard await probe.engineReport(helper: helper)?.engine == .notRunning else { return }
        _ = await probe.startEngine(firstTime: false)
    }

    /// Kip in this login now uses the agent another login on this Mac runs: stop any helpers
    /// started here, and don't start them again.
    func joinAnotherLogin() async {
        membership.setJoinedAnotherLogin(true)
        guard !isDemo, let manager else { return }
        await manager.stopAll()
    }

    /// After Disconnect: this login may run its own agent again.
    func leaveAnotherLogin() {
        membership.setJoinedAnotherLogin(false)
    }

    /// Whether the Kip of another login answers on this Mac.
    private(set) var anotherLoginRunsKip = false

    /// Asks the address where a Mac's Kip listens. One that this login doesn't run, and that
    /// doesn't know this login, is another login's.
    func lookForAnotherLoginsKip() async {
        guard !isDemo, !membership.joinedAnotherLogin, let url = localAgentURL else { return }
        await refresh()
        if case .running(ownership: let who) = status.state(for: .planloopd), who != .external {
            anotherLoginRunsKip = false
            return
        }
        anotherLoginRunsKip = await FamilyMembership.kipThatDoesntKnowMe(at: url)
    }

    /// Where the agent listens on this Mac, for joining another login's Kip.
    var localAgentURL: URL? {
        LocalMacPairing.localURL(listen: DaemonConfiguration.standard(environment: ProcessInfo.processInfo.environment).planloopListen)
    }

    /// Pairs Mac Kip with the local agent it supervises when this Mac has no agent paired yet,
    /// so a fresh install opens straight into the working Mac experience instead of
    /// "Pair with Your Mac". Does nothing in demo mode, when an agent is already paired, when
    /// the person chose Disconnect on this Mac, or while the local agent isn't running.
    /// See LocalMacAutoPairer for the checks before a device is minted, retry bounding, and
    /// cleanup of a device whose pairing didn't complete.
    func pairWithLocalAgentIfNeeded(store: ChatStore) async {
        guard !isDemo, let autoPairer, store.persistsAddress, !membership.joinedAnotherLogin else { return }
        let running = localAgentRunning
        autoPairer.noteLocalAgentRunning(running)
        let outcome = await autoPairer.pairIfNeeded(store: store, localAgentRunning: running)
        if outcome == .skipped {
            // Nothing was tried (disconnected by the person, or not running yet), so an older
            // reason no longer holds: Settings falls back to its usual wording.
            pairingProblem = nil
        } else {
            notePairingProblem(store: store)
        }
    }

    /// Connect to This Mac in Settings: pairs Kip with the agent on this Mac now, even after
    /// the person chose Disconnect. Starts the background services first if they aren't
    /// running. When it can't pair, `pairingProblem` says why in plain words.
    func connectToThisMac(store: ChatStore) async {
        guard !isDemo, let autoPairer, store.persistsAddress, !connecting else { return }
        connecting = true
        defer { connecting = false }
        pairingProblem = nil
        // Choosing this Mac's own agent ends joining another login's.
        membership.setJoinedAnotherLogin(false)
        if !localAgentRunning {
            await start()
            await refresh()
        }
        let running = localAgentRunning
        autoPairer.noteLocalAgentRunning(running)
        _ = await autoPairer.connectNow(store: store, localAgentRunning: running)
        notePairingProblem(store: store)
        if store.isSetUp, status.isHealthy {
            await store.refreshHealth()
        }
    }

    private func notePairingProblem(store: ChatStore) {
        if store.isSetUp {
            pairingProblem = nil
        } else {
            pairingProblem = autoPairer?.lastProblem?.message(agentStartedElsewhere: localAgentStartedElsewhere)
        }
    }

    func restart() async {
        guard !isDemo, let manager else {
            demoStatus = .allRunning
            return
        }
        guard canRunAgent, !membership.joinedAnotherLogin else { return }
        await startEngineIfStopped()
        await manager.restartAll()
    }

    func stop() async {
        guard !isDemo, let manager else {
            demoStatus = .stopped
            return
        }
        await manager.stopAll()
    }

    func refresh() async {
        guard !isDemo, let manager else { return }
        startAtLogin = SMAppService.mainApp.status == .enabled
        await manager.refreshStatus()
    }

    func reloadExeatIfPoliciesChanged() async {
        guard !isDemo, let manager else { return }
        await manager.reloadExeatIfPoliciesChanged()
    }

    func setStartAtLogin(_ enabled: Bool) {
        loginItemError = nil
        if isDemo {
            startAtLogin = enabled
            return
        }
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            startAtLogin = SMAppService.mainApp.status == .enabled
        } catch {
            startAtLogin = SMAppService.mainApp.status == .enabled
            loginItemError = error.localizedDescription
        }
    }
}
#endif
