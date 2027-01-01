import SwiftUI

/// Why someone is reported.
enum ReportReason: String, CaseIterable, Identifiable {
    case name, photo, meeting, behaviour, other

    var id: String { rawValue }

    var label: String {
        switch self {
        case .name: "Nome offensivo"
        case .photo: "Foto offensiva"
        case .meeting: "Punto d'incontro offensivo"
        case .behaviour: "Molestie o comportamento scorretto"
        case .other: "Altro motivo"
        }
    }

    var symbol: String {
        switch self {
        case .name: "textformat"
        case .photo: "photo"
        case .meeting: "mappin.and.ellipse"
        case .behaviour: "hand.raised"
        case .other: "ellipsis.bubble"
        }
    }
}

/// A friend reported to who looks after Ski Apex: why, a note when there is more to say, and
/// whether to block them as well.
struct ReportSheet: View {
    let friend: Friend
    @Environment(Social.self) private var social
    @Environment(\.dismiss) private var dismiss
    @State private var reason: ReportReason?
    @State private var note = ""
    @State private var alsoBlock = true
    @State private var sending = false
    /// Sent: what is left to say is thanks, and whether the friend was blocked too.
    @State private var sent = false
    @State private var blocked = false
    /// The friend was to be blocked too, and that did not work: said with the thanks, with a
    /// way to try again.
    @State private var blockFailed = false

