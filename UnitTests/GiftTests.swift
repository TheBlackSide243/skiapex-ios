import XCTest
@testable import SkiApex

/// A coffee for who makes Ski Apex: the links are plain addresses of pages of others, so that
/// nothing about who taps them leaves with the address.
final class GiftTests: XCTestCase {
    func testTheWaysArePlainLinksToThePagesOfOthers() {
        XCTAssertEqual(Gifts.ways.map(\.name), ["Ko-fi", "PayPal"])
        XCTAssertEqual(Gifts.ways.map { $0.url.host }, ["ko-fi.com", "paypal.me"])
        for way in Gifts.ways {
            XCTAssertEqual(way.url.scheme, "https", way.name)
            // Nothing is said with the address: no question after it, no piece after a #.
            XCTAssertNil(way.url.query, way.name)
            XCTAssertNil(way.url.fragment, way.name)
            // The page of who makes Ski Apex, and nothing under it.
            XCTAssertEqual(way.url.pathComponents.count, 2, way.name)
        }
        XCTAssertEqual(Set(Gifts.ways.map(\.id)).count, Gifts.ways.count)
    }
}
