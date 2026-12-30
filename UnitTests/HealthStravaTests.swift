import HealthKit
import XCTest
@testable import SkiApex

/// The energy of a day and what goes in its workout in Apple Health; the page, the form and the
/// answers of Strava; the heart in the GPX file.
final class HealthStravaTests: XCTestCase {
    private let began = Date(timeIntervalSinceReferenceDate: 820_000_000)

    private func stretch(_ kind: SegmentKind, minutes: Double, speed: Double) -> Segment {
        Segment(kind: kind, start: 0, end: 1, startTime: began, endTime: began.addingTimeInterval(minutes * 60), distance: 1000,
                drop: 200, gain: 0, maxSpeed: speed * 1.5, avgSpeed: speed, topAlt: 2000, bottomAlt: 1800, number: 1)
    }

    private func madeUpDay(pulse: Bool = false) -> SkiDay {
        let points = SkiSim.day(laps: 4, start: began, seed: 5)
        return SkiDay(points: pulse ? SkiSim.withPulse(points, seed: 2) : points)
    }

    // MARK: The energy

    func testTheEnergyOfAStretch() {
        // Six minutes of run at 36 km/h, 80 kg: 4.3 times the energy of rest over it, for a tenth of an hour.
        XCTAssertEqual(Energy.active(stretch(.run, minutes: 6, speed: 10), sport: .ski, weight: 80), 34.4, accuracy: 0.01)
        XCTAssertEqual(Energy.met(stretch(.run, minutes: 6, speed: 4), sport: .ski), 4.3)
        XCTAssertEqual(Energy.met(stretch(.run, minutes: 6, speed: 12), sport: .snowboard), 6.8)
        XCTAssertEqual(Energy.met(stretch(.run, minutes: 6, speed: 20), sport: .ski), 8.0)
        XCTAssertEqual(Energy.met(stretch(.run, minutes: 6, speed: 20), sport: .sled), 4.3)
        // Ten minutes sitting on a lift, half an hour standing.
        XCTAssertEqual(Energy.active(stretch(.lift, minutes: 10, speed: 4), sport: .ski, weight: 80), 4, accuracy: 0.01)
        XCTAssertEqual(Energy.active(stretch(.idle, minutes: 30, speed: 0), sport: .ski, weight: 80), 32, accuracy: 0.01)
    }

    func testTheEnergyOfADayIsTheSumOfItsStretches() {
        let day = madeUpDay()
        let total = Energy.active(day, weight: 75)
        XCTAssertGreaterThan(total, 20)
        XCTAssertLessThan(total, 3000)
        XCTAssertEqual(Energy.active(day, weight: 150), total * 2, accuracy: 0.001)
        // A day written by hand has no stretches: nothing is made up for it.
        let manual = SkiDay(manual: began, duration: 4 * 3600, place: nil, sport: .ski, runs: 8, vertical: 3000, distance: 15_000, maxSpeed: 0)
        XCTAssertEqual(Energy.active(manual, weight: 75), 0)
    }

