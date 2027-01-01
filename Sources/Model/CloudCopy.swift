import Foundation
import Observation

/// A copy of the days in iCloud, in the app's own folder there: every day saved on this iPhone
/// goes up, every day saved on another one comes down, and a day deleted on one is deleted on
/// the others. Only in the builds signed with iCloud; in the others it says that it cannot,
/// and nothing leaves the iPhone. The heart rate of a day does not go there (see `HeartOut`).
@Observable final class CloudCopy {
    static let shared = CloudCopy()

    enum State: Equatable {
        /// Not turned on.
        case off
        /// This build has no iCloud, or the iPhone is not signed in to it.
        case unavailable
        case working
        case done
        case failed(String)
    }

    private(set) var state = State.off
    private(set) var last: Date?
    /// What the last pass found and did.
    private(set) var outcome = Outcome()

    /// What a pass did: days copied up and down, days deleted on each side, days still on their
    /// way down from iCloud, and how many days are in iCloud now.
    struct Outcome: Equatable {
        var up = 0
        var down = 0
        var removedThere = 0
        var removedHere = 0
        var waiting = 0
        var inCloud = 0
        /// Days of iCloud that had their heart rate there, and no longer have it.
        var cleaned = 0
        /// Days of iCloud that were to be read for that and are not downloaded yet.
        var unread = 0

        /// The days of this iPhone are not what they were: the list is to be read again.
        var changedHere: Bool { down > 0 || removedHere > 0 }
    }

    /// The file, in both folders, with the days deleted on purpose and when.
    static let deletedFile = "cancellate.json"

    static var isOn: Bool { UserDefaults.standard.bool(forKey: Prefs.cloud) }

    /// The folder of the days in iCloud. nil when this build has no iCloud or the iPhone is not
    /// signed in. Asked away from the main thread, as Apple wants.
    static func folder() async -> URL? {
        await Task.detached(priority: .utility) {
            FileManager.default.url(forUbiquityContainerIdentifier: nil)?
                .appendingPathComponent("Documents", isDirectory: true)
                .appendingPathComponent("Giornate", isDirectory: true)
        }.value
    }

    /// Brings the days of this iPhone and the ones in iCloud level, if the copy is on.
    @MainActor func sync(_ library: Library) async {
        guard Self.isOn, !Demo.isOn else {
            state = .off
            return
        }
        guard state != .working else { return }
        state = .working
        guard let cloud = await Self.folder() else {
            state = .unavailable
            return
        }
        let local = library.folder
        // Once on every iPhone, all that iCloud has is read: the copies made before 1.0.0 have
        // the heart rate of their days, which is taken out of there.
        let cleaning = !UserDefaults.standard.bool(forKey: Prefs.cloudHeartOut)
        do {
            let result = try await Task.detached(priority: .utility) {
                try CloudCopy.level(local: local, cloud: cloud, cleaning: cleaning)
            }.value
            if cleaning, result.waiting == 0, result.unread == 0 { UserDefaults.standard.set(true, forKey: Prefs.cloudHeartOut) }
            if result.changedHere { library.reload() }
            outcome = result
            last = Date()
            state = .done
        } catch {
            // Stopped half way: the days that did come down are to be in the list all the same.
            library.reload()
            state = .failed(error.localizedDescription)
        }
    }

    /// Turned off: nothing is asked any more. What is in iCloud stays there.
    @MainActor func stop() {
        state = .off
    }

    // MARK: Two folders brought level

    /// The identifier of the day a file holds, when its name is one.
    static func dayID(_ url: URL) -> String? {
        guard url.pathExtension == "json" else { return nil }
        let name = url.deletingPathExtension().lastPathComponent
        return UUID(uuidString: name) == nil ? nil : name
    }

    /// The days deleted on purpose, as a folder remembers them: identifier and when, in seconds.
    static func deleted(in dir: URL) -> [String: Double] {
        guard let data = try? Data(contentsOf: dir.appendingPathComponent(deletedFile)) else { return [:] }
        return (try? JSONDecoder().decode([String: Double].self, from: data)) ?? [:]
    }

    private static func write(_ deleted: [String: Double], in dir: URL) {
        // Kept for a year and a bit: an iPhone not opened for longer brings its days back.
        let old = Date().timeIntervalSince1970 - 400 * 86_400
        let kept = deleted.filter { $0.value > old }
        guard kept != Self.deleted(in: dir) else { return }
        if let data = try? JSONEncoder().encode(kept) { try? data.write(to: dir.appendingPathComponent(deletedFile), options: .atomic) }
    }

