import Foundation

/// One live card for each page (kip#168). A change makes a new card under the new reply, and the
/// older one becomes a line that leads to it, because both would open the same file.
public enum PageCards {
    public struct Card: Hashable, Sendable {
        public var preview: AgentPreview
        /// The newest card of the same page, when this isn't it.
        public var newest: AgentPreview?
        /// There was a card of this page before.
        public var isUpdate: Bool

        public init(preview: AgentPreview, newest: AgentPreview? = nil, isUpdate: Bool = false) {
            self.preview = preview
            self.newest = newest
            self.isUpdate = isUpdate
        }
    }

    /// The cards to show for one request, out of everything shown in the conversation, oldest
    /// first. A page shown twice in one request is one card.
    public static func cards(for run: String?, in all: [AgentPreview]) -> [Card] {
        all.indices.filter { all[$0].run == run }.compactMap { i in
            let preview = all[i]
            let later = all[(i + 1)...].filter { isSamePage($0, preview) }
            if later.contains(where: { $0.run == run }) { return nil }
            let isUpdate = all[..<i].contains { isSamePage($0, preview) && $0.run != run }
            return Card(preview: preview, newest: later.last, isUpdate: isUpdate)
        }
    }

    /// Whether a reply may fold: it comes with a page, and nothing is wrong with the page.
    public static func foldsReply(_ cards: [Card]) -> Bool {
        let pages = cards.map(\.preview).filter { $0.kind == .page }
        return !pages.isEmpty && pages.allSatisfy { $0.checkSummary == nil }
    }

    /// The newest card of a page, out of everything shown in the conversation, oldest first.
    public static func newest(of page: AgentPreview, in all: [AgentPreview]) -> AgentPreview {
        all.last { isSamePage($0, page) } ?? page
    }

    public static func isSamePage(_ a: AgentPreview, _ b: AgentPreview) -> Bool {
        a.kind == .page && b.kind == .page && a.path == b.path && a.conv == b.conv && a.source == b.source
    }
}
