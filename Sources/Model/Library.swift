import CoreLocation
import Foundation
import Observation

/// The days saved, one JSON file each in Documents/Giornate, and a small index with their numbers
/// for the list. The folder is visible in the Files app.
@Observable final class Library {
    private(set) var days: [DaySummary] = []
    /// Goes up at every save: an open day reads itself again when it changes.
    private(set) var saves = 0
    /// The trips planned, soonest first.
    private(set) var trips: [Trip] = []
    /// The ski areas kept in the guide.
    private(set) var favorites: [Resort] = []
    /// The skis and the boards, in the order they were added.
    private(set) var gear: [GearItem] = []
    /// The day just ended, to ask how the snow was: remembered until it is asked, also when the
    /// day arrived from the watch with the app closed.
    private(set) var asking: UUID?
    @ObservationIgnored private var keepsAsking = false

    /// Sets the day to ask about, or nil once it was asked.
    func ask(_ id: UUID?) {
        asking = id
        if keepsAsking { UserDefaults.standard.set(id?.uuidString, forKey: "askSnow") }
    }

    /// The days being looked up on the internet right now: an open day says so.
    private(set) var looking: Set<UUID> = []
    /// The days whose answer had no piste and no lift in it, since the app was opened: asked
    /// again the next time, not at every look.
    @ObservationIgnored private var bare: Set<UUID> = []
    /// When each of the newest days was last looked up without being opened.
    @ObservationIgnored private var tried: [UUID: Date] = [:]
    /// The days deleted, kept for a while to take back: the newest first.
    private(set) var bin: [BinnedDay] = []
    /// How long a deleted day is kept.
    static let binDays = 30
    private let dir: URL
    private var index: URL { dir.appendingPathComponent("indice.json") }
    private var tripsFile: URL { dir.appendingPathComponent("viaggi.json") }
    private var favoritesFile: URL { dir.appendingPathComponent("stazioni.json") }
    /// The gear, here and in a backup.
    static let gearEntry = "attrezzatura.json"
    private var gearFile: URL { dir.appendingPathComponent(Self.gearEntry) }

