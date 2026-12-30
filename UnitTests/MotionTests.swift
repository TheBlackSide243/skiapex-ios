import XCTest
@testable import SkiApex

/// What came with 0.14.0: the turns and the jumps counted from the motion sensors of the iPhone.
/// The readings here are made up: a turn is the iPhone going round one way and pressing harder,
/// a jump is the iPhone weighing nothing and then landing.
final class MotionTests: XCTestCase {
    /// Made-up readings, thirty a second: straight stretches, turns and jumps one after the other.
    private struct Ride {
        static let rate = 30.0
        var t = 1000.0
        var samples: [MotionSample] = []

        mutating func put(_ force: Double, spin: Double, speed: Double, tilt: Double = 0) {
            samples.append(MotionSample(t: t, fx: force * sin(tilt), fy: 0, fz: force * cos(tilt), spin: spin, speed: speed))
            t += 1 / Self.rate
        }

        mutating func straight(_ seconds: Double, speed: Double = 12) {
            for _ in 0..<Int(seconds * Self.rate) { put(1, spin: 0, speed: speed) }
        }

        /// `side`: -1 to the left, 1 to the right. `rate`: how fast it goes round at its middle.
        mutating func turn(_ side: Int, seconds: Double, rate: Double, g: Double, speed: Double = 12) {
            let n = Int(seconds * Self.rate)
            for i in 0..<n {
                let wave = sin(Double.pi * (Double(i) + 0.5) / Double(n))
                put(1 + (g - 1) * wave, spin: -Double(side) * rate * wave, speed: speed, tilt: 0.3 * wave)
            }
        }

        /// In the air for so many seconds, then three readings of landing.
        mutating func jump(_ seconds: Double, landing: Double = 2.6, speed: Double = 12, spin: Double = 0) {
            for _ in 0..<Int(seconds * Self.rate) { put(0.06, spin: spin, speed: speed) }
            for _ in 0..<3 { put(landing, spin: 0, speed: speed) }
        }
    }

    private func found(_ samples: [MotionSample]) -> MotionLog {
        var detector = MotionDetector()
        for sample in samples { detector.add(sample) }
        detector.finish()
        return detector.drain()
    }

    private func linked(_ count: Int, speed: Double = 12) -> Ride {
        var ride = Ride()
        ride.straight(2, speed: speed)
        for i in 0..<count { ride.turn(i % 2 == 0 ? -1 : 1, seconds: 2, rate: 0.9, g: 1.6, speed: speed) }
        ride.straight(2, speed: speed)
        return ride
    }

    func testLinkedTurnsAreCountedEachWithItsSide() {
        let log = found(linked(8).samples)
        XCTAssertEqual(log.turns.map(\.s), [-1, 1, -1, 1, -1, 1, -1, 1], "left, right, left…")
        XCTAssertTrue(log.jumps.isEmpty)
        for turn in log.turns {
            XCTAssertEqual(turn.d, 1.75, accuracy: 0.15, "two seconds less its slow ends")
            // 1.6 g at the most, a little less once smoothed: about fifty degrees of lean.
            XCTAssertEqual(turn.g, 1.54, accuracy: 0.03)
            XCTAssertEqual(turn.lean, 49.5, accuracy: 1.5)
        }
        // In the order they were made, each with the time of its middle.
        let times = log.turns.map { $0.t.timeIntervalSinceReferenceDate }
        XCTAssertEqual(times, times.sorted())
        XCTAssertEqual(times[0], 1003.25, accuracy: 0.1)
        XCTAssertEqual(times[7], 1017.35, accuracy: 0.1)
        let stats = MotionLog.count(turns: log.turns, jumps: log.jumps)
        XCTAssertEqual(stats.turns, 8)
        XCTAssertEqual(stats.left, 4)
        XCTAssertEqual(stats.right, 4)
        XCTAssertEqual(stats.leanMax, 49.5, accuracy: 1.5)
        XCTAssertEqual(stats.leanAvg, 49.5, accuracy: 1.5)
        XCTAssertEqual(stats.gMax, 1.54, accuracy: 0.03)
    }

