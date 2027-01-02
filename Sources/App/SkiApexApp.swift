import SwiftUI
import UIKit
import UserNotifications

/// The app is used upright, in a pocket and on a lift. App Store Connect wants every orientation
/// declared in Info.plist, so the limit is set here.
final class AppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    func application(_ application: UIApplication, supportedInterfaceOrientationsFor window: UIWindow?) -> UIInterfaceOrientationMask {
        .portrait
    }

    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        UNUserNotificationCenter.current().delegate = self
        WatchBridge.shared.start()
        // "Pausa" on the lock screen and in the Dynamic Island.
        LiveControl.pause = { Shared.recorder.pause() }
        Task { await Push.register() }
        return true
    }

    /// The token for the notifications sent by the server of the friends.
    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        Push.took(deviceToken)
    }

    /// No token: a build not signed for them (Feather), or no network. The app goes on without.
    func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: Error) {}

    /// A notification was touched. Of an announcement: the app opens on it. Of the friends: on them.
    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        if let id = response.notification.request.content.userInfo["announcement"] as? String {
            await Shared.announcements.want(id)
            return
        }
        let kind = response.notification.request.content.userInfo["kind"] as? String
        let key = response.notification.request.identifier
        guard kind != nil || key.hasPrefix("ask:") || key.hasPrefix("answer:"), let url = URL(string: "skiapex://friends") else { return }
        _ = await UIApplication.shared.open(url)
    }

    /// "A friend is close" is shown also with the app on screen. So is an announcement, and the
    /// server is asked for it at once, without waiting: it goes over the screen too.
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        if notification.request.content.userInfo["announcement"] != nil {
            Task { await Shared.announcements.refresh(now: true) }
        }
        return [.banner, .sound]
    }
}

@main
struct SkiApexApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @Environment(\.scenePhase) private var phase
    @State private var library: Library
    @State private var recorder: Recorder

    init() {
        Theme.dressBars()
        _library = State(initialValue: Shared.library)
        _recorder = State(initialValue: Shared.recorder)
        // A day on the lock screen left from a recording that is no more.
        if Shared.recorder.state == .idle { LiveStatus.end() }
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(library)
                .environment(recorder)
                .environment(Shared.guide)
                .environment(Shared.social)
                .onChange(of: phase) { _, now in
                    recorder.setActive(now == .active)
                    if now == .active {
                        // What was left from another day is put in its place first.
                        Session.closeStale()
                        WatchDay.shared.expire()
                        Task { await library.enrichRecent() }
                        // Whether who looks after Ski Apex told everyone something since.
                        Shared.announcements.wake()
                    }
                }
                // The pistes and the weather of the newest days, without waiting for them to be opened.
                .task {
                    await MainActor.run { Session.closeStale() }
                    await library.enrichRecent()
                }
                // What who looks after Ski Apex told everyone, asked as the app opens.
                .task { await Shared.announcements.refresh() }
                .modifier(Dressed())
        }
    }
}

/// Settings stored with @AppStorage.
enum Prefs {
    /// `Units.rawValue`.
    static let units = "units"
    /// `MapLook.rawValue`.
    static let mapLook = "mapLook"
    /// `Sport.rawValue`: what new days are saved as.
    static let sport = "sport"
    /// Ask OpenStreetMap and Open-Meteo for the names of the pistes and the weather. On unless set off.
    static let online = "online"
    /// Save every day in Apple Health as it ends. Off unless set on.
    static let healthAuto = "healthAuto"
    /// Tell the friends where you are while a day is recorded. Off unless set on.
    static let shareLive = "shareLive"
    /// Say when a friend who shares is close. On unless set off.
    static let nearAlerts = "nearAlerts"
    /// Tell who skis there how the snow was, with the numbers of the day. On unless set off.
    static let tellSnow = "tellSnow"
    /// Let friends see the ski areas you told about. On unless set off.
    static let tellFriends = "tellFriends"
    /// Look for the friends a few steps away over Bluetooth too. Off unless set on.
    static let bluetooth = "bluetoothNear"
    /// `Look.rawValue`: the colors of the app.
    static let theme = "theme"
    /// Send the best times on the pistes to the friends, for the challenge. Off unless set on.
    static let sharePistes = "sharePistes"
    /// Keep a copy of the days in iCloud. Off unless set on.
    static let cloud = "cloudCopy"
    /// The copy in iCloud was read through once, to take out of it the heart rate that the
    /// versions before 1.0.0 put there.
    static let cloudHeartOut = "cloudHeartOut"
    /// While a day is recorded, tell the server in which area it is, so that the places to meet
    /// of the friends skiing there arrive. On unless set off.
    static let presence = "presence"
    /// Draw the line of the day in the colors of the effort, not of the pistes. On unless set off.
    static let effortTrack = "effortTrack"
    /// The most beats a minute of who skis, for the levels of the effort. 185 until set.
    static let heartTop = "heartTop"
    /// Read the heart rate from Apple Health while a day is recorded and when it ends. Off unless set on.
    static let heartLive = "heartLive"
    /// The presentation of the app was seen, with this number: shown again when a new one asks more.
    static let welcomed = "welcomed"
    /// Keep the pistes of where a day is recorded on the iPhone, by themselves. On unless set off.
    static let autoMap = "autoMap"
    /// Count turns and jumps with the motion sensors while a run is skied. On unless set off.
    static let motion = "motion"
    /// Keep what the motion sensors say in a file, to tune the counting. Off unless set on.
    static let motionLog = "motionLog"
    /// Kilograms, for the energy a day is estimated to take. 75 until set.
    static let weight = "weight"
    /// Send each day to Strava when it ends. Off unless set on.
    static let stravaAuto = "stravaAuto"
}