    init(directory: URL? = nil) {
        dir = directory ?? FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Giornate", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        if let data = try? Data(contentsOf: index), let saved = try? JSONDecoder().decode([DaySummary].self, from: data) {
            days = saved
        } else {
            rebuildIndex()
        }
        // The index of the versions before had less in it: no place for the pins at first, no
        // profile of the days before 0.7.0, no runs piste by piste before 0.8.0, no effort
        // before 0.12.0, and the long days cut short before 0.14.0. Made again, once.
        var old = false
        let lacks: [(String, (DaySummary) -> Bool)] = [
            (".indice-2", { $0.lat == nil }),
            (".indice-3", { $0.shape == nil && $0.lat != nil }),
            (".indice-4", { $0.pistes == nil && $0.lat != nil }),
            (".indice-5", { $0.effort == nil && $0.lat != nil }),
            (".indice-6", { ($0.shape?.count ?? 0) >= Leg.most }),
        ]
        for (name, lacking) in lacks {
            let marker = dir.appendingPathComponent(name)
            if FileManager.default.fileExists(atPath: marker.path) { continue }
            if days.contains(where: lacking) { old = true }
            FileManager.default.createFile(atPath: marker.path, contents: nil)
        }
        if old { rebuildIndex() }
        readBin()
        // Only the library of the app remembers what to ask: the ones made for a test or the demo do not.
        if directory == nil {
            keepsAsking = true
            if let id = UserDefaults.standard.string(forKey: "askSnow").flatMap({ UUID(uuidString: $0) }),
               days.contains(where: { $0.id == id }) {
                asking = id
            }
        }
        let decoder = JSONDecoder()
        if let data = try? Data(contentsOf: tripsFile), let saved = try? decoder.decode([Trip].self, from: data) { trips = saved }
        if let data = try? Data(contentsOf: favoritesFile), let saved = try? decoder.decode([Resort].self, from: data) { favorites = saved }
        if let data = try? Data(contentsOf: gearFile), let saved = try? decoder.decode([GearItem].self, from: data) { gear = saved }
    }

    // MARK: Trips and favorite ski areas

    /// The trips not over yet, soonest first.
    var upcomingTrips: [Trip] {
        let today = Calendar.current.startOfDay(for: Date())
        return trips.filter { $0.end >= today }.sorted { $0.start < $1.start }
    }

    func saveTrip(_ trip: Trip) {
        trips.removeAll { $0.id == trip.id }
        trips.append(trip)
        trips.sort { $0.start < $1.start }
        if let data = try? JSONEncoder().encode(trips) { try? data.write(to: tripsFile, options: .atomic) }
    }

    func deleteTrip(_ id: UUID) {
        trips.removeAll { $0.id == id }
        if let data = try? JSONEncoder().encode(trips) { try? data.write(to: tripsFile, options: .atomic) }
    }

    func isFavorite(_ resort: Resort) -> Bool { favorites.contains { $0.id == resort.id } }

    func toggleFavorite(_ resort: Resort) {
        if isFavorite(resort) {
            favorites.removeAll { $0.id == resort.id }
        } else {
            favorites.append(resort)
        }
        if let data = try? JSONEncoder().encode(favorites) { try? data.write(to: favoritesFile, options: .atomic) }
    }

    // MARK: Gear

    /// A piece of gear new or changed. The first one in use for its sport is the main one by
    /// itself; one said to be the main one is the only main one of its sport.
    func saveGear(_ item: GearItem) {
        var item = item
        item.name = item.name.trimmingCharacters(in: .whitespacesAndNewlines)
        let known = gear.contains { $0.id == item.id }
        if item.retired == true {
            item.main = nil
        } else if !known, !gear.contains(where: { $0.sport == item.sport && $0.retired != true }) {
            item.main = true
        }
        if let at = gear.firstIndex(where: { $0.id == item.id }) { gear[at] = item } else { gear.append(item) }
        if item.main == true {
            for i in gear.indices where gear[i].id != item.id && gear[i].sport == item.sport { gear[i].main = nil }
        }
        writeGear()
    }

    /// The wax, or the edges, of a piece of gear done: the count of its days starts again.
    func markCare(_ care: Care, on id: UUID, at date: Date = Date()) {
        guard let at = gear.firstIndex(where: { $0.id == id }) else { return }
        gear[at].mark(care, at: date)
        writeGear()
    }

    /// Takes a piece of gear away. The days skied on it stay as they are: they say nothing
    /// more of what they were skied on.
    func deleteGear(_ id: UUID) {
        gear.removeAll { $0.id == id }
        writeGear()
    }

    /// What a day was skied on. nil takes it off.
    func setGear(_ id: UUID, to item: UUID?) {
        guard var day = day(id) else { return }
        day.gear = item
        try? save(day)
    }

    /// The gear of a backup: what is not here yet is added, nothing here is changed.
    private func addGear(_ items: [GearItem]) {
        var changed = false
        for var item in items where !gear.contains(where: { $0.id == item.id }) {
            if item.main == true, gear.contains(where: { $0.sport == item.sport && $0.main == true }) { item.main = nil }
            gear.append(item)
            changed = true
        }
        if changed { writeGear() }
    }

    private func writeGear() {
        if let data = try? JSONEncoder().encode(gear) { try? data.write(to: gearFile, options: .atomic) }
    }

    /// The days recorded within a few kilometers of a place.
    func days(near resort: Resort, within meters: Double = 12_000) -> [DaySummary] {
        days.filter {
            guard let lat = $0.lat, let lon = $0.lon else { return false }
            return Geo.distance(lat1: lat, lon1: lon, lat2: resort.lat, lon2: resort.lon) <= meters
        }
    }

    var seasons: [Season] { Array(Set(days.map(\.season))).sorted(by: >) }

    func days(in season: Season?) -> [DaySummary] {
        guard let season else { return days }
        return days.filter { $0.season == season }
    }

    private func file(_ id: UUID) -> URL { dir.appendingPathComponent("\(id.uuidString).json") }

    /// Where the days are kept, for the copy in iCloud.
    var folder: URL { dir }

    /// The files of the days changed under the list (the copy in iCloud brought some, or took
    /// some away): the list is made again from them.
    func reload() {
        rebuildIndex()
        saves += 1
    }

    func day(_ id: UUID) -> SkiDay? {
        guard let data = try? Data(contentsOf: file(id)) else { return nil }
        return try? JSONDecoder().decode(SkiDay.self, from: data)
    }

    func save(_ day: SkiDay) throws {
        let data = try JSONEncoder().encode(day)
        try data.write(to: file(day.id), options: .atomic)
        days.removeAll { $0.id == day.id }
        days.append(day.summary)
        days.sort { $0.start > $1.start }
        writeIndex()
        saves += 1
    }

    /// How the snow was, said at the end of the day or later. nil takes it off.
    func setSnow(_ id: UUID, to snow: Snow?, told: Bool) {
        guard var day = day(id) else { return }
        day.snow = snow
        day.told = told ? true : nil
        try? save(day)
    }

    func setSport(_ id: UUID, to sport: Sport) {
        guard var day = day(id) else { return }
        day.sport = sport
        try? save(day)
    }

    /// A day out of a GPX file, from this app or from another one.
    @discardableResult func importGPX(_ url: URL) throws -> UUID {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let points = GPXImport.points(from: try Data(contentsOf: url))
        guard points.count >= 10 else { throw ImportError.empty }
        let day = SkiDay(points: points, sport: Sport.current)
        if days.contains(where: { abs($0.start.timeIntervalSince(day.start)) < 2 && abs($0.end.timeIntervalSince(day.end)) < 2 }) {
            throw ImportError.duplicate
        }
        try save(day)
        return day.id
    }

    /// What the internet knows about a day and the app does not yet: the town, the names of the
    /// pistes and of the lifts (OpenStreetMap), the weather (Open-Meteo). Each is asked once; what
    /// fails is asked again the next time the day is opened. Nothing is asked when "Nomi delle
    /// piste e meteo" is off in Settings.
    @MainActor func enrich(_ id: UUID, again: Bool = false) async {
        let allowed = UserDefaults.standard.object(forKey: Prefs.online) as? Bool ?? true
        guard allowed, !Demo.isOn, !looking.contains(id), let before = day(id), !before.points.isEmpty else { return }
        let wantsMap = before.needsMap && (again || !bare.contains(id))
        guard before.place == nil || wantsMap || before.weather == nil else { return }
        looking.insert(id)
        defer { looking.remove(id) }
        var place: String?
        var map: ResortMap?
        var weather: DayWeather?
        if before.place == nil { place = await Places.name(for: before) }
        if wantsMap { map = try? await Pistes.fetch(around: before.points) }
        if before.weather == nil { weather = try? await Weather.fetch(for: before) }
        // Read again: it may have been renamed, or deleted, in the meantime.
        guard var day = day(id), place != nil || map != nil || weather != nil else { return }
        if day.place == nil, let place { day.place = place }
        if let map {
            Pistes.apply(map, to: &day)
            if map.ways.isEmpty {
                // Not one piste and not one lift around a day on the snow: more likely a server
                // with half its data than a mountain with nothing on it. Asked again another time.
                bare.insert(id)
            } else {
                day.mapped = true
                day.mapChecked = true
            }
        }
        if day.weather == nil, let weather { day.weather = weather }
        try? save(day)
    }

    /// Whether a day in the list still lacks what the internet knows, as far as the list tells:
    /// no town, or not one piste with its color.
    static func lacksNames(_ day: DaySummary) -> Bool {
        guard day.manual != true, day.lat != nil else { return false }
        if day.place == nil { return true }
        if day.resort != nil || day.pistes?.isEmpty == false { return false }
        return !(day.shape ?? []).contains { $0.k == 0 && $0.d != nil }
    }

    /// The newest days are looked up without being opened: a day ended where there was no
    /// signal gets its pistes the next time the app is looked at. Each at most every ten minutes.
    @MainActor func enrichRecent(_ count: Int = 4, within: TimeInterval = 21 * 86_400, now: Date = Date()) async {
        let wanted = days.prefix(count).filter { $0.start > now.addingTimeInterval(-within) && Self.lacksNames($0) }
        for day in wanted {
            if let last = tried[day.id], now.timeIntervalSince(last) < 600 { continue }
            tried[day.id] = now
            await enrich(day.id)
        }
    }

    // MARK: Deleting, and taking back

    private var binDir: URL { dir.appendingPathComponent("Eliminate", isDirectory: true) }

    /// A day deleted is not thrown away at once: it goes to "Eliminate di recente" and stays
    /// there for thirty days (a friend deleted a day by mistake, and it was gone).
    func delete(_ id: UUID, at date: Date = Date()) {
        let fm = FileManager.default
        let source = file(id), target = binDir.appendingPathComponent(file(id).lastPathComponent)
        try? fm.createDirectory(at: binDir, withIntermediateDirectories: true)
        try? fm.removeItem(at: target)
        if (try? fm.moveItem(at: source, to: target)) != nil {
            // The date of the file is the day it was deleted.
            try? fm.setAttributes([.modificationDate: date], ofItemAtPath: target.path)
            if let summary = days.first(where: { $0.id == id }) {
                bin.removeAll { $0.id == id }
                bin.insert(BinnedDay(day: summary, deleted: date), at: 0)
            }
        } else {
            try? fm.removeItem(at: source)
        }
        // Remembered, so that a copy in iCloud does not bring it back.
        CloudCopy.bury(id, in: dir, at: date)
        days.removeAll { $0.id == id }
        writeIndex()
        saves += 1
    }

    /// A deleted day back among the others, as it was.
    func takeBack(_ id: UUID) throws {
        let kept = binDir.appendingPathComponent("\(id.uuidString).json")
        var day = try JSONDecoder().decode(SkiDay.self, from: Data(contentsOf: kept))
        // What was told of it to who skis there was taken back when it was deleted.
        day.told = nil
        try save(day)
        // The copy in iCloud keeps a day saved after it was deleted: taken back in the same
        // moment it was deleted, its file is dated a moment later.
        if let deleted = bin.first(where: { $0.id == id })?.deleted, Date().timeIntervalSince(deleted) < 3 {
            try? FileManager.default.setAttributes([.modificationDate: deleted.addingTimeInterval(3)], ofItemAtPath: file(id).path)
        }
        try? FileManager.default.removeItem(at: kept)
        bin.removeAll { $0.id == id }
    }

    /// A deleted day gone for good.
    func erase(_ id: UUID) {
        try? FileManager.default.removeItem(at: binDir.appendingPathComponent("\(id.uuidString).json"))
        bin.removeAll { $0.id == id }
    }

    func emptyBin() {
        for day in bin { erase(day.id) }
    }

    /// The deleted days still kept; the ones deleted more than thirty days ago go for good.
    func readBin(now: Date = Date()) {
        let fm = FileManager.default
        let decoder = JSONDecoder()
        var found: [BinnedDay] = []
        for url in (try? fm.contentsOfDirectory(at: binDir, includingPropertiesForKeys: [.contentModificationDateKey])) ?? [] {
            guard url.pathExtension == "json", UUID(uuidString: url.deletingPathExtension().lastPathComponent) != nil else { continue }
            let deleted = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? now
            if now.timeIntervalSince(deleted) > Double(Self.binDays) * 86_400 {
                try? fm.removeItem(at: url)
            } else if let day = try? decoder.decode(SkiDay.self, from: Data(contentsOf: url)) {
                found.append(BinnedDay(day: day.summary, deleted: deleted))
            }
        }
        bin = found.sorted { $0.deleted > $1.deleted }
    }

    func rename(_ id: UUID, to place: String) {
        guard var day = day(id) else { return }
        let name = place.trimmingCharacters(in: .whitespacesAndNewlines)
        day.place = name.isEmpty ? nil : name
        try? save(day)
    }

    /// Every day in one zip file, with the gear, in the temporary folder: to keep somewhere
    /// else, or to move to another iPhone.
    func exportBackup() throws -> URL {
        let name = DateFormatter()
        name.dateFormat = "yyyy-MM-dd"
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("Ski Apex \(name.string(from: Date())).zip")
        try? FileManager.default.removeItem(at: url)
        let zip = try ZipWriter(url: url)
        for day in days {
            try zip.add("\(day.id.uuidString).json", file: file(day.id))
        }
        // And what they were skied on.
        if !gear.isEmpty, let data = try? JSONEncoder().encode(gear) { try zip.add(Self.gearEntry, data: data) }
        try zip.finish()
        return url
    }

    /// The days of a copy that are not here yet are added, and its gear; none is replaced.
    /// Returns how many days.
    func restore(from url: URL) throws -> Int {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let zip = try ZipReader(url: url)
        let decoder = JSONDecoder()
        var added = 0
        for entry in zip.entries where entry.name.hasSuffix(".json") && !entry.name.contains("/") {
            if entry.name == Self.gearEntry {
                if let items = try? decoder.decode([GearItem].self, from: zip.data(entry)) { addGear(items) }
                continue
            }
            guard let day = try? decoder.decode(SkiDay.self, from: zip.data(entry)) else { continue }
            let here = days.contains {
                $0.id == day.id || (abs($0.start.timeIntervalSince(day.start)) < 2 && abs($0.end.timeIntervalSince(day.end)) < 2)
            }
            if here { continue }
            try save(day)
            added += 1
        }
        return added
    }

    private func writeIndex() {
        if let data = try? JSONEncoder().encode(days) { try? data.write(to: index, options: .atomic) }
    }

    /// The index made again from the files: when it is missing or cannot be read.
    private func rebuildIndex() {
        let files = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
        let decoder = JSONDecoder()
        days = files.filter { $0.pathExtension == "json" && UUID(uuidString: $0.deletingPathExtension().lastPathComponent) != nil }
            .compactMap { try? decoder.decode(SkiDay.self, from: Data(contentsOf: $0)).summary }
            .sorted { $0.start > $1.start }
        writeIndex()
    }
}

