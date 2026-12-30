import MapKit
import SwiftUI
import UIKit

/// The effort of a day, worked out once: the level of every moment, how long in each, the
/// hardest stretches and the lines for the map.
struct EffortSheet {
    let measured: Bool
    /// Seconds in each of the five levels.
    let seconds: [Double]
    let peaks: [Effort.Peak]
    let tracks: [MapTrack]
    /// The most beats a minute the levels are worked out from.
    let top: Double

    var total: Double { seconds.reduce(0, +) }

    init?(_ day: SkiDay, top: Double = Effort.top) {
        guard day.points.count > 10, !day.segments.isEmpty else { return nil }
        let reading = Effort.read(day.points, segments: day.segments, top: top)
        measured = reading.measured
        seconds = Effort.seconds(day.points, levels: reading.levels)
        peaks = Effort.peaks(day.points, segments: day.segments, reading: reading, limit: 3)
        tracks = Effort.tracks(points: day.points, segments: day.segments, top: top)
        self.top = top
    }
}

/// The five colors of the effort, from rest to all out.
struct EffortLegend: View {
    var body: some View {
        HStack(spacing: 8) {
            Text(LocalizedStringKey(Effort.labels[0])).font(.caption2).foregroundStyle(Theme.sub)
            HStack(spacing: 2) {
                ForEach(0..<Effort.count, id: \.self) { Effort.colors[$0] }
            }
            .frame(height: 6)
            .clipShape(Capsule())
            Text(LocalizedStringKey(Effort.labels[Effort.count - 1])).font(.caption2).foregroundStyle(Theme.sub)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Colori dello sforzo, da riposo a massimo"))
    }
}

/// Under the numbers of the day under way: what the colors of the line on the map are.
struct EffortStrip: View {
    let measured: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(LocalizedStringKey(measured ? "Sulla mappa: lo sforzo, dal battito" : "Sulla mappa: lo sforzo, stimato da velocità e curve"),
                  systemImage: measured ? "heart.fill" : "waveform.path.ecg")
                .font(.caption.weight(.semibold)).foregroundStyle(Theme.sub)
                .lineLimit(1).minimumScaleFactor(0.75)
            EffortLegend()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// The time in each level as one bar, each piece as long as its share.
struct EffortBar: View {
    let seconds: [Double]
    var height: CGFloat = 12

    var body: some View {
        let total = max(1, seconds.reduce(0, +))
        GeometryReader { box in
            HStack(spacing: 2) {
                ForEach(0..<Effort.count, id: \.self) { level in
                    if seconds[level] > 0 {
                        Effort.colors[level]
                            .frame(width: max(3, (box.size.width - 8) * seconds[level] / total))
                    }
                }
            }
        }
        .frame(height: height)
        .clipShape(Capsule())
        .accessibilityHidden(true)
    }
}

/// The five levels one under the other: the color, the name, the beats and the time.
struct EffortRows: View {
    let seconds: [Double]
    /// The beats of each level are shown when the effort is from the heart.
    var top: Double?

    var body: some View {
        let total = max(1, seconds.reduce(0, +))
        VStack(spacing: 9) {
            ForEach((0..<Effort.count).reversed(), id: \.self) { level in
                HStack(spacing: 8) {
                    Circle().fill(Effort.colors[level]).frame(width: 10, height: 10)
                    // The name whole on its line: where the row is too long for the panel it is
                    // the beats that get smaller, not the name that breaks ("In-ten-so").
                    Text(LocalizedStringKey(Effort.labels[level])).font(.subheadline).foregroundStyle(Theme.text)
                        .lineLimit(1).fixedSize()
                    if let top {
                        Text(verbatim: "\(Effort.range(level, top: top)) bpm").font(.caption).monospacedDigit().foregroundStyle(Theme.sub)
                            .lineLimit(1).minimumScaleFactor(0.7)
                    }
                    Spacer(minLength: 4)
                    Text(verbatim: "\(Int((seconds[level] / total * 100).rounded())) %").font(.caption).monospacedDigit().foregroundStyle(Theme.sub)
                        .lineLimit(1).fixedSize()
                    Text(Fmt.duration(seconds[level])).font(.subheadline.weight(.semibold)).monospacedDigit().foregroundStyle(Theme.text)
                        .lineLimit(1).frame(minWidth: 56, alignment: .trailing)
                }
                .accessibilityElement(children: .combine)
            }
        }
    }
}

extension Effort.Peak {
    /// What it was on: the piste or the lift by name, or the number of the run.
    var place: String {
        if let name, !name.isEmpty { return name }
        switch kind {
        case .run: return String(localized: "Discesa \(number)")
        case .lift: return String(localized: "Risalita \(number)")
        case .idle: return String(localized: "Fermo")
        }
    }

