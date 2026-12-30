import UIKit
import XCTest
@testable import SkiApex

/// What came with 0.2.0: names from OpenStreetMap, weather, GPX import, the speed along a run.
final class FeatureTests: XCTestCase {
    /// An answer of Overpass made of the day itself: its first run as a piste, the line of its
    /// first lift as a chairlift, a ski area around them.
    private func overpass(for day: SkiDay) throws -> Data {
        func geometry(_ segment: Segment, every step: Int) -> [[String: Double]] {
            stride(from: segment.start, through: segment.end, by: step).map { ["lat": day.points[$0].lat, "lon": day.points[$0].lon] }
        }
        let run = try XCTUnwrap(day.runs.first)
        let lift = try XCTUnwrap(day.segments.first { $0.kind == .lift })
        let top = try XCTUnwrap(day.points.max { $0.alt < $1.alt })
        let elements: [[String: Any]] = [
            ["type": "way", "id": 1, "tags": ["piste:type": "downhill", "name": "Pista Prova", "piste:difficulty": "intermediate"],
             "geometry": geometry(run, every: 10)],
            ["type": "way", "id": 2, "tags": ["aerialway": "chair_lift", "name": "Seggiovia Prova"],
             "geometry": geometry(lift, every: 30)],
            ["type": "way", "id": 3, "tags": ["aerialway": "station"], "geometry": geometry(lift, every: 30)],
            ["type": "relation", "id": 4, "tags": ["site": "piste", "name": "Comprensorio Prova"],
             "center": ["lat": top.lat, "lon": top.lon]],
            ["type": "relation", "id": 5, "tags": ["landuse": "winter_sports", "name": "Lontano"],
             "center": ["lat": top.lat + 1, "lon": top.lon]],
        ]
        return try JSONSerialization.data(withJSONObject: ["elements": elements])
    }

    func testRunsAndLiftsTakeTheirNames() throws {
        var day = SkiDay(points: SkiSim.day(laps: 4, seed: 21))
        let map = try Pistes.parse(overpass(for: day))
        XCTAssertEqual(map.ways.count, 2, "the station is not a lift")
        Pistes.apply(map, to: &day)
        XCTAssertEqual(day.runs.first?.name, "Pista Prova")
        XCTAssertEqual(day.runs.first?.difficulty, "intermediate")
        for lift in day.segments where lift.kind == .lift {
            XCTAssertEqual(lift.name, "Seggiovia Prova")
        }
        XCTAssertEqual(day.resort, "Comprensorio Prova")
        // Nothing nearby: no names, and the ones there are taken off.
        Pistes.apply(ResortMap(), to: &day)
        XCTAssertNil(day.runs.first?.name)
        XCTAssertNotNil(Pistes.query(for: day.points))
    }

    func testDistanceToALine() throws {
        // A line 1 km long going north.
        let way = try XCTUnwrap(OSMWay(kind: .piste, name: nil, ref: "12", difficulty: nil,
                                       lats: [46.0, 46.0 + 1000 / 111_320.0], lons: [7.0, 7.0]))
        let east = 100 / (111_320.0 * cos(46.0 * .pi / 180))
        XCTAssertEqual(way.distance(lat: 46.004, lon: 7.0 + east), 100, accuracy: 1)
        XCTAssertEqual(way.distance(lat: 46.0 - 50 / 111_320.0, lon: 7.0), 50, accuracy: 1)
        XCTAssertTrue(way.mayBeNear(lat: 46.004, lon: 7.0 + east, meters: 120))
        XCTAssertFalse(way.mayBeNear(lat: 46.004, lon: 7.0 + east * 3, meters: 120))
        XCTAssertNotNil(way.label)
    }

    func testGpxComesBackAsTheSameDay() {
        let day = SkiDay(points: SkiSim.day(laps: 3, seed: 14))
        let points = GPXImport.points(from: Data(GPX.document(day).utf8))
        XCTAssertEqual(points.count, day.points.count)
        let again = SkiDay(points: points)
        XCTAssertEqual(again.stats.runs, day.stats.runs)
        XCTAssertEqual(again.stats.lifts, day.stats.lifts)
        XCTAssertEqual(again.stats.vertical, day.stats.vertical, accuracy: day.stats.vertical * 0.05)
        XCTAssertEqual(again.stats.maxSpeed, day.stats.maxSpeed, accuracy: day.stats.maxSpeed * 0.3)
        XCTAssertTrue(GPXImport.points(from: Data("not a gpx".utf8)).isEmpty)
    }

