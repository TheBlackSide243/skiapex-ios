import CoreLocation
import Foundation
import SwiftUI
import UIKit

/// One reading of the heart: when, and how many beats a minute.
struct Beat: Hashable {
    var t: Date
    var bpm: Double
}

/// What the list of the days keeps of the effort of a day: how long in each of the five levels,
/// and its hardest moment. Short names, for it is written for every day.
struct EffortNote: Codable, Hashable {
    /// Seconds in each level, from rest to all out.
    var z: [Double]
    /// From the heart: otherwise worked out from how the day was skied.
    var m: Bool
    /// The most beats a minute of the day, when the heart was read.
    var b: Int?
    /// When the hardest stretch was, how long it lasted and what it was on.
    var t: Date?
    var s: Double?
    var n: String?

    static func of(_ day: SkiDay) -> EffortNote? {
        guard day.points.count > 10, !day.segments.isEmpty else { return nil }
        let reading = Effort.read(day.points, segments: day.segments)
        let peak = Effort.peaks(day.points, segments: day.segments, reading: reading, limit: 1).first
        return EffortNote(z: Effort.seconds(day.points, levels: reading.levels), m: reading.measured,
                          b: reading.measured ? reading.bpm.max().map { Int($0.rounded()) } : nil,
                          t: peak?.start, s: peak?.duration, n: peak?.name)
    }
}

/// How hard each moment of a day was, in five levels from rest to all out. From the heart, where
/// a watch or Apple Health gave it; without it, worked out from how the day was skied: the
/// speed and how tight the turns were going down, rest on the lifts and standing.
enum Effort {
    static let count = 5
    static let labels = ["Riposo", "Leggero", "Medio", "Intenso", "Massimo"]
    /// From rest to all out: none of them the blue, the red or the black of a piste.
    static let hexes: [UInt32] = [0x2bb7a9, 0x7ccf3a, 0xf2b705, 0xf2701d, 0xe0245e]
    static let colors: [Color] = hexes.map { Color(hex: $0) }
    /// Where nothing is known: between two readings too far apart.
    static let unknown = Color(hex: 0x8a93a6)

    static func color(_ level: Int) -> Color {
        (0..<count).contains(level) ? colors[level] : unknown
    }

    /// The most beats a minute of who skis: set in Settings, 185 until then.
    static var top: Double {
        let set = UserDefaults.standard.double(forKey: Prefs.heartTop)
        return set >= 120 && set <= 230 ? set : 185
    }

    /// The line of the day on the map in the colors of the effort, and not of the pistes: on
    /// unless set off.
    static var onMap: Bool { UserDefaults.standard.object(forKey: Prefs.effortTrack) as? Bool ?? true }

    /// Where each level begins, as a share of the most beats a minute.
    static let shares = [0.0, 0.6, 0.7, 0.8, 0.9]

    /// The level of a number of beats a minute.
    static func zone(_ bpm: Double, top: Double) -> Int {
        guard top > 0 else { return 0 }
        let share = bpm / top
        return shares.lastIndex { share >= $0 } ?? 0
    }

    /// The beats a minute of a level, as written: "111–129", "167+".
    static func range(_ level: Int, top: Double) -> String {
        let low = Int((shares[level] * top).rounded())
        if level == count - 1 { return "\(low)+" }
        let high = Int((shares[level + 1] * top).rounded()) - 1
        return level == 0 ? "< \(high + 1)" : "\(low)–\(high)"
    }

    struct Reading {
        /// The level of each point; -1 where nothing is known.
        var levels: [Int]
        /// The beats a minute of each point, below 0 where not known; empty when not measured.
        var bpm: [Double]
        /// From the heart.
        var measured: Bool
    }

    /// Gives the points the beats read at about their time: the closest reading within a few
    /// seconds, or between two readings no more than two minutes apart. A point that has its
    /// own keeps it. Says how many it gave.
    @discardableResult static func stamp(_ points: inout [TrackPoint], with beats: [Beat], near: Double = 10, gap: Double = 120) -> Int {
        let sorted = beats.filter { $0.bpm >= 30 && $0.bpm <= 240 }.sorted { $0.t < $1.t }
        guard !sorted.isEmpty, !points.isEmpty else { return 0 }
        var given = 0
        var k = 0
        for i in points.indices where points[i].hr == nil {
            let t = points[i].t
            while k + 1 < sorted.count, sorted[k + 1].t <= t { k += 1 }
            let before = sorted[k].t <= t ? sorted[k] : nil
            let after = before == nil ? sorted[k] : (k + 1 < sorted.count ? sorted[k + 1] : nil)
            var value: Double?
            if let before, let after, after.t.timeIntervalSince(before.t) <= gap {
                let span = after.t.timeIntervalSince(before.t)
                let f = span > 0 ? t.timeIntervalSince(before.t) / span : 0
                value = before.bpm + (after.bpm - before.bpm) * f
            } else if let before, t.timeIntervalSince(before.t) <= near {
                value = before.bpm
            } else if let after, after.t.timeIntervalSince(t) <= near {
                value = after.bpm
            }
            if let value {
                points[i].hr = Int(value.rounded())
                given += 1
            }
        }
        return given
    }

