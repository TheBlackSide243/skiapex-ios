import CoreLocation
import CoreMotion
import Foundation
import Observation

/// Records the day: the GPS about once a second (or every few, as chosen in Settings), even with
/// the screen off and the iPhone in a pocket, and the barometer for the altitude. Every point is also written to a file as it comes,
/// so that a day is not lost if the app is closed or iOS ends it: it is found again at the next
/// launch, paused.
@Observable final class Recorder: NSObject, CLLocationManagerDelegate {
    enum State { case idle, recording, paused }

    private(set) var state: State = .idle
    private(set) var startDate: Date?
    /// The numbers so far, worked out again every few seconds while the app is on screen.
    private(set) var analysis = Segmenter.Result.empty
    /// The lines for the map, made with the numbers.
    private(set) var tracks: [MapTrack] = []
    private(set) var lastPoint: TrackPoint?
    /// The run going on, or the last one of the day: to measure it against your best there.
    private(set) var lastRun: LiveRun?
    /// The last fix, also one too imprecise to keep: for the accuracy shown on screen.
    private(set) var lastFix: CLLocation?
    /// The colors of the line on the map are from the heart, and not worked out from the skiing.
    private(set) var effortMeasured = false
    /// Beats a minute now, when Apple Health gives them while the day is recorded (see `Pulse`).
    private(set) var heart: Int?
    /// Every reading of the heart of the day so far.
    @ObservationIgnored private var beats: [Beat] = []
    private(set) var authorization: CLAuthorizationStatus = .notDetermined
    private(set) var pointCount = 0
    /// The recording was found at launch, left from before.
    private(set) var recovered = false
    /// The day went on to the Apple Watch: what was recorded here waits, paused, to be joined
    /// with what the watch records (see `WatchBridge`).
    private(set) var handed = false
    private static let handedKey = "handedOff"
    let hasBarometer = CMAltimeter.isRelativeAltitudeAvailable()

    /// The numbers are worked out only when someone can see them: see `setActive(_:)`.
    @ObservationIgnored private var appIsActive = true

    @ObservationIgnored private(set) var points: [TrackPoint] = []
    private let manager = CLLocationManager()
    private let altimeter = CMAltimeter()
    private let journal: Journal?
    /// Counts the turns and the jumps with the motion sensors: for a real recording only.
    private let motion: MotionTracker?
    /// The barometer's change of altitude since it was started.
    @ObservationIgnored private var baro: Double?
    /// GPS altitude minus barometer: the barometer is precise from one moment to the next, the
    /// GPS right on average. This follows the GPS slowly.
    @ObservationIgnored private var offset: Double?
    @ObservationIgnored private var gpsAlt: Double?
    @ObservationIgnored private var lastRefresh = Date.distantPast
    /// When the watch was last told the speed.
    @ObservationIgnored private var lastToWatch = Date.distantPast
    @ObservationIgnored private var startWhenAllowed = false
    @ObservationIgnored private var background: CLBackgroundActivitySession?

    /// `journal` nil: nothing on disk (the demo, the tests).
    init(journal: Journal? = Journal()) {
        self.journal = journal
        motion = journal.map { MotionTracker(directory: $0.folder) }
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyBest
        manager.distanceFilter = kCLDistanceFilterNone
        manager.activityType = .fitness
        manager.pausesLocationUpdatesAutomatically = false
        authorization = manager.authorizationStatus
        if let saved = journal?.load(), !saved.isEmpty {
            points = saved
            startDate = saved.first?.t
            lastPoint = saved.last
            pointCount = saved.count
            state = .paused
            recovered = true
            handed = UserDefaults.standard.bool(forKey: Self.handedKey)
            journal?.reopen()
            refresh()
        } else {
            // Turns counted in a day that is no more.
            motion?.forget()
            // And a day passed to the watch that left nothing here: its note is not for the next.
            if journal != nil { UserDefaults.standard.removeObject(forKey: Self.handedKey) }
        }
    }

    // MARK: The day on the watch

    /// The day goes on on the Apple Watch: here it stops, keeping its points.
    func handOff() {
        if state == .recording { pause() }
        handed = true
        if journal != nil { UserDefaults.standard.set(true, forKey: Self.handedKey) }
    }

