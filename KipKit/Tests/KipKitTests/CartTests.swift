import XCTest
@testable import KipKit

final class CartTests: XCTestCase {
    private let event = #"{"type":"cart","conv":"conv_abcd","run":"run_1","tc":"tc_1","cart":"cart_01abcd","store":"shop.test","cart_url":"https://www.shop.test/cart","page_title":"Your cart","items":[{"name":"Blue Mug","options":"Large","quantity":2,"price":"$24.00"},{"name":"Spoon","quantity":1,"price":"$3.00"}],"total":"$27.00","total_label":"Subtotal","note":"Shipping is added at checkout","checkout_url":"https://shop.test/cart/1:2","can_open":true}"#

    func testACartEventBecomesACard() {
        guard case .cart(let conv, let cart)? = AgentEvent.decode(event) else { return XCTFail("not a cart") }
        XCTAssertEqual(conv, "conv_abcd")
        XCTAssertEqual(cart.id, "cart_01abcd")
        XCTAssertEqual(cart.run, "run_1")
        XCTAssertEqual(cart.store, "shop.test")
        XCTAssertEqual(cart.items.count, 2)
        XCTAssertEqual(cart.items[0].options, "Large")
        XCTAssertNil(cart.items[1].options)
        XCTAssertEqual(cart.count, 3)
        XCTAssertEqual(cart.total, "$27.00")
        XCTAssertEqual(cart.totalLabel, "Subtotal")
        XCTAssertEqual(cart.note, "Shipping is added at checkout")
        XCTAssertEqual(cart.checkoutURL?.absoluteString, "https://shop.test/cart/1:2")
        XCTAssertEqual(cart.cartURL?.absoluteString, "https://www.shop.test/cart")
        XCTAssertTrue(cart.canOpen)
    }

    func testLinksOffTheStoresSiteAreDropped() {
        for link in ["https://evil.test/pay", "http://shop.test/cart", "https://shop.test.evil.test/", "https://evilshop.test/", "javascript:alert(1)"] {
            let json = event.replacingOccurrences(of: "https://shop.test/cart/1:2", with: link)
            guard case .cart(_, let cart)? = AgentEvent.decode(json) else { return XCTFail("not a cart: \(link)") }
            XCTAssertNil(cart.checkoutURL, link)
        }
        let json = event.replacingOccurrences(of: "https://www.shop.test/cart", with: "https://evil.test/cart")
        guard case .cart(_, let cart)? = AgentEvent.decode(json) else { return XCTFail("not a cart") }
        XCTAssertNil(cart.cartURL)
    }

    func testAnEmptyOrStorelessCartIsSkippedNotFatal() {
        XCTAssertNil(AgentEvent.decode(#"{"type":"cart","conv":"c","cart":"cart_1","store":"shop.test","items":[],"total":"$0"}"#))
        XCTAssertNil(AgentEvent.decode(#"{"type":"cart","conv":"c","cart":"cart_1","items":[{"name":"Mug","quantity":1,"price":"$1"}],"total":"$1"}"#))
        XCTAssertNil(AgentEvent.decode(#"{"type":"cart","cart":"cart_1","store":"shop.test","items":[{"name":"Mug","quantity":1,"price":"$1"}],"total":"$1"}"#))
    }

    func testHistoryKeepsCarts() throws {
        let json = #"{"id":"conv_abcd","messages":[],"carts":[{"id":"cart_01abcd","run":"run_1","seq":4,"ts":"2026-12-22T18:00:00Z","store":"shop.test","items":[{"name":"Mug","quantity":1,"price":"$12.00"}],"total":"$12.00","can_open":true},{"id":"cart_bad"}]}"#
        let history = try JSONDecoder().decode(ConversationHistory.self, from: Data(json.utf8))
        XCTAssertEqual(history.carts.count, 1)
        XCTAssertEqual(history.carts[0].id, "cart_01abcd")
        XCTAssertNotNil(history.carts[0].date)
        let old = try JSONDecoder().decode(ConversationHistory.self, from: Data(#"{"id":"c","messages":[]}"#.utf8))
        XCTAssertTrue(old.carts.isEmpty)
    }

    func testTheHandoffGivesOnlyTheStoresCookies() throws {
        let json = #"{"url":"https://www.shop.test/cart","site":"shop.test","cookies":[{"name":"cart","value":"abc","domain":".shop.test","path":"/","expires":-1,"httpOnly":true,"secure":true},{"name":"sid","value":"1","domain":"checkout.shop.test"},{"name":"track","value":"2","domain":".adnet.test"},{"name":"evil","value":"3","domain":"evilshop.test"}]}"#
        let handoff = try JSONDecoder().decode(CartHandoff.self, from: Data(json.utf8))
        XCTAssertEqual(handoff.page?.absoluteString, "https://www.shop.test/cart")
        XCTAssertEqual(handoff.httpCookies.map(\.name).sorted(), ["cart", "sid"])
        let other = CartHandoff(url: URL(string: "https://evil.test/")!, site: "shop.test", cookies: [])
        XCTAssertNil(other.page)
    }
}