    /// The level of every point of a day. From the heart when at least a third of the day has
    /// it; worked out from the skiing otherwise.
    static func read(_ points: [TrackPoint], segments: [Segment], top: Double = Effort.top) -> Reading {
        let n = points.count
        guard n > 0 else { return Reading(levels: [], bpm: [], measured: false) }
        let bpm = beats(points)
        if enough(bpm) {
            return Reading(levels: bpm.map { $0 >= 0 ? zone($0, top: top) : -1 }, bpm: bpm, measured: true)
        }
        return Reading(levels: guess(points, segments: segments), bpm: [], measured: false)
    }

    /// Enough of a day has the beats to read its effort from them: a third of it.
    private static func enough(_ bpm: [Double]) -> Bool {
        let known = bpm.reduce(0) { $0 + ($1 >= 0 ? 1 : 0) }
        return known >= 10 && known * 3 >= bpm.count
    }

    /// Whether the effort of these points is read from the heart.
    static func measured(_ points: [TrackPoint]) -> Bool { enough(beats(points)) }

    /// The beats of each point: its own, or between the two closest points that have them when
    /// they are no more than a minute and a half apart. Below 0 where not known.
    static func beats(_ points: [TrackPoint]) -> [Double] {
        var out = [Double](repeating: -1, count: points.count)
        var last: Int?
        for i in points.indices {
            guard let hr = points[i].hr, hr >= 30, hr <= 240 else { continue }
            out[i] = Double(hr)
            if let a = last, i - a > 1 {
                let span = points[i].t.timeIntervalSince(points[a].t)
                if span > 0, span <= 90 {
                    for j in (a + 1)..<i {
                        let f = points[j].t.timeIntervalSince(points[a].t) / span
                        out[j] = out[a] + (out[i] - out[a]) * f
                    }
                }
            }
            last = i
        }
        return out
    }

    /// Without the heart: going down, how fast and how tight the turns (what the legs hold);
    /// on a lift and standing, rest.
    static func guess(_ points: [TrackPoint], segments: [Segment]) -> [Int] {
        let n = points.count
        var load = [Double](repeating: 0, count: n)
        for seg in segments where seg.kind == .run && seg.end < n && seg.end - seg.start >= 2 {
            for i in (seg.start + 1)..<seg.end {
                let a = points[i - 1], b = points[i], c = points[i + 1]
                let dt = c.t.timeIntervalSince(a.t)
                guard dt > 0, dt < 30 else { continue }
                let v = b.speed >= 0 ? b.speed : (Geo.distance(a, b) + Geo.distance(b, c)) / dt
                var turn = abs(Geo.bearing(from: b, to: c) - Geo.bearing(from: a, to: b))
                if turn > 180 { turn = 360 - turn }
                // Standing or crawling, the direction between two fixes means nothing.
                let side = v > 3 ? v * (turn * .pi / 180) / (dt / 2) : 0
                load[i] = min(1, 0.55 * min(1, v / 20) + 0.45 * min(1, side / 6))
            }
        }
        // Over about ten seconds: one sharp fix is not an effort.
        var out = [Int](repeating: 0, count: n)
        for seg in segments where seg.kind == .run && seg.end < n {
            var sum = 0.0, from = seg.start, to = seg.start - 1
            for i in seg.start...seg.end {
                let t = points[i].t
                while to + 1 <= seg.end, points[to + 1].t.timeIntervalSince(t) <= 5 {
                    to += 1
                    sum += load[to]
                }
                while from < i, t.timeIntervalSince(points[from].t) > 5 {
                    sum -= load[from]
                    from += 1
                }
                let mean = to >= from ? sum / Double(to - from + 1) : 0
                out[i] = min(count - 1, max(0, Int(mean * Double(count))))
            }
        }
        return out
    }

    /// Seconds in each level. A hole in the track counts for half a minute at most.
    static func seconds(_ points: [TrackPoint], levels: [Int]) -> [Double] {
        var out = [Double](repeating: 0, count: count)
        guard points.count == levels.count, points.count > 1 else { return out }
        for i in 0..<(points.count - 1) where (0..<count).contains(levels[i]) {
            out[levels[i]] += min(30, max(0, points[i + 1].t.timeIntervalSince(points[i].t)))
        }
        return out
    }