    /// The day comes back to the iPhone, to go on here.
    func takeBack() {
        handed = false
        UserDefaults.standard.removeObject(forKey: Self.handedKey)
        if state == .paused { resume() }
    }

    /// The points recorded here before the day went to the watch: given to be joined with the
    /// watch's, and cleared from here.
    func surrender() -> [TrackPoint] {
        let all = stop()
        forget()
        return all
    }

    /// For the demo: a day under way, without sensors.
    static func preview(_ points: [TrackPoint]) -> Recorder {
        let r = Recorder(journal: nil)
        r.points = points
        r.startDate = points.first?.t
        r.lastPoint = points.last
        r.pointCount = points.count
        r.state = .recording
        r.refresh()
        return r
    }

    var canRecord: Bool {
        authorization == .authorizedWhenInUse || authorization == .authorizedAlways
    }

    var denied: Bool { authorization == .denied || authorization == .restricted }

    /// A recording left paused since another day: the day it was is over, and today's is not
    /// to go on from it (see `Session.closeStale`). Not one passed to the watch, which may
    /// still be sending its part; and not a pause across midnight.
    func stale(now: Date = Date(), calendar: Calendar = .current) -> Bool {
        guard state == .paused, !handed, let last = lastPoint?.t else { return false }
        return !calendar.isDate(last, inSameDayAs: now) && now.timeIntervalSince(last) > 4 * 3600
    }

    /// Asks iOS for the location, when it was never asked: from the presentation of the app.
    func askLocation() {
        if authorization == .notDetermined { manager.requestWhenInUseAuthorization() }
    }

    /// Where the iPhone last was, when the location is allowed: for the ski areas nearby.
    var here: CLLocation? { canRecord ? manager.location : nil }

    // MARK: What the buttons do

    func start() {
        guard state == .idle else { return }
        guard canRecord else {
            startWhenAllowed = true
            manager.requestWhenInUseAuthorization()
            return
        }
        // A day begun here is here: a note left by one passed to the watch is not for this one.
        handed = false
        UserDefaults.standard.removeObject(forKey: Self.handedKey)
        points = []
        pointCount = 0
        lastPoint = nil
        analysis = .empty
        tracks = []
        beats = []
        heart = nil
        startDate = Date()
        recovered = false
        journal?.begin()
        motion?.begin()
        resume()
    }

    func resume() {
        guard state != .recording else { return }
        state = .recording
        recovered = false
        applyRate()
        background = CLBackgroundActivitySession()
        manager.allowsBackgroundLocationUpdates = true
        manager.showsBackgroundLocationIndicator = true
        manager.startUpdatingLocation()
        startBarometer()
        // The heart, for who lets Apple Health give it: for a real recording only.
        if journal != nil, Pulse.isOn {
            Pulse.shared.start(from: startDate ?? Date()) { [weak self] new in self?.take(new) }
        }
        refresh()
    }

    /// Readings of the heart, as Apple Health gives them: kept for the points of their moment.
    func take(_ new: [Beat]) {
        guard state != .idle, !new.isEmpty else { return }
        // After a pause Health says them all again: each is kept once.
        let known = Set(beats.map(\.t))
        beats.append(contentsOf: new.filter { !known.contains($0.t) })
        beats.sort { $0.t < $1.t }
        if let last = beats.last, Date().timeIntervalSince(last.t) < 60 { heart = Int(last.bpm.rounded()) }
    }

    /// The rate of the GPS chosen in Settings, also in the middle of a day. Every few seconds is
    /// enough with the GPS less precise, and it spends less.
    func applyRate() {
        manager.desiredAccuracy = GPSRate.current == .saver ? kCLLocationAccuracyNearestTenMeters : kCLLocationAccuracyBest
    }

    func pause() {
        guard state == .recording else { return }
        state = .paused
        stopSensors()
        refresh()
    }

    /// Ends the day and gives its points. The file stays until `forget()`, so that nothing is
    /// lost if the day cannot be saved.
    func stop() -> [TrackPoint] {
        stopSensors()
        state = .idle
        if !beats.isEmpty { Effort.stamp(&points, with: beats) }
        let all = points
        refresh()
        return all
    }

