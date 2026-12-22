import KipKit
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

/// A row's icon the way Settings on iPhone draws it: a white symbol on a small colored
/// rounded square.
struct SettingsIcon: View {
    let symbol: String
    let color: Color

    @ScaledMetric(relativeTo: .body) private var side: CGFloat = 29

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: side * 0.55, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: side, height: side)
            .background(color.gradient, in: RoundedRectangle(cornerRadius: side * 0.24, style: .continuous))
            .accessibilityHidden(true)
    }
}

/// A row that opens one page of Settings, with its icon.
struct SettingsLink<Destination: View>: View {
    let title: LocalizedStringKey
    let symbol: String
    let color: Color
    @ViewBuilder var destination: () -> Destination

    var body: some View {
        NavigationLink {
            destination()
        } label: {
            Label {
                Text(title)
            } icon: {
                SettingsIcon(symbol: symbol, color: color)
            }
        }
    }
}

/// Which added coding agent does the work when you don't ask for a particular one. Any device
/// can choose; adding agents and signing in to them stay on the Mac.
struct DefaultAgentSection: View {
    @Environment(ChatStore.self) private var store
    @Binding var list: CodingAgentList?
    @State private var problem: String?

    var body: some View {
        if let list, !added(list).isEmpty {
            Section {
                Picker("Default Agent", selection: selection(list)) {
                    ForEach(added(list)) { agent in
                        Text(agent.name).tag(Optional(agent.id))
                    }
                }
            } footer: {
                if let problem {
                    Text(problem).foregroundStyle(.red)
                } else {
                    Text("Kip uses this agent for coding work unless you ask for another.")
                }
            }
        }
    }

    private func added(_ list: CodingAgentList) -> [CodingAgent] {
        list.sorted.filter { $0.state == .added }
    }

    private func selection(_ list: CodingAgentList) -> Binding<String?> {
        Binding {
            list.agents.first(where: \.isDefault)?.id ?? list.defaultID
        } set: { id in
            guard let id else { return }
            problem = nil
            Task {
                do {
                    try await store.setDefaultAgent(id)
                    if let fresh = try? await store.codingAgents() { self.list = fresh }
                } catch {
                    problem = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
                }
            }
        }
    }
}

#if os(iOS)
/// The coding agents on your Mac, as iPhone and iPad see them: which are ready, which need
/// signing in, and which aren't added. Adding them and signing in happen in Kip on the Mac,
/// and the section says so rather than leaving it out.
struct CodingAgentsStatusSection: View {
    let list: CodingAgentList?

    var body: some View {
        Section {
            if let list {
                ForEach(list.sorted) { agent in
                    HStack(alignment: .firstTextBaseline) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(agent.name)
                            if !agent.summary.isEmpty {
                                Text(agent.summary)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        Spacer()
                        Text(status(agent))
                            .font(.subheadline)
                            .foregroundStyle(isReady(agent) ? .secondary : Color("Sunset"))
                            .multilineTextAlignment(.trailing)
                    }
                    .accessibilityElement(children: .combine)
                }
            } else {
                Text("Your Mac can\u{2019}t be reached right now, so its coding agents can\u{2019}t be shown.")
                    .foregroundStyle(.secondary)
            }
        } header: {
            Text("On Your Mac")
        } footer: {
            Text("Coding agents are added and signed in with Kip on your Mac, so keys never leave it.")
        }
    }

    private func isReady(_ agent: CodingAgent) -> Bool {
        guard agent.state == .added else { return false }
        if agent.subscriptionSignedIn == true { return true }
        return agent.subscriptionSignedIn == nil && agent.signedIn
    }

    private func status(_ agent: CodingAgent) -> String {
        switch agent.state {
        case .added:
            if agent.subscriptionSignedIn == true {
                return String(localized: "Subscription ready")
            }
            if agent.hasAPIKeyOnly {
                return String(localized: "API key only")
            }
            return agent.hasAnyAuth ? String(localized: "Ready") : String(localized: "Sign in on your Mac")
        case .adding:
            return String(localized: "Adding\u{2026}")
        case .failed:
            return String(localized: "Couldn\u{2019}t add")
        case .notAdded:
            return String(localized: "Not added")
        }
    }
}

/// This iPhone or iPad and the Mac it's paired with. Pairing more devices, and removing
/// them, happens on the Mac, which shows the code to scan.
struct ThisDeviceSection: View {
    @Environment(ChatStore.self) private var store

    var body: some View {
        Section {
            LabeledContent("This \(UIDevice.current.userInterfaceIdiom == .pad ? "iPad" : "iPhone")",
                           value: UIDevice.current.name)
            if let address = store.address {
                LabeledContent("Paired With", value: address.displayHost)
            }
        } header: {
            Text("Devices")
        } footer: {
            Text("To pair another iPhone or iPad, or remove one, open Kip\u{2019}s Settings on your Mac and choose Devices.")
        }
    }
}
#endif
