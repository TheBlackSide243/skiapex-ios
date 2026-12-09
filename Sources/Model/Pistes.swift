import Foundation

/// A piste or a lift of OpenStreetMap, as a line on the ground.
struct OSMWay {
    enum Kind { case piste, lift }

    let kind: Kind
    let name: String?
    let ref: String?
    let difficulty: String?
    let lats: [Double]
    let lons: [Double]
    let minLat: Double
    let maxLat: Double
    let minLon: Double
    let maxLon: Double
    /// What kind of lift: chair_lift, gondola, drag_lift... (the aerialway tag).
    let lift: String?
    /// Its number in OpenStreetMap.
    let id: Int64
    /// How long it is on the ground.
    let meters: Double
    /// The altitude of its first and of its last point, when asked for (see `Terrain`).
    var startAlt: Double?
    var endAlt: Double?

    init?(kind: Kind, name: String?, ref: String?, difficulty: String?, lats: [Double], lons: [Double],
          lift: String? = nil, id: Int64 = 0) {
        guard !lats.isEmpty, lats.count == lons.count,
              let minLat = lats.min(), let maxLat = lats.max(), let minLon = lons.min(), let maxLon = lons.max() else { return nil }
        self.kind = kind
        self.name = name
        self.ref = ref
        self.difficulty = difficulty
        self.lats = lats
        self.lons = lons
        self.minLat = minLat
        self.maxLat = maxLat
        self.minLon = minLon
        self.maxLon = maxLon
        self.lift = lift
        self.id = id
        var length = 0.0
        for i in lats.indices.dropFirst() {
            length += Geo.distance(lat1: lats[i - 1], lon1: lons[i - 1], lat2: lats[i], lon2: lons[i])
        }
        meters = length
    }

    /// A lift that carries people down as well as up.
    var bothWays: Bool {
        kind == .lift && ["gondola", "cable_car", "mixed_lift", "funicular"].contains(lift ?? "")
    }

    /// Meters between its top and its bottom, when the altitudes are known.
    var drop: Double? {
        guard let startAlt, let endAlt else { return nil }
        return abs(startAlt - endAlt)
    }

    /// The same line from its other end.
    func reversed() -> OSMWay {
        guard var turned = OSMWay(kind: kind, name: name, ref: ref, difficulty: difficulty, lats: lats.reversed(), lons: lons.reversed(),
                                  lift: lift, id: id) else { return self }
        turned.startAlt = endAlt
        turned.endAlt = startAlt
        return turned
    }

    /// What it is called: its name, or its number.
    var label: String? {
        if let name, !name.isEmpty { return name }
        if let ref, !ref.isEmpty { return kind == .piste ? String(localized: "Pista \(ref)") : ref }
        return nil
    }

    /// Whether a point can be within `meters` of it, from its box alone.
    func mayBeNear(lat: Double, lon: Double, meters: Double) -> Bool {
        let dLat = meters / 111_320, dLon = meters / (111_320 * max(0.2, cos(lat * .pi / 180)))
        return lat >= minLat - dLat && lat <= maxLat + dLat && lon >= minLon - dLon && lon <= maxLon + dLon
    }

    /// Meters from a point to the nearest part of the line.
    func distance(lat: Double, lon: Double) -> Double {
        let kx = 111_320 * cos(lat * .pi / 180), ky = 111_320.0
        var ax = (lons[0] - lon) * kx, ay = (lats[0] - lat) * ky
        var best = hypot(ax, ay)
        guard lats.count > 1 else { return best }
        for i in 1..<lats.count {
            let bx = (lons[i] - lon) * kx, by = (lats[i] - lat) * ky
            let dx = bx - ax, dy = by - ay
            let len2 = dx * dx + dy * dy
            let t = len2 > 0 ? max(0, min(1, -(ax * dx + ay * dy) / len2)) : 0
            best = min(best, hypot(ax + t * dx, ay + t * dy))
            ax = bx
            ay = by
        }
        return best
    }
}

/// The pistes and lifts around a day, and the ski areas they belong to.
struct ResortMap {
    struct Area {
        let name: String
        let lat: Double
        let lon: Double
    }

    var ways: [OSMWay] = []
    var areas: [Area] = []
}

/// The names of the pistes and of the lifts of a day, from OpenStreetMap (Overpass API): each run
/// takes the name of the piste its points are closest to, each lift the name of its line.
enum Pistes {
    /// The server of Ski Apex (see server/): it asks the public ones and keeps a copy of what
    /// they say, so a place asked about once is answered at once, also when they are down.
    /// `-server <url>` for a server of one's own, as for the accounts.
    static let own: URL = {
        let args = ProcessInfo.processInfo.arguments
        let custom = args.firstIndex(of: "-server").flatMap { $0 + 1 < args.count ? URL(string: args[$0 + 1]) : nil }
        return (custom ?? URL(string: "https://skiapex.tbsgaming.win")!).appendingPathComponent("osm/interpreter")
    }()