/// Launched with `-demo`: made-up days and a day under way, for the screenshots. `-screen <name>`
/// opens one screen: ready, live, days, day, timeline, run, replay, share, manual, stats, heat,
/// recap, snow, guide, resort, explore, friends, settings, looks, profile, empty, pistes, piste,
/// story, meet, pass, goals, trophies, film, effort, medals, friend, gear, gearedit, turns,
/// numbers, integrations, safety, bulletin, news, privacy, credits, welcome (welcome2…4 for its
/// other pages), announcement (one shown over the screen), announcements (their page in
/// Settings), announce (the page of who writes them), gift (a coffee for who makes Ski Apex).
enum Demo {
    static let isOn = ProcessInfo.processInfo.arguments.contains("-demo")

    static let screen: String? = {
        let args = ProcessInfo.processInfo.arguments
        guard isOn, let i = args.firstIndex(of: "-screen"), i + 1 < args.count else { return nil }
        return args[i + 1]
    }()

    /// `-band <points>`: a band kept free on the right edge of the sheet, as on the iPhones whose
    /// screen has the clock and the battery there, to see the screens as they are on those.
    static let band: CGFloat = {
        let args = ProcessInfo.processInfo.arguments
        guard isOn, let i = args.firstIndex(of: "-band"), i + 1 < args.count, let points = Double(args[i + 1]) else { return 0 }
        return CGFloat(max(0, min(120, points)))
    }()

    /// The tab the screen asked for is in.
    static var tab: Int {
        switch screen {
        case "days", "day", "timeline", "run", "turns", "numbers", "replay", "share", "story", "manual", "stats", "heat", "recap", "snow", "empty", "pistes", "piste", "pass", "goals", "trophies", "film", "effort", "medals", "delete", "bin", "gear", "gearedit", "announcement": 1
        case "guide", "explore", "resort", "safety", "bulletin", "meet": 2
        case "friends", "friend", "report", "blocked", "reports": 3
        case "settings", "looks", "profile", "gps", "integrations", "news", "privacy", "credits", "announcements", "announce", "gift": 4
        default: 0
        }
    }

    /// How high the sheet stands for the screen asked for (0 low, 1 in the middle, 2 all the
    /// way up): up for the ones with much to show, in the middle for the others, so that the map
    /// is seen behind. `-level <n>` asks for another.
    static var level: Int {
        let args = ProcessInfo.processInfo.arguments
        if isOn, let i = args.firstIndex(of: "-level"), i + 1 < args.count, let asked = Int(args[i + 1]) { return max(0, min(2, asked)) }
        switch screen {
        // The page of a ski area puts it on the map behind, and the sheet stands in the middle for it.
        case nil, "ready", "live", "days", "guide", "resort", "safety", "bulletin", "friends", "empty": return 1
        default: return 2
        }
    }

