#if os(iOS)
import Accessibility
import KipKit
import SwiftUI
import UIKit

/// The first time this iPhone or iPad pairs: the boat that left the Mac sails in and stops, and
/// Kip says hello. Then the conversations, which load underneath meanwhile (kip#212). A tap goes
/// straight to them.
struct PairedHello: View {
    let since: Date
    let done: () -> Void

    @Environment(ChatStore.self) private var store
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// For the soft tap as the boat stops.
    @State private var landed = false

    private static let shownKey = "KipSaidHelloAfterPairing"

    /// Shows it if this device hasn't had it yet. With VoiceOver on, it's said and not shown.
    static func showOnce(in navigator: Navigator) {
        let defaults = UserDefaults.standard
        guard !defaults.bool(forKey: shownKey) else { return }
        defaults.set(true, forKey: shownKey)
        if UIAccessibility.isVoiceOverRunning {
            Task {
                // Once Settings has gone, whose closing would cut it short.
                try? await Task.sleep(for: .seconds(1))
                AccessibilityNotification.Announcement(line).post()
            }
        } else {
            navigator.arrived = Date()
        }
    }

    private static var line: String {
        UIDevice.current.userInterfaceIdiom == .pad
            ? String(localized: "This iPad is paired with your Mac.")
            : String(localized: "This iPhone is paired with your Mac.")
    }

    var body: some View {
        TimelineView(.animation) { context in
            GeometryReader { screen in
                scene(at: context.date.timeIntervalSince(since), in: screen.size)
            }
            // The whole screen, so the boat starts out of sight on an iPhone held sideways too.
            .ignoresSafeArea()
            .background(Color(uiColor: .systemBackground).ignoresSafeArea())
            .opacity(PairingHello.all(at: context.date.timeIntervalSince(since)))
        }
        .contentShape(Rectangle())
        .onTapGesture(perform: done)
        .sensoryFeedback(.impact(flexibility: .soft), trigger: landed)
        .task {
            await wait(until: PairingHello.lands)
            guard !Task.isCancelled else { return }
            if !reduceMotion { landed = true }
            await wait(until: PairingHello.ends)
            if !Task.isCancelled { done() }
        }
    }

    private func scene(at t: Double, in screen: CGSize) -> some View {
        // Smaller on an iPhone held sideways, so the words still fit under it.
        let size = min(PairingHello.boatSize, screen.height * 0.5)
        // A little above the middle.
        let middle = screen.height * 0.4366
        return ZStack {
            Group {
                if reduceMotion {
                    KipStill()
                        .frame(width: size, height: size)
                        .accessibilityHidden(true)
                        .background { BoatShade(size: size) }
                        .opacity(PairingHello.boatWithoutMotion(at: t))
                } else {
                    KipClip(name: .arrive, size: size, plays: t >= PairingHello.clipStarts)
                        .offset(x: PairingHello.boatOffset(at: t, width: screen.width, size: size))
                }
            }
            .position(x: screen.width / 2, y: middle)

            VStack(spacing: 8) {
                Text(PairingHello.words(name: store.profile?.displayName))
                    .font(.title.weight(.bold))
                    .opacity(PairingHello.hello(at: t))
                    .offset(y: 8 * (1 - PairingHello.hello(at: t)))
                Text(Self.line)
                    .font(.body)
                    .foregroundStyle(.secondary)
                    .opacity(PairingHello.line(at: t))
            }
            .multilineTextAlignment(.center)
            .lineLimit(2)
            .minimumScaleFactor(0.5)
            .frame(width: max(0, screen.width - 48), height: 110)
            .position(x: screen.width / 2, y: middle + size / 2 + 60)
        }
    }

    private func wait(until t: Double) async {
        let left = t - Date().timeIntervalSince(since)
        if left > 0 { try? await Task.sleep(for: .seconds(left)) }
    }
}
#endif
