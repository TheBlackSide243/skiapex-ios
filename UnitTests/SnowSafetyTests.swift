import XCTest
@testable import SkiApex

/// The avalanche bulletin and the lifts open, as the server of Ski Apex gives them.
final class SnowSafetyTests: XCTestCase {
    private func band(_ json: String) -> AvalancheReport.Band? {
        try? JSONDecoder().decode(AvalancheReport.Band.self, from: Data(json.utf8))
    }

    func testABulletinIsRead() {
        let json = """
        {"region":{"id":"AT-07-14","name":"Zillertaler Alpen"},"max":3,"from":1766847600,"to":1766934000,"published":1766847000,
         "bands":[{"level":3,"lo":2000},{"level":2,"hi":2000,"when":"am"}],
         "problems":[{"type":"wind_slab","aspects":["N","NE"],"lo":2000,"size":2},{"type":"wet_snow","aspects":[],"hiTree":true,"when":"pm"}],
         "trend":"increasing","headline":"Fresh wind slabs","text":"Careful.","lang":"en",
         "source":{"name":"Avalanche Warning Service Tirol","url":"https://avalanche.report"},
         "also":[{"name":"Other","max":2,"region":"Somewhere"}]}
        """
        guard case .report(let report)? = SnowSafety.bulletin(from: Data(json.utf8)) else { return XCTFail("not read") }
        XCTAssertEqual(report.level, 3)
        XCTAssertEqual(report.region.name, "Zillertaler Alpen")
        XCTAssertEqual(report.bands.map(\.level), [3, 2])
        XCTAssertEqual(report.spread.count, 2)
        XCTAssertEqual(report.bands.last?.when, "am")
        XCTAssertEqual(report.problems.first?.aspects, ["N", "NE"])
        XCTAssertEqual(report.problems.first?.size, 2)
        XCTAssertEqual(report.problems.last?.hiTree, true)
        XCTAssertEqual(report.trend, "increasing")
        XCTAssertEqual(report.also?.first?.level, 2)
        XCTAssertEqual(report.source.link?.host, "avalanche.report")
        XCTAssertEqual(report.end.timeIntervalSince(report.start), 86_400)
    }

    func testTheLeastABulletinCanSay() {
        // No name, no words, no problems: still a bulletin.
        let bare = #"{"region":{"id":"IT-MeteoMont-1"},"max":0,"from":1,"to":2,"bands":[],"noSnow":true,"problems":[],"source":{"name":""}}"#
        guard case .report(let report)? = SnowSafety.bulletin(from: Data(bare.utf8)) else { return XCTFail("not read") }
        XCTAssertEqual(report.noSnow, true)
        XCTAssertEqual(report.level, 0)
        XCTAssertTrue(report.spread.isEmpty)
        XCTAssertNil(report.source.link)
        XCTAssertNil(report.also)

        // One danger for the whole mountain and the whole day is said once, at the top.
        let one = #"{"region":{"id":"CH-4113"},"max":2,"from":1,"to":2,"bands":[{"level":2}],"problems":[],"source":{"name":"SLF"}}"#
        guard case .report(let single)? = SnowSafety.bulletin(from: Data(one.utf8)) else { return XCTFail("not read") }
        XCTAssertTrue(single.spread.isEmpty)
    }

    func testNoBulletin() {
        XCTAssertEqual(SnowSafety.bulletin(from: Data(#"{"none":true}"#.utf8)), .nowhere)
        XCTAssertEqual(SnowSafety.bulletin(from: Data(#"{"none":true,"regions":["IT-MeteoMont-AP-01"]}"#.utf8)), .silent)
        XCTAssertNil(SnowSafety.bulletin(from: Data(#"{"error":"no answer"}"#.utf8)))
        XCTAssertNil(SnowSafety.bulletin(from: Data("<html>".utf8)))
    }

    func testWhereItHolds() {
        let meters: (Double) -> String = { "\(Int($0)) m" }
        XCTAssertNil(band(#"{"level":2}"#)?.words(height: meters))
        XCTAssertEqual(band(#"{"level":2}"#)?.bounded, false)
        XCTAssertEqual(band(#"{"level":3,"lo":2200}"#)?.words(height: meters)?.contains("2200 m"), true)
        let between = band(#"{"level":3,"lo":1800,"hi":2400}"#)?.words(height: meters) ?? ""
        XCTAssertTrue(between.contains("1800 m") && between.contains("2400 m"))
        XCTAssertNotNil(band(#"{"level":1,"hiTree":true}"#)?.words(height: meters))
        XCTAssertEqual(band(#"{"level":1,"hiTree":true}"#)?.bounded, true)
        // Above and below are not the same words.
        XCTAssertNotEqual(band(#"{"level":3,"lo":2200}"#)?.words(height: meters), band(#"{"level":3,"hi":2200}"#)?.words(height: meters))
        XCTAssertNotEqual(band(#"{"level":3,"loTree":true}"#)?.words(height: meters), band(#"{"level":3,"hiTree":true}"#)?.words(height: meters))
    }

    func testTheLiftsOpen() {
        let json = """
        {"lifts":{"open":3,"total":5,"closed":[{"name":"Col Alto","number":"7","kind":"chair"},{"name":"Baby","kind":"carpet"}],"more":2},
         "pistes":{"open":0,"total":0,"closed":[]},"updated":1766847600,"radius":8000,
         "source":{"name":"Dolomiti Superski · Open Data Hub","url":"https://opendatahub.com","licence":"CC0"}}
        """
        let report = SnowSafety.lifts(from: Data(json.utf8))
        XCTAssertEqual(report?.lifts.open, 3)
        XCTAssertEqual(report?.lifts.fraction ?? 0, 0.6, accuracy: 0.001)
        XCTAssertEqual(report?.lifts.closed.first?.number, "7")
        XCTAssertEqual(report?.lifts.closed.last?.kind, "carpet")
        XCTAssertEqual(report?.lifts.more, 2)
        XCTAssertEqual(report?.pistes.fraction, 0)
        XCTAssertEqual(report?.source.link?.host, "opendatahub.com")
        XCTAssertNil(SnowSafety.lifts(from: Data(#"{"none":true}"#.utf8)))
        // No lift counted is nothing to show.
        let empty = #"{"lifts":{"open":0,"total":0,"closed":[]},"pistes":{"open":0,"total":0,"closed":[]},"source":{"name":"x"}}"#
        XCTAssertNil(SnowSafety.lifts(from: Data(empty.utf8)))
    }

    func testTheMadeUpOnesAreRead() {
        XCTAssertEqual(AvalancheReport.demo?.level, 3)
        XCTAssertEqual(AvalancheReport.demo?.problems.count, 2)
        XCTAssertEqual(AvalancheReport.demo?.spread.count, 2)
        XCTAssertEqual(LiftsReport.demo?.lifts.total, 27)
        XCTAssertEqual(LiftsReport.demo?.pistes.closed.count, 5)
        // Each level of the scale has its own words.
        XCTAssertEqual(Set((0...5).map { AvalancheReport.word($0) }).count, 6)
    }

    func testTheLanguageAsked() {
        let code = SnowSafety.language
        XCTAssertEqual(code.count, 2)
        XCTAssertEqual(code, code.lowercased())
    }
}
