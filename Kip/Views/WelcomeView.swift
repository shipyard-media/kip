import KipKit
import SwiftUI

/// What you see before a conversation starts: Kip's boat, a greeting, and a few things to
/// ask, so the first screen says what Kip is for instead of showing an empty list.
/// Tapping a suggestion puts its words in the message field for you to finish or send.
struct WelcomeView: View {
    /// Called with the words of the suggestion you tapped.
    var onSuggestion: (String) -> Void

    @Environment(ChatStore.self) private var store
    @Environment(AwayWatch.self) private var watch
    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var sizeClass
    #endif
    @ScaledMetric(relativeTo: .largeTitle) private var markSize: CGFloat = 52

    var body: some View {
        if store.waitsForTheMacsOwner {
            HowShouldKipAnswerView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            welcome
        }
    }

    private var welcome: some View {
        ScrollView {
            VStack(spacing: 22) {
                if let name = store.helloName {
                    HelloView(name: name)
                } else {
                    KipMark(size: markSize)
                        .modifier(TurnsByHand(size: markSize))
                        .padding(.top, 8)
                        // It grows over what's around it while you hold it.
                        .zIndex(1)

                    VStack(spacing: 6) {
                        Text(Greeting.now)
                            .font(.title2.weight(.semibold))
                        Text("What should we work on?")
                            .font(.title3)
                            .foregroundStyle(.secondary)
                    }
                    .multilineTextAlignment(.center)
                }

                if store.needsSomethingToAnswer {
                    NeedsAModelCard()
                        .frame(maxWidth: 440)
                }

                if let away {
                    AwayCard(news: away, greets: false)
                        .frame(maxWidth: 440)
                }

                VStack(spacing: 8) {
                    ForEach(Suggestion.all) { suggestion in
                        Button {
                            onSuggestion(String(localized: suggestion.prompt))
                        } label: {
                            Label {
                                Text(suggestion.title)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            } icon: {
                                Image(systemName: suggestion.symbol)
                                    .foregroundStyle(.tint)
                                    .frame(width: 24)
                            }
                            .padding(.horizontal, 14)
                            .padding(.vertical, 11)
                            .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                        .buttonStyle(SuggestionButtonStyle())
                    }
                }
                .frame(maxWidth: 380)
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 32)
            .frame(maxWidth: .infinity)
        }
        .scrollBounceBehavior(.basedOnSize)
        .defaultScrollAnchor(.center)
        .background(alignment: .top) {
            // The icon's own sky, very faintly, behind the greeting.
            LinearGradient(colors: [Color.accentColor.opacity(0.10), Color("Sunset").opacity(0.06), .clear],
                           startPoint: .top, endPoint: .bottom)
                .frame(height: 420)
                .ignoresSafeArea()
                .allowsHitTesting(false)
        }
    }

    /// On iPhone the card is above the list instead.
    private var away: AwayNews? {
        #if os(iOS)
        if sizeClass == .compact { return nil }
        #endif
        return store.awayNews(watch)
    }
}

/// A thing to ask Kip, as the welcome screen offers it.
private struct Suggestion: Identifiable {
    let id: String
    let title: LocalizedStringKey
    let prompt: String.LocalizationValue
    let symbol: String

    static let all = [
        Suggestion(id: "look", title: "Look something up for me",
                   prompt: "Look up ", symbol: "magnifyingglass"),
        Suggestion(id: "build", title: "Build a small web page",
                   prompt: "Build a small web page that ", symbol: "hammer"),
        Suggestion(id: "explain", title: "Explain a project on my Mac",
                   prompt: "Explain the project in ", symbol: "folder"),
        Suggestion(id: "plan", title: "Help me plan something",
                   prompt: "Help me plan ", symbol: "checklist"),
    ]
}

/// A soft rounded button, like the suggestions in Spotlight and Siri.
private struct SuggestionButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.body)
            .foregroundStyle(.primary)
            .background(.fill.tertiary.opacity(configuration.isPressed ? 1.6 : 1),
                        in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
            .animation(.snappy(duration: 0.15), value: configuration.isPressed)
    }
}
