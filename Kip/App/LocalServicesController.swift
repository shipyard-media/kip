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