    /// A stretch of the day at its hardest.
    struct Peak: Identifiable, Hashable {
        /// The index of its hardest point.
        let id: Int
        let start: Date
        let duration: Double
        let level: Int
        /// The most beats a minute in it, when the heart was read.
        let bpm: Int?
        let lat: Double
        let lon: Double
        let alt: Double
        /// The piste or the lift it was on, when known.
        let name: String?
        let kind: SegmentKind
        /// The number of the run or of the lift.
        let number: Int
    }

    /// The hardest stretches of a day: where the level was the highest reached (and at least
    /// "medium"), the one with the most beats first, one for each run or lift. Two less than
    /// half a minute apart are one.
    static func peaks(_ points: [TrackPoint], segments: [Segment], reading: Reading, limit: Int = 3) -> [Peak] {
        let levels = reading.levels
        guard points.count == levels.count, let high = levels.max(), high >= 2 else { return [] }
        var spans: [(a: Int, b: Int)] = []
        var i = 0
        while i < levels.count {
            guard levels[i] == high else { i += 1; continue }
            var j = i
            while j + 1 < levels.count, levels[j + 1] == high { j += 1 }
            if let last = spans.last, points[i].t.timeIntervalSince(points[last.b].t) < 30 {
                spans[spans.count - 1].b = j
            } else {
                spans.append((i, j))
            }
            i = j + 1
        }
        func score(_ span: (a: Int, b: Int)) -> Double {
            let seconds = points[span.b].t.timeIntervalSince(points[span.a].t)
            let most = reading.measured ? (reading.bpm[span.a...span.b].max() ?? 0) : 0
            // The most beats first; among equals, and without the heart, the longest.
            return most * 1000 + min(600, seconds)
        }
        var out: [Peak] = []
        // One for each run or lift: its hardest stretch, not three moments of the same descent.
        var taken: Set<Int> = []
        for span in spans.sorted(by: { score($0) > score($1) }) where out.count < limit {
            var at = span.a + (span.b - span.a) / 2
            var most: Int?
            if reading.measured, let best = (span.a...span.b).max(by: { reading.bpm[$0] < reading.bpm[$1] }) {
                at = best
                most = Int(reading.bpm[best].rounded())
            }
            let seg = segments.first { $0.start <= at && at <= $0.end }
            guard taken.insert(seg?.start ?? -1).inserted else { continue }
            out.append(Peak(id: at, start: points[span.a].t, duration: points[span.b].t.timeIntervalSince(points[span.a].t), level: high,
                            bpm: most, lat: points[at].lat, lon: points[at].lon, alt: points[at].alt, name: seg?.name,
                            kind: seg?.kind ?? .idle, number: seg?.number ?? 0))
        }
        return out
    }

    /// The lines of a day for the map, cut where the level changes: each piece in the color of
    /// its level. The pieces share a point, so that the line has no holes.
    static func tracks(points: [TrackPoint], segments: [Segment], maxPoints: Int = 300, top: Double = Effort.top) -> [MapTrack] {
        guard !points.isEmpty else { return [] }
        let levels = read(points, segments: segments, top: top).levels
        let parts = segments.isEmpty
            ? [Segment(kind: .idle, start: 0, end: points.count - 1, startTime: points[0].t, endTime: points[points.count - 1].t,
                       distance: 0, drop: 0, gain: 0, maxSpeed: 0, avgSpeed: 0, topAlt: 0, bottomAlt: 0, number: 0)]
            : segments
        var out: [MapTrack] = []
        for seg in parts where seg.end > seg.start && seg.end < points.count {
            let step = max(1, (seg.end - seg.start + 1) / maxPoints)
            var picked = Array(stride(from: seg.start, through: seg.end, by: step))
            if picked.last != seg.end { picked.append(seg.end) }
            var coords: [CLLocationCoordinate2D] = []
            var level = levels[seg.start]
            var first = seg.start
            for i in picked {
                if levels[i] != level, coords.count > 0 {
                    coords.append(points[i].coordinate)
                    out.append(MapTrack(id: first, kind: seg.kind, number: seg.number, coordinates: coords, difficulty: seg.difficulty, effort: level))
                    coords = []
                    first = i
                    level = levels[i]
                }
                coords.append(points[i].coordinate)
            }
            if coords.count > 1 {
                out.append(MapTrack(id: first, kind: seg.kind, number: seg.number, coordinates: coords, difficulty: seg.difficulty, effort: level))
            }
        }
        return out
    }

    /// The lines of a day as the map draws them now: in the colors of the effort, or each run
    /// in the color of its piste, as chosen in Settings.
    static func lines(points: [TrackPoint], segments: [Segment]) -> [MapTrack] {
        onMap ? tracks(points: points, segments: segments) : MapTrack.build(points: points, segments: segments)
    }
}
