import KipKit
import SwiftUI

/// The one column a conversation reads in. On a wide window your messages, Kip's, the cards and
/// the message field all stay inside it, in the middle, instead of at the window's two edges.
/// On iPhone the screen is narrower than the column, so nothing changes there.
enum ChatColumn {
    static let width: CGFloat = 700
}

private struct ShortPaneKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    /// The conversation has little height: a small window, or the keyboard is up. A page's
    /// picture gets shorter then, so the page and the words above it both stay in view.
    var shortPane: Bool {
        get { self[ShortPaneKey.self] }
        set { self[ShortPaneKey.self] = newValue }
    }
}

extension View {
    /// Keeps this inside the conversation's column, in the middle. `margin` is the space the view
    /// already leaves on each side of itself.
    func chatColumn(margin: CGFloat = 12) -> some View {
        frame(maxWidth: ChatColumn.width + 2 * margin)
            .frame(maxWidth: .infinity)
    }
}

/// Something that may be long, as tall as it is up to a point and scrolling after that, so what's
/// under it (or the conversation above it) stays in view.
struct CappedScroll<Content: View>: View {
    let maxHeight: CGFloat
    @ViewBuilder var content: Content

    @State private var height: CGFloat = 0

    var body: some View {
        ScrollView {
            content
                .background {
                    GeometryReader { geometry in
                        Color.clear.preference(key: ContentHeight.self, value: geometry.size.height)
                    }
                }
        }
        .onPreferenceChange(ContentHeight.self) { height = $0 }
        .frame(height: min(max(height, 1), maxHeight))
        .scrollBounceBehavior(.basedOnSize)
    }
}

private struct ContentHeight: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}
