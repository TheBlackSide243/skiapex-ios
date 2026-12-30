import XCTest
@testable import SkiApex

/// The skis and the boards: what was skied on each, and when the wax and the edges are due.
final class GearTests: XCTestCase {
    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Rome") ?? .current
        return calendar
    }()

    private func date(_ day: Int, hour: Int = 9) -> Date {
        calendar.date(from: DateComponents(year: 2027, month: 1, day: day, hour: hour)) ?? Date()
    }

    /// A day of January written by hand, with what it was skied on.
    private func day(_ number: Int, hour: Int = 9, on gear: UUID?, sport: Sport = .ski) -> SkiDay {
        var day = SkiDay(manual: date(number, hour: hour), duration: 3 * 3600, place: nil, sport: sport, runs: 10, vertical: 4000,
                         distance: 20_000, maxSpeed: 0)
        day.gear = gear
        return day
    }

    private func folder() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    }

    func testWhatWasSkiedOnAPairOfSkis() {
        let skis = UUID(), board = UUID()
        let days = [day(10, on: skis), day(10, hour: 14, on: skis), day(12, on: skis), day(13, on: board), day(14, on: nil)].map(\.summary)
        let use = Gears.use(of: skis, in: days, calendar: calendar)
        XCTAssertEqual(use.days, 2, "two recordings of one day are one day on the snow")
        XCTAssertEqual(use.runs, 30)
        XCTAssertEqual(use.vertical, 12_000)
        XCTAssertEqual(use.distance, 60_000)
        XCTAssertEqual(use.last, date(12))
        XCTAssertEqual(Gears.use(of: board, in: days, calendar: calendar).days, 1)
        XCTAssertEqual(Gears.use(of: UUID(), in: days, calendar: calendar), GearUse())
    }

    func testTheDaysAreCountedFromWhenTheWaxWasDone() {
        var skis = GearItem(name: "Redster", sport: .ski, daysBefore: 2, waxEvery: 5)
        let days = [day(10, on: skis.id), day(11, on: skis.id), day(12, on: skis.id), day(13, on: skis.id)].map(\.summary)
        // Never waxed, as far as the app knows: every day counts, with the ones from before it.
        XCTAssertEqual(Gears.since(.wax, on: skis, in: days, calendar: calendar), 6)
        XCTAssertEqual(Gears.left(.wax, on: skis, in: days, calendar: calendar), -1)
        XCTAssertNil(Gears.left(.edges, on: skis, in: days, calendar: calendar), "not reminded of the edges")

        // Waxed on the evening of the 11th: the 12th and the 13th are the days since.
        skis.mark(.wax, at: date(11, hour: 19))
        XCTAssertEqual(Gears.since(.wax, on: skis, in: days, calendar: calendar), 2)
        XCTAssertEqual(Gears.left(.wax, on: skis, in: days, calendar: calendar), 3)

        // Waxed in the morning before skiing: that day counts.
        skis.mark(.wax, at: date(13, hour: 7))
        XCTAssertEqual(Gears.since(.wax, on: skis, in: days, calendar: calendar), 1)

        skis.remind(.wax, every: nil)
        XCTAssertNil(Gears.left(.wax, on: skis, in: days, calendar: calendar))
    }

    func testWhatIsDueAndWhatBecameDueWithADay() {
        let skis = GearItem(name: "Redster", sport: .ski, waxEvery: 2, edgesEvery: 5)
        var old = GearItem(name: "Hero", sport: .ski, retired: true, waxEvery: 1)
        old.daysBefore = 30
        let first = day(10, on: skis.id), second = day(11, on: skis.id), again = day(11, hour: 14, on: skis.id), third = day(12, on: skis.id)

        XCTAssertTrue(Gears.due([skis, old], days: [first.summary], calendar: calendar).isEmpty, "what is put away asks for nothing")
        let due = Gears.due([skis, old], days: [first, second].map(\.summary), calendar: calendar)
        XCTAssertEqual(due.map(\.care), [.wax])
        XCTAssertEqual(due.first?.since, 2)

        // Said with the day that brought it due, and not with the ones before or after.
        XCTAssertTrue(Gears.fresh(after: first.summary, gear: [skis], days: [first.summary], calendar: calendar).isEmpty)
        XCTAssertEqual(Gears.fresh(after: second.summary, gear: [skis], days: [first, second].map(\.summary), calendar: calendar).map(\.care), [.wax])
        XCTAssertTrue(Gears.fresh(after: again.summary, gear: [skis], days: [first, second, again].map(\.summary), calendar: calendar).isEmpty,
                      "a second recording of the same day says nothing new")
        XCTAssertTrue(Gears.fresh(after: third.summary, gear: [skis], days: [first, second, third].map(\.summary), calendar: calendar).isEmpty)
        // A day on nothing, or on gear that is gone, says nothing.
        XCTAssertTrue(Gears.fresh(after: day(13, on: nil).summary, gear: [skis], days: [first.summary], calendar: calendar).isEmpty)
        XCTAssertTrue(Gears.fresh(after: day(13, on: UUID()).summary, gear: [skis], days: [first.summary], calendar: calendar).isEmpty)
    }

    func testTheGearOfANewDay() {
        let skis = GearItem(name: "Redster", sport: .ski)
        let board = GearItem(name: "Custom", sport: .snowboard)
        XCTAssertEqual(Gears.pick(for: .ski, in: [skis, board])?.id, skis.id, "the only one of its sport")
        XCTAssertNil(Gears.pick(for: .sled, in: [skis, board]))

        var powder = GearItem(name: "Bent", sport: .ski)
        XCTAssertNil(Gears.pick(for: .ski, in: [skis, powder]), "two, and none chosen")
        powder.main = true
        XCTAssertEqual(Gears.pick(for: .ski, in: [skis, powder])?.id, powder.id)
        powder.retired = true
        XCTAssertEqual(Gears.pick(for: .ski, in: [skis, powder])?.id, skis.id, "what is put away takes no new days")
    }

    func testTheLibraryKeepsTheGear() throws {
        let dir = folder()
        let library = Library(directory: dir)
        var skis = GearItem(name: "  Redster  ", sport: .ski)
        library.saveGear(skis)
        XCTAssertEqual(library.gear.first?.name, "Redster")
        XCTAssertEqual(library.gear.first?.main, true, "the first of its sport is the main one")

        var powder = GearItem(name: "Bent", sport: .ski)
        library.saveGear(powder)
        XCTAssertNil(library.gear.last?.main)
        powder.main = true
        library.saveGear(powder)
        XCTAssertEqual(library.gear.filter { $0.main == true }.map(\.id), [powder.id], "one main for each sport")
        let board = GearItem(name: "Custom", sport: .snowboard)
        library.saveGear(board)
        XCTAssertEqual(library.gear.filter { $0.main == true }.count, 2)

        // Put away: it is no more the main one.
        powder.retired = true
        library.saveGear(powder)
        XCTAssertNil(library.gear.first { $0.id == powder.id }?.main)

        library.markCare(.edges, on: skis.id, at: date(12))
        skis = try XCTUnwrap(library.gear.first { $0.id == skis.id })
        XCTAssertEqual(skis.edgesDone, date(12))

        // A day goes on a pair of skis, and comes off it.
        let one = day(10, on: nil)
        try library.save(one)
        library.setGear(one.id, to: skis.id)
        XCTAssertEqual(library.days.first?.gear, skis.id)
        XCTAssertEqual(library.day(one.id)?.gear, skis.id)
        library.setGear(one.id, to: nil)
        XCTAssertNil(library.days.first?.gear)

        // Read again from the disk as it was written.
        let again = Library(directory: dir)
        XCTAssertEqual(again.gear.map(\.id), library.gear.map(\.id))
        XCTAssertEqual(again.gear.map(\.name), ["Redster", "Bent", "Custom"])
        XCTAssertEqual(again.gear.first?.edgesDone, date(12))
        XCTAssertEqual(again.gear.last?.main, true)
        library.deleteGear(board.id)
        XCTAssertEqual(Library(directory: dir).gear.map(\.id), [skis.id, powder.id])
    }

    func testTheBackupCarriesTheGear() throws {
        let here = Library(directory: folder())
        let skis = GearItem(name: "Redster", sport: .ski, waxEvery: 5)
        here.saveGear(skis)
        try here.save(day(10, on: skis.id))
        let zip = try here.exportBackup()

        let there = Library(directory: folder())
        let own = GearItem(name: "Hero", sport: .ski)
        there.saveGear(own)
        XCTAssertEqual(try there.restore(from: zip), 1, "the gear is not counted among the days")
        XCTAssertEqual(there.gear.map(\.name), ["Hero", "Redster"])
        XCTAssertEqual(there.gear.filter { $0.main == true }.map(\.id), [own.id], "the main one there stays the main one")
        XCTAssertEqual(there.days.first?.gear, skis.id)
        XCTAssertEqual(try there.restore(from: zip), 0)
        XCTAssertEqual(there.gear.count, 2, "nothing twice")
    }

    func testADayWithoutGearIsReadAsBefore() throws {
        // A day and a row of the index written before 0.14.0 have no gear in them.
        let old = day(10, on: nil)
        let data = try JSONEncoder().encode(old)
        XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("\"gear\""))
        XCTAssertNil(try JSONDecoder().decode(SkiDay.self, from: data).gear)
        let row = try JSONEncoder().encode(old.summary)
        XCTAssertNil(try JSONDecoder().decode(DaySummary.self, from: row).gear)
    }
}
