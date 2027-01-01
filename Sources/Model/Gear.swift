import Foundation
import UserNotifications

/// A pair of skis, a board, a sled: what the days are skied on. Each one has the kilometers done
/// on it, and says when it is time for the wax and for the edges.
struct GearItem: Codable, Identifiable, Hashable {
    var id = UUID()
    var name: String
    var sport: Sport
    /// A few words of its own: the length, the bindings.
    var note: String?
    /// The one the new days of its sport are put on.
    var main: Bool?
    /// Put away: no new days on it and no reminders. Its numbers stay.
    var retired: Bool?
    /// Days skied on it before the app knew it.
    var daysBefore: Int?
    /// Wax every so many days on the snow. nil: not reminded.
    var waxEvery: Int?
    /// When it was last waxed. nil: never, as far as the app knows.
    var waxDone: Date?
    /// The same for the edges.
    var edgesEvery: Int?
    var edgesDone: Date?
    var added = Date()

    func every(_ care: Care) -> Int? { care == .wax ? waxEvery : edgesEvery }
    func done(_ care: Care) -> Date? { care == .wax ? waxDone : edgesDone }

    /// Reminded every so many days, or not at all with nil.
    mutating func remind(_ care: Care, every days: Int?) {
        switch care {
        case .wax: waxEvery = days
        case .edges: edgesEvery = days
        }
    }

    /// Done now: the count of its days starts again.
    mutating func mark(_ care: Care, at date: Date? = Date()) {
        switch care {
        case .wax: waxDone = date
        case .edges: edgesDone = date
        }
    }
}

/// What a pair of skis asks for now and then.
enum Care: String, CaseIterable, Identifiable {
    case wax, edges

    var id: String { rawValue }

    var label: String {
        switch self {
        case .wax: "Sciolina"
        case .edges: "Lamine"
        }
    }

    var symbol: String {
        switch self {
        case .wax: "drop.fill"
        case .edges: "ruler"
        }
    }

    /// The days between two, when the reminder is turned on.
    var usual: Int {
        switch self {
        case .wax: 5
        case .edges: 10
        }
    }
}

/// What was skied on one piece of gear.
struct GearUse: Hashable {
    /// Days on the snow: two recordings of the same day count once.
    var days = 0
    var runs = 0
    /// Meters down.
    var vertical = 0.0
    /// Meters skied.
    var distance = 0.0
    var last: Date?
}

/// One thing to do on one piece of gear: it is time.
struct CareDue: Identifiable, Hashable {
    let item: GearItem
    let care: Care
    /// Days on the snow since it was last done.
    let since: Int

    var id: String { "\(item.id.uuidString)-\(care.rawValue)" }
}

/// The numbers of the gear, worked out from the days: nothing is kept twice.
enum Gears {
    /// Days on the snow among some days: the calendar days, not the recordings.
    static func snowDays(_ days: [DaySummary], calendar: Calendar = .current) -> Int {
        Set(days.map { calendar.startOfDay(for: $0.start) }).count
    }

    static func use(of id: UUID, in days: [DaySummary], calendar: Calendar = .current) -> GearUse {
        let mine = days.filter { $0.gear == id }
        var out = GearUse()
        out.days = snowDays(mine, calendar: calendar)
        for day in mine {
            out.runs += day.stats.runs
            out.vertical += day.stats.vertical
            out.distance += day.stats.runDistance
        }
        out.last = mine.map(\.start).max()
        return out
    }

    /// Days on the snow since a care was last done. Never done: all of them, with the ones
    /// from before the app.
    static func since(_ care: Care, on item: GearItem, in days: [DaySummary], calendar: Calendar = .current) -> Int {
        let mine = days.filter { $0.gear == item.id }
        guard let done = item.done(care) else { return snowDays(mine, calendar: calendar) + max(0, item.daysBefore ?? 0) }
        return snowDays(mine.filter { $0.start > done }, calendar: calendar)
    }

