#if os(macOS)
import Foundation
import KipKit
import ServiceManagement

/// Turns Kip's Messages reader on and off in this Mac login. launchd starts it when Kip asks
/// something and it quits by itself, so nothing runs in between.
@MainActor
enum MessagesReaderAgent {
    enum State {
        case on, off
        /// Turned off under Login Items & Extensions, or waiting for a yes there.
        case needsApproval
        /// This copy of Kip isn't signed by a developer team, so the reader won't answer.
        case unsigned
    }

    /// The build it was last turned on for.
    private static let buildKey = "messagesReaderBuild"

    private static var service: SMAppService? {
        MessagesSetup.serviceName.map { SMAppService.agent(plistName: $0 + ".plist") }
    }

    private static var build: String {
        let info = Bundle.main.infoDictionary
        return "\(info?["CFBundleShortVersionString"] ?? "") \(info?["CFBundleVersion"] ?? "")"
    }

    static var state: State {
        guard MessagesSetup.isSigned else { return .unsigned }
        switch service?.status {
        case .enabled: return .on
        case .requiresApproval: return .needsApproval
        default: return .off
        }
    }

    @discardableResult
    static func start() -> State {
        if state == .off {
            try? service?.register()
            UserDefaults.standard.set(build, forKey: buildKey)
        }
        return state
    }

    static func stop() {
        UserDefaults.standard.removeObject(forKey: buildKey)
        guard let service, service.status != .notRegistered else { return }
        Task { try? await service.unregister() }
    }

    /// After Kip was updated, macOS can still know the reader from before. Turning it off and on
    /// again has it start the new one. What you allowed it stays.
    static func refreshAfterUpdate() {
        guard let before = UserDefaults.standard.string(forKey: buildKey), before != build, let service else { return }
        Task {
            try? await service.unregister()
            try? await Task.sleep(for: .seconds(1))
            try? service.register()
            UserDefaults.standard.set(build, forKey: buildKey)
        }
    }

    static func openLoginItems() { SMAppService.openSystemSettingsLoginItems() }

    /// The reader's app, for the person to pick in System Settings.
    static var app: URL {
        Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/\(MessagesSetup.appName)", isDirectory: true)
    }

    /// Where Messages keeps its history, for the same.
    static var historyFolder: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Messages", isDirectory: true)
    }
}
#endif