    /// Who is asked, in turn: the server of Ski Apex, then the public Overpass servers. Often
    /// one of those is full or broken: on 6/12 the first said "at capacity", the second answered
    /// every question with an error page.
    static let servers = [
        own,
        URL(string: "https://overpass-api.de/api/interpreter")!,
        URL(string: "https://overpass.private.coffee/api/interpreter")!,
        URL(string: "https://maps.mail.ru/osm/tools/overpass/api/interpreter")!,
        URL(string: "https://overpass.kumi.systems/api/interpreter")!,
    ]

    /// A box as Overpass wants it, widened to the lines of a grid of `step` degrees. Two days
    /// in the same place ask the same question, word for word: the server of Ski Apex, which
    /// keeps a copy of the answers, has that one already.
    static func box(minLat: Double, minLon: Double, maxLat: Double, maxLon: Double, step: Double = 0.02) -> String {
        func down(_ x: Double) -> Double { (x / step + 1e-6).rounded(.down) * step + 0.0 }
        func up(_ x: Double) -> Double { (x / step - 1e-6).rounded(.up) * step + 0.0 }
        return String(format: "%.2f,%.2f,%.2f,%.2f", down(minLat), down(minLon), up(maxLat), up(maxLon))
    }

    /// The Overpass question for the box around the points, with 300 m to spare.
    static func query(for points: [TrackPoint]) -> String? {
        guard let minLat = points.map(\.lat).min(), let maxLat = points.map(\.lat).max(),
              let minLon = points.map(\.lon).min(), let maxLon = points.map(\.lon).max() else { return nil }
        let pad = 0.003
        let box = Pistes.box(minLat: minLat - pad, minLon: minLon - pad * 1.4, maxLat: maxLat + pad, maxLon: maxLon + pad * 1.4)
        return """
        [out:json][timeout:30];
        (way["piste:type"="downhill"](\(box));way["aerialway"](\(box)););
        out tags geom;
        (relation["site"="piste"](\(box));nwr["landuse"="winter_sports"](\(box)););
        out tags center;
        """
    }

    static func fetch(around points: [TrackPoint]) async throws -> ResortMap {
        guard let query = query(for: points) else { return ResortMap() }
        return try parse(try await ask(query))
    }

    /// Sends a question to Overpass: the first good answer among the servers, and once more
    /// after a pause when none had one. An answer that is not data does not count: a full
    /// server answers 429 or 502, a broken one an error page with 200, a busy one data with an
    /// error remark and nothing in it, which was taken for "no pistes here".
    static func ask(_ query: String, servers: [URL] = Pistes.servers, rounds: Int = 2,
                    pause: Duration = .seconds(3), patience: Duration = .seconds(4)) async throws -> Data {
        for round in 0..<rounds {
            if round > 0 { try await Task.sleep(for: pause) }
            try Task.checkCancellation()
            if let data = await first(query, among: servers, patience: patience) { return data }
        }
        try Task.checkCancellation()
        throw URLError(.badServerResponse)
    }

    /// The first good answer among the servers. They are asked in turn, but a slow one is not
    /// waited for: after `patience` the next is asked as well, and whichever answers first with
    /// data is taken. On 8/12 three servers out of four were broken and the fourth took 27
    /// seconds: asked one after the other, a day could wait minutes for its pistes.
    static func first(_ query: String, among servers: [URL], patience: Duration) async -> Data? {
        enum Event {
            case answer(Data?)
            case waited
        }
        return await withTaskGroup(of: Event.self, returning: Data?.self) { group in
            var next = 0
            var asking = 0
            func askNext(_ group: inout TaskGroup<Event>) {
                guard next < servers.count, !Task.isCancelled else { return }
                let server = servers[next]
                next += 1
                asking += 1
                group.addTask { .answer(await answer(to: query, from: server)) }
                if next < servers.count {
                    group.addTask {
                        try? await Task.sleep(for: patience)
                        return .waited
                    }
                }
            }
            askNext(&group)
            while let event = await group.next() {
                switch event {
                case .answer(let data?):
                    group.cancelAll()
                    return data
                case .answer(nil):
                    asking -= 1
                    askNext(&group)
                    if asking == 0 {
                        group.cancelAll()
                        return nil
                    }
                case .waited:
                    askNext(&group)
                }
            }
            return nil
        }
    }

    /// What one server answers, when it is data.
    static func answer(to query: String, from server: URL) async -> Data? {
        var request = URLRequest(url: server, timeoutInterval: 45)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded; charset=utf-8", forHTTPHeaderField: "Content-Type")
        request.setValue("SkiApex iOS app", forHTTPHeaderField: "User-Agent")
        let encoded = query.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? ""
        request.httpBody = Data(("data=" + encoded).utf8)
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200, usable(data) else { return nil }
        return data
    }

