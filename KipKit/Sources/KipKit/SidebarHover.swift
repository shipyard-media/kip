import Foundation

/// The hover look of a conversation row in the Mac sidebar: a light fill under the pointer.
public enum SidebarHover {
    /// Whether a row draws the hover fill. The selected row keeps its selection look instead.
    public static func showsFill(hovered: Bool, selected: Bool) -> Bool {
        hovered && !selected
    }

    /// In demo mode (`KIP_DEMO=1`), `KIP_DEMO_HOVER_ROW` names a row (from 0, among the rows
    /// shown) drawn as if the pointer were over it, for screenshots taken without a mouse.
    public static func demoRow(environment: [String: String]) -> Int? {
        guard environment["KIP_DEMO"] == "1", let raw = environment["KIP_DEMO_HOVER_ROW"],
              let row = Int(raw.trimmingCharacters(in: .whitespaces)), row >= 0 else { return nil }
        return row
    }
}
