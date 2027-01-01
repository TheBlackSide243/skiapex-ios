import XCTest
@testable import SkiApex

/// The heart rate comes from Apple Health and stays out of iCloud: a day goes there without it,
/// keeps it on the iPhone that has it, and what was in iCloud with it is cleaned.
final class HeartCloudTests: XCTestCase {
    private let fm = FileManager.default

    private func folders() throws -> (local: URL, cloud: URL, root: URL) {
        let root = fm.temporaryDirectory.appendingPathComponent("skiapex-heart-\(UUID().uuidString)", isDirectory: true)
        let local = root.appendingPathComponent("qui", isDirectory: true), cloud = root.appendingPathComponent("icloud", isDirectory: true)
        try fm.createDirectory(at: local, withIntermediateDirectories: true)
        try fm.createDirectory(at: cloud, withIntermediateDirectories: true)
        return (local, cloud, root)
    }

    private func file(_ dir: URL, _ id: UUID) -> URL { dir.appendingPathComponent("\(id.uuidString).json") }

    private func text(_ data: Data) -> String { String(decoding: data, as: UTF8.self) }

    /// A day with a beat on every point, as one recorded with an Apple Watch on the wrist.
    private func day(seed: UInt64 = 11) -> SkiDay {
        var points = SkiSim.day(laps: 2, seed: seed, lat0: 46.53, lon0: 10.14)
        for i in points.indices { points[i].hr = 95 + i % 60 }
        var day = SkiDay(points: points)
        day.place = "Livigno"
        return day
    }

    private func read(_ url: URL) throws -> SkiDay { try JSONDecoder().decode(SkiDay.self, from: Data(contentsOf: url)) }

