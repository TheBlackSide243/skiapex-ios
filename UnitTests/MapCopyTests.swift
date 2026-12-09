import XCTest
@testable import SkiApex

/// The pistes asked to the server of Ski Apex first, which keeps a copy of what OpenStreetMap
/// says (0.13.1). A copy helps only when the same question comes again: so the questions are
/// about squares on a grid, not about the exact place or the exact track.
final class MapCopyTests: XCTestCase {
    private func point(_ lat: Double, _ lon: Double) -> TrackPoint {
        TrackPoint(t: Date(), lat: lat, lon: lon, alt: 2000, speed: 10, hAcc: 5, sAcc: 1)
    }

    /// The four numbers of the first box in a question.
    private func box(in query: String) throws -> [Double] {
        let start = try XCTUnwrap(query.range(of: "\"]("))
        let rest = query[start.upperBound...]
        let end = try XCTUnwrap(rest.firstIndex(of: ")"))
        return rest[..<end].split(separator: ",").compactMap { Double($0) }
    }

    func testTheServerOfSkiApexIsAskedFirstAndThePublicOnesAfter() {
        XCTAssertEqual(Pistes.servers.first, Pistes.own)
        XCTAssertEqual(Pistes.own.absoluteString, "https://skiapex.tbsgaming.win/osm/interpreter")
        XCTAssertEqual(Pistes.servers.count, 5)
        XCTAssertEqual(Pistes.servers[1].host, "overpass-api.de")
    }

    /// Word for word what the server lets through: the same text is in server/test/maps.test.mjs.
    func testTheMapOfAPlaceIsAskedLikeThis() {
        XCTAssertEqual(Terrain.query(lat: 46.538, lon: 10.135), """
        [out:json][timeout:40];
        (way["piste:type"="downhill"](46.48,10.05,46.60,10.23);way["aerialway"](46.48,10.05,46.60,10.23););
        out tags geom;
        (nwr["tourism"="alpine_hut"]["name"](46.48,10.05,46.60,10.23);nwr["amenity"~"^(restaurant|cafe|bar|pub|fast_food)$"]["name"](46.48,10.05,46.60,10.23););
        out tags center 600;
        """)
    }

    func testWhoIsNearbyAsksTheSameQuestion() {
        let here = Terrain.query(lat: 46.538, lon: 10.135)
        XCTAssertEqual(Terrain.query(lat: 46.5445, lon: 10.1475), here)
        XCTAssertEqual(Terrain.query(lat: 46.5312, lon: 10.1302), here)
        XCTAssertNotEqual(Terrain.query(lat: 46.60, lon: 10.135), here)
        XCTAssertNotEqual(Terrain.query(lat: 45.937, lon: 7.631), here)
    }

    /// The square asked for holds the square around the place itself, wherever that is.
    func testTheSquareAskedForHoldsTheOneAroundThePlace() throws {
        for (lat, lon) in [(46.538, 10.135), (45.937, 7.631), (39.19, -106.82), (-41.1, -71.4), (36.7, 137.83), (68.42, 27.41)] {
            let asked = try box(in: Terrain.query(lat: lat, lon: lon))
            XCTAssertEqual(asked.count, 4)
            let dLon = Terrain.reach / max(0.3, cos(lat * .pi / 180))
            XCTAssertLessThanOrEqual(asked[0], lat - Terrain.reach + 1e-9, "\(lat), \(lon)")
            XCTAssertGreaterThanOrEqual(asked[2], lat + Terrain.reach - 1e-9, "\(lat), \(lon)")
            XCTAssertLessThanOrEqual(asked[1], lon - dLon + 1e-4, "\(lat), \(lon)")
            XCTAssertGreaterThanOrEqual(asked[3], lon + dLon - 1e-4, "\(lat), \(lon)")
            // And not much more: what the server takes for one place.
            XCTAssertLessThan(asked[2] - asked[0], 0.13)
            XCTAssertLessThan(asked[3] - asked[1], 0.40)
        }
    }

    func testTwoDaysInTheSamePlaceAskTheSameQuestion() throws {
        let one = try XCTUnwrap(Pistes.query(for: [point(46.5012, 10.1105), point(46.5398, 10.1712)]))
        let other = try XCTUnwrap(Pistes.query(for: [point(46.4995, 10.1139), point(46.5371, 10.1690)]))
        XCTAssertEqual(one, other)
        XCTAssertEqual(one, """
        [out:json][timeout:30];
        (way["piste:type"="downhill"](46.48,10.10,46.56,10.18);way["aerialway"](46.48,10.10,46.56,10.18););
        out tags geom;
        (relation["site"="piste"](46.48,10.10,46.56,10.18);nwr["landuse"="winter_sports"](46.48,10.10,46.56,10.18););
        out tags center;
        """)
        // The box holds every point, with the 300 m to spare.
        let asked = try box(in: one)
        XCTAssertLessThanOrEqual(asked[0], 46.4995 - 0.003)
        XCTAssertLessThanOrEqual(asked[1], 10.1105 - 0.003 * 1.4)
        XCTAssertGreaterThanOrEqual(asked[2], 46.5398 + 0.003)
        XCTAssertGreaterThanOrEqual(asked[3], 10.1712 + 0.003 * 1.4)
        XCTAssertNil(Pistes.query(for: []))
    }

    func testABoxIsWidenedToTheGridAndNeverNarrowed() {
        XCTAssertEqual(Pistes.box(minLat: 46.501, minLon: 10.111, maxLat: 46.539, maxLon: 10.169), "46.50,10.10,46.54,10.18")
        // On the lines already: left where it is.
        XCTAssertEqual(Pistes.box(minLat: 46.50, minLon: 10.10, maxLat: 46.54, maxLon: 10.18), "46.50,10.10,46.54,10.18")
        XCTAssertEqual(Pistes.box(minLat: 46.501, minLon: 10.111, maxLat: 46.539, maxLon: 10.169, step: 0.01), "46.50,10.11,46.54,10.17")
        // West of Greenwich and south of the equator "wider" is still outwards.
        XCTAssertEqual(Pistes.box(minLat: -41.131, minLon: -71.449, maxLat: -41.069, maxLon: -71.351), "-41.14,-71.46,-41.06,-71.34")
        XCTAssertEqual(Pistes.box(minLat: -0.005, minLon: -0.005, maxLat: 0.005, maxLon: 0.005), "-0.02,-0.02,0.02,0.02")
    }

    func testTheSkiAreasAroundAreTheSameQuestionInTheSameValley() {
        let here = Resorts.query(lat: 46.538, lon: 10.135, radius: 100_000)
        XCTAssertEqual(here, """
        [out:json][timeout:30];
        (nwr["landuse"="winter_sports"]["name"](around:108000,46.5,10.1);relation["site"="piste"]["name"](around:108000,46.5,10.1););
        out tags center 120;
        """)
        XCTAssertEqual(Resorts.query(lat: 46.51, lon: 10.06, radius: 100_000), here)
        XCTAssertNotEqual(Resorts.query(lat: 45.937, lon: 7.631, radius: 100_000), here)
    }
}