    /// Remembers that a day was deleted on purpose, so that a copy elsewhere does not bring it back.
    static func bury(_ id: UUID, in dir: URL, at date: Date = Date()) {
        var all = deleted(in: dir)
        all[id.uuidString] = date.timeIntervalSince1970
        write(all, in: dir)
    }

    /// Whether a file of iCloud is here in full and can be read without waiting.
    static func ready(_ url: URL) -> Bool {
        guard let values = try? url.resourceValues(forKeys: [.isUbiquitousItemKey, .ubiquitousItemDownloadingStatusKey]),
              values.isUbiquitousItem == true else { return true }
        if values.ubiquitousItemDownloadingStatus == .current { return true }
        try? FileManager.default.startDownloadingUbiquitousItem(at: url)
        return false
    }

    /// Every day in one folder and not in the other is copied across; of a day in both, the one
    /// changed last wins; a day deleted on purpose goes from both, unless it was saved again
    /// after. `ready` tells whether a file of the second folder can be read now.
    ///
    /// The second folder never gets the heart rate of a day: it goes there without, a day that
    /// comes from there keeps the one the first folder had of it, and what the second folder
    /// has with a heart rate loses it as soon as it is read. `cleaning` reads for that also the
    /// days that are the same on both sides, which otherwise are not opened.
    static func level(local: URL, cloud: URL, cleaning: Bool = false, ready: (URL) -> Bool = CloudCopy.ready) throws -> Outcome {
        let fm = FileManager.default
        try fm.createDirectory(at: cloud, withIntermediateDirectories: true)
        var out = Outcome()

        func modified(_ url: URL) -> Double {
            ((try? fm.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        }
        func days(in dir: URL) -> [String: URL] {
            var found: [String: URL] = [:]
            for url in (try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? [] {
                if let id = dayID(url) { found[id] = url }
            }
            return found
        }
        /// A file written from another keeps the date that one was changed: the two stay the same.
        func date(of source: URL, on target: URL) {
            try? fm.setAttributes([.modificationDate: Date(timeIntervalSince1970: modified(source))], ofItemAtPath: target.path)
        }
        /// A day of this iPhone into iCloud, without its heart rate. false when it has one that
        /// cannot be taken out (a file that is no longer a day): that one stays here.
        func up(_ source: URL, to target: URL) throws -> Bool {
            guard let data = HeartOut.without(try Data(contentsOf: source)) else { return false }
            try data.write(to: target, options: .atomic)
            date(of: source, on: target)
            return true
        }
        /// What iCloud has of a day loses the heart rate, if it has it: a copy made before 1.0.0,
        /// or by an older version of the app on another iPhone. Its date stays.
        func clean(_ file: URL, _ data: Data) {
            guard HeartOut.isIn(data), let bare = HeartOut.without(data), bare != data else { return }
            let changed = Date(timeIntervalSince1970: modified(file))
            guard (try? bare.write(to: file, options: .atomic)) != nil else { return }
            try? fm.setAttributes([.modificationDate: changed], ofItemAtPath: file.path)
            out.cleaned += 1
        }
        /// A day of iCloud onto this iPhone, with the heart rate this iPhone had of it.
        func down(_ source: URL, to target: URL) throws {
            let theirs = try Data(contentsOf: source)
            let mine = try? Data(contentsOf: target)
            try (mine.map { HeartOut.kept(from: $0, in: theirs) } ?? theirs).write(to: target, options: .atomic)
            date(of: source, on: target)
            clean(source, theirs)
        }

        // The days of iCloud not downloaded yet: asked for, and counted as on their way.
        for url in (try? fm.contentsOfDirectory(at: cloud, includingPropertiesForKeys: nil, options: [])) ?? [] {
            let name = url.lastPathComponent
            guard name.hasPrefix("."), name.hasSuffix(".icloud") else { continue }
            let real = cloud.appendingPathComponent(String(name.dropFirst().dropLast(7)))
            guard dayID(real) != nil else { continue }
            try? fm.startDownloadingUbiquitousItem(at: real)
            out.waiting += 1
        }

        // The list of the days deleted on purpose, as iCloud has it. Without it a day deleted
        // on another iPhone would look like a new one of this iPhone and go back up: while it
        // is not here yet it is asked for, and nothing is moved.
        let list = cloud.appendingPathComponent(deletedFile)
        let listOnItsWay = fm.fileExists(atPath: cloud.appendingPathComponent(".\(deletedFile).icloud").path)
        if listOnItsWay || (fm.fileExists(atPath: list.path) && !ready(list)) {
            try? fm.startDownloadingUbiquitousItem(at: list)
            out.waiting += 1
            out.inCloud = days(in: cloud).count
            return out
        }

        var here = days(in: local)
        var there = days(in: cloud)

        // Deleted on purpose, on this iPhone or on another one.
        var gone = deleted(in: local).merging(deleted(in: cloud)) { max($0, $1) }
        // Deleted and then saved again: no longer in the lists.
        var back: Set<String> = []
        for (id, at) in gone {
            let copies = [here[id], there[id]].compactMap { $0 }
            if copies.contains(where: { modified($0) > at + 1 }) {
                // Saved again after: it is back.
                gone[id] = nil
                back.insert(id)
                continue
            }
            if let file = here[id] {
                try? fm.removeItem(at: file)
                here[id] = nil
                out.removedHere += 1
            }
            if let file = there[id] {
                try? fm.removeItem(at: file)
                there[id] = nil
                out.removedThere += 1
            }
        }

        for (id, mine) in here {
            guard let theirs = there[id] else {
                if try up(mine, to: cloud.appendingPathComponent(mine.lastPathComponent)) { out.up += 1 }
                continue
            }
            let a = modified(mine), b = modified(theirs)
            guard abs(a - b) > 2 else {
                // The same on both sides, and not opened: but for the once that all is read.
                if cleaning {
                    if ready(theirs), let data = try? Data(contentsOf: theirs) { clean(theirs, data) } else { out.unread += 1 }
                }
                continue
            }
            guard ready(theirs) else {
                out.waiting += 1
                continue
            }
            // Changed on one side: unless the two are the same anyway, but for the heart rate
            // that stays here.
            if let x = try? Data(contentsOf: mine), let y = try? Data(contentsOf: theirs) {
                var same = x == y
                if !same, let p = HeartOut.without(x), let q = HeartOut.without(y) { same = p == q }
                if same {
                    clean(theirs, y)
                    continue
                }
            }
            if a > b {
                if try up(mine, to: theirs) { out.up += 1 }
            } else {
                try down(theirs, to: mine)
                out.down += 1
            }
        }
        for (id, theirs) in there where here[id] == nil {
            guard ready(theirs) else {
                out.waiting += 1
                continue
            }
            try down(theirs, to: local.appendingPathComponent(theirs.lastPathComponent))
            out.down += 1
        }

        // The lists as they are now, not as they were when this began: a day deleted here, or
        // on another iPhone, while the files were moved is in them and must stay there.
        func current(_ dir: URL) -> [String: Double] {
            var all = gone.merging(deleted(in: dir)) { max($0, $1) }
            for id in back { all[id] = nil }
            return all
        }
        write(current(local), in: local)
        write(current(cloud), in: cloud)
        out.inCloud = days(in: cloud).count
        return out
    }
}

// MARK: The heart rate stays out of iCloud

/// The heart rate of a day comes from Apple Health, and what comes from there may not be kept in
/// iCloud (App Store Review Guideline 5.1.3): the beats of the points and the two numbers of the
/// day. A day goes up without them, and keeps them on the iPhone that has them.
///
/// They are cut out of the text of the file, which is otherwise left as it is: the numbers stay
/// written as they were, and what a later version of the app adds to a day is not lost by an
/// earlier one.
enum HeartOut {
    /// The names it has in a file: `TrackPoint.hr`, `SkiDay.heartAvg` and `SkiDay.heartMax`.
    static let names: Set<String> = ["hr", "heartAvg", "heartMax"]
    private static let keys: [[UInt8]] = names.sorted().map { Array("\"\($0)\"".utf8) }
    private static let space: Set<UInt8> = [0x20, 0x09, 0x0D, 0x0A]
    private static let number = Set("-+0123456789.eE".utf8)
    private static let null = Array("null".utf8)

    /// Whether a text may have it: the names are there. A day that has none is not read further.
    static func isIn(_ data: Data) -> Bool {
        keys.contains { data.range(of: Data($0)) != nil }
    }

    /// The text of a day without its heart rate; the same text when it has none. nil when it
    /// has one that cannot be taken out: a file that is not a day any more.
    static func without(_ data: Data) -> Data? {
        guard isIn(data) else { return data }
        let cut = cutting(data)
        if let parsed = try? JSONSerialization.jsonObject(with: cut), !holds(parsed) { return cut }
        // Written in a way the cutter does not read: taken out of what the text says, and the
        // text written again.
        guard let parsed = try? JSONSerialization.jsonObject(with: data) else { return nil }
        let rest = bare(parsed)
        guard JSONSerialization.isValidJSONObject(rest) else { return nil }
        return try? JSONSerialization.data(withJSONObject: rest)
    }

    /// A day as it comes from iCloud, with the heart rate this iPhone has of it put where the
    /// copy has none: the two numbers of the day and, moment by moment, the beats of its points.
    static func kept(from mine: Data, in theirs: Data) -> Data {
        guard isIn(mine),
              var day = (try? JSONSerialization.jsonObject(with: theirs)) as? [String: Any],
              let old = (try? JSONSerialization.jsonObject(with: mine)) as? [String: Any] else { return theirs }
        var changed = false
        for name in ["heartAvg", "heartMax"] where day[name] == nil {
            if let value = old[name] as? NSNumber {
                day[name] = value
                changed = true
            }
        }
        if var points = day["points"] as? [[String: Any]], let before = old["points"] as? [[String: Any]] {
            var beats: [Double: NSNumber] = [:]
            for point in before {
                if let t = (point["t"] as? NSNumber)?.doubleValue, let hr = point["hr"] as? NSNumber { beats[t] = hr }
            }
            var put = false
            for i in points.indices where points[i]["hr"] == nil {
                if let t = (points[i]["t"] as? NSNumber)?.doubleValue, let hr = beats[t] {
                    points[i]["hr"] = hr
                    put = true
                }
            }
            if put {
                day["points"] = points
                changed = true
            }
        }
        guard changed, JSONSerialization.isValidJSONObject(day), let data = try? JSONSerialization.data(withJSONObject: day) else { return theirs }
        return data
    }

    /// Whether what a text says has any of the names, at any depth.
    private static func holds(_ value: Any) -> Bool {
        if let all = value as? [String: Any] { return all.contains { names.contains($0.key) || holds($0.value) } }
        if let list = value as? [Any] { return list.contains { holds($0) } }
        return false
    }

    /// What a text says without the names, at any depth.
    private static func bare(_ value: Any) -> Any {
        if let all = value as? [String: Any] {
            var out: [String: Any] = [:]
            for (name, inner) in all where !names.contains(name) { out[name] = bare(inner) }
            return out
        }
        if let list = value as? [Any] { return list.map { bare($0) } }
        return value
    }

    /// The end of what begins at the quote at `i`, when it is one of the names with a number or
    /// null after it: the place after its value. nil when it is not.
    private static func member(_ b: [UInt8], at i: Int) -> Int? {
        for key in keys where i + key.count <= b.count && b[i..<(i + key.count)].elementsEqual(key) {
            var j = i + key.count
            while j < b.count, space.contains(b[j]) { j += 1 }
            guard j < b.count, b[j] == 0x3A else { return nil }
            j += 1
            while j < b.count, space.contains(b[j]) { j += 1 }
            if j + null.count <= b.count, b[j..<(j + null.count)].elementsEqual(null) { return j + null.count }
            var k = j
            while k < b.count, number.contains(b[k]) { k += 1 }
            return k > j ? k : nil
        }
        return nil
    }

    /// The text with each of the names cut out where it stands before a number, together with
    /// the comma that went with it. Nothing else is touched.
    static func cutting(_ data: Data) -> Data {
        let b = [UInt8](data)
        var out: [UInt8] = []
        out.reserveCapacity(b.count)
        var i = 0
        var inString = false
        while i < b.count {
            let c = b[i]
            if inString {
                out.append(c)
                // A backslash takes what follows with it: a quote after it does not end the string.
                if c == 0x5C, i + 1 < b.count {
                    out.append(b[i + 1])
                    i += 2
                    continue
                }
                if c == 0x22 { inString = false }
                i += 1
                continue
            }
            if c == 0x22 {
                if let end = member(b, at: i) {
                    var j = out.count - 1
                    while j >= 0, space.contains(out[j]) { j -= 1 }
                    if j >= 0, out[j] == 0x2C {
                        // The comma before it goes with it.
                        out.removeSubrange(j...)
                        i = end
                    } else {
                        // The first of its object: the comma after it goes.
                        var k = end
                        while k < b.count, space.contains(b[k]) { k += 1 }
                        if k < b.count, b[k] == 0x2C {
                            k += 1
                            while k < b.count, space.contains(b[k]) { k += 1 }
                            i = k
                        } else {
                            i = end
                        }
                    }
                    continue
                }
                inString = true
            }
            out.append(c)
            i += 1
        }
        return Data(out)
    }
}
