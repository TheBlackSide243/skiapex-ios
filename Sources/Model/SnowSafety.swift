import Foundation

/// From which altitude to which something of a bulletin holds: meters, or the treeline.
protocol AltitudeSpan {
    var lo: Double? { get }
    var hi: Double? { get }
    var loTree: Bool? { get }
    var hiTree: Bool? { get }
}

extension AltitudeSpan {
    /// Whether it says an altitude at all.
    var bounded: Bool { lo != nil || hi != nil || loTree == true || hiTree == true }

    /// "Sopra i 2200 m", "Sotto il limite del bosco", "Tra 1800 m e 2400 m"; nil when it holds
    /// at every altitude.
    func words(height: (Double) -> String = { Fmt.height($0) }) -> String? {
        let tree = String(localized: "il limite del bosco")
        let low = lo.map(height) ?? (loTree == true ? tree : nil)
        let high = hi.map(height) ?? (hiTree == true ? tree : nil)
        switch (low, high) {
        case let (bottom?, top?):
            return String(localized: "Tra \(bottom) e \(top)")
        case (let bottom?, nil):
            return lo == nil ? String(localized: "Sopra il limite del bosco") : String(localized: "Sopra i \(bottom)")
        case (nil, let top?):
            return hi == nil ? String(localized: "Sotto il limite del bosco") : String(localized: "Sotto i \(top)")
        case (nil, nil):
            return nil
        }
    }
}

/// The avalanche bulletin of the region a place is in: what the avalanche service of the region
/// published, read by the server of Ski Apex and passed on (see server/src/snow.js).
struct AvalancheReport: Decodable, Equatable {
    struct Region: Decodable, Equatable {
        var id: String
        var name: String?
    }

    /// The danger over a span of altitude, for the day or for a part of it.
    struct Band: Decodable, Equatable, AltitudeSpan {
        /// 1 low to 5 very high; 0 when the bulletin gives none.
        var level: Int
        var lo: Double?
        var hi: Double?
        var loTree: Bool?
        var hiTree: Bool?
        /// "am" or "pm" when it holds for a part of the day only.
        var when: String?
    }

    /// What makes the danger: new snow, wind slabs, weak layers…, and where.
    struct Problem: Decodable, Equatable, AltitudeSpan {
        var type: String
        /// The slopes it is on, by where they face: N, NE, E…
        var aspects: [String]
        var lo: Double?
        var hi: Double?
        var loTree: Bool?
        var hiTree: Bool?
        /// How big the avalanches may be, 1 to 5.
        var size: Int?
        var when: String?
    }

    struct Source: Decodable, Equatable {
        var name: String
        var url: String?

        var link: URL? { url.flatMap { URL(string: $0) } }
    }

    /// Another service that covers the same place, with its own number.
    struct Other: Decodable, Equatable {
        var name: String
        var url: String?
        var level: Int
        var noSnow: Bool?
        var region: String?

        enum CodingKeys: String, CodingKey {
            case name, url, level = "max", noSnow, region
        }
    }

    enum CodingKeys: String, CodingKey {
        case region, level = "max", from, to, published, bands, noSnow, problems, trend, headline, text, lang, source, also
    }

    var region: Region
    /// The highest danger of the day, 1 to 5; 0 when none is given.
    var level: Int
    /// When it holds, in seconds since 1970.
    var from: Double
    var to: Double
    var published: Double?
    /// From the top of the mountain down.
    var bands: [Band]
    var noSnow: Bool?
    var problems: [Problem]
    /// decreasing, steady or increasing.
    var trend: String?
    var headline: String?
    var text: String?
    /// The language of its words.
    var lang: String?
    var source: Source
    var also: [Other]?

    var start: Date { Date(timeIntervalSince1970: from) }
    var end: Date { Date(timeIntervalSince1970: to) }

    /// The bands worth a line each: more than one, or one that says where or when.
    var spread: [Band] {
        bands.count > 1 || bands.contains { $0.bounded || $0.when != nil } ? bands : []
    }

