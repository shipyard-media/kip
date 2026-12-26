import XCTest
@testable import KipKit

/// The map under an address (kip#199): which addresses get one, and which pins are trusted.
final class AddressesTests: XCTestCase {
    private let ferry = StreetAddress(street: "1 Ferry Building", city: "San Francisco", state: "CA", zip: "94111")

    func testFindsAnAddressThroughItsMarkdown() {
        let replies = [
            "It's at 1600 Pennsylvania Avenue NW, Washington, DC 20500, near the park.",
            "**White House:** 1600 Pennsylvania Avenue NW, Washington, DC 20500",
            "1. Go in by the gate\n2. [1600 Pennsylvania Avenue NW, Washington, DC 20500](https://maps.apple.com)",
            "| Place | Address |\n| --- | --- |\n| White House | 1600 Pennsylvania Avenue NW, Washington, DC 20500 |",
        ]
        for reply in replies {
            let found = Addresses.find(in: reply)
            XCTAssertEqual(found.count, 1, reply)
            XCTAssertEqual(found.first?.zip, "20500", reply)
            XCTAssertEqual(found.first?.number, "1600", reply)
        }
    }

    func testTheSameAddressTwiceIsOnePin() {
        let address = "1600 Pennsylvania Avenue NW, Washington, DC 20500"
        XCTAssertEqual(Addresses.find(in: "\(address)\n\nAgain: \(address)").count, 1)
    }

    func testCodeAndOrdinaryNumbersGetNoMap() {
        XCTAssertEqual(Addresses.find(in: "```\n1600 Pennsylvania Avenue NW, Washington, DC 20500\n```"), [])
        XCTAssertEqual(Addresses.find(in: "Saturday looks dry: 64 degrees, with a 40% chance of showers on Sunday."), [])
        XCTAssertEqual(Addresses.find(in: "I'd start in San Francisco."), [])
    }

    func testAnAddressNeedsAHouseNumberAndAPlace() {
        XCTAssertNotNil(Addresses.whole([.street: "10 Main St", .city: "Springfield"]))
        XCTAssertNil(Addresses.whole([.street: "10 Main St"]))
        XCTAssertNil(Addresses.whole([.street: "Main St", .city: "Springfield", .zip: "62701"]))
        XCTAssertNil(Addresses.whole([.street: "5th Avenue", .city: "New York"]))
        XCTAssertNil(Addresses.whole([.city: "Springfield", .zip: "62701"]))
    }

    func testOnlyTheAddressIsAskedAbout() {
        let parts: [NSTextCheckingKey: String] = [.name: "Mom", .street: "10 Main St\nApt 4", .city: "Springfield", .state: "IL", .zip: "62701"]
        XCTAssertEqual(Addresses.whole(parts)?.line, "10 Main St Apt 4, Springfield, IL 62701")
    }

    func testTheSameHouseWrittenAnotherWayMatches() {
        XCTAssertTrue(FoundAddress(number: "1", street: "Ferry Building", city: "San Francisco", state: "CA", zip: "94111").matches(ferry))
        let fifth = StreetAddress(street: "350 5th Ave", city: "New York", state: "NY", zip: "10118-0110")
        XCTAssertTrue(FoundAddress(number: "350", street: "5th Avenue", city: "New York", state: "NY", zip: "10118").matches(fifth))
        let berlin = StreetAddress(street: "Friedrichstr. 43", city: "Berlin", zip: "10117")
        XCTAssertTrue(FoundAddress(number: "43", street: "Friedrichstra\u{00DF}e", city: "Berlin", zip: "10117").matches(berlin))
        let brooklyn = StreetAddress(street: "20 Jay Street", city: "Brooklyn", state: "NY")
        XCTAssertTrue(FoundAddress(number: "20", street: "Jay St", city: "New York", area: "Brooklyn", state: "NY").matches(brooklyn))
        let row = StreetAddress(street: "1604 Main St", city: "Springfield", state: "IL")
        XCTAssertFalse(FoundAddress(number: "1600\u{2013}1610", street: "Main St", city: "Springfield", state: "IL").matches(row))
        XCTAssertTrue(FoundAddress(number: "1600\u{2013}1604", street: "Main St", city: "Springfield", state: "IL").matches(row))
    }

    func testAnythingLessSureGetsNoPin() {
        // Only the city, which is what the service falls back to.
        XCTAssertFalse(FoundAddress(city: "San Francisco", state: "CA", zip: "94111").matches(ferry))
        XCTAssertFalse(FoundAddress(number: "2", street: "Ferry Building", city: "San Francisco", state: "CA", zip: "94111").matches(ferry))
        XCTAssertFalse(FoundAddress(number: "1", street: "Ferry Building", city: "Sausalito", state: "CA", zip: "94965").matches(ferry))
        // The same number on another street, sharing only the word "Street". Nor is a flat a house.
        let oak = StreetAddress(street: "10 Oak Street Apt 4", city: "Springfield", state: "IL")
        XCTAssertFalse(FoundAddress(number: "10", street: "Elm Street", city: "Springfield", state: "IL").matches(oak))
        XCTAssertFalse(FoundAddress(number: "4", street: "Oak Street", city: "Springfield", state: "IL").matches(oak))
        XCTAssertFalse(FoundAddress(number: "10", street: "Oak Street", city: "Springfield", state: "MA").matches(oak))
    }

    func testTwoPlacesItCouldBeGetNoPin() {
        let main = StreetAddress(street: "10 Main St", city: "Springfield")
        let illinois = FoundAddress(number: "10", street: "Main St", city: "Springfield", state: "IL")
        let ohio = FoundAddress(number: "10", street: "Main St", city: "Springfield", state: "OH")
        XCTAssertNil(FoundAddress.pick(for: main, from: [illinois, ohio]))
        XCTAssertNil(FoundAddress.pick(for: main, from: []))
        XCTAssertEqual(FoundAddress.pick(for: main, from: [FoundAddress(city: "Springfield"), ohio]), 1)
    }
}
