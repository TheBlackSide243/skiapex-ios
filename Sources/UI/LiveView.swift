import MapKit
import SwiftUI
import UIKit

/// The day under way, on the sheet over the map: the speed, the numbers and the buttons. Before
/// starting: what you ride today and the button to begin. The map with the track is behind (see
/// `Backdrop`).
struct LiveView: View {
    @Environment(Recorder.self) private var recorder
    @Environment(Library.self) private var library
    @Environment(Social.self) private var social
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var phase
    @AppStorage(Prefs.sport) private var sport = Sport.ski.rawValue
    @State private var confirmStop = false
    @State private var saving = false
    @State private var saved: DaySummary?
    @State private var error: String?
    /// The pistes and the lifts around, to say which one is under the skis; where they were
    /// read for, and when they were last asked for.
    @State private var around: Terrain?
    @State private var aroundAt: TrackPoint?
    @State private var aroundTried: Date?
    @State private var passing = false
    @State private var confirmDiscard = false
    /// Your best runs on the pistes around, to measure the run under way against, and where they
    /// were read for.
    @State private var ghosts: [GhostLap] = []
    @State private var ghostsAt: TrackPoint?
    /// The day the Apple Watch is recording by itself, as it tells it.
    private var watchDay: WatchDay { WatchDay.shared }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 18) {
                    ErrorBanner(error: $error)
                    MeetingBanner()
                    if onWatch {
                        watchPanel
                    } else if recorder.state == .idle {
                        startPanel
                    } else {
                        livePanel
                    }
                }
                .padding(.horizontal, 20)
                .padding(.top, 26)
                .padding(.bottom, 20)
            }
            .screen()
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(item: $saved) { DayDetailView(id: $0.id) }
            // While a day is recorded, the friends on the map are asked for every half minute.
            .task(id: recorder.state == .recording) {
                guard recorder.state == .recording else { return }
                while !Task.isCancelled {
                    await loadAround()
                    await loadGhosts()
                    // In a pocket the friends come with the answer to the position sent (see
                    // `Social.sendPosition`): from here they are asked for only when nothing is
                    // sent and one of them being close is to be told.
                    let seen = await MainActor.run { UIApplication.shared.applicationState == .active }
                    let sharing = UserDefaults.standard.bool(forKey: Prefs.shareLive)
                    if seen || (!sharing && Nearby.enabled) { await social.loadLive() }
                    try? await Task.sleep(for: .seconds(30))
                }
            }
            // While this screen shows the day on the watch, the watch is told: it answers with its
            // beats and its speed as they change, not only every quarter of a minute.
            .task(id: looking) {
                guard looking else { return }
                while !Task.isCancelled {
                    WatchBridge.shared.look()
                    try? await Task.sleep(for: .seconds(10))
                }
            }
            .confirmationDialog("Finita la giornata?", isPresented: $confirmStop, titleVisibility: .visible) {
                Button("Salva la giornata") { Task { await save() } }
                // Asked once more: it is right under "Salva", and what it throws away does not come back.
                Button("Scarta la registrazione", role: .destructive) {
                    // Once this dialog is gone: two things cannot be shown at the same moment.
                    Task { @MainActor in
                        try? await Task.sleep(for: .milliseconds(350))
                        confirmDiscard = true
                    }
                }
                Button("Continua a sciare", role: .cancel) {}
            } message: {
                Text("Salvandola trovi discese, risalite e numeri in Giornate.")
            }
            .alert("Scartare la registrazione?", isPresented: $confirmDiscard) {
                Button("Scarta", role: .destructive) { recorder.forget() }
                Button("Annulla", role: .cancel) {}
            } message: {
                Text("Quello che hai registrato finora viene eliminato e non si può recuperare.")
            }
        }
    }

    /// The day is on the watch: passed to it from here, or begun there.
    private var onWatch: Bool { recorder.handed || (watchDay.active && recorder.state == .idle) }

    /// This screen is showing the day the watch records.
    private var looking: Bool { onWatch && watchDay.state != .ended && phase == .active }

    // MARK: Pieces

    /// What is happening now, the piste under the skis and how good the position is.
    private var status: some View {
        HStack(spacing: 8) {
            Circle().fill(statusColor).frame(width: 10, height: 10)
            Text(LocalizedStringKey(statusText)).font(.headline).foregroundStyle(Theme.text).lineLimit(1)
            if let way = wayNow, let name = way.label {
                if way.kind == .piste { PisteBadge(difficulty: way.difficulty, ref: way.ref, size: 22) }
                Text(name).font(.headline.weight(.regular)).foregroundStyle(Theme.sub).lineLimit(1)
            }
            Spacer(minLength: 6)
            if let alt = recorder.lastPoint?.alt {
                Label(Fmt.height(alt), systemImage: "mountain.2").font(.subheadline).foregroundStyle(Theme.sub).lineLimit(1)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var statusText: String {
        switch recorder.state {
        case .idle: return recorder.denied ? "Posizione non permessa" : "Pronto"
        case .paused: return recorder.recovered ? "Ripresa dopo la chiusura" : "In pausa"
        case .recording:
            switch recorder.analysis.current {
            case .run: return "In pista"
            case .lift: return "In risalita"
            case .idle: return "Fermo"
            }
        }
    }

    private var statusColor: Color {
        switch recorder.state {
        case .idle: return recorder.denied ? Theme.bad : Theme.sub
        case .paused: return Theme.warn
        case .recording:
            switch recorder.analysis.current {
            case .run: return Theme.accent
            case .lift: return Theme.lift
            case .idle: return Theme.good
            }
        }
    }

    /// Your best runs on the pistes around here, read from the days they were skied on: once
    /// for a place, and again after moving well away from it.
    private func loadGhosts() async {
        guard !Demo.isOn, let point = recorder.lastPoint else { return }
        if let at = ghostsAt, Geo.distance(at, point) < 5000 { return }
        ghostsAt = point
        let book = self.library
        let days = book.days
        ghosts = await Task.detached(priority: .utility) {
            Ghost.laps(nearLat: point.lat, lon: point.lon, days: days) { book.day($0) }
        }.value
    }

    /// Against your best on this piste: while going down, how far ahead or behind you are; on
    /// the lift after, how the run went. Only where you have skied before.
    @ViewBuilder private var ghostLine: some View {
        if Demo.isOn, Demo.screen == "live" {
            GhostPill(standing: Ghost.Standing(name: "Gran Bosco", delta: -3.2, best: 161, share: 0.6), live: true)
        } else if recorder.state == .recording, let run = recorder.lastRun {
            if run.live, let now = recorder.lastPoint, let standing = Ghost.standing(start: run.start, now: now, among: ghosts) {
                GhostPill(standing: standing, live: true)
            } else if !run.live, Date().timeIntervalSince(run.end.t) < 20 * 60,
                      let standing = Ghost.standing(start: run.start, now: run.end, among: ghosts), standing.share >= 0.5 {
                GhostPill(standing: standing, live: false)
            }
        }
    }

    /// The piste or the lift you are on, when the pistes around are known.
    private var wayNow: OSMWay? {
        guard recorder.state == .recording, let around, let point = recorder.lastPoint else { return nil }
        return Self.line(at: point, doing: recorder.analysis.current, in: around)
    }

    /// The piste (skiing) or the lift (going up) with a name closest to a point.
    static func line(at point: TrackPoint, doing kind: SegmentKind, in terrain: Terrain) -> OSMWay? {
        let wanted: OSMWay.Kind
        switch kind {
        case .run: wanted = .piste
        case .lift: wanted = .lift
        case .idle: return nil
        }
        guard let i = terrain.nearest(lat: point.lat, lon: point.lon, within: wanted == .piste ? 45 : 70, where: { $0.kind == wanted && $0.label != nil }) else { return nil }
        return terrain.ways[i]
    }

    /// Its name.
    static func way(at point: TrackPoint, doing kind: SegmentKind, in terrain: Terrain) -> String? {
        line(at: point, doing: kind, in: terrain)?.label
    }

    /// Whether the pistes around are to be read: while there are none, and again after moving
    /// well away from where they were read for (a map reaches about five kilometers). Once
    /// there is a map, not more often than every two minutes: without signal each try costs
    /// battery, and the map of before may still reach.
    static func readsAround(has: Bool, readAt: TrackPoint?, here: TrackPoint, tried: Date?, now: Date) -> Bool {
        guard has, let readAt else { return true }
        guard Geo.distance(readAt, here) >= 3000 else { return false }
        guard let tried else { return true }
        return now.timeIntervalSince(tried) >= 120
    }

    /// The pistes around the day under way: the ones downloaded, or asked to OpenStreetMap when
    /// the internet is allowed. Once for a place, and again after moving well away from it.
    private func loadAround() async {
        guard !Demo.isOn, let point = recorder.lastPoint else { return }
        guard Self.readsAround(has: around != nil, readAt: aroundAt, here: point, tried: aroundTried, now: Date()) else { return }
        aroundTried = Date()
        var found = Terrains.shared.known(lat: point.lat, lon: point.lon)
        if found == nil, UserDefaults.standard.object(forKey: Prefs.online) as? Bool ?? true {
            found = try? await Terrains.shared.terrain(lat: point.lat, lon: point.lon)
        }
        // With no map of the new place the one of before stays: its edge may still reach here.
        guard let found else { return }
        around = found
        aroundAt = point
    }

    @ViewBuilder private var startPanel: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Registra").font(.largeTitle.weight(.heavy)).foregroundStyle(Theme.text)
            Text(recorder.denied
                 ? LocalizedStringKey("Per registrare serve la posizione: permettila in Impostazioni → Ski Apex → Posizione.")
                 : LocalizedStringKey("Premi Inizia ai piedi della pista, metti l'iPhone in tasca e scia: discese e risalite le riconosce da sola."))
                .font(.subheadline).foregroundStyle(Theme.sub)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        if recorder.denied {
            Button {
                if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
            } label: { Label("Apri Impostazioni", systemImage: "gear") }
                .buttonStyle(PrimaryButtonStyle())
        } else {
            sportPicker
            Button {
                recorder.start()
            } label: { Label("Inizia la giornata", systemImage: "play.fill") }
                .buttonStyle(PrimaryButtonStyle())
                .sensoryFeedback(.start, trigger: recorder.state == .recording)
            if WatchBridge.shared.watchReady { watchButton("Registra con l'Apple Watch") }
        }
    }

    /// What is on the feet today: the day is saved as this.
    private var sportPicker: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Cosa fai oggi?").font(.headline).foregroundStyle(Theme.text)
            // All of them in sight, on as many lines as it takes: none is found by scrolling.
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 132), spacing: 8, alignment: .leading)], alignment: .leading, spacing: 8) {
                ForEach(Sport.allCases) { one in
                    Button { sport = one.rawValue } label: {
                        ChoicePill(title: one.label, symbol: one.symbol, on: sport == one.rawValue, wide: true)
                    }
                    .buttonStyle(PressStyle())
                }
            }
            .sensoryFeedback(.selection, trigger: sport)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// The day passes to the watch: the iPhone can be put away.
    private func watchButton(_ title: String) -> some View {
        Button {
            passing = true
            Task {
                if let note = await WatchBridge.shared.handOff() { error = note }
                passing = false
            }
        } label: {
            if passing { ProgressView() } else { Label(LocalizedStringKey(title), systemImage: "applewatch") }
        }
        .buttonStyle(SecondaryButtonStyle())
        .disabled(passing)
    }

    /// The day the watch is recording: its numbers as it tells them. Also right after the day
    /// was passed to it, with what the iPhone recorded, until the watch speaks.
    @ViewBuilder private var watchPanel: some View {
        let day = watchDay
        HStack(spacing: 8) {
            Circle().fill(watchColor).frame(width: 10, height: 10)
            Text(LocalizedStringKey(watchText)).font(.headline).foregroundStyle(Theme.text).lineLimit(1)
            Spacer(minLength: 6)
            Label("Apple Watch", systemImage: "applewatch").font(.subheadline).foregroundStyle(Theme.sub).lineLimit(1)
        }
        .accessibilityElement(children: .combine)
        HStack(alignment: .lastTextBaseline) {
            let speed = day.speed.map { Fmt.speedValue($0) } ?? "–"
            FigureText("\(speed) \(Fmt.speedUnit)", big: .system(size: 84, weight: .heavy, design: .rounded), small: .system(size: 18, weight: .bold, design: .rounded))
                .foregroundStyle(Theme.text)
                .contentTransition(.numericText())
                .animation(.snappy, value: speed)
                .lineLimit(1).minimumScaleFactor(0.6)
            Spacer()
            VStack(alignment: .trailing, spacing: 4) {
                TimelineView(.periodic(from: .now, by: 1)) { _ in
                    Text(Fmt.clock(watchElapsed)).font(.title2.weight(.bold)).monospacedDigit().foregroundStyle(Theme.text)
                }
                if let heart = day.heart {
                    Label("\(heart)", systemImage: "heart.fill").font(.subheadline.weight(.semibold)).monospacedDigit()
                        .foregroundStyle(Theme.bad)
                        .accessibilityLabel(Text("\(heart) battiti al minuto"))
                } else {
                    Text("dall'inizio").font(.subheadline).foregroundStyle(Theme.sub)
                }
            }
        }
        numbers(day.analysis.stats)
        if Effort.onMap { EffortStrip(measured: day.effortMeasured) }
        if day.state == .recording, day.heart == nil, let start = day.start, Date().timeIntervalSince(start) > 90 {
            Label("Il Watch non manda il battito: controlla che Ski Apex possa leggerlo in Impostazioni → Salute → Accesso ai dati e dispositivi.",
                  systemImage: "heart.slash")
                .font(.caption).foregroundStyle(Theme.warn)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        Words(watchWords)
        if let updated = day.updated {
            TimelineView(.periodic(from: .now, by: 15)) { _ in
                Label(String(localized: "Ultimo aggiornamento dal Watch: \(Fmt.time(updated))"), systemImage: "arrow.triangle.2.circlepath")
                    .font(.caption).foregroundStyle(Theme.sub)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        if recorder.handed {
            Button { recorder.takeBack() } label: { Label("Torna a registrare con l'iPhone", systemImage: "iphone") }
                .buttonStyle(SecondaryButtonStyle())
        } else if !recorder.denied {
            // Begun on the watch, which may be off or far by now: the iPhone can always record
            // a day of its own. The watch's still arrives when it ends.
            Button { recorder.start() } label: { Label("Registra con l'iPhone", systemImage: "iphone") }
                .buttonStyle(SecondaryButtonStyle())
        }
    }

    private var watchText: String {
        switch watchDay.state {
        case .none: return "Aspetto il Watch"
        case .paused: return "In pausa sul Watch"
        case .ended: return "Finita sul Watch"
        default:
            switch watchDay.analysis.current {
            case .run: return "In pista"
            case .lift: return "In risalita"
            case .idle: return "Fermo"
            }
        }
    }

    private var watchColor: Color {
        switch watchDay.state {
        case .none, .paused: return Theme.warn
        case .ended: return Theme.sub
        default:
            switch watchDay.analysis.current {
            case .run: return Theme.accent
            case .lift: return Theme.lift
            case .idle: return Theme.good
            }
        }
    }

    private var watchWords: LocalizedStringKey {
        if watchDay.state == nil {
            return "Il Watch non ha ancora risposto: se la registrazione non parte da sola, apri Ski Apex sul Watch. Qui restano i numeri registrati dall'iPhone; a fine giornata le due parti diventano una sola."
        }
        return watchDay.state == .ended
            ? "Il Watch ha finito la giornata: arriva qui da sola appena è vicino all'iPhone, con il resto dei punti."
            : "Il Watch registra la giornata e il battito. Qui vedi i suoi numeri e la traccia sulla mappa: quasi in diretta con questa schermata aperta e il Watch vicino, altrimenti ogni quarto di minuto. Pausa e Fine si premono sul Watch."
    }

    private var watchElapsed: TimeInterval {
        guard let start = recorder.handed ? (recorder.startDate ?? watchDay.start) : watchDay.start else { return 0 }
        let end = watchDay.state == .recording ? Date() : (watchDay.lastPoint?.t ?? Date())
        return max(0, end.timeIntervalSince(start))
    }

    /// The six numbers of the day under way.
    private func numbers(_ s: DayStats) -> some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), alignment: .leading, spacing: 18) {
            LiveCell(value: "\(s.runs)", label: "discese", symbol: "arrow.triangle.2.circlepath")
            LiveCell(value: Fmt.height(s.vertical), label: "dislivello", symbol: "arrow.down")
            LiveCell(value: Fmt.speed(s.maxSpeed), label: "vel. max", symbol: "speedometer")
            LiveCell(value: Fmt.distance(s.runDistance), label: "sciati", symbol: "arrow.right")
            LiveCell(value: "\(s.lifts)", label: "risalite", symbol: "cablecar")
            LiveCell(value: Fmt.height(s.topAlt), label: "quota max", symbol: "mountain.2")
        }
    }

    /// The map of here, kept by itself when the day began: said while it comes and once it is there.
    @ViewBuilder private var mapNote: some View {
        switch AutoMap.shared.state {
        case .loading:
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("Scarico la mappa di qui…").font(.caption).foregroundStyle(Theme.sub)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        case .kept(let name):
            Label("Mappa di \(name) scaricata: funziona anche senza campo", systemImage: "checkmark.circle.fill")
                .font(.caption).foregroundStyle(Theme.good).lineLimit(2)
                .frame(maxWidth: .infinity, alignment: .leading)
        case .idle, .failed:
            EmptyView()
        }
    }

    @ViewBuilder private var livePanel: some View {
        status
        mapNote
        ghostLine
        HStack(alignment: .lastTextBaseline) {
            FigureText("\(currentSpeed) \(Fmt.speedUnit)", big: .system(size: 84, weight: .heavy, design: .rounded), small: .system(size: 18, weight: .bold, design: .rounded))
                .foregroundStyle(Theme.text)
                .contentTransition(.numericText())
                .animation(.snappy, value: currentSpeed)
                .lineLimit(1).minimumScaleFactor(0.6)
            Spacer()
            VStack(alignment: .trailing, spacing: 4) {
                TimelineView(.periodic(from: .now, by: 1)) { _ in
                    Text(Fmt.clock(elapsed)).font(.title2.weight(.bold)).monospacedDigit().foregroundStyle(Theme.text)
                }
                if let heart = recorder.heart {
                    Label("\(heart)", systemImage: "heart.fill").font(.subheadline.weight(.semibold)).monospacedDigit()
                        .foregroundStyle(Effort.color(Effort.zone(Double(heart), top: Effort.top)))
                        .accessibilityLabel(Text("\(heart) battiti al minuto"))
                } else {
                    Text("dall'inizio").font(.subheadline).foregroundStyle(Theme.sub)
                }
            }
        }
        numbers(recorder.analysis.stats)
        if Effort.onMap { EffortStrip(measured: recorder.effortMeasured) }
        HStack(spacing: 10) {
            if recorder.state == .recording {
                Button { recorder.pause() } label: { Label("Pausa", systemImage: "pause.fill") }
                    .buttonStyle(PrimaryButtonStyle())
            } else {
                Button { recorder.resume() } label: { Label("Riprendi", systemImage: "play.fill") }
                    .buttonStyle(PrimaryButtonStyle())
            }
            Button { confirmStop = true } label: {
                if saving { ProgressView() } else { Text("Fine") }
            }
            .buttonStyle(SecondaryButtonStyle(color: Theme.bad))
            .frame(maxWidth: 120)
            .disabled(saving)
        }
        if WatchBridge.shared.watchReady { watchButton("Continua sul Watch") }
    }

    private var currentSpeed: String {
        guard recorder.state == .recording, let p = recorder.lastPoint, p.speed >= 0,
              Demo.isOn || Date().timeIntervalSince(p.t) < 10 else { return "0" }
        return Fmt.speedValue(p.speed)
    }

    private var elapsed: TimeInterval {
        guard let start = recorder.startDate else { return 0 }
        return Date().timeIntervalSince(start)
    }

    // MARK: Saving

    private func save() async {
        saving = true
        defer { saving = false }
        do {
            if let day = try Session.finish() {
                saved = day
            } else {
                error = String(localized: "Troppo pochi punti GPS: non c'è niente da salvare.")
            }
        } catch {
            // The points stay: the day can be saved again from the paused recording.
            self.error = String(localized: "Non sono riuscito a salvare la giornata: \(error.localizedDescription)")
        }
    }
}

