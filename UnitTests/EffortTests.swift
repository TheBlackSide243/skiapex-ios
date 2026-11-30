import CoreLocation
import XCTest
@testable import SkiApex

/// What came with 0.12.0: the effort along the day, from the heart or worked out from the skiing,
/// the medals of the seasons, and the presentation of the app.
final class EffortTests: XCTestCase {
    private func point(_ t: Double, hr: Int? = nil) -> TrackPoint {
        TrackPoint(t: Date(timeIntervalSinceReferenceDate: 800_000_000 + t), lat: 45.9 + t * 0.00001, lon: 7.6, alt: 2000,
                   speed: 5, hAcc: 5, sAcc: 0.5, hr: hr)
    }

    private func beat(_ t: Double, _ bpm: Double) -> Beat {
        Beat(t: Date(timeIntervalSinceReferenceDate: 800_000_000 + t), bpm: bpm)
    }

    func testAPointWithoutTheBeatsIsStillRead() throws {
        let old = try JSONDecoder().decode(TrackPoint.self, from: Data(#"{"t":800000000,"lat":45.9,"lon":7.6,"alt":2000,"speed":5,"hAcc":5,"sAcc":0.5}"#.utf8))
        XCTAssertNil(old.hr)
        let plain = try XCTUnwrap(String(data: JSONEncoder().encode(old), encoding: .utf8))
        XCTAssertFalse(plain.contains("hr"), "a point without the beats is written as before")
        var with = old
        with.hr = 142
        XCTAssertEqual(try JSONDecoder().decode(TrackPoint.self, from: JSONEncoder().encode(with)).hr, 142)
    }

    func testTheBeatsGoToThePointsOfTheirMoment() {
        var points = (0..<300).map { point(Double($0)) }
        // Two readings a minute apart: every point between them has the beats in between.
        // One alone, far from the others: only the points within a few seconds of it.
        let given = Effort.stamp(&points, with: [beat(10, 100), beat(70, 160), beat(250, 120)])
        XCTAssertEqual(points[10].hr, 100)
        XCTAssertEqual(points[40].hr, 130)
        XCTAssertEqual(points[70].hr, 160)
        XCTAssertEqual(points[5].hr, 100, "a few seconds before the first reading")
        XCTAssertNil(points[150].hr, "between two readings three minutes apart nothing is known")
        XCTAssertEqual(points[245].hr, 120)
        XCTAssertEqual(points[258].hr, 120)
        XCTAssertNil(points[270].hr)
        XCTAssertEqual(given, points.filter { $0.hr != nil }.count)
        // A point that has its own keeps it, and a reading that makes no sense is not one.
        var own = [point(0, hr: 90), point(1)]
        XCTAssertEqual(Effort.stamp(&own, with: [beat(0, 150), beat(1, 400)]), 1)
        XCTAssertEqual(own.map(\.hr), [90, 150])
        var none = [point(0)]
        XCTAssertEqual(Effort.stamp(&none, with: []), 0)
    }

    func testTheLevelsOfTheHeart() {
        XCTAssertEqual(Effort.zone(100, top: 200), 0)
        XCTAssertEqual(Effort.zone(120, top: 200), 1)
        XCTAssertEqual(Effort.zone(139, top: 200), 1)
        XCTAssertEqual(Effort.zone(140, top: 200), 2)
        XCTAssertEqual(Effort.zone(160, top: 200), 3)
        XCTAssertEqual(Effort.zone(180, top: 200), 4)
        XCTAssertEqual(Effort.zone(230, top: 200), 4)
        XCTAssertEqual(Effort.range(0, top: 200), "< 120")
        XCTAssertEqual(Effort.range(2, top: 200), "140–159")
        XCTAssertEqual(Effort.range(4, top: 200), "180+")
        XCTAssertEqual(Effort.labels.count, Effort.count)
        XCTAssertEqual(Effort.colors.count, Effort.count)
        XCTAssertEqual(Effort.shares.count, Effort.count)
        // Without a choice in Settings, and with one that makes no sense: 185.
        let kept = UserDefaults.standard.object(forKey: Prefs.heartTop)
        defer { UserDefaults.standard.set(kept, forKey: Prefs.heartTop) }
        UserDefaults.standard.removeObject(forKey: Prefs.heartTop)
        XCTAssertEqual(Effort.top, 185)
        UserDefaults.standard.set(40.0, forKey: Prefs.heartTop)
        XCTAssertEqual(Effort.top, 185)
        UserDefaults.standard.set(172.0, forKey: Prefs.heartTop)
        XCTAssertEqual(Effort.top, 172)
    }

    func testTheEffortOfADayFromTheHeart() throws {
        let points = SkiSim.withPulse(SkiSim.day(laps: 3, start: Date(timeIntervalSinceNow: -4 * 3600), seed: 9))
        let segments = Segmenter.analyze(points).segments
        XCTAssertTrue(Effort.measured(points))
        let reading = Effort.read(points, segments: segments, top: 185)
        XCTAssertTrue(reading.measured)
        XCTAssertEqual(reading.levels.count, points.count)
        XCTAssertEqual(reading.bpm.count, points.count)
        // Harder going down than going up.
        func mean(_ kind: SegmentKind) -> Double {
            var sum = 0.0, n = 0.0
            for seg in segments where seg.kind == kind {
                for i in seg.start...seg.end {
                    sum += Double(reading.levels[i])
                    n += 1
                }
            }
            return n > 0 ? sum / n : 0
        }
        XCTAssertGreaterThan(mean(.run), mean(.lift) + 1)
        // Every second of the day is in one level.
        let seconds = Effort.seconds(points, levels: reading.levels)
        let whole = try XCTUnwrap(points.last).t.timeIntervalSince(points[0].t)
        XCTAssertEqual(seconds.reduce(0, +), whole, accuracy: 2)
        // The hardest stretches: at the highest level of the day, on a run, the hardest first.
        let peaks = Effort.peaks(points, segments: segments, reading: reading)
        XCTAssertFalse(peaks.isEmpty)
        XCTAssertLessThanOrEqual(peaks.count, 3)
        let high = try XCTUnwrap(reading.levels.max())
        for peak in peaks {
            XCTAssertEqual(peak.level, high)
            XCTAssertEqual(peak.kind, .run)
            XCTAssertNotNil(peak.bpm)
            XCTAssertEqual(reading.levels[peak.id], high)
        }
        XCTAssertEqual(peaks.first?.bpm, Int((reading.bpm.max() ?? 0).rounded()))
        XCTAssertEqual(Set(peaks.map(\.number)).count, peaks.count, "one for each run")
        // The day keeps its heart, and the list of the days what it takes to tell of it.
        let day = SkiDay(points: points)
        XCTAssertNotNil(day.heartAvg)
        XCTAssertEqual(day.heartMax, Double(points.compactMap(\.hr).max() ?? 0))
        let note = try XCTUnwrap(day.summary.effort)
        XCTAssertTrue(note.m)
        XCTAssertEqual(note.z.count, Effort.count)
        XCTAssertNotNil(note.b)
        XCTAssertNotNil(note.t)
        let sheet = try XCTUnwrap(EffortSheet(day, top: 185))
        XCTAssertTrue(sheet.measured)
        XCTAssertEqual(sheet.total, whole, accuracy: 2)
        XCTAssertNil(EffortSheet(SkiDay(manual: Date(), duration: 3600, place: "Madesimo", sport: .ski, runs: 4, vertical: 1000,
                                        distance: 5000, maxSpeed: 10)))
    }

    func testTheEffortWorkedOutWithoutTheHeart() throws {
        let points = Segmenter.clean(SkiSim.day(laps: 3, start: Date(timeIntervalSinceNow: -4 * 3600), seed: 9))
        let segments = Segmenter.analyze(points).segments
        XCTAssertFalse(Effort.measured(points))
        let reading = Effort.read(points, segments: segments)
        XCTAssertFalse(reading.measured)
        XCTAssertTrue(reading.bpm.isEmpty)
        XCTAssertEqual(reading.levels.count, points.count)
        XCTAssertTrue(reading.levels.allSatisfy { (0..<Effort.count).contains($0) })
        // On a lift and standing: rest. Going down: more than that somewhere.
        for seg in segments where seg.kind != .run {
            XCTAssertTrue(reading.levels[seg.start...seg.end].allSatisfy { $0 == 0 })
        }
        for seg in segments where seg.kind == .run {
            XCTAssertGreaterThan(reading.levels[seg.start...seg.end].max() ?? 0, 0)
        }
        let peaks = Effort.peaks(points, segments: segments, reading: reading)
        XCTAssertFalse(peaks.isEmpty)
        XCTAssertTrue(peaks.allSatisfy { $0.kind == .run && $0.bpm == nil })
        XCTAssertEqual(SkiDay(points: points).summary.effort?.m, false)
        XCTAssertNil(SkiDay(points: points).heartAvg)
        // A few beats only (a watch on the wrist that reads them every few minutes) are not the day's.
        var sparse = points
        for i in stride(from: 0, to: sparse.count, by: 300) { sparse[i].hr = 110 }
        XCTAssertFalse(Effort.read(sparse, segments: segments).measured)
    }

    func testTheLineOfADayInTheColorsOfItsEffort() throws {
        let points = SkiSim.withPulse(SkiSim.day(laps: 2, start: Date(timeIntervalSinceNow: -3 * 3600), seed: 4))
        let segments = Segmenter.analyze(points).segments
        let tracks = Effort.tracks(points: points, segments: segments, top: 185)
        XCTAssertGreaterThan(tracks.count, segments.count, "a stretch is cut where its level changes")
        XCTAssertTrue(tracks.allSatisfy { $0.effort != nil && $0.coordinates.count > 1 })
        XCTAssertEqual(Set(tracks.map(\.id)).count, tracks.count)
        // The pieces of one run follow each other with no hole: each begins where the one before ends.
        let run = try XCTUnwrap(segments.first { $0.kind == .run })
        let pieces = tracks.filter { $0.kind == .run && $0.number == run.number }
        XCTAssertGreaterThan(pieces.count, 1)
        for (a, b) in zip(pieces, pieces.dropFirst()) {
            XCTAssertEqual(a.coordinates.last?.latitude, b.coordinates.first?.latitude)
            XCTAssertEqual(a.coordinates.last?.longitude, b.coordinates.first?.longitude)
        }
        XCTAssertEqual(pieces.first?.coordinates.first?.latitude, points[run.start].lat)
        XCTAssertEqual(pieces.last?.coordinates.last?.latitude, points[run.end].lat)
        // As chosen in Settings: the effort, or the pistes.
        let kept = UserDefaults.standard.object(forKey: Prefs.effortTrack)
        defer { UserDefaults.standard.set(kept, forKey: Prefs.effortTrack) }
        UserDefaults.standard.removeObject(forKey: Prefs.effortTrack)
        XCTAssertTrue(Effort.onMap)
        XCTAssertNotNil(Effort.lines(points: points, segments: segments).first?.effort)
        UserDefaults.standard.set(false, forKey: Prefs.effortTrack)
        XCTAssertNil(Effort.lines(points: points, segments: segments).first?.effort)
        XCTAssertLessThanOrEqual(Effort.lines(points: points, segments: segments).count, segments.count)
        // The day under way draws them, and knows what they are from.
        UserDefaults.standard.set(true, forKey: Prefs.effortTrack)
        let recorder = Recorder.preview(points)
        XCTAssertTrue(recorder.effortMeasured)
        XCTAssertNotNil(recorder.tracks.first?.effort)
        XCTAssertFalse(Recorder.preview(Segmenter.clean(SkiSim.day(laps: 2, seed: 4))).effortMeasured)
    }

    func testTheHeartHeardWhileADayIsRecorded() {
        let points = Segmenter.clean(SkiSim.day(laps: 1, start: Date(timeIntervalSinceNow: -1500), seed: 2))
        let recorder = Recorder.preview(points)
        XCTAssertNil(recorder.heart)
        let last = points[points.count - 1].t
        let beats = stride(from: 0.0, to: 600, by: 5).map { Beat(t: last.addingTimeInterval(-$0), bpm: 150) }
        recorder.take(beats)
        // The same ones said again after a pause count once.
        recorder.take(beats)
        recorder.refresh()
        let stamped = recorder.stop()
        XCTAssertGreaterThan(stamped.filter { $0.hr == 150 }.count, 500)
        XCTAssertLessThan(stamped.filter { $0.hr != nil }.count, points.count)
    }

    private func summary(_ start: Date, place: String?, vertical: Double, runs: Int, distance: Double, speed: Double) -> DaySummary {
        var stats = DayStats()
        stats.vertical = vertical
        stats.runs = runs
        stats.runDistance = distance
        stats.maxSpeed = speed
        return DaySummary(id: UUID(), start: start, end: start.addingTimeInterval(6 * 3600), place: place, stats: stats, sport: .ski,
                          resort: nil, lat: nil, lon: nil, manual: nil)
    }

    func testTheMedalsOfASeason() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Rome")!
        func date(_ year: Int, _ month: Int, _ day: Int, hour: Int = 9) -> Date {
            calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour))!
        }
        // Six days this winter (two recordings on one of them), in two places; one day the winter before.
        var days: [DaySummary] = []
        for d in 1...5 {
            days.append(summary(date(2027, 1, d), place: d < 4 ? "Cervinia" : "Livigno", vertical: 3200, runs: 10, distance: 15_000, speed: 17))
        }
        days.append(summary(date(2027, 1, 5, hour: 14), place: "livigno", vertical: 800, runs: 2, distance: 4000, speed: 12))
        days.append(summary(date(2026, 2, 10), place: "Courmayeur", vertical: 6100, runs: 20, distance: 30_000, speed: 23))
        let now = Medals.standings(Season(year: 2026), days: days, calendar: calendar)
        XCTAssertEqual(now.count, Medals.Kind.allCases.count)
        func level(_ kind: Medals.Kind) -> Int { now.first { $0.kind == kind }?.level ?? -1 }
        XCTAssertEqual(now.first { $0.kind == .days }?.value, 5, "two recordings of one day are one day")
        XCTAssertEqual(level(.days), 1)
        XCTAssertEqual(level(.vertical), 1)      // 16.800 m
        XCTAssertEqual(level(.distance), 1)      // 79 km
        XCTAssertEqual(level(.runs), 1)          // 52
        XCTAssertEqual(level(.speed), 1)         // 61 km/h
        XCTAssertEqual(level(.dayVertical), 1)   // 3.200 m
        XCTAssertEqual(level(.places), 1)        // Cervinia, Livigno
        // What the next one takes, and how far along.
        let daysNow = try XCTUnwrap(now.first { $0.kind == .days })
        XCTAssertEqual(daysNow.next, 12)
        XCTAssertEqual(daysNow.progress, 5.0 / 12, accuracy: 0.001)
        // The winter before: one day, but a full and fast one.
        let before = Medals.standings(Season(year: 2025), days: days, calendar: calendar)
        XCTAssertEqual(before.first { $0.kind == .days }?.level, 0)
        XCTAssertNil(before.first { $0.kind == .days }?.medal)
        XCTAssertEqual(before.first { $0.kind == .dayVertical }?.level, 2)
        XCTAssertEqual(before.first { $0.kind == .speed }?.level, 2)
        // Exactly what it takes is enough; the gold has nothing after it.
        let gold = Medals.standings(Season(year: 2026), days: [summary(date(2027, 2, 1), place: "Cervinia", vertical: 9000, runs: 3,
                                                                         distance: 1000, speed: 100 / 3.6)], calendar: calendar)
        XCTAssertEqual(gold.first { $0.kind == .speed }?.level, 3)
        XCTAssertEqual(gold.first { $0.kind == .dayVertical }?.level, 3)
        XCTAssertNil(gold.first { $0.kind == .speed }?.next)
        XCTAssertEqual(gold.first { $0.kind == .speed }?.progress, 1)
        // All of them, the newest season first.
        let all = Medals.all(days, calendar: calendar)
        XCTAssertEqual(all.count, 9)
        XCTAssertEqual(all.first?.s, 2026)
        XCTAssertEqual(all.last?.s, 2025)
        let tally = Medals.tally(all)
        XCTAssertEqual([tally.gold, tally.silver, tally.bronze], [0, 2, 7])
        let shelves = Medals.bySeason(all + [Medal(k: "made-up", s: 2030, l: 3)])
        XCTAssertEqual(shelves.map(\.season), [2026, 2025], "a medal this version does not know is not shown")
        XCTAssertEqual(shelves.first?.medals.map(\.k), Medals.Kind.allCases.map(\.rawValue))
        XCTAssertTrue(Medals.all([]).isEmpty)
        // As it travels: three short names.
        let sent = try XCTUnwrap(String(data: JSONEncoder().encode(Medal(k: "days", s: 2026, l: 3)), encoding: .utf8))
        XCTAssertTrue(sent.contains("\"k\":\"days\"") && sent.contains("\"s\":2026") && sent.contains("\"l\":3"))
    }

    func testAFriendWithTheirMedals() throws {
        let old = try JSONDecoder().decode(Friend.self, from: Data(#"{"id":"b","name":"Luca","photo":0}"#.utf8))
        XCTAssertNil(old.medals)
        XCTAssertNil(old.since)
        let new = try JSONDecoder().decode(Friend.self, from: Data(#"{"id":"b","name":"Luca","photo":0,"since":1800000000000,"medals":[{"k":"days","s":2026,"l":3},{"k":"speed","s":2025,"l":1}]}"#.utf8))
        XCTAssertEqual(new.medals?.count, 2)
        XCTAssertEqual(new.medals?.first?.kind, .days)
        XCTAssertEqual(new.since, 1_800_000_000_000)
        XCTAssertEqual(Medals.levelName(3), "Oro")
        XCTAssertEqual(Medals.levelName(9), "Oro")
        XCTAssertEqual(Season(year: 2026).label, "2026/27")
        XCTAssertFalse(Medals.demo(1).isEmpty)
    }

    func testThePresentationIsShownOnce() {
        let kept = UserDefaults.standard.object(forKey: Prefs.welcomed)
        defer { UserDefaults.standard.set(kept, forKey: Prefs.welcomed) }
        UserDefaults.standard.removeObject(forKey: Prefs.welcomed)
        XCTAssertTrue(Welcome.due)
        Welcome.seen()
        XCTAssertFalse(Welcome.due)
        // A presentation that asks more than the one seen is shown again.
        UserDefaults.standard.set(Welcome.version - 1, forKey: Prefs.welcomed)
        XCTAssertTrue(Welcome.due)
        XCTAssertEqual(Welcome.firstPage, 0)
    }
}
