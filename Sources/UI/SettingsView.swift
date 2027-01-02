import CoreLocation
import SwiftUI
import UniformTypeIdentifiers

/// The pages the settings open.
enum SettingsPage: String, Hashable {
    case profile, look, recording, integrations, maps, backup, help, announcements, news, privacy, credits, gift
}

/// Settings: your profile at the top, then a short list of pages, each with its own things, and
/// what the app is at the bottom.
struct SettingsView: View {
    @Environment(Social.self) private var social
    @Environment(Library.self) private var library
    @State private var path: [SettingsPage] = SettingsView.demoPath

    /// For the pictures: `-screen looks` and `-screen profile` open a page.
    private static var demoPath: [SettingsPage] {
        switch Demo.screen {
        case "looks": [.look]
        case "profile": [.profile]
        case "gps": [.recording]
        case "integrations": [.integrations]
        case "news": [.news]
        case "announcements": [.announcements]
        case "announce": [.profile]
        case "privacy": [.privacy]
        case "credits": [.credits]
        case "gift": [.gift]
        default: []
        }
    }

    private var version: String {
        let v = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
        let b = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?"
        return "v\(v) (\(b))"
    }

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                VStack(spacing: 14) {
                    profileCard
                    MenuGroup {
                        MenuRow(page: .look, symbol: "paintpalette.fill", color: Color(hex: 0x8b5cf6), title: "Aspetto",
                                detail: String(localized: String.LocalizationValue(Looks.shared.look.label)))
                        MenuRow(page: .recording, symbol: "slider.horizontal.3", color: Color(hex: 0x3b82f6), title: "Registrazione")
                        MenuRow(page: .integrations, symbol: "arrow.left.arrow.right", color: Color(hex: 0x6366f1), title: "Integrazioni")
                        MenuRow(page: .maps, symbol: "map.fill", color: Color(hex: 0x14b8a6), title: "Mappe scaricate")
                        MenuRow(page: .backup, symbol: "archivebox.fill", color: Color(hex: 0x22a55b), title: "Copia di sicurezza", last: true)
                    }
                    MenuGroup {
                        MenuRow(page: .help, symbol: "questionmark.bubble.fill", color: Color(hex: 0xef4444), title: "Aiuto e prova", last: true)
                    }
                    about
                    MenuGroup {
                        MenuRow(page: .announcements, symbol: "megaphone.fill", color: Color(hex: 0xec4899), title: "Annunci")
                        MenuRow(page: .news, symbol: "sparkles", color: Color(hex: 0xeab308), title: "Novità")
                        MenuRow(page: .privacy, symbol: "lock.shield.fill", color: Color(hex: 0x0ea5e9), title: "Ski Apex e i tuoi dati")
                        MenuRow(page: .credits, symbol: "hammer.fill", color: Color(hex: 0xf97316), title: "Riconoscimenti")
                        MenuRow(page: .gift, symbol: "cup.and.saucer.fill", color: Color(hex: 0x9a6b4f), title: "Un caffè per Ski Apex", last: true)
                    }
                    HStack(spacing: 10) {
                        ShareLink(item: Server.store) { tile("Consiglia Ski Apex", symbol: "square.and.arrow.up") }
                            .buttonStyle(PressStyle())
                        Link(destination: Server.support) { tile("Assistenza", symbol: "lifepreserver") }
                            .buttonStyle(PressStyle())
                    }
                }
                .padding(16)
            }
            .screen()
            .navigationTitle("Impostazioni")
            .navigationDestination(for: SettingsPage.self) { page in
                switch page {
                case .profile: ProfileView()
                case .look: LookPage()
                case .recording: RecordingPage()
                case .integrations: IntegrationsPage()
                case .maps: MapsPage()
                case .backup: BackupPage()
                case .help: HelpPage()
                case .announcements: AnnouncementsPage()
                case .news: NewsPage()
                case .privacy: PrivacyPage()
                case .credits: CreditsPage()
                case .gift: GiftPage()
                }
            }
        }
    }

    /// Who you are for your friends, or the way to an account.
    private var profileCard: some View {
        NavigationLink(value: SettingsPage.profile) {
            HStack(spacing: 14) {
                if let account = social.account {
                    Avatar(id: account.id, name: account.name, photo: account.photo, size: 62)
                } else {
                    Image(systemName: "person.fill").font(.title2).foregroundStyle(Theme.accent)
                        .frame(width: 62, height: 62)
                        .background(Theme.deep, in: Circle())
                        .overlay(Circle().strokeBorder(Theme.line, lineWidth: 1))
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text(social.account?.name ?? String(localized: "Accedi o crea un account"))
                        .font(.display(.headline)).foregroundStyle(Theme.text).lineLimit(1).minimumScaleFactor(0.7)
                    Text(LocalizedStringKey(social.signedIn ? "Profilo, foto e account" : "Per le classifiche e gli amici in diretta"))
                        .font(.caption).foregroundStyle(Theme.sub).lineLimit(2)
                }
                Spacer(minLength: 6)
                Image(systemName: "chevron.right").font(.caption.weight(.bold)).foregroundStyle(Theme.sub)
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .card()
        }
        .buttonStyle(PressStyle())
    }

    /// What the app is, with its icon and its version.
    private var about: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 14) {
                Image(IconArt.previewInUse)
                    .resizable()
                    .frame(width: 60, height: 60)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Theme.line, lineWidth: 1))
                VStack(alignment: .leading, spacing: 2) {
                    Text("Ski Apex").font(.display(.title3)).foregroundStyle(Theme.text)
                    Text(version).font(.subheadline).foregroundStyle(Theme.sub)
                }
            }
            Text("Il diario delle tue giornate sulla neve: registra discese e risalite da sola, e tiene tutto sul tuo iPhone. \(library.days.count) giornate salvate.")
                .prose().font(.subheadline).foregroundStyle(Theme.sub)
                .fixedSize(horizontal: false, vertical: true)
            Text("Niente pubblicità, niente abbonamenti, niente dati venduti.")
                .prose().font(.subheadline).foregroundStyle(Theme.sub)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 6)
        .padding(.vertical, 8)
    }

    private func tile(_ title: String, symbol: String) -> some View {
        VStack(spacing: 6) {
            Image(systemName: symbol).font(.body.weight(.semibold))
            Text(LocalizedStringKey(title)).font(.caption.weight(.semibold)).multilineTextAlignment(.center)
        }
        .foregroundStyle(Theme.accent)
        .frame(maxWidth: .infinity)
        .padding(.vertical, 14)
        .padding(.horizontal, 8)
        .card()
    }
}

