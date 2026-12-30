import XCTest
@testable import SkiApex

/// What the lock screen and the Dynamic Island are told of the day under way.
final class LiveStatusTests: XCTestCase {
    private let began = Date(timeIntervalSinceReferenceDate: 820_000_000)

    private func numbers(_ current: SegmentKind) -> Segmenter.Result {
        var analysis = Segmenter.Result()
        analysis.current = current
        analysis.stats.runs = 3
        analysis.stats.vertical = 1200
        analysis.stats.maxSpeed = 20
        return analysis
    }

    private var run: Segment {
        Segment(kind: .run, start: 0, end: 10, startTime: began, endTime: began.addingTimeInterval(60), distance: 900, drop: 240,
                gain: 0, maxSpeed: 18, avgSpeed: 11, topAlt: 2400, bottomAlt: 2160, number: 3)
    }

    private func point(speed: Double = 15) -> TrackPoint {
        TrackPoint(t: began.addingTimeInterval(60), lat: 46.5, lon: 10.1, alt: 2160, speed: speed, hAcc: 5, sAcc: 1)
    }

    func testTheRunGoingOnIsToldWithItsNumbers() {
        let now = began.addingTimeInterval(61)
        var state = LiveStatus.content(state: .recording, analysis: numbers(.run), run: run, point: point(), heart: 128,
                                       metric: true, now: now)
        XCTAssertEqual(state.phase, "run")
        XCTAssertTrue(state.inRun)
        XCTAssertEqual(state.run, 3)
        XCTAssertEqual(state.runStart, began)
        XCTAssertEqual(state.speedValue, "54")
        XCTAssertEqual(state.speedText, "54 km/h")
        XCTAssertEqual(state.runDropText, "240 m")
        XCTAssertEqual(state.altitudeText, "2160 m")
        XCTAssertEqual(state.heart, 128)
        XCTAssertEqual(state.updated, now)
        // The numbers of the day stay what they were.
        XCTAssertEqual(state.runs, 3)
        XCTAssertEqual(state.verticalText, "1200 m")
        XCTAssertEqual(state.maxSpeedText, "72 km/h")

        state.metric = false
        XCTAssertEqual(state.speedText, "34 mph")
        XCTAssertEqual(state.runDropText, "787 ft")
        XCTAssertEqual(state.altitudeText, "7087 ft")
    }

    func testOnALiftAndStandingThereIsNoRun() {
        let now = began.addingTimeInterval(61)
        let lift = LiveStatus.content(state: .recording, analysis: numbers(.lift), run: nil, point: point(), heart: nil,
                                      metric: true, now: now)
        XCTAssertEqual(lift.phase, "lift")
        XCTAssertFalse(lift.inRun)
        XCTAssertNil(lift.speed)
        XCTAssertNil(lift.runStart)
        XCTAssertEqual(lift.altitude, 2160)

        // The last run of the day is not the one going on, when none is.
        let standing = LiveStatus.content(state: .recording, analysis: numbers(.idle), run: run, point: point(), heart: nil,
                                          metric: true, now: now)
        XCTAssertEqual(standing.phase, "idle")
        XCTAssertFalse(standing.inRun)
        XCTAssertNil(standing.run)
    }

    func testInPauseOnlyTheNumbersOfTheDay() {
        let paused = LiveStatus.content(state: .paused, analysis: numbers(.run), run: run, point: point(), heart: nil,
                                        metric: true, now: began)
        XCTAssertEqual(paused.phase, "paused")
        XCTAssertFalse(paused.inRun)
        XCTAssertNil(paused.speed)
        XCTAssertNil(paused.altitude)
        XCTAssertEqual(paused.runs, 3)
    }

    func testAGPSWithoutASpeedIsNotASpeedBelowZero() {
        let state = LiveStatus.content(state: .recording, analysis: numbers(.run), run: run, point: point(speed: -1), heart: nil,
                                       metric: true, now: began)
        XCTAssertEqual(state.speed, 0)
        XCTAssertEqual(state.speedText, "0 km/h")
    }

    func testAStateWrittenByAnOlderVersionIsStillRead() throws {
        let old = #"{"phase":"run","runs":2,"vertical":800,"maxSpeed":18,"metric":true}"#
        let read = try JSONDecoder().decode(SkiActivityAttributes.ContentState.self, from: Data(old.utf8))
        XCTAssertEqual(read.runs, 2)
        XCTAssertFalse(read.inRun, "a run without its numbers is shown as the day")
        XCTAssertNil(read.updated)
        XCTAssertEqual(read.speedValue, "0")
        XCTAssertEqual(read.runDropText, "0 m")
    }
}