    static func library() -> Library {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("skiapex-demo", isDirectory: true)
        try? FileManager.default.removeItem(at: dir)
        let library = Library(directory: dir)
        if screen == "empty" { return library }
        let places = ["Breuil-Cervinia", "Courmayeur", "Livigno"]
        for (i, place) in places.enumerated() {
            let morning = Calendar.current.date(bySettingHour: 9, minute: 5, second: 0, of: Date()) ?? Date()
            let start = Calendar.current.date(byAdding: .day, value: -(i * 9 + 2), to: morning) ?? morning
            let spot = resorts.first { $0.name == place } ?? resorts[0]
            // With a heart, as a day recorded with the watch has: the last one without, to see the guess.
            let raw = SkiSim.day(laps: 7 + i * 2, start: start, seed: UInt64(11 + i), lat0: spot.lat, lon0: spot.lon)
            let points = i == 2 ? raw : SkiSim.withPulse(raw, seed: UInt64(3 + i))
            var day = SkiDay(points: points, place: place, sport: i == 1 ? .snowboard : .ski)
            name(&day)
            day.motion = SkiSim.moves(in: day.segments, seed: UInt64(21 + i))
            day.weather = DayWeather(tempMin: -8 + Double(i), tempMax: -2 + Double(i), snowfall: i == 0 ? 12 : 0,
                                     windMax: 14 + Double(i * 9), code: i == 0 ? 71 : i == 1 ? 0 : 2)
            day.mapped = true
            try? library.save(day)
        }
        // A day written by hand, a trip planned and a ski area kept.
        let before = Calendar.current.date(byAdding: .day, value: -40, to: Date()) ?? Date()
        try? library.save(SkiDay(manual: before, duration: 5 * 3600, place: "Madesimo", sport: .ski, runs: 12, vertical: 4300,
                                 distance: 21_000, maxSpeed: 0))
        // Two pairs of skis and a board, with the days on them.
        for item in Gears.demo(for: library.days) { library.saveGear(item) }
        for day in library.days {
            if let item = Gears.pick(for: day.sport ?? .ski, in: library.gear) { library.setGear(day.id, to: item.id) }
        }
        let soon = Calendar.current.date(byAdding: .day, value: 5, to: Calendar.current.startOfDay(for: Date())) ?? Date()
        library.saveTrip(Trip(name: resorts[0].name, start: soon, end: soon.addingTimeInterval(3 * 86_400), resort: resorts[0]))
        if !library.isFavorite(resorts[1]) { library.toggleFavorite(resorts[1]) }
        // For the picture of the question asked at the end of a day.
        if screen == "snow", let last = library.days.first { library.ask(last.id) }
        // For the picture of the days deleted: one of them, deleted nine days ago.
        if screen == "bin", let old = library.days.dropFirst().first {
            library.delete(old.id, at: Date().addingTimeInterval(-9 * 86_400))
        }
        return library
    }

    /// Ski areas for the pictures of the guide: real places, made-up snow.
    static let resorts = [
        Resort(id: "demo1", name: "Breuil-Cervinia", region: "Valle d'Aosta, Italia", lat: 45.9336, lon: 7.6295),
        Resort(id: "demo2", name: "Livigno", region: "Lombardia, Italia", lat: 46.5386, lon: 10.1357),
        Resort(id: "demo3", name: "Courmayeur", region: "Valle d'Aosta, Italia", lat: 45.7969, lon: 6.9689),
    ]

    /// Made-up names for the pistes and the lift, as OpenStreetMap would give them.
    private static func name(_ day: inout SkiDay) {
        let pistes = [("Pista del Sole", "easy", "3"), ("Gran Bosco", "intermediate", "7"), ("Canalone", "advanced", "5")]
        for i in day.segments.indices {
            switch day.segments[i].kind {
            case .run:
                let piste = pistes[(day.segments[i].number - 1) % pistes.count]
                day.segments[i].name = piste.0
                day.segments[i].difficulty = piste.1
                day.segments[i].ref = piste.2
            case .lift:
                day.segments[i].name = "Seggiovia Cima Bianca"
            case .idle:
                break
            }
        }
    }

    /// A day under way, stopped in the middle of its last run as if it were now; nothing yet for
    /// the screen before starting.
    static func recorder() -> Recorder {
        // The watch records: the iPhone does not.
        if screen == "ready" || screen == "watch" { return Recorder(journal: nil) }
        let recorder = Recorder.preview(underWay())
        // Passed to the watch a moment ago: the watch has not said anything yet.
        if screen == "handed" { recorder.handOff() }
        return recorder
    }

    /// For `-screen watch`: the day under way on the watch, as it told it.
    static func watchDay() -> WatchDay {
        if screen == "handed" {
            let day = WatchDay(directory: nil)
            day.expect(underWay())
            return day
        }
        guard screen == "watch" else { return WatchDay(directory: nil) }
        return WatchDay.preview(underWay(), heart: 132)
    }

    /// The points of a day under way, stopped in the middle of its last run as if it were now.
    private static func underWay() -> [TrackPoint] {
        let points = SkiSim.withPulse(SkiSim.day(laps: 4, start: Date(timeIntervalSinceNow: -3 * 3600), seed: 5))
        let runs = Segmenter.analyze(points).segments.filter { $0.kind == .run }
        guard let last = runs.last else { return points }
        let cut = last.start + (last.end - last.start) * 6 / 10
        let shift = Date().timeIntervalSince(points[cut].t)
        return points[...cut].map { p in
            var q = p
            q.t = p.t.addingTimeInterval(shift)
            return q
        }
    }
}
