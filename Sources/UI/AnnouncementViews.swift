import SwiftUI
import UserNotifications

/// The announcements put over the screen together: usually one.
struct Told: Identifiable {
    let items: [Announcement]
    var id: String { items.map(\.id).joined(separator: " ") }
}

/// One announcement as it is read: when it was made, its title, its words, with the addresses
/// in them to touch.
private struct AnnouncementWords: View {
    let item: Announcement
    /// Over the screen it is the one thing there, and is set larger.
    var large = false

    var body: some View {
        let words = item.words()
        VStack(alignment: .leading, spacing: large ? 10 : 6) {
            Text(item.date.formatted(date: .abbreviated, time: .shortened))
                .font(.caption).foregroundStyle(Theme.sub)
            Text(words.title)
                .font(large ? .display(.title2) : .headline).foregroundStyle(Theme.text)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            Text(Announcement.linked(words.text))
                .prose().font(large ? .body : .subheadline).foregroundStyle(large ? Theme.text : Theme.sub)
                .tint(Theme.accent)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// What who looks after Ski Apex told everyone, over the screen: once, when the app opens.
struct AnnouncementSheet: View {
    let items: [Announcement]
    /// Shown to who is writing it, before it is sent: nothing is marked as read.
    var preview = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                HStack(spacing: 12) {
                    Image(systemName: "megaphone.fill").font(.headline).foregroundStyle(Theme.accent)
                        .frame(width: 44, height: 44)
                        .iconBox()
                        .accessibilityHidden(true)
                    Text(LocalizedStringKey(preview ? "Anteprima" : "Da Ski Apex"))
                        .font(.subheadline.weight(.semibold)).foregroundStyle(Theme.sub)
                }
                ForEach(Array(items.enumerated()), id: \.element.id) { i, item in
                    if i > 0 { Divider().overlay(Theme.line) }
                    AnnouncementWords(item: item, large: true)
                }
            }
            .padding(.horizontal, 24)
            .padding(.top, 28)
            .padding(.bottom, 16)
        }
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 8) {
                Button { dismiss() } label: { Text(LocalizedStringKey(preview ? "Chiudi" : "Ho capito")) }
                    .buttonStyle(PrimaryButtonStyle())
                if !preview {
                    Text("Li ritrovi in Impostazioni, Annunci.").font(.caption).foregroundStyle(Theme.sub)
                }
            }
            .padding(.horizontal, 24)
            .padding(.top, 10)
            .padding(.bottom, 12)
            .background(Theme.bg)
        }
        .background(Theme.bg.ignoresSafeArea())
        .modifier(Dressed())
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .presentationCornerRadius(36)
        // Read once it is on the screen: it is not put there again.
        .onAppear { if !preview { Shared.announcements.seen(items) } }
    }
}

/// The announcements in Settings: all the ones there are, to read again, and whether they come
/// as a notification too.
struct AnnouncementsPage: View {
    @Environment(Social.self) private var social
    /// The switch as it stands on the screen: the account says what it is once the server took it.
    @State private var alerts = true
    /// Notifications are turned off for Ski Apex in the settings of the iPhone.
    @State private var denied = false

    private var wanted: Bool { social.account?.announcements != false }