    /// Back to paused after a `stop()` whose day could not be saved: the points are all there.
    func hold() {
        guard state == .idle, !points.isEmpty else { return }
        state = .paused
        refresh()
    }

    /// Clears what was recorded, from the screen and from the disk.
    func forget() {
        stopSensors()
        state = .idle
        points = []
        pointCount = 0
        lastPoint = nil
        startDate = nil
        analysis = .empty
        tracks = []
        beats = []
        heart = nil
        recovered = false
        handed = false
        UserDefaults.standard.removeObject(forKey: Self.handedKey)
        journal?.finish()
        motion?.forget()
        if journal != nil { LiveStatus.end() }
    }

    /// The turns and the jumps counted so far by the motion sensors. nil when they are not
    /// read at all (the demo, the tests).
    var moves: MotionLog? { motion?.all }

    /// From the scene: on screen or not.
    func setActive(_ active: Bool) {
        let was = appIsActive
        appIsActive = active
        if active && !was { refresh() }
    }

    /// Worked out again now: the numbers and the lines on the map.
    func refresh() {
        lastRefresh = Date()
        // The beats heard since the last time, given to the points of their moment.
        if !beats.isEmpty { Effort.stamp(&points, with: beats) }
        if let last = beats.last, Date().timeIntervalSince(last.t) < 60 { heart = Int(last.bpm.rounded()) } else { heart = nil }
        let clean = Segmenter.clean(points)
        analysis = Segmenter.analyze(clean)
        tracks = Effort.lines(points: clean, segments: analysis.segments)
        effortMeasured = tracks.contains { $0.effort != nil } && Effort.measured(clean)
        if let run = analysis.segments.last(where: { $0.kind == .run }), run.start < run.end, run.end < clean.count {
            lastRun = LiveRun(start: clean[run.start], end: clean[run.end],
                              live: analysis.current == .run && run.end >= clean.count - 3)
        } else {
            lastRun = nil
        }
        // The lock screen and the Dynamic Island, for a real recording only.
        if journal != nil {
            // With the run going on, when one is: the last of the day, still at the last points.
            let going = lastRun?.live == true ? analysis.segments.last(where: { $0.kind == .run }) : nil
            LiveStatus.update(state: state, analysis: analysis, start: startDate, run: going, point: lastPoint, heart: heart)
            // And the friends, when sharing is on.
            LiveShare.update(state: state, point: lastPoint, phase: analysis.current)
            // And the Apple Watch.
            lastToWatch = Date()
            WatchBridge.shared.push(WatchBridge.state(of: self))
        }
    }

    // MARK: Sensors

    private func startBarometer() {
        baro = nil
        offset = nil
        // The altitude kept from the GPS is of where the recording last stopped: after a pause
        // it would drag the first points towards there, and make a climb that never was.
        gpsAlt = nil
        guard hasBarometer else { return }
        altimeter.startRelativeAltitudeUpdates(to: .main) { [weak self] data, _ in
            guard let self, let data else { return }
            self.baro = data.relativeAltitude.doubleValue
        }
    }

    private func stopSensors() {
        manager.stopUpdatingLocation()
        manager.allowsBackgroundLocationUpdates = false
        altimeter.stopRelativeAltitudeUpdates()
        background?.invalidate()
        background = nil
        Pulse.shared.stop()
        motion?.rest()
    }

    /// The altitude of a fix: the barometer brought to the GPS's level when there is one.
    private func altitude(of fix: CLLocation) -> Double {
        let gpsGood = fix.verticalAccuracy > 0 && fix.verticalAccuracy <= 20
        if let baro {
            if let current = offset {
                if gpsGood { offset = current + 0.02 * (fix.altitude - baro - current) }
            } else if gpsGood {
                offset = fix.altitude - baro
            }
            if let offset { return baro + offset }
        }
        if let previous = gpsAlt {
            gpsAlt = gpsGood ? previous + 0.25 * (fix.altitude - previous) : previous
        } else {
            gpsAlt = fix.altitude
        }
        return gpsAlt ?? fix.altitude
    }