    /// "171 bpm · 2 min", or the time alone without the heart.
    var numbers: String {
        let long = Fmt.duration(max(1, duration))
        if let bpm { return "\(bpm) bpm · \(long)" }
        return long
    }
}

/// On the page of a day: how hard it was, and the way to the map of where.
struct EffortPanel: View {
    let sheet: EffortSheet
    let open: () -> Void

    var body: some View {
        Panel("Sforzo") {
            HStack(spacing: 6) {
                Image(systemName: sheet.measured ? "heart.fill" : "waveform.path.ecg").font(.caption.weight(.bold))
                Text(LocalizedStringKey(sheet.measured ? "Dal battito" : "Stimato da velocità e curve")).font(.caption.weight(.semibold))
            }
            .foregroundStyle(sheet.measured ? Theme.bad : Theme.sub)
            EffortBar(seconds: sheet.seconds)
            EffortRows(seconds: sheet.seconds, top: sheet.measured ? sheet.top : nil)
            if let peak = sheet.peaks.first {
                Divider().overlay(Theme.line)
                HStack(spacing: 12) {
                    Image(systemName: "flame.fill").font(.footnote.weight(.semibold)).foregroundStyle(.white)
                        .frame(width: 36, height: 36)
                        .background(Effort.color(peak.level), in: Circle())
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Il momento più intenso").font(.caption).foregroundStyle(Theme.sub)
                        Text(verbatim: "\(Fmt.time(peak.start)) · \(peak.place)").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.text)
                            .lineLimit(1).minimumScaleFactor(0.8)
                    }
                    Spacer(minLength: 6)
                    Text(peak.numbers).font(.caption.weight(.semibold)).monospacedDigit().foregroundStyle(Theme.sub).lineLimit(1)
                }
                .accessibilityElement(children: .combine)
            }
            Button(action: open) { Label("Vedi dove sulla mappa", systemImage: "map") }
                .buttonStyle(SecondaryButtonStyle())
        }
    }
}

/// Where a day was hard: its line on the map in the colors of the effort, the hardest stretches
/// marked with their number, and the time in each level.
struct EffortView: View {
    let day: SkiDay
    @State private var sheet: EffortSheet?

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                if let sheet {
                    VStack(spacing: 10) {
                        PlaceMap(tracks: sheet.tracks, marks: marks(sheet))
                            .frame(height: 380)
                            .id(sheet.tracks.count)
                        EffortLegend()
                    }
                    if !sheet.peaks.isEmpty {
                        Panel("I momenti più intensi") {
                            ForEach(Array(sheet.peaks.enumerated()), id: \.element.id) { index, peak in
                                HStack(spacing: 12) {
                                    Text("\(index + 1)").font(.display(.subheadline)).foregroundStyle(.white)
                                        .frame(width: 34, height: 34)
                                        .background(Effort.color(peak.level), in: Circle())
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(peak.place).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.text)
                                            .lineLimit(1).minimumScaleFactor(0.8)
                                        Text(verbatim: "\(Fmt.time(peak.start)) · \(Fmt.height(peak.alt))").font(.caption).foregroundStyle(Theme.sub)
                                    }
                                    Spacer(minLength: 6)
                                    Text(peak.numbers).font(.caption.weight(.semibold)).monospacedDigit().foregroundStyle(Theme.text).lineLimit(1)
                                }
                                .accessibilityElement(children: .combine)
                                if index < sheet.peaks.count - 1 { Divider().overlay(Theme.line) }
                            }
                        }
                    }
                    Panel("Tempo per livello") {
                        EffortBar(seconds: sheet.seconds)
                        EffortRows(seconds: sheet.seconds, top: sheet.measured ? sheet.top : nil)
                    }
                    Group {
                        if sheet.measured {
                            Text("Dal battito registrato con la giornata. I livelli sono parti del tuo battito massimo (\(Int(sheet.top)) bpm): lo cambi in Impostazioni → Registrazione.")
                        } else {
                            Text("Questa giornata non ha il battito: lo sforzo è stimato da quanto andavi veloce e da quanto stringevi le curve in discesa; in risalita e da fermo conta come riposo. Con l'Apple Watch che registra, o con il battito letto da Salute, è quello vero.")
                        }
                    }
                        .prose().font(.caption).foregroundStyle(Theme.sub)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    ProgressView().padding(60)
                }
            }
            .padding(16)
        }
        .screen()
        .navigationTitle("Sforzo")
        .navigationBarTitleDisplayMode(.inline)
        .task { if sheet == nil { sheet = EffortSheet(day) } }
    }

    /// The hardest stretches on the map, each with its number.
    private func marks(_ sheet: EffortSheet) -> [MapMark] {
        sheet.peaks.enumerated().map { index, peak in
            MapMark(id: "peak\(peak.id)", lat: peak.lat, lon: peak.lon, title: peak.place, symbol: "\(index + 1).circle.fill",
                    color: UIColor(Effort.color(peak.level)))
        }
    }
}