    func testWhatGoesInTheWorkout() {
        let day = madeUpDay()
        XCTAssertFalse(day.runs.isEmpty)
        let distance = HKQuantityType(.distanceDownhillSnowSports), energy = HKQuantityType(.activeEnergyBurned)
        let skied = HealthSync.distances(of: day, type: distance)
        XCTAssertEqual(skied.count, day.runs.count, "a piece of distance for each run")
        let meters = skied.reduce(0) { $0 + $1.quantity.doubleValue(for: .meter()) }
        XCTAssertEqual(meters, day.runs.reduce(0) { $0 + $1.distance }, accuracy: 0.5)
        let burned = HealthSync.energies(of: day, type: energy, weight: 75)
        let kcal = burned.reduce(0) { $0 + $1.quantity.doubleValue(for: .kilocalorie()) }
        XCTAssertEqual(kcal, Energy.active(day, weight: 75), accuracy: 1)
        XCTAssertTrue((skied + burned).allSatisfy { $0.startDate >= day.start && $0.endDate <= day.end }, "nothing outside the day")

        // Each run is a segment of the workout.
        let events = HealthSync.events(of: day)
        XCTAssertEqual(events.count, day.runs.count)
        XCTAssertTrue(events.allSatisfy { $0.type == .segment })
        XCTAssertEqual(events.first?.dateInterval.start, day.runs.first?.startTime)
        let down = events.first?.metadata?[HKMetadataKeyElevationDescended] as? HKQuantity
        XCTAssertEqual(down?.doubleValue(for: .meter()) ?? -1, day.runs.first?.drop ?? 0, accuracy: 0.01)

        // A day written by hand: its distance in one piece, and no runs.
        let manual = SkiDay(manual: began, duration: 4 * 3600, place: nil, sport: .ski, runs: 8, vertical: 3000, distance: 15_000, maxSpeed: 0)
        let one = HealthSync.distances(of: manual, type: distance)
        XCTAssertEqual(one.count, 1)
        XCTAssertEqual(one.first?.quantity.doubleValue(for: .meter()) ?? 0, 15_000, accuracy: 0.01)
        XCTAssertTrue(HealthSync.energies(of: manual, type: energy, weight: 75).isEmpty)
        XCTAssertTrue(HealthSync.events(of: manual).isEmpty)

        XCTAssertEqual(HealthSync.activity(.ski), .downhillSkiing)
        XCTAssertEqual(HealthSync.activity(.telemark), .downhillSkiing)
        XCTAssertEqual(HealthSync.activity(.snowboard), .snowboarding)
        XCTAssertEqual(HealthSync.activity(.sled), .snowSports)
        XCTAssertEqual(HealthSync.activity(nil), .downhillSkiing)
    }

    // MARK: Strava

    func testThePageOfStrava() throws {
        let page = try XCTUnwrap(StravaLink.page(client: "12345", state: "abc"))
        XCTAssertEqual(page.host, "www.strava.com")
        XCTAssertEqual(page.path, "/oauth/mobile/authorize")
        var asked: [String: String] = [:]
        for item in URLComponents(url: page, resolvingAgainstBaseURL: false)?.queryItems ?? [] { asked[item.name] = item.value }
        XCTAssertEqual(asked["client_id"], "12345")
        XCTAssertEqual(asked["redirect_uri"], "skiapex://skiapex.tbsgaming.win/strava")
        XCTAssertEqual(asked["response_type"], "code")
        XCTAssertEqual(asked["scope"], "activity:write", "only what is needed to upload")
        XCTAssertEqual(asked["state"], "abc")
    }

    func testWhatComesBackFromStrava() throws {
        func back(_ query: String) throws -> URL { try XCTUnwrap(URL(string: "skiapex://skiapex.tbsgaming.win/strava?\(query)")) }
        XCTAssertEqual(StravaLink.answer(try back("state=abc&code=c0de&scope=read,activity:write"), state: "abc"), .code("c0de"))
        XCTAssertEqual(StravaLink.answer(try back("state=abc&code=c0de&scope=read%2Cactivity%3Awrite"), state: "abc"), .code("c0de"))
        XCTAssertEqual(StravaLink.answer(try back("state=abc&code=c0de&scope=read"), state: "abc"), .noWrite, "the box of the uploads unticked")
        XCTAssertEqual(StravaLink.answer(try back("state=abc&error=access_denied"), state: "abc"), .denied)
        XCTAssertEqual(StravaLink.answer(try back("state=other&code=c0de&scope=activity:write"), state: "abc"), .wrong,
                       "not the answer to the page that was opened")
        XCTAssertEqual(StravaLink.answer(try back("state=abc&scope=activity:write"), state: "abc"), .wrong)
    }

