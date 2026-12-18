#if os(macOS)
import AppKit
import KipKit

/// The standard About Kip window, which shows the version and build number by itself, with when
/// this build was made and the commit it came from underneath.
enum AboutPanel {
    @MainActor
    static func show() {
        let info = BuildInfo.current
        var lines: [String] = []
        if let date = info.date {
            let when = date.formatted(date: .abbreviated, time: .shortened)
            lines.append(String(localized: "Built \(when)", comment: "About Kip: when this build was made"))
        }
        if let commit = info.commit {
            lines.append(info.hasLocalChanges
                ? String(localized: "Commit \(commit), with local changes", comment: "About Kip: built with changes that weren't committed")
                : String(localized: "Commit \(commit)", comment: "About Kip: the commit this build came from"))
        }

        var options: [NSApplication.AboutPanelOptionKey: Any] = [:]
        if !lines.isEmpty {
            let centered = NSMutableParagraphStyle()
            centered.alignment = .center
            options[.credits] = NSAttributedString(string: lines.joined(separator: "\n"), attributes: [
                .font: NSFont.systemFont(ofSize: NSFont.smallSystemFontSize),
                .foregroundColor: NSColor.secondaryLabelColor,
                .paragraphStyle: centered,
            ])
        }
        NSApplication.shared.activate()
        NSApplication.shared.orderFrontStandardAboutPanel(options: options)
    }
}
#endif