    /// The names are cut out of the text with their numbers and their commas: what is left is
    /// the same text, and a text that only talks of them is not touched.
    func testTheBeatsAreCutOutOfTheTextAndNothingElse() throws {
        let cases: [(String, String)] = [
            (#"{"a":1,"hr":2,"b":3}"#, #"{"a":1,"b":3}"#),
            (#"{"hr":2,"b":3}"#, #"{"b":3}"#),
            (#"{"hr":2}"#, "{}"),
            (#"{"a":1,"hr":2}"#, #"{"a":1}"#),
            (#"{"heartAvg":2.5,"heartMax":3}"#, "{}"),
            (#"{"a":1,"heartAvg":2.5,"heartMax":3,"b":4}"#, #"{"a":1,"b":4}"#),
            (#"{"points":[{"t":1,"hr":70},{"hr":71,"t":2},{"t":3}],"heartAvg":70.5}"#, #"{"points":[{"t":1},{"t":2},{"t":3}]}"#),
            (#"{"place":"\"hr\":12","unit":"hr","hr2":5,"lat":46.530000000000001}"#, #"{"place":"\"hr\":12","unit":"hr","hr2":5,"lat":46.530000000000001}"#),
            (#"{"a" : 1 , "hr" : 2 , "b" : 3}"#, #"{"a" : 1  , "b" : 3}"#),
            (#"{"hr":null,"a":1}"#, #"{"a":1}"#),
            (#"{"a":-1.5e-7,"hr":120,"s":"x\\"}"#, #"{"a":-1.5e-7,"s":"x\\"}"#),
        ]
        for (before, after) in cases {
            let out = try XCTUnwrap(HeartOut.without(Data(before.utf8)), before)
            XCTAssertEqual(text(out), after, before)
        }
        // What is not a day and has none of the names goes through as it is.
        XCTAssertEqual(HeartOut.without(Data("a1".utf8)), Data("a1".utf8))
        // One of the names with something that is not a number: out of what the text says.
        let odd = try XCTUnwrap(HeartOut.without(Data(#"{"hr":"fast","a":[{"heartMax":{"x":1}},2]}"#.utf8)))
        XCTAssertFalse(HeartOut.isIn(odd))
        let said = try XCTUnwrap(JSONSerialization.jsonObject(with: odd) as? [String: Any])
        XCTAssertEqual(Array(said.keys), ["a"])
        let list = try XCTUnwrap(said["a"] as? [Any])
        XCTAssertEqual(list.count, 2)
        XCTAssertEqual((list.first as? [String: Any])?.count, 0)
        // The names in a text that cannot be read: it does not go anywhere.
        XCTAssertNil(HeartOut.without(Data(#"{"hr":12"#.utf8)))
    }

    /// A day goes up without its heart rate, with everything else as it was, and this iPhone
    /// keeps it.
    func testADayGoesToICloudWithoutItsHeartRate() throws {
        let (local, cloud, root) = try folders()
        defer { try? fm.removeItem(at: root) }
        let library = Library(directory: local)
        let saved = day()
        XCTAssertNotNil(saved.heartAvg)
        XCTAssertGreaterThan(saved.points.count, 100)
        try library.save(saved)

        let out = try CloudCopy.level(local: local, cloud: cloud) { _ in true }
        XCTAssertEqual(out, CloudCopy.Outcome(up: 1, inCloud: 1))
        let there = try Data(contentsOf: file(cloud, saved.id))
        XCTAssertFalse(HeartOut.isIn(there), "the heart rate went to iCloud")
        let copy = try read(file(cloud, saved.id))
        XCTAssertNil(copy.heartAvg)
        XCTAssertNil(copy.heartMax)
        XCTAssertTrue(copy.points.allSatisfy { $0.hr == nil })
        XCTAssertEqual(copy.points.count, saved.points.count)
        XCTAssertEqual(copy.points.last?.t, saved.points.last?.t)
        XCTAssertEqual(copy.points.last?.lat, saved.points.last?.lat)
        XCTAssertEqual(copy.stats.runs, saved.stats.runs)
        XCTAssertEqual(copy.place, "Livigno")
        // The rest of the text is the same to the letter: only shorter.
        let here = try Data(contentsOf: file(local, saved.id))
        XCTAssertLessThan(there.count, here.count)
        XCTAssertEqual(HeartOut.cutting(here), there)
        // Here it is all there still, and nothing more moves.
        let mine = try XCTUnwrap(library.day(saved.id))
        XCTAssertEqual(mine.heartAvg, saved.heartAvg)
        XCTAssertEqual(mine.points.compactMap(\.hr).count, saved.points.count)
        XCTAssertEqual(try CloudCopy.level(local: local, cloud: cloud, cleaning: true) { _ in true }, CloudCopy.Outcome(inCloud: 1))
    }

    /// A day changed on another iPhone comes down as it is there, and the beats this iPhone
    /// had of it stay with it. Changed here after, it goes up again without them.
    func testADayChangedElsewhereKeepsTheHeartRateOfThisIPhone() throws {
        let (local, cloud, root) = try folders()
        defer { try? fm.removeItem(at: root) }
        let library = Library(directory: local)
        let saved = day()
        try library.save(saved)
        _ = try CloudCopy.level(local: local, cloud: cloud) { _ in true }

        // The other iPhone, which has the day without the beats, gives it another name.
        var other = try read(file(cloud, saved.id))
        other.place = "Bormio"
        try JSONEncoder().encode(other).write(to: file(cloud, saved.id))
        try fm.setAttributes([.modificationDate: Date(timeIntervalSinceNow: 600)], ofItemAtPath: file(cloud, saved.id).path)

        let out = try CloudCopy.level(local: local, cloud: cloud) { _ in true }
        XCTAssertEqual(out, CloudCopy.Outcome(down: 1, inCloud: 1))
        library.reload()
        let mine = try XCTUnwrap(library.day(saved.id))
        XCTAssertEqual(mine.place, "Bormio")
        XCTAssertEqual(mine.heartAvg, saved.heartAvg)
        XCTAssertEqual(mine.heartMax, saved.heartMax)
        XCTAssertEqual(mine.points.map(\.hr), saved.points.map(\.hr))
        XCTAssertEqual(mine.points.map(\.t), saved.points.map(\.t))
        XCTAssertEqual(mine.points.map(\.lat), saved.points.map(\.lat))
        XCTAssertFalse(HeartOut.isIn(try Data(contentsOf: file(cloud, saved.id))))
        XCTAssertEqual(try CloudCopy.level(local: local, cloud: cloud) { _ in true }, CloudCopy.Outcome(inCloud: 1))

        // Saved here again: up it goes, without.
        var again = mine
        again.place = "Santa Caterina"
        try library.save(again)
        try fm.setAttributes([.modificationDate: Date(timeIntervalSinceNow: 1200)], ofItemAtPath: file(local, saved.id).path)
        XCTAssertEqual(try CloudCopy.level(local: local, cloud: cloud) { _ in true }, CloudCopy.Outcome(up: 1, inCloud: 1))
        XCTAssertFalse(HeartOut.isIn(try Data(contentsOf: file(cloud, saved.id))))
        XCTAssertEqual(try read(file(cloud, saved.id)).place, "Santa Caterina")
    }

    /// What the versions before 1.0.0 put in iCloud had the heart rate: read once, it loses it,
    /// and the days stay the same on both sides.
    func testWhatWasInICloudWithTheHeartRateIsCleaned() throws {
        let (local, cloud, root) = try folders()
        defer { try? fm.removeItem(at: root) }
        let library = Library(directory: local)
        let first = day(seed: 3), second = day(seed: 5)
        let then = Date(timeIntervalSinceNow: -7200)
        for one in [first, second] {
            try library.save(one)
            // As 0.14.0 copied it: the file as it is, with its date.
            try fm.copyItem(at: file(local, one.id), to: file(cloud, one.id))
            for dir in [local, cloud] { try fm.setAttributes([.modificationDate: then], ofItemAtPath: file(dir, one.id).path) }
        }
        XCTAssertTrue(HeartOut.isIn(try Data(contentsOf: file(cloud, first.id))))

        // An ordinary pass does not open what is the same on both sides.
        XCTAssertEqual(try CloudCopy.level(local: local, cloud: cloud) { _ in true }, CloudCopy.Outcome(inCloud: 2))
        // The one that reads everything waits for what iCloud has not given yet…
        var out = try CloudCopy.level(local: local, cloud: cloud, cleaning: true) { $0.lastPathComponent != "\(second.id.uuidString).json" }
        XCTAssertEqual(out, CloudCopy.Outcome(inCloud: 2, cleaned: 1, unread: 1))
        // …and then has done.
        out = try CloudCopy.level(local: local, cloud: cloud, cleaning: true) { _ in true }
        XCTAssertEqual(out, CloudCopy.Outcome(inCloud: 2, cleaned: 1))
        for one in [first, second] {
            XCTAssertFalse(HeartOut.isIn(try Data(contentsOf: file(cloud, one.id))))
            XCTAssertEqual(try read(file(cloud, one.id)).points.count, one.points.count)
            XCTAssertEqual(try XCTUnwrap(library.day(one.id)).heartAvg, one.heartAvg)
        }
        XCTAssertEqual(try CloudCopy.level(local: local, cloud: cloud, cleaning: true) { _ in true }, CloudCopy.Outcome(inCloud: 2))
        XCTAssertFalse(out.changedHere)
    }

    /// A day that an older version of the app put in iCloud from another iPhone comes down with
    /// its beats, and iCloud loses them.
    func testADayFromAnOlderVersionComesDownAndIsCleanedThere() throws {
        let (local, cloud, root) = try folders()
        defer { try? fm.removeItem(at: root) }
        let library = Library(directory: local)
        let theirs = day(seed: 9)
        try JSONEncoder().encode(theirs).write(to: file(cloud, theirs.id))
        let then = Date(timeIntervalSinceNow: -3600)
        try fm.setAttributes([.modificationDate: then], ofItemAtPath: file(cloud, theirs.id).path)

        let out = try CloudCopy.level(local: local, cloud: cloud) { _ in true }
        XCTAssertEqual(out, CloudCopy.Outcome(down: 1, inCloud: 1, cleaned: 1))
        library.reload()
        XCTAssertEqual(try XCTUnwrap(library.day(theirs.id)).heartAvg, theirs.heartAvg)
        XCTAssertFalse(HeartOut.isIn(try Data(contentsOf: file(cloud, theirs.id))))
        XCTAssertEqual(try CloudCopy.level(local: local, cloud: cloud) { _ in true }, CloudCopy.Outcome(inCloud: 1))
    }

    /// A file with the names in it that cannot be read is not a day any more: it stays here.
    func testWhatCannotBeReadDoesNotGoUp() throws {
        let (local, cloud, root) = try folders()
        defer { try? fm.removeItem(at: root) }
        let broken = UUID()
        try Data(#"{"points":[{"t":1,"hr":70"#.utf8).write(to: file(local, broken))
        XCTAssertEqual(try CloudCopy.level(local: local, cloud: cloud) { _ in true }, CloudCopy.Outcome())
        XCTAssertFalse(fm.fileExists(atPath: file(cloud, broken).path))
    }
}
