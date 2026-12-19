import Foundation

/// Which build of Kip this is: its version, build number, when it was built and the commit it
/// came from. `scripts/stamp-build-info.sh` writes these into the app's Info.plist on every
/// build, so two builds of the same code still tell apart by their date.
public struct BuildInfo: Equatable, Sendable {
    /// The Info.plist keys the build script writes, beside Apple's own.
    public enum Key {
        public static let date = "KipBuildDate"
        public static let commit = "KipCommit"
        public static let hasLocalChanges = "KipCommitHasLocalChanges"
    }

    /// "0.1.0" (CFBundleShortVersionString).
    public var version: String
    /// "142" (CFBundleVersion): how many commits the build had, so it goes up with each change.
    public var build: String
    /// When it was built.
    public var date: Date?
    /// The short commit hash it was built from, like "1a2b3c4".
    public var commit: String?
    /// Built with changes that weren't committed yet.
    public var hasLocalChanges: Bool

    public init(version: String, build: String, date: Date? = nil, commit: String? = nil, hasLocalChanges: Bool = false) {
        self.version = version
        self.build = build
        self.date = date
        self.commit = commit
        self.hasLocalChanges = hasLocalChanges
    }

    public init(infoDictionary info: [String: Any]) {
        func text(_ key: String) -> String? {
            guard let value = (info[key] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !value.isEmpty else { return nil }
            return value
        }
        version = text("CFBundleShortVersionString") ?? "0"
        build = text("CFBundleVersion") ?? "0"
        date = text(Key.date).flatMap { ISO8601DateFormatter().date(from: $0) }
        commit = text(Key.commit)
        switch info[Key.hasLocalChanges] {
        case let flag as Bool: hasLocalChanges = flag
        case let flag as String: hasLocalChanges = ["yes", "true", "1"].contains(flag.lowercased())
        default: hasLocalChanges = false
        }
    }

    /// This app's build.
    public static var current: BuildInfo {
        BuildInfo(infoDictionary: Bundle.main.infoDictionary ?? [:])
    }

    /// "0.1.0 (142)", the way the Mac's About window and the Settings app write a version.
    public var versionAndBuild: String {
        "\(version) (\(build))"
    }
}
