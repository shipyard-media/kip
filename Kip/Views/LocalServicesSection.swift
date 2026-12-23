#if os(macOS)
import KipKit
import SwiftUI

/// Settings on the Mac: one plain status for Kip's local background services, a Start at Login
/// toggle, a one-click restart control, and the Doctor. Never shows the helpers' names or raw
/// errors (#122); those are in the Doctor's diagnostics.
struct LocalServicesSection: View {
    @Environment(LocalServicesController.self) private var services
    @Environment(DoctorController.self) private var doctor
    @State private var showingDetails = false
    @State private var showingDoctor = false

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
                    ProgressView().controlSize(.small)
                }
                Spacer()
                Button("Open Doctor\u{2026}") { showingDoctor = true }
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
            if services.loginItemError != nil {
                Text("Kip couldn\u{2019}t change Start at Login. Try again, or change it in System Settings \u{203A} General \u{203A} Login Items.")
                    .foregroundStyle(.red)
            } else if doctor.report.hasProblem, !status.hasProblem {
                // The services run, but something they need doesn't (Apple's container tool, its protection).
                Text("\(doctor.report.headline). Open Doctor to see what\u{2019}s wrong.")
                    .foregroundStyle(.red)
            } else {
                Text(status.detail)
                    .foregroundStyle(status.hasProblem ? .red : .secondary)
            }
        }
        .sheet(isPresented: $showingDoctor) {
            MacDoctorSheet()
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
