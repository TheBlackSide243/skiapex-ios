import SwiftUI

extension Care {
    /// "È ora della sciolina", "È ora delle lamine": short, for the card of the diary, where
    /// they have a line next to its button.
    var dueTitle: String {
        switch self {
        case .wax: String(localized: "È ora della sciolina")
        case .edges: String(localized: "È ora delle lamine")
        }
    }

    /// What the switch of its reminder says.
    var askTitle: String {
        switch self {
        case .wax: "Ricordami la sciolina"
        case .edges: "Ricordami le lamine"
        }
    }
}

/// The skis and the boards: the kilometers done on each, and what it is time for. Opened from
/// the statistics, from the diary when something is due, and from the menu of a day.
struct GearView: View {
    @Environment(Library.self) private var library
    @State private var editing: GearItem?
    @State private var adding: GearItem?

    var body: some View {
        let inUse = library.gear.filter { $0.retired != true }
        let away = library.gear.filter { $0.retired == true }
        ScrollView {
            VStack(spacing: 14) {
                if library.gear.isEmpty {
                    empty
                } else {
                    ForEach(inUse) { item in card(item) }
                    Button { adding = blank } label: { Label("Aggiungi attrezzatura", systemImage: "plus") }
                        .buttonStyle(SecondaryButtonStyle())
                    if !away.isEmpty {
                        SectionTitle("Messa via")
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.top, 6)
                        ForEach(away) { item in card(item) }
                    }
                    Text("I numeri vengono dalle giornate: ogni giornata registrata va sull'attrezzatura principale della sua attività, e dal menu di una giornata la puoi cambiare.")
                        .prose().font(.caption).foregroundStyle(Theme.sub)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(16)
        }
        .screen()
        .navigationTitle("Attrezzatura")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $editing) { GearEditor(item: $0) }
        .sheet(item: $adding) { GearEditor(item: $0, isNew: true) }
        // For the pictures: the page of the first one, open.
        .task {
            guard Demo.screen == "gearedit" else { return }
            try? await Task.sleep(for: .milliseconds(700))
            editing = library.gear.first { $0.retired != true }
        }
    }

    private var blank: GearItem { GearItem(name: "", sport: Sport.current) }

    private var empty: some View {
        VStack(spacing: 14) {
            Image(systemName: "wrench.and.screwdriver.fill")
                .font(.system(size: 34, weight: .semibold))
                .foregroundStyle(Theme.accent)
                .frame(width: 84, height: 84)
                .iconBox()
            Text("Ancora nessuna attrezzatura").font(.title3.weight(.heavy)).foregroundStyle(Theme.text)
            Text("Aggiungi i tuoi sci o la tua tavola: vedi quante giornate e quanta strada hanno fatto, e ti ricordo quando è ora di sciolina e lamine.")
                .prose().font(.subheadline).foregroundStyle(Theme.sub).multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            Button { adding = blank } label: { Label("Aggiungi attrezzatura", systemImage: "plus") }
                .buttonStyle(PrimaryButtonStyle())
        }
        .padding(28)
        .frame(maxWidth: .infinity)
        .card()
    }