    /// The danger in words, for a level.
    static func word(_ level: Int) -> String {
        switch level {
        case 1: "Pericolo debole"
        case 2: "Pericolo moderato"
        case 3: "Pericolo marcato"
        case 4: "Pericolo forte"
        case 5...: "Pericolo molto forte"
        default: "Grado non indicato"
        }
    }

    /// A problem in words, as the avalanche services of Europe name it.
    static func problem(_ type: String) -> String {
        switch type {
        case "new_snow": "Neve fresca"
        case "wind_slab": "Neve ventata"
        case "persistent_weak_layers": "Strati deboli persistenti"
        case "wet_snow": "Neve bagnata"
        case "gliding_snow": "Valanghe di slittamento"
        case "cornices": "Cornici"
        case "favourable_situation": "Situazione favorevole"
        default: "Nessun problema valanghivo evidente"
        }
    }

    static func symbol(_ type: String) -> String {
        switch type {
        case "new_snow": "snowflake"
        case "wind_slab": "wind.snow"
        case "persistent_weak_layers": "square.stack.3d.up"
        case "wet_snow": "drop.fill"
        case "gliding_snow": "arrow.down.right"
        case "cornices": "mountain.2"
        default: "checkmark.circle"
        }
    }

    /// "Mattino" or "Pomeriggio", for what holds a part of the day.
    static func part(_ when: String?) -> String? {
        switch when {
        case "am": "Mattino"
        case "pm": "Pomeriggio"
        default: nil
        }
    }
}

/// The lifts and the pistes of a ski area that are open now, where the operators publish it
/// (today the ski areas of Dolomiti Superski, through the Open Data Hub of South Tyrol).
struct LiftsReport: Decodable, Equatable {
    struct Closed: Decodable, Equatable {
        var name: String
        /// The number on the signs, when it has one.
        var number: String?
        /// Of a lift: chair, gondola, cable, carpet, train or drag.
        var kind: String?
        /// Of a piste: easy, intermediate or advanced.
        var difficulty: String?
    }

    struct Group: Decodable, Equatable {
        var open: Int
        var total: Int
        /// The closed ones by name; `more` when there are others beyond these.
        var closed: [Closed]
        var more: Int?

        var fraction: Double { total > 0 ? Double(open) / Double(total) : 0 }
    }

    struct Source: Decodable, Equatable {
        var name: String
        var url: String?
        var licence: String?

        var link: URL? { url.flatMap { URL(string: $0) } }
    }

    var lifts: Group
    var pistes: Group
    /// When the last of them changed, in seconds since 1970.
    var updated: Double?
    /// How far around the place they were counted, in meters.
    var radius: Double?
    var source: Source

    /// A kind of lift in words.
    static func kind(_ kind: String?) -> String {
        switch kind {
        case "chair": "Seggiovia"
        case "gondola": "Cabinovia"
        case "cable": "Funivia"
        case "carpet": "Tappeto"
        case "train": "Treno"
        default: "Skilift"
        }
    }
}

/// What the page of a ski area asks the server of Ski Apex: the avalanche bulletin of its
/// region and its lifts open now. Only the place of the ski area is sent.
enum SnowSafety {
    enum Bulletin: Equatable {
        case report(AvalancheReport)
        /// The place is in a region of an avalanche service, which has no bulletin out now.
        case silent
        /// No avalanche service covers the place.
        case nowhere
    }

    /// The language to ask the bulletin in: the first of the iPhone.
    static var language: String {
        let code = Locale.preferredLanguages.first.map { String($0.prefix(2)).lowercased() } ?? "en"
        return code.count == 2 && code.allSatisfy { $0.isASCII && $0.isLetter } ? code : "en"
    }

    static func bulletin(from data: Data) -> Bulletin? {
        guard let said = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        if said["none"] as? Bool == true {
            return (said["regions"] as? [Any])?.isEmpty == false ? .silent : .nowhere
        }
        guard let report = try? JSONDecoder().decode(AvalancheReport.self, from: data) else { return nil }
        return .report(report)
    }

