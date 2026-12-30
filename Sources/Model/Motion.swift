import Foundation

// The turns and the jumps of a day, counted from the motion sensors of the iPhone while a run is
// skied. Nothing here knows the sensors: `MotionDetector` is given their readings one by one (by
// `MotionTracker`, or by a test) and says what it found.
//
// They are estimates. The iPhone is in a pocket, not on a ski: what it feels is the body going
// round and pressing, and how well depends on where it is carried.

/// One reading of the motion sensors: about thirty a second.
struct MotionSample {
    /// Seconds from the reference date.
    var t: Double
    /// The force on the iPhone along its three axes, in g, gravity included: 1 in all when it
    /// rests or moves steadily, more in a turn and at a landing, about 0 in the air.
    var fx: Double
    var fy: Double
    var fz: Double
    /// How fast it goes round the vertical, in radians a second: above zero to the left.
    var spin: Double
    /// m/s from the GPS at that moment; below 0 when it is not known.
    var speed: Double
}

/// A turn, as it is kept with the day. Short names, for a day has a few thousand.
struct TurnMark: Codable, Hashable {
    /// Its middle.
    var t: Date
    /// -1 to the left, 1 to the right.
    var s: Int
    /// How long it took, in seconds.
    var d: Double
    /// The strongest force in it, in g.
    var g: Double

    /// How far one leans into a turn that presses that much, in degrees from upright.
    var lean: Double { g > 1 ? acos(1 / g) * 180 / .pi : 0 }
}

/// A jump, as it is kept with the day.
struct JumpMark: Codable, Hashable {
    /// When the snow was left.
    var t: Date
    /// Seconds in the air.
    var a: Double
    /// The force of the landing, in g.
    var g: Double

    /// How high, in meters: what something thrown up reaches when it comes down after that long.
    var height: Double { 9.81 * a * a / 8 }
}

/// The turns and the jumps of a day, in the order they were made.
struct MotionLog: Codable, Hashable {
    var turns: [TurnMark] = []
    var jumps: [JumpMark] = []

    var isEmpty: Bool { turns.isEmpty && jumps.isEmpty }

    /// The turns and jumps given, counted.
    static func count(turns: [TurnMark], jumps: [JumpMark]) -> MotionStats {
        var out = MotionStats()
        out.turns = turns.count
        out.left = turns.filter { $0.s < 0 }.count
        out.right = turns.count - out.left
        if !turns.isEmpty {
            let leans = turns.map(\.lean)
            out.leanAvg = leans.reduce(0, +) / Double(leans.count)
            out.leanMax = leans.max() ?? 0
            out.gMax = turns.map(\.g).max() ?? 0
        }
        out.jumps = jumps.count
        out.airTotal = jumps.reduce(0) { $0 + $1.a }
        out.airMax = jumps.map(\.a).max() ?? 0
        out.highest = jumps.map(\.height).max() ?? 0
        return out
    }

    /// What was made between two moments: in one run.
    func stats(from start: Date, to end: Date) -> MotionStats {
        Self.count(turns: turns.filter { $0.t >= start && $0.t <= end }, jumps: jumps.filter { $0.t >= start && $0.t <= end })
    }

    /// What was made in the runs of a day.
    func stats(in segments: [Segment]) -> MotionStats {
        let runs = kept(in: segments)
        return Self.count(turns: runs.turns, jumps: runs.jumps)
    }

    /// Only what happened during a run: going round in the queue is not a turn on skis.
    func kept(in segments: [Segment]) -> MotionLog {
        let runs = segments.filter { $0.kind == .run && $0.startTime <= $0.endTime }.map { $0.startTime...$0.endTime }
        func inRun(_ t: Date) -> Bool { runs.contains { $0.contains(t) } }
        return MotionLog(turns: turns.filter { inRun($0.t) }, jumps: jumps.filter { inRun($0.t) })
    }
}

/// The turns and the jumps of a run or of a day, counted.
struct MotionStats: Hashable {
    var turns = 0
    var left = 0
    var right = 0
    /// How far the turns leaned, in degrees: on average and the deepest.
    var leanAvg = 0.0
    var leanMax = 0.0
    /// The strongest force in a turn, in g.
    var gMax = 0.0
    var jumps = 0
    /// Seconds in the air: all the jumps together, and the longest.
    var airTotal = 0.0
    var airMax = 0.0
    /// The highest jump, in meters.
    var highest = 0.0

