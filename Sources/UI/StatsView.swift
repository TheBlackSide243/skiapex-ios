import Charts
import SwiftUI

/// The numbers of a season, or of all of them: totals, averages, the records with the day they
/// were set on, and each day side by side. Opened from the diary, inside its navigation.
struct StatsView: View {
    @Environment(Library.self) private var library
    /// nil: every season together.
    @State private var season: Season?
    @State private var all = false
    @State private var heat = Demo.screen == "heat"
    @State private var recapping = Demo.screen == "recap"
    @State private var pistes = ["pistes", "piste"].contains(Demo.screen ?? "")
    @State private var pass = Demo.screen == "pass"
    @State private var trophies = Demo.screen == "trophies"
    @State private var medals = Demo.screen == "medals"
    @State private var showingGear = false

    var body: some View {
        Group {
            ScrollView {
                VStack(spacing: 14) {
                    if library.days.isEmpty {
                        empty
                    } else {
                        scope
                        // The goals of a season lead when there are some, and close when there are none.
                        if let current, hasGoals(current) { GoalsPanel(season: current, days: days) }
                        totals
                        records
                        Button { pistes = true } label: { pistesRow }
                            .buttonStyle(PressStyle())
                        Button { trophies = true } label: { trophiesRow }
                            .buttonStyle(PressStyle())
                        Button { medals = true } label: { medalsRow }
                            .buttonStyle(PressStyle())
                        if let current {
                            Button { pass = true } label: { passRow(current) }
                                .buttonStyle(PressStyle())
                        }
                        Button { showingGear = true } label: { gearRow }
                            .buttonStyle(PressStyle())
                        HStack(spacing: 10) {
                            Button { heat = true } label: { Label("Mappa di calore", systemImage: "flame") }
                                .buttonStyle(SecondaryButtonStyle())
                            Button { recapping = true } label: { Label("Riepilogo", systemImage: "square.and.arrow.up") }
                                .buttonStyle(SecondaryButtonStyle())
                        }
                        EffortSeasonPanel(days: days)
                        if days.count > 1 { charts }
                        if let current, !hasGoals(current) { GoalsPanel(season: current, days: days) }
                    }
                }
                .padding(16)
            }
            .screen()
            .navigationTitle("Statistiche")
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(isPresented: $heat) { HeatmapView() }
            .navigationDestination(isPresented: $pistes) { PistesView() }
            .navigationDestination(isPresented: $trophies) { TrophiesView() }
            .navigationDestination(isPresented: $medals) { MedalsView() }
            .navigationDestination(isPresented: $showingGear) { GearView() }
            .navigationDestination(isPresented: $pass) {
                if let current { PassView(season: current) }
            }
            .sheet(isPresented: $recapping) {
                SeasonSheet(recap: SeasonRecap(label: current?.label ?? String(localized: "Sempre"), days: days))
            }
        }
    }