    func testGoingRoundInTheQueueIsNotATurn() {
        XCTAssertTrue(found(linked(8, speed: 0.8).samples).isEmpty, "slower than a walk")
        XCTAssertTrue(found(linked(8, speed: -1).samples).isEmpty, "with no speed from the GPS nothing is counted")
    }

    func testWhatIsTooSmallOrTooSlowIsNotATurn() {
        var wiggles = Ride()
        wiggles.straight(2)
        for i in 0..<10 { wiggles.turn(i % 2 == 0 ? -1 : 1, seconds: 0.5, rate: 0.3, g: 1.1) }
        wiggles.straight(1)
        XCTAssertTrue(found(wiggles.samples).isEmpty)
        // A slow look around.
        var look = Ride()
        look.straight(2)
        look.turn(1, seconds: 4, rate: 0.2, g: 1)
        look.straight(1)
        XCTAssertTrue(found(look.samples).isEmpty)
    }

    func testATurnBrokenByABumpIsOneTurn() {
        var ride = Ride()
        ride.straight(1)
        let n = Int(2.4 * Ride.rate)
        for i in 0..<n {
            let wave = sin(Double.pi * (Double(i) + 0.5) / Double(n))
            // Four readings of almost no weight in its middle.
            if (34..<38).contains(i) {
                ride.put(0.2, spin: -0.9 * wave, speed: 12)
            } else {
                ride.put(1 + 0.7 * wave, spin: -0.9 * wave, speed: 12)
            }
        }
        ride.straight(2)
        let log = found(ride.samples)
        XCTAssertEqual(log.turns.count, 1)
        XCTAssertEqual(log.turns.first?.s, 1)
        XCTAssertEqual(log.turns.first?.d ?? 0, 2.2, accuracy: 0.15)
        XCTAssertTrue(log.jumps.isEmpty, "a bump of a tenth of a second is not a jump")
        // The same side again after a whole second: two turns.
        var two = Ride()
        two.straight(1)
        two.turn(1, seconds: 1.2, rate: 0.9, g: 1.5)
        two.straight(1)
        two.turn(1, seconds: 1.2, rate: 0.9, g: 1.5)
        two.straight(1)
        XCTAssertEqual(found(two.samples).turns.map(\.s), [1, 1])
    }

    func testAJumpIsFoundWithItsTimeInTheAir() throws {
        var ride = Ride()
        ride.straight(2)
        ride.turn(1, seconds: 1.5, rate: 0.8, g: 1.5)
        ride.straight(0.5)
        // Eight tenths in the air, spinning: the spin is not a turn.
        ride.jump(0.8, landing: 3.1, speed: 14, spin: 4)
        ride.straight(2)
        ride.turn(-1, seconds: 1.5, rate: 0.8, g: 1.5)
        ride.straight(1)
        let log = found(ride.samples)
        XCTAssertEqual(log.turns.map(\.s), [1, -1])
        XCTAssertEqual(log.jumps.count, 1)
        let jump = try XCTUnwrap(log.jumps.first)
        XCTAssertEqual(jump.t.timeIntervalSinceReferenceDate, 1004, accuracy: 0.05)
        XCTAssertEqual(jump.a, 0.77, accuracy: 0.04)
        XCTAssertEqual(jump.g, 3.1, accuracy: 0.01)
        // What is thrown up and comes down after 0.77 s went 73 cm high.
        XCTAssertEqual(jump.height, 0.73, accuracy: 0.08)
        let stats = MotionLog.count(turns: log.turns, jumps: log.jumps)
        XCTAssertEqual(stats.jumps, 1)
        XCTAssertEqual(stats.airMax, jump.a)
        XCTAssertEqual(stats.airTotal, jump.a)
        XCTAssertEqual(stats.highest, jump.height)
    }