    /// An answer of Overpass with data in it: JSON with its list of elements, and no error in
    /// its remark (a query that ran out of time or of memory).
    static func usable(_ data: Data) -> Bool {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any], root["elements"] is [Any] else { return false }
        if let remark = root["remark"] as? String, remark.localizedCaseInsensitiveContains("error") { return false }
        return true
    }

    static func parse(_ data: Data) throws -> ResortMap {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let elements = root["elements"] as? [[String: Any]] else { throw URLError(.cannotParseResponse) }
        var map = ResortMap()
        for element in elements {
            let tags = element["tags"] as? [String: String] ?? [:]
            if let geometry = element["geometry"] as? [[String: Any]] {
                let lats = geometry.compactMap { $0["lat"] as? Double }
                let lons = geometry.compactMap { $0["lon"] as? Double }
                guard lats.count == geometry.count, lons.count == geometry.count else { continue }
                var kind: OSMWay.Kind?
                if tags["piste:type"] == "downhill" {
                    // A piste drawn as an area has no line to follow.
                    if tags["area"] != "yes" { kind = .piste }
                } else if let aerialway = tags["aerialway"], !["station", "pylon", "goods", "zip_line"].contains(aerialway) {
                    kind = .lift
                }
                if let kind, let way = OSMWay(kind: kind, name: tags["name"], ref: tags["piste:ref"] ?? tags["ref"],
                                              difficulty: tags["piste:difficulty"], lats: lats, lons: lons,
                                              lift: tags["aerialway"], id: (element["id"] as? NSNumber)?.int64Value ?? 0) {
                    map.ways.append(way)
                }
            } else if tags["site"] == "piste" || tags["landuse"] == "winter_sports", let name = tags["name"], !name.isEmpty {
                let center = element["center"] as? [String: Any]
                if let lat = (center?["lat"] ?? element["lat"]) as? Double, let lon = (center?["lon"] ?? element["lon"]) as? Double {
                    map.areas.append(ResortMap.Area(name: name, lat: lat, lon: lon))
                }
            }
        }
        return map
    }

    /// Gives the runs and the lifts of the day their names, and the day its ski area.
    static func apply(_ map: ResortMap, to day: inout SkiDay) {
        let pistes = map.ways.filter { $0.kind == .piste }
        let lifts = map.ways.filter { $0.kind == .lift }
        for i in day.segments.indices {
            let segment = day.segments[i]
            guard segment.start <= segment.end, segment.end < day.points.count else { continue }
            let points = day.points[segment.start...segment.end]
            switch segment.kind {
            case .run:
                let found = match(points, among: pistes, within: 40)
                day.segments[i].name = found.label
                day.segments[i].difficulty = found.difficulty
                day.segments[i].ref = found.label.flatMap { label in pistes.first { $0.label == label && $0.ref?.isEmpty == false }?.ref }
            case .lift:
                day.segments[i].name = match(points, among: lifts, within: 60).label
            case .idle:
                break
            }
        }
        if !day.points.isEmpty, !map.areas.isEmpty {
            let lat = day.points.map(\.lat).reduce(0, +) / Double(day.points.count)
            let lon = day.points.map(\.lon).reduce(0, +) / Double(day.points.count)
            day.resort = map.areas.min {
                Geo.distance(lat1: lat, lon1: lon, lat2: $0.lat, lon2: $0.lon) < Geo.distance(lat1: lat, lon1: lon, lat2: $1.lat, lon2: $1.lon)
            }?.name
        }
    }

    /// The lines a stretch followed: up to three names in the order they were met, each for at
    /// least a fifth of the way, and the difficulty met most.
    static func match(_ points: ArraySlice<TrackPoint>, among ways: [OSMWay], within meters: Double) -> (label: String?, difficulty: String?) {
        guard !points.isEmpty, !ways.isEmpty else { return (nil, nil) }
        let step = max(1, points.count / 40)
        var order: [String] = []
        var votes: [String: Int] = [:]
        var grades: [String: Int] = [:]
        var samples = 0
        var i = points.startIndex
        while i < points.endIndex {
            let p = points[i]
            samples += 1
            var best: OSMWay?
            var bestDistance = meters
            for way in ways where way.mayBeNear(lat: p.lat, lon: p.lon, meters: meters) {
                let d = way.distance(lat: p.lat, lon: p.lon)
                // Between two lines as close, the one with a name.
                if d < bestDistance - 3 || (d < bestDistance && (best?.label == nil || way.label != nil)) {
                    best = way
                    bestDistance = min(d, bestDistance)
                }
            }
            if let best {
                if let label = best.label {
                    if votes[label] == nil { order.append(label) }
                    votes[label, default: 0] += 1
                }
                if let grade = best.difficulty { grades[grade, default: 0] += 1 }
            }
            i += step
        }
        let enough = max(2, samples / 5)
        let names = order.filter { votes[$0, default: 0] >= enough }.prefix(3)
        let grade = grades.max { $0.value < $1.value }
        return (names.isEmpty ? nil : names.joined(separator: " · "),
                (grade?.value ?? 0) >= max(2, samples * 3 / 10) ? grade?.key : nil)
    }
}