    /// The way to the book of the pistes, with how many there are in it.
    private var pistesRow: some View {
        let known = Set(library.days.flatMap { day in (day.pistes ?? []).map { "\($0.n)|\(day.title ?? "")" } }).count
        return HStack(spacing: 12) {
            Image(systemName: "signpost.right.fill").font(.footnote.weight(.semibold)).foregroundStyle(Theme.accent)
                .frame(width: 40, height: 40)
                .iconBox()
            VStack(alignment: .leading, spacing: 3) {
                Text("Le tue piste").font(.headline).foregroundStyle(Theme.text)
                Text(known == 0 ? String(localized: "Quante volte, tempo migliore, sfida con gli amici")
                     : String(localized: "\(known) piste: volte, tempo migliore, sfida con gli amici"))
                    .font(.caption).foregroundStyle(Theme.sub).lineLimit(1).minimumScaleFactor(0.8)
            }
            Spacer(minLength: 6)
            Image(systemName: "chevron.right").font(.subheadline.weight(.bold)).foregroundStyle(Theme.sub)
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
        .contentShape(Rectangle())
    }

    private func hasGoals(_ season: Season) -> Bool { Demo.isOn || !Goals.of(season).isEmpty }

    /// The way to the trophies, with how many are earned: from every day, whatever the season shown.
    private var trophiesRow: some View {
        let all = Trophies.all(library.days)
        let earned = all.filter(\.done)
        let newest = earned.max { ($0.earned ?? .distantPast) < ($1.earned ?? .distantPast) }
        return HStack(spacing: 12) {
            Image(systemName: "trophy.fill").font(.footnote.weight(.semibold)).foregroundStyle(Theme.accent)
                .frame(width: 40, height: 40)
                .iconBox()
            VStack(alignment: .leading, spacing: 3) {
                Text("Trofei").font(.headline).foregroundStyle(Theme.text)
                Text(newest.map { String(localized: "\(earned.count) di \(all.count) · l'ultimo: \(String(localized: String.LocalizationValue($0.title)))") }
                     ?? String(localized: "Giornate, velocità, dislivello: quelli da conquistare"))
                    .font(.caption).foregroundStyle(Theme.sub).lineLimit(1).minimumScaleFactor(0.8)
            }
            Spacer(minLength: 6)
            Image(systemName: "chevron.right").font(.subheadline.weight(.bold)).foregroundStyle(Theme.sub)
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
        .contentShape(Rectangle())
    }

    /// The way to the medals of the seasons, with how many there are of each.
    private var medalsRow: some View {
        let tally = Medals.tally(Medals.all(library.days))
        let count = tally.gold + tally.silver + tally.bronze
        return HStack(spacing: 12) {
            Image(systemName: "medal.fill").font(.footnote.weight(.semibold)).foregroundStyle(Theme.accent)
                .frame(width: 40, height: 40)
                .iconBox()
            VStack(alignment: .leading, spacing: 3) {
                Text("Medaglie").font(.headline).foregroundStyle(Theme.text)
                Text(count == 0 ? String(localized: "Bronzo, argento e oro: sette per ogni stagione")
                     : String(localized: "\(tally.gold) ori · \(tally.silver) argenti · \(tally.bronze) bronzi"))
                    .font(.caption).foregroundStyle(Theme.sub).lineLimit(1).minimumScaleFactor(0.8)
            }
            Spacer(minLength: 6)
            Image(systemName: "chevron.right").font(.subheadline.weight(.bold)).foregroundStyle(Theme.sub)
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
        .contentShape(Rectangle())
    }

    /// The way to what skiing cost, with the sum when the pass was set.
    private func passRow(_ season: Season) -> some View {
        let plan = Demo.isOn ? Passes.demo : Passes.plan(of: season)
        let summary = Passes.summary(plan, days: days, book: Snowit.tariffs(for: season))
        let detail: String
        if plan.kind == .off {
            detail = Snowit.shown ? String(localized: "Stagionale, giornalieri o SnowitPass: quanto ti costa sciare")
                : String(localized: "Stagionale o giornalieri: quanto ti costa sciare")
        } else if let perDay = summary.perDay {
            detail = String(localized: "\(Fmt.money(summary.total)) · \(Fmt.money(perDay)) a giornata")
        } else {
            detail = Fmt.money(summary.total)
        }
        return HStack(spacing: 12) {
            Image(systemName: "ticket.fill").font(.footnote.weight(.semibold)).foregroundStyle(Theme.accent)
                .frame(width: 40, height: 40)
                .iconBox()
            VStack(alignment: .leading, spacing: 3) {
                Text("Skipass e costi").font(.headline).foregroundStyle(Theme.text)
                Text(detail).font(.caption).foregroundStyle(Theme.sub).lineLimit(1).minimumScaleFactor(0.8)
            }
            Spacer(minLength: 6)
            Image(systemName: "chevron.right").font(.subheadline.weight(.bold)).foregroundStyle(Theme.sub)
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
        .contentShape(Rectangle())
    }

    /// The way to the skis and the boards, with what it is time for when something is.
    private var gearRow: some View {
        let inUse = library.gear.filter { $0.retired != true }
        let detail: String
        if let due = Gears.due(library.gear, days: library.days).first {
            detail = "\(due.care.dueTitle): \(due.item.name)"
        } else if inUse.isEmpty {
            detail = String(localized: "Quanto hanno fatto sci e tavole, promemoria per sciolina e lamine")
        } else {
            detail = inUse.map(\.name).joined(separator: " · ")
        }
        return HStack(spacing: 12) {
            Image(systemName: "wrench.and.screwdriver.fill").font(.footnote.weight(.semibold)).foregroundStyle(Theme.accent)
                .frame(width: 40, height: 40)
                .iconBox()
            VStack(alignment: .leading, spacing: 3) {
                Text("Attrezzatura").font(.headline).foregroundStyle(Theme.text)
                Text(detail).font(.caption).foregroundStyle(Theme.sub).lineLimit(1).minimumScaleFactor(0.8)
            }
            Spacer(minLength: 6)
            Image(systemName: "chevron.right").font(.subheadline.weight(.bold)).foregroundStyle(Theme.sub)
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
        .contentShape(Rectangle())
    }

    /// The season chosen, while it still has days: its last one deleted, the newest season.
    private var current: Season? {
        if all { return nil }
        if let season, library.seasons.contains(season) { return season }
        return library.seasons.first
    }
    private var days: [DaySummary] { library.days(in: current) }

    private var scope: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(library.seasons) { s in
                    pill(s.label, on: !all && s == current) {
                        all = false
                        season = s
                    }
                }
                if library.seasons.count > 1 {
                    pill(String(localized: "Sempre"), on: all) { all = true }
                }
            }
        }
    }

    private func pill(_ text: String, on: Bool, action: @escaping () -> Void) -> some View {
        Button { withAnimation(.snappy) { action() } } label: {
            Text(text).font(.subheadline.weight(.semibold))
                .padding(.horizontal, 16).padding(.vertical, 9)
                .foregroundStyle(on ? Theme.onAccent : Theme.text)
                .background(on ? Theme.accent : Theme.input, in: Capsule())
        }
        .buttonStyle(PressStyle())
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private var totals: some View {
        let s = days.map(\.stats)
        // The days on the snow, not the recordings: a day recorded in two parts is one.
        let onSnow = Gears.snowDays(days)
        let count = Double(max(1, onSnow))
        let vertical = s.reduce(0) { $0 + $1.vertical }
        let runs = s.reduce(0) { $0 + $1.runs }
        return VStack(spacing: 10) {
            StatGrid {
                StatTile(value: "\(onSnow)", label: "Giornate", symbol: "calendar")
                StatTile(value: "\(runs)", label: "Discese", symbol: "figure.skiing.downhill")
                StatTile(value: Fmt.height(vertical), label: "Dislivello", symbol: "arrow.down.right")
                StatTile(value: Fmt.distance(s.reduce(0) { $0 + $1.runDistance }), label: "Sciati", symbol: "point.topleft.down.to.point.bottomright.curvepath")
                StatTile(value: Fmt.duration(s.reduce(0) { $0 + $1.runTime }), label: "Tempo in pista", symbol: "stopwatch")
                StatTile(value: "\(s.reduce(0) { $0 + $1.lifts })", label: "Risalite", symbol: "cablecar")
            }
            Panel("In media al giorno") {
                InfoRow("Discese", (Double(runs) / count).formatted(.number.precision(.fractionLength(1))))
                InfoRow("Dislivello", Fmt.height(vertical / count))
                InfoRow("Sciati", Fmt.distance(s.reduce(0) { $0 + $1.runDistance } / count))
                InfoRow("Tempo in pista", Fmt.duration(s.reduce(0) { $0 + $1.runTime } / count))
            }
        }
    }

    /// The most of something, and the day it happened on.
    private struct Record: Identifiable {
        let id: String
        let symbol: String
        let day: DaySummary
        let value: String
    }

    private var recordList: [Record] {
        var out: [Record] = []
        func add(_ label: String, _ symbol: String, _ key: (DayStats) -> Double, _ text: (DayStats) -> String) {
            guard let day = days.max(by: { key($0.stats) < key($1.stats) }), key(day.stats) > 0 else { return }
            out.append(Record(id: label, symbol: symbol, day: day, value: text(day.stats)))
        }
        add("Velocità max", "speedometer", { $0.maxSpeed }, { Fmt.speed($0.maxSpeed) })
        add("Più dislivello in un giorno", "arrow.down.right", { $0.vertical }, { Fmt.height($0.vertical) })
        add("Più discese in un giorno", "figure.skiing.downhill", { Double($0.runs) }, { "\($0.runs)" })
        add("Discesa più lunga", "point.topleft.down.to.point.bottomright.curvepath", { $0.longestRun }, { Fmt.distance($0.longestRun) })
        add("Più chilometri in un giorno", "road.lanes", { $0.runDistance }, { Fmt.distance($0.runDistance) })
        add("Quota più alta", "mountain.2", { $0.topAlt }, { Fmt.height($0.topAlt) })
        // What the motion sensors counted, for the days that have it.
        func addMoves(_ label: String, _ symbol: String, _ key: (MoveNote) -> Double, _ text: (MoveNote) -> String) {
            let counted = days.compactMap { day in day.moves.map { (day: day, note: $0) } }
            guard let best = counted.max(by: { key($0.note) < key($1.note) }), key(best.note) > 0 else { return }
            out.append(Record(id: label, symbol: symbol, day: best.day, value: text(best.note)))
        }
        addMoves("Più curve in un giorno", "arrow.left.arrow.right", { Double($0.c) }, { "\($0.c)" })
        addMoves("Piega più profonda", "angle", { $0.l }, { "\(Fmt.number($0.l))°" })
        addMoves("Salto più lungo", "arrow.up.forward", { $0.a }, { "\(Fmt.air($0.a)) · \(Fmt.jump($0.highest))" })
        return out
    }

    @ViewBuilder private var records: some View {
        let list = recordList
        if !list.isEmpty {
            Panel("Record") {
                ForEach(list) { record in
                    NavigationLink(value: record.day.id) { row(record) }
                        .buttonStyle(PressStyle())
                    if record.id != list.last?.id { Divider().overlay(Theme.line) }
                }
            }
        }
    }

    private func row(_ record: Record) -> some View {
        let place = record.day.title ?? String(localized: "Giornata sulla neve")
        let when = "\(place) · \(Fmt.dayShort(record.day.start))"
        return HStack(spacing: 12) {
            Image(systemName: record.symbol).font(.footnote.weight(.semibold)).foregroundStyle(Theme.accent)
                .frame(width: 34, height: 34)
                .iconBox()
            VStack(alignment: .leading, spacing: 3) {
                Text(LocalizedStringKey(record.id)).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.text)
                    .lineLimit(1).minimumScaleFactor(0.8)
                Text(when).font(.caption).foregroundStyle(Theme.sub).lineLimit(1)
            }
            Spacer(minLength: 6)
            Text(record.value).font(.display(.subheadline)).monospacedDigit().foregroundStyle(Theme.accent)
            Image(systemName: "chevron.right").font(.caption.weight(.bold)).foregroundStyle(Theme.sub)
        }
        .contentShape(Rectangle())
    }

    private var charts: some View {
        let ordered = days.sorted { $0.start < $1.start }
        let speed = Units.current == .metric ? 3.6 : 2.236_94
        let height = Units.current == .metric ? 1.0 : 3.280_84
        return VStack(spacing: 14) {
            Panel("Dislivello per giornata") {
                Chart(ordered) { day in
                    BarMark(x: .value("Giorno", Fmt.dayShort(day.start)), y: .value("Dislivello", day.stats.vertical * height))
                        .foregroundStyle(Theme.accent)
                        .cornerRadius(5)
                }
                .chartXAxis(ordered.count <= 4 ? .automatic : .hidden)
                .chartYAxis { axisValues }
                .frame(height: 180)
            }
            Panel("Velocità max per giornata") {
                Chart(ordered) { day in
                    LineMark(x: .value("Giorno", Fmt.dayShort(day.start)), y: .value("Velocità", day.stats.maxSpeed * speed))
                        .foregroundStyle(Theme.lift)
                        .lineStyle(StrokeStyle(lineWidth: 2.2, lineCap: .round))
                    PointMark(x: .value("Giorno", Fmt.dayShort(day.start)), y: .value("Velocità", day.stats.maxSpeed * speed))
                        .foregroundStyle(Theme.lift)
                }
                .chartXAxis(ordered.count <= 4 ? .automatic : .hidden)
                .chartYAxis { axisValues }
                .frame(height: 160)
            }
        }
    }

    private var axisValues: some AxisContent {
        AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { _ in
            AxisGridLine().foregroundStyle(Theme.line)
            AxisValueLabel().foregroundStyle(Theme.sub)
        }
    }

    private var empty: some View {
        VStack(spacing: 14) {
            Image(systemName: "chart.bar.xaxis")
                .font(.system(size: 36, weight: .semibold))
                .foregroundStyle(Theme.accent)
                .frame(width: 84, height: 84)
                .iconBox()
            Text("Ancora nessun numero").font(.display(.headline)).foregroundStyle(Theme.text)
            Text("Totali, medie e record compaiono qui dopo la prima giornata.")
                .prose().font(.subheadline).foregroundStyle(Theme.sub).multilineTextAlignment(.center)
        }
        .padding(28)
        .frame(maxWidth: .infinity)
        .card()
        .padding(.top, 40)
    }
}