    func testTwoJumpsOneAfterTheOther() {
        var ride = Ride()
        ride.straight(1)
        ride.jump(0.5)
        ride.straight(0.3)
        ride.jump(0.7, landing: 2.2)
        ride.straight(1)
        let log = found(ride.samples)
        XCTAssertEqual(log.jumps.count, 2)
        XCTAssertEqual(log.jumps.first?.a ?? 0, 0.47, accuracy: 0.04)
        XCTAssertEqual(log.jumps.last?.a ?? 0, 0.67, accuracy: 0.04)
        XCTAssertEqual(log.jumps.last?.g ?? 0, 2.2, accuracy: 0.01)
    }

    func testWhatIsNotAJump() {
        // Two tenths with no weight: a bump. Then a longer fall that ends softly: no landing.
        var soft = Ride()
        soft.straight(1)
        soft.jump(0.2)
        soft.straight(2)
        for _ in 0..<Int(0.6 * Ride.rate) { soft.put(0.06, spin: 0, speed: 12) }
        soft.straight(2)
        XCTAssertTrue(found(soft.samples).jumps.isEmpty)
        // The iPhone dropped while standing.
        var dropped = Ride()
        dropped.straight(1, speed: 0.5)
        dropped.jump(0.6, speed: 0.5)
        dropped.straight(1, speed: 0.5)
        XCTAssertTrue(found(dropped.samples).jumps.isEmpty)
        // Six seconds with no weight is not skiing.
        var long = Ride()
        long.straight(1)
        long.jump(6)
        long.straight(1)
        XCTAssertTrue(found(long.samples).jumps.isEmpty)
        // Still in the air when the sensors stop: nobody saw it land.
        var cut = Ride()
        cut.straight(1)
        for _ in 0..<Int(0.8 * Ride.rate) { cut.put(0.06, spin: 0, speed: 12) }
        XCTAssertTrue(found(cut.samples).jumps.isEmpty)
    }

    func testTheSensorsOffBetweenTwoRuns() {
        var ride = Ride()
        ride.straight(1)
        ride.turn(1, seconds: 2, rate: 0.9, g: 1.5)
        // A minute on a lift: what was going on is over, the next turn is another one.
        ride.t += 60
        ride.turn(-1, seconds: 2, rate: 0.9, g: 1.5)
        ride.straight(1)
        let log = found(ride.samples)
        XCTAssertEqual(log.turns.map(\.s), [1, -1])
        XCTAssertGreaterThan(log.turns[1].t.timeIntervalSince(log.turns[0].t), 55)
        // Every reading given twice: the second time it is left out.
        let once = linked(4).samples
        XCTAssertEqual(found(once.flatMap { [$0, $0] }), found(once))
    }

    func testNoisyReadingsGiveAboutTheSameCount() {
        var ride = Ride()
        ride.straight(2)
        for i in 0..<40 {
            ride.turn(i % 2 == 0 ? -1 : 1, seconds: 1.2 + Double(i % 5) * 0.5, rate: 0.7 + Double(i % 3) * 0.3, g: 1.3 + Double(i % 4) * 0.25)
        }
        ride.straight(2)
        let clean = found(ride.samples)
        XCTAssertEqual(clean.turns.count, 40)
        XCTAssertEqual(clean.turns.filter { $0.s < 0 }.count, 20)
        // The chatter of the snow on every reading: a quarter of a g, a third of a radian a second.
        var rng = SkiSim.Random(state: 5)
        var noisy: [MotionSample] = []
        for sample in ride.samples {
            var s = sample
            s.fx += rng.gauss() * 0.25
            s.fy += rng.gauss() * 0.25
            s.fz += rng.gauss() * 0.25
            s.spin += rng.gauss() * 0.35
            noisy.append(s)
        }
        let log = found(noisy)
        XCTAssertTrue((38...42).contains(log.turns.count), "\(log.turns.count) turns")
        XCTAssertTrue(log.jumps.isEmpty)
    }

