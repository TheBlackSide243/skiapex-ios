import AppIntents
import Foundation

/// The one recorder and the one library of the app: the screens and the Siri commands use the same.
enum Shared {
    static let library: Library = Demo.isOn ? Demo.library() : Library()
    static let recorder: Recorder = Demo.isOn ? Demo.recorder() : Recorder()
    static let guide = Guide(demo: Demo.isOn ? Demo.resorts : [])
    static let social = Social(demo: Demo.isOn)
    static let announcements = Announcements(demo: Demo.isOn)
}

/// The end of a day, from the Fine button or from a Siri command.
enum Session {
    /// Stops the recording and saves the day. nil when too little was recorded: then it is
    /// thrown away. If it cannot be saved the recording stays, paused, to try again.
    @MainActor static func finish() throws -> DaySummary? {
        let recorder = Shared.recorder
        let points = recorder.stop()
        guard points.count >= 10 else {
            recorder.forget()
            return nil
        }
        // The town, the names of the pistes and the weather are asked for once it is saved.
        var day = SkiDay(points: points, sport: Sport.current)
        // On the skis, or the board, the days of this activity go on.
        day.gear = Gears.pick(for: Sport.current, in: Shared.library.gear)?.id
        // The turns and the jumps the motion sensors counted: the ones made during a run.
        if let moves = recorder.moves?.kept(in: day.segments), !moves.isEmpty { day.motion = moves }
        do {
            try Shared.library.save(day)
        } catch {
            recorder.hold()
            throw error
        }
        recorder.forget()
        // Asked as soon as the app is looked at: how was the snow?
        Shared.library.ask(day.id)
        // The wax or the edges may be due with this day.
        Gears.tell(after: day.summary, in: Shared.library)
        Task { await Shared.library.enrich(day.id) }
        Task { @MainActor in AutoMap.shared.rest() }
        // The friends' leaderboard hears about the new day.
        Task { await Shared.social.refresh(season: Season(day.start), days: Shared.library.days) }
        if UserDefaults.standard.bool(forKey: Prefs.healthAuto) {
            Task { _ = try? await HealthSync.save(day.id) }
        } else if Pulse.isOn {
            // Nothing is written to Health, but the heart of the day is read from it.
            Task { _ = try? await HealthSync.save(day.id, workout: false) }
        }
        // To Strava by itself, for who asked for it.
        if Strava.auto, Strava.shared.connected {
            Task { _ = try? await Strava.shared.upload(day.id) }
        }
        return day.summary
    }

    /// A recording left paused since another day is that day's: it is saved as it is, so that
    /// today's begins on its own instead of going on from it. If it cannot be saved it stays.
    @MainActor static func closeStale() {
        guard Shared.recorder.stale() else { return }
        _ = try? finish()
    }
}

struct StartDayIntent: AppIntent {
    static var title: LocalizedStringResource = "Inizia la giornata"
    static var description = IntentDescription("Avvia la registrazione della giornata sugli sci, o la riprende se è in pausa.")
    // The first time, iOS asks for the location on screen.
    static var openAppWhenRun = true

    @MainActor func perform() async throws -> some IntentResult & ProvidesDialog {
        let recorder = Shared.recorder
        // The watch has the day: begun again here there would be two of it.
        guard !recorder.handed else {
            return .result(dialog: "La giornata è sul Watch. Per continuarla qui apri Ski Apex.")
        }
        Session.closeStale()
        switch recorder.state {
        case .recording:
            return .result(dialog: "La registrazione è già in corso.")
        case .paused:
            recorder.resume()
            return .result(dialog: "Registrazione ripresa.")
        case .idle:
            recorder.start()
            return .result(dialog: "Registrazione avviata. Buone discese!")
        }
    }
}

struct PauseDayIntent: AppIntent {
    static var title: LocalizedStringResource = "Metti in pausa la giornata"
    static var description = IntentDescription("Mette in pausa la registrazione in corso.")

    @MainActor func perform() async throws -> some IntentResult & ProvidesDialog {
        guard Shared.recorder.state == .recording else {
            return .result(dialog: "Non c'è una registrazione in corso.")
        }
        Shared.recorder.pause()
        return .result(dialog: "Registrazione in pausa.")
    }
}

struct FinishDayIntent: AppIntent {
    static var title: LocalizedStringResource = "Finisci la giornata"
    static var description = IntentDescription("Ferma la registrazione e salva la giornata.")

    @MainActor func perform() async throws -> some IntentResult & ProvidesDialog {
        guard Shared.recorder.state != .idle else {
            return .result(dialog: "Non c'è una registrazione in corso.")
        }
        // The watch has the rest of this day: ended from here it would be cut in two.
        guard !Shared.recorder.handed else {
            return .result(dialog: "La giornata continua sul Watch: finiscila da lì.")
        }
        guard let day = try Session.finish() else {
            return .result(dialog: "Troppo pochi punti GPS: non c'era niente da salvare.")
        }
        let text = String(localized: "Giornata salvata: \(day.stats.runs) discese, \(Fmt.height(day.stats.vertical)) di dislivello.")
        return .result(dialog: IntentDialog(stringLiteral: text))
    }
}

struct SkiApexShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: StartDayIntent(),
                    phrases: ["Inizia la giornata con \(.applicationName)", "Avvia la registrazione con \(.applicationName)"],
                    shortTitle: "Inizia la giornata", systemImageName: "play.fill")
        AppShortcut(intent: PauseDayIntent(),
                    phrases: ["Metti in pausa \(.applicationName)"],
                    shortTitle: "Pausa", systemImageName: "pause.fill")
        AppShortcut(intent: FinishDayIntent(),
                    phrases: ["Finisci la giornata con \(.applicationName)", "Salva la giornata con \(.applicationName)"],
                    shortTitle: "Finisci la giornata", systemImageName: "flag.checkered")
    }
}
