import Foundation
import HealthKit
import UIKit
import UserNotifications
import WatchConnectivity

/// The iPhone's side of the Apple Watch app. When the iPhone records, it tells the watch the
/// numbers of the day under way and does what its buttons ask (start, pause, resume, finish).
/// When the watch records by itself, the day arrives here as a file when it ends, and is kept
/// with the others.
final class WatchBridge: NSObject, WCSessionDelegate {
    static let shared = WatchBridge()

    private var last: WatchState?

    /// There is a watch with Ski Apex on it.
    var watchReady: Bool {
        guard WCSession.isSupported(), WCSession.default.delegate === self else { return false }
        let session = WCSession.default
        return session.activationState == .activated && session.isPaired && session.isWatchAppInstalled
    }

    /// Passes the day to the watch: the iPhone stops and keeps what it recorded so far, the
    /// watch starts and goes on by itself. A few words when the watch has to be opened by hand.
    @MainActor func handOff() async -> String? {
        guard watchReady else { return String(localized: "Non trovo Ski Apex sull'Apple Watch. Installalo dall'app Watch dell'iPhone.") }
        Shared.recorder.handOff()
        // Until the watch speaks, the screen goes on showing what was recorded here.
        WatchDay.shared.expect(Shared.recorder.points)
        let session = WCSession.default
        let order: [String: Any] = [WatchLink.commandKey: WatchLink.record, WatchLink.atKey: Date()]
        // Health can open the watch app for a workout: then the order reaches it right away.
        let woken = await Self.wake()
        if session.isReachable {
            session.sendMessage(order, replyHandler: nil, errorHandler: nil)
            return nil
        }
        // Not on screen: the order waits for the watch app to open.
        session.transferUserInfo(order)
        return woken ? nil : String(localized: "Apri Ski Apex sull'Apple Watch: la registrazione parte da sola.")
    }

    /// Opens the watch app for a ski workout, where Health allows it (the TestFlight build).
    private static func wake() async -> Bool {
        guard HKHealthStore.isHealthDataAvailable() else { return false }
        let configuration = HKWorkoutConfiguration()
        configuration.activityType = .downhillSkiing
        configuration.locationType = .outdoor
        do {
            try await HKHealthStore().startWatchApp(toHandle: configuration)
            return true
        } catch {
            return false
        }
    }