    func testWhatIsDrainedIsNotGivenAgain() {
        var detector = MotionDetector()
        let samples = linked(6).samples
        for sample in samples.prefix(samples.count / 2) { detector.add(sample) }
        let first = detector.drain()
        for sample in samples.dropFirst(samples.count / 2) { detector.add(sample) }
        detector.finish()
        let second = detector.drain()
        XCTAssertFalse(first.turns.isEmpty)
        XCTAssertFalse(second.turns.isEmpty)
        XCTAssertEqual(first.turns.count + second.turns.count, 6)
        XCTAssertTrue(detector.drain().isEmpty)
    }

    // MARK: With the day

    private func madeUpDay(laps: Int = 2) -> SkiDay {
        SkiDay(points: SkiSim.day(laps: laps, start: Date(timeIntervalSinceReferenceDate: 820_000_000), seed: 3))
    }

    func testOnlyWhatHappensInARunIsKept() throws {
        let day = madeUpDay()
        let runs = day.runs
        XCTAssertEqual(runs.count, 2)
        let lift = try XCTUnwrap(day.segments.first { $0.kind == .lift })
        func middle(_ segment: Segment) -> Date { segment.startTime.addingTimeInterval(segment.duration / 2) }
        var log = MotionLog()
        log.turns = [TurnMark(t: middle(runs[0]), s: -1, d: 2, g: 1.5),
                     TurnMark(t: middle(runs[0]).addingTimeInterval(3), s: 1, d: 2, g: 2),
                     TurnMark(t: middle(lift), s: 1, d: 2, g: 1.2),
                     TurnMark(t: middle(runs[1]), s: 1, d: 1.5, g: 1.3)]
        log.jumps = [JumpMark(t: middle(runs[1]).addingTimeInterval(5), a: 0.8, g: 3),
                     JumpMark(t: middle(lift).addingTimeInterval(4), a: 0.5, g: 2)]
        // What the iPhone felt on the lift is not skiing.
        let kept = log.kept(in: day.segments)
        XCTAssertEqual(kept.turns.count, 3)
        XCTAssertEqual(kept.jumps.count, 1)
        let all = log.stats(in: day.segments)
        XCTAssertEqual(all.turns, 3)
        XCTAssertEqual(all.left, 1)
        XCTAssertEqual(all.right, 2)
        XCTAssertEqual(all.leanMax, 60, accuracy: 0.01, "2 g: sixty degrees")
        XCTAssertEqual(all.gMax, 2)
        XCTAssertEqual(all.jumps, 1)
        XCTAssertEqual(all.airMax, 0.8)
        XCTAssertEqual(all.highest, 0.785, accuracy: 0.001)
        // One run alone.
        let first = log.stats(from: runs[0].startTime, to: runs[0].endTime)
        XCTAssertEqual(first.turns, 2)
        XCTAssertEqual(first.jumps, 0)
        XCTAssertEqual(first.leanAvg, (TurnMark(t: Date(), s: 1, d: 1, g: 1.5).lean + 60) / 2, accuracy: 0.01)
        XCTAssertTrue(log.stats(from: lift.startTime.addingTimeInterval(-1), to: lift.startTime).isEmpty)
        // In the list of the days: a few numbers.
        var with = day
        with.motion = kept
        let note = try XCTUnwrap(with.summary.moves)
        XCTAssertEqual(note.c, 3)
        XCTAssertEqual(note.l, 60, accuracy: 0.05)
        XCTAssertEqual(note.j, 1)
        XCTAssertEqual(note.a, 0.8)
        XCTAssertEqual(note.highest, 0.785, accuracy: 0.001)
        XCTAssertNil(day.summary.moves, "a day the sensors did not count")
        with.motion = MotionLog()
        XCTAssertNil(with.summary.moves)
        // A force under 1 g leans nothing, and does not break the square root.
        XCTAssertEqual(TurnMark(t: Date(), s: 1, d: 1, g: 0.9).lean, 0)
        XCTAssertEqual(TurnMark(t: Date(), s: 1, d: 1, g: 1).lean, 0)
    }

