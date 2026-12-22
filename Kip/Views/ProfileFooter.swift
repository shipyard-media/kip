import KipKit
import SwiftUI

struct ProfileFooter: View {
    @Environment(ChatStore.self) private var store
    @Environment(Navigator.self) private var navigator
    /// Turns clicks on the bar into opening and closing the menu. See `PopoverToggle`.
    @State private var toggle = PopoverToggle()
    /// The menu's GitHub line, kept between openings so the menu opens on what it showed last
    /// rather than "Not connected" until the Mac answers.
    @State private var github: GitHubConnection?

    /// On iPhone the Search field sits at the bottom of the screen, right under the profile
    /// bar, so a popover opening downward from the bar lands on it and gets clipped. There the
    /// menu comes up as a sheet instead. iPad and the Mac keep the popover. This goes by device
    /// rather than size class, because the iPad sidebar can report a compact width too.
    private var showsMenuAsSheet: Bool {
        #if os(iOS)
        UIDevice.current.userInterfaceIdiom == .phone
        #else
        false
        #endif
    }

    var body: some View {
        #if os(macOS)
        let name = ProfileSummary.name(profile: store.profile, localFullName: NSFullUserName())
        let status = ProfileStatus(connection: store.connection, isMac: true)
        #else
        let name = ProfileSummary.name(profile: store.profile, localFullName: nil)
        let status = ProfileStatus(connection: store.connection, isMac: false)
        #endif
        let words = ProfileSummary.statusWords(status)
        Button(action: activated) {
            HStack {
                ProfileAvatar(name: name, seed: store.profile?.userID ?? "")
                VStack(alignment: .leading, spacing: 2) {
                    Text(name).font(.callout.weight(.semibold)).lineLimit(1)
                    HStack(spacing: 4) {
                        statusIndicator(status)
                        Text(words).lineLimit(1)
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
                Spacer()
                Image(systemName: "chevron.up").font(.caption).foregroundStyle(.secondary)
            }
            .padding(.vertical, 8)
            .padding(.horizontal)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        #if os(macOS)
        // Opens and closes the menu on mouse-down, like a menu, rather than waiting for the
        // button's mouse-up.
        .background(MouseDownReporter(onMouseDown: pressed, onMouseUp: released,
                                      currentPress: { toggle.currentPress }))
        #endif
        // Its own background on every platform, so nothing behind the bar can show through.
        // It reaches under the home indicator on iPhone.
        .background {
            #if os(macOS)
            Rectangle().fill(.bar)
            #else
            Rectangle().fill(.bar).ignoresSafeArea(edges: .bottom)
            #endif
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(name), \(words)")
        .accessibilityHint("Opens Settings and connection details.")
        .modifier(ProfileMenuPresentation(name: name, status: status, asSheet: showsMenuAsSheet,
                                          isPresented: menuShown, github: $github,
                                          onDismiss: openSettingsAfterMenu))
        .task {
            // AppKit and iPadOS split-view skip presenting a popover whose binding starts true
            // before the sidebar is mounted. Re-triggering once it appears makes demo mode show it.
            guard DemoScreen(environment: ProcessInfo.processInfo.environment) == .profile,
                  navigator.showingProfileMenu else { return }
            navigator.showingProfileMenu = false
            do { try await Task.sleep(for: .milliseconds(500)) } catch { return }
            guard !Task.isCancelled else { return }
            navigator.showingProfileMenu = true
        }
    }

    /// Whether the menu shows. When the popover closes itself (a click outside it, Escape),
    /// `toggle` hears when, so the click that closed it doesn't open it again.
    private var menuShown: Binding<Bool> {
        Binding {
            navigator.showingProfileMenu
        } set: { shown in
            if !shown, navigator.showingProfileMenu { toggle.popoverClosedItself(at: Self.now) }
            navigator.showingProfileMenu = shown
        }
    }

    /// The button's action: a click's mouse-up, the keyboard, VoiceOver or a tap.
    private func activated() {
        #if os(macOS)
        let release = NSApp.currentEvent.flatMap { $0.type == .leftMouseUp ? $0.timestamp : nil }
        #else
        let release: TimeInterval? = nil
        #endif
        if let shown = toggle.activated(pointerReleaseAt: release, isPresented: navigator.showingProfileMenu) {
            navigator.showingProfileMenu = shown
        }
    }

    #if os(macOS)
    private func pressed(_ event: NSEvent) {
        if let shown = toggle.pressBegan(at: event.timestamp, isPresented: navigator.showingProfileMenu) {
            navigator.showingProfileMenu = shown
        }
    }

    /// A mouse-up anywhere has been handled. A press on the bar whose mouse-up never ran the
    /// button's action (a click that closed the menu, or a press dragged off the bar) stops
    /// waiting for its release, so a later VoiceOver activation isn't taken for that release.
    private func released(_ press: Int, at time: TimeInterval) {
        toggle.pressEnded(afterPress: press, at: time)
    }
    #endif

    /// The time of what's happening now, on `NSEvent.timestamp`'s clock: the event being
    /// handled when there is one, so everything one click causes has the same time.
    private static var now: TimeInterval {
        #if os(macOS)
        NSApp.currentEvent?.timestamp ?? ProcessInfo.processInfo.systemUptime
        #else
        ProcessInfo.processInfo.systemUptime
        #endif
    }

    /// Opens Settings once the profile popover has finished closing. On iPhone and iPad,
    /// showing the Settings sheet while the popover is still closing can drop the sheet.
    private func openSettingsAfterMenu() {
        #if os(iOS)
        guard let tab = navigator.settingsAfterProfileMenu else { return }
        navigator.settingsAfterProfileMenu = nil
        navigator.showingModelsAndConnections = tab == .connections
        navigator.showingSettings = true
        #endif
    }

    @ViewBuilder
    private func statusIndicator(_ status: ProfileStatus) -> some View {
        switch status {
        case .connecting: ProgressView().controlSize(.mini)
        case .offline: Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.yellow)
        case .thisMac, .connected: Circle().fill(.green).frame(width: 6, height: 6)
        case .notSetUp: Circle().fill(.gray).frame(width: 6, height: 6)
        }
    }
}

/// Shows the profile menu: a sheet on iPhone, a popover on iPad and the Mac. Only one of the
/// two is attached, so they can't interfere with each other.
private struct ProfileMenuPresentation: ViewModifier {
    let name: String
    let status: ProfileStatus
    let asSheet: Bool
    @Binding var isPresented: Bool
    @Binding var github: GitHubConnection?
    let onDismiss: () -> Void

    func body(content: Content) -> some View {
        #if os(iOS)
        if asSheet {
            content.sheet(isPresented: $isPresented) {
                ProfileMenu(name: name, status: status, github: $github, fillsWidth: true)
                    .presentationDetents([.medium, .large])
                    .presentationDragIndicator(.visible)
                    // Runs once the sheet has left the screen, after it closes.
                    .onDisappear(perform: onDismiss)
            }
        } else {
            content.popover(isPresented: $isPresented, arrowEdge: .top) {
                ProfileMenu(name: name, status: status, github: $github)
                    // The iPad sidebar can report a compact width, where a popover would
                    // otherwise turn into a sheet.
                    .presentationCompactAdaptation(.popover)
                    // Runs once the popover's content has left the screen, after it closes.
                    .onDisappear(perform: onDismiss)
            }
        }
        #else
        content.popover(isPresented: $isPresented, arrowEdge: .top) {
            ProfileMenu(name: name, status: status, github: $github)
        }
        #endif
    }
}

#if os(macOS)
/// Reports each left mouse-down inside its bounds as it happens, before the view under it
/// handles it, and passes it on. Sits behind the profile bar; it never takes clicks itself.
private struct MouseDownReporter: NSViewRepresentable {
    let onMouseDown: (NSEvent) -> Void
    /// Called after each left mouse-up has been handled, wherever it landed, with the press
    /// that was latest when the mouse-up arrived and the mouse-up's time.
    let onMouseUp: (Int, TimeInterval) -> Void
    /// Which press is the latest, read as each mouse-up arrives.
    let currentPress: () -> Int

    init(onMouseDown: @escaping (NSEvent) -> Void, onMouseUp: @escaping (Int, TimeInterval) -> Void,
         currentPress: @escaping () -> Int) {
        self.onMouseDown = onMouseDown
        self.onMouseUp = onMouseUp
        self.currentPress = currentPress
    }

    func makeNSView(context: Context) -> ReporterView { ReporterView() }

    func updateNSView(_ view: ReporterView, context: Context) {
        view.onMouseDown = onMouseDown
        view.onMouseUp = onMouseUp
        view.currentPress = currentPress
    }

    static func dismantleNSView(_ view: ReporterView, coordinator: ()) { view.stop() }

    final class ReporterView: NSView {
        var onMouseDown: ((NSEvent) -> Void)?
        var onMouseUp: ((Int, TimeInterval) -> Void)?
        var currentPress: (() -> Int)?
        private var monitor: Any?
        private var mouseUpMonitor: Any?
        /// Counts mouse-ups, so a scheduled end only runs for the mouse-up that scheduled it.
        private var mouseUps = 0

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window == nil { stop() } else { start() }
        }

        private func start() {
            guard monitor == nil else { return }
            // Mouse events arrive on the main thread.
            monitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { [weak self] event in
                MainActor.assumeIsolated { self?.report(event) }
                return event
            }
            mouseUpMonitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseUp) { [weak self] event in
                MainActor.assumeIsolated { self?.reportMouseUp(event) }
                return event
            }
        }

        func stop() {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
            if let mouseUpMonitor { NSEvent.removeMonitor(mouseUpMonitor) }
            mouseUpMonitor = nil
        }

        /// A local monitor sees a mouse-up before the button's action runs for it. Once this
        /// pass of the main run loop has handled the mouse-up (the button's action included),
        /// and before it handles the next event, the press is told its release is over. Every
        /// left mouse-up in the app counts, outside the bar and in the popover included.
        private func reportMouseUp(_ event: NSEvent) {
            let press = currentPress?() ?? 0
            let time = event.timestamp
            mouseUps += 1
            let count = mouseUps
            CFRunLoopPerformBlock(CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue) { [weak self] in
                MainActor.assumeIsolated {
                    guard let self, self.mouseUpMonitor != nil, self.mouseUps == count else { return }
                    self.onMouseUp?(press, time)
                }
            }
            CFRunLoopWakeUp(CFRunLoopGetMain())
        }

        private func report(_ event: NSEvent) {
            // Only a click this window takes: not one under a sheet or an alert, and not one
            // while the sidebar is hidden.
            guard let window, event.window === window, window.attachedSheet == nil,
                  NSApp.modalWindow == nil, !isHiddenOrHasHiddenAncestor,
                  // bounds, not visibleRect: SwiftUI's background view can report a visibleRect
                  // far taller than itself (the whole sidebar column), which made a click
                  // anywhere in the sidebar count as a press on the profile bar (#107).
                  // Intersecting with visibleRect still ignores the part a superview clips.
                  bounds.intersection(visibleRect).contains(convert(event.locationInWindow, from: nil))
            else { return }
            onMouseDown?(event)
        }
    }
}
#endif

struct ProfileAvatar: View {
    let name: String
    let seed: String
    private static let colors: [Color] = [.indigo, .purple, .blue, .brown, .teal, .pink]