/// A group of rows in one card.
struct MenuGroup<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        VStack(spacing: 0) { content }
            .padding(.horizontal, 14)
            .frame(maxWidth: .infinity)
            .card()
    }
}

/// One row of the settings: a colored tile with a symbol, a title, and the page it opens.
struct MenuRow: View {
    let page: SettingsPage
    let symbol: String
    let color: Color
    let title: String
    var detail: String?
    /// The last of its group: no line under it.
    var last = false

    var body: some View {
        NavigationLink(value: page) {
            HStack(spacing: 14) {
                Image(systemName: symbol)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.white)
                    .frame(width: 34, height: 34)
                    .background(color.gradient, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                    .accessibilityHidden(true)
                Text(LocalizedStringKey(title)).font(.body).foregroundStyle(Theme.text).lineLimit(1)
                    .layoutPriority(1)
                Spacer(minLength: 6)
                if let detail {
                    Text(detail).font(.subheadline).foregroundStyle(Theme.sub).lineLimit(1)
                }
                Image(systemName: "chevron.right").font(.caption.weight(.bold)).foregroundStyle(Theme.sub)
            }
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
            // The line under it starts where the words do.
            .overlay(alignment: .bottom) {
                if !last {
                    Rectangle().fill(Theme.line).frame(height: 1).padding(.leading, 48)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
    }
}

/// A page of the settings: its panels one under the other.
private struct SettingsPageBody<Content: View>: View {
    let title: String
    @ViewBuilder var content: Content

    var body: some View {
        ScrollView {
            VStack(spacing: 14) { content }
                .padding(16)
        }
        .screen()
        .navigationTitle(LocalizedStringKey(title))
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// A sentence of a page, in the plain face.
private struct Words: View {
    let text: LocalizedStringKey
    var small = false

    init(_ text: LocalizedStringKey, small: Bool = false) {
        self.text = text
        self.small = small
    }

    var body: some View {
        Text(text).prose().font(small ? .caption : .subheadline).foregroundStyle(Theme.sub)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: The pages

private struct LookPage: View {
    var body: some View {
        SettingsPageBody(title: "Aspetto") { LookPanel() }
    }
}

/// The four activities, two by two, as the pills of the seasons are: in the one row of a
/// segmented picker, where the buttons of the right edge take their room, "Snowboard" was cut
/// ("Snowb…").
private struct SportPills: View {
    @Binding var sport: String

    var body: some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible())], spacing: 8) {
            ForEach(Sport.allCases) { one in
                let on = one.rawValue == sport
                Button { withAnimation(.snappy) { sport = one.rawValue } } label: {
                    Text(LocalizedStringKey(one.label)).font(.subheadline.weight(.semibold))
                        .lineLimit(1).minimumScaleFactor(0.8)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .foregroundStyle(on ? Theme.onAccent : Theme.text)
                        .background(on ? Theme.accent : Theme.input, in: Capsule())
                }
                .buttonStyle(PressStyle())
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
    }
}

/// What a recording is saved as and how its numbers are shown.
private struct RecordingPage: View {
    @Environment(Recorder.self) private var recorder
    @AppStorage(Prefs.units) private var units = Units.metric.rawValue
    @AppStorage(Prefs.mapLook) private var mapLook = MapLook.standard.rawValue
    @AppStorage(Prefs.sport) private var sport = Sport.ski.rawValue
    @AppStorage(GPSRate.key) private var rate = GPSRate.best.rawValue
    @AppStorage(Prefs.effortTrack) private var effortTrack = true
    @AppStorage(Prefs.heartTop) private var heartTop = 185.0
    @AppStorage(Prefs.motion) private var motion = true
    @AppStorage(Prefs.motionLog) private var motionLog = false
    /// Bytes of readings of the motion sensors kept in Documents/Sensori.
    @State private var readings = MotionReadings.size

    var body: some View {
        SettingsPageBody(title: "Registrazione") {
            Panel("Attività") {
                SportPills(sport: $sport)
                Words("Le nuove giornate vengono salvate così. Puoi cambiarlo per ogni giornata dal suo menu.", small: true)
            }
            Panel("Unità") {
                Picker("Unità", selection: $units) {
                    ForEach(Units.allCases) { Text($0.label).tag($0.rawValue) }
                }
                .pickerStyle(.segmented)
            }
            Panel("Mappa") {
                Picker("Mappa", selection: $mapLook) {
                    ForEach(MapLook.allCases) { Text(LocalizedStringKey($0.label)).tag($0.rawValue) }
                }
                .pickerStyle(.segmented)
            }
            Panel("Traccia sulla mappa") {
                Picker("Traccia sulla mappa", selection: $effortTrack) {
                    Text("Sforzo").tag(true)
                    Text("Piste").tag(false)
                }
                .pickerStyle(.segmented)
                .onChange(of: effortTrack) {
                    if recorder.state != .idle { recorder.refresh() }
                }
                if effortTrack { EffortLegend() }
                Words(effortTrack
                      ? "Mentre registri, la linea della giornata prende i colori dello sforzo: dal battito, se un Apple Watch lo dà, altrimenti stimato da velocità e curve."
                      : "Mentre registri, ogni discesa prende il colore della sua pista, e viola dove la pista non si conosce.", small: true)
            }
            Panel("Battito massimo") {
                Stepper(value: $heartTop, in: 140...220, step: 1) {
                    Text(verbatim: "\(Int(heartTop)) bpm").font(.display(.headline)).monospacedDigit().foregroundStyle(Theme.text)
                }
                Words("I cinque livelli dello sforzo sono parti di questo numero: riposo sotto i sei decimi, poi leggero, medio, intenso e, dai nove decimi in su, massimo. Una stima comune è 220 meno la tua età.", small: true)
            }
            Panel("Un punto GPS ogni") {
                Picker("Un punto GPS ogni", selection: $rate) {
                    ForEach(GPSRate.allCases) { Text(LocalizedStringKey($0.label)).tag($0.rawValue) }
                }
                .pickerStyle(.segmented)
                .onChange(of: rate) {
                    recorder.applyRate()
                    WatchBridge.shared.retell()
                }
                Words(LocalizedStringKey(rateWords), small: true)
            }
            if MotionTracker.available || Demo.isOn {
                Panel("Curve e salti") {
                    Toggle(isOn: $motion) {
                        Text("Conta curve e salti").font(.subheadline).foregroundStyle(Theme.text)
                    }
                    .tint(Theme.accent)
                    Words("Mentre scendi, Ski Apex legge i sensori di movimento dell'iPhone e conta le curve, quanto pieghi e i salti con il tempo in aria: li trovi nella discesa e nella giornata. Sono stime, e cambiano con la tasca in cui tieni l'iPhone. In risalita e da fermo i sensori riposano. Non vale per le giornate registrate dal Watch.", small: true)
                    if motion {
                        Toggle(isOn: $motionLog) {
                            Text("Tieni le letture dei sensori").font(.subheadline).foregroundStyle(Theme.text)
                        }
                        .tint(Theme.accent)
                        Words("Per mettere a punto il conteggio sulla tua sciata: le letture delle discese vanno in un file al giorno nella cartella Sensori di Ski Apex, nell'app File. Circa 5 MB per ogni ora di discesa. Restano sul tuo iPhone finché non le elimini.", small: true)
                    }
                    if readings > 0 {
                        InfoRow("Letture tenute", ByteCountFormatter.string(fromByteCount: Int64(readings), countStyle: .file))
                        Button {
                            MotionReadings.erase()
                            readings = MotionReadings.size
                        } label: { Label("Elimina le letture", systemImage: "trash") }
                            .buttonStyle(SecondaryButtonStyle(color: Theme.bad))
                    }
                }
            }
            Panel("Sensori") {
                InfoRow("Posizione", permission)
                InfoRow("Barometro", recorder.hasBarometer ? String(localized: "Sì, per il dislivello") : String(localized: "No, quota dal GPS"))
            }
        }
    }

    private var rateWords: String {
        switch GPSRate(rawValue: rate) ?? .best {
        case .best: "Un punto ogni secondo: le linee più precise e la velocità massima più vera. Consuma di più."
        case .balanced: "Un punto ogni 2 secondi: quasi la stessa precisione, un po' meno batteria."
        case .saver: "Un punto ogni 5 secondi e un GPS meno preciso: la batteria dura di più, ma le curve sono meno fedeli e la velocità massima può uscire più bassa."
        }
    }

    private var permission: String {
        switch recorder.authorization {
        case .authorizedAlways, .authorizedWhenInUse: String(localized: "Permessa")
        case .denied, .restricted: String(localized: "Non permessa")
        default: String(localized: "Da chiedere")
        }
    }
}

/// What Ski Apex talks to: the internet for names and weather, Apple Health, the Apple Watch.
private struct IntegrationsPage: View {
    @AppStorage(Prefs.online) private var online = true
    @AppStorage(Prefs.healthAuto) private var healthAuto = false
    @AppStorage(Prefs.heartLive) private var heartLive = false
    @AppStorage(Prefs.weight) private var weight = Energy.usualWeight
    @AppStorage(Prefs.stravaAuto) private var stravaAuto = false
    @State private var stravaError: String?
    @State private var stravaBusy = false

    /// Opens the page of Strava. Closed without connecting, there is nothing to say.
    private func connectStrava() {
        stravaBusy = true
        Task { @MainActor in
            defer { stravaBusy = false }
            do {
                try await Strava.shared.connect()
            } catch Strava.Failure.canceled {
                // Nothing to say.
            } catch {
                stravaError = error.localizedDescription
            }
        }
    }

    var body: some View {
        SettingsPageBody(title: "Integrazioni") {
            Panel("Internet") {
                Toggle(isOn: $online) {
                    Text("Nomi delle piste e meteo").font(.subheadline).foregroundStyle(Theme.text)
                }
                .tint(Theme.accent)
                Words("Quando apri una giornata, Ski Apex chiede a OpenStreetMap i nomi delle piste e degli impianti della zona, attraverso il server di Ski Apex che tiene una copia della mappa, e a Open-Meteo il meteo di quel giorno. Viene inviata solo la zona della giornata, senza account e senza il tuo nome. Spento, non esce niente dall'iPhone.", small: true)
            }
            Panel("Calorie") {
                // A kilogram at a time, or a pound.
                Stepper(value: $weight, in: Energy.weights, step: Units.current == .metric ? 1 : 0.453_592_37) {
                    Text("Peso: \(Fmt.weight(weight))").font(.subheadline).monospacedDigit().foregroundStyle(Theme.text)
                }
                Words("Serve a stimare le calorie di una giornata, da quanto è durata e da quanto andavi: il numero che vedi nella giornata e quello che va in Salute con l'allenamento. Resta su questo iPhone.", small: true)
            }
            if HealthSync.available {
                Panel("Salute") {
                    Toggle(isOn: $healthAuto) {
                        Text("Salva le giornate in Salute").font(.subheadline).foregroundStyle(Theme.text)
                    }
                    .tint(Theme.accent)
                    Words("Ogni giornata finita viene salvata in Salute come allenamento di sci o snowboard, con il percorso, le discese una per una e le calorie stimate; se portavi un Apple Watch ne leggo il battito. Puoi farlo anche a mano dal menu di una giornata.", small: true)
                    Toggle(isOn: $heartLive) {
                        Text("Leggi il battito da Salute").font(.subheadline).foregroundStyle(Theme.text)
                    }
                    .tint(Theme.accent)
                    .onChange(of: heartLive) { _, on in
                        if on { Task { await Pulse.ask() } }
                    }
                    Words("Mentre registri con l'iPhone e quando la giornata finisce, Ski Apex legge da Salute il battito che un Apple Watch o una fascia ci scrivono: lo sforzo sulla mappa è allora quello vero. Non scrive niente e il battito resta nella giornata, sul tuo iPhone.", small: true)
                }
            }
            if Strava.shared.offered {
                Panel("Strava") {
                    ErrorBanner(error: $stravaError)
                    if let name = Strava.shared.athlete {
                        if name.isEmpty {
                            Words("Collegato a Strava.")
                        } else {
                            Words("Collegato a Strava come \(name).")
                        }
                        Toggle(isOn: $stravaAuto) {
                            Text("Carica ogni giornata finita").font(.subheadline).foregroundStyle(Theme.text)
                        }
                        .tint(Theme.accent)
                        Words("Dal menu di una giornata la carichi su Strava come attività, con la traccia e, se c'è, il battito. Il file va dall'iPhone a Strava; il server di Ski Apex serve solo al collegamento e non tiene niente.", small: true)
                        Button {
                            Task { await Strava.shared.disconnect() }
                        } label: { Label("Scollega Strava", systemImage: "xmark.circle") }
                            .buttonStyle(SecondaryButtonStyle(color: Theme.bad))
                    } else {
                        Words("Collega Strava per caricarci le giornate come attività, con la traccia e, se c'è, il battito. Ski Apex chiede solo il permesso di caricare: non legge niente del tuo account.", small: true)
                        // The words Strava asks for, as they are.
                        Button { connectStrava() } label: { Text(verbatim: "Connect with Strava").foregroundStyle(.white) }
                            .buttonStyle(PrimaryButtonStyle(color: Color(hex: StravaLink.orange)))
                            .disabled(stravaBusy)
                    }
                }
            }
            Panel("Apple Watch") {
                Words("Sul Watch, Ski Apex registra la giornata da sola con il GPS dell'orologio: l'iPhone può restare in tasca o a casa. Quando finisci, la giornata arriva qui in Giornate appena i due sono vicini.")
                Words("Se invece registri con l'iPhone, il Watch ne mostra i numeri e fa da telecomando: pausa, riprendi, fine. Se sul Watch non la trovi, installala dall'app Watch dell'iPhone.", small: true)
            }
            Panel("Siri e widget") {
                Words("\"Inizia la giornata con Ski Apex\", \"Metti in pausa Ski Apex\", \"Finisci la giornata con Ski Apex\": li trovi anche nell'app Comandi Rapidi. I widget \"Registra\" e \"Neve in arrivo\" si aggiungono dalla schermata Home tenendo premuto.", small: true)
            }
        }
        // Whether the server has a Strava application: Strava is shown only then.
        .task { await Strava.shared.look() }
    }
}

/// The ski areas kept on the iPhone.
private struct MapsPage: View {
    @AppStorage(Prefs.autoMap) private var auto = true

    var body: some View {
        SettingsPageBody(title: "Mappe scaricate") {
            Panel("Da sola") {
                Toggle(isOn: $auto) {
                    Text("Scarica la mappa quando inizi").font(.subheadline).foregroundStyle(Theme.text)
                }
                .tint(Theme.accent)
                Words("Quando inizi una giornata Ski Apex legge dove sei e tiene sull'iPhone piste, impianti e rifugi di lì; se ti sposti in un'altra zona scarica anche quella. Serve «Nomi delle piste e meteo» acceso, in Integrazioni.", small: true)
            }
            SavedMapsPanel()
            Words("La mappa di sfondo resta quella di Apple, che tiene in memoria solo le zone già guardate: prima di partire apri la mappa della stazione una volta con il campo.", small: true)
        }
    }
}

/// All the days in one file, and back.
private struct BackupPage: View {
    @Environment(Library.self) private var library
    @State private var backup: URL?
    @State private var restoring = false
    @State private var note: String?
    @State private var error: String?

    var body: some View {
        SettingsPageBody(title: "Copia di sicurezza") {
            Panel("Copia di sicurezza") {
                ErrorBanner(error: $error)
                Words("Tutte le giornate in un file zip, da conservare dove vuoi o da portare su un altro iPhone. Ripristinando, le giornate che ci sono già non vengono toccate.", small: true)
                Button {
                    do {
                        backup = try library.exportBackup()
                        note = nil
                    } catch {
                        self.error = error.localizedDescription
                    }
                } label: { Label("Prepara la copia", systemImage: "archivebox") }
                    .buttonStyle(SecondaryButtonStyle())
                    .disabled(library.days.isEmpty)
                if let backup {
                    ShareLink(item: backup) { Label("Salva o invia la copia", systemImage: "square.and.arrow.up") }
                        .buttonStyle(PrimaryButtonStyle())
                }
                Button { restoring = true } label: { Label("Ripristina da una copia", systemImage: "arrow.down.doc") }
                    .buttonStyle(SecondaryButtonStyle())
                if let note {
                    Text(note).font(.caption).foregroundStyle(Theme.good)
                }
            }
            CloudPanel()
            Panel("Dove sono le giornate") {
                InfoRow("Giornate salvate", "\(library.days.count)")
                Words("Sono su questo iPhone e le trovi anche nell'app File, nella cartella Ski Apex. Con la copia su iCloud accesa sono anche lì.", small: true)
            }
        }
        .fileImporter(isPresented: $restoring, allowedContentTypes: [.zip]) { result in
            do {
                let added = try library.restore(from: try result.get())
                note = String(localized: "Giornate aggiunte: \(added).")
            } catch {
                self.error = error.localizedDescription
            }
        }
    }
}

/// The copy of the days in iCloud: its switch, and what the last pass did.
private struct CloudPanel: View {
    @Environment(Library.self) private var library
    @AppStorage(Prefs.cloud) private var on = false

    var body: some View {
        let cloud = CloudCopy.shared
        Panel("iCloud") {
            Toggle(isOn: $on) {
                Text("Copia le giornate su iCloud").font(.subheadline).foregroundStyle(Theme.text)
            }
            .tint(Theme.accent)
            .onChange(of: on) { _, now in
                if now { Task { await cloud.sync(library) } } else { cloud.stop() }
            }
            Words("Accesa, ogni giornata salvata va anche nel tuo iCloud e torna da sola su un altro iPhone con lo stesso account, o su questo se lo cambi. Una giornata eliminata qui viene tolta anche lì. Il battito non ci va: resta sull'iPhone.", small: true)
            if on {
                switch cloud.state {
                case .off:
                    EmptyView()
                case .working:
                    HStack(spacing: 10) {
                        ProgressView()
                        Text("Controllo iCloud…").font(.subheadline).foregroundStyle(Theme.sub)
                    }
                case .unavailable:
                    Words("Qui iCloud non si può usare: l'iPhone non è collegato a iCloud, o iCloud Drive è spento, oppure questa versione dell'app non ce l'ha. Le giornate restano su questo iPhone.", small: true)
                case .failed(let why):
                    Text(why).font(.caption).foregroundStyle(Theme.bad)
                case .done:
                    InfoRow("Giornate su iCloud", "\(cloud.outcome.inCloud)")
                    if cloud.outcome.waiting > 0 {
                        InfoRow("In arrivo da iCloud", "\(cloud.outcome.waiting)")
                    }
                    if let last = cloud.last {
                        InfoRow("Ultimo controllo", Fmt.time(last))
                    }
                }
                Button { Task { await cloud.sync(library) } } label: { Label("Controlla ora", systemImage: "arrow.triangle.2.circlepath") }
                    .buttonStyle(SecondaryButtonStyle())
                    .disabled(cloud.state == .working)
            }
        }
        .task { if on { await cloud.sync(library) } }
    }
}

/// How it works, and a made-up day to try it.
private struct HelpPage: View {
    @Environment(Library.self) private var library
    @State private var made = false
    @State private var welcoming = false

    var body: some View {
        SettingsPageBody(title: "Aiuto e prova") {
            Panel("Presentazione") {
                Words("Cosa fa l'app e le cose da accendere, tutte insieme: posizione, battito, amici in diretta, sfida sulle piste, iCloud.")
                Button { welcoming = true } label: { Label("Rivedi la presentazione", systemImage: "play.rectangle") }
                    .buttonStyle(SecondaryButtonStyle())
            }
            .fullScreenCover(isPresented: $welcoming) {
                WelcomeView().modifier(Dressed())
            }
            Panel("Come funziona") {
                Words("Ski Apex registra il GPS circa una volta al secondo, anche a schermo spento, e misura la quota con il barometro. Una discesa è quando scendi muovendoti per almeno \(Int(Segmenter.minRunDrop)) m di dislivello; una risalita quando sali di almeno \(Int(Segmenter.minLiftGain)) m. Le soste brevi in pista restano dentro la discesa.")
                Words("Consigli: carica l'iPhone prima di partire, con il freddo la batteria scende in fretta. Tienilo in una tasca interna. Le giornate restano solo su questo iPhone e le trovi anche nell'app File, nella cartella Ski Apex.")
                Words("Velocità, distanze e quote sono stime del GPS e del barometro: non usarle per la sicurezza.", small: true)
            }
            Panel("Prova") {
                Words("Una giornata inventata, con risalite e discese, per vedere l'app senza andare sulla neve.")
                Button {
                    let laps = 6 + Int.random(in: 0...4)
                    let start = Calendar.current.date(bySettingHour: 9, minute: 0, second: 0, of: Date()) ?? Date()
                    var day = SkiDay(points: SkiSim.day(laps: laps, start: start, seed: UInt64.random(in: 1...1_000_000)),
                                     place: String(localized: "Giornata di prova"), sport: Sport.current)
                    // Made up: there is nothing to look for on the internet.
                    day.mapped = true
                    day.motion = SkiSim.moves(in: day.segments, seed: UInt64.random(in: 1...1_000_000))
                    day.weather = DayWeather(tempMin: -6, tempMax: -1, snowfall: 8, windMax: 15, code: 71)
                    try? library.save(day)
                    made = true
                } label: { Label("Crea una giornata di prova", systemImage: "wand.and.stars") }
                    .buttonStyle(SecondaryButtonStyle())
                    .sensoryFeedback(.success, trigger: made)
                if made {
                    Text("Fatto: la trovi in Giornate.").font(.caption).foregroundStyle(Theme.good)
                }
            }
        }
    }
}

/// What came with this version.
private struct NewsPage: View {
    /// What is said of the ski pass: with SnowitPass where this build names it (`Snowit.shown`).
    private static let passText: String = Snowit.shown
        ? "In Statistiche dici se hai lo stagionale, i giornalieri o SnowitPass e vedi quanto ti costa ogni giornata e ogni discesa. Con SnowitPass l'app stima gli addebiti dalle tariffe di Snowit e segue i traguardi di spesa."
        : "In Statistiche dici se hai lo stagionale o i giornalieri, scrivi quanto costa una giornata in ogni posto e vedi quanto ti costa ogni giornata, ogni discesa e ogni mille metri di dislivello."

    private static let news: [(symbol: String, title: String, text: String)] = [
        ("megaphone.fill", "Annunci", "Quando c'è qualcosa da dire a tutti (una novità, un avviso, un problema al server) lo trovi all'apertura dell'app e in Impostazioni → Annunci. Con un account arriva anche come notifica, che puoi spegnere lì."),
        ("hand.raised.fill", "Segnala e blocca", "Dai tre puntini accanto a un amico, o dal suo profilo, puoi segnalarlo a chi gestisce Ski Apex o bloccarlo. Chi è bloccato non rientra con nessun link: lo ritrovi nel tuo Profilo, tra le persone bloccate."),
        ("doc.text", "Condizioni e informativa", "Le condizioni d'uso e l'informativa sulla privacy per esteso: dal Profilo e da Impostazioni → Privacy."),
        ("arrow.left.arrow.right", "Curve e salti", "Mentre scendi l'iPhone conta le curve, quanto pieghi e i salti con il tempo in aria. Li trovi nella discesa, nella giornata e tra i record. Sono stime; si spengono in Impostazioni → Registrazione."),
        ("lock.fill", "La discesa sulla schermata di blocco", "Mentre scendi, la schermata di blocco e la Dynamic Island mostrano la velocità, quanto sei sceso e da quanto dura la discesa; in risalita, i numeri della giornata. Da lì metti anche in pausa e riprendi."),
        ("tag.fill", "Attrezzatura", "Sci e tavole con le giornate, i chilometri e il dislivello fatti con ognuno, e un promemoria per sciolina e lamine ogni tot giornate. In Statistiche; dal menu di una giornata scegli con cosa l'hai sciata."),
        ("flame", "Calorie e discese in Salute", "Ogni giornata ha le calorie stimate dal tuo peso, che dici in Impostazioni → Integrazioni. L'allenamento salvato in Salute ora ha le discese una per una, la distanza e le calorie."),
        ("exclamationmark.triangle.fill", "Valanghe e impianti aperti", "Nella pagina di una stazione il bollettino valanghe della zona, con il grado di pericolo per quota, e dove i gestori lo pubblicano (per ora Dolomiti Superski) quanti impianti e piste sono aperti adesso."),
        ("applewatch.radiowaves.left.and.right", "Continua sul Watch, guarda l'iPhone", "Passi la giornata al Watch, che registra anche il battito, e Registra sull'iPhone resta: velocità, battito e traccia quasi in diretta finché la tieni aperta."),
        ("flame.fill", "Lo sforzo sulla mappa", "Mentre scii la traccia prende i colori dello sforzo, dal riposo al massimo: dal battito con l'Apple Watch, altrimenti stimato da velocità e curve. Si cambia in Impostazioni → Registrazione."),
        ("heart.fill", "Dove ti sei impegnato", "Ogni giornata ha la sua pagina Sforzo: il tempo in ogni livello e, sulla mappa, i momenti più intensi. In Statistiche lo sforzo di tutta la stagione."),
        ("medal.fill", "Medaglie", "Sette per stagione, di bronzo, argento e oro. Le vedi in Statistiche e nel tuo profilo, e i tuoi amici nel loro: tocca un amico per aprire il suo."),
        ("play.rectangle.fill", "Presentazione", "All'avvio l'app si presenta e ti fa scegliere cosa accendere: battito, amici in diretta, sfida sulle piste, iCloud. La rivedi da Aiuto e prova."),
        ("location.fill", "Frequenza del GPS", "In Impostazioni → Registrazione scegli un punto ogni secondo, ogni 2 o ogni 5 secondi per risparmiare batteria. Vale anche per il Watch."),
        ("signpost.right.fill", "Le tue piste", "Per ogni pista quante volte l'hai fatta, il tuo tempo migliore e la velocità massima. In Statistiche, nella pagina di una stazione e di una discesa."),
        ("flag.checkered", "Sfida sulla pista", "Accendi la sfida e in ogni pista vedi la classifica dei tempi con i tuoi amici."),
        ("checkmark.seal.fill", "Piste completate", "Nella pagina di una stazione vedi quante delle sue piste hai già sciato e quali ti mancano. Sulla mappa, con Fatte, quelle ancora da fare sbiadiscono."),
        ("trophy.fill", "Trofei", "In Statistiche: giornate, velocità, dislivello, posti e piste nere. Si conquistano da soli, e la giornata che ne porta uno lo mostra."),
        ("film", "Video della giornata", "Dalla pagina di una giornata crei un video con la traccia che si disegna sulla mappa e i numeri che salgono, da mandare o pubblicare."),
        ("stopwatch.fill", "Contro il tuo migliore", "Mentre scendi una pista già fatta, in Registra vedi se sei avanti o indietro rispetto al tuo tempo migliore, e in seggiovia com'è andata."),
        ("target", "Obiettivi della stagione", "In Statistiche scegli un traguardo di giornate, dislivello o chilometri e vedi a che punto sei, con il ritmo che serve per arrivarci."),
        ("ticket.fill", "Skipass e costi", passText),
        ("bell.badge.fill", "Notifiche degli amici", "L'invito a un punto d'incontro, le risposte e le nuove amicizie arrivano come notifica anche ad app chiusa."),
        ("checkmark.circle.fill", "Ci sono, non vengo", "Un punto d'incontro arriva solo agli amici che quel giorno sciano lì. Rispondono se ci sono o no, e chi l'ha proposto vede chi ha accettato e chi ha rifiutato."),
        ("person.2.fill", "Punto d'incontro", "In Esplora tocca un rifugio, una pista o un impianto e scegli Troviamoci qui: gli amici lo vedono sulla mappa, con il percorso per arrivarci."),
        ("photo.fill", "Schede da condividere nuove", "Le discese nel colore della pista, il profilo della giornata e l'icona dell'app, in formato post o storia."),
        ("icloud.fill", "Copia su iCloud", "Le giornate anche nel tuo iCloud, per ritrovarle cambiando iPhone. Si accende in Copia di sicurezza, dove iCloud è disponibile."),
        ("applewatch", "Watch e widget rinnovati", "Lo stesso aspetto dell'app sul Watch e nei widget, e una complicazione per aprire Ski Apex dal quadrante."),
        ("chart.xyaxis.line", "Il profilo della giornata", "Su con gli impianti, giù per le piste nel colore dei cartelli: in ogni giornata dell'elenco e in testa alla sua pagina."),
        ("circle.fill", "Bollini delle piste", "Ogni pista con il suo colore e il suo numero, come sui cartelli; sulla mappa le discese prendono il colore della pista."),
        ("magnifyingglass", "La stazione sulla mappa", "Apri una stazione dalla Guida e la mappa dietro la mostra con tutte le piste e gli impianti."),
        ("eyeglasses", "Icona nuova", "Una maschera da sci con la vetta nella lente. Quattro disegni, e il primo anche negli altri colori: si scelgono in Aspetto."),
        ("map", "La mappa dietro a tutto", "Le schermate stanno su un pannello che tiri su e giù sopra la mappa; a destra la tua foto, Giornate, Guida, Amici e il pulsante per registrare."),
        ("mountain.2.fill", "Mappa invernale", "Neve, ombre e curve di livello disegnate dall'app, con le montagne di notte da lontano. Anche in giornata, discesa, Rivivi ed Esplora."),
        ("figure.snowboarding", "Cosa fai oggi?", "Sci, snowboard, telemark o slittino: lo scegli prima di iniziare a registrare."),
        ("snowflake", "Com'era la neve?", "A fine giornata dici com'era la neve: chi apre la stazione lo vede, insieme alla giornata media di chi ha sciato lì."),
        ("applewatch.radiowaves.left.and.right", "Continua sul Watch", "Inizi dall'iPhone, passi la giornata al Watch e metti via il telefono: a fine giornata arriva tutto qui."),
        ("mountain.2", "La pagina della stazione", "Piste, impianti, quote, la neve di oggi ora per ora e quella dell'ultima settimana."),
        ("arrow.down.circle", "Mappe scaricate", "Piste e impianti di una stazione sull'iPhone, per quando non c'è campo. E il nome della pista mentre scii."),
        ("square.and.arrow.up", "Riepilogo della stagione", "I numeri della stagione in un'immagine da condividere. Da Statistiche."),
        ("applewatch", "Il Watch registra da solo", "Con il GPS dell'orologio, senza iPhone: la giornata arriva qui quando finisci."),
        ("point.topleft.down.to.point.bottomright.curvepath", "Mappa delle piste e percorsi", "Piste, impianti e rifugi di una stazione, e la strada da un punto all'altro. Dalla Guida."),
        ("person.crop.circle", "Foto del profilo", "I tuoi amici ti vedono in classifica e sulla mappa con la tua foto."),
        ("person.badge.key", "Accesso con Apple e Google", "Un account per gli amici senza inventare una password."),
        ("paintpalette", "Temi e icone", "Sei aspetti per l'app e l'icona negli stessi colori."),
        ("square.grid.2x2", "Widget", "La neve in arrivo in una località a scelta, e un tasto per registrare."),
        ("dot.radiowaves.left.and.right", "Amici vicini", "In diretta sulla mappa, con un avviso quando uno è vicino; con il Bluetooth anche senza campo."),
    ]

    var body: some View {
        SettingsPageBody(title: "Novità") {
            Panel {
                ForEach(Array(Self.news.enumerated()), id: \.offset) { i, item in
                    HStack(alignment: .top, spacing: 12) {
                        Image(systemName: item.symbol).font(.footnote.weight(.semibold)).foregroundStyle(Theme.accent)
                            .frame(width: 34, height: 34)
                            .iconBox()
                        VStack(alignment: .leading, spacing: 3) {
                            Text(LocalizedStringKey(item.title)).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.text)
                            Text(LocalizedStringKey(item.text)).prose().font(.caption).foregroundStyle(Theme.sub)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    if i < Self.news.count - 1 { Divider().overlay(Theme.line) }
                }
            }
        }
    }
}

/// What stays on the iPhone and what leaves it.
private struct PrivacyPage: View {
    var body: some View {
        SettingsPageBody(title: "Ski Apex e i tuoi dati") {
            Panel("Sul tuo iPhone") {
                Words("Le giornate, con le tracce e i posti, restano sul tuo iPhone, e nel tuo iCloud se accendi la copia. Nessuno le vede se non le condividi tu.")
                Words("Curve e salti: i sensori di movimento sono letti sull'iPhone e i conti restano nella giornata. Anche le letture, se scegli di tenerle, restano in un file sul tuo iPhone.")
                Words("Attrezzatura e peso: restano sul tuo iPhone. L'attrezzatura va anche nella copia di sicurezza che fai tu.")
            }
            Panel("Quello che esce") {
                Words("Nomi delle piste e meteo: la zona della giornata, a OpenStreetMap (attraverso il server di Ski Apex, che tiene una copia della mappa e non di chi la chiede) e a Open-Meteo, senza il tuo nome. Si spegne da Integrazioni.")
                Words("Mappa invernale: i riquadri della zona che guardi, chiesti come quote a un archivio pubblico (AWS Open Data), senza il tuo nome. Si spegne con lo stesso interruttore, e resta la mappa di Apple.")
                Words("Amici: il nome, la foto se la metti, i totali della stagione e le medaglie che hai vinto. Se accedi con Apple o Google, al server arriva solo un identificativo: niente email.")
                Words("Blocchi e segnalazioni: il server sa chi hai bloccato, per non farlo rientrare. Una segnalazione arriva a chi gestisce Ski Apex con il tuo nome, la persona segnalata, il motivo e la nota, e resta finché non è stata esaminata.")
                Words("Battito: resta nella giornata, sul tuo iPhone. Agli amici, al server e nella copia su iCloud non arriva.")
                Words("Posizione in diretta: solo se la accendi e solo mentre registri. Il server tiene l'ultima, non la salva e la dimentica dopo dieci minuti.")
                Words("Bluetooth: solo se lo accendi. Passa un codice che cambia ogni giorno, non la posizione.")
                Words("Com'era la neve: solo se lo dici a fine giornata. Parte la zona della stazione al chilometro, com'era la neve e i numeri della giornata, senza nomi; agli amici il tuo nome solo se lo lasci acceso.")
                Words("Sfida sulle piste: solo se la accendi. Agli amici arrivano i nomi delle piste che hai sciato, dove sono al chilometro, il tuo tempo migliore, la velocità massima e quante volte. Spegnendola il server cancella tutto.")
                Words("Punto d'incontro: solo quando lo mandi. Agli amici arriva il posto che hai scelto sulla mappa, non dove sei, e sparisce dopo l'orario o dopo mezza giornata. Se rispondi a quello di un amico, lui vede se ci sei o no; gli altri amici no.")
                Words("Inviti mentre scii: se hai un account degli amici, mentre registri il server sa in che zona stai sciando, al chilometro, per farti arrivare i punti d'incontro degli amici che sono lì; chi ti invita vede il tuo nome tra gli invitati. Lo dimentica dopo mezza giornata. Si spegne in Amici.")
                Words("Copia su iCloud: solo se la accendi. Le giornate vanno nel tuo iCloud, quello di Apple, senza il battito: il server di Ski Apex non le vede.")
                Words("Annunci: all'apertura l'app chiede al server di Ski Apex se c'è qualcosa di nuovo da dire a tutti, senza account e senza il tuo nome. Con un account il server sa anche se usi l'app in inglese, per mandarti la notifica in quella lingua, e se hai spento le notifiche degli annunci. Senza account si spegne da Integrazioni, con i nomi delle piste e il meteo.")
                Words("Valanghe e impianti: quando apri la pagina di una stazione, al server di Ski Apex arriva il posto della stazione, non il tuo, per chiedere il bollettino ai servizi valanghe e gli impianti aperti a chi li pubblica. Senza account e senza il tuo nome.")
                Words("Salute: solo se lo scegli tu. La giornata va in Salute, che è di Apple, come allenamento con il percorso, le discese e le calorie stimate; da Salute Ski Apex legge solo il battito.")
                if Strava.shared.offered {
                    Words("Strava: solo se la colleghi. La giornata che carichi va dall'iPhone a Strava con la traccia e, se c'è, il battito. Il server di Ski Apex serve solo al collegamento e non tiene niente.")
                }
            }
            Panel("Mai") {
                Words("Niente pubblicità, niente tracciamento, niente dati venduti. Eliminando l'account dal Profilo, il server cancella tutto quello che aveva.")
            }
            Panel("Per esteso") {
                Words("L'informativa completa e le condizioni d'uso sono sul sito di Ski Apex.")
                LegalLinks()
            }
        }
    }
}

/// Whose work Ski Apex stands on.
private struct CreditsPage: View {
    var body: some View {
        SettingsPageBody(title: "Riconoscimenti") {
            Panel("Mappe e nomi") {
                Words("Nomi di piste, impianti, rifugi e stazioni: © i contributori di OpenStreetMap, con licenza ODbL. Ricerca delle stazioni: Photon di komoot.")
                Link("openstreetmap.org/copyright", destination: URL(string: "https://www.openstreetmap.org/copyright")!)
                    .font(.subheadline)
            }
            Panel("Meteo e quote") {
                Words("Meteo delle giornate, neve prevista e quote: Open-Meteo.com, con licenza CC BY 4.0.")
                Link("open-meteo.com", destination: URL(string: "https://open-meteo.com")!)
                    .font(.subheadline)
            }
            Panel("Mappa") {
                Words("La mappa sotto le tracce è Mappe di Apple.")
            }
            Panel("Valanghe e impianti") {
                Words("Bollettini valanghe: i servizi valanghe europei (EAWS), dai dati aperti di avalanche.report; ogni bollettino porta il nome del servizio che l'ha scritto.")
                Link("avalanche.report", destination: URL(string: "https://avalanche.report")!)
                    .font(.subheadline)
                Words("Impianti e piste aperti: Open Data Hub dell'Alto Adige, con i dati di Dolomiti Superski (licenza CC0).")
                Link("opendatahub.com", destination: URL(string: "https://opendatahub.com")!)
                    .font(.subheadline)
            }
            Panel("Calorie") {
                Words("Le calorie sono stimate con i valori del Compendium of Physical Activities per lo sci e lo snowboard.")
            }
        }
    }
}

/// A coffee for who makes Ski Apex: the pages of `Gifts`, which open outside the app. What it
/// is (a gift, which unlocks nothing) is said before the links, not after them.
private struct GiftPage: View {
    var body: some View {
        SettingsPageBody(title: "Un caffè per Ski Apex") {
            Panel("Solo se ti va") {
                Words("Ski Apex è gratis, senza pubblicità e senza abbonamenti. Se ti piace e ti va, puoi offrire un caffè a chi la fa.")
                Words("È un regalo e basta: non sblocca niente, e l'app resta la stessa per tutti, che tu lo faccia o no.")
                ForEach(Gifts.ways) { way in
                    Link(destination: way.url) { Label(way.name, systemImage: "arrow.up.right") }
                        .buttonStyle(SecondaryButtonStyle())
                }
                Words("Si aprono fuori da Ski Apex, sulle pagine di Ko-fi e di PayPal: lì valgono le loro condizioni. Ski Apex non vede il pagamento e non sa chi ha offerto qualcosa.", small: true)
            }
        }
    }
}
