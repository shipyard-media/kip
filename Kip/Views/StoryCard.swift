import KipKit
import SwiftUI
#if os(iOS)
import UIKit
#endif

/// A story in the conversation: its cover and Read (kip#164).
struct StoryCard: View {
    let story: Story
    var isWriting = false

    @State private var isOpen = false
    @Environment(\.dynamicTypeSize) private var typeSize

    /// Beside the cover; at the accessibility text sizes the title and Read go under it, where
    /// they have the card's whole width (kip#171).
    private var layout: AnyLayout {
        typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12))
            : AnyLayout(HStackLayout(alignment: .center, spacing: 16))
    }

    var body: some View {
        layout {
            Button { isOpen = true } label: {
                StoryCover(story: story)
                    .frame(width: 108, height: 144)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .shadow(color: .black.opacity(0.18), radius: 5, y: 3)
            }
            .buttonStyle(.plain)
            .disabled(isWriting)
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(story.title)
                    .font(.headline)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                if isWriting {
                    Text("Kip is writing it\u{2026}")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                } else {
                    Text(story.pages.count == 1 ? "1 page" : "\(story.pages.count) pages")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    Button("Read", systemImage: "book") { isOpen = true }
                        .buttonStyle(.borderedProminent)
                        .buttonBorderShape(.capsule)
                        .lineLimit(1)
                        .fixedSize()
                    #if os(iOS)
                    .controlSize(.regular)
                    #endif
                    .padding(.top, 8)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .frame(maxWidth: 560, alignment: .leading)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(.separator.opacity(0.6))
        }
        .contextMenu {
            Button("Copy Story", systemImage: "doc.on.doc") { Clipboard.copy(story.plainText) }
        }
        .accessibilityElement(children: .contain)
        #if os(iOS)
        .fullScreenCover(isPresented: $isOpen) {
            StoryBook(story: story)
        }
        #else
        .sheet(isPresented: $isOpen) {
            StoryBook(story: story)
                .frame(minWidth: 620, idealWidth: 760, minHeight: 520, idealHeight: 640)
        }
        #endif
    }
}

/// The cover, drawn from the title in one of a few sets of colors, with Kip's boat on it.
struct StoryCover: View {
    let story: Story

    private static let skies: [[Color]] = [
        [Color(red: 0.16, green: 0.22, blue: 0.42), Color(red: 0.36, green: 0.36, blue: 0.62)],
        [Color(red: 0.09, green: 0.35, blue: 0.42), Color(red: 0.27, green: 0.58, blue: 0.58)],
        [Color(red: 0.48, green: 0.20, blue: 0.34), Color(red: 0.80, green: 0.42, blue: 0.40)],
        [Color(red: 0.20, green: 0.34, blue: 0.24), Color(red: 0.42, green: 0.56, blue: 0.36)],
        [Color(red: 0.55, green: 0.33, blue: 0.14), Color(red: 0.84, green: 0.58, blue: 0.28)],
    ]

    var body: some View {
        GeometryReader { geometry in
            let size = geometry.size
            ZStack(alignment: .bottom) {
                LinearGradient(colors: Self.skies[story.cover(of: Self.skies.count)], startPoint: .top, endPoint: .bottom)
                Rectangle()
                    .fill(.white.opacity(0.18))
                    .frame(height: size.height * 0.16)
                KipMark(size: size.width * 0.52, showsTile: false)
                    .padding(.bottom, size.height * 0.07)
                Text(story.title)
                    .font(.system(size: size.width * 0.115, weight: .semibold, design: .serif))
                    .minimumScaleFactor(0.6)
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.white)
                    .lineLimit(4)
                    .padding(size.width * 0.09)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                // The fold of the spine.
                Rectangle()
                    .fill(.black.opacity(0.14))
                    .frame(width: max(2, size.width * 0.025))
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .accessibilityHidden(true)
    }
}

/// The story open as a book: a cover, then one page at a time in large type.
struct StoryBook: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    let story: Story

    /// 0 is the cover.
    @State private var page = 0
    @State private var goesForward = true
    @FocusState private var focused: Bool

    /// Dark in the evening too, for reading in bed.
    private var isNight: Bool {
        let hour = Calendar.current.component(.hour, from: Date())
        return colorScheme == .dark || hour >= 20 || hour < 6
    }

    private var paper: Color {
        isNight ? Color(red: 0.07, green: 0.07, blue: 0.08) : Color(red: 0.99, green: 0.97, blue: 0.93)
    }
    private var ink: Color {
        isNight ? Color(red: 0.84, green: 0.80, blue: 0.73) : Color(red: 0.17, green: 0.14, blue: 0.11)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Button("Done") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Spacer()
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)

            ZStack {
                if page == 0 { cover } else { words(on: page) }
            }
            .id(page)
            .transition(turning)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
            .simultaneousGesture(DragGesture(minimumDistance: 30).onEnded { drag in
                guard abs(drag.translation.width) > abs(drag.translation.height) * 1.5 else { return }
                turn(by: drag.translation.width < 0 ? 1 : -1)
            })
            .clipped()

            HStack {
                pageButton("Previous Page", symbol: "chevron.left", step: -1)
                Spacer()
                Text(page == 0 ? "" : "\(page) of \(story.pages.count)")
                    .font(.footnote)
                    .monospacedDigit()
                    .opacity(0.7)
                Spacer()
                pageButton("Next Page", symbol: "chevron.right", step: 1)
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 8)
        }
        .foregroundStyle(ink)
        .tint(ink)
        .buttonStyle(.borderless)
        .background(paper.ignoresSafeArea())
        .environment(\.colorScheme, isNight ? .dark : .light)
        .focusable()
        .focusEffectDisabled()
        .focused($focused)
        .onKeyPress(.rightArrow) { turn(by: 1); return .handled }
        .onKeyPress(.leftArrow) { turn(by: -1); return .handled }
        .onAppear {
            focused = true
            #if os(iOS)
            UIApplication.shared.isIdleTimerDisabled = true
            #endif
        }
        #if os(iOS)
        .onDisappear { UIApplication.shared.isIdleTimerDisabled = false }
        #endif
    }

    private var cover: some View {
        StoryCover(story: story)
            .aspectRatio(3 / 4, contentMode: .fit)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .shadow(color: .black.opacity(0.25), radius: 14, y: 8)
            .padding(32)
            .onTapGesture { turn(by: 1) }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(story.title))
            .accessibilityAddTraits(.isHeader)
    }

    private func words(on page: Int) -> some View {
        ScrollView {
            Text(MessageBubble.markdown(story.pages[page - 1]))
                .font(.system(.title, design: .serif))
                .lineSpacing(9)
                .frame(maxWidth: 620, alignment: .leading)
                .padding(.horizontal, 28)
                .padding(.vertical, 24)
                .frame(maxWidth: .infinity)
        }
        .scrollBounceBehavior(.basedOnSize)
        .defaultScrollAnchor(.top)
    }

    private var turning: AnyTransition {
        reduceMotion ? .opacity : .push(from: goesForward ? .trailing : .leading)
    }

    private func pageButton(_ name: LocalizedStringKey, symbol: String, step: Int) -> some View {
        Button { turn(by: step) } label: {
            Image(systemName: symbol)
                .font(.title3)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .disabled(!(0...story.pages.count).contains(page + step))
        .accessibilityLabel(Text(name))
    }

    private func turn(by step: Int) {
        let target = page + step
        guard (0...story.pages.count).contains(target) else { return }
        goesForward = target > page
        withAnimation(.easeInOut(duration: reduceMotion ? 0.2 : 0.35)) { page = target }
    }
}