    /// A day from the watch arrived with the app not on screen: said with a notification, if
    /// they are allowed.
    private static func announce() {
        guard UIApplication.shared.applicationState != .active else { return }
        let content = UNMutableNotificationContent()
        content.title = String(localized: "La giornata dal Watch è arrivata")
        content.body = String(localized: "Apri Ski Apex per vederla e dire com'era la neve.")
        content.sound = .default
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "watch-day", content: content, trigger: nil))
    }

    /// Called once, at launch.
    func start() {
        guard WCSession.isSupported(), !Demo.isOn else { return }
        // A day the watch was recording when the app was last open, with what the iPhone had.
        if Shared.recorder.handed { WatchDay.shared.expect(Shared.recorder.points) }
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    /// The day under way as the watch shows it.
    static func state(of recorder: Recorder) -> WatchState {
        let stats = recorder.analysis.stats
        let phase: String
        let state: String
        // Passed to the watch: the day is in its hands. What waits here, paused, is not for
        // its buttons: a "Fine" from there would save this part alone and split the day.
        if recorder.handed {
            var idle = WatchState.idle
            idle.every = GPSRate.current.every
            return idle
        }
        switch recorder.state {
        case .idle:
            var idle = WatchState.idle
            idle.every = GPSRate.current.every
            return idle
        case .paused:
            state = "paused"
            phase = "paused"
        case .recording:
            state = "recording"
            phase = recorder.analysis.current.rawValue
        }
        var speed = 0.0
        if recorder.state == .recording, let point = recorder.lastPoint, point.speed >= 0, Date().timeIntervalSince(point.t) < 15 {
            speed = point.speed
        }
        return WatchState(state: state, phase: phase, start: recorder.startDate, speed: Fmt.speedValue(speed), speedUnit: Fmt.speedUnit,
                          runs: stats.runs, vertical: Fmt.height(stats.vertical), distance: Fmt.distance(stats.runDistance),
                          maxSpeed: Fmt.speed(stats.maxSpeed), altitude: recorder.lastPoint.map { Fmt.height($0.alt) } ?? "–",
                          every: GPSRate.current.every)
    }

    /// The screen shows the day the watch is recording: said to the watch, which for half a
    /// minute tells its beats and its speed as they change. Nothing when it cannot hear now.
    func look() {
        guard WCSession.isSupported() else { return }
        let session = WCSession.default
        guard session.delegate === self, session.activationState == .activated, session.isReachable else { return }
        session.sendMessage([WatchLink.commandKey: WatchLink.look, WatchLink.atKey: Date()], replyHandler: nil, errorHandler: nil)
    }

    /// Tells the watch again now: a setting it follows changed.
    func retell() { pushNow() }

    /// Tells the watch, if there is one with the app and something changed.
    func push(_ state: WatchState) {
        guard WCSession.isSupported() else { return }
        let session = WCSession.default
        guard session.delegate === self, session.activationState == .activated, session.isPaired, session.isWatchAppInstalled else {
            last = nil
            return
        }
        guard state != last else { return }
        last = state
        let packed = state.packed
        // At once when the watch app is on screen; and kept for when it opens.
        if session.isReachable { session.sendMessage(packed, replyHandler: nil, errorHandler: nil) }
        try? session.updateApplicationContext(packed)
    }

    private func pushNow() {
        DispatchQueue.main.async {
            self.last = nil
            self.push(Self.state(of: Shared.recorder))
        }
    }

    /// Does what a button of the watch asks. The words are for the watch to show, when it could
    /// not be done or there is something to say.
    @MainActor static func run(_ command: WatchCommand) -> String? {
        let recorder = Shared.recorder
        // The location starts only with the app in front, unless it is always allowed.
        let canBegin = UIApplication.shared.applicationState == .active || recorder.authorization == .authorizedAlways
        switch command {
        case .start, .resume:
            guard recorder.state != .recording else { return nil }
            guard recorder.canRecord else { return String(localized: "Apri Ski Apex sull'iPhone e consenti la posizione.") }
            guard canBegin else { return String(localized: "Apri Ski Apex sull'iPhone, poi riprova.") }
            // Left paused since another day: saved as that day, and today's begins anew.
            Session.closeStale()
            // Asked from the watch to record here a day that was passed to it: it comes back.
            if recorder.handed { recorder.takeBack() }
            if recorder.state == .paused { recorder.resume() } else if recorder.state == .idle { recorder.start() }
            return nil
        case .pause:
            recorder.pause()
            return nil
        case .finish:
            guard recorder.state != .idle else { return nil }
            // The watch has the rest of this day: ended from here it would be cut in two.
            guard !recorder.handed else { return String(localized: "La giornata continua sul Watch: finiscila da lì.") }
            do {
                guard let day = try Session.finish() else { return String(localized: "Troppo pochi punti GPS: niente da salvare.") }
                return String(localized: "Giornata salvata: \(day.stats.runs) discese, \(Fmt.height(day.stats.vertical)) di dislivello.")
            } catch {
                return String(localized: "Non riesco a salvare la giornata: apri Ski Apex sull'iPhone.")
            }
        }
    }

    /// Keeps a day recorded on the watch. False when there is nothing to keep: too few points,
    /// or a day that is here already (a file sent twice).
    @discardableResult static func keep(_ points: [TrackPoint], id: UUID, inHealth: Bool, in library: Library) -> Bool {
        guard Segmenter.clean(points).count >= 10, library.day(id) == nil else { return false }
        var day = SkiDay(id: id, points: points, sport: Sport.current)
        // Saved in Health by the watch, with the heart rate: not to be saved again from here.
        if inHealth { day.inHealth = true }
        // On the skis, or the board, the days of this activity go on.
        day.gear = Gears.pick(for: Sport.current, in: library.gear)?.id
        do {
            try library.save(day)
            Gears.tell(after: day.summary, in: library)
            return true
        } catch {
            return false
        }
    }

    /// The points of the iPhone and of the watch as one day, in order of time: where the two
    /// overlap, the watch's are kept.
    static func join(_ phone: [TrackPoint], _ watch: [TrackPoint]) -> [TrackPoint] {
        guard let first = watch.first?.t else { return phone }
        return phone.filter { $0.t < first } + watch
    }

    /// Whether a file of the watch is the rest of the day the iPhone passed to it: it ends after
    /// that day began here, and begins within half a day of where the iPhone stopped. A file of
    /// another day, which was still on its way, is a day of its own.
    static func follows(_ watch: [TrackPoint], _ phone: [TrackPoint]) -> Bool {
        guard let begun = watch.first?.t, let ended = watch.last?.t else { return false }
        guard let first = phone.first?.t, let last = phone.last?.t else { return true }
        return ended > first && begun.timeIntervalSince(last) < 12 * 3600
    }

    /// The points of a file written by the watch: one JSON a line.
    static func points(in data: Data) -> [TrackPoint] {
        let decoder = JSONDecoder()
        return data.split(separator: 0x0A).compactMap { try? decoder.decode(TrackPoint.self, from: Data($0)) }
    }

    // MARK: WCSessionDelegate

    func session(_ session: WCSession, didReceive file: WCSessionFile) {
        // The file is gone when this returns: read now.
        guard file.metadata?[WatchLink.kindKey] as? String == "day", let data = try? Data(contentsOf: file.fileURL) else { return }
        let points = Self.points(in: data)
        let id = (file.metadata?[WatchLink.idKey] as? String).flatMap { UUID(uuidString: $0) } ?? UUID()
        let inHealth = file.metadata?[WatchLink.healthKey] as? Bool ?? false
        DispatchQueue.main.async {
            // The day under way on the watch is now this one: unless this is an older day that
            // was still on its way, and the watch is recording another.
            let older = WatchDay.shared.start.map { begun in (points.last?.t ?? .distantFuture) < begun } ?? false
            if !older { WatchDay.shared.clear() }
            // A day begun on the iPhone and passed to the watch: the two parts make one day.
            // What the iPhone recorded is let go only once the day is saved.
            let recorder = Shared.recorder
            let joined = recorder.handed && Self.follows(points, recorder.points)
            let all = joined ? Self.join(recorder.stop(), points) : points
            guard Self.keep(all, id: id, inHealth: inHealth, in: Shared.library), let start = all.first?.t else {
                if joined { recorder.hold() }
                return
            }
            if joined { recorder.forget() }
            // Asked as soon as the app is looked at: how was the snow?
            Shared.library.ask(id)
            Self.announce()
            // The friends' leaderboard hears about the new day.
            Task { await Shared.social.refresh(season: Season(start), days: Shared.library.days) }
            // To Strava by itself, for who asked for it.
            Task { @MainActor in
                if Strava.auto, Strava.shared.connected { _ = try? await Strava.shared.upload(id) }
            }
        }
    }

    func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        pushNow()
    }

    func sessionDidBecomeInactive(_ session: WCSession) {}

    func sessionDidDeactivate(_ session: WCSession) {
        // Another watch was paired: with the new one.
        session.activate()
    }

    func sessionReachabilityDidChange(_ session: WCSession) {
        if session.isReachable { pushNow() }
    }

    func sessionWatchStateDidChange(_ session: WCSession) {
        pushNow()
    }

    /// The day under way on the watch, a little at a time.
    func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any] = [:]) {
        guard userInfo[WatchLink.kindKey] as? String == WatchLink.liveKind else { return }
        DispatchQueue.main.async {
            // Already here as a whole day: a piece that came late, after the day.
            if let start = userInfo[WatchLink.startKey] as? Date,
               Shared.library.days.contains(where: { $0.start <= start.addingTimeInterval(300) && $0.end >= start }) { return }
            let recorder = Shared.recorder
            WatchDay.shared.take(userInfo, before: recorder.handed ? recorder.points : [])
        }
    }

    /// The beats and the speed of this moment on the watch, while the screen shows its day.
    func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
        guard message[WatchLink.kindKey] as? String == WatchLink.nowKind else { return }
        DispatchQueue.main.async { WatchDay.shared.now(message) }
    }

    func session(_ session: WCSession, didReceiveMessage message: [String: Any], replyHandler: @escaping ([String: Any]) -> Void) {
        guard let name = message[WatchLink.commandKey] as? String, let command = WatchCommand(rawValue: name) else {
            replyHandler([:])
            return
        }
        Task { @MainActor in
            let note = Self.run(command)
            let state = Self.state(of: Shared.recorder)
            var answer = state.packed
            if let note { answer[WatchLink.noteKey] = note }
            replyHandler(answer)
            self.last = state
            try? session.updateApplicationContext(state.packed)
        }
    }
}
