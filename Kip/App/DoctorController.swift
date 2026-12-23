#if os(macOS)
import AppKit
import Foundation
import KipKit
import os

/// Kip's Doctor on the Mac: checks everything Kip runs here, repairs what it safely can by
/// itself, runs the fixes people choose, and hands its report to the agent so iPhone and iPad
/// see it too. People only ever see plain words; helper names and raw errors go only into the
/// diagnostics they can copy for a bug report.
@Observable
@MainActor
final class DoctorController {
    private(set) var report: DoctorReport
    /// Fix ids being run now.
    private(set) var running: Set<String> = []
    /// What the last fix did, in plain words, until the next check.
    private(set) var lastResult: String?
    private(set) var isChecking = false

    @ObservationIgnored private weak var services: LocalServicesController?
    @ObservationIgnored private weak var network: PrivateNetworkController?
    @ObservationIgnored private weak var store: ChatStore?
    @ObservationIgnored private var loop: Task<Void, Never>?
    @ObservationIgnored private var pendingCheck: Task<Void, Never>?
    @ObservationIgnored private var imageBuilding = false
    /// Requests from other devices that were run since the last report.
    @ObservationIgnored private var handled: [String] = []
    /// Requests already started, so a repeated event doesn't run a fix twice.
    @ObservationIgnored private var seenRequests: Set<String> = []
    /// When Kip last restarted the services by itself, to space automatic repairs out.
    @ObservationIgnored private var autoRepairs: [Date] = []
    @ObservationIgnored private var autoRepairing = false
    /// The settings update this Mac could take, kept until the file or the sandbox changes
    /// (working it out runs the sandbox's own policy check a few times).
    @ObservationIgnored private var settingsPlan: (key: String, plan: PolicyUpgrade.Plan?)?
    @ObservationIgnored private var lastEngine: DoctorMacProbe.EngineReport?
    @ObservationIgnored private var lastAddressInUse = false
    private let log = Logger(subsystem: "com.toddw.Kip", category: "Doctor")

    /// Automatic restarts allowed in `autoRepairWindow` before Kip asks you instead.
    static let autoRepairLimit = 3
    static let autoRepairWindow: TimeInterval = 15 * 60
    /// How long a helper that gave up waits before Kip restarts it by itself.
    static let autoRepairDelay: Duration = .seconds(20)
    static let checkInterval: Duration = .seconds(60)

    init() {
        report = DoctorReport(checks: [])
    }

    func attach(services: LocalServicesController, network: PrivateNetworkController, store: ChatStore) {
        self.services = services
        self.network = network
        self.store = store
        store.onDoctorFixRequested = { [weak self] id, fix in
            self?.runRequest(id: id, fix: fix)
        }
        loop?.cancel()
        loop = Task { [weak self] in
            while !Task.isCancelled {
                await self?.check()
                try? await Task.sleep(for: Self.checkInterval)
            }
        }
    }