    func testADayWithoutTurnsIsReadAndWrittenAsBefore() throws {
        let day = madeUpDay(laps: 1)
        let plain = try XCTUnwrap(String(data: JSONEncoder().encode(day), encoding: .utf8))
        XCTAssertFalse(plain.contains("\"motion\""), "a day without them is written as before")
        XCTAssertFalse(plain.contains("\"gear\""))
        let listed = try XCTUnwrap(String(data: JSONEncoder().encode(day.summary), encoding: .utf8))
        XCTAssertFalse(listed.contains("\"moves\""))
        XCTAssertFalse(listed.contains("\"gear\""))
        XCTAssertNil(try JSONDecoder().decode(SkiDay.self, from: Data(plain.utf8)).motion)
        XCTAssertNil(try JSONDecoder().decode(DaySummary.self, from: Data(listed.utf8)).moves)
        // With them, they come back as they were.
        var with = day
        with.motion = SkiSim.moves(in: day.segments, seed: 4)
        XCTAssertGreaterThan(with.motion?.turns.count ?? 0, 10)
        let back = try JSONDecoder().decode(SkiDay.self, from: JSONEncoder().encode(with))
        XCTAssertEqual(back.motion, with.motion)
        XCTAssertEqual(try JSONDecoder().decode(DaySummary.self, from: JSONEncoder().encode(with.summary)).moves, with.summary.moves)
        // One piece of the log as it is written in the file of the day under way.
        let piece = try JSONDecoder().decode(MotionLog.self, from: Data(#"{"turns":[{"t":820000000.5,"s":-1,"d":1.8,"g":1.4}],"jumps":[]}"#.utf8))
        XCTAssertEqual(piece.turns.first?.s, -1)
        XCTAssertEqual(piece.turns.first?.t, Date(timeIntervalSinceReferenceDate: 820_000_000.5))
    }

    func testTheMadeUpTurnsAreAllInsideTheRuns() {
        let day = madeUpDay(laps: 4)
        let moves = SkiSim.moves(in: day.segments, seed: 8)
        XCTAssertGreaterThan(moves.turns.count, 100)
        XCTAssertFalse(moves.jumps.isEmpty)
        XCTAssertEqual(moves.kept(in: day.segments), moves)
        XCTAssertEqual(SkiSim.moves(in: day.segments, seed: 8), moves, "the same seed, the same turns")
        let stats = moves.stats(in: day.segments)
        XCTAssertEqual(stats.left + stats.right, stats.turns)
        XCTAssertLessThanOrEqual(abs(stats.left - stats.right), day.runs.count, "one side and then the other")
        XCTAssertLessThan(stats.leanMax, 60)
    }

    func testWhatIsCountedIsKeptOnDiskUntilTheDayIsSaved() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("motion-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let tracker = MotionTracker(directory: dir)
        XCTAssertTrue(tracker.all.isEmpty)
        tracker.feed(linked(8).samples)
        let counted = tracker.all
        XCTAssertEqual(counted.turns.count, 8)
        // A second run, later in the day.
        var later = linked(4)
        for i in later.samples.indices { later.samples[i].t += 600 }
        tracker.feed(later.samples)
        XCTAssertEqual(tracker.all.turns.count, 12)
        // The app was closed and started again: they are still there.
        let again = MotionTracker(directory: dir)
        XCTAssertEqual(again.all, tracker.all)
        // The day was saved: nothing of it stays.
        again.forget()
        XCTAssertTrue(again.all.isEmpty)
        XCTAssertTrue(MotionTracker(directory: dir).all.isEmpty)
    }
}