/// A few words under the numbers.
private struct Words: View {
    let text: LocalizedStringKey
    init(_ text: LocalizedStringKey) { self.text = text }

    var body: some View {
        Text(text).font(.footnote).foregroundStyle(Theme.sub)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// One of the six numbers of the day under way.
private struct LiveCell: View {
    let value: String
    let label: String
    let symbol: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            FigureText(value, big: .system(.title3, design: .rounded, weight: .bold), small: .system(.caption, design: .rounded, weight: .bold))
                .foregroundStyle(Theme.text)
                .lineLimit(1).minimumScaleFactor(0.6)
                .contentTransition(.numericText())
            HStack(spacing: 4) {
                Image(systemName: symbol).font(.caption2.weight(.bold)).accessibilityHidden(true)
                Text(LocalizedStringKey(label)).font(.footnote)
            }
            .foregroundStyle(Theme.sub).lineLimit(1).minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

/// How the run stands against your best on its piste: ahead in green, behind in red.
struct GhostPill: View {
    let standing: Ghost.Standing
    /// Still going down: otherwise it is the verdict of the run just ended.
    let live: Bool

    private var color: Color { standing.even ? Theme.sub : standing.ahead ? Theme.good : Theme.bad }

    private var words: String {
        let gap = Ghost.text(standing.delta)
        if standing.even { return String(localized: live ? "Pari con il tuo migliore" : "Come il tuo migliore") }
        if live { return standing.ahead ? String(localized: "Avanti di \(gap)") : String(localized: "Indietro di \(gap)") }
        return standing.ahead ? String(localized: "\(gap) più veloce del tuo migliore") : String(localized: "\(gap) più lenta del tuo migliore")
    }

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: standing.even ? "equal" : standing.ahead ? "arrow.up.right" : "arrow.down.right")
                .font(.footnote.weight(.bold)).foregroundStyle(color)
                .frame(width: 36, height: 36)
                .background(color.opacity(0.18), in: Circle())
            VStack(alignment: .leading, spacing: 2) {
                Text(words).font(.headline).monospacedDigit().foregroundStyle(color)
                    .contentTransition(.numericText())
                    .lineLimit(1).minimumScaleFactor(0.7)
                Text("\(standing.name) · il tuo migliore \(Fmt.lap(standing.best))")
                    .font(.caption).foregroundStyle(Theme.sub).lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.input, in: Theme.roundSmall)
        .accessibilityElement(children: .combine)
    }
}