    /// Checks again soon: a burst of changes (a restart walks through several states) makes
    /// one check.
    func checkSoon() {
        pendingCheck?.cancel()
        pendingCheck = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(600))
            guard !Task.isCancelled else { return }
            await self?.check()
        }
    }

    // MARK: Checking

    private var probe: DoctorMacProbe? {
        guard let configuration = services?.configuration else { return nil }
        return DoctorMacProbe(configuration: configuration)
    }

    @ObservationIgnored private var checkAgainAfter = false

    func check() async {
        guard let services else { return }
        guard !isChecking else {
            checkAgainAfter = true
            return
        }
        isChecking = true
        defer {
            isChecking = false
            if checkAgainAfter {
                checkAgainAfter = false
                Task { [weak self] in await self?.check() }
            }
        }

        let status = services.status
        var inputs = DoctorInputs(services: status)
        if !services.isDemo, let probe {
            inputs.missingParts = services.missingParts
            switch status.state(for: .planloopd) {
            case .failed, .stopped:
                lastAddressInUse = await probe.addressHeldByAnotherApp()
                inputs.addressInUse = lastAddressInUse
            default:
                lastAddressInUse = false
            }
            if status.state(for: .exeat).isRunning {
                let engine = await probe.engineReport()
                lastEngine = engine
                if let engine {
                    inputs.engine = engine.running ? .running(engine.kind) : .notRunning(engine.kind)
                    if engine.kind == .docker, !engine.running, !probe.dockerInstalled {
                        inputs.engine = .notInstalled
                    }
                    if engine.running {
                        if imageBuilding {
                            inputs.workspaceImage = .building
                        } else if let present = await probe.workspaceImagePresent(engine: engine.kind) {
                            inputs.workspaceImage = present ? .present : .missing(canBuild: probe.workspaceBuildContext != nil)
                        }
                    }
                }
            }
        }
        inputs.agentsLeftOut = services.exeatPoliciesLeftOut.map { KipDoctor.agentName(forPolicyFile: $0) }
        if !services.isDemo {
            inputs.settingsUpdate = await currentSettingsPlan()?.providers ?? []
        }
        // Only this Mac's own agents: Kip on the Mac may be paired with another Mac.
        if let store, store.isSetUp, let url = store.address?.url, PrivateNetworkAddress.isLocalAgent(url),
           let list = try? await store.codingAgents() {
            inputs.agents = DoctorInputs.Agent.from(list.agents)
            inputs.defaultModelNeedsSignIn = store.defaultModel?.signInAgentID
        }
        if !services.isDemo, let store, store.persistsAddress, services.localAgentRunning {
            if let url = store.address?.url {
                inputs.thisMacConnected = PrivateNetworkAddress.isLocalAgent(url) ? true : nil
            } else {
                inputs.thisMacConnected = false
                inputs.connectionProblem = services.pairingProblem
            }
        }
        inputs.network = networkState()
        inputs.autoRepairing = autoRepairing

        report = KipDoctor.evaluate(inputs)
        repairIfNeeded(status)
        await publish()
    }

    /// Kip's own sandbox settings and the providers this Mac's sandbox would accept that they
    /// lack, worked out again only when the file or the sandbox program changed.
    private func currentSettingsPlan() async -> PolicyUpgrade.Plan? {
        guard let configuration = services?.configuration,
              let executable = services?.locate(.exeat) else { return nil }
        let file = ExeatPlanloopPolicy.managedPolicyURL(stateDir: configuration.exeatStateDir)
        let fm = FileManager.default
        func stamp(_ url: URL) -> String {
            let date = (try? fm.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date
            return "\(url.path)@\(date?.timeIntervalSince1970 ?? 0)"
        }
        let key = stamp(file) + "|" + stamp(executable)
        if let cached = settingsPlan, cached.key == key { return cached.plan }
        let stateDir = configuration.exeatStateDir
        let plan = await Task.detached(priority: .utility) {
            PolicyUpgrade.plan(stateDir: stateDir, executable: executable)
        }.value
        settingsPlan = (key, plan)
        return plan
    }

    private func networkState() -> DoctorInputs.Network {
        guard let network else { return .notUsed }
        switch network.phase {
        case .unavailable, .off: return .notUsed
        case .starting: return .starting
        case .needsSignIn: return .needsSignIn
        case .needsApproval: return .needsApproval
        case .failed: return .failed
        case .connected:
            return .connected(devicesCanReach: network.isLettingDevicesIn || network.doorProblem == nil)
        }
    }

    /// Hands the report to this Mac's own agent, for iPhone and iPad, and runs any fix they
    /// asked for that hasn't come in as an event. Never to another Mac's agent.
    private func publish() async {
        guard let store, let url = store.address?.url, PrivateNetworkAddress.isLocalAgent(url) else { return }
        let done = handled
        guard let pending = await store.publishDoctor(report, handled: done) else { return }
        handled.removeAll { done.contains($0) }
        for request in pending where !seenRequests.contains(request.id) {
            runRequest(id: request.id, fix: request.fix)
        }
    }

    // MARK: Repairing by itself

    /// A helper that kept stopping is paused by the supervisor. Kip waits a little, then
    /// restarts the services once, a few times at most in a quarter of an hour; after that the
    /// Doctor shows Restart and leaves it to you.
    private func repairIfNeeded(_ status: LocalServicesStatus) {
        guard !autoRepairing else { return }
        let gaveUp = DaemonKind.allCases.contains {
            if case .failed = status.state(for: $0) { return true }
            return false
        }
        guard gaveUp else { return }
        let now = Date()
        autoRepairs.removeAll { now.timeIntervalSince($0) > Self.autoRepairWindow }
        guard autoRepairs.count < Self.autoRepairLimit else { return }
        autoRepairs.append(now)
        autoRepairing = true
        log.info("Restarting background services by itself")
        Task { [weak self] in
            try? await Task.sleep(for: Self.autoRepairDelay)
            await self?.services?.restart()
            self?.autoRepairing = false
            await self?.check()
        }
    }

    // MARK: Fixes

    func isRunning(_ fix: DoctorFix) -> Bool { running.contains(fix.id) }

    /// Runs a fix people chose on this Mac. Fixes that need approval are confirmed by the
    /// Doctor's sheet before this is called.
    func run(_ fix: DoctorFix, navigator: Navigator? = nil) {
        guard !running.contains(fix.id) else { return }
        running.insert(fix.id)
        lastResult = nil
        Task { [weak self] in
            guard let self else { return }
            let result = await self.perform(fix, navigator: navigator)
            self.running.remove(fix.id)
            self.lastResult = result
            await self.check()
        }
    }

    /// A fix another device asked for: run it only if this Mac's report offers it to them.
    private func runRequest(id: String, fix: String) {
        guard seenRequests.insert(id).inserted else { return }
        guard let offered = report.fix(id: fix), offered.remote else {
            handled.append(id)
            checkSoon()
            return
        }
        handled.append(id)
        run(offered)
    }

    /// Does the fix and says what happened, in plain words.
    private func perform(_ fix: DoctorFix, navigator: Navigator?) async -> String? {
        switch fix.action {
        case .restartServices:
            await services?.restart()
            return services?.status.isHealthy == true ? "Kip restarted its background services." : nil
        case .connectThisMac:
            if let store { await services?.connectToThisMac(store: store) }
            return store?.isSetUp == true ? "Kip is connected to this Mac." : nil
        case .startEngine:
            guard let probe, let kind = lastEngine?.kind else { return nil }
            guard await probe.startEngine(kind) else {
                return "Kip couldn\u{2019}t start \(kind.title). Open it yourself, then check again."
            }
            if await probe.waitForEngine(kind) {
                return "\(kind.title) is running."
            }
            return "\(kind.title) is starting. It can take a minute the first time."
        case .getEngine:
            NSWorkspace.shared.open(DoctorMacProbe.dockerDownload)
            return nil
        case .buildWorkspace:
            guard let probe, let kind = lastEngine?.kind else { return nil }
            imageBuilding = true
            await check()
            let built = await probe.buildWorkspaceImage(engine: kind)
            imageBuilding = false
            return built
                ? "Kip\u{2019}s workspace is set up."
                : "Kip couldn\u{2019}t set up its workspace. Check your internet connection and try again."
        case .signInAgent:
            navigator?.settingsTab = .codingAgents
            return nil
        case .reinstallAgent:
            guard let store, let target = fix.target else { return nil }
            do {
                try await store.addCodingAgent(target)
                return nil
            } catch {
                return "Kip couldn\u{2019}t start the download. Try again in a moment."
            }
        case .reconnectNetwork:
            network?.wake()
            network?.updateDoor()
            return nil
        case .signInNetwork:
            network?.join()
            return nil
        case .updateSettings:
            guard let plan = await currentSettingsPlan(),
                  let executable = services?.locate(.exeat) else {
                return "Kip\u{2019}s settings are already up to date."
            }
            let applied = await Task.detached(priority: .utility) {
                PolicyUpgrade.apply(plan, executable: executable)
            }.value
            settingsPlan = nil
            guard applied else {
                return "Kip couldn\u{2019}t update its settings. Nothing was changed."
            }
            await services?.restart()
            let what = KipDoctor.features(for: plan.providers)
            return "Kip updated its settings. Its assistant can now use \(what.joined(separator: ", "))."
        case .unknown:
            return nil
        }
    }

    // MARK: Diagnostics

    /// The text for a bug report: the report, versions, each helper's state and where it was
    /// found, and the end of each log, with secrets and the home folder taken out.
    func diagnostics() async -> String {
        var sections: [DoctorDiagnostics.Section] = []
        let info = Bundle.main.infoDictionary ?? [:]
        let version = info["CFBundleShortVersionString"] as? String ?? "?"
        let build = info["CFBundleVersion"] as? String ?? "?"
        let os = ProcessInfo.processInfo.operatingSystemVersionString
        var about = "Kip \(version) (\(build))\nmacOS \(os)\n"
        if let url = Bundle.main.url(forResource: "HelperVersions", withExtension: "txt"),
           let versions = try? String(contentsOf: url, encoding: .utf8) {
            about += versions
        }
        sections.append(.init(title: "Versions", body: about))

        if let services {
            let status = services.status
            let locations = services.helperLocations
            var body = "headline: \(status.headline)\n"
            for kind in DaemonKind.allCases {
                let state = status.state(for: kind)
                var line = "\(kind.rawValue): \(state.label)"
                switch state {
                case .unavailable(let reason), .failed(let reason): line += " (\(reason))"
                default: break
                }
                line += "; binary: \(locations[kind] ?? "?")"
                body += line + "\n"
            }
            body += "address in use by another app: \(lastAddressInUse)\n"
            if !services.exeatPoliciesLeftOut.isEmpty {
                body += "sandbox started without companion policies (they conflict with the main one): \(services.exeatPoliciesLeftOut.joined(separator: ", "))\n"
            }
            if let plan = settingsPlan?.plan {
                body += "settings update available: \(plan.providers.joined(separator: ", ")) in \(plan.file.lastPathComponent)\n"
            }
            if let engine = lastEngine {
                body += "container engine: \(engine.kind.rawValue), running: \(engine.running) (\(engine.detail))\n"
            }
            if let configuration = services.configuration {
                body += "listen: \(configuration.planloopListen)\n"
                body += "memory folder: \(configuration.musterbookHome.path)\n"
            }
            sections.append(.init(title: "Background services", body: body))
            if let probe {
                for kind in DaemonKind.allCases {
                    sections.append(.init(title: "\(kind.rawValue) log (last lines)", body: probe.recentLog(kind)))
                }
                sections.append(.init(title: "workspace set-up log (last lines)", body: probe.recentWorkspaceSetupLog()))
            }
        }
        if let network {
            sections.append(.init(
                title: "Private network",
                body: "phase: \(network.phase)\nletting devices in: \(network.isLettingDevicesIn)\nproblem: \(network.doorProblem ?? "none")\n"
            ))
        }
        return DoctorDiagnostics.render(report: report, sections: sections)
    }
}
#endif
