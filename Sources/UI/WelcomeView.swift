import SwiftUI
import UIKit

/// The presentation of the app: what it does, and the things to turn on that are otherwise found
/// one by one in the settings. Shown once, and again from Settings → Aiuto e prova.
enum Welcome {
    /// Goes up when the presentation asks something new: who saw an older one sees it again.
    static let version = 1

    static var due: Bool {
        if Demo.isOn { return (Demo.screen ?? "").hasPrefix("welcome") }
        return UserDefaults.standard.integer(forKey: Prefs.welcomed) < version
    }

    static func seen() {
        if !Demo.isOn { UserDefaults.standard.set(version, forKey: Prefs.welcomed) }
    }

    /// For the pictures: `-screen welcome2` opens the second page, and so on.
    static var firstPage: Int {
        guard let screen = Demo.screen, screen.hasPrefix("welcome"), let n = Int(screen.dropFirst(7)) else { return 0 }
        return max(0, min(3, n - 1))
    }
}

/// One thing to turn on, with what it does.
private struct WelcomeSwitch: View {
    let symbol: String
    let title: LocalizedStringKey
    let detail: LocalizedStringKey
    @Binding var isOn: Bool

    var body: some View {
        Toggle(isOn: $isOn) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: symbol).font(.footnote.weight(.semibold)).foregroundStyle(Theme.accent)
                    .frame(width: 36, height: 36)
                    .iconBox()
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.text)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(detail).font(.caption).foregroundStyle(Theme.sub)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .tint(Theme.accent)
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }
}

/// One line of what the app does.
private struct WelcomePoint: View {
    let symbol: String
    let title: LocalizedStringKey
    let detail: LocalizedStringKey

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: symbol).font(.body.weight(.semibold)).foregroundStyle(Theme.accent)
                .frame(width: 44, height: 44)
                .iconBox()
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.headline).foregroundStyle(Theme.text)
                    .fixedSize(horizontal: false, vertical: true)
                Text(detail).font(.subheadline).foregroundStyle(Theme.sub)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