    var body: some View {
        @Bindable var social = social
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    ErrorBanner(error: $social.error)
                    if sent { thanks } else { form }
                }
                .padding(20)
            }
            .background(Theme.bg.ignoresSafeArea())
            .navigationTitle("Segnala \(friend.name)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { Button("Chiudi") { dismiss() } }
            }
        }
        .modifier(Dressed())
        .presentationDetents([.large])
        // What went wrong on the screen behind is not said here.
        .onAppear { social.error = nil }
    }

    @ViewBuilder private var form: some View {
        Panel("Cosa non va?") {
            ForEach(ReportReason.allCases) { one in
                Button { reason = one } label: {
                    HStack(spacing: 12) {
                        Image(systemName: one.symbol).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.accent)
                            .frame(width: 26)
                        Text(LocalizedStringKey(one.label)).font(.subheadline).foregroundStyle(Theme.text)
                            .multilineTextAlignment(.leading)
                        Spacer(minLength: 8)
                        Image(systemName: reason == one ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(reason == one ? Theme.accent : Theme.sub)
                    }
                    .frame(minHeight: 32)
                    .contentShape(Rectangle())
                }
                .buttonStyle(PressStyle())
                .accessibilityAddTraits(reason == one ? .isSelected : [])
            }
        }
        Panel {
            TextField("Vuoi aggiungere qualcosa? (facoltativo)", text: $note, axis: .vertical)
                .lineLimit(3...6)
                .font(.subheadline)
                .padding(.horizontal, 16).padding(.vertical, 13)
                .background(Theme.input, in: Theme.roundSmall)
            Toggle(isOn: $alsoBlock) {
                Text("Blocca anche questa persona").font(.subheadline).foregroundStyle(Theme.text)
            }
            .tint(Theme.accent)
            if alsoBlock {
                Text("Se la blocchi, il link di invito che hai adesso smette di funzionare per tutti: per invitare ne crei uno nuovo.")
                    .prose().font(.caption).foregroundStyle(Theme.sub)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        Button { send() } label: {
            if sending { ProgressView() } else { Label("Invia la segnalazione", systemImage: "paperplane.fill") }
        }
        .buttonStyle(PrimaryButtonStyle())
        .disabled(sending || reason == nil)
        Text("La segnalazione arriva a chi gestisce Ski Apex, che la esamina entro 24 ore: quello che viola le Condizioni d'uso viene tolto e chi l'ha messo viene escluso. Alla persona segnalata non viene detto chi è stato.")
            .prose().font(.caption).foregroundStyle(Theme.sub)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var thanks: some View {
        VStack(spacing: 14) {
            Image(systemName: "checkmark.seal.fill")
                .font(.system(size: 34, weight: .semibold))
                .foregroundStyle(Theme.good)
                .frame(width: 84, height: 84)
                .iconBox(Theme.good)
            Text("Segnalazione inviata").font(.display(.headline)).foregroundStyle(Theme.text)
            Text(LocalizedStringKey(thanksText))
                .prose().font(.subheadline).foregroundStyle(Theme.sub).multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            if blockFailed {
                Button { block() } label: {
                    if sending { ProgressView() } else { Label("Riprova a bloccare", systemImage: "hand.raised") }
                }
                .buttonStyle(SecondaryButtonStyle())
                .disabled(sending)
            }
            Button("OK") { dismiss() }
                .buttonStyle(PrimaryButtonStyle())
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 24)
    }

    /// The report went; whether the friend was blocked too is said apart, since one can work
    /// and the other not.
    private var thanksText: String {
        if blocked {
            return "Grazie. La esaminiamo entro 24 ore. Questa persona è stata bloccata: la ritrovi nel tuo Profilo, tra le persone bloccate. Il link di invito che avevi non funziona più: quando vuoi invitare qualcuno, creane uno nuovo."
        }
        return blockFailed
            ? "Grazie. La esaminiamo entro 24 ore. Non sono riuscito a bloccare questa persona: riprova qui sotto."
            : "Grazie. La esaminiamo entro 24 ore."
    }

    private func send() {
        guard let reason else { return }
        sending = true
        Task { @MainActor in
            let words = String(note.trimmingCharacters(in: .whitespacesAndNewlines).prefix(300))
            let done = await social.report(friend, reason: reason, note: words)
            if done, alsoBlock {
                blocked = await social.block(friend)
                blockFailed = !blocked
            }
            sending = false
            sent = done
        }
    }

    private func block() {
        sending = true
        Task { @MainActor in
            blocked = await social.block(friend)
            blockFailed = !blocked
            sending = false
        }
    }
}

/// What a screen that shows a friend needs to report and to block them: the sheet of the report,
/// and the question asked before blocking. `then` runs when either is over: the friend may be
/// gone by then.
struct FriendSafety: ViewModifier {
    @Binding var reporting: Friend?
    @Binding var blocking: Friend?
    var then: () -> Void
    @Environment(Social.self) private var social

    func body(content: Content) -> some View {
        content
            .sheet(item: $reporting, onDismiss: then) { ReportSheet(friend: $0) }
            .confirmationDialog("Bloccare \(blocking?.name ?? "")?",
                                isPresented: Binding(get: { blocking != nil }, set: { if !$0 { blocking = nil } }),
                                titleVisibility: .visible, presenting: blocking) { friend in
                Button("Blocca", role: .destructive) {
                    Task { @MainActor in
                        if await social.block(friend) { then() }
                    }
                }
                Button("Annulla", role: .cancel) {}
            } message: { _ in
                Text("Non sarete più amici e questa persona non potrà tornare tra i tuoi amici finché non la sblocchi dal tuo Profilo. Il link di invito che hai adesso smette di funzionare per tutti: per invitare ne crei uno nuovo. Non le viene detto.")
            }
    }
}

extension View {
    func friendSafety(reporting: Binding<Friend?>, blocking: Binding<Friend?>, then: @escaping () -> Void = {}) -> some View {
        modifier(FriendSafety(reporting: reporting, blocking: blocking, then: then))
    }
}

/// The people you blocked, and the way to unblock them.
struct BlockedView: View {
    @Environment(Social.self) private var social
    /// Whether the list was read, nil while it is asked for: an empty list that could not be
    /// read does not say that nobody is blocked.
    @State private var read: Bool?

    var body: some View {
        @Bindable var social = social
        ScrollView {
            VStack(spacing: 14) {
                ErrorBanner(error: $social.error)
                Panel {
                    if social.blocked.isEmpty {
                        if read == true {
                            Text("Non hai bloccato nessuno.").font(.subheadline).foregroundStyle(Theme.sub)
                        } else if read == false {
                            Text("Non riesco a leggere l'elenco in questo momento.").font(.subheadline).foregroundStyle(Theme.sub)
                            Button("Riprova") { Task { await load() } }
                                .buttonStyle(SecondaryButtonStyle())
                        } else {
                            ProgressView().frame(maxWidth: .infinity).padding(8)
                        }
                    }
                    ForEach(social.blocked) { person in
                        HStack(spacing: 12) {
                            Avatar(id: person.id, name: person.name, photo: nil, size: 36)
                            Text(person.name).font(.subheadline).foregroundStyle(Theme.text).lineLimit(1)
                            Spacer(minLength: 8)
                            Button("Sblocca") { Task { await social.unblock(person) } }
                                .font(.subheadline.weight(.semibold)).foregroundStyle(Theme.accent)
                                .frame(minHeight: 44)
                                .disabled(social.busy)
                        }
                    }
                }
                Text("Chi è bloccato non è più tra i tuoi amici e non può tornarci con nessun tuo link. Per bloccare qualcuno, tocca i tre puntini accanto al suo nome in Amici. Dopo averlo sbloccato, per tornare amici serve un nuovo invito.")
                    .prose().font(.caption).foregroundStyle(Theme.sub)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(16)
        }
        .screen()
        .navigationTitle("Persone bloccate")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { social.error = nil }
        .task { await load() }
    }

    private func load() async {
        read = await social.loadBlocked()
    }
}

/// The reports waiting, for who looks after Ski Apex: what each is about and what to do of it.
/// Only the accounts the server names as moderators get here.
struct ReportsView: View {
    @Environment(Social.self) private var social
    @State private var reports: [Report]?
    /// They could not be read, and there are none from before to show: "none waiting" is said
    /// only of a list that was read.
    @State private var failed = false
    /// The report whose account is about to be taken away, while it is asked once more.
    @State private var removing: Report?

    var body: some View {
        @Bindable var social = social
        ScrollView {
            VStack(spacing: 14) {
                ErrorBanner(error: $social.error)
                if let reports {
                    if reports.isEmpty {
                        Panel {
                            Text("Nessuna segnalazione in attesa.").font(.subheadline).foregroundStyle(Theme.sub)
                        }
                    }
                    ForEach(reports) { report in card(report) }
                } else if failed {
                    Panel {
                        Text("Non riesco a leggere le segnalazioni in questo momento.").font(.subheadline).foregroundStyle(Theme.sub)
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
        .navigationTitle("Segnalazioni")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { social.error = nil }
        .refreshable { await load() }
        .task { await load() }
        .alert("Escludere \(removing?.about.name ?? "")?",
               isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }), presenting: removing) { report in
            Button("Escludi l'account", role: .destructive) { act(report, "account") }
            Button("Annulla", role: .cancel) {}
        } message: { report in
            Text(LocalizedStringKey(report.about.gone == true
                ? "Chi aveva questo account l'ha già eliminato. Il nome e l'accesso che usava non potranno più rientrare in Ski Apex; se nel frattempo è rientrato con lo stesso accesso, anche quell'account viene cancellato. Non si può annullare."
                : "L'account viene cancellato dal server con tutto quello che aveva, e non potrà rientrare con lo stesso nome né con lo stesso accesso. Non si può annullare."))
        }
    }

    private func card(_ report: Report) -> some View {
        Panel {
            HStack(spacing: 14) {
                ReportedPhoto(id: report.about.id, name: report.about.name, version: report.about.photo ?? 0)
                VStack(alignment: .leading, spacing: 4) {
                    Text(report.about.name).font(.headline).foregroundStyle(Theme.text)
                    Text(LocalizedStringKey(ReportReason(rawValue: report.reason)?.label ?? "Altro motivo"))
                        .font(.subheadline.weight(.semibold)).foregroundStyle(Theme.warn)
                }
                Spacer(minLength: 6)
            }
            if !report.note.isEmpty {
                Text(report.note).font(.subheadline).foregroundStyle(Theme.text)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if !report.label.isEmpty { InfoRow("Punto d'incontro", report.label) }
            if report.own == true {
                Text("Riguarda il tuo account: non ti viene mostrato chi l'ha mandata né cosa ha scritto.")
                    .prose().font(.caption).foregroundStyle(Theme.sub)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                InfoRow("Segnalato da", report.from ?? String(localized: "Account eliminato"))
            }
            InfoRow("Quando", Date(timeIntervalSince1970: report.at / 1000).formatted(date: .abbreviated, time: .shortened))
            if report.about.gone == true {
                // Deleting the account is not a way out of a report: what can still be done is
                // to keep its name and its sign-in from coming back.
                Text("Chi è stato segnalato ha eliminato l'account. Se la segnalazione è fondata puoi ancora impedire che rientri con lo stesso nome o lo stesso accesso.")
                    .prose().font(.caption).foregroundStyle(Theme.sub)
                    .fixedSize(horizontal: false, vertical: true)
                Button("Impedisci che rientri") { removing = report }
                    .buttonStyle(SecondaryButtonStyle(color: Theme.bad))
            } else if report.own != true {
                Button("Togli foto e punto d'incontro") { act(report, "content") }
                    .buttonStyle(SecondaryButtonStyle())
                Button("Escludi l'account") { removing = report }
                    .buttonStyle(SecondaryButtonStyle(color: Theme.bad))
            }
            Button("Non è niente") { act(report, "dismiss") }
                .buttonStyle(SecondaryButtonStyle())
        }
        .disabled(social.busy)
    }

    private func load() async {
        if let read = await social.loadReports() {
            reports = read
            failed = false
        } else {
            failed = reports == nil
        }
    }

    private func act(_ report: Report, _ action: String) {
        Task { @MainActor in
            if let left = await social.settle(report, action: action) { reports = left }
        }
    }
}

/// The picture of someone reported, as the server has it now: large enough to judge it.
private struct ReportedPhoto: View {
    let id: String
    let name: String
    let version: Double
    @Environment(Social.self) private var social
    @State private var image: UIImage?

    var body: some View {
        ZStack {
            if let image {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                Theme.deep
                Text(Avatars.initials(of: name))
                    .font(.system(size: 30, weight: .bold))
                    .foregroundStyle(Theme.text)
            }
        }
        .frame(width: 88, height: 88)
        .clipShape(Circle())
        .overlay(Circle().strokeBorder(Theme.line, lineWidth: 1))
        .task(id: "\(id)-\(Int(version))") {
            image = version > 0 ? await social.reportedPhoto(of: id) : nil
        }
        .accessibilityHidden(true)
    }
}

/// Where the terms and the privacy policy are written: two links, side by side.
struct LegalLinks: View {
    var body: some View {
        HStack(spacing: 18) {
            Link("Condizioni d'uso", destination: Server.terms)
            Link("Informativa sulla privacy", destination: Server.privacy)
        }
        .font(.caption.weight(.semibold))
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Before an account is made: what one agrees to, and where it is written.
struct TermsNote: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Creando un account accetti le Condizioni d'uso: niente nomi o foto offensivi, niente molestie. Chi le viola viene escluso da Ski Apex.")
                .prose().font(.caption).foregroundStyle(Theme.sub)
                .fixedSize(horizontal: false, vertical: true)
            LegalLinks()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