    var body: some View {
        ZStack {
            Circle().fill(Self.colors[ProfileSummary.tintIndex(for: seed, count: Self.colors.count)].gradient)
            Group {
                if let initials = ProfileSummary.initials(name) { Text(initials) }
                else { Image(systemName: "person.fill") }
            }
            .font(.caption.weight(.semibold))
            .foregroundStyle(.white)
        }
        .frame(width: 28, height: 28)
        .accessibilityHidden(true)
    }
}

struct ProfileMenu: View {
    @Environment(ChatStore.self) private var store
    @Environment(Navigator.self) private var navigator
    #if os(macOS)
    @Environment(\.openSettings) private var openSettings
    #else
    @Environment(PrivateNetworkController.self) private var network
    #endif
    let name: String
    let status: ProfileStatus
    /// Kept by the footer, so it lasts from one opening to the next.
    @Binding var github: GitHubConnection?
    /// True in the iPhone sheet, where the menu stretches to the sheet's width.
    var fillsWidth = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                ProfileAvatar(name: name, seed: store.profile?.userID ?? "")
                VStack(alignment: .leading) {
                    Text(name).font(.headline).lineLimit(1)
                    if let device = store.profile?.deviceName { Text(device).font(.caption).lineLimit(1) }
                }
            }
            Divider()
            Button("Settings", systemImage: "gearshape") { settings(.general) }
            Divider()
            Button {
                settings(.connections)
            } label: {
                VStack(alignment: .leading, spacing: 3) {
                    Label("Models & Connections", systemImage: "link")
                    Group {
                        Text("Default model: \(store.defaultModel?.name ?? String(localized: "None"))")
                        Text(github?.state == .connected ? "GitHub: Connected" : "GitHub: Not connected")
                        if store.modelList.models.contains(where: { !$0.available }) {
                            Text("Some models need attention.")
                        }
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
            }
            #if os(iOS)
            .disabled(!store.isSetUp)
            #endif
            Divider()
            VStack(alignment: .leading, spacing: 3) {
                Text("Your Mac").font(.headline)
                Text(ProfileSummary.statusWords(status))
                #if os(iOS)
                if network.phase == .connected { Text("Over Tailscale") }
                if network.phase == .starting { Text("Connecting through Tailscale…") }
                #endif
            }
            .font(.caption)
            if case .offline = status {
                Button("Try Again") { Task { await store.refresh() } }
            }
            if store.profile?.switchable == true {
                Divider()
                Button("Switch Account…") {}
            }
        }
        .buttonStyle(.plain)
        .padding()
        .frame(width: fillsWidth ? nil : 280, alignment: .leading)
        .frame(maxWidth: fillsWidth ? .infinity : nil, alignment: .leading)
        .task(id: store.isConnected) { github = await ConnectionsSection.load(from: store) ?? github }
    }

    private func settings(_ tab: SettingsTab) {
        #if os(macOS)
        navigator.showingProfileMenu = false
        navigator.settingsTab = tab
        openSettings()
        #else
        // Close the popover first; the footer opens Settings when it has finished closing.
        navigator.settingsAfterProfileMenu = tab
        navigator.showingProfileMenu = false
        #endif
    }
}
