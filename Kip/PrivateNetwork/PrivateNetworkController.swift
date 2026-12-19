import KipKit
import Observation
import os
import SwiftUI

/// What Kip shows about its private network (Tailscale, joined by Kip itself) and what
/// Settings does with it. One per app.
///
/// - Sign in once on each device, with the same Tailscale account. Kip remembers it and joins
///   again by itself at launch.
/// - On the Mac, once signed in, other devices on the network reach your agent through Kip
///   (`PrivateNetworkNode.forward(to:)`), and the pairing code carries that address.
/// - On iPhone and iPad, Kip reaches your Mac through it from anywhere.
@Observable
@MainActor
final class PrivateNetworkController {
    enum Phase: Equatable {
        /// This copy of Kip was built without it.
        case unavailable
        /// Not signed in.
        case off
        case starting
        /// Waiting for you to sign in on this page.
        case needsSignIn(URL?)
        /// Signed in, waiting for the network's owner to let this device in.
        case needsApproval
        case connected
        case failed(String)
    }

    private(set) var phase: Phase
    /// This device's name and account on the network, once connected.
    private(set) var status: PrivateNetworkStatus?
    /// On the Mac: whether other devices can reach your agent through Kip right now.
    private(set) var isLettingDevicesIn = false
    /// On the Mac: why not, when Kip tried and couldn't.
    private(set) var doorProblem: String?
    /// Tailscale's sign-in page, waiting to be shown (`PrivateNetworkSignIn` shows it).
    private(set) var pageToShow: URL?
    /// Whether you asked to sign in, so the page opens by itself once it's ready. A sign-in
    /// that ran out while Kip was closed waits for you to ask.
    @ObservationIgnored private var wantsSignIn = false
    @ObservationIgnored private var shownPage: URL?

    @ObservationIgnored let node = PrivateNetworkNode()
    /// On the Mac: the loopback port Kip answers dictation on, so phones can use this Mac's
    /// dictation through its own door (`DictationWire.networkPort`). nil keeps that door shut.
    @ObservationIgnored var dictationTarget: UInt16? {
        didSet { if dictationTarget != oldValue { updateDoor() } }
    }
    @ObservationIgnored private let hostName: String
    @ObservationIgnored private weak var store: ChatStore?
    @ObservationIgnored private var watcher: Task<Void, Never>?
    @ObservationIgnored private var restartTask: Task<Void, Never>?

    init() {
        hostName = privateNetworkHostName(for: SettingsView.deviceName)
        phase = PrivateNetworkNode.isAvailable ? .off : .unavailable
    }

    /// Gives the store its way to the network, and joins again if this device signed in before.
    func attach(to store: ChatStore) {
        self.store = store
        #if os(macOS)
        // Share links put this Mac's address on the private network in front.
        store.shareBase = { [weak self] in self?.addressForOtherDevices }
        #endif
        guard PrivateNetworkNode.isAvailable, ProcessInfo.processInfo.environment["KIP_DEMO"] != "1" else { return }
        store.network = node
        if PrivateNetworkNode.hasSignedIn {
            PrivateNetworkNode.log.notice("At launch: this device signed in before, joining again")
            reconnect()
        } else {
            let folder = PrivateNetworkNode.directory.path(percentEncoded: false)
            PrivateNetworkNode.log.notice("At launch: no saved sign-in in \(folder, privacy: .public)")
        }
    }

    /// Starts joining because you asked. While it waits for you, `phase` is `.needsSignIn`
    /// and the sign-in page opens.
    func join() {
        guard phase != .unavailable else { return }
        wantsSignIn = true
        start()
    }

    /// Joins again with the sign-in this device already has: at launch, and when iOS took the
    /// network's connection while Kip was in the background. It never opens the sign-in page
    /// by itself; if Tailscale really wants you to sign in again, Settings says so.
    private func reconnect() {
        guard phase != .unavailable else { return }
        start()
    }

    private func start() {
        phase = .starting
        updateDoor()
        do {
            try node.start(hostName: hostName)
            watch()
        } catch {
            // Starting again right after stopping can fail while the old node winds down:
            // try again shortly rather than look signed out.
            let why = Self.describe(error)
            PrivateNetworkNode.log.error("Start failed, trying again: \(why, privacy: .public)")
            watcher?.cancel()
            watcher = nil
            restartTask?.cancel()
            restartTask = Task { [weak self] in
                for attempt in 1...5 {
                    try? await Task.sleep(for: .seconds(attempt))
                    guard let self, !Task.isCancelled else { return }
                    PrivateNetworkNode.log.notice("Start, try \(attempt + 1)")
                    if (try? self.node.start(hostName: self.hostName)) != nil {
                        self.restartTask = nil
                        self.watch()
                        return
                    }
                }
                guard let self, !Task.isCancelled else { return }
                self.restartTask = nil
                self.phase = .failed(Self.describe(error))
                PrivateNetworkNode.log.error("Gave up starting after 6 tries")
            }
        }
    }

