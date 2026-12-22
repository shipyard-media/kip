import KipKit
import SwiftUI
#if os(macOS)
import AppKit
import UniformTypeIdentifiers
#else
import UIKit
#endif

/// Kip's Doctor: each part of Kip in plain words, with a button for each problem it can fix.
/// The Mac runs the checks and the fixes; iPhone and iPad show the Mac's report and ask it to
/// run the fixes it offers them.
struct DoctorView: View {
    let report: DoctorReport?
    /// Whether a fix is being run now.
    var isRunning: (DoctorFix) -> Bool = { _ in false }
    /// Whether this device can run (or ask for) the fix.
    var canRun: (DoctorFix) -> Bool = { _ in true }
    /// Why it can't, shown in place of the button: "Sign in on your Mac."
    var whyNot: (DoctorFix) -> String? = { _ in nil }
    var run: (DoctorFix) -> Void
    /// What the last fix did.
    var lastResult: String?
    var checkAgain: (() async -> Void)?
    /// The Mac's diagnostics text, for a bug report.
    var diagnostics: (() async -> String)?

    @State private var asking: DoctorFix?
    @State private var checking = false
    @State private var copied = false

    var body: some View {
        Form {
            Section {
                header
            }
            if let report {
                Section {
                    ForEach(report.sorted) { check in
                        DoctorRow(
                            check: check,
                            running: check.fix.map(isRunning) ?? false,
                            canRun: check.fix.map(canRun) ?? false,
                            whyNot: check.fix.flatMap(whyNot),
                            tap: { fix in
                                if fix.needsApproval { asking = fix } else { run(fix) }
                            }
                        )
                    }
                } footer: {
                    if let lastResult {
                        Text(lastResult)
                    }
                }
            }
            Section {
                if let checkAgain {
                    Button {
                        Task {
                            checking = true
                            await checkAgain()
                            checking = false
                        }
                    } label: {
                        HStack {
                            Text("Check Again")
                            if checking {
                                Spacer()
                                ProgressView().controlSize(.small)
                            }
                        }
                    }
                    .disabled(checking)
                }
                diagnosticsButtons
            } footer: {
                if diagnostics != nil {
                    Text("Diagnostics are for reporting a problem. They leave out keys, tokens and your home folder\u{2019}s name.")
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Doctor")
        .alert(
            asking.map { "\($0.label)?" } ?? "",
            isPresented: Binding(get: { asking != nil }, set: { if !$0 { asking = nil } }),
            presenting: asking
        ) { fix in
            Button("Allow") { run(fix) }
            Button("Not Now", role: .cancel) {}
        } message: { fix in
            Text(fix.approvalMessage ?? "Kip will make a change on your Mac.")
        }
    }

    @ViewBuilder
    private var header: some View {
        HStack(spacing: 12) {
            Image(systemName: headerSymbol)
                .font(.system(size: 30))
                .foregroundStyle(headerColor)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(report?.headline ?? "Checking\u{2026}")
                    .font(.headline)
                if let report {
                    Text("Checked \(report.checkedAt, style: .relative) ago")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    Text("Kip on your Mac hasn\u{2019}t checked yet.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(.vertical, 4)
    }

    private var headerSymbol: String {
        guard let report else { return "stethoscope" }
        switch report.overall {
        case .problem: return "cross.case.fill"
        case .working: return "arrow.triangle.2.circlepath"
        default: return "checkmark.seal.fill"
        }
    }

    private var headerColor: Color {
        guard let report else { return .secondary }
        switch report.overall {
        case .problem: return .red
        case .working: return .orange
        default: return .green
        }
    }

    @ViewBuilder
    private var diagnosticsButtons: some View {
        if let diagnostics {
            Button(copied ? "Copied" : "Copy Diagnostics") {
                Task {
                    let text = await diagnostics()
                    #if os(macOS)
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(text, forType: .string)
                    #else
                    UIPasteboard.general.string = text
                    #endif
                    copied = true
                    try? await Task.sleep(for: .seconds(2))
                    copied = false
                }
            }
            #if os(macOS)
            Button("Save Diagnostics\u{2026}") {
                Task {
                    let text = await diagnostics()
                    DiagnosticsSaver.save(text)
                }
            }
            #endif
        } else if let report {
            ShareLink(item: report.plainText) {
                Text("Share Report")
            }
        }
    }
}

private struct DoctorRow: View {
    let check: DoctorCheck
    let running: Bool
    let canRun: Bool
    let whyNot: String?
    let tap: (DoctorFix) -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            symbol
                .frame(width: 20)
                .padding(.top, 2)
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline) {
                    Text(check.title)
                    Spacer(minLength: 8)
                    Text(check.summary)
                        .foregroundStyle(summaryColor)
                        .multilineTextAlignment(.trailing)
                }
                if let explanation = check.explanation, !explanation.isEmpty, check.status != .ok {
                    Text(explanation)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let fix = check.fix, fix.action != .unknown {
                    if canRun {
                        HStack {
                            Button(fix.label) { tap(fix) }
                                .disabled(running)
                            if running {
                                ProgressView().controlSize(.small)
                            }
                        }
                        .padding(.top, 2)
                    } else if let whyNot {
                        Text(whyNot)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder
    private var symbol: some View {
        switch check.status {
        case .ok:
            Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
        case .off:
            Image(systemName: "minus.circle").foregroundStyle(.secondary)
        case .working:
            ProgressView().controlSize(.small)
        case .notice:
            Image(systemName: "exclamationmark.circle.fill").foregroundStyle(.orange)
        case .problem:
            Image(systemName: "xmark.octagon.fill").foregroundStyle(.red)
        }
    }

    private var summaryColor: Color {
        switch check.status {
        case .problem: return .red
        case .notice: return .orange
        default: return .secondary
        }
    }
}

#if os(macOS)
/// Saves diagnostics where you choose, as a text file.
enum DiagnosticsSaver {
    @MainActor
    static func save(_ text: String) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.plainText]
        let stamp = Date().formatted(.iso8601.year().month().day())
        panel.nameFieldStringValue = "Kip Diagnostics \(stamp).txt"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        try? text.write(to: url, atomically: true, encoding: .utf8)
    }
}

/// The Doctor on the Mac, opened from Settings › Background Services.
struct MacDoctorSheet: View {
    @Environment(DoctorController.self) private var doctor
    @Environment(Navigator.self) private var navigator
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            DoctorView(
                report: doctor.report.checks.isEmpty ? nil : doctor.report,
                isRunning: { doctor.isRunning($0) },
                run: { fix in
                    doctor.run(fix, navigator: navigator)
                    if fix.action == .signInAgent { dismiss() }
                },
                lastResult: doctor.lastResult,
                checkAgain: { await doctor.check() },
                diagnostics: { await doctor.diagnostics() }
            )
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .frame(minWidth: 460, minHeight: 520)
    }
}
#endif

#if os(iOS)
/// The Doctor on iPhone and iPad: your Mac's report, and the fixes it lets this device ask for.
struct RemoteDoctorPage: View {
    @Environment(ChatStore.self) private var store
    @State private var asked: Set<String> = []
    @State private var problem: String?

    var body: some View {
        Group {
            if store.canDoctor {
                DoctorView(
                    report: store.doctorReport,
                    isRunning: { asked.contains($0.id) },
                    canRun: { $0.remote },
                    whyNot: { fix in
                        switch fix.action {
                        case .signInAgent, .reinstallAgent: return "Do this in Kip on your Mac."
                        default: return "Fix this in Kip on your Mac."
                        }
                    },
                    run: { fix in
                        asked.insert(fix.id)
                        problem = nil
                        Task {
                            do {
                                try await store.requestDoctorFix(fix)
                            } catch {
                                asked.remove(fix.id)
                                problem = "Your Mac didn\u{2019}t take the request. Check again, then try once more."
                            }
                        }
                    },
                    lastResult: problem ?? (asked.isEmpty ? nil : "Your Mac is on it. This page updates when it\u{2019}s done."),
                    checkAgain: { await store.refreshDoctor() }
                )
                .task { await store.refreshDoctor() }
                .onChange(of: store.doctorReport) { _, _ in asked.removeAll() }
            } else {
                Form {
                    Section {
                        Text("Update Kip on your Mac to see its Doctor here.")
                            .foregroundStyle(.secondary)
                    }
                }
                .navigationTitle("Doctor")
            }
        }
    }
}
#endif
