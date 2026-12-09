import SwiftUI

/// The few words that say which day it is: the date, the place, how much was skied.
private struct DayWords: View {
    let day: DaySummary

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(day.title ?? String(localized: "Giornata sulla neve"))
                .font(.headline).foregroundStyle(Theme.text).lineLimit(1)
            Text(Fmt.day(day.start).capitalized).font(.subheadline).foregroundStyle(Theme.text).lineLimit(1).minimumScaleFactor(0.8)
            Text("\(day.stats.runs) discese · \(Fmt.height(day.stats.vertical))")
                .font(.subheadline).foregroundStyle(Theme.sub).lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

/// A button that does its thing only when it is kept pressed: it fills while it is held, and a
/// touch by mistake does nothing.
struct HoldButton: View {
    let title: String
    var symbol: String?
    var color: Color = Theme.bad
    var seconds: Double = 1.5
    let action: () -> Void
    @State private var filling = false
    @State private var done = false

    var body: some View {
        HStack(spacing: 8) {
            if let symbol { Image(systemName: symbol) }
            Text(LocalizedStringKey(title)).lineLimit(1).minimumScaleFactor(0.7)
        }
        .font(.headline.weight(.semibold))
        .foregroundStyle(Color.white)
        .frame(maxWidth: .infinity)
        .padding(.vertical, 16)
        .padding(.horizontal, 18)
        .background {
            GeometryReader { box in
                ZStack(alignment: .leading) {
                    color.opacity(0.5)
                    color.frame(width: box.size.width * (filling ? 1 : 0))
                }
            }
        }
        .clipShape(Capsule())
        .contentShape(Capsule())
        .onLongPressGesture(minimumDuration: seconds, maximumDistance: 80) {
            guard !done else { return }
            done = true
            action()
        } onPressingChanged: { pressing in
            guard !done else { return }
            withAnimation(pressing ? .linear(duration: seconds) : .easeOut(duration: 0.2)) { filling = pressing }
        }
        .sensoryFeedback(.warning, trigger: done)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityHint(Text("Tieni premuto finché si riempie"))
        .accessibilityAction {
            guard !done else { return }
            done = true
            action()
        }
    }
}

/// Asked before a day is deleted: which day it is, where it goes, and a button to keep pressed.
struct DeleteDaySheet: View {
    let day: DaySummary
    let delete: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                Text("Eliminare questa giornata?").font(.title3.weight(.heavy)).foregroundStyle(Theme.text)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.top, 10)
                DayWords(day: day)
                    .padding(.vertical, 16)
                    .padding(.horizontal, 18)
                    .card()
                Text("Resta \(Library.binDays) giorni in «Eliminate di recente», in fondo alle Giornate: da lì la puoi ripristinare.")
                    .prose().font(.subheadline).foregroundStyle(Theme.sub)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
                HoldButton(title: "Tieni premuto per eliminare", symbol: "trash") {
                    dismiss()
                    delete()
                }
                Button("Annulla") { dismiss() }
                    .buttonStyle(SecondaryButtonStyle())
            }
            .padding(20)
        }
        .scrollBounceBehavior(.basedOnSize)
        .presentationDetents([.fraction(0.62), .large])
        .presentationDragIndicator(.visible)
        .presentationBackground(Theme.bg)
        .modifier(Dressed())
    }
}

/// The days deleted in the last thirty days: each can be taken back, or thrown away for good.
struct BinView: View {
    @Environment(Library.self) private var library
    @State private var error: String?
    @State private var erasing: BinnedDay?
    @State private var emptying = false

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                ErrorBanner(error: $error)
                Text("Le giornate eliminate restano qui \(Library.binDays) giorni, poi vanno via da sole.")
                    .prose().font(.subheadline).foregroundStyle(Theme.sub)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if library.bin.isEmpty {
                    Text("Nessuna giornata eliminata.").font(.subheadline).foregroundStyle(Theme.sub).padding(.vertical, 30)
                }
                ForEach(library.bin) { item in row(item) }
                if library.bin.count > 1 {
                    Button { emptying = true } label: { Label("Elimina tutte per sempre", systemImage: "trash") }
                        .buttonStyle(SecondaryButtonStyle(color: Theme.bad))
                }
            }
            .padding(16)
        }
        .screen()
        .navigationTitle("Eliminate di recente")
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog("Eliminare per sempre questa giornata?", isPresented: Binding(get: { erasing != nil }, set: { if !$0 { erasing = nil } }),
                            titleVisibility: .visible, presenting: erasing) { item in
            Button("Elimina per sempre", role: .destructive) { library.erase(item.id) }
        } message: { _ in
            Text("Non si può annullare.")
        }
        .confirmationDialog("Eliminare per sempre tutte queste giornate?", isPresented: $emptying, titleVisibility: .visible) {
            Button("Elimina tutte per sempre", role: .destructive) { library.emptyBin() }
        } message: {
            Text("Non si può annullare.")
        }
    }

    private func row(_ item: BinnedDay) -> some View {
        let left = item.daysLeft()
        return VStack(alignment: .leading, spacing: 12) {
            DayWords(day: item.day)
            Text(left == 1 ? String(localized: "Va via domani") : String(localized: "Va via tra \(left) giorni"))
                .font(.caption).foregroundStyle(Theme.sub)
            HStack(spacing: 10) {
                Button {
                    do {
                        try library.takeBack(item.id)
                    } catch {
                        self.error = error.localizedDescription
                    }
                } label: { Label("Ripristina", systemImage: "arrow.uturn.backward").lineLimit(1).minimumScaleFactor(0.7) }
                    .buttonStyle(PrimaryButtonStyle())
                Button { erasing = item } label: {
                    Image(systemName: "trash").frame(width: 28)
                }
                .buttonStyle(SecondaryButtonStyle(color: Theme.bad))
                .fixedSize()
                .accessibilityLabel(Text("Elimina per sempre"))
            }
        }
        .padding(18)
        .card()
    }
}