struct WelcomeView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @Environment(Recorder.self) private var recorder
    @Environment(Social.self) private var social
    @Environment(Library.self) private var library
    @AppStorage(Prefs.effortTrack) private var effortTrack = true
    @AppStorage(Prefs.heartLive) private var heartLive = false
    @AppStorage(Prefs.healthAuto) private var healthAuto = false
    @AppStorage(Prefs.online) private var online = true
    @AppStorage(Prefs.shareLive) private var shareLive = false
    @AppStorage(Prefs.nearAlerts) private var nearAlerts = true
    @AppStorage(Prefs.sharePistes) private var sharePistes = false
    @AppStorage(Prefs.presence) private var presence = true
    @AppStorage(Prefs.cloud) private var cloud = false
    @State private var page = Welcome.firstPage
    /// Health said no (the app installed with Feather is signed without it).
    @State private var healthRefused = false

    private let pages = 4

    var body: some View {
        VStack(spacing: 0) {
            TabView(selection: $page) {
                hello.tag(0)
                recording.tag(1)
                friends.tag(2)
                more.tag(3)
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            footer
        }
        .background(Theme.bg.ignoresSafeArea())
        .interactiveDismissDisabled()
    }

    // MARK: The pages

    private var hello: some View {
        scroll {
            Image(IconArt.previewInUse)
                .resizable()
                .frame(width: 84, height: 84)
                .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(Theme.line, lineWidth: 1))
                .accessibilityHidden(true)
            title("Benvenuto in Ski Apex", "Il diario delle tue giornate sulla neve. In un minuto vedi cosa fa e scegli cosa accendere: lo cambi quando vuoi dalle Impostazioni.")
            WelcomePoint(symbol: "figure.skiing.downhill", title: "Registra da sola",
                         detail: "Premi Inizia e metti via il telefono: discese, risalite, velocità e dislivello li riconosce lei, anche dall'Apple Watch.")
            WelcomePoint(symbol: "heart.fill", title: "Quanto ti sei impegnato",
                         detail: "La traccia sulla mappa prende i colori dello sforzo, e ogni giornata ti dice dove hai dato di più.")
            WelcomePoint(symbol: "medal.fill", title: "Trofei e medaglie",
                         detail: "Traguardi di sempre e, ogni stagione, sette medaglie di bronzo, argento e oro da mostrare agli amici.")
            WelcomePoint(symbol: "lock.fill", title: "Resta tutto tuo",
                         detail: "Le giornate stanno sul tuo iPhone. Niente pubblicità, niente abbonamenti, niente dati venduti.")
        }
    }

    private var recording: some View {
        scroll {
            symbol("location.fill")
            title("Mentre scii", "Per registrare serve la posizione. Il resto rende la giornata più ricca, ma puoi farne a meno.")
            location
            WelcomeSwitch(symbol: "flame.fill", title: "Traccia nei colori dello sforzo",
                          detail: "Sulla mappa la linea della giornata va dal verde acqua del riposo al rosso del massimo, al posto del colore della pista.",
                          isOn: $effortTrack)
                .onChange(of: effortTrack) {
                    if recorder.state != .idle { recorder.refresh() }
                }
            if HealthSync.available {
                WelcomeSwitch(symbol: "heart.fill", title: "Leggi il battito da Salute",
                              detail: "Con un Apple Watch al polso lo sforzo è quello vero, dal battito. Senza, viene stimato da velocità e curve.",
                              isOn: $heartLive)
                    .onChange(of: heartLive) { _, on in
                        guard on else { return }
                        Task { healthRefused = !(await Pulse.ask()) }
                    }
                WelcomeSwitch(symbol: "square.and.arrow.down.fill", title: "Salva le giornate in Salute",
                              detail: "Ogni giornata finita diventa un allenamento di sci o snowboard, con il percorso.",
                              isOn: $healthAuto)
                if healthRefused {
                    Text("Qui Salute non si può usare: succede con l'app installata da Feather. Con quella di TestFlight funziona.")
                        .font(.caption).foregroundStyle(Theme.warn)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private var friends: some View {
        scroll {
            symbol("person.2.fill")
            title("Con gli amici", "Classifiche, sfide e dove sono gli altri mentre sciate. Serve un account, che crei nella scheda Amici: finché non c'è, non esce niente dall'iPhone.")
            WelcomeSwitch(symbol: "dot.radiowaves.left.and.right", title: "In diretta con gli amici",
                          detail: "Mentre registri, i tuoi amici vedono dove sei sulla mappa, e tu loro. Solo l'ultima posizione, dimenticata dopo dieci minuti.",
                          isOn: $shareLive)
                .onChange(of: shareLive) { _, on in
                    if !on { Task { await social.stopSharing() } }
                }
            WelcomeSwitch(symbol: "bell.badge.fill", title: "Avvisami quando un amico è vicino",
                          detail: "Un avviso quando uno di loro è a meno di 300 metri o scia nella tua zona.",
                          isOn: $nearAlerts)
            WelcomeSwitch(symbol: "flag.checkered", title: "Sfida sulle piste",
                          detail: "Il tuo tempo migliore su ogni pista va in classifica con quelli dei tuoi amici.",
                          isOn: $sharePistes)
                .onChange(of: sharePistes) { _, on in
                    Task {
                        if on { await social.sharePistes(library.days) } else { await social.stopPistes() }
                    }
                }
            WelcomeSwitch(symbol: "mappin.and.ellipse", title: "Punti d'incontro",
                          detail: "Ricevi i \"troviamoci qui\" degli amici che sciano nella tua zona: per questo l'app dice al server in che zona sei, al chilometro.",
                          isOn: $presence)
        }
    }

    private var more: some View {
        scroll {
            symbol("sparkles")
            title("Ancora due cose", "Poi si scia.")
            WelcomeSwitch(symbol: "signpost.right.fill", title: "Nomi delle piste e meteo",
                          detail: "L'app chiede a OpenStreetMap, attraverso il server di Ski Apex, e a Open-Meteo le piste e il meteo della zona di una giornata. Senza account e senza il tuo nome.",
                          isOn: $online)
            WelcomeSwitch(symbol: "icloud.fill", title: "Copia le giornate su iCloud",
                          detail: "Per ritrovarle se cambi iPhone. Dove iCloud è disponibile: con l'app di TestFlight.",
                          isOn: $cloud)
                .onChange(of: cloud) { _, on in
                    if on { Task { await CloudCopy.shared.sync(library) } } else { CloudCopy.shared.stop() }
                }
            Button {
                Task {
                    _ = await Nearby.allow()
                    await Push.register(asking: true)
                }
            } label: { Label("Consenti le notifiche", systemImage: "bell.fill") }
                .buttonStyle(SecondaryButtonStyle())
            Text("Per l'amico vicino, gli inviti a un punto d'incontro e le nuove amicizie. Le medaglie e i trofei li trovi in Giornate → Statistiche e nel tuo profilo.")
                .font(.caption).foregroundStyle(Theme.sub)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: Pieces

    /// The location: asked from here, and how it stands.
    @ViewBuilder private var location: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: recorder.canRecord ? "checkmark" : "location.fill").font(.footnote.weight(.bold))
                .foregroundStyle(recorder.canRecord ? Theme.good : Theme.accent)
                .frame(width: 36, height: 36)
                .iconBox(recorder.canRecord ? Theme.good : Theme.accent)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 8) {
                Text("Posizione").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.text)
                Text(recorder.canRecord ? LocalizedStringKey("Permessa: l'app può registrare.")
                     : recorder.denied ? LocalizedStringKey("Non permessa: si cambia in Impostazioni → Ski Apex → Posizione.")
                     : LocalizedStringKey("Il GPS serve solo mentre registri una giornata, anche a schermo spento."))
                    .font(.caption).foregroundStyle(Theme.sub)
                    .fixedSize(horizontal: false, vertical: true)
                if recorder.denied {
                    Button {
                        if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                    } label: { Label("Apri Impostazioni", systemImage: "gear") }
                        .buttonStyle(SecondaryButtonStyle())
                } else if !recorder.canRecord {
                    Button { recorder.askLocation() } label: { Label("Consenti la posizione", systemImage: "location.fill") }
                        .buttonStyle(PrimaryButtonStyle())
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }

    private func scroll<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) { content() }
                .padding(.horizontal, 24)
                .padding(.top, 36)
                .padding(.bottom, 16)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func symbol(_ name: String) -> some View {
        Image(systemName: name).font(.system(size: 28, weight: .semibold)).foregroundStyle(Theme.accent)
            .frame(width: 68, height: 68)
            .iconBox()
            .accessibilityHidden(true)
    }

    private func title(_ title: LocalizedStringKey, _ text: LocalizedStringKey) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.largeTitle.weight(.heavy)).foregroundStyle(Theme.text)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            Text(text).font(.body).foregroundStyle(Theme.sub)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// Where the presentation is, and the way on.
    private var footer: some View {
        VStack(spacing: 14) {
            HStack(spacing: 6) {
                ForEach(0..<pages, id: \.self) { index in
                    Capsule().fill(index == page ? Theme.accent : Theme.line)
                        .frame(width: index == page ? 22 : 7, height: 7)
                }
            }
            .animation(.snappy, value: page)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text("Pagina \(page + 1) di \(pages)"))
            HStack(spacing: 10) {
                if page < pages - 1 {
                    Button("Salta") { finish() }
                        .font(.subheadline.weight(.semibold)).foregroundStyle(Theme.sub)
                        .frame(width: 84, height: 50)
                    Button { withAnimation { page += 1 } } label: { Text("Avanti") }
                        .buttonStyle(PrimaryButtonStyle())
                } else {
                    Button { finish() } label: { Label("Inizia", systemImage: "play.fill") }
                        .buttonStyle(PrimaryButtonStyle())
                }
            }
        }
        .padding(.horizontal, 24)
        .padding(.top, 12)
        .padding(.bottom, 14)
    }

    private func finish() {
        Welcome.seen()
        dismiss()
    }
}
