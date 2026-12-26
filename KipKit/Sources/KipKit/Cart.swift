import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// A cart Kip filled on a store's site in its own browser, ready for you to check out. Kip
/// never pays or places the order: you open the same cart and finish there.
///
/// The names, prices and total are what the agent copied off the store's cart page, so the card
/// shows them as the store's. The store and the cart's address come from Kip's browser itself.
public struct AgentCart: Identifiable, Hashable, Sendable, Decodable {
    public struct Item: Hashable, Sendable, Decodable {
        public var name: String
        public var options: String?
        public var quantity: Int
        public var price: String

        public init(name: String, options: String? = nil, quantity: Int = 1, price: String) {
            self.name = name
            self.options = options
            self.quantity = quantity
            self.price = price
        }

        enum CodingKeys: String, CodingKey { case name, options, quantity, price }

        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            name = try c.decode(String.self, forKey: .name)
            let options = try c.decodeIfPresent(String.self, forKey: .options)?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            self.options = options?.isEmpty == false ? options : nil
            quantity = max(1, (try? c.decodeIfPresent(Int.self, forKey: .quantity)) ?? 1)
            price = (try? c.decodeIfPresent(String.self, forKey: .price)) ?? ""
        }
    }

    public var id: String
    public var run: String?
    /// The store's site, like target.com.
    public var store: String
    /// The cart page in Kip's browser, on the store's site.
    public var cartURL: URL?
    public var items: [Item]
    public var total: String
    /// What the store calls the total: Total, Subtotal or Estimated total.
    public var totalLabel: String
    /// One line to know before checking out, like "Shipping is added at checkout".
    public var note: String?
    /// A link from the store that opens this same cart, on the store's own site.
    public var checkoutURL: URL?
    /// Whether your Mac kept the cart so Kip can open it for you.
    public var canOpen: Bool
    public var date: Date?

    public init(id: String, run: String? = nil, store: String, cartURL: URL? = nil, items: [Item], total: String,
                totalLabel: String = "Subtotal", note: String? = nil, checkoutURL: URL? = nil, canOpen: Bool = true,
                date: Date? = nil) {
        self.id = id
        self.run = run
        self.store = store
        self.cartURL = cartURL.flatMap { Self.onStore($0, store, httpsOnly: false) }
        self.items = items
        self.total = total
        self.totalLabel = totalLabel
        self.note = note
        self.checkoutURL = checkoutURL.flatMap { Self.onStore($0, store, httpsOnly: true) }
        self.canOpen = canOpen
        self.date = date
    }

    enum CodingKeys: String, CodingKey {
        // `cart` on a live event, `id` in a conversation's history.
        case id, cart, run, store, items, total, note, ts
        case cartURL = "cart_url"
        case totalLabel = "total_label"
        case checkoutURL = "checkout_url"
        case canOpen = "can_open"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        guard let id = (try? c.decodeIfPresent(String.self, forKey: .cart)) ?? (try? c.decodeIfPresent(String.self, forKey: .id)),
              !id.isEmpty else {
            throw DecodingError.dataCorruptedError(forKey: .id, in: c, debugDescription: "a cart needs an id")
        }
        let store = try c.decode(String.self, forKey: .store).lowercased()
        let items = (try? c.decodeIfPresent([Lenient<Item>].self, forKey: .items))?.compactMap(\.value) ?? []
        guard !store.isEmpty, !items.isEmpty else {
            throw DecodingError.dataCorruptedError(forKey: .items, in: c, debugDescription: "an empty cart")
        }
        let label = (try? c.decodeIfPresent(String.self, forKey: .totalLabel))?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let note = (try? c.decodeIfPresent(String.self, forKey: .note))?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        self.init(
            id: id,
            run: try? c.decodeIfPresent(String.self, forKey: .run),
            store: store,
            cartURL: (try? c.decodeIfPresent(String.self, forKey: .cartURL)).flatMap { URL(string: $0) },
            items: items,
            total: (try? c.decodeIfPresent(String.self, forKey: .total)) ?? "",
            totalLabel: label?.isEmpty == false ? label! : "Subtotal",
            note: note?.isEmpty == false ? note : nil,
            checkoutURL: (try? c.decodeIfPresent(String.self, forKey: .checkoutURL)).flatMap { URL(string: $0) },
            canOpen: (try? c.decodeIfPresent(Bool.self, forKey: .canOpen)) ?? false,
            date: Timestamp.date(try? c.decodeIfPresent(String.self, forKey: .ts))
        )
    }

    /// A live `cart` event: the cart's fields sit beside `type`, `conv` and `run`.
    static func event(_ json: String) -> (conv: String, cart: AgentCart)? {
        struct Envelope: Decodable { var conv: String? }
        let data = Data(json.utf8)
        guard let conv = (try? JSONDecoder().decode(Envelope.self, from: data))?.conv, !conv.isEmpty,
              let cart = try? JSONDecoder().decode(AgentCart.self, from: data) else { return nil }
        return (conv, cart)
    }

    /// How many things, counting quantities: "3 items".
    public var count: Int { items.reduce(0) { $0 + $1.quantity } }

    /// The address, when it is on the store's own site (and https, if asked).
    static func onStore(_ url: URL, _ store: String, httpsOnly: Bool) -> URL? {
        let scheme = url.scheme?.lowercased()
        guard scheme == "https" || (!httpsOnly && scheme == "http"),
              url.user == nil, url.password == nil,
              let host = url.host?.lowercased(), Self.host(host, isOn: store) else { return nil }
        return url
    }

    static func host(_ host: String, isOn site: String) -> Bool {
        let host = host.hasSuffix(".") ? String(host.dropLast()) : host
        let site = site.lowercased()
        return !site.isEmpty && (host == site || host.hasSuffix("." + site))
    }
}