    /// Days left before a care is due: at 0 or less it is time. nil when it is not reminded.
    static func left(_ care: Care, on item: GearItem, in days: [DaySummary], calendar: Calendar = .current) -> Int? {
        guard let every = item.every(care), every > 0 else { return nil }
        return every - since(care, on: item, in: days, calendar: calendar)
    }

    /// What it is time for, over the gear in use.
    static func due(_ gear: [GearItem], days: [DaySummary], calendar: Calendar = .current) -> [CareDue] {
        var out: [CareDue] = []
        for item in gear where item.retired != true {
            for care in Care.allCases {
                guard let remaining = left(care, on: item, in: days, calendar: calendar), remaining <= 0 else { continue }
                out.append(CareDue(item: item, care: care, since: since(care, on: item, in: days, calendar: calendar)))
            }
        }
        return out
    }

    /// What became due with one day, and was not before it: to say it once.
    static func fresh(after day: DaySummary, gear: [GearItem], days: [DaySummary], calendar: Calendar = .current) -> [CareDue] {
        guard let id = day.gear, let item = gear.first(where: { $0.id == id }), item.retired != true else { return [] }
        let before = days.filter { $0.id != day.id }
        return Care.allCases.compactMap { care in
            guard let now = left(care, on: item, in: days, calendar: calendar), now <= 0,
                  let was = left(care, on: item, in: before, calendar: calendar), was > 0 else { return nil }
            return CareDue(item: item, care: care, since: since(care, on: item, in: days, calendar: calendar))
        }
    }

    /// The gear a new day of a sport is put on: the one said to be the main one, or the only
    /// one there is for that sport. None when there are several and none was chosen.
    static func pick(for sport: Sport, in gear: [GearItem]) -> GearItem? {
        let fit = gear.filter { $0.sport == sport && $0.retired != true }
        return fit.first { $0.main == true } ?? (fit.count == 1 ? fit[0] : nil)
    }

    /// "1 giornata", "6 giornate".
    static func daysText(_ n: Int) -> String {
        n == 1 ? String(localized: "1 giornata") : String(localized: "\(n) giornate")
    }

    /// A notification for what a day just saved brought due, where notifications are allowed.
    static func tell(after day: DaySummary, in library: Library) {
        guard !Demo.isOn else { return }
        for due in fresh(after: day, gear: library.gear, days: library.days) {
            let content = UNMutableNotificationContent()
            switch due.care {
            case .wax: content.title = String(localized: "È ora della sciolina")
            case .edges: content.title = String(localized: "È ora delle lamine")
            }
            // Never said done: the days are all the ones it was out, not the ones since a last time.
            content.body = due.item.done(due.care) == nil
                ? String(localized: "\(due.item.name): \(daysText(due.since)) sulla neve.")
                : String(localized: "\(due.item.name): \(daysText(due.since)) sulla neve dall'ultima volta.")
            content.sound = .default
            UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "gear-\(due.id)", content: content, trigger: nil))
        }
    }

    /// For the screenshots: two pairs of skis and a board, with the days of the demo on them.
    /// Named by what they are for, not by who makes them: the pictures go on the App Store.
    static func demo(for days: [DaySummary]) -> [GearItem] {
        let old = Date().addingTimeInterval(-60 * 86_400)
        return [
            GearItem(name: "Slalom 165", sport: .ski, note: "165 cm", main: true, daysBefore: 4, waxEvery: 5, edgesEvery: 10,
                     edgesDone: days.last.map { $0.start.addingTimeInterval(-86_400) }, added: old),
            GearItem(name: "Freestyle 158", sport: .snowboard, note: "158 cm", main: true, waxEvery: 4,
                     waxDone: days.first.map { $0.start.addingTimeInterval(-20 * 86_400) }, added: old),
            GearItem(name: "Carving 170", sport: .ski, retired: true, daysBefore: 38, added: old.addingTimeInterval(-700 * 86_400)),
        ]
    }
}
