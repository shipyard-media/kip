#if os(macOS)
import KipKit
import SwiftUI

/// The first time Kip runs on a Mac: what its workspace needs, and why macOS is about to ask
/// for a password. After Apple's container tool is installed, one button does the rest. The
/// Doctor has the same steps for later.
struct WorkspaceSetupSheet: View {
    @Environment(DoctorController.self) private var doctor
    @Environment(\.dismiss) private var dismiss

    /// Set once you've finished or chosen Not Now, so it doesn't come back by itself.
    private static let shownKey = "workspaceSetupShown"
    static var shouldShow: Bool { !UserDefaults.standard.bool(forKey: shownKey) }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 6) {
                Text(step == nil ? "Kip Is Ready" : "Set Up Kip\u{2019}s Workspace")
                    .font(.title2.bold())
                Text("Kip runs code and browses in a workspace of its own, kept apart from your files and your network. Setting it up happens once.")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            VStack(alignment: .leading, spacing: 14) {
                ForEach(WorkspaceSetupStep.allCases) { item in
                    row(item)
                }
            }
            if let problem = doctor.setupProblem {
                Text(problem)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            } else if step != nil {
                Text("To use Kip here with another Mac instead, choose Not Now and pair with that Mac in Settings.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                if step != nil {
                    // Closing this doesn't stop a download that's under way.
                    Button(doctor.isSettingUp ? "Close" : "Not Now") { finish() }
                }
                Spacer()
                switch step {
                case nil:
                    Button("Done") { finish() }
                        .keyboardShortcut(.defaultAction)
                case .tool:
                    Button("Download from Apple") { doctor.openEngineDownload() }
                        .keyboardShortcut(.defaultAction)
                default:
                    if doctor.isSettingUp { ProgressView().controlSize(.small) }
                    Button("Set Up") { Task { await doctor.setUpWorkspace() } }
                        .keyboardShortcut(.defaultAction)
                        .disabled(doctor.isSettingUp)
                }
            }
        }
        .padding(24)
        .frame(width: 500)
        .interactiveDismissDisabled()
        // Notices by itself when Apple's installer is done.
        .task(id: step) {
            while step == .tool, !Task.isCancelled {
                try? await Task.sleep(for: .seconds(4))
                await doctor.check()
            }
        }
    }

    private var step: WorkspaceSetupStep? { doctor.setupStep }

    @ViewBuilder
    private func row(_ item: WorkspaceSetupStep) -> some View {
        let done = step.map { item.rawValue < $0.rawValue } ?? true
        let current = item == step
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: done ? "checkmark.circle.fill" : "\(item.rawValue + 1).circle")
                .foregroundStyle(done ? AnyShapeStyle(.green) : current ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                .accessibilityLabel(done ? "Done" : "Step \(item.rawValue + 1)")
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title)
                    .fontWeight(current ? .semibold : .regular)
                if !done {
                    Text(item.explanation)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func finish() {
        UserDefaults.standard.set(true, forKey: Self.shownKey)
        dismiss()
    }
}
#endif
