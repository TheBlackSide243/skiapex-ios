import XCTest
@testable import SkiApex

/// What the check of the whole app before 0.14.0 found and put right: a division by nothing in
/// the cost of skiing, the days passed between the iPhone and the watch, the recordings left
/// from another day, the days on the snow counted as recordings, and the copy in iCloud.
final class CheckTests: XCTestCase {
    private func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 12, _ minute: Int = 0) -> Date {
        Snowit.calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
    }

    private func pass(_ year: Int, _ month: Int, _ day: Int, from: (Int, Int)? = nil, to: (Int, Int)? = nil) -> PassDay {
        PassDay(id: UUID(), start: date(year, month, day, from?.0 ?? 9, from?.1 ?? 0),
                first: from.map { date(year, month, day, $0.0, $0.1) }, last: to.map { date(year, month, day, $0.0, $0.1) }, zone: "livigno")
    }

    private func moved(_ points: [TrackPoint], by seconds: TimeInterval) -> [TrackPoint] {
        points.map { TrackPoint(t: $0.t.addingTimeInterval(seconds), lat: $0.lat, lon: $0.lon, alt: $0.alt, speed: $0.speed, hAcc: $0.hAcc, sAcc: $0.sAcc) }
    }

    // MARK: What skiing cost

    /// A season pass against day passes that cost nothing never pays for itself: asked, it says
    /// so. Dividing by that nothing closed the app.
    func testASeasonPassAgainstDaysThatCostNothing() {
        var cost = PassSummary(total: 800, list: 0, listDays: 4, days: 4)
        XCTAssertNil(cost.daysToPayOff)
        cost.list = 0.001
        XCTAssertNil(cost.daysToPayOff, "more days than anyone skis")
        cost.list = 298
        XCTAssertEqual(cost.daysToPayOff, 7)
        cost.listDays = 0
        XCTAssertNil(cost.daysToPayOff)
    }

    /// A day recorded in two parts is one day on the pass, from the first lift of the morning to
    /// the last of the afternoon; and what was paid, written on either part, is its price.
    func testADayInTwoPartsOnThePass() throws {
        let book = try XCTUnwrap(Snowit.book)
        // Livigno in high season: a day 74.50, a morning (to one o'clock) or an afternoon 59.
        let morning = pass(2026, 12, 28, from: (8, 45), to: (12, 10))
        let afternoon = pass(2026, 12, 28, from: (13, 30), to: (16, 0))
        var bill = Snowit.bill([afternoon, morning], age: .adult, paid: [:], payPerUse: true, activation: false, in: book)
        XCTAssertEqual(bill.charges[morning.id], PassCharge(amount: 74.5, tariff: .day, zone: "livigno"), "not a morning: the day went on")
        XCTAssertEqual(bill.charges[afternoon.id]?.tariff, .same)
        XCTAssertEqual(bill.total, 74.5)
        XCTAssertEqual(bill.days, 1)
        // By itself the morning is a morning.
        bill = Snowit.bill([morning], age: .adult, paid: [:], payPerUse: true, activation: false, in: book)
        XCTAssertEqual(bill.charges[morning.id]?.tariff, .morning)
        // What was paid, written on the second part: nothing is reckoned for the first.
        bill = Snowit.bill([morning, afternoon], age: .adult, paid: [afternoon.id: 80], payPerUse: true, activation: false, in: book)
        XCTAssertEqual(bill.charges[afternoon.id], PassCharge(amount: 80, tariff: .paid, zone: "livigno"))
        XCTAssertEqual(bill.charges[morning.id]?.tariff, .same)
        XCTAssertEqual(bill.total, 80)
        XCTAssertEqual(bill.days, 1)
        // A part with no times makes it a whole day.
        bill = Snowit.bill([morning, pass(2026, 12, 28)], age: .adult, paid: [:], payPerUse: true, activation: false, in: book)
        XCTAssertEqual(bill.total, 74.5)
        XCTAssertEqual(bill.days, 1)
    }

    // MARK: Goals and days on the snow

    /// The pace said for the days of a goal is never slower than the one it takes.
    func testThePaceOfAGoalInWords() throws {
        let season = Season(date(2026, 12, 20))
        let end = Goals.end(of: season)
        let goal = GoalProgress(kind: .days, target: 10, done: 4)
        func note(weeks: Double) throws -> String {
            try XCTUnwrap(goal.note(season: season, now: end.addingTimeInterval(-weeks * 7 * 86_400)))
        }
        func pace(_ weekly: Double) -> String { weekly.formatted(.number.precision(.fractionLength(1))) }
        // Six days in eight weeks: three every four weeks. Said as it is, not as one every two.
        var words = try note(weeks: 8)
        XCTAssertTrue(words.contains(pace(0.75)), words)
        XCTAssertFalse(words.contains("2"), words)
        // In ten weeks: a little more than one every two weeks.
        words = try note(weeks: 10)
        XCTAssertTrue(words.contains(pace(0.6)), words)
        // In fifteen weeks: one every two weeks and a half. Every three would not be enough.
        words = try note(weeks: 15)
        XCTAssertTrue(words.contains("2"), words)
        XCTAssertFalse(words.contains("3"), words)
        // In twenty weeks: one every three.
        words = try note(weeks: 20)
        XCTAssertTrue(words.contains("3"), words)
        XCTAssertFalse(words.contains("4"), words)
    }

    /// A morning and an afternoon recorded apart are one day on the snow: for the goal of a
    /// season, for its numbers and for the picture to share.
    func testDaysOnTheSnowAreNotRecordings() {
        let noon = Calendar.current.date(bySettingHour: 12, minute: 0, second: 0, of: Date(timeIntervalSince1970: 1_800_000_000)) ?? Date()
        func recording(_ day: Int, hour: Double) -> DaySummary {
            let start = noon.addingTimeInterval(Double(day) * 86_400 + hour * 3600)
            return DaySummary(id: UUID(), start: start, end: start.addingTimeInterval(3600), place: "Livigno", stats: DayStats(), sport: .ski,
                              resort: nil, lat: nil, lon: nil, manual: nil)
        }
        let days = [recording(0, hour: -3), recording(0, hour: 2), recording(1, hour: 0)]
        XCTAssertEqual(Gears.snowDays(days), 2)
        XCTAssertEqual(Goals.progress(SeasonGoals(days: 10), days: days).first?.done, 2)
        XCTAssertEqual(SeasonRecap(label: "2026/27", days: days).days, 2)
    }

    /// A long day keeps its runs and its lifts to the last one: the stops go into the stretch
    /// before them, with their time.
    func testTheStretchesOfALongDay() {
        var legs: [Leg] = []
        for _ in 0..<50 {
            legs.append(Leg(k: 1, s: 400, a: 2000, b: 2700, d: nil))
            legs.append(Leg(k: 0, s: 200, a: 2700, b: 2000, d: "easy"))
            legs.append(Leg(k: 2, s: 60, a: 2000, b: 2000, d: nil))
        }
        XCTAssertGreaterThan(legs.count, Leg.most)
        let folded = Leg.fold(legs)
        XCTAssertEqual(folded.count, 100)
        XCTAssertFalse(folded.contains { $0.k == 2 })
        XCTAssertEqual(folded.reduce(0) { $0 + $1.s }, legs.reduce(0) { $0 + $1.s }, accuracy: 0.001)
        // When the last lift was taken: what a ski pass looks at.
        func lastLift(_ legs: [Leg]) -> Double {
            var time = 0.0, last = 0.0
            for leg in legs {
                if leg.k == 1 { last = time }
                time += leg.s
            }
            return last
        }
        XCTAssertEqual(lastLift(folded), lastLift(legs), accuracy: 0.001)
        // A day that begins with a stop keeps it: there is nothing before to put it in.
        XCTAssertEqual(Leg.fold([Leg(k: 2, s: 30, a: 2000, b: 2000, d: nil)] + legs).first?.k, 2)
    }

    // MARK: The iPhone and the watch

    /// Only the file of the day the iPhone passed to the watch is joined to what the iPhone
    /// recorded: one of another day, still on its way, is a day of its own.
    func testAFileOfTheWatchIsJoinedToItsDayOnly() {
        let points = Segmenter.clean(SkiSim.day(laps: 2, start: Date(timeIntervalSince1970: 1_800_000_000), seed: 5))
        let cut = points.count / 2
        let phone = Array(points[..<cut]), watch = Array(points[cut...])
        XCTAssertTrue(WatchBridge.follows(watch, phone))
        XCTAssertTrue(WatchBridge.follows(watch, []), "nothing was recorded here: the file is the day")
        XCTAssertFalse(WatchBridge.follows([], phone))
        XCTAssertFalse(WatchBridge.follows(moved(watch, by: -7 * 86_400), phone), "a day of the week before")
        XCTAssertFalse(WatchBridge.follows(moved(watch, by: 2 * 86_400), phone), "begun long after the iPhone stopped")
    }

    /// While a day is in the hands of the watch, the iPhone tells the watch nothing of the part
    /// it keeps paused: a "Fine" from the watch would save that part alone.
    func testADayPassedToTheWatchIsNotForItsButtons() {
        let points = Segmenter.clean(SkiSim.day(laps: 2, start: Date(timeIntervalSinceNow: -7200), seed: 9))
        let recorder = Recorder.preview(points)
        XCTAssertEqual(WatchBridge.state(of: recorder).state, "recording")
        recorder.handOff()
        XCTAssertEqual(recorder.state, .paused)
        var told = WatchBridge.state(of: recorder)
        XCTAssertEqual(told.every, GPSRate.current.every)
        told.every = nil
        XCTAssertEqual(told, WatchState.idle)
    }

    /// A recording left paused since another day is that day's, not the beginning of today's.
    func testARecordingLeftFromAnotherDay() throws {
        var gmt = Calendar(identifier: .gregorian)
        gmt.timeZone = try XCTUnwrap(TimeZone(secondsFromGMT: 0))
        // Begun at eight in the morning, in Greenwich.
        let points = Segmenter.clean(SkiSim.day(laps: 1, start: Date(timeIntervalSince1970: 1_800_000_000), seed: 2))
        let recorder = Recorder.preview(points)
        let last = try XCTUnwrap(recorder.lastPoint?.t)
        XCTAssertFalse(recorder.stale(now: last.addingTimeInterval(30 * 3600), calendar: gmt), "under way: never")
        recorder.pause()
        XCTAssertEqual(recorder.state, .paused)
        XCTAssertFalse(recorder.stale(now: last.addingTimeInterval(6 * 3600), calendar: gmt), "a long lunch: the same day")
        XCTAssertTrue(recorder.stale(now: last.addingTimeInterval(24 * 3600), calendar: gmt), "the morning after")
        // Where it was late in the evening: looked at a little after midnight, it is not old yet.
        var east = Calendar(identifier: .gregorian)
        east.timeZone = try XCTUnwrap(TimeZone(secondsFromGMT: 15 * 3600))
        XCTAssertFalse(recorder.stale(now: last.addingTimeInterval(2 * 3600), calendar: east))
        // Passed to the watch it waits for the watch's part, however long.
        recorder.handOff()
        XCTAssertFalse(recorder.stale(now: last.addingTimeInterval(24 * 3600), calendar: gmt))
    }

    /// The day the watch was recording, when the watch has said nothing for half a day, is no
    /// longer shown as under way: the iPhone is free to record.
    func testADayOnTheWatchNotHeardOfIsForgotten() throws {
        let points = Segmenter.clean(SkiSim.day(laps: 1, start: Date(timeIntervalSinceNow: -3600), seed: 4))
        var lines = Data()
        for point in points.prefix(40) {
            lines.append(try JSONEncoder().encode(point))
            lines.append(0x0A)
        }
        let begun = try XCTUnwrap(points.first?.t)
        let day = WatchDay(directory: nil)
        day.take([WatchLink.kindKey: WatchLink.liveKind, WatchLink.stateNameKey: "recording", WatchLink.startKey: begun,
                  WatchLink.fromKey: 0, WatchLink.pointsKey: lines])
        XCTAssertTrue(day.active)
        day.expire(now: Date(timeIntervalSinceNow: 3600))
        XCTAssertTrue(day.active, "an hour of silence is a long lift, or a lunch")
        day.expire(now: Date(timeIntervalSinceNow: 13 * 3600))
        XCTAssertFalse(day.active)
        XCTAssertTrue(day.points.isEmpty)
        day.expire()
        XCTAssertFalse(day.active)
    }

    // MARK: The copy in iCloud

    /// While the list of the days deleted on purpose is still on its way down from iCloud,
    /// nothing moves: a day deleted on another iPhone would go back up. And a day deleted while
    /// the files are being moved stays deleted.
    func testTheListOfTheDaysDeletedInICloud() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("skiapex-cloud-\(UUID().uuidString)", isDirectory: true)
        let local = root.appendingPathComponent("qui", isDirectory: true), cloud = root.appendingPathComponent("icloud", isDirectory: true)
        try fm.createDirectory(at: local, withIntermediateDirectories: true)
        try fm.createDirectory(at: cloud, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        func file(_ dir: URL, _ id: UUID) -> URL { dir.appendingPathComponent("\(id.uuidString).json") }
        func put(_ text: String, _ dir: URL, _ id: UUID, at date: Date) throws {
            try Data(text.utf8).write(to: file(dir, id))
            try fm.setAttributes([.modificationDate: date], ofItemAtPath: file(dir, id).path)
        }
        let a = UUID(), b = UUID(), c = UUID()
        let then = Date(timeIntervalSinceNow: -3600)
        try put("a1", local, a, at: then)
        try put("b1", local, b, at: then)

        // Another iPhone deleted the first day. Its list is in iCloud, but not here yet.
        CloudCopy.bury(a, in: cloud)
        var out = try CloudCopy.level(local: local, cloud: cloud) { $0.lastPathComponent != CloudCopy.deletedFile }
        XCTAssertEqual(out, CloudCopy.Outcome(waiting: 1), "nothing moves without the list")
        XCTAssertTrue(fm.fileExists(atPath: file(local, a).path))
        XCTAssertFalse(fm.fileExists(atPath: file(cloud, b).path))
        // Here: the day deleted there goes from this iPhone, and only the other one goes up.
        out = try CloudCopy.level(local: local, cloud: cloud) { _ in true }
        XCTAssertEqual(out.removedHere, 1)
        XCTAssertEqual(out.up, 1)
        XCTAssertEqual(out.inCloud, 1)
        XCTAssertFalse(fm.fileExists(atPath: file(local, a).path))
        XCTAssertFalse(fm.fileExists(atPath: file(cloud, a).path))

        // A list that is only a name so far (the mark iCloud leaves for a file not downloaded).
        try fm.removeItem(at: cloud.appendingPathComponent(CloudCopy.deletedFile))
        try Data().write(to: cloud.appendingPathComponent(".\(CloudCopy.deletedFile).icloud"))
        try put("c1", local, c, at: then)
        out = try CloudCopy.level(local: local, cloud: cloud) { _ in true }
        XCTAssertEqual(out.up, 0)
        XCTAssertEqual(out.waiting, 1)
        try fm.removeItem(at: cloud.appendingPathComponent(".\(CloudCopy.deletedFile).icloud"))

        // A day deleted here while the files are being moved: the list written at the end has it.
        try put("b2", cloud, b, at: then.addingTimeInterval(600))
        out = try CloudCopy.level(local: local, cloud: cloud) { _ in
            CloudCopy.bury(c, in: local)
            return true
        }
        XCTAssertEqual(out.down, 1)
        XCTAssertNotNil(CloudCopy.deleted(in: local)[c.uuidString], "not written over by the list read at the start")
    }

    // MARK: The pistes around a day that moves

    /// The pistes around are read at the start of a day and again after moving well away: a
    /// day that crosses to another valley leaves the square of the first map, and the name of
    /// the piste under the skis was lost for the rest of it.
    func testThePistesAroundFollowADayThatMoves() {
        let start = date(2027, 1, 10, 9)
        func point(_ lat: Double, _ lon: Double) -> TrackPoint {
            TrackPoint(t: start, lat: lat, lon: lon, alt: 1800, speed: 8, hAcc: 5, sAcc: 1)
        }
        let village = point(46.2580, 10.5090)
        // About two kilometers east, and about seven.
        let near = point(46.2580, 10.5350), far = point(46.2580, 10.6000)
        XCTAssertTrue(LiveView.readsAround(has: false, readAt: nil, here: village, tried: nil, now: start), "none yet")
        XCTAssertTrue(LiveView.readsAround(has: false, readAt: village, here: village, tried: start, now: start), "none came: asked again")
        XCTAssertFalse(LiveView.readsAround(has: true, readAt: village, here: village, tried: start, now: start.addingTimeInterval(3600)))
        XCTAssertFalse(LiveView.readsAround(has: true, readAt: village, here: near, tried: start, now: start.addingTimeInterval(3600)), "the map reaches there")
        XCTAssertTrue(LiveView.readsAround(has: true, readAt: village, here: far, tried: start, now: start.addingTimeInterval(3600)))
        // Without signal over there: not at every turn of the half minute.
        let tried = start.addingTimeInterval(3600)
        XCTAssertFalse(LiveView.readsAround(has: true, readAt: village, here: far, tried: tried, now: tried.addingTimeInterval(30)))
        XCTAssertTrue(LiveView.readsAround(has: true, readAt: village, here: far, tried: tried, now: tried.addingTimeInterval(121)))
    }
}
