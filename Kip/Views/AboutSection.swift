import KipKit
import SwiftUI

/// Which build of Kip this is, at the bottom of Settings on iPhone and iPad, like About in the
/// Settings app. The Mac shows the same in About Kip (`AboutPanel`).
struct AboutSection: View {
    private let info = BuildInfo.current

    var body: some View {
        Section {
            LabeledContent("Version", value: info.versionAndBuild)
            if let date = info.date {
                LabeledContent("Built", value: date.formatted(date: .abbreviated, time: .shortened))
            }
            if let commit = info.commit {
                LabeledContent("Commit", value: info.hasLocalChanges
                    ? String(localized: "\(commit) (modified)", comment: "A commit hash, built with changes that weren't committed")
                    : commit)
            }
        } header: {
            Text("About Kip")
        }
        .textSelection(.enabled)
    }
}
