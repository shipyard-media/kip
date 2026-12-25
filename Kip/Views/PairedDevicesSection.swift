import Accessibility
import CoreImage
import CoreImage.CIFilterBuiltins
import KipKit
import SwiftUI
#if canImport(AppKit)
import AppKit
#elseif canImport(UIKit)
import UIKit
#endif

/// On the Mac that runs your agent: the devices paired with it, and a QR code to pair another.
/// Anywhere else your Mac refuses to list them, and this section doesn't show.
struct PairedDevicesSection: View {
    @Environment(ChatStore.self) private var store
    @Environment(PrivateNetworkController.self) private var network

    /// nil until loaded, and when this device may not manage them. Settings loads it with
    /// `load(from:)`; an empty section in a Form would never run a task of its own.
    @Binding var devices: [PairedDevice]?
    @State private var offer: PairingOffer?
    @State private var working = false
    @State private var problem: String?

    var body: some View {
        if let devices {
            Section {
                ForEach(devices) { device in
                    HStack {
                        Label {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(device.displayName)
                                // Something to tell two devices with the same name apart (kip#151).
                                if let when = Self.when(device) {
                                    Text(when)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        } icon: {
                            Image(systemName: symbol(for: device))
                        }
                        Spacer()
                        if device.current == true {
                            // Not twice when the Mac is already named "This Mac".
                            if device.displayName.localizedCaseInsensitiveCompare(String(localized: "This Mac")) != .orderedSame {
                                Text("This Mac")
                                    .foregroundStyle(.secondary)
                            }
                        } else if device.canBeRemoved {
                            Button("Remove", role: .destructive) { remove(device) }
                                .buttonStyle(.borderless)
                                .disabled(working)
                                .accessibilityLabel("Remove \(device.displayName)")
                        }
                    }
                }
                Button("Pair iPhone or iPad…", action: showCode)
                    .disabled(working)
            } header: {
                Text("Paired Devices")
            } footer: {
                if let problem {
                    Text(problem).foregroundStyle(.red)
                } else {
                    Text("A device you remove can't reach your Mac until you pair it again.")
                }
            }
            .sheet(item: $offer) { offer in
                PairingCodeSheet(offer: offer, known: Set(devices.map(\.id))) {
                    self.offer = nil
                    Task { self.devices = await Self.load(from: store) }
                }
                .environment(store)
                .environment(network)
            }
        }
    }

    /// The devices paired with your Mac, or nil when this isn't the Mac (it refuses with
    /// `AgentError.notAllowed`) or it can't be reached.
    @MainActor
    static func load(from store: ChatStore) async -> [PairedDevice]? {
        guard store.isConnected else { return nil }
        guard let list = try? await store.pairedDevices() else { return nil }
        return list.sorted { a, b in
            let (aHere, bHere) = (a.current == true, b.current == true)
            return aHere != bHere ? aHere : (a.created ?? .distantPast) < (b.created ?? .distantPast)
        }
    }

    /// "Paired Dec 22 · Last connected 5 minutes ago", or what of it is known.
    static func when(_ device: PairedDevice, now: Date = Date()) -> String? {
        var parts: [String] = []
        if let created = device.created {
            parts.append(String(localized: "Paired \(created.formatted(.dateTime.month(.abbreviated).day()))"))
        }
        if let seen = device.lastSeen {
            let ago = seen.formatted(.relative(presentation: .named, unitsStyle: .wide))
            parts.append(String(localized: "Last connected \(ago)"))
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    private func symbol(for device: PairedDevice) -> String {
        if device.isFromBeforeDevices { return "ipad.and.iphone" }
        return device.current == true || device.admin ? "desktopcomputer" : "iphone"
    }

    private func showCode() {
        working = true
        problem = nil
        Task {
            do {
                offer = try await store.newPairingCode()
            } catch {
                problem = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            }
            working = false
        }
    }

    private func remove(_ device: PairedDevice) {
        working = true
        problem = nil
        Task {
            do {
                try await store.removeDevice(device.id)
                devices = await Self.load(from: store)
            } catch {
                problem = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            }
            working = false
        }
    }
}

/// The QR code an iPhone or iPad scans to pair, with Scan Code in Kip (or the Camera app). Once a
/// new device shows up, Kip's boat sets off for it from where the code was, and the sheet closes
/// by itself (kip#212).
private struct PairingCodeSheet: View {
    @Environment(ChatStore.self) private var store
    @Environment(PrivateNetworkController.self) private var network
    let offer: PairingOffer
    /// The devices paired before the code was shown.
    let known: Set<String>
    let done: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// The device that just paired, and when it was seen.
    @State private var paired: (device: PairedDevice, at: Date)?

    var body: some View {
        // Drawn once, out here: not again for every frame of the boat.
        let code = link.flatMap { QRCode.image(for: $0) }
        // Nothing to draw over and over until a device has paired.
        TimelineView(.animation(paused: paired == nil)) { context in
            sheet(code: code, since: paired.map { max(0, context.date.timeIntervalSince($0.at)) })
        }
        .frame(minWidth: 320)
        .task { await waitForTheNewDevice() }
    }

    /// - Parameter t: seconds since the new device was seen, once it was. Everything keeps its
    ///   place, so the sheet stays the same size.
    private func sheet(code: CGImage?, since t: Double?) -> some View {
        let shown = t.map(PairingFarewell.code(at:)) ?? 1
        return VStack(spacing: 16) {
            Text("Pair iPhone or iPad")
                .font(.title2.weight(.semibold))
                .opacity(shown)
            if let link, let code {
                // Not decorative: VoiceOver reads it as an image, with what to do with it.
                Image(code, scale: 1, label: Text("QR code for pairing an iPhone or iPad"))
                    .interpolation(.none)
                    .resizable()
                    .frame(width: 220, height: 220)
                    .padding(12)
                    .background(.white, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .accessibilityHint("Scan it with Kip on your iPhone or iPad.")
                    .opacity(shown)
                    .overlay { farewell(since: t) }
                    .zIndex(1)
                Group {
                    Text("In Kip on your iPhone or iPad, tap Scan Code and point it at this code. Then tap Pair.")
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                    if let expires = offer.expires {
                        Text("The code works once, until \(expires, format: .dateTime.hour().minute()).")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    Button("Copy Link") { copy(link) }
                }
                .opacity(shown)
            } else {
                NoCodeYet(offer: offer)
            }
            Button("Done", action: done)
                .keyboardShortcut(.defaultAction)
                .opacity(shown)
        }
        .padding(24)
    }

    /// What takes the code's place: the boat, waiting out of sight until it's needed so its clip
    /// starts at once, and then the good news.
    @ViewBuilder
    private func farewell(since t: Double?) -> some View {
        ZStack {
            if !reduceMotion {
                KipClip(name: .leave, size: PairingFarewell.boatSize, plays: (t ?? 0) >= PairingFarewell.clipStarts)
                    .scaleEffect(PairingFarewell.boatScale(at: t ?? 0))
                    .opacity(PairingFarewell.boatOpacity(at: t ?? 0))
                    .offset(x: PairingFarewell.boatOffset(at: t ?? 0))
            }
            if let t, let paired {
                VStack(spacing: 14) {
                    if reduceMotion {
                        KipStill()
                            .frame(width: 96, height: 96)
                            .accessibilityHidden(true)
                    }
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 46))
                        .foregroundStyle(.white, .green)
                        .accessibilityHidden(true)
                    Text(paired.device.pairedWords)
                        .font(.title3.weight(.semibold))
                        .fixedSize()
                }
                .opacity(reduceMotion ? PairingFarewell.doneWithoutMotion(at: t) : PairingFarewell.done(at: t))
            }
        }
        // The space the code has, however large the boat is.
        .frame(width: 0, height: 0)
    }

    /// What the QR code holds: Kip's own address on your private network when this Mac lets
    /// devices in through it, else the agent's own link, but never one to this Mac alone
    /// (`127.0.0.1`), which no phone can open.
    private var link: String? {
        if let url = network.addressForOtherDevices {
            return PairingInvite(url: url, code: offer.code).link
        }
        return offer.usableLink
    }

    /// Checks twice a second whether a device has paired, so the boat leaves here before it arrives
    /// there. Says so when one has, and closes.
    private func waitForTheNewDevice() async {
        while !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(500))
            if let now = try? await store.pairedDevices(), let device = now.first(where: { !known.contains($0.id) }) {
                paired = (device, Date())
                AccessibilityNotification.Announcement(device.pairedWords).post()
                // Without a code there's no place for the boat to leave from.
                if link != nil { try? await Task.sleep(for: .seconds(PairingFarewell.closes)) }
                if !Task.isCancelled { done() }
                return
            }
        }
    }

    private func copy(_ text: String) {
        #if os(macOS)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        #else
        UIPasteboard.general.string = text
        #endif
    }
}

/// In place of the code while no iPhone could reach this Mac with it: why, and what helps.
struct NoCodeYet: View {
    @Environment(PrivateNetworkController.self) private var network
    let offer: PairingOffer