    func testTheNewsOfAnUpload() {
        func said(_ json: String) -> Data { Data(json.utf8) }
        let working = said(#"{"id":16486788,"id_str":"16486788","external_id":"x","error":null,"status":"Your activity is still being processed.","activity_id":null}"#)
        XCTAssertEqual(StravaLink.progress(working), .working)
        XCTAssertEqual(StravaLink.upload(working), "16486788")
        XCTAssertEqual(StravaLink.upload(said(#"{"id":16486788}"#)), "16486788")
        XCTAssertNil(StravaLink.upload(said(#"{"message":"Bad Request"}"#)))
        XCTAssertEqual(StravaLink.progress(said(#"{"id":1,"error":null,"status":"Your activity is ready.","activity_id":9876543210}"#)),
                       .ready(9_876_543_210))
        XCTAssertEqual(StravaLink.progress(said(#"{"id":1,"error":"x.gpx duplicate of activity 123456","activity_id":null}"#)), .duplicate(123_456))
        XCTAssertEqual(StravaLink.progress(said(#"{"id":1,"error":"x.gpx duplicate of <a href='/activities/777'>Morning Ski</a>","activity_id":null}"#)),
                       .duplicate(777))
        XCTAssertEqual(StravaLink.progress(said(#"{"id":1,"error":"a duplicate","activity_id":null}"#)), .duplicate(nil))
        XCTAssertEqual(StravaLink.progress(said(#"{"id":1,"error":"The file is <b>empty</b>","activity_id":null}"#)), .failed("The file is empty"))
        XCTAssertEqual(StravaLink.progress(said("not json")), .failed(""))
    }

    func testTheFormOfAnUpload() {
        let body = StravaLink.form(file: Data("<gpx/>".utf8), fields: [("data_type", "gpx"), ("name", "Sci\nLivigno")],
                                   fileName: "day.gpx", boundary: "B")
        let text = String(decoding: body, as: UTF8.self)
        XCTAssertTrue(text.hasPrefix("--B\r\nContent-Disposition: form-data; name=\"data_type\"\r\n\r\ngpx\r\n"))
        XCTAssertTrue(text.contains("name=\"name\"\r\n\r\nSci Livigno\r\n"), "a field stays on its line")
        XCTAssertTrue(text.hasSuffix("name=\"file\"; filename=\"day.gpx\"\r\nContent-Type: application/gpx+xml\r\n\r\n<gpx/>\r\n--B--\r\n"))
    }

    func testTheKindOfActivityAndItsName() {
        XCTAssertEqual(StravaLink.sportType(.ski), "AlpineSki")
        XCTAssertEqual(StravaLink.sportType(.telemark), "AlpineSki")
        XCTAssertEqual(StravaLink.sportType(.snowboard), "Snowboard")
        XCTAssertEqual(StravaLink.sportType(.sled), "Workout")
        var day = madeUpDay()
        day.place = "Livigno"
        XCTAssertTrue(StravaLink.name(of: day).hasSuffix("· Livigno"))
        XCTAssertEqual(StravaLink.activity(123)?.absoluteString, "https://www.strava.com/activities/123")
    }

    // MARK: The heart in the GPX file

    func testTheHeartGoesInTheFileAndComesBack() {
        let day = madeUpDay(pulse: true)
        let beats = day.points.compactMap(\.hr)
        XCTAssertFalse(beats.isEmpty)
        let text = GPX.document(day)
        XCTAssertTrue(text.contains("xmlns:gpxtpx=\"http://www.garmin.com/xmlschemas/TrackPointExtension/v1\""))
        let back = GPXImport.points(from: Data(text.utf8))
        XCTAssertEqual(back.count, day.points.count)
        XCTAssertEqual(back.compactMap(\.hr), beats)

        // Without a heart the file is as it always was.
        let plain = GPX.document(madeUpDay())
        XCTAssertFalse(plain.contains("gpxtpx"))
        XCTAssertFalse(plain.contains("<extensions>"))
        XCTAssertEqual(GPXImport.points(from: Data(plain.utf8)).compactMap(\.hr).count, 0)
    }
}
