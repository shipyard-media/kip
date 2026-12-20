#if os(macOS)
import KipKit
import SwiftUI

/// Settings on the Mac: one plain status for Kip's local background services (exeat, musterbook,
/// and planloopd), a Start at Login toggle, and a one-click restart control.
struct LocalServicesSection: View {
    @Environment(LocalServicesController.self) private var services
    @State private var showingDetails = false

    private var status: LocalServicesStatus { services.status }

    var body: some View {
        Section {
            LabeledContent("Status") {
                HStack(spacing: 6) {
                    Circle()
                        .fill(statusColor)
                        .frame(width: 8, height: 8)
                        .accessibilityHidden(true)
                    Text(status.headline)
                        .foregroundStyle(status.hasProblem ? .red : .primary)
                }
            }
            Toggle("Start at Login", isOn: loginBinding)
            HStack {
                if status.isAllStopped {
                    Button("Start Services") {
                        Task { await services.start() }
                    }
                    .disabled(status.isBusy)
                } else {
                    Button("Restart Services") {
                        Task { await services.restart() }
                    }
                    .disabled(status.isBusy)
                }
                if status.isBusy {
                    Spacer()
                    ProgressView().controlSize(.small)
                }
            }
            DisclosureGroup("Details", isExpanded: $showingDetails) {
                ForEach(DaemonKind.allCases) { kind in
                    let daemonState = status.state(for: kind)
                    LabeledContent(kind.displayName) {
                        Text(daemonState.label)
                            .foregroundStyle(daemonState.hasProblem ? .red : .secondary)
                    }
                }
            }
        } header: {
            Text("Background Services")
        } footer: {
            if let loginError = services.loginItemError {
                Text(loginError).foregroundStyle(.red)
            } else {
                Text(status.detail)
                    .foregroundStyle(status.hasProblem ? .red : .secondary)
            }
        }
    }

    private var statusColor: Color {
        if status.isHealthy { return .green }
        if status.isBusy { return .orange }
        if status.hasProblem { return .red }
        return .secondary
    }

    private var loginBinding: Binding<Bool> {
        Binding(
            get: { services.startAtLogin },
            set: { services.setStartAtLogin($0) }
        )
    }
}
#endif
