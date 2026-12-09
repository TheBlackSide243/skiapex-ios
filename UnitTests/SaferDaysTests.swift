import XCTest
@testable import SkiApex

/// What came with 0.13.0: a deleted day can be taken back, the sheet never stands lower than its
/// buttons, a temperature a little under zero is not "-0".
final class SaferDaysTests: XCTestCase {
    private func folder() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("safer-\(UUID().uuidString)", isDirectory: true)
    }

    private func day(seed: UInt64 = 7) -> SkiDay {
        var day = SkiDay(points: SkiSim.day(laps: 3, seed: seed, lat0: 46.53, lon0: 10.14))
        day.place = "Livigno"
        return day
    }

    /// A day deleted goes to "Eliminate di recente", stays there when the app is opened again,
    /// and comes back as it was.
    func testADeletedDayCanBeTakenBack() throws {
        let dir = folder()
        let library = Library(directory: dir)
        var saved = day()
        saved.told = true
        try library.save(saved)
        let runs = saved.stats.runs

        library.delete(saved.id, at: Date().addingTimeInterval(-3600))
        XCTAssertTrue(library.days.isEmpty)
        XCTAssertNil(library.day(saved.id))
        XCTAssertEqual(library.bin.map(\.id), [saved.id])
        XCTAssertEqual(library.bin.first?.day.title, "Livigno")

        // The app closed and opened again: the list of the days is made from the files, and the
        // deleted one is not among them.
        let again = Library(directory: dir)
        XCTAssertTrue(again.days.isEmpty)
        XCTAssertEqual(again.bin.map(\.id), [saved.id])
        XCTAssertEqual(again.bin.first?.daysLeft(), Library.binDays)

        try again.takeBack(saved.id)
        XCTAssertTrue(again.bin.isEmpty)
        XCTAssertEqual(again.days.map(\.id), [saved.id])
        let back = try XCTUnwrap(again.day(saved.id))
        XCTAssertEqual(back.stats.runs, runs)
        XCTAssertEqual(back.points.count, saved.points.count)
        XCTAssertNil(back.told, "what was told of it was taken back when it was deleted")
        XCTAssertTrue(Library(directory: dir).bin.isEmpty)
    }

    /// Taken back after it was deleted, a day is not taken away again by the copy in iCloud.
    func testADayTakenBackStaysInTheCopy() throws {
        let dir = folder(), cloud = folder()
        let library = Library(directory: dir)
        let saved = day()
        try library.save(saved)
        _ = try CloudCopy.level(local: dir, cloud: cloud, ready: { _ in true })
        library.delete(saved.id)
        let gone = try CloudCopy.level(local: dir, cloud: cloud, ready: { _ in true })
        XCTAssertEqual(gone.removedThere, 1)
        XCTAssertEqual(library.bin.count, 1, "the copy does not empty the deleted days")

        try library.takeBack(saved.id)
        let back = try CloudCopy.level(local: dir, cloud: cloud, ready: { _ in true })
        XCTAssertEqual(back.removedHere, 0)
        XCTAssertEqual(back.up, 1)
        XCTAssertNotNil(library.day(saved.id))
    }

    /// After thirty days a deleted day goes for good; one thrown away by hand goes at once.
    func testDeletedDaysGoForGood() throws {
        let dir = folder()
        let library = Library(directory: dir)
        let old = day(seed: 3), recent = day(seed: 4), other = day(seed: 5)
        for one in [old, recent, other] { try library.save(one) }
        library.delete(old.id, at: Date().addingTimeInterval(-Double(Library.binDays + 1) * 86_400))
        library.delete(recent.id, at: Date().addingTimeInterval(-9 * 86_400))
        library.delete(other.id, at: Date().addingTimeInterval(-86_400))

        let again = Library(directory: dir)
        XCTAssertEqual(again.bin.map(\.id), [other.id, recent.id], "the newest first, the oldest gone")
        XCTAssertEqual(again.bin.last?.daysLeft(), Library.binDays - 9)
        XCTAssertThrowsError(try again.takeBack(old.id))

        again.erase(other.id)
        XCTAssertEqual(again.bin.map(\.id), [recent.id])
        again.emptyBin()
        XCTAssertTrue(again.bin.isEmpty)
        XCTAssertTrue(Library(directory: dir).bin.isEmpty)
    }

    /// The last day before it goes is still one day.
    func testDaysLeft() {
        let now = Date()
        let summary = day().summary
        XCTAssertEqual(BinnedDay(day: summary, deleted: now).daysLeft(now: now), Library.binDays)
        XCTAssertEqual(BinnedDay(day: summary, deleted: now.addingTimeInterval(-29.9 * 86_400)).daysLeft(now: now), 1)
        XCTAssertEqual(BinnedDay(day: summary, deleted: now.addingTimeInterval(-40 * 86_400)).daysLeft(now: now), 1)
    }

    /// The list tells which days still wait for their town and their pistes.
    func testTheListKnowsTheDaysWithNoNames() {
        var fresh = SkiDay(points: SkiSim.day(laps: 3, seed: 9, lat0: 46.53, lon0: 10.14))
        XCTAssertTrue(Library.lacksNames(fresh.summary), "no town yet")
        fresh.place = "Livigno"
        XCTAssertTrue(Library.lacksNames(fresh.summary), "a town, but not one piste")
        if let run = fresh.segments.firstIndex(where: { $0.kind == .run }) {
            fresh.segments[run].name = "Federia"
            fresh.segments[run].difficulty = "easy"
        }
        XCTAssertFalse(Library.lacksNames(fresh.summary))
        let manual = SkiDay(manual: Date(), duration: 3600, place: nil, sport: .ski, runs: 3, vertical: 900, distance: 5000, maxSpeed: 0)
        XCTAssertFalse(Library.lacksNames(manual.summary), "nothing to look up for a day written by hand")
    }

    /// The sheet, when it is low, is never lower than the buttons on its right edge and the ones
    /// of the bar over them; on a tall screen it stands where it always did.
    func testTheSheetNeverStandsLowerThanItsButtons() {
        let tall = RootView.stands(height: 759, band: 0)
        XCTAssertEqual(tall.low, 0.42, accuracy: 0.001)
        XCTAssertEqual(tall.middle, 0.68, accuracy: 0.001)

        // An iPhone that opens, closed: a short screen with a band on its right edge.
        let short = RootView.stands(height: 640, band: 73)
        XCTAssertGreaterThanOrEqual(short.low * 640, 124 + Rail.height)
        XCTAssertLessThanOrEqual(short.low, 0.6)
        XCTAssertGreaterThan(short.middle, short.low + 0.05)

        // A small iPhone with no band: room for the one button of the bar.
        let small = RootView.stands(height: 647, band: 0)
        XCTAssertGreaterThanOrEqual(small.low * 647, 60 + Rail.height)

        let unknown = RootView.stands(height: 0, band: 0)
        XCTAssertEqual(unknown.low, 0.42, accuracy: 0.001)
    }

    /// The map of where a day is recorded is asked for once a place: not where a map kept covers
    /// it, not again for the same place, again after a while when it failed, and after moving on.
    @MainActor func testTheMapOfTheDayIsAskedForOnceAPlace() {
        let now = Date()
        let start = (lat: 46.53, lon: 10.14)
        XCTAssertTrue(AutoMap.shouldAsk(lat: 46.53, lon: 10.14, covered: false, checked: nil, failed: false, tried: nil, now: now))
        XCTAssertFalse(AutoMap.shouldAsk(lat: 46.53, lon: 10.14, covered: true, checked: nil, failed: false, tried: nil, now: now))
        XCTAssertFalse(AutoMap.shouldAsk(lat: 46.531, lon: 10.141, covered: false, checked: start, failed: false, tried: now, now: now))
        XCTAssertFalse(AutoMap.shouldAsk(lat: 46.531, lon: 10.141, covered: false, checked: start, failed: true,
                                         tried: now.addingTimeInterval(-60), now: now))
        XCTAssertTrue(AutoMap.shouldAsk(lat: 46.531, lon: 10.141, covered: false, checked: start, failed: true,
                                        tried: now.addingTimeInterval(-180), now: now))
        XCTAssertTrue(AutoMap.shouldAsk(lat: 46.56, lon: 10.14, covered: false, checked: start, failed: false, tried: now, now: now),
                      "three kilometers on")
        XCTAssertEqual(AutoMap.id(lat: 46.531, lon: 10.138), "auto-4653-1014")
        XCTAssertEqual(AutoMap.id(lat: 39.6, lon: -106.37), "auto-3960-m10637")
    }

    /// A map kept by itself covers the place around it, and is there when the app opens again.
    func testAMapKeptCoversThePlaceAroundIt() throws {
        let dir = folder()
        let store = Terrains(directory: dir)
        XCTAssertNil(store.savedMap(lat: 46.53, lon: 10.14))
        let id = "auto-4653-1014"
        try store.save(Terrain.demo(lat: 46.53, lon: 10.14), id: id, name: "Livigno", lat: 46.53, lon: 10.14)
        XCTAssertEqual(store.savedMap(lat: 46.55, lon: 10.14)?.id, id, "two kilometers away")
        XCTAssertNil(store.savedMap(lat: 46.60, lon: 10.14), "eight kilometers away")
        let again = Terrains(directory: dir)
        XCTAssertEqual(again.saved.map(\.name), ["Livigno"])
        XCTAssertNotNil(again.known(lat: 46.54, lon: 10.15))
    }

    /// A little under zero is zero: a day had "-4° / -0°".
    func testNoMinusZero() {
        XCTAssertEqual(Fmt.number(-0.3), Fmt.number(0))
        XCTAssertEqual(Fmt.number(-0.04, decimals: 1), Fmt.number(0, decimals: 1))
        XCTAssertNotEqual(Fmt.number(-0.6), Fmt.number(0))
        XCTAssertNotEqual(Fmt.number(-4), Fmt.number(4))
        XCTAssertEqual(Fmt.number(0.3), Fmt.number(0))
    }
}
