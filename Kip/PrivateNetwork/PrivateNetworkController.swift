import KipKit
import Observation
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

    init() {
        hostName = privateNetworkHostName(for: SettingsView.deviceName)
        phase = PrivateNetworkNode.isAvailable ? .off : .unavailable
    }

    /// Gives the store its way to the network, and joins again if this device signed in before.
    func attach(to store: ChatStore) {
        self.store = store
        guard PrivateNetworkNode.isAvailable, ProcessInfo.processInfo.environment["KIP_DEMO"] != "1" else { return }
        store.network = node
        if PrivateNetworkNode.hasSignedIn { join() }
    }

    /// Starts joining. While it waits for you, `phase` is `.needsSignIn` with the page to open.
    func join() {
        guard phase != .unavailable else { return }
        wantsSignIn = true
        do {
            try node.start(hostName: hostName)
            phase = .starting
            watch()
        } catch {
            phase = .failed(Self.describe(error))
        }
    }

    /// Leaves the network and forgets the sign-in on this device. Paired devices stay paired;
    /// they just can't reach each other through it until you sign in again.
    func signOut() {
        watcher?.cancel()
        watcher = nil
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
        guard node.isRunning else { return }
        node.wake(hostName: hostName)
        watch()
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
        updateDoor()
        return phase == .connected
    }

    /// On the Mac: lets other devices on the network reach the agent's port on this Mac, but
    /// only when the agent is on this Mac (a loopback address). An agent somewhere else is
    /// reached at its own address.
    private func updateDoor() {
        #if os(macOS)
        guard phase == .connected,
              let url = store?.address?.url,
              PrivateNetworkAddress.isLoopback(url),
              let port = url.port.flatMap(UInt16.init(exactly:))
        else {
            isLettingDevicesIn = false
            node.closeDoor(networkPort: DictationWire.networkPort)
            return
        }
        do {
            try node.forward(to: port)
            isLettingDevicesIn = true
            doorProblem = nil
        } catch {
            isLettingDevicesIn = false
            doorProblem = Self.describe(error)
        }
        // Dictation's door opens only beside the agent's: the Mac checks each phone's token
        // with the agent before it listens.
        if isLettingDevicesIn, let dictationTarget {
            try? node.forward(networkPort: DictationWire.networkPort, to: dictationTarget)
        } else {
            node.closeDoor(networkPort: DictationWire.networkPort)
        }
        #endif
    }

    private static func describe(_ error: Error) -> String {
        (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
    }
}