/// In the numbers of a season: the time in each level over its days, and the hardest moment.
struct EffortSeasonPanel: View {
    let days: [DaySummary]

    var body: some View {
        // The days whose effort is from the heart, when there are some: a guess is not added to them.
        let noted = days.filter { $0.effort != nil }
        let fromHeart = noted.filter { $0.effort?.m == true }
        let used = fromHeart.isEmpty ? noted : fromHeart
        if !used.isEmpty {
            let seconds = Self.total(used)
            let hardest = used.max { Self.weight($0) < Self.weight($1) }
            Panel("Sforzo") {
                HStack(spacing: 6) {
                    Image(systemName: fromHeart.isEmpty ? "waveform.path.ecg" : "heart.fill").font(.caption.weight(.bold))
                    Text(fromHeart.isEmpty ? String(localized: "Stimato da velocità e curve · \(used.count) giornate")
                         : String(localized: "Dal battito · \(used.count) giornate"))
                        .font(.caption.weight(.semibold))
                }
                .foregroundStyle(fromHeart.isEmpty ? Theme.sub : Theme.bad)
                EffortBar(seconds: seconds)
                EffortRows(seconds: seconds)
                if let hardest, let note = hardest.effort, let when = note.t {
                    Divider().overlay(Theme.line)
                    NavigationLink(value: hardest.id) {
                        HStack(spacing: 12) {
                            Image(systemName: "flame.fill").font(.footnote.weight(.semibold)).foregroundStyle(Theme.accent)
                                .frame(width: 34, height: 34)
                                .iconBox()
                            VStack(alignment: .leading, spacing: 3) {
                                Text("Il momento più intenso").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.text)
                                Text(verbatim: "\(hardest.title ?? String(localized: "Giornata sulla neve")) · \(Fmt.dayShort(hardest.start)) · \(Fmt.time(when))")
                                    .font(.caption).foregroundStyle(Theme.sub).lineLimit(1).minimumScaleFactor(0.8)
                            }
                            Spacer(minLength: 6)
                            if let beats = note.b {
                                Text(verbatim: "\(beats) bpm").font(.display(.subheadline)).monospacedDigit().foregroundStyle(Theme.accent)
                            }
                            Image(systemName: "chevron.right").font(.caption.weight(.bold)).foregroundStyle(Theme.sub)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(PressStyle())
                }
            }
        }
    }

    /// The seconds in each level over some days.
    private static func total(_ days: [DaySummary]) -> [Double] {
        var out = [Double](repeating: 0, count: Effort.count)
        for day in days {
            guard let z = day.effort?.z else { continue }
            for level in 0..<min(z.count, Effort.count) { out[level] += z[level] }
        }
        return out
    }

    /// What makes a day the hardest: its most beats, or without them its time at the top levels.
    private static func weight(_ day: DaySummary) -> Double {
        guard let note = day.effort else { return 0 }
        if let beats = note.b { return Double(beats) * 100 }
        return (note.z.count > 4 ? note.z[4] * 3 : 0) + (note.z.count > 3 ? note.z[3] : 0)
    }
}
