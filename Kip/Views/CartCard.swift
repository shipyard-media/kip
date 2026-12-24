import KipKit
import SwiftUI
import WebKit
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// A cart Kip filled for you, on its side of the conversation: the store, what's in it and the
/// total, as the store's cart page showed them. Kip never pays: Finish in Kip opens the same
/// cart, where you sign in to the store and check out yourself.
struct CartCard: View {
    @Environment(ChatStore.self) private var store
    @Environment(\.openURL) private var openURL
    let conv: String
    let cart: AgentCart

    @State private var checkingOut = false
    private static let shown = 6

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 0) {
                header
                Divider().padding(.leading, 12)
                lines
                Divider().padding(.leading, 12)
                totals
                actions
            }
            .frame(width: 300, alignment: .leading)
            // The same quiet card as a page Kip made.
            .background(.background.secondary)
            .background(.background)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay { RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(.separator) }
            .accessibilityElement(children: .contain)
            .accessibilityLabel(Text("Cart from \(cart.store)"))
            Spacer(minLength: 48)
        }
        .sheet(isPresented: $checkingOut) {
            CartCheckoutView(conv: conv, cart: cart)
        }
    }

    private var header: some View {
        HStack(spacing: 10) {
            Image(systemName: "cart.fill")
                .font(.system(size: 18))
                .foregroundStyle(Color.accentColor)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text("Your Cart")
                    .font(.subheadline.weight(.semibold))
                Text(cart.store)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Text(cart.count == 1 ? "1 item" : "\(cart.count) items")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
    }

    private var lines: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(cart.items.prefix(Self.shown).enumerated()), id: \.offset) { _, item in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(item.quantity > 1 ? "\(item.quantity) × \(item.name)" : item.name)
                            .font(.subheadline)
                            .lineLimit(2)
                        if let options = item.options {
                            Text(options)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                    Spacer(minLength: 8)
                    Text(item.price)
                        .font(.subheadline)
                        .monospacedDigit()
                }
                .accessibilityElement(children: .combine)
            }
            if cart.items.count > Self.shown {
                Text("and \(cart.items.count - Self.shown) more")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
    }

    private var totals: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(cart.totalLabel)
                    .font(.subheadline)
                Spacer()
                Text(cart.total)
                    .font(.subheadline.weight(.semibold))
                    .monospacedDigit()
            }
            .accessibilityElement(children: .combine)
            if let note = cart.note {
                Text(note)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text("From \(cart.store)'s cart page. You check out and pay yourself.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 12)
        .padding(.top, 10)
    }

    private var actions: some View {
        HStack(spacing: 8) {
            Button {
                checkingOut = true
            } label: {
                Text("Finish in Kip")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .disabled(!cart.canOpen || !store.isConnected)
            #if os(macOS)
            .help("Opens this cart so you can sign in to \(cart.store) and check out.")
            #endif
            if let checkout = cart.checkoutURL {
                Button {
                    openURL(checkout)
                } label: {
                    Text("Open Checkout")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                #if os(macOS)
                .help("Opens the store's checkout in your browser.")
                #endif
            }
        }
        .controlSize(.regular)
        .padding(12)
    }
}

/// The cart in a private web view of its own: the store's page with the cookies that hold the
/// cart, nothing kept after you close it. You sign in to the store and pay here yourself.
struct CartCheckoutView: View {
    @Environment(ChatStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let conv: String
    let cart: AgentCart

    private enum Phase {
        case loading
        case ready(CartHandoff, URL)
        case failed(String)
    }

    @State private var phase: Phase = .loading

    var body: some View {
        NavigationStack {
            content
                .navigationTitle(cart.store)
                #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
                #endif
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { dismiss() }
                    }
                }
        }
        #if os(macOS)
        .frame(minWidth: 900, idealWidth: 1100, minHeight: 640, idealHeight: 820)
        #endif
        .task { await load() }
    }

    @ViewBuilder
    private var content: some View {
        switch phase {
        case .loading:
            ProgressView("Opening your cart…")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .ready(let handoff, let page):
            CheckoutWebView(handoff: handoff, page: page)
                .ignoresSafeArea(edges: .bottom)
        case .failed(let why):
            ContentUnavailableView {
                Label("Couldn't Open the Cart", systemImage: "cart.badge.questionmark")
            } description: {
                Text(why)
            } actions: {
                Button("Try Again") {
                    phase = .loading
                    Task { await load() }
                }
            }
        }
    }

    private func load() async {
        do {
            let handoff = try await store.cartHandoff(for: cart, in: conv)
            guard let page = handoff.page, handoff.site == cart.store else {
                phase = .failed(String(localized: "This cart's page isn't on \(cart.store), so Kip didn't open it."))
                return
            }
            phase = .ready(handoff, page)
        } catch {
            phase = .failed((error as? LocalizedError)?.errorDescription ?? error.localizedDescription)
        }
    }
}

/// A plain web view for the store's own checkout. Links that open a new window, like a payment
/// sign-in, open here instead.
@MainActor
final class CheckoutWebCoordinator: NSObject, WKUIDelegate {
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if navigationAction.targetFrame == nil {
            webView.load(navigationAction.request)
        }
        return nil
    }
}

@MainActor
private func makeCheckoutWebView(handoff: CartHandoff, page: URL, coordinator: CheckoutWebCoordinator) -> WKWebView {
    let config = WKWebViewConfiguration()
    // Nothing from this visit is kept: the store's sign-in ends when the sheet closes.
    config.websiteDataStore = .nonPersistent()
    #if os(iOS)
    config.allowsInlineMediaPlayback = true
    #endif
    let web = WKWebView(frame: .zero, configuration: config)
    web.uiDelegate = coordinator
    web.allowsBackForwardNavigationGestures = true
    let cookies = handoff.httpCookies
    let jar = config.websiteDataStore.httpCookieStore
    Task { @MainActor in
        for cookie in cookies {
            await jar.setCookie(cookie)
        }
        web.load(URLRequest(url: page))
    }
    return web
}

#if os(macOS)
struct CheckoutWebView: NSViewRepresentable {
    let handoff: CartHandoff
    let page: URL

    func makeCoordinator() -> CheckoutWebCoordinator { CheckoutWebCoordinator() }

    func makeNSView(context: Context) -> WKWebView {
        makeCheckoutWebView(handoff: handoff, page: page, coordinator: context.coordinator)
    }

    func updateNSView(_ view: WKWebView, context: Context) {}
}
#else
struct CheckoutWebView: UIViewRepresentable {
    let handoff: CartHandoff
    let page: URL

    func makeCoordinator() -> CheckoutWebCoordinator { CheckoutWebCoordinator() }

    func makeUIView(context: Context) -> WKWebView {
        makeCheckoutWebView(handoff: handoff, page: page, coordinator: context.coordinator)
    }

    func updateUIView(_ view: WKWebView, context: Context) {}
}
#endif