    var body: some View {
        @Bindable var social = social
        let news = Shared.announcements
        ScrollView {
            VStack(spacing: 14) {
                ErrorBanner(error: $social.error)
                Panel {
                    Text("Quando c'è qualcosa da dire a tutti, chi gestisce Ski Apex lo scrive qui: una novità, un avviso, un problema al server. Gli annunci nuovi compaiono anche all'apertura dell'app.")
                        .prose().font(.subheadline).foregroundStyle(Theme.sub)
                        .fixedSize(horizontal: false, vertical: true)
                    if social.signedIn {
                        Toggle(isOn: $alerts) {
                            Text("Avvisami con una notifica").font(.subheadline).foregroundStyle(Theme.text)
                        }
                        .tint(Theme.accent)
                        .disabled(social.busy)
                        if alerts, denied {
                            Text("Le notifiche di Ski Apex sono spente nelle Impostazioni dell'iPhone: finché restano spente non arriva niente.")
                                .prose().font(.caption).foregroundStyle(Theme.warn)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    } else {
                        Text("Con un account degli amici arrivano anche come notifica, che puoi spegnere da qui.")
                            .prose().font(.caption).foregroundStyle(Theme.sub)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                if news.all.isEmpty {
                    Panel {
                        Text("Ancora nessun annuncio.").font(.subheadline).foregroundStyle(Theme.sub)
                    }
                }
                ForEach(news.all) { item in
                    Panel { AnnouncementWords(item: item) }
                }
            }
            .padding(16)
        }
        .screen()
        .navigationTitle("Annunci")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            social.error = nil
            alerts = wanted
        }
        // The account was read again, and says otherwise (it was changed on another iPhone).
        .onChange(of: wanted) { _, now in alerts = now }
        // Read here, they are not put over the screen as well.
        .onChange(of: news.all, initial: true) { _, all in news.seen(all) }
        // Opened by hand: the server is asked now, whatever the app may ask by itself.
        .refreshable { await news.refresh(byHand: true) }
        .task {
            await news.refresh(byHand: true)
            // The switch says yes where iOS was never asked whether Ski Apex may send
            // notifications: it is asked now, as on the page of the friends.
            if social.signedIn, wanted { await Push.register(asking: true) }
            await look()
        }
        .onChange(of: alerts) { _, on in
            guard on != wanted else { return }
            Task { @MainActor in
                if await social.setAnnouncementAlerts(on) {
                    // Turned on where iOS was never asked: it asks now.
                    if on {
                        await Push.register(asking: true)
                        await look()
                    }
                } else {
                    alerts = wanted
                }
            }
        }
    }

    /// Whether the iPhone lets Ski Apex send notifications at all.
    private func look() async {
        denied = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus == .denied
    }
}

/// For who looks after Ski Apex: something to tell everyone, and what was told so far. Only the
/// accounts the server names as moderators get here.
struct AnnounceView: View {
    @Environment(Social.self) private var social
    @State private var title = ""
    @State private var text = ""
    @State private var english = false
    @State private var titleEn = ""
    @State private var textEn = ""
    @State private var notify = true
    /// Asked once more before it goes to everyone.
    @State private var confirming = false
    @State private var previewing: Told?
    @State private var sent = 0
    /// What was told so far, as the server has it; nil until read.
    @State private var list: [Announcement]?
    @State private var failed = false
    /// The one about to be taken back, while it is asked once more.
    @State private var withdrawing: Announcement?

    private var draft: AnnouncementDraft {
        AnnouncementDraft(title: title, text: text, titleEn: english ? titleEn : "", textEn: english ? textEn : "")
    }

    var body: some View {
        @Bindable var social = social
        ScrollView {
            VStack(spacing: 14) {
                ErrorBanner(error: $social.error)
                form
                if let list {
                    if !list.isEmpty {
                        Text("Mandati").font(.title3.weight(.heavy)).foregroundStyle(Theme.text)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 6).padding(.top, 6)
                            .accessibilityAddTraits(.isHeader)
                    }
                    ForEach(list) { item in card(item) }
                } else if failed {
                    Panel {
                        Text("Non riesco a leggere gli annunci mandati in questo momento.").font(.subheadline).foregroundStyle(Theme.sub)
                        Button("Riprova") { Task { await load() } }
                            .buttonStyle(SecondaryButtonStyle())
                    }
                } else {
                    ProgressView().frame(maxWidth: .infinity).padding(30)
                }
            }
            .padding(16)
        }
        .screen()
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle("Annunci a tutti")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { social.error = nil }
        .refreshable { await load() }
        .task { await load() }
        // While the notification of one is going out, how far it got is asked every few seconds.
        .task(id: list?.first(where: { $0.pending == true })?.id) {
            for _ in 0..<40 {
                guard list?.contains(where: { $0.pending == true }) == true else { return }
                try? await Task.sleep(for: .seconds(4))
                if Task.isCancelled { return }
                if let read = await social.loadAnnouncements(quiet: true) { list = read }
            }
        }
        .sheet(item: $previewing) { AnnouncementSheet(items: $0.items, preview: true) }
        .sensoryFeedback(.success, trigger: sent)
        .alert("Mandare l'annuncio a tutti?", isPresented: $confirming) {
            Button("Manda a tutti") { send() }
            Button("Annulla", role: .cancel) {}
        } message: {
            Text(LocalizedStringKey(notify
                ? "Lo vede chiunque apre Ski Apex, e arriva come notifica a chi ha un account. Dopo non si corregge: si può solo ritirare."
                : "Lo vede chiunque apre Ski Apex. Dopo non si corregge: si può solo ritirare."))
        }
        .alert("Ritirare l'annuncio?",
               isPresented: Binding(get: { withdrawing != nil }, set: { if !$0 { withdrawing = nil } }), presenting: withdrawing) { item in
            Button("Ritira", role: .destructive) { withdraw(item) }
            Button("Annulla", role: .cancel) {}
        } message: { _ in
            Text("Chi non l'ha ancora visto non lo vedrà più. Le notifiche già arrivate restano sugli iPhone.")
        }
    }

    @ViewBuilder private var form: some View {
        Panel("Nuovo annuncio") {
            field("Titolo", text: $title, most: Announcements.maxTitle, lines: 1...3)
            field("Cosa vuoi dire a tutti?", text: $text, most: Announcements.maxText, lines: 4...12)
            Toggle(isOn: $english) {
                Text("Anche in inglese").font(.subheadline).foregroundStyle(Theme.text)
            }
            .tint(Theme.accent)
            if english {
                field("Titolo in inglese", text: $titleEn, most: Announcements.maxTitle, lines: 1...3)
                field("Testo in inglese", text: $textEn, most: Announcements.maxText, lines: 4...12)
            }
            Text(LocalizedStringKey(english
                ? "Chi usa l'app in inglese legge la versione inglese, tutti gli altri l'italiano."
                : "Senza l'inglese, anche chi usa l'app in inglese legge l'italiano."))
                .prose().font(.caption).foregroundStyle(Theme.sub)
                .fixedSize(horizontal: false, vertical: true)
            Toggle(isOn: $notify) {
                Text("Manda anche la notifica").font(.subheadline).foregroundStyle(Theme.text)
            }
            .tint(Theme.accent)
            Text("L'annuncio compare a tutti all'apertura dell'app. La notifica arriva solo a chi ha un account e non l'ha spenta. Usali per le novità e gli avvisi di Ski Apex, non per la pubblicità: Apple non la permette nelle notifiche.")
                .prose().font(.caption).foregroundStyle(Theme.sub)
                .fixedSize(horizontal: false, vertical: true)
            Button { previewing = Told(items: draft.shown) } label: { Label("Anteprima", systemImage: "eye") }
                .buttonStyle(SecondaryButtonStyle())
                .disabled(!draft.fits)
            Button { confirming = true } label: {
                if social.busy { ProgressView() } else { Label("Manda a tutti", systemImage: "paperplane.fill") }
            }
            .buttonStyle(PrimaryButtonStyle())
            .disabled(!draft.fits || social.busy)
        }
    }

    /// A field with how much of its room is taken, counted as the server counts it.
    private func field(_ prompt: String, text: Binding<String>, most: Int, lines: ClosedRange<Int>) -> some View {
        let count = AnnouncementDraft.clean(text.wrappedValue).utf16.count
        return VStack(alignment: .trailing, spacing: 4) {
            TextField(LocalizedStringKey(prompt), text: text, axis: .vertical)
                .lineLimit(lines)
                .font(.subheadline)
                .padding(.horizontal, 16).padding(.vertical, 13)
                .background(Theme.input, in: Theme.roundSmall)
            Text(verbatim: "\(count)/\(most)")
                .font(.caption2).monospacedDigit()
                .foregroundStyle(count > most ? Theme.bad : Theme.sub)
                .accessibilityHidden(true)
        }
    }

    private func card(_ item: Announcement) -> some View {
        Panel {
            AnnouncementWords(item: item)
            if item.titleEn?.isEmpty == false {
                Chip(symbol: "globe", text: String(localized: "Anche in inglese"))
            }
            Group {
                if item.notified != true {
                    Text("Senza notifica")
                } else if item.pending == true {
                    Text("Notifica in partenza: \(item.sent ?? 0) iPhone finora")
                } else {
                    Text("Notifica mandata a \(item.sent ?? 0) iPhone")
                }
            }
            .font(.caption.weight(.semibold)).foregroundStyle(item.pending == true ? Theme.warn : Theme.sub)
            Button("Ritira") { withdrawing = item }
                .buttonStyle(SecondaryButtonStyle(color: Theme.bad))
                .disabled(social.busy)
        }
    }

    private func load() async {
        if let read = await social.loadAnnouncements() {
            list = read
            failed = false
        } else {
            failed = list == nil
        }
    }

    private func send() {
        let going = draft
        Task { @MainActor in
            guard let now = await social.announce(title: going.cleanTitle, text: going.cleanText, titleEn: going.cleanTitleEn,
                                                  textEn: going.cleanTextEn, notify: notify) else { return }
            list = now
            title = ""
            text = ""
            titleEn = ""
            textEn = ""
            sent += 1
            // Here too it is shown as everyone sees it, a moment after the question is off the screen.
            try? await Task.sleep(for: .milliseconds(700))
            await Shared.announcements.refresh(byHand: true)
        }
    }

    private func withdraw(_ item: Announcement) {
        Task { @MainActor in
            guard let left = await social.withdraw(item) else { return }
            list = left
            await Shared.announcements.refresh(byHand: true)
        }
    }
}