    var isEmpty: Bool { turns == 0 && jumps == 0 }
}

/// The turns and the jumps of a day in a few numbers: for the list of the days and the records.
struct MoveNote: Codable, Hashable {
    /// Turns.
    var c: Int
    /// The deepest lean, in degrees.
    var l: Double
    /// Jumps.
    var j: Int
    /// The longest time in the air, in seconds.
    var a: Double

    /// The highest jump, in meters.
    var highest: Double { 9.81 * a * a / 8 }

    /// nil for a day the motion sensors counted nothing in.
    static func of(_ day: SkiDay) -> MoveNote? {
        guard let log = day.motion, !log.isEmpty else { return nil }
        let stats = log.stats(in: day.segments)
        guard !stats.isEmpty else { return nil }
        return MoveNote(c: stats.turns, l: (stats.leanMax * 10).rounded() / 10, j: stats.jumps, a: stats.airMax)
    }
}

/// Finds the turns and the jumps in the readings of the motion sensors, as they come.
///
/// A turn is the body going round to one side, from when it does so faster than a slow look
/// around until it stops or goes the other way: counted when it went round by twenty degrees at
/// least, at skiing speed. The force of a turn is the strongest it pressed with, smoothed, so
/// that the chatter of the snow does not count.
/// A jump is the iPhone weighing nothing for a third of a second or more, and then landing.
struct MotionDetector {
    /// Radians a second: where a turn begins, and where it ends.
    static let turnOn = 0.25
    static let turnOff = 0.10
    /// The least a turn goes round, in radians, and the least it gets to, in radians a second.
    static let minAngle = 0.35
    static let minPeak = 0.35
    /// Seconds a turn lasts: under the first it is a jolt, over the second a long bend of the piste.
    static let minTurn = 0.4
    static let maxTurn = 15.0
    /// m/s: slower than this is the queue, not a run.
    static let minSpeed = 2.5
    /// A turn broken by a bump for less than this many seconds is one turn.
    static let bridge = 0.4
    /// Seconds over which the going round and the force are smoothed.
    static let spinSmoothing = 0.25
    static let forceSmoothing = 0.3
    /// g: under this the iPhone is falling.
    static let fall = 0.35
    /// Seconds in the air that make a jump: shorter is a bump, longer is not skiing.
    static let minAir = 0.35
    static let maxAir = 5.0
    /// g: the least a landing presses, and within how many seconds of the fall it comes.
    static let minLanding = 1.5
    static let landWithin = 0.4
    /// Seconds: a moment of weight this short does not end a fall (the pocket flaps).
    static let flutter = 0.08
    /// m/s at the take off: slower, it is the iPhone dropped, not a jump.
    static let minJumpSpeed = 3.0
    /// Readings further apart than this are not one stretch: the sensors were off in between.
    static let pause = 0.5

    /// What was found and not yet taken with `drain()`.
    private(set) var turns: [TurnMark] = []
    private(set) var jumps: [JumpMark] = []

    /// A turn while it is made.
    private struct Arc {
        var side: Int
        var start: Double
        var end: Double
        var angle: Double
        var peak: Double
        var force: Double
        var speedSum: Double
        var speedCount: Int
    }

    /// A fall that ended, until its landing is seen.
    private struct Landing {
        var start: Double
        var air: Double
        var until: Double
        var peak: Double
    }

    private var last: Double?
    private var spin = 0.0
    private var fx = 0.0
    private var fy = 0.0
    private var fz = 0.0
    /// The turn going on, and the one just over: it waits a moment, for after a bump it may go on.
    private var current: Arc?
    private var held: Arc?
    private var airStart: Double?
    private var airLast = 0.0
    private var airSpeed = -1.0
    /// The strongest force since the last moment of fall.
    private var afterAir = 0.0
    private var touchdown: Landing?

