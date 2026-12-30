import ActivityKit
import Foundation

/// The day under way on the lock screen and in the Dynamic Island (a Live Activity): started with
/// the recording, brought up to date as the numbers are worked out, ended with the day. While a
/// run goes on it also says the speed of the moment, every few seconds.
enum LiveStatus {
    /// With nothing new for this long, the lock screen says what time its numbers are from: the
    /// app was closed, or the GPS is gone.
    static let staleAfter: TimeInterval = 180
    /// Seconds between two of the short updates while a run goes on.
    static let glanceEvery: TimeInterval = 5

    /// The last state shown, and when: for the short updates in between.
    private static var shown: SkiActivityAttributes.ContentState?
    private static var shownAt = Date.distantPast
    /// The altitude the run going on began at, to say how far down it is.
    private static var runTop: Double?

    /// What the lock screen shows of a day under way: worked out from the numbers alone.
    /// `run`: the run going on, when one is.
    static func content(state: Recorder.State, analysis: Segmenter.Result, run: Segment?, point: TrackPoint?, heart: Int?,
                        metric: Bool, now: Date) -> SkiActivityAttributes.ContentState {
        let phase: String
        if state == .paused {
            phase = "paused"
        } else {
            switch analysis.current {
            case .run: phase = "run"
            case .lift: phase = "lift"
            case .idle: phase = "idle"
            }
        }
        var out = SkiActivityAttributes.ContentState(phase: phase, runs: analysis.stats.runs, vertical: analysis.stats.vertical,
                                                     maxSpeed: analysis.stats.maxSpeed, metric: metric)
        if state == .recording, let point {
            out.altitude = point.alt
            if phase == "run", let run {
                out.speed = max(0, point.speed)
                out.run = run.number
                out.runStart = run.startTime
                out.runDrop = max(0, run.drop)
            }
        }
        out.heart = heart
        out.updated = now
        return out
    }

    static func update(state: Recorder.State, analysis: Segmenter.Result, start: Date?, run: Segment? = nil,
                       point: TrackPoint? = nil, heart: Int? = nil) {
        guard !Demo.isOn else { return }
        guard state != .idle, let start else {
            end()
            return
        }
        let now = Date()
        let made = content(state: state, analysis: analysis, run: run, point: point, heart: heart,
                           metric: Units.current == .metric, now: now)
        runTop = made.run == nil ? nil : run?.topAlt
        show(made, start: start, now: now)
    }

    /// Between two of those, while a run goes on: the speed of this moment and how far down it is.
    static func glance(point: TrackPoint, heart: Int?) {
        let now = Date()
        guard !Demo.isOn, var state = shown, state.inRun, now.timeIntervalSince(shownAt) >= glanceEvery else { return }
        state.speed = max(0, point.speed)
        state.altitude = point.alt
        if let runTop { state.runDrop = max(state.runDrop ?? 0, runTop - point.alt) }
        if let heart { state.heart = heart }
        state.updated = now
        show(state, start: nil, now: now)
    }

    /// The GPS gives fixes too imprecise to keep (inside a hut): the recording is alive all the
    /// same. The numbers of the day stay as they are, without the ones of the moment, and the
    /// lock screen does not call them old.
    static func alive() {
        let now = Date()
        guard !Demo.isOn, var state = shown, state.phase != "paused", now.timeIntervalSince(shownAt) >= 60 else { return }
        state.speed = nil
        state.run = nil
        state.runStart = nil
        state.runDrop = nil
        runTop = nil
        show(state, start: nil, now: now)
    }

    /// `start`: when the day began, to put it on the lock screen if it is not there yet.
    private static func show(_ state: SkiActivityAttributes.ContentState, start: Date?, now: Date) {
        shown = state
        shownAt = now
        // A day in pause does not grow old: its numbers are the last ones.
        let content = ActivityContent(state: state, staleDate: state.phase == "paused" ? nil : now.addingTimeInterval(staleAfter))
        if let activity = Activity<SkiActivityAttributes>.activities.first {
            Task { await activity.update(content) }
        } else if let start, ActivityAuthorizationInfo().areActivitiesEnabled {
            // Only from the foreground: started from a Siri command in the background, it comes
            // with the first look at the app.
            _ = try? Activity.request(attributes: SkiActivityAttributes(start: start), content: content, pushType: nil)
        }
    }

    static func end() {
        guard !Demo.isOn else { return }
        shown = nil
        runTop = nil
        for activity in Activity<SkiActivityAttributes>.activities {
            Task { await activity.end(nil, dismissalPolicy: .immediate) }
        }
    }
}
