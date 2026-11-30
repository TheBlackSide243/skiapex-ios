import Foundation

/// A medal of a season: bronze, silver or gold for how much of something a winter held. Short
/// names, for they travel to the server, where friends read them.
struct Medal: Codable, Hashable, Identifiable {
    /// What it is for (`Medals.Kind.rawValue`).
    var k: String
    /// The year the season began in.
    var s: Int
    /// 1 bronze, 2 silver, 3 gold.
    var l: Int

    var id: String { "\(k)-\(s)" }
    var kind: Medals.Kind? { Medals.Kind(rawValue: k) }
}

/// The medals of the seasons. The trophies are reached once, with all the days of the diary;
/// the medals are won again every winter: seven of them, each bronze, silver or gold.
enum Medals {
    enum Kind: String, CaseIterable, Identifiable {
        case days, vertical, distance, runs, speed, dayVertical, places

        var id: String { rawValue }

        var title: String {
            switch self {
            case .days: "Giornate"
            case .vertical: "Dislivello"
            case .distance: "Chilometri"
            case .runs: "Discese"
            case .speed: "Velocità"
            case .dayVertical: "Giornata piena"
            case .places: "Posti"
            }
        }

        var symbol: String {
            switch self {
            case .days: "calendar"
            case .vertical: "arrow.down.right"
            case .distance: "point.topleft.down.to.point.bottomright.curvepath"
            case .runs: "figure.skiing.downhill"
            case .speed: "speedometer"
            case .dayVertical: "mountain.2.fill"
            case .places: "map.fill"
            }
        }

        /// What it takes for bronze, silver and gold: days, meters, runs, m/s, places.
        var steps: [Double] {
            switch self {
            case .days: [5, 12, 25]
            case .vertical: [15_000, 40_000, 100_000]
            case .distance: [75_000, 200_000, 500_000]
            case .runs: [50, 150, 400]
            case .speed: [60 / 3.6, 80 / 3.6, 100 / 3.6]
            case .dayVertical: [3000, 6000, 9000]
            case .places: [2, 4, 7]
            }
        }

        /// A value of it as it is written, in the units chosen.
        func text(_ value: Double) -> String {
            switch self {
            case .days, .runs, .places: "\(Int(value.rounded()))"
            case .vertical, .dayVertical: Fmt.height(value)
            case .distance: Fmt.distance(value)
            case .speed: Fmt.speed(value)
            }
        }

        /// How much of it some days hold.
        func value(_ days: [DaySummary], calendar: Calendar = .current) -> Double {
            switch self {
            // Two recordings of one day are one day on the snow.
            case .days: Double(Set(days.map { calendar.startOfDay(for: $0.start) }).count)
            case .vertical: days.reduce(0) { $0 + $1.stats.vertical }
            case .distance: days.reduce(0) { $0 + $1.stats.runDistance }
            case .runs: Double(days.reduce(0) { $0 + $1.stats.runs })
            case .speed: days.map(\.stats.maxSpeed).max() ?? 0
            case .dayVertical: days.map(\.stats.vertical).max() ?? 0
            case .places: Double(Set(days.compactMap { $0.title?.lowercased() }.filter { !$0.isEmpty }).count)
            }
        }
    }

    static let levelNames = ["", "Bronzo", "Argento", "Oro"]

    static func levelName(_ level: Int) -> String { levelNames[max(0, min(3, level))] }

    /// One of the seven in a season: how much there is, which medal that makes, and what the
    /// next one takes.
    struct Standing: Identifiable, Hashable {
        let kind: Kind
        let season: Int
        let value: Double
        /// 0 none yet, 1 bronze, 2 silver, 3 gold.
        let level: Int

        var id: String { "\(kind.rawValue)-\(season)" }
        /// What the next medal takes; nil with the gold.
        var next: Double? { level < kind.steps.count ? kind.steps[level] : nil }
        /// How far along the way to the next, from 0 to 1.
        var progress: Double {
            guard let next, next > 0 else { return 1 }
            return min(1, max(0, value / next))
        }
        var medal: Medal? { level > 0 ? Medal(k: kind.rawValue, s: season, l: level) : nil }
    }

    /// The seven of a season, from its days.
    static func standings(_ season: Season, days: [DaySummary], calendar: Calendar = .current) -> [Standing] {
        let mine = days.filter { $0.season == season }
        return Kind.allCases.map { kind in
            let value = kind.value(mine, calendar: calendar)
            // A hair of room: a value worked out from the meters is not short for a rounding.
            let level = kind.steps.filter { value >= $0 - 0.001 }.count
            return Standing(kind: kind, season: season.year, value: value, level: level)
        }
    }

    /// Every medal won, the newest season first.
    static func all(_ days: [DaySummary], calendar: Calendar = .current) -> [Medal] {
        Set(days.map(\.season)).sorted(by: >).flatMap { season in
            standings(season, days: days, calendar: calendar).compactMap(\.medal)
        }
    }

    /// How many of each: gold, silver, bronze.
    static func tally(_ medals: [Medal]) -> (gold: Int, silver: Int, bronze: Int) {
        (medals.filter { $0.l == 3 }.count, medals.filter { $0.l == 2 }.count, medals.filter { $0.l == 1 }.count)
    }

    /// Some medals season by season, the newest first, each season in the order of the kinds.
    static func bySeason(_ medals: [Medal]) -> [(season: Int, medals: [Medal])] {
        let order = Kind.allCases.map(\.rawValue)
        var out: [(season: Int, medals: [Medal])] = []
        for year in Set(medals.map(\.s)).sorted(by: >) {
            let known = medals.filter { $0.s == year && $0.kind != nil }
            let sorted = known.sorted { (order.firstIndex(of: $0.k) ?? 0) < (order.firstIndex(of: $1.k) ?? 0) }
            if !sorted.isEmpty { out.append((season: year, medals: sorted)) }
        }
        return out
    }

    /// For the pictures: what a friend has.
    static func demo(_ seed: Int) -> [Medal] {
        let year = Season(Date()).year
        let kinds = Kind.allCases
        var out: [Medal] = []
        for (i, kind) in kinds.enumerated() {
            let level = (i * 5 + seed * 3) % 4
            if level > 0 { out.append(Medal(k: kind.rawValue, s: year, l: level)) }
            let before = (i * 3 + seed) % 4
            if before > 0, i % 2 == seed % 2 { out.append(Medal(k: kind.rawValue, s: year - 1, l: before)) }
        }
        return out
    }
}