    static func lifts(from data: Data) -> LiftsReport? {
        guard let report = try? JSONDecoder().decode(LiftsReport.self, from: data), report.lifts.total > 0 else { return nil }
        return report
    }

    /// The bulletin for a place. nil when the server could not be asked or had no answer.
    static func avalanche(lat: Double, lon: Double) async -> Bulletin? {
        guard let data = await ask("snow/avalanche", lat: lat, lon: lon, more: [URLQueryItem(name: "lang", value: language)]) else { return nil }
        return bulletin(from: data)
    }

    /// The lifts and pistes open around a place. nil where nobody publishes them.
    static func lifts(lat: Double, lon: Double) async -> LiftsReport? {
        guard let data = await ask("snow/lifts", lat: lat, lon: lon) else { return nil }
        return lifts(from: data)
    }

    private static func ask(_ path: String, lat: Double, lon: Double, more: [URLQueryItem] = []) async -> Data? {
        let place = [URLQueryItem(name: "lat", value: String(format: "%.3f", lat)), URLQueryItem(name: "lon", value: String(format: "%.3f", lon))]
        guard let request = Server.request(path, query: place + more, timeout: 25),
              let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return data
    }
}

extension AvalancheReport {
    /// A bulletin made up, for the pictures and the tests.
    static let demo: AvalancheReport? = {
        let now = Date().timeIntervalSince1970
        let day = (now / 86_400).rounded(.down) * 86_400
        let json = """
        {"region":{"id":"IT-32-BZ-18","name":"Dolomiti di Sesto"},"max":3,"from":\(Int(day) - 25_200),"to":\(Int(day) + 61_200),
         "published":\(Int(day) - 28_800),
         "bands":[{"level":3,"lo":2200},{"level":2,"hi":2200}],
         "problems":[{"type":"wind_slab","aspects":["NW","N","NE","E"],"lo":2200,"size":2},
                     {"type":"persistent_weak_layers","aspects":["N","NE"],"lo":2400,"size":3}],
         "trend":"steady",
         "headline":"Neve ventata recente in quota: attenzione ai pendii ripidi in ombra.",
         "text":"Con il vento da sud-ovest si sono formati accumuli di neve ventata in parte instabili. I punti pericolosi si trovano soprattutto sui pendii ripidi esposti da nord-ovest a est, sopra i 2200 m, e aumentano con la quota. Qui un singolo sciatore può staccare una valanga di medie dimensioni.",
         "lang":"it","source":{"name":"Servizio valanghe Alto Adige","url":"https://valanghe.report"},
         "also":[{"name":"Meteomont","max":2,"region":"Dolomiti"}]}
        """
        return try? JSONDecoder().decode(AvalancheReport.self, from: Data(json.utf8))
    }()
}

extension LiftsReport {
    /// What is open in a ski area made up, for the pictures and the tests.
    static let demo: LiftsReport? = {
        let now = Int(Date().timeIntervalSince1970) - 1500
        let json = """
        {"lifts":{"open":24,"total":27,"closed":[{"name":"Forcella Rossa","kind":"cable"},{"name":"Pian de Ra","number":"12","kind":"chair"},
                  {"name":"Baby Col","kind":"carpet"}]},
         "pistes":{"open":41,"total":46,"closed":[{"name":"Canalone","number":"5","difficulty":"advanced"},
                   {"name":"Forcella","number":"61","difficulty":"advanced"},{"name":"Labirinti","number":"33","difficulty":"intermediate"},
                   {"name":"Pian de Ra","number":"12","difficulty":"easy"},{"name":"Vitelli","difficulty":"intermediate"}]},
         "updated":\(now),"radius":8000,"source":{"name":"Dolomiti Superski · Open Data Hub","url":"https://opendatahub.com","licence":"CC0"}}
        """
        return try? JSONDecoder().decode(LiftsReport.self, from: Data(json.utf8))
    }()
}