    mutating func add(_ s: MotionSample) {
        if let before = last {
            // Out of order: left out.
            if s.t <= before { return }
            if s.t - before > Self.pause { finish() }
        }
        guard let before = last else {
            last = s.t
            spin = s.spin
            fx = s.fx
            fy = s.fy
            fz = s.fz
            return
        }
        let dt = s.t - before
        last = s.t
        let raw = (s.fx * s.fx + s.fy * s.fy + s.fz * s.fz).squareRoot()
        let slow = dt / (Self.spinSmoothing + dt)
        spin += slow * (s.spin - spin)
        let soft = dt / (Self.forceSmoothing + dt)
        fx += soft * (s.fx - fx)
        fy += soft * (s.fy - fy)
        fz += soft * (s.fz - fz)
        let force = (fx * fx + fy * fy + fz * fz).squareRoot()

        // In the air, or just down from it.
        if raw < Self.fall {
            if airStart == nil {
                settle()
                airStart = s.t
                airSpeed = s.speed
            }
            airLast = s.t
            afterAir = 0
        } else if let began = airStart {
            afterAir = max(afterAir, raw)
            if s.t - airLast > Self.flutter {
                airStart = nil
                // Going round in the air is forgotten at the landing: it is not the start of a turn.
                spin = s.spin
                let air = airLast - began
                if air >= Self.minAir, air <= Self.maxAir, airSpeed >= Self.minJumpSpeed {
                    touchdown = Landing(start: began, air: air, until: airLast + Self.landWithin, peak: afterAir)
                }
            }
        }
        if var down = touchdown {
            down.peak = max(down.peak, raw)
            touchdown = down
            if s.t > down.until { settle() }
        }

        // Going round. Not in the air: a spin up there is not a turn on the snow.
        let airborne = airStart != nil
        let turning = abs(spin)
        let side = spin > 0 ? 1 : -1
        if var arc = current {
            if !airborne, side == arc.side, turning >= Self.turnOff {
                arc.angle += turning * dt
                arc.end = s.t
                arc.peak = max(arc.peak, turning)
                arc.force = max(arc.force, force)
                if s.speed >= 0 {
                    arc.speedSum += s.speed
                    arc.speedCount += 1
                }
                current = arc
            } else {
                current = nil
                flush()
                held = arc
            }
        }
        if current == nil, !airborne, turning >= Self.turnOn {
            var arc = Arc(side: side, start: s.t, end: s.t, angle: 0, peak: turning, force: force, speedSum: 0, speedCount: 0)
            if s.speed >= 0 {
                arc.speedSum = s.speed
                arc.speedCount = 1
            }
            if let waiting = held, waiting.side == side, s.t - waiting.end <= Self.bridge {
                // The same turn, after a bump: it goes on.
                arc.start = waiting.start
                arc.angle = waiting.angle
                arc.peak = max(arc.peak, waiting.peak)
                arc.force = max(arc.force, waiting.force)
                arc.speedSum += waiting.speedSum
                arc.speedCount += waiting.speedCount
                held = nil
            } else {
                flush()
            }
            current = arc
        }
        if let waiting = held, s.t - waiting.end > Self.bridge { flush() }
    }

    /// The sensors stop, or were off for a while: what was going on is over.
    mutating func finish() {
        if let arc = current {
            current = nil
            flush()
            held = arc
        }
        flush()
        // A fall still going on is not a jump: nobody saw it land.
        airStart = nil
        settle()
        last = nil
    }

    /// What was found since the last time this was asked.
    mutating func drain() -> MotionLog {
        let out = MotionLog(turns: turns, jumps: jumps)
        turns.removeAll(keepingCapacity: true)
        jumps.removeAll(keepingCapacity: true)
        return out
    }

    /// The turn that waited goes into the list, when it was one.
    private mutating func flush() {
        guard let arc = held else { return }
        held = nil
        let seconds = arc.end - arc.start
        guard arc.angle >= Self.minAngle, arc.peak >= Self.minPeak, seconds >= Self.minTurn, seconds <= Self.maxTurn,
              arc.speedCount > 0, arc.speedSum / Double(arc.speedCount) >= Self.minSpeed else { return }
        turns.append(TurnMark(t: Date(timeIntervalSinceReferenceDate: Self.hundredth((arc.start + arc.end) / 2)),
                              s: arc.side > 0 ? -1 : 1, d: Self.hundredth(seconds), g: Self.hundredth(min(4, max(1, arc.force)))))
    }

    /// The fall that waited for its landing becomes a jump, when it landed.
    private mutating func settle() {
        guard let down = touchdown else { return }
        touchdown = nil
        guard down.peak >= Self.minLanding else { return }
        jumps.append(JumpMark(t: Date(timeIntervalSinceReferenceDate: Self.hundredth(down.start)), a: Self.hundredth(down.air),
                              g: Self.hundredth(min(9, down.peak))))
    }

    private static func hundredth(_ x: Double) -> Double { (x * 100).rounded() / 100 }
}