    /// One piece of gear: what it is, what was skied on it, and how far its wax and its edges are.
    private func card(_ item: GearItem) -> some View {
        let use = Gears.use(of: item.id, in: library.days)
        let days = use.days + max(0, item.daysBefore ?? 0)
        return VStack(alignment: .leading, spacing: 14) {
            Button { editing = item } label: {
                HStack(spacing: 12) {
                    Image(systemName: item.sport.symbol).font(.footnote.weight(.semibold))
                        .foregroundStyle(item.retired == true ? Theme.sub : Theme.accent)
                        .frame(width: 40, height: 40)
                        .iconBox()
                    VStack(alignment: .leading, spacing: 3) {
                        Text(item.name).font(.headline).foregroundStyle(Theme.text).lineLimit(1)
                        Text(subtitle(item)).font(.caption).foregroundStyle(Theme.sub).lineLimit(1).minimumScaleFactor(0.8)
                        // On a line of its own: after the rest, the day of the last outing was cut short.
                        if let last = use.last {
                            Text("Ultima uscita \(Fmt.dayShort(last))").font(.caption).foregroundStyle(Theme.sub).lineLimit(1)
                        }
                    }
                    Spacer(minLength: 6)
                    Image(systemName: "chevron.right").font(.subheadline.weight(.bold)).foregroundStyle(Theme.sub)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(PressStyle())
            StatGrid {
                StatTile(value: "\(days)", label: "Giornate", symbol: "calendar")
                StatTile(value: Fmt.distance(use.distance), label: "Sciati", symbol: "point.topleft.down.to.point.bottomright.curvepath")
                StatTile(value: Fmt.height(use.vertical), label: "Dislivello", symbol: "arrow.down.right")
                StatTile(value: "\(use.runs)", label: "Discese", symbol: "figure.skiing.downhill")
            }
            if item.retired != true {
                ForEach(Care.allCases) { care in
                    if let every = item.every(care), every > 0 {
                        CareRow(item: item, care: care, every: every, since: Gears.since(care, on: item, in: library.days))
                    }
                }
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }

    /// Under the name: the activity and what is said of it.
    private func subtitle(_ item: GearItem) -> String {
        var parts = [String(localized: String.LocalizationValue(item.sport.label))]
        if let note = item.note, !note.isEmpty { parts.append(note) }
        if item.main == true { parts.append(String(localized: "principale")) }
        return parts.joined(separator: " · ")
    }
}

/// How far the wax, or the edges, of a piece of gear are: a bar that fills with the days on the
/// snow, and the way to say it was done when it is time.
struct CareRow: View {
    let item: GearItem
    let care: Care
    let every: Int
    let since: Int
    @Environment(Library.self) private var library

    var body: some View {
        let left = every - since
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Label(LocalizedStringKey(care.label), systemImage: care.symbol)
                    .font(.subheadline.weight(.semibold)).foregroundStyle(Theme.text)
                Spacer(minLength: 8)
                Text(left > 0 ? String(localized: "tra \(Gears.daysText(left))") : String(localized: "è ora"))
                    .font(.subheadline.weight(left > 0 ? .regular : .semibold)).monospacedDigit()
                    .foregroundStyle(left > 0 ? Theme.sub : Theme.warn)
            }
            ProgressBar(fraction: Double(since) / Double(max(1, every)), color: left > 0 ? Theme.accent : Theme.warn)
            if left <= 0 {
                HStack(spacing: 10) {
                    // Never said done: the days are all the ones it was out, not the ones since a last time.
                    Text(item.done(care) == nil
                         ? String(localized: "\(Gears.daysText(since)) sulla neve")
                         : String(localized: "\(Gears.daysText(since)) sulla neve dall'ultima volta"))
                        .font(.caption).foregroundStyle(Theme.sub)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 6)
                    Button {
                        if !Demo.isOn { library.markCare(care, on: item.id) }
                    } label: {
                        Label("Fatta", systemImage: "checkmark")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Theme.accent)
                            .padding(.horizontal, 16)
                            .frame(minHeight: 44)
                            .background(Theme.accent.opacity(0.18), in: Capsule())
                    }
                    .buttonStyle(PressStyle())
                }
            }
        }
        .accessibilityElement(children: .contain)
    }
}

/// In the diary, while something is due: which gear, what for, and the way to say it was done.
struct CareCards: View {
    @Environment(Library.self) private var library
    /// Opens the page of the gear.
    let open: () -> Void

    var body: some View {
        let due = Gears.due(library.gear, days: library.days)
        ForEach(due) { one in
            HStack(spacing: 12) {
                Button(action: open) {
                    HStack(spacing: 12) {
                        Image(systemName: one.care.symbol).font(.footnote.weight(.semibold)).foregroundStyle(Theme.warn)
                            .frame(width: 40, height: 40)
                            .iconBox()
                        VStack(alignment: .leading, spacing: 3) {
                            Text(one.care.dueTitle).font(.headline).foregroundStyle(Theme.text)
                                .lineLimit(1).minimumScaleFactor(0.8)
                            // The name on its line and the days on theirs: on one line, next
                            // to the button, the days were cut short.
                            Text(one.item.name).font(.caption).foregroundStyle(Theme.sub).lineLimit(1)
                            Text("\(Gears.daysText(one.since)) sulla neve")
                                .font(.caption).foregroundStyle(Theme.sub).lineLimit(1).minimumScaleFactor(0.8)
                        }
                        Spacer(minLength: 0)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(PressStyle())
                Button {
                    if !Demo.isOn { withAnimation(.snappy) { library.markCare(one.care, on: one.item.id) } }
                } label: {
                    Text("Fatta")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Theme.accent)
                        .padding(.horizontal, 16)
                        .frame(minHeight: 44)
                        .background(Theme.accent.opacity(0.18), in: Capsule())
                }
                .buttonStyle(PressStyle())
            }
            .padding(.vertical, 14)
            .padding(.horizontal, 18)
            .card()
        }
    }
}

/// A piece of gear to write or to change: what it is, whether the new days go on it, and how
/// often it wants wax and edges.
struct GearEditor: View {
    @State var item: GearItem
    var isNew = false
    @Environment(Library.self) private var library
    @Environment(\.dismiss) private var dismiss
    @State private var note = ""
    @State private var confirmDelete = false

