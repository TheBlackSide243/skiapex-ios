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

    /// The texts for the App Store say nothing of it: there Apple wants no call to pay outside
    /// the app (App Review guideline 3.1.1 a). The notes for who reviews the app do say what
    /// the page is.
    func testTheTextsForTheStoreDoNotNameIt() throws {
        let store = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("store", isDirectory: true)
        let files = (try? FileManager.default.contentsOfDirectory(at: store, includingPropertiesForKeys: nil)) ?? []
        let texts = files.filter { $0.pathExtension == "txt" && $0.lastPathComponent != "review-notes.txt" }
        // The tests run somewhere the texts are not: nothing to read.
        try XCTSkipIf(texts.isEmpty, "the texts for the store are not here to be read")
        XCTAssertGreaterThan(texts.count, 10, "Few texts found: are they read as they should be?")
        for file in texts {
            let text = try String(contentsOf: file, encoding: .utf8).lowercased()
            for word in ["ko-fi", "kofi", "paypal", "caffè", "caffe'", "coffee", "donazion", "donation"] {
                XCTAssertFalse(text.contains(word), "\(file.lastPathComponent) names \(word)")
            }
        }
        let notes = try String(contentsOf: store.appendingPathComponent("review-notes.txt"), encoding: .utf8)
        XCTAssertTrue(notes.contains("A coffee for Ski Apex"), "The notes for who reviews the app say what the page is")
    }
}