    private func add(_ fix: CLLocation) {
        lastFix = fix
        guard fix.horizontalAccuracy >= 0, fix.horizontalAccuracy <= 50 else {
            // Too imprecise to keep, but the recording is alive: the lock screen is told so.
            if journal != nil { LiveStatus.alive() }
            return
        }
        // As often as chosen in Settings: every second, or fewer for the battery.
        if let last = points.last, !GPSRate.current.keeps(after: fix.timestamp.timeIntervalSince(last.t)) { return }
        let point = TrackPoint(t: fix.timestamp,
                               lat: fix.coordinate.latitude, lon: fix.coordinate.longitude,
                               alt: altitude(of: fix),
                               speed: fix.speed, hAcc: fix.horizontalAccuracy, sAcc: fix.speedAccuracy)
        points.append(point)
        pointCount = points.count
        lastPoint = point
        journal?.append(point)
        steerMotion(speed: fix.speed)
        // The pistes of here kept on the iPhone, for a real day: at its first point, and now and
        // then as it moves on.
        if journal != nil, !Demo.isOn, pointCount % 20 == 1 {
            let lat = point.lat, lon = point.lon
            Task { @MainActor in AutoMap.shared.cover(lat: lat, lon: lon) }
        }
        // On screen the numbers follow closely; in a pocket, often enough for the lock screen.
        if Date().timeIntervalSince(lastRefresh) >= (appIsActive ? 5 : 30) {
            refresh()
        } else if journal != nil {
            if Date().timeIntervalSince(lastToWatch) >= 2 {
                // The watch shows the speed: told every couple of seconds, not only with the numbers.
                lastToWatch = Date()
                WatchBridge.shared.push(WatchBridge.state(of: self))
            }
            // And the lock screen, while a run goes on.
            LiveStatus.glance(point: point, heart: heart)
        }
    }

    /// The motion sensors are read only while a run may be going on: moving, and not going up.
    /// On the lifts and standing they rest, for the battery.
    private func steerMotion(speed: Double) {
        guard let motion else { return }
        guard MotionTracker.isOn, let last = points.last else {
            motion.rest()
            return
        }
        motion.follow(speed: speed)
        let recent = points.suffix(12).filter { last.t.timeIntervalSince($0.t) <= 12 }
        let seconds = last.t.timeIntervalSince(recent.first?.t ?? last.t)
        let climbing = seconds >= 4 && (last.alt - (recent.first?.alt ?? last.alt)) / seconds > 0.3
        let moving = recent.contains { $0.speed >= MotionDetector.minSpeed }
        if moving && !climbing { motion.wake() } else { motion.rest() }
    }

    // MARK: CLLocationManagerDelegate

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard state == .recording else { return }
        for fix in locations { add(fix) }
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        authorization = manager.authorizationStatus
        if startWhenAllowed && canRecord {
            startWhenAllowed = false
            start()
        } else if denied {
            startWhenAllowed = false
        }
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        // Without a fix for a moment (a tunnel, the gondola station): it goes on by itself.
    }
}

/// The points of the day under way, one JSON per line in Documents/Registrazione: written as
/// they come, read back if the app is started again before the day is saved.
final class Journal {
    /// Where the day under way is kept.
    let folder: URL
    private let file: URL
    private var handle: FileHandle?
    private let encoder = JSONEncoder()

    init(directory: URL? = nil) {
        let base = directory ?? FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Registrazione", isDirectory: true)
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        folder = base
        file = base.appendingPathComponent("punti.jsonl")
    }

    func begin() {
        try? handle?.close()
        FileManager.default.createFile(atPath: file.path, contents: nil)
        handle = try? FileHandle(forWritingTo: file)
    }

    func reopen() {
        handle = try? FileHandle(forWritingTo: file)
        _ = try? handle?.seekToEnd()
    }

    func append(_ point: TrackPoint) {
        guard let handle, var data = try? encoder.encode(point) else { return }
        data.append(0x0A)
        try? handle.write(contentsOf: data)
    }

    func load() -> [TrackPoint]? {
        guard let data = try? Data(contentsOf: file), !data.isEmpty else { return nil }
        let decoder = JSONDecoder()
        return data.split(separator: 0x0A).compactMap { try? decoder.decode(TrackPoint.self, from: Data($0)) }
    }

    func finish() {
        try? handle?.close()
        handle = nil
        try? FileManager.default.removeItem(at: file)
    }
}