    func testImportRefusesTheSameFileTwice() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let library = Library(directory: dir)
        let file = try GPX.file(SkiDay(points: SkiSim.day(laps: 2, seed: 15)))
        let id = try library.importGPX(file)
        XCTAssertEqual(library.day(id)?.stats.runs, 2)
        XCTAssertThrowsError(try library.importGPX(file))
        XCTAssertEqual(library.days.count, 1)
        library.setSport(id, to: .snowboard)
        XCTAssertEqual(Library(directory: dir).days.first?.sport, .snowboard)
    }

    func testWeatherOfTheHoursOnTheSnow() throws {
        let start = Date(timeIntervalSince1970: 1_800_000_000) // on the hour
        let end = start.addingTimeInterval(5 * 3600)
        // From 30 hours before the start to 3 after the end: colder at night, snow before dawn.
        var times: [Double] = [], temps: [Any] = [], snow: [Any] = [], wind: [Any] = [], codes: [Any] = []
        for h in -30...8 {
            times.append(start.timeIntervalSince1970 + Double(h) * 3600)
            temps.append(h >= 0 && h <= 5 ? -5.0 + Double(h) : -15.0)
            snow.append(h >= -6 && h < 0 ? 2.0 : 0.0)
            wind.append(h == 3 ? 40.0 : 10.0)
            if h == 6 { codes.append(NSNull()) } else { codes.append(h >= 0 && h <= 4 ? 71 : 0) }
        }
        let data = try JSONSerialization.data(withJSONObject: ["hourly": [
            "time": times, "temperature_2m": temps, "snowfall": snow, "wind_speed_10m": wind, "weather_code": codes]])
        let weather = try Weather.parse(data, start: start, end: end)
        XCTAssertEqual(weather.tempMin, -15, "the hour before the start counts")
        XCTAssertEqual(weather.tempMax, 0)
        XCTAssertEqual(weather.snowfall, 12, accuracy: 0.01)
        XCTAssertEqual(weather.windMax, 40)
        XCTAssertEqual(weather.code, 71)
        XCTAssertEqual(weather.symbol, "cloud.snow")
        XCTAssertThrowsError(try Weather.parse(Data("{}".utf8), start: start, end: end))
    }

    func testSpeedAlongARunHasNoHoles() throws {
        let day = SkiDay(points: SkiSim.day(laps: 1, seed: 16))
        let run = try XCTUnwrap(day.runs.first)
        let chunks = SpeedChunk.make(day.points[run.start...run.end], top: run.maxSpeed)
        XCTAssertGreaterThan(chunks.count, 1)
        XCTAssertTrue(chunks.allSatisfy { $0.coordinates.count > 1 && (0..<Theme.speedColors.count).contains($0.bucket) })
        // Each piece starts where the one before ends.
        for (a, b) in zip(chunks, chunks.dropFirst()) {
            XCTAssertEqual(a.coordinates.last?.latitude, b.coordinates.first?.latitude)
        }
    }

    func testBackupBringsTheDaysBack() throws {
        let here = Library(directory: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        let first = SkiDay(points: SkiSim.day(laps: 2, seed: 31), place: "Uno")
        let start = Date(timeIntervalSinceNow: -30 * 86_400)
        try here.save(first)
        try here.save(SkiDay(points: SkiSim.day(laps: 1, start: start, seed: 32), place: "Due"))
        let zip = try here.exportBackup()

        let there = Library(directory: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        XCTAssertEqual(try there.restore(from: zip), 2)
        XCTAssertEqual(try there.restore(from: zip), 0, "the days already there are left alone")
        XCTAssertEqual(there.days.count, 2)
        XCTAssertEqual(there.day(first.id)?.stats.runs, 2)
        XCTAssertEqual(there.day(first.id)?.points.count, first.points.count)
        XCTAssertThrowsError(try there.restore(from: GPX.file(first)), "a GPX is not a backup")
    }

    func testLiveActivityWordsFollowTheUnits() {
        var state = SkiActivityAttributes.ContentState(phase: "run", runs: 3, vertical: 1000, maxSpeed: 20, metric: true)
        XCTAssertEqual(state.verticalText, "1000 m")
        XCTAssertEqual(state.maxSpeedText, "72 km/h")
        XCTAssertEqual(state.symbol, "figure.skiing.downhill")
        state.metric = false
        XCTAssertEqual(state.verticalText, "3281 ft")
        XCTAssertEqual(state.maxSpeedText, "45 mph")
    }

    func testSkiAreasOutOfTheAnswers() throws {
        let features: [[String: Any]] = [
            ["properties": ["name": "Livigno", "state": "Lombardia", "country": "Italia", "osm_type": "W", "osm_id": 42] as [String: Any],
             "geometry": ["coordinates": [10.1357, 46.5386]]],
            ["properties": ["name": "Livigno", "osm_type": "W", "osm_id": 42] as [String: Any], "geometry": ["coordinates": [10.1357, 46.5386]]],
            ["properties": ["state": "Nowhere"], "geometry": ["coordinates": [1.0, 2.0]]],
        ]
        let found = try Resorts.parsePhoton(JSONSerialization.data(withJSONObject: ["features": features]))
        XCTAssertEqual(found.count, 1, "the same place once, and nothing without a name")
        XCTAssertEqual(found.first?.region, "Lombardia, Italia")
        XCTAssertEqual(found.first?.lat ?? 0, 46.5386, accuracy: 0.0001)

        let elements: [[String: Any]] = [
            ["type": "relation", "id": 7, "tags": ["site": "piste", "name": "Lontana"], "center": ["lat": 46.9, "lon": 7.6]],
            ["type": "way", "id": 8, "tags": ["landuse": "winter_sports", "name": "Vicina"], "center": ["lat": 45.94, "lon": 7.63]],
            ["type": "way", "id": 9, "tags": ["landuse": "winter_sports", "name": "Vicina"], "center": ["lat": 45.95, "lon": 7.64]],
            ["type": "node", "id": 10, "tags": ["landuse": "winter_sports"], "lat": 45.9, "lon": 7.6],
        ]
        let near = try Resorts.parseOverpass(JSONSerialization.data(withJSONObject: ["elements": elements]), lat: 45.93, lon: 7.63)
        XCTAssertEqual(near.map(\.name), ["Vicina", "Lontana"])
        XCTAssertEqual(near.first?.id, "W8")
    }

    func testForecastDayByDay() throws {
        // Two days at a resort one hour ahead of GMT.
        let midnight = 1_800_000_000.0 - 3600
        let daily: [String: Any] = [
            "time": [midnight, midnight + 86_400], "snowfall_sum": [12.5, NSNull()] as [Any], "temperature_2m_min": [-8.0, -3.0],
            "temperature_2m_max": [-1.0, 2.0], "wind_speed_10m_max": [20.0, 55.0], "weather_code": [73, 3]]
        let answer: [String: Any] = ["utc_offset_seconds": 3600, "daily": daily]
        let data = try JSONSerialization.data(withJSONObject: answer)
        let days = try Resorts.parseForecast(data)
        XCTAssertEqual(days.count, 2)
        XCTAssertEqual(days[0].date.timeIntervalSince1970, 1_800_000_000, "read in GMT, it is the date at the resort")
        XCTAssertEqual(days[0].snow, 12.5)
        XCTAssertEqual(days[0].symbol, "cloud.snow")
        XCTAssertFalse(days[0].windy)
        XCTAssertEqual(days[1].snow, 0, "no number is no snow")
        XCTAssertTrue(days[1].windy)
    }

    func testManualDaysTripsAndFavoritesAreKept() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let library = Library(directory: dir)
        let manual = SkiDay(manual: Date(timeIntervalSinceNow: -86_400), duration: 4 * 3600, place: "A mano", sport: .snowboard,
                            runs: 9, vertical: 3000, distance: 15_000, maxSpeed: 0)
        try library.save(manual)
        try library.save(SkiDay(points: SkiSim.day(laps: 1, seed: 41), place: "Con traccia"))
        let resort = Resort(id: "W1", name: "Prova", region: nil, lat: 45.9336, lon: 7.6295)
        library.toggleFavorite(resort)
        library.saveTrip(Trip(name: "Passato", start: Date(timeIntervalSinceNow: -10 * 86_400), end: Date(timeIntervalSinceNow: -8 * 86_400)))
        library.saveTrip(Trip(name: "Futuro", start: Date(timeIntervalSinceNow: 5 * 86_400), end: Date(timeIntervalSinceNow: 7 * 86_400), resort: resort))

        let again = Library(directory: dir)
        XCTAssertEqual(again.days.count, 2)
        let written = try XCTUnwrap(again.days.first { $0.manual == true })
        XCTAssertEqual(written.stats.runs, 9)
        XCTAssertNil(written.coordinate, "no track, no pin")
        XCTAssertNotNil(again.days.first { $0.manual != true }?.coordinate)
        XCTAssertEqual(again.day(manual.id)?.sport, .snowboard)
        XCTAssertTrue(again.isFavorite(resort))
        XCTAssertEqual(again.upcomingTrips.map(\.name), ["Futuro"])
        XCTAssertEqual(again.trips.count, 2)
        XCTAssertEqual(again.days(near: resort).count, 1, "the made-up day is at this very place")
        again.toggleFavorite(resort)
        again.deleteTrip(again.trips[0].id)
        XCTAssertFalse(Library(directory: dir).isFavorite(resort))
        XCTAssertEqual(Library(directory: dir).trips.count, 1)
        XCTAssertEqual(ManualDayView.number("12,5"), 12.5)
        XCTAssertEqual(ManualDayView.number(""), 0)
        XCTAssertNil(ManualDayView.number("tanti"))
    }

    func testLeaderboardPlacesAndWhatIsShared() throws {
        func row(_ name: String, days: Int, vertical: Double, me: Bool = false) -> BoardRow {
            BoardRow(id: name, name: name, me: me, days: days, vertical: vertical, runs: days * 10, distance: vertical * 4, time: 0, maxSpeed: 15)
        }
        let rows = [row("Luca", days: 6, vertical: 9000), row("Marco", days: 9, vertical: 5000, me: true), row("Anna", days: 6, vertical: 12_000)]
        XCTAssertEqual(BoardMetric.days.ranked(rows).map(\.row.name), ["Marco", "Anna", "Luca"])
        XCTAssertEqual(BoardMetric.days.ranked(rows).map(\.place), [1, 2, 2], "the same number, the same place")
        XCTAssertEqual(BoardMetric.vertical.ranked(rows).map(\.row.name), ["Anna", "Luca", "Marco"])
        XCTAssertEqual(BoardMetric.maxSpeed.ranked(rows).map(\.place), [1, 1, 1])

        // Of a day only when and its numbers are sent: not where.
        let day = SkiDay(points: SkiSim.day(laps: 2, seed: 51), place: "Posto segreto")
        let sent = Social.shared(day.summary)
        XCTAssertEqual(Set(sent.keys), ["date", "vertical", "runs", "distance", "time", "maxSpeed"])
        XCTAssertEqual(sent["runs"] as? Int, 2)
        XCTAssertEqual((sent["date"] as? String)?.count, 10)
        XCTAssertFalse(String(data: try JSONSerialization.data(withJSONObject: sent), encoding: .utf8)?.contains("segreto") ?? true)
    }

    func testFriendsLiveAsTheServerSendsThem() throws {
        struct Answer: Decodable { let friends: [LiveFriend] }
        let json = """
        {"friends":[{"id":"a","name":"Anna Rossi","lat":45.9336,"lon":7.6295,"alt":2500,"speed":12.5,"phase":"run","at":1800000000000},
                    {"id":"b","name":"luca","lat":45.94,"lon":7.63,"alt":2100,"speed":0,"phase":"altro","at":1800000030000}]}
        """
        let friends = try JSONDecoder().decode(Answer.self, from: Data(json.utf8)).friends
        XCTAssertEqual(friends.count, 2)
        XCTAssertEqual(friends[0].initials, "AR")
        XCTAssertEqual(friends[1].initials, "LU")
        XCTAssertEqual(friends[0].phaseLabel, "In pista")
        XCTAssertEqual(friends[1].phaseLabel, "Fermo", "anything unknown is standing")
        XCTAssertEqual(friends[0].date.timeIntervalSince1970, 1_800_000_000)
        XCTAssertEqual(friends[0].coordinate.latitude, 45.9336, accuracy: 0.00001)
    }

    func testAFriendCloseIsAnnouncedOnce() {
        let now = Date()
        func friend(_ id: String, metersNorth: Double, secondsAgo: Double = 10) -> LiveFriend {
            LiveFriend(id: id, name: id, lat: 46.0 + metersNorth / 111_320, lon: 7.0, alt: 2000, speed: 5, phase: "run",
                       at: (now.timeIntervalSince1970 - secondsAgo) * 1000)
        }
        XCTAssertEqual(Nearby.range(120), .close)
        XCTAssertEqual(Nearby.range(2500), .area)
        XCTAssertEqual(Nearby.range(40_000), .far)
        let friends = [friend("vicino", metersNorth: 150), friend("zona", metersNorth: 3000), friend("lontano", metersNorth: 50_000),
                       friend("vecchio", metersNorth: 100, secondsAgo: 600)]
        let first = Nearby.notices(lat: 46.0, lon: 7.0, friends: friends, now: now, told: [:])
        XCTAssertEqual(first.map(\.key), ["vicino:close", "zona:area"], "the far one and the stale one say nothing")
        XCTAssertEqual(first[0].meters, 150, accuracy: 2)
        // Told a moment ago: quiet. Twenty minutes later the close one is said again, the area one not yet.
        var told: [String: Date] = [:]
        for notice in first { told[notice.key] = now }
        XCTAssertTrue(Nearby.notices(lat: 46.0, lon: 7.0, friends: friends, now: now.addingTimeInterval(60), told: told).isEmpty)
        let later = now.addingTimeInterval(21 * 60)
        let again = friends.filter { $0.id != "vecchio" }.map { friend($0.id, metersNorth: ($0.lat - 46.0) * 111_320, secondsAgo: -21 * 60 + 10) }
        XCTAssertEqual(Nearby.notices(lat: 46.0, lon: 7.0, friends: again, now: later, told: told).map(\.key), ["vicino:close"])
        // A friend announced as close who moves away is not announced as "in the area" right after.
        let away = [friend("vicino", metersNorth: 2000)]
        XCTAssertTrue(Nearby.notices(lat: 46.0, lon: 7.0, friends: away, now: now.addingTimeInterval(60), told: told).isEmpty)
    }

    func testTheWayGoesDownThePistesAndUpTheLifts() throws {
        let terrain = Terrain.demo(lat: 45.93, lon: 7.63)
        let graph = RouteGraph(ways: terrain.ways)
        func way(_ name: String) throws -> OSMWay { try XCTUnwrap(terrain.ways.first { $0.name == name }) }
        let gondola = try way("Cabinovia Cima Bianca")
        // A lift starts at its bottom, a piste at its top.
        let village = (gondola.lats[0], gondola.lons[0])
        let top = (try way("Canalone").lats[0], try way("Canalone").lons[0])
        let west = (try way("Gran Bosco").lats[0], try way("Gran Bosco").lons[0])

        let up = try XCTUnwrap(graph.route(fromLat: village.0, fromLon: village.1, toLat: top.0, toLon: top.1))
        XCTAssertEqual(up.steps.map(\.label), ["Cabinovia Cima Bianca"])
        XCTAssertEqual(up.seconds, gondola.meters / RouteGraph.liftSpeed("gondola") + RouteGraph.boarding, accuracy: 8)
        XCTAssertEqual(up.meters, gondola.meters, accuracy: 5)
        XCTAssertGreaterThan(up.lats.count, 10, "the line of the lift is all there to draw")

        // From the top only red and black pistes leave: who wants the blue ones rides the gondola down.
        let easy = try XCTUnwrap(graph.route(fromLat: top.0, fromLon: top.1, toLat: village.0, toLon: village.1, level: .easy))
        XCTAssertEqual(easy.steps.map(\.label), ["Cabinovia Cima Bianca"])
        let medium = try XCTUnwrap(graph.route(fromLat: top.0, fromLon: top.1, toLat: village.0, toLon: village.1, level: .medium))
        XCTAssertFalse(medium.steps.contains { $0.difficulty == "advanced" })
        XCTAssertLessThanOrEqual(medium.seconds, easy.seconds + 0.5)
        let all = try XCTUnwrap(graph.route(fromLat: top.0, fromLon: top.1, toLat: village.0, toLon: village.1, level: .all))
        XCTAssertLessThanOrEqual(all.seconds, medium.seconds + 0.5)
        XCTAssertFalse(all.steps.isEmpty)

        // A chairlift does not carry down: from its top the way is the red piste, or none.
        let red = try XCTUnwrap(graph.route(fromLat: west.0, fromLon: west.1, toLat: village.0, toLon: village.1, level: .medium))
        XCTAssertEqual(red.steps.map(\.label), ["Gran Bosco"])
        XCTAssertEqual(red.steps.first?.difficulty, "intermediate")
        XCTAssertNil(graph.route(fromLat: west.0, fromLon: west.1, toLat: village.0, toLon: village.1, level: .easy))
        // And there is no skiing up a piste.
        let back = try XCTUnwrap(graph.route(fromLat: village.0, fromLon: village.1, toLat: west.0, toLon: west.1))
        XCTAssertEqual(back.steps.map(\.kind), [.lift])
        // Far from every line: nothing.
        XCTAssertNil(graph.route(fromLat: 44.0, fromLon: 7.63, toLat: village.0, toLon: village.1))

        XCTAssertTrue(RouteLevel.easy.allows("easy"))
        XCTAssertTrue(RouteLevel.easy.allows(nil))
        XCTAssertFalse(RouteLevel.easy.allows("intermediate"))
        XCTAssertFalse(RouteLevel.medium.allows("expert"))
        XCTAssertTrue(RouteLevel.all.allows("freeride"))
    }

    func testALineDrawnAgainstItsWayIsTurnedAround() throws {
        var ways = [
            try XCTUnwrap(OSMWay(kind: .piste, name: "Pista", ref: nil, difficulty: "easy", lats: [46.0, 46.01], lons: [7.0, 7.0])),
            try XCTUnwrap(OSMWay(kind: .lift, name: "Seggiovia", ref: nil, difficulty: nil, lats: [46.0, 46.01], lons: [7.1, 7.1], lift: "chair_lift")),
            try XCTUnwrap(OSMWay(kind: .lift, name: "Cabinovia", ref: nil, difficulty: nil, lats: [46.0, 46.01], lons: [7.2, 7.2], lift: "gondola")),
            try XCTUnwrap(OSMWay(kind: .piste, name: "Giusta", ref: nil, difficulty: "easy", lats: [46.0, 46.01], lons: [7.3, 7.3])),
        ]
        XCTAssertEqual(ways[0].meters, 1113, accuracy: 3)
        let altitudes = try Terrain.parseAltitudes(Data(#"{"elevation":[1500.0,2000,2000.0,1500,2000,1500,2100,1700]}"#.utf8))
        Terrain.apply(altitudes, to: &ways)
        XCTAssertEqual(ways[0].lats, [46.01, 46.0], "a piste starts at its top")
        XCTAssertEqual(ways[0].startAlt, 2000)
        XCTAssertEqual(ways[0].drop, 500)
        XCTAssertEqual(ways[1].lats, [46.01, 46.0], "a chairlift starts at its bottom")
        XCTAssertEqual(ways[1].endAlt, 2000)
        XCTAssertEqual(ways[2].lats, [46.0, 46.01], "a gondola goes both ways: left as drawn")
        XCTAssertEqual(ways[3].lats, [46.0, 46.01])
        // Fewer altitudes than ends: nothing is touched.
        var same = ways
        Terrain.apply([1, 2], to: &same)
        XCTAssertEqual(same[0].lats, ways[0].lats)
    }

    func testTheHutsByThePistes() throws {
        let piste = try XCTUnwrap(OSMWay(kind: .piste, name: "Pista", ref: nil, difficulty: "easy", lats: [46.0, 46.01], lons: [7.0, 7.0]))
        let json = """
        {"elements":[
          {"type":"way","id":1,"tags":{"piste:type":"downhill"},"geometry":[{"lat":46.0,"lon":7.0},{"lat":46.01,"lon":7.0}]},
          {"type":"node","id":2,"lat":46.005,"lon":7.0005,"tags":{"tourism":"alpine_hut","name":"Rifugio Alto"}},
          {"type":"way","id":3,"center":{"lat":46.002,"lon":7.0003},"tags":{"amenity":"restaurant","name":"Baita"}},
          {"type":"node","id":4,"lat":46.005,"lon":7.05,"tags":{"amenity":"bar","name":"Bar in paese"}},
          {"type":"node","id":5,"lat":46.006,"lon":7.0002,"tags":{"amenity":"cafe"}}
        ]}
        """
        let huts = Terrain.parseHuts(Data(json.utf8), near: [piste])
        XCTAssertEqual(huts.map(\.name), ["Rifugio Alto", "Baita"], "the one in the village and the one with no name are left out")
        XCTAssertEqual(huts[1].id, "way3")
        let map = try Pistes.parse(Data(json.utf8))
        XCTAssertEqual(map.ways.count, 1)
        XCTAssertEqual(map.ways[0].id, 1)
        let terrain = Terrain(ways: map.ways, huts: huts)
        XCTAssertEqual(terrain.nearest(lat: 46.005, lon: 7.0004, within: 90), 0)
        XCTAssertNil(terrain.nearest(lat: 46.005, lon: 7.01, within: 90))
        XCTAssertTrue(Terrain.query(lat: 46, lon: 7).contains("alpine_hut"))
    }

    func testTheBluetoothCodeTellsFriendsOnly() {
        let day = Date(timeIntervalSince1970: 1_800_000_000)
        let friends = [Friend(id: "a1", name: "Giulia"), Friend(id: "b2", name: "Luca")]
        let code = Proximity.code(id: "b2", day: day)
        XCTAssertEqual(code.count, 8)
        XCTAssertEqual(code, Proximity.code(id: "b2", day: day), "the same all day")
        XCTAssertNotEqual(code, Proximity.code(id: "b2", day: day.addingTimeInterval(3 * 86_400)), "another one each day")
        XCTAssertNotEqual(code, Proximity.code(id: "a1", day: day))
        XCTAssertEqual(Proximity.friend(for: code, among: friends, day: day)?.name, "Luca")
        // A phone whose clock is already in tomorrow is still recognized; a stranger is not.
        XCTAssertEqual(Proximity.friend(for: Proximity.code(id: "a1", day: day.addingTimeInterval(86_400)), among: friends, day: day)?.name, "Giulia")
        XCTAssertNil(Proximity.friend(for: Proximity.code(id: "zz", day: day), among: friends, day: day))
        XCTAssertNil(Proximity.friend(for: code, among: friends, day: day.addingTimeInterval(5 * 86_400)))
    }

    func testTheDayAsTheWatchHearsIt() throws {
        var idle = WatchBridge.state(of: Recorder(journal: nil))
        // Before a day too, the watch hears how often the GPS gives a point.
        XCTAssertEqual(idle.every, GPSRate.current.every)
        idle.every = nil
        XCTAssertEqual(idle, WatchState.idle)
        let points = Segmenter.clean(SkiSim.day(laps: 3, start: Date(timeIntervalSinceNow: -7200), seed: 9))
        let recorder = Recorder.preview(points)
        let state = WatchBridge.state(of: recorder)
        XCTAssertEqual(state.state, "recording")
        XCTAssertEqual(state.runs, recorder.analysis.stats.runs)
        XCTAssertGreaterThan(state.runs, 0)
        XCTAssertEqual(state.vertical, Fmt.height(recorder.analysis.stats.vertical))
        XCTAssertEqual(state.start, points.first?.t)
        XCTAssertEqual(state.speed, "0", "the last point is old: no speed to show")
        // There and back, as it travels to the watch.
        let back = try XCTUnwrap(WatchState(packed: state.packed))
        XCTAssertEqual(back, state)
        XCTAssertNil(WatchState(packed: [:]))
        XCTAssertEqual(WatchCommand(rawValue: "finish"), .finish)
    }

    func testAProfilePictureIsMadeSmall() throws {
        let big = UIGraphicsImageRenderer(size: CGSize(width: 900, height: 500)).image { context in
            UIColor.systemTeal.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 900, height: 500))
        }
        let data = try XCTUnwrap(Avatars.prepare(big))
        XCTAssertLessThanOrEqual(data.count, Avatars.maxBytes)
        XCTAssertEqual(Array(data.prefix(3)), [0xFF, 0xD8, 0xFF], "a JPEG, as the server wants")
        let small = try XCTUnwrap(UIImage(data: data))
        XCTAssertEqual(small.size.width * small.scale, 320)
        XCTAssertEqual(small.size.height * small.scale, 320, "the square in the middle")
        XCTAssertEqual(Avatars.initials(of: "Anna Rossi"), "AR")
        XCTAssertEqual(Avatars.initials(of: "alessio.vitali"), "AV")
        XCTAssertEqual(Avatars.initials(of: "luca"), "LU")
        // Kept on the iPhone once seen, each picture by its version.
        let id = "test-\(UUID().uuidString)"
        XCTAssertNotNil(Avatars.keep(data, id: id, version: 1234))
        XCTAssertNotNil(Avatars.image(id: id, version: 1234))
        XCTAssertNil(Avatars.image(id: id, version: 99))
        XCTAssertNil(Avatars.keep(data, id: id, version: 0), "no version, no picture")
    }

    func testSigningInWithGoogleAsksForTheNameOnly() throws {
        // The example of RFC 7636.
        XCTAssertEqual(GoogleSignIn.challenge(for: "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk"), "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM")
        let client = "123-abc.apps.googleusercontent.com"
        XCTAssertEqual(GoogleSignIn.scheme(for: client), "com.googleusercontent.apps.123-abc")
        let page = try XCTUnwrap(GoogleSignIn.page(clientID: client, verifier: "secret", state: "word"))
        let items = URLComponents(url: page, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func value(_ name: String) -> String? { items.first { $0.name == name }?.value }
        XCTAssertEqual(page.host, "accounts.google.com")
        XCTAssertEqual(value("client_id"), client)
        XCTAssertEqual(value("redirect_uri"), "com.googleusercontent.apps.123-abc:/oauth2redirect")
        XCTAssertEqual(value("scope"), "openid profile", "no email")
        XCTAssertEqual(value("code_challenge"), GoogleSignIn.challenge(for: "secret"))
        XCTAssertEqual(value("state"), "word")
    }

    func testAnAccountAsTheServerSendsIt() throws {
        let old = try JSONDecoder().decode(SocialAccount.self, from: Data(#"{"id":"a","name":"Anna"}"#.utf8))
        XCTAssertNil(old.photo)
        XCTAssertEqual(ProfileView.kindLabel(old.kind), "Accesso con nome e password")
        let new = try JSONDecoder().decode(SocialAccount.self, from: Data(#"{"id":"a","name":"Anna","photo":1800000000000,"kind":"apple"}"#.utf8))
        XCTAssertEqual(new.photo, 1_800_000_000_000)
        XCTAssertEqual(ProfileView.kindLabel(new.kind), "Accesso con Apple")
        let friend = try JSONDecoder().decode(Friend.self, from: Data(#"{"id":"b","name":"Luca","photo":0,"since":1}"#.utf8))
        XCTAssertEqual(friend.photo, 0)
    }

    func testADayRecordedOnTheWatchIsKept() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("skiapex-watch-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let library = Library(directory: dir)
        // The file as the watch writes it: one point a line.
        let points = SkiSim.day(laps: 3, start: Date(timeIntervalSinceNow: -6 * 3600), seed: 4)
        let encoder = JSONEncoder()
        var file = Data()
        for point in points {
            file.append(try encoder.encode(point))
            file.append(0x0A)
        }
        let read = WatchBridge.points(in: file)
        XCTAssertEqual(read.count, points.count)
        let id = UUID()
        XCTAssertTrue(WatchBridge.keep(read, id: id, inHealth: true, in: library))
        let day = try XCTUnwrap(library.day(id))
        XCTAssertGreaterThan(day.stats.runs, 0)
        XCTAssertEqual(day.inHealth, true, "the watch saved the workout: the iPhone does not save it again")
        // The same file sent twice is one day; a handful of points is none.
        XCTAssertFalse(WatchBridge.keep(read, id: id, inHealth: true, in: library))
        XCTAssertFalse(WatchBridge.keep(Array(read.prefix(4)), id: UUID(), inHealth: false, in: library))
        XCTAssertEqual(library.days.count, 1)
        // The watch's own numbers of a day under way travel like the iPhone's.
        let state = WatchState(state: "recording", phase: "run", start: nil, speed: "31", speedUnit: "km/h", runs: 2, vertical: "800 m",
                               distance: "3.2 km", maxSpeed: "74 km/h", altitude: "2300 m", heart: "128")
        XCTAssertEqual(WatchState(packed: state.packed)?.heart, "128")
    }

    func testTheSnowOfTodayHourByHour() throws {
        // Eight days of hours as Open-Meteo sends them, on a clock one hour ahead of GMT.
        let midnight = 1_799_971_200.0, offset = 3600.0
        var times: [Double] = [], snow: [Double] = [], temp: [Double] = [], gust: [Double] = [], code: [Double] = []
        for hour in -168..<24 {
            times.append(midnight + Double(hour) * 3600 - offset)
            // A snowfall four days ago, one last night, flakes during the day.
            snow.append(hour == -100 ? 3 : (-8..<6).contains(hour) ? 1 : (6..<17).contains(hour) ? 0.5 : 0)
            temp.append(hour < 6 ? -12 : -6 + Double(hour % 3))
            gust.append(hour == 12 ? 60 : 20)
            code.append(hour < 6 ? 73 : 3)
        }
        let json: [String: Any] = ["utc_offset_seconds": offset,
                                   "hourly": ["time": times, "snowfall": snow, "temperature_2m": temp, "wind_gusts_10m": gust, "weather_code": code]]
        let now = try SnowNow.parse(try JSONSerialization.data(withJSONObject: json))
        XCTAssertEqual(now.overnight, 14, accuracy: 0.001)
        XCTAssertEqual(now.daytime, 5.5, accuracy: 0.001)
        XCTAssertEqual(now.today, 19.5, accuracy: 0.001)
        XCTAssertEqual(now.lastWeek, 11, accuracy: 0.001, "the snowfall of four days ago and the hours before midnight")
        XCTAssertEqual(now.gustMax, 60)
        XCTAssertEqual(now.blocks.map(\.label), ["16–6", "6–10", "10–13", "13–16"])
        XCTAssertEqual(now.blocks[0].snow, 14, accuracy: 0.001)
        XCTAssertEqual(now.blocks[0].tempMin, -12)
        XCTAssertEqual(now.blocks[0].code, 73)
        XCTAssertTrue(now.blocks[2].windy)
        XCTAssertFalse(now.blocks[1].windy)
        XCTAssertThrowsError(try SnowNow.parse(Data("{}".utf8)))
    }

    func testWhatIsKnownOfASkiArea() throws {
        let json = """
        {"snow":[{"kind":"powder","count":2},{"kind":"marmo","count":1}],"latest":{"kind":"powder","date":"2026-11-22"},"reports":3,
         "averages":{"days":2,"vertical":3000,"distance":20000,"runTime":4000,"liftTime":3000,"avgSpeed":9,"runs":8},
         "friends":[{"id":"a","name":"Alessio","photo":0,"days":1,"last":"2026-11-22"}],"mine":0}
        """
        let info = try JSONDecoder().decode(PlaceInfo.self, from: Data(json.utf8))
        XCTAssertEqual(info.latest?.snow, .powder)
        XCTAssertEqual(info.snow.map(\.snow), [.powder, nil], "a kind this version does not know is left out")
        XCTAssertEqual(info.averages?.runs, 8)
        XCTAssertEqual(info.friends.first?.name, "Alessio")
        let empty = try JSONDecoder().decode(PlaceInfo.self, from: Data(#"{"snow":[],"latest":null,"reports":0,"averages":null,"friends":[],"mine":0}"#.utf8))
        XCTAssertNil(empty.latest)
        XCTAssertNil(empty.averages)
        // When it was told, in words.
        let now = try XCTUnwrap(PlaceInfo.dayFormat.date(from: "2026-11-23")).addingTimeInterval(12 * 3600)
        let today = CommunityPanel.ago("2026-11-23", now: now), yesterday = CommunityPanel.ago("2026-11-22", now: now)
        XCTAssertNotEqual(today, yesterday)
        XCTAssertFalse(today.contains("2026"))
        XCTAssertTrue(CommunityPanel.ago("2026-11-20", now: now).contains("3"))
        XCTAssertEqual(Set(Snow.allCases.map(\.label)).count, Snow.allCases.count)
    }

    func testHowTheSnowWasStaysWithTheDay() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("skiapex-snow-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let library = Library(directory: dir)
        let day = SkiDay(points: SkiSim.day(laps: 2, start: Date(timeIntervalSinceNow: -5 * 3600), seed: 2), sport: .ski)
        try library.save(day)
        XCTAssertNil(library.day(day.id)?.snow)
        library.ask(day.id)
        XCTAssertEqual(library.asking, day.id)
        library.setSnow(day.id, to: .powder, told: true)
        XCTAssertEqual(library.day(day.id)?.snow, .powder)
        XCTAssertEqual(library.day(day.id)?.told, true)
        library.setSnow(day.id, to: nil, told: false)
        XCTAssertNil(library.day(day.id)?.snow)
        XCTAssertNil(library.day(day.id)?.told)
        library.ask(nil)
        XCTAssertNil(library.asking)
        // A day of the versions before, with no snow in it, still opens.
        XCTAssertEqual(Library(directory: dir).days.count, 1)
    }

    func testThePistesOfASkiAreaKeptOnTheiPhone() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("skiapex-maps-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let terrain = Terrain.demo(lat: 45.93, lon: 7.63)
        // There and back, as it is written to a file.
        let back = try Terrains.decode(try Terrains.encode(terrain))
        XCTAssertEqual(back.ways.count, terrain.ways.count)
        XCTAssertEqual(back.ways.map(\.name), terrain.ways.map(\.name))
        XCTAssertEqual(back.ways[0].lift, "gondola")
        XCTAssertEqual(back.ways[0].startAlt, terrain.ways[0].startAlt)
        XCTAssertEqual(back.huts, terrain.huts)
        XCTAssertNotNil(RouteGraph(ways: back.ways).route(fromLat: back.ways[0].lats[0], fromLon: back.ways[0].lons[0],
                                                           toLat: back.ways[5].lats[0], toLon: back.ways[5].lons[0]))
        // Downloaded: found with no internet from anywhere in the ski area, and gone when taken off.
        let store = Terrains(directory: dir)
        XCTAssertNil(store.known(lat: 45.93, lon: 7.63))
        try store.save(terrain, id: "R123", name: "Cervinia", lat: 45.93, lon: 7.63)
        XCTAssertTrue(store.isSaved("R123"))
        XCTAssertEqual(store.saved.first?.pistes, terrain.pistes)
        XCTAssertEqual(Terrains(directory: dir).known(lat: 45.94, lon: 7.64)?.ways.count, terrain.ways.count, "read again from the file")
        XCTAssertNil(store.known(lat: 46.5, lon: 10.1), "another valley")
        store.remove("R123")
        XCTAssertNil(Terrains(directory: dir).known(lat: 45.93, lon: 7.63))
        // The numbers of the ski area, from its lines.
        let range = try XCTUnwrap(ResortFacts.altitudes(terrain))
        XCTAssertGreaterThan(range.top - range.base, 500)
    }

    func testThePisteUnderTheSkis() throws {
        let terrain = Terrain.demo(lat: 45.93, lon: 7.63)
        func point(on name: String) throws -> TrackPoint {
            let way = try XCTUnwrap(terrain.ways.first { $0.name == name })
            let i = way.lats.count / 2
            return TrackPoint(t: Date(), lat: way.lats[i], lon: way.lons[i], alt: 2500, speed: 10, hAcc: 5, sAcc: 1)
        }
        XCTAssertEqual(LiveView.way(at: try point(on: "Gran Bosco"), doing: .run, in: terrain), "Gran Bosco")
        XCTAssertEqual(LiveView.way(at: try point(on: "Seggiovia Gran Bosco"), doing: .lift, in: terrain), "Seggiovia Gran Bosco")
        XCTAssertNil(LiveView.way(at: try point(on: "Gran Bosco"), doing: .idle, in: terrain))
        let far = TrackPoint(t: Date(), lat: 46.5, lon: 10.1, alt: 2000, speed: 10, hAcc: 5, sAcc: 1)
        XCTAssertNil(LiveView.way(at: far, doing: .run, in: terrain))
    }

    func testADayPassedToTheWatchIsOneDay() throws {
        let points = Segmenter.clean(SkiSim.day(laps: 4, start: Date(timeIntervalSinceNow: -6 * 3600), seed: 8))
        let cut = points.count / 3
        // The iPhone recorded the first third and a little more; the watch from the cut on.
        let phone = Array(points[..<(cut + 20)]), watch = Array(points[cut...])
        let joined = WatchBridge.join(phone, watch)
        XCTAssertEqual(joined.count, points.count, "where the two overlap, the watch's points are kept once")
        XCTAssertEqual(joined.map(\.t), points.map(\.t))
        XCTAssertEqual(WatchBridge.join(phone, []).count, phone.count)
        XCTAssertEqual(WatchBridge.join([], watch).count, watch.count)
        // On the iPhone: passed, it waits paused; given up, nothing is left behind.
        let recorder = Recorder.preview(phone)
        XCTAssertFalse(recorder.handed)
        recorder.handOff()
        XCTAssertTrue(recorder.handed)
        XCTAssertEqual(recorder.state, .paused)
        let mine = recorder.surrender()
        XCTAssertEqual(mine.count, phone.count)
        XCTAssertFalse(recorder.handed)
        XCTAssertEqual(recorder.state, .idle)
        XCTAssertEqual(recorder.pointCount, 0)
    }

    func testTheNumbersOfASeason() throws {
        // Three days one after the other: the days on the snow are days of the calendar.
        let noon = Calendar.current.date(bySettingHour: 12, minute: 0, second: 0, of: Date(timeIntervalSince1970: 1_800_000_000)) ?? Date()
        func day(_ place: String, vertical: Double, runs: Int, speed: Double, after days: Double) -> DaySummary {
            var stats = DayStats()
            stats.vertical = vertical
            stats.runs = runs
            stats.runDistance = vertical * 5
            stats.maxSpeed = speed
            stats.totalTime = 3600
            let start = noon.addingTimeInterval(days * 86_400)
            return DaySummary(id: UUID(), start: start, end: start, place: place, stats: stats, sport: .ski, resort: nil, lat: nil, lon: nil, manual: nil)
        }
        let recap = SeasonRecap(label: "2026/27", days: [day("Cervinia", vertical: 5000, runs: 10, speed: 20, after: 0),
                                                        day("cervinia", vertical: 9000, runs: 14, speed: 24, after: 1),
                                                        day("Livigno", vertical: 4000, runs: 8, speed: 18, after: 2)])
        XCTAssertEqual(recap.days, 3)
        XCTAssertEqual(recap.runs, 32)
        XCTAssertEqual(recap.vertical, 18_000)
        XCTAssertEqual(recap.maxSpeed, 24)
        XCTAssertEqual(recap.places, 2, "the same place written two ways is one")
        XCTAssertEqual(recap.best?.stats.vertical, 9000)
        XCTAssertEqual(recap.everests, 18_000 / 8849, accuracy: 0.001)
        XCTAssertEqual(SeasonRecap(label: "Sempre", days: []).days, 0)
        XCTAssertNil(SeasonRecap(label: "Sempre", days: []).best)
    }

    func testDaysSavedByTheFirstVersionStillOpen() throws {
        let day = SkiDay(points: SkiSim.day(laps: 1, seed: 17), place: "Vecchia")
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(day)) as? [String: Any])
        for key in ["sport", "resort", "weather", "mapped", "inHealth", "heartAvg", "heartMax", "manual"] { json[key] = nil }
        json["segments"] = (json["segments"] as? [[String: Any]])?.map { segment in
            segment.filter { $0.key != "name" && $0.key != "difficulty" }
        }
        let old = try JSONDecoder().decode(SkiDay.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertEqual(old.stats.runs, 1)
        XCTAssertNil(old.sport)
        XCTAssertEqual(old.title, "Vecchia")
    }

    func testTheRateOfTheGPS() {
        // Every second keeps a fix that comes a little early; every 5 s leaves out the ones between.
        XCTAssertTrue(GPSRate.best.keeps(after: 0.9))
        XCTAssertFalse(GPSRate.best.keeps(after: 0))
        XCTAssertFalse(GPSRate.saver.keeps(after: 3))
        XCTAssertTrue(GPSRate.saver.keeps(after: 4.8))
        XCTAssertEqual(GPSRate.near(2.1), .balanced)
        XCTAssertEqual(GPSRate.near(9), .saver)
        // The iPhone tells the watch, also before a day.
        let told = WatchState(packed: WatchState(state: "idle", phase: "idle", start: nil, speed: "0", speedUnit: "km/h", runs: 0,
                                                 vertical: "–", distance: "–", maxSpeed: "–", altitude: "–", every: 5).packed)
        XCTAssertEqual(told?.every, 5)
    }

    func testTheDayOfTheWatchOnTheIPhone() throws {
        let points = Segmenter.clean(SkiSim.day(laps: 2, start: Date(timeIntervalSinceNow: -7200), seed: 3))
        XCTAssertGreaterThan(points.count, 200)
        let start = try XCTUnwrap(points.first?.t)
        func packet(_ state: String, from: Int, _ part: ArraySlice<TrackPoint>, start: Date = start) -> [String: Any] {
            var lines = Data()
            for point in part {
                lines.append(try! JSONEncoder().encode(point))
                lines.append(0x0A)
            }
            return [WatchLink.kindKey: WatchLink.liveKind, WatchLink.stateNameKey: state, WatchLink.startKey: start,
                    WatchLink.fromKey: from, WatchLink.pointsKey: lines, WatchLink.heartKey: 131]
        }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer {
            try? FileManager.default.removeItem(at: folder)
            UserDefaults.standard.removeObject(forKey: "watchDay")
        }
        let day = WatchDay(directory: folder)
        XCTAssertFalse(day.active)
        let half = points.count / 2
        day.take(packet("recording", from: 0, points[..<half]))
        XCTAssertTrue(day.active)
        XCTAssertEqual(day.points.count, half)
        XCTAssertEqual(day.heart, 131)
        // The next piece, then the same one again: told twice, kept once.
        day.take(packet("recording", from: half, points[half...]))
        day.take(packet("recording", from: half, points[half...]))
        XCTAssertEqual(day.points.count, points.count)
        XCTAssertEqual(day.analysis.stats.runs, Segmenter.analyze(points).stats.runs)
        XCTAssertFalse(day.tracks.isEmpty)
        // Found again when the app is opened later.
        let again = WatchDay(directory: folder)
        XCTAssertEqual(again.points.count, points.count)
        XCTAssertEqual(again.state, .recording)
        // Ended on the watch: waits for the day, then goes when it arrives.
        day.take(packet("idle", from: points.count, points[points.count...]))
        XCTAssertEqual(day.state, .ended)
        day.clear()
        XCTAssertFalse(day.active)
        XCTAssertFalse(WatchDay(directory: folder).active)
        // A day ended with too little to keep: nothing to wait for.
        day.take(packet("idle", from: 0, points[..<5], start: start.addingTimeInterval(9000)))
        XCTAssertFalse(day.active)
        // The iPhone's points from before the watch are shown with it.
        day.take(packet("recording", from: 0, points[half...]))
        let alone = day.analysis.stats.vertical
        day.expect(Array(points[..<half]))
        XCTAssertGreaterThan(day.analysis.stats.vertical, alone)
    }

    func testTheDayPassedToTheWatchAsItHappens() throws {
        let points = Segmenter.clean(SkiSim.day(laps: 2, start: Date(timeIntervalSinceNow: -7200), seed: 3))
        let half = points.count / 2
        let phone = Array(points[..<half])
        let begun = points[half].t
        func now(_ start: Date, heart: Int?, speed: Double?, state: String = "recording") -> [String: Any] {
            var packet: [String: Any] = [WatchLink.kindKey: WatchLink.nowKind, WatchLink.startKey: start, WatchLink.stateNameKey: state]
            if let heart { packet[WatchLink.heartKey] = heart }
            if let speed { packet[WatchLink.speedKey] = speed }
            return packet
        }
        let day = WatchDay(directory: nil)
        // Passed to the watch, which has said nothing yet: the iPhone's part is what there is.
        day.expect(phone)
        XCTAssertFalse(day.active)
        XCTAssertEqual(day.lastPoint?.t, phone.last?.t)
        XCTAssertFalse(day.tracks.isEmpty)
        XCTAssertGreaterThan(day.analysis.stats.vertical, 0)
        XCTAssertNil(day.speed)
        // The beats of the moment are of a day that is here: before its points, nothing.
        day.now(now(begun, heart: 140, speed: 12))
        XCTAssertFalse(day.active)
        XCTAssertNil(day.heart)
        // The watch begins: its points, with the iPhone's before them.
        var lines = Data()
        for point in points[half..<(half + 30)] {
            lines.append(try JSONEncoder().encode(point))
            lines.append(0x0A)
        }
        day.take([WatchLink.kindKey: WatchLink.liveKind, WatchLink.stateNameKey: "recording", WatchLink.startKey: begun,
                  WatchLink.fromKey: 0, WatchLink.pointsKey: lines, WatchLink.heartKey: 120], before: phone)
        XCTAssertEqual(day.state, .recording)
        XCTAssertEqual(day.heart, 120)
        XCTAssertEqual(day.points.count, 30)
        // Then the beats and the speed as they change.
        day.now(now(begun, heart: 151, speed: 14.5))
        XCTAssertEqual(day.heart, 151)
        XCTAssertEqual(day.speed, 14.5)
        // Without beats in it: the last ones stay.
        day.now(now(begun, heart: nil, speed: 3))
        XCTAssertEqual(day.heart, 151)
        XCTAssertEqual(day.speed, 3)
        // Of another day: not taken.
        day.now(now(begun.addingTimeInterval(500), heart: 99, speed: 1))
        XCTAssertEqual(day.heart, 151)
        XCTAssertEqual(day.speed, 3)
        // Paused on the watch: no speed.
        day.now(now(begun, heart: 110, speed: nil, state: "paused"))
        XCTAssertEqual(day.state, .paused)
        XCTAssertEqual(day.heart, 110)
        XCTAssertNil(day.speed)
        // Ended: what comes late changes nothing.
        day.take([WatchLink.kindKey: WatchLink.liveKind, WatchLink.stateNameKey: "idle", WatchLink.startKey: begun,
                  WatchLink.fromKey: 30, WatchLink.pointsKey: Data(), WatchLink.heartKey: 104], before: phone)
        XCTAssertEqual(day.state, .ended)
        day.now(now(begun, heart: 170, speed: 20))
        XCTAssertEqual(day.state, .ended)
        XCTAssertEqual(day.heart, 104)
    }
}