/// The name of the place of a day, from the map: the town (or the area) around its highest point.
enum Places {
    static func name(for day: SkiDay) async -> String? {
        guard let top = day.points.max(by: { $0.alt < $1.alt }) else { return nil }
        return await name(lat: top.lat, lon: top.lon)
    }

    static func name(lat: Double, lon: Double) async -> String? {
        let location = CLLocation(latitude: lat, longitude: lon)
        guard let mark = try? await CLGeocoder().reverseGeocodeLocation(location).first else { return nil }
        return mark.locality ?? mark.subAdministrativeArea ?? mark.administrativeArea ?? mark.name
    }
}

/// A day as GPX, for Strava, Google Earth and the other apps.
enum GPX {
    static func document(_ day: SkiDay) -> String {
        let iso = ISO8601DateFormatter()
        // The heart, where the points have it, as Garmin's extension writes it: Strava and the
        // other apps read it from there.
        let withHeart = day.points.contains { $0.hr != nil }
        let space = withHeart ? " xmlns:gpxtpx=\"http://www.garmin.com/xmlschemas/TrackPointExtension/v1\"" : ""
        var s = """
        <?xml version="1.0" encoding="UTF-8"?>
        <gpx version="1.1" creator="Ski Apex" xmlns="http://www.topografix.com/GPX/1/1"\(space)>
        <metadata><name>\(escape(title(day)))</name><time>\(iso.string(from: day.start))</time></metadata>
        <trk><name>\(escape(title(day)))</name><type>skiing</type>

        """
        var open = false
        var previous: TrackPoint?
        for p in day.points {
            // A new piece of track after a pause.
            if let previous, p.t.timeIntervalSince(previous.t) > Segmenter.gap, open {
                s += "</trkseg>\n"
                open = false
            }
            if !open {
                s += "<trkseg>\n"
                open = true
            }
            let heart = p.hr.map { "<extensions><gpxtpx:TrackPointExtension><gpxtpx:hr>\($0)</gpxtpx:hr></gpxtpx:TrackPointExtension></extensions>" } ?? ""
            s += String(format: "<trkpt lat=\"%.7f\" lon=\"%.7f\"><ele>%.1f</ele><time>%@</time>%@</trkpt>\n",
                        p.lat, p.lon, p.alt, iso.string(from: p.t), heart)
            previous = p
        }
        if open { s += "</trkseg>\n" }
        s += "</trk>\n</gpx>\n"
        return s
    }

