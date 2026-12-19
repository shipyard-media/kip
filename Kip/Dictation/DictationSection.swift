import KipKit
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

/// Settings › Dictation. On iPhone and iPad: whether to use your Mac. On the Mac: whether this
/// Mac takes dictation itself, and how it's getting on.
struct DictationSection: View {
    @Environment(DictationController.self) private var dictation

    var body: some View {
        #if os(macOS)
        MacDictationSection(mac: dictation.mac)
        #else
        PhoneDictationSection()
        #endif
    }
}

#if os(macOS)
private struct MacDictationSection: View {
    @Bindable var mac: MacDictationService

    var body: some View {
        if MacDictationModel.isAvailable {
            Section {
                Toggle("Use This Mac for Dictation", isOn: $mac.isOn)
                status
            } header: {
                Text("Dictation")
            } footer: {
                Text("Kip turns what you say into text here on this Mac, for this Mac and for your iPhone and iPad when they ask. The first time, Kip downloads about \(MacDictationModel.downloadMB) MB. Your voice is never saved.")
            }
        }
    }

    @ViewBuilder
    private var status: some View {
        switch mac.state {
        case .off:
            EmptyView()
        case .downloading(let fraction):
            ProgressView(value: fraction) {
                Text("Downloading…")
            } currentValueLabel: {
                Text(fraction.formatted(.percent.precision(.fractionLength(0))))
            }
        case .loading:
            LabeledContent("Status") {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text("Getting Ready…")
                }
            }
        case .ready:
            LabeledContent("Status", value: String(localized: "Ready"))
        case .failed:
            LabeledContent("Status", value: String(localized: "Couldn't get ready. Check your internet connection."))
            Button("Try Again") { mac.retry() }
        }
    }
}
#else
private struct PhoneDictationSection: View {
    @Environment(DictationController.self) private var dictation
    @Environment(ChatStore.self) private var store
    /// What the Mac said when asked, once it has.
    @State private var answer: Answer?

    enum Answer: Equatable {
        case ready
        case notReady(RemoteDictationError)
    }

    var body: some View {
        @Bindable var dictation = dictation
        Section {
            Toggle("Use Your Mac for Dictation", isOn: $dictation.useMac)
            if dictation.useMac, store.isSetUp {
                LabeledContent("Your Mac") {
                    if let answer {
                        Text(describe(answer))
                    } else {
                        ProgressView().controlSize(.small)
                    }
                }
            }
        } header: {
            Text("Dictation")
        } footer: {
            Text(footer)
        }
        .task(id: dictation.useMac && store.isConnected) {
            answer = nil
            guard dictation.useMac, let address = store.address else { return }
            let problem = await RemoteDictation.check(address: address, network: store.network)
            answer = problem.map { .notReady($0) } ?? .ready
        }
    }

    private func describe(_ answer: Answer) -> String {
        switch answer {
        case .ready, .notReady(.busy):
            return String(localized: "Ready")
        case .notReady(.off):
            return String(localized: "Turned Off")
        case .notReady(.preparing):
            return String(localized: "Getting Ready")
        case .notReady(.unpaired):
            return String(localized: "Not Paired")
        case .notReady(.unreachable):
            return String(localized: "Not Reachable")
        }
    }

    private var footer: String {
        let iPad = UIDevice.current.userInterfaceIdiom == .pad
        var text = iPad
            ? String(localized: "Your Mac turns what you say into text, which can be more accurate for longer messages. When your Mac can't be reached, this iPad does it instead. Your voice is never saved.")
            : String(localized: "Your Mac turns what you say into text, which can be more accurate for longer messages. When your Mac can't be reached, this iPhone does it instead. Your voice is never saved.")
        switch answer {
        case .notReady(.off):
            text += " " + String(localized: "To use it, turn on Use This Mac for Dictation in Kip's Settings on your Mac.")
        case .notReady(.unreachable):
            text += " " + String(localized: "Kip on your Mac needs to be open and signed in to Tailscale.")
        default:
            break
        }
        return text
    }
}
#endif
