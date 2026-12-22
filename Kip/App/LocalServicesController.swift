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
    private let isDemo: Bool
    private nonisolated(unsafe) var terminateObserver: NSObjectProtocol?

    private(set) var demoStatus: LocalServicesStatus = .allRunning
    private(set) var startAtLogin: Bool = false
    private(set) var loginItemError: String?
    private let autoPairer: LocalMacAutoPairer?
    /// Set when Kip in this Mac login joined the Kip another login runs, as a family member:
    /// that login's agent serves this one too, so nothing starts here.
    private let membership = FamilyMembership()
    var joinedAnotherLogin: Bool { membership.joinedAnotherLogin }

    var status: LocalServicesStatus {
        if isDemo { return demoStatus }
        return manager?.status ?? .stopped
    }

    init(environment: [String: String] = ProcessInfo.processInfo.environment) {
        let demo = environment["KIP_DEMO"] == "1"
        self.isDemo = demo
        if demo {
            self.manager = nil
            self.autoPairer = nil
            self.startAtLogin = true
        } else {
            let config = DaemonConfiguration.standard(environment: environment)
            let locator = DaemonBinaryLocator(environment: environment)
            let mgr = LocalDaemonManager(configuration: config, locator: locator)
            self.manager = mgr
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

    func start() async {
        guard !isDemo, let manager, !membership.joinedAnotherLogin else { return }
        await manager.startAll()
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
        let running = status.state(for: .planloopd).isRunning
        autoPairer.noteLocalAgentRunning(running)
        await autoPairer.pairIfNeeded(store: store, localAgentRunning: running)
    }

    func restart() async {
        guard !isDemo, let manager else {
            demoStatus = .allRunning
            return
        }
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