    /// Leaves the network and forgets the sign-in on this device. Paired devices stay paired;
    /// they just can't reach each other through it until you sign in again.
    func signOut() {
        PrivateNetworkNode.log.notice("Signing out")
        watcher?.cancel()
        watcher = nil
        restartTask?.cancel()
        restartTask = nil
        node.stop(forget: true)
        status = nil
        wantsSignIn = false
        shownPage = nil
        pageToShow = nil
        isLettingDevicesIn = false
        doorProblem = nil
        phase = .off
    }

    /// When Kip comes back to the front: iOS may have taken the network's connection back.
    func wake() {
        guard phase != .unavailable, ProcessInfo.processInfo.environment["KIP_DEMO"] != "1" else { return }
        if node.isRunning {
            if node.needsRestart() {
                PrivateNetworkNode.log.notice("Back from the background with the connection gone: starting again")
                node.stop()
                reconnect()
            }
        } else if PrivateNetworkNode.hasSignedIn, restartTask == nil {
            // An earlier start failed: try again instead of looking signed out.
            PrivateNetworkNode.log.notice("Back in front, not joined but signed in before: joining again")
            reconnect()
        }
    }

    /// Shows the sign-in page again (Continue Signing In).
    func showSignInPage() {
        if case .needsSignIn(let url?) = phase { pageToShow = url }
    }

    /// The page was shown, or closed.
    func signInPageDismissed() {
        pageToShow = nil
    }

    /// Where another device reaches your agent through this Mac, when it can.
    var addressForOtherDevices: URL? {
        guard isLettingDevicesIn else { return nil }
        return status?.url(port: PrivateNetworkNode.port)
    }

    // MARK: Watching

    private func watch() {
        watcher?.cancel()
        watcher = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                let connected = self.refresh()
                try? await Task.sleep(for: .seconds(connected ? 10 : 1))
            }
        }
    }

    /// Reads the node's state, and on the Mac opens the door once connected. Returns whether
    /// it's connected.
    @discardableResult
    private func refresh() -> Bool {
        let before = phase
        defer {
            updateDoor()
            if phase != before {
                let now = Self.label(phase)
                PrivateNetworkNode.log.notice("Now \(now, privacy: .public)")
            }
        }
        guard node.isRunning else {
            if phase != .off { phase = .off }
            return false
        }
        let now = node.status()
        status = now
        switch now?.state {
        case .connected:
            phase = .connected
            wantsSignIn = false
            pageToShow = nil
        case .needsSignIn(let url):
            phase = .needsSignIn(url)
            // Open each new sign-in page once, by itself, when you asked to sign in.
            if wantsSignIn, let url, url != shownPage {
                shownPage = url
                pageToShow = url
            }
        case .needsApproval:
            phase = .needsApproval
        case .starting, .stopped, nil:
            phase = .starting
        }
        return phase == .connected
    }

    /// On the Mac: lets other devices on the network reach the agent's port on this Mac, but
    /// only when the agent is on this Mac (a loopback address). An agent somewhere else is
    /// reached at its own address.
    func updateDoor() {
        #if os(macOS)
        let doors = PrivateNetworkDoors(connected: phase == .connected, address: store?.address?.url, dictation: dictationTarget)
        guard let port = doors.agent else {
            isLettingDevicesIn = false
            doorProblem = nil
            node.closeDoor(networkPort: PrivateNetworkNode.port)
            node.closeDoor(networkPort: DictationWire.networkPort)
            return
        }
        do {
            try node.forward(to: port)
            isLettingDevicesIn = true
            doorProblem = nil
        } catch {
            isLettingDevicesIn = false
            node.closeDoor(networkPort: PrivateNetworkNode.port)
            doorProblem = Self.describe(error)
        }
        // Dictation's door opens only beside the agent's: the Mac checks each phone's token
        // with the agent before it listens.
        if isLettingDevicesIn, let dictationTarget = doors.dictation {
            try? node.forward(networkPort: DictationWire.networkPort, to: dictationTarget)
        } else {
            node.closeDoor(networkPort: DictationWire.networkPort)
        }
        #endif
    }

    /// The phase in a few words for the log, without the sign-in page's address.
    private static func label(_ phase: Phase) -> String {
        switch phase {
        case .unavailable: "built without the private network"
        case .off: "off (not signed in)"
        case .starting: "starting"
        case .needsSignIn: "waiting for sign-in"
        case .needsApproval: "waiting for approval"
        case .connected: "connected"
        case .failed(let why): "failed: \(why)"
        }
    }

    private static func describe(_ error: Error) -> String {
        (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
    }
}