    private var named: Bool { !item.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    Panel("Cos'è") {
                        field("Nome, per esempio Atomic Redster", text: $item.name)
                        Picker("Attività", selection: $item.sport) {
                            ForEach(Sport.allCases) { Text(LocalizedStringKey($0.label)).tag($0) }
                        }
                        .pickerStyle(.segmented)
                        field("Note: lunghezza, attacchi…", text: $note)
                    }
                    if item.retired != true {
                        Panel("Uso") {
                            Toggle(isOn: Binding(get: { item.main == true }, set: { item.main = $0 ? true : nil })) {
                                Text("Principale").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.text)
                            }
                            .tint(Theme.accent)
                            Text("Le giornate di \(String(localized: String.LocalizationValue(item.sport.label)).lowercased()) che registri vanno sull'attrezzatura principale. Le altre le scegli dal menu della giornata.")
                                .prose().font(.caption).foregroundStyle(Theme.sub)
                                .fixedSize(horizontal: false, vertical: true)
                            Stepper(value: Binding(get: { item.daysBefore ?? 0 }, set: { item.daysBefore = $0 > 0 ? $0 : nil }), in: 0...999) {
                                Text("Giornate fatte prima dell'app: \(item.daysBefore ?? 0)")
                                    .font(.subheadline).monospacedDigit().foregroundStyle(Theme.text)
                            }
                        }
                        ForEach(Care.allCases) { care in careEditor(care) }
                        Text("Quando è ora lo vedi qui e in cima al diario. Con le notifiche permesse arriva anche un avviso a fine giornata.")
                            .prose().font(.caption).foregroundStyle(Theme.sub)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Button { save() } label: { Label("Salva", systemImage: "checkmark") }
                        .buttonStyle(PrimaryButtonStyle())
                        .disabled(!named)
                    if !isNew {
                        Button {
                            item.retired = item.retired == true ? nil : true
                            save()
                        } label: {
                            Label(LocalizedStringKey(item.retired == true ? "Rimetti in uso" : "Metti via"),
                                  systemImage: item.retired == true ? "arrow.uturn.backward" : "archivebox")
                        }
                        .buttonStyle(SecondaryButtonStyle())
                        Button { confirmDelete = true } label: { Label("Elimina", systemImage: "trash") }
                            .buttonStyle(SecondaryButtonStyle(color: Theme.bad))
                    }
                }
                .padding(16)
            }
            .screen()
            .navigationTitle(LocalizedStringKey(isNew ? "Nuova attrezzatura" : "Attrezzatura"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { Button("Annulla") { dismiss() } }
            }
            .confirmationDialog("Eliminare questa attrezzatura?", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("Elimina", role: .destructive) {
                    if !Demo.isOn { library.deleteGear(item.id) }
                    dismiss()
                }
                Button("Annulla", role: .cancel) {}
            } message: {
                Text("Le giornate restano, senza più l'attrezzatura. Per tenerne i numeri usa «Metti via».")
            }
        }
        .modifier(Dressed())
        .onAppear { note = item.note ?? "" }
    }

    /// The reminder of one care: on or off, every how many days, and when it was last done.
    private func careEditor(_ care: Care) -> some View {
        Panel {
            Toggle(isOn: Binding(get: { item.every(care) != nil }, set: { on in
                item.remind(care, every: on ? care.usual : nil)
                // The notification at the end of a day needs to be allowed: asked the first time.
                if on, !Demo.isOn { Task { _ = await Nearby.allow() } }
            })) {
                Label(LocalizedStringKey(care.askTitle), systemImage: care.symbol)
                    .font(.subheadline.weight(.semibold)).foregroundStyle(Theme.text)
            }
            .tint(Theme.accent)
            if let every = item.every(care) {
                Stepper(value: Binding(get: { every }, set: { item.remind(care, every: $0) }), in: 1...60) {
                    Text("Ogni \(Gears.daysText(every)) sulla neve").font(.subheadline).monospacedDigit().foregroundStyle(Theme.text)
                }
                HStack(spacing: 10) {
                    Text(item.done(care).map { String(localized: "Ultima volta: \(Fmt.dayShort($0))") } ?? String(localized: "Ultima volta: mai segnata"))
                        .font(.caption).foregroundStyle(Theme.sub)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 6)
                    Button { item.mark(care) } label: {
                        Text("Fatta oggi")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Theme.accent)
                            .padding(.horizontal, 16)
                            .frame(minHeight: 44)
                            .background(Theme.accent.opacity(0.18), in: Capsule())
                    }
                    .buttonStyle(PressStyle())
                }
            }
        }
    }

    private func field(_ title: String, text: Binding<String>) -> some View {
        TextField(LocalizedStringKey(title), text: text)
            .textInputAutocapitalization(.words)
            .padding(.vertical, 12)
            .padding(.horizontal, 16)
            .background(Theme.deep, in: Capsule())
            .overlay(Capsule().strokeBorder(Theme.line, lineWidth: 1))
    }

    private func save() {
        var saved = item
        let words = note.trimmingCharacters(in: .whitespacesAndNewlines)
        saved.note = words.isEmpty ? nil : words
        if !Demo.isOn { library.saveGear(saved) }
        dismiss()
    }
}
