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
    /// True while an auto-pair attempt runs, so overlapping attempts never add two devices.
    private var localPairingInFlight = false

    var status: LocalServicesStatus {
        if isDemo { return demoStatus }
        return manager?.status ?? .stopped
    }

    init(environment: [String: String] = ProcessInfo.processInfo.environment) {
        let demo = environment["KIP_DEMO"] == "1"
        self.isDemo = demo
        if demo {
            self.manager = nil
            self.startAtLogin = true
        } else {
            let config = DaemonConfiguration.standard(environment: environment)
            let locator = DaemonBinaryLocator(environment: environment)
            let mgr = LocalDaemonManager(configuration: config, locator: locator)
            self.manager = mgr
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
        guard !isDemo, let manager else { return }
        await manager.startAll()
    }

    /// Pairs Mac Kip with the local agent it supervises when this Mac has no agent paired yet,
    /// so a fresh install opens straight into the working Mac experience instead of
    /// "Pair with Your Mac". Does nothing in demo mode, when an agent is already paired, when
    /// the person chose Disconnect on this Mac, or while the local agent isn't running.
    func pairWithLocalAgentIfNeeded(store: ChatStore) async {
        guard !isDemo, let manager, store.persistsAddress, !localPairingInFlight else { return }
        localPairingInFlight = true
        defer { localPairingInFlight = false }
        let running = status.state(for: .planloopd).isRunning
        guard LocalMacAutoPair.decide(
            isPaired: store.isSetUp,
            disconnectedByUser: store.localAgentDisconnectedByUser,
            localAgentRunning: running
        ) == .pair else { return }
        let disconnectsBefore = store.localDisconnectCount
        do {
            let address = try await manager.makeLocalAdminAddress()
            // The person may have paired by hand, or disconnected, while the device was made.
            guard store.localDisconnectCount == disconnectsBefore else { return }
            try await store.connectIfUnpaired(to: address)
        } catch {
            // Leave the pairing screen as it is; the person can still pair by hand.
        }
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
