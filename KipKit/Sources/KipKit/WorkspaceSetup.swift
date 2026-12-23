import Foundation
#if os(macOS)
import Darwin
#endif

// MARK: - Which Macs can run Kip's agent

/// Kip's agent runs its workspace on Apple's container tool, which needs Apple silicon and
/// macOS 26. A Mac without them can still use Kip with another Mac that runs the agent.
public enum AgentMac {
    public static let minimumMacOS = 26

    public static func canRunAgent(appleSilicon: Bool, macOS: Int) -> Bool {
        appleSilicon && macOS >= minimumMacOS
    }

    #if os(macOS)
    /// Whether this Mac can run the agent.
    public static let thisMacCanRunAgent: Bool = {
        var arm64: Int32 = 0
        var size = MemoryLayout<Int32>.size
        // Says what the hardware is, even to an app running under Rosetta.
        let known = sysctlbyname("hw.optional.arm64", &arm64, &size, nil, 0) == 0
        return canRunAgent(
            appleSilicon: known && arm64 == 1,
            macOS: ProcessInfo.processInfo.operatingSystemVersion.majorVersion
        )
    }()
    #endif

    public static let cannotRunAgent = "This Mac can\u{2019}t run Kip\u{2019}s agent, which needs Apple silicon and macOS 26 or later. You can still use Kip here with a Mac that can: in Kip\u{2019}s Settings on that Mac, choose Pair iPhone or iPad and copy the link, then paste it in Settings here."
}

// MARK: - Setting up the workspace

/// The parts of setting up Kip's workspace that need you, in order. Kip does the rest.
public enum WorkspaceSetupStep: Int, CaseIterable, Identifiable, Sendable {
    /// Install Apple's container tool.
    case tool
    /// Start it, and turn on the workspace's protection, with the Mac's password.
    case protection
    /// Download what the workspace runs on.
    case workspace

    public var id: Int { rawValue }

    public var title: String {
        switch self {
        case .tool: return "Install Apple\u{2019}s container tool"
        case .protection: return "Protect your Mac"
        case .workspace: return "Download the workspace"
        }
    }

    public var explanation: String {
        switch self {
        case .tool:
            return "It\u{2019}s free and comes from Apple. Download the installer package, open it and follow its steps. Kip notices when it\u{2019}s done."
        case .protection:
            return "Kip adds a firewall rule that keeps its workspace from reaching your Mac and your network except through Kip. macOS asks for an administrator\u{2019}s password, once. Kip never sees it."
        case .workspace:
            return "What Kip runs code and browses with. It takes a few minutes and about 1 GB of space."
        }
    }

    /// The first step that isn't done, or nil when the workspace is set up, or when Kip can't
    /// tell (then the Doctor speaks for itself).
    public static func next(engine: DoctorInputs.Engine, image: DoctorInputs.WorkspaceImage, startedBefore: Bool) -> WorkspaceSetupStep? {
        switch engine {
        case .unknown, .unsupported: return nil
        case .notInstalled: return .tool
        // A tool that ran before is only stopped, and Kip starts it by itself.
        case .notRunning: return startedBefore ? nil : .protection
        case .unprotected: return .protection
        case .running:
            switch image {
            case .missing(canBuild: true), .building: return .workspace
            default: return nil
            }
        }
    }
}