/// What Kip needs to open a cart: its page and the store's cookies that hold it, from your Mac.
/// Kip puts the cookies into a private web view for this one visit, and keeps nothing after.
public struct CartHandoff: Decodable, Sendable {
    public struct Cookie: Decodable, Sendable, Hashable {
        public var name: String
        public var value: String
        public var domain: String
        public var path: String?
        public var expires: Double?
        public var httpOnly: Bool?
        public var secure: Bool?
        public var sameSite: String?
    }

    public var url: URL
    public var site: String
    public var cookies: [Cookie]

    enum CodingKeys: String, CodingKey { case url, site, cookies }

    public init(url: URL, site: String, cookies: [Cookie]) {
        self.url = url
        self.site = site.lowercased()
        self.cookies = cookies
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let raw = try c.decode(String.self, forKey: .url)
        guard let url = URL(string: raw) else {
            throw DecodingError.dataCorruptedError(forKey: .url, in: c, debugDescription: "not an address")
        }
        self.init(
            url: url,
            site: try c.decode(String.self, forKey: .site),
            cookies: (try? c.decodeIfPresent([Lenient<Cookie>].self, forKey: .cookies))?.compactMap(\.value) ?? []
        )
    }

    /// The page to open, only if it is on the store's site.
    public var page: URL? { AgentCart.onStore(url, site, httpsOnly: false) }

    /// The store's cookies as the web view takes them. Cookies for any other site are left out.
    public var httpCookies: [HTTPCookie] {
        cookies.compactMap { c in
            let domain = c.domain.hasPrefix(".") ? String(c.domain.dropFirst()) : c.domain
            guard AgentCart.host(domain.lowercased(), isOn: site), !c.name.isEmpty else { return nil }
            var props: [HTTPCookiePropertyKey: Any] = [
                .name: c.name,
                .value: c.value,
                .domain: c.domain,
                .path: c.path?.isEmpty == false ? c.path! : "/",
            ]
            if c.secure == true { props[.secure] = "TRUE" }
            if let expires = c.expires, expires > 0 {
                props[.expires] = Date(timeIntervalSince1970: expires)
            }
            if c.httpOnly == true { props[HTTPCookiePropertyKey("HttpOnly")] = "TRUE" }
            return HTTPCookie(properties: props)
        }
    }
}