    var body: some View {
        VStack(spacing: 12) {
            Text(whyNoCode)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .foregroundStyle(.secondary)
            switch network.phase {
            case .off, .failed:
                Button("Sign In with Tailscale…") { network.join() }
            case .starting, .needsSignIn, .needsApproval:
                ProgressView().controlSize(.small)
            case .connected, .unavailable:
                EmptyView()
            }
        }
    }

    private var whyNoCode: String {
        switch network.phase {
        case .off, .failed:
            return String(localized: "To pair an iPhone or iPad, sign in with Tailscale here and in Kip on that device, with the same account. Then they can reach this Mac from anywhere.")
        case .starting, .needsSignIn:
            return String(localized: "Finish signing in with Tailscale, and the code appears here.")
        case .needsApproval:
            return String(localized: "Your Tailscale account needs to approve this Mac first. The code appears here once it has.")
        case .connected, .unavailable:
            break
        }
        switch offer.problem {
        case "tailscale_https_off":
            return String(localized: "Turn on HTTPS Certificates in Tailscale's admin console, then show the code again.")
        case "tailscale_off", "tailscale_missing":
            return String(localized: "Open Tailscale on this Mac and sign in, then show the code again.")
        default:
            return String(localized: "Your iPhone or iPad can't reach this Mac yet.")
        }
    }
}

enum QRCode {
    /// A crisp black-on-white QR code for `text`, or nil.
    static func image(for text: String) -> CGImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage?.transformed(by: CGAffineTransform(scaleX: 10, y: 10)) else { return nil }
        return CIContext().createCGImage(output, from: output.extent)
    }
}
