import KipKit
import SwiftUI

/// A command Kip asks to run on your Mac: all of it, exactly as it will run, with the folder,
/// the Mac, what it's for, and what Kip had read before it asked (kip#226).
struct CommandAskView: View {
    let ask: CommandAsk

    private var lines: Int { ask.command.split(separator: "\n", omittingEmptySubsequences: false).count }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !ask.why.isEmpty {
                Text(verbatim: ask.why)
                    .fixedSize(horizontal: false, vertical: true)
            }
            CappedScroll(maxHeight: 220) {
                Text(verbatim: ask.command)
                    .font(.callout.monospaced())
                    .frame(maxWidth: .infinity, alignment: .leading)
                    #if os(macOS)
                    .textSelection(.enabled)
                    #endif
            }
            .padding(12)
            .background(.background, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(.separator.opacity(0.6))
            }
            .accessibilityLabel("Command: \(ask.command)")
            if lines > 6 || ask.command.count > 500 {
                Text("\(lines) lines. Scroll to see all of it.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            Label {
                Text(verbatim: "\(ask.place), \(ask.mac.name)")
            } icon: {
                Image(systemName: "desktopcomputer")
            }
            .font(.subheadline)
            .foregroundStyle(.secondary)
            if let note = ask.readNote {
                Label {
                    Text(verbatim: note)
                        .fixedSize(horizontal: false, vertical: true)
                } icon: {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(Color("Sunset"))
                }
                .font(.subheadline.weight(.medium))
            }
            if let note = ask.riskNote {
                Label {
                    Text(verbatim: note)
                        .fixedSize(horizontal: false, vertical: true)
                } icon: {
                    Image(systemName: "exclamationmark.circle")
                        .foregroundStyle(Color("Sunset"))
                }
                .font(.subheadline)
            }
            Text("It runs on the Mac itself, not in Kip\u{2019}s workspace, and can do what you can do there.")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// In place of Allow on a device that can't allow it.
struct AllowOnThatMac: View {
    let ask: CommandAsk

    var body: some View {
        #if os(iOS)
        Text("Allow this in Kip on \(ask.mac.name). To allow commands from here too, scan that Mac\u{2019}s code once: there, open Settings \u{203A} General \u{203A} Commands on This Mac.")
        #else
        Text("Allow this in Kip on \(ask.mac.name).")
        #endif
    }
}

#if os(macOS)
/// Settings › General on the Mac: whether Kip may ask to run commands here, which iPhones and
/// iPads may allow them, and what ran.
struct MacCommandsSection: View {
    @Environment(MacCommands.self) private var commands
    @State private var linking: CommandLink?
    @State private var showingRecord = false
    private var keys: CommandKeys { .shared }

    var body: some View {
        @Bindable var commands = commands
        Section {
            Toggle("Let Kip Ask to Run Commands", isOn: $commands.isOn)
            if commands.isOn {
                Picker("Ask Before", selection: Binding { commands.ask } set: { commands.setAsk($0) }) {
                    Text("Every Command").tag(MacAnswers.Ask.every)
                    Text("Only Risky Commands").tag(MacAnswers.Ask.risky)
                }
                ForEach(keys.devices) { device in
                    HStack {
                        Label(device.name, systemImage: "iphone")
                        Spacer()
                        Button("Remove", role: .destructive) { keys.remove(device) }
                            .buttonStyle(.borderless)
                            .accessibilityLabel("Remove \(device.name)")
                    }
                }
                // On the Mac that Kip's owner set up, their iPhone can allow commands already.
                if !commands.sharesLoginWithAgent {
                    Button("Allow from iPhone or iPad…") {
                        linking = CommandLink(mac: commands.runner, name: MacCommands.macName, key: CommandProof.newKey())
                    }
                }
            }
            Button("Show What Ran") { showingRecord = true }
        } header: {
            Text("Commands on This Mac")
        } footer: {
            switch commands.ask {
            case .every:
                Text("When you ask for something on this Mac itself, Kip shows you the exact command first and runs it only after you allow it. On the card you can also allow all of a chat\u{2019}s commands. Risky ones still ask.")
            case .risky:
                Text("Kip looks at things, builds and tests without asking, and changes files only in the project\u{2019}s folder. It still asks before a command that deletes, publishes or installs something, uses a password, changes settings, or that it can\u{2019}t read in full.")
            }
        }
        .sheet(item: $linking) { link in
            CommandCodeSheet(link: link) { linking = nil }
        }
        .sheet(isPresented: $showingRecord) {
            RanCommandsSheet { showingRecord = false }
        }
    }
}

/// The code an iPhone or iPad scans to allow commands on this Mac.
private struct CommandCodeSheet: View {
    let link: CommandLink
    let done: () -> Void
    @State private var name = "iPhone"
    @State private var problem = false

    var body: some View {
        VStack(spacing: 16) {
            Text("Allow from iPhone or iPad")
                .font(.title2.weight(.semibold))
            if let image = QRCode.image(for: link.link) {
                Image(image, scale: 1, label: Text("QR code for allowing commands from an iPhone or iPad"))
                    .interpolation(.none)
                    .resizable()
                    .frame(width: 220, height: 220)
                    .padding(12)
                    .background(.white, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            Text("In Kip on your iPhone or iPad, open Settings \u{203A} Devices, tap Scan Code and point it at this code. Only scan it with a device of your own.")
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            TextField("Name", text: $name)
                .textFieldStyle(.roundedBorder)
                .frame(width: 220)
            if problem {
                Text("This Mac couldn\u{2019}t keep it. Try again.").foregroundStyle(.red)
            }
            HStack {
                Button("Cancel", role: .cancel, action: done)
                    .keyboardShortcut(.cancelAction)
                Button("I Scanned It") {
                    let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
                    let device = LinkedCommandDevice(name: name.isEmpty ? "iPhone" : String(name.prefix(60)), key: link.key)
                    if CommandKeys.shared.add(device) { done() } else { problem = true }
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(width: 380)
    }
}

/// Every command that ran on this Mac, newest first.
private struct RanCommandsSheet: View {
    let done: () -> Void
    @State private var ran: [RanCommand]?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("What Ran on This Mac")
                .font(.title2.weight(.semibold))
            if let ran, !ran.isEmpty {
                List(ran) { command in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(verbatim: command.command)
                            .font(.callout.monospaced())
                            .textSelection(.enabled)
                        HStack(spacing: 6) {
                            if let at = command.at {
                                Text(at, format: .dateTime.month(.abbreviated).day().hour().minute())
                            }
                            Text(verbatim: command.outcome)
                            Text(verbatim: command.folder)
                            if let unasked = command.unasked { Text(verbatim: unasked) }
                        }
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 2)
                }
            } else {
                ContentUnavailableView("Nothing Yet", systemImage: "terminal",
                                       description: Text("Commands you allow on this Mac are listed here."))
            }
            HStack {
                Spacer()
                Button("Done", action: done).keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 560, height: 420)
        .task {
            let url = MacCommands.record
            let text = await Task.detached { (try? String(contentsOf: url, encoding: .utf8)) ?? "" }.value
            ran = Array(RanCommand.list(text).prefix(200))
        }
    }
}
#endif

#if os(iOS)
/// Settings › Devices on iPhone and iPad: the Macs this device may allow commands on.
struct CommandLinksSection: View {
    @Binding var scanning: Bool
    private var keys: CommandKeys { .shared }

    var body: some View {
        Section {
            ForEach(keys.macs, id: \.mac) { mac in
                HStack {
                    Label(mac.name, systemImage: "desktopcomputer")
                    Spacer()
                    Button("Remove", role: .destructive) { keys.remove(mac) }
                        .buttonStyle(.borderless)
                        .accessibilityLabel("Remove \(mac.name)")
                }
            }
            Button {
                scanning = true
            } label: {
                Label("Scan Code", systemImage: "qrcode.viewfinder")
            }
        } header: {
            Text("Allow Commands on a Mac")
        } footer: {
            Text("If Kip asks to run a command on a Mac and says to allow it there, open Kip\u{2019}s Settings on that Mac, choose Allow from iPhone or iPad under Commands on This Mac, and scan the code. You do this once.")
        }
    }
}
#endif