    /// The file, in the temporary folder, for the share sheet.
    static func file(_ day: SkiDay) throws -> URL {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("Ski Apex \(f.string(from: day.start)).gpx")
        try document(day).write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    static func title(_ day: SkiDay) -> String {
        let date = day.start.formatted(date: .abbreviated, time: .omitted)
        if let place = day.title { return "\(place) · \(date)" }
        return date
    }

    private static func escape(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
    }
}

/// One line on the map: a run, a lift or the time between, with at most a few hundred points.
struct MapTrack: Identifiable {
    let id: Int
    let kind: SegmentKind
    let number: Int
    let coordinates: [CLLocationCoordinate2D]
    /// The difficulty of the piste of a run, when known: its color on the map.
    var difficulty: String? = nil
    /// The level of the effort of this piece, from 0 to 4 (-1 not known), when the line is
    /// drawn in the colors of the effort (see `Effort.tracks`): nil when it is not.
    var effort: Int? = nil

    static func build(points: [TrackPoint], segments: [Segment], maxPoints: Int = 300) -> [MapTrack] {
        guard !points.isEmpty else { return [] }
        // Before the first stretch is long enough to count, the whole track as it is.
        let parts = segments.isEmpty
            ? [Segment(kind: .idle, start: 0, end: points.count - 1, startTime: points[0].t, endTime: points[points.count - 1].t,
                       distance: 0, drop: 0, gain: 0, maxSpeed: 0, avgSpeed: 0, topAlt: 0, bottomAlt: 0, number: 0)]
            : segments
        return parts.compactMap { seg in
            guard seg.end > seg.start, seg.end < points.count else { return nil }
            let count = seg.end - seg.start + 1
            let step = max(1, count / maxPoints)
            var coords: [CLLocationCoordinate2D] = []
            coords.reserveCapacity(count / step + 2)
            var i = seg.start
            while i <= seg.end {
                coords.append(points[i].coordinate)
                i += step
            }
            if (seg.end - seg.start) % step != 0 { coords.append(points[seg.end].coordinate) }
            return MapTrack(id: seg.start, kind: seg.kind, number: seg.number, coordinates: coords, difficulty: seg.difficulty)
        }
    }
}
