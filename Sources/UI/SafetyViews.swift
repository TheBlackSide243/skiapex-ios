import SwiftUI

extension AvalancheReport {
    /// The colors of the European avalanche danger scale.
    static func color(_ level: Int) -> Color {
        switch level {
        case 1: Color(hex: 0xCCFF66)
        case 2: Color(hex: 0xFFFF00)
        case 3: Color(hex: 0xFF9900)
        case 4...: Color(hex: 0xFF0000)
        default: Theme.deep
        }
    }

    /// The color of what is written on it.
    static func ink(_ level: Int) -> Color {
        switch level {
        case 1...3: Color.black
        case 4...: Color.white
        default: Theme.sub
        }
    }
}

/// The danger as the bulletins show it: its number on the color of the European scale; the
/// highest, 5, on red and black squares.
struct DangerBadge: View {
    let level: Int
    var size: CGFloat = 52

    var body: some View {
        ZStack {
            if level >= 5 {
                Canvas { context, area in
                    context.fill(Path(CGRect(origin: .zero, size: area)), with: .color(Color(hex: 0xFF0000)))
                    let step = area.width / 4
                    for row in 0..<4 {
                        for column in 0..<4 where (row + column) % 2 == 1 {
                            let square = CGRect(x: CGFloat(column) * step, y: CGFloat(row) * step, width: step, height: step)
                            context.fill(Path(square), with: .color(.black))
                        }
                    }
                }
            } else {
                AvalancheReport.color(level)
            }
            Text(verbatim: level > 0 ? "\(min(5, level))" : "–")
                .font(.system(size: size * 0.54, weight: .heavy, design: .rounded))
                .foregroundStyle(AvalancheReport.ink(level))
                .shadow(color: level >= 5 ? .black : .clear, radius: 2)
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: size * 0.26, style: .continuous))
        .accessibilityHidden(true)
    }
}

/// The slopes a problem is on, by where they face: a compass with north at the top and the
/// sides it is on filled in.
struct AspectRose: View {
    let aspects: [String]
    var size: CGFloat = 46

    private static let order = ["N", "NE", "E", "SE", "S", "SW", "W", "NW"]

    var body: some View {
        Canvas { context, area in
            let center = CGPoint(x: area.width / 2, y: area.height / 2)
            let radius = min(area.width, area.height) / 2 - 1
            for (index, name) in Self.order.enumerated() {
                // North at the top, then around with the clock: each side has an eighth of the circle.
                let middle = Double(index) * 45 - 90
                var slice = Path()
                slice.move(to: center)
                slice.addArc(center: center, radius: radius, startAngle: .degrees(middle - 22.5), endAngle: .degrees(middle + 22.5),
                             clockwise: false)
                slice.closeSubpath()
                context.fill(slice, with: .color(aspects.contains(name) ? Theme.text : Theme.input))
                context.stroke(slice, with: .color(Theme.panel), lineWidth: 1.5)
            }
        }
        .frame(width: size, height: size)
        .overlay(alignment: .top) {
            Text(verbatim: "N").font(.system(size: 9, weight: .heavy)).foregroundStyle(Theme.sub).offset(y: -11)
        }
        .padding(.top, 10)
        .accessibilityElement()
        .accessibilityLabel(Text("Esposizioni: \(aspects.joined(separator: ", "))"))
    }
}

/// The avalanche bulletin of the region of a ski area: the danger and where, what makes it, the
/// words of the avalanche service and who it is.
struct AvalanchePanel: View {
    let report: AvalancheReport
    @State private var whole = false

    private var expired: Bool { report.end < Date() }

    private var validity: String {
        let now = Date()
        if report.end < now { return String(localized: "Scaduto \(Self.moment(report.end)): il nuovo non è ancora uscito") }
        if report.start > now { return String(localized: "Vale da \(Self.moment(report.start))") }
        return String(localized: "Vale fino a \(Self.moment(report.end))")
    }

    private static func moment(_ date: Date) -> String {
        date.formatted(.dateTime.weekday(.wide).hour().minute())
    }

    private var trend: (words: String, symbol: String)? {
        switch report.trend {
        case "decreasing": ("Tendenza: in calo", "arrow.down.right")
        case "steady": ("Tendenza: stabile", "arrow.right")
        case "increasing": ("Tendenza: in aumento", "arrow.up.right")
        default: nil
        }
    }

    var body: some View {
        Panel("Pericolo valanghe") {
            HStack(alignment: .center, spacing: 14) {
                DangerBadge(level: report.level, size: 58)
                VStack(alignment: .leading, spacing: 3) {
                    Text(LocalizedStringKey(report.noSnow == true ? "Senza neve" : AvalancheReport.word(report.level)))
                        .font(.display(.title3)).foregroundStyle(Theme.text)
                    if let name = report.region.name {
                        Text(name).font(.subheadline).foregroundStyle(Theme.sub).lineLimit(2)
                    }
                    Text(validity).font(.caption).foregroundStyle(expired ? Theme.warn : Theme.sub)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            .accessibilityElement(children: .combine)

            if !report.spread.isEmpty { bands }
            if !report.problems.isEmpty {
                Divider().overlay(Theme.line)
                problems
            }
            if let trend {
                Label(LocalizedStringKey(trend.words), systemImage: trend.symbol)
                    .font(.subheadline.weight(.semibold)).foregroundStyle(Theme.text)
            }
            words
            others
            Text("Vale fuori dalle piste: quelle aperte le mette in sicurezza la stazione. Prima di uscirne leggi il bollettino intero.")
                .prose().font(.caption).foregroundStyle(Theme.sub)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
            source
        }
    }

    private var bands: some View {
        VStack(spacing: 8) {
            ForEach(Array(report.spread.enumerated()), id: \.offset) { _, band in
                HStack(spacing: 10) {
                    DangerBadge(level: band.level, size: 28)
                    // The words of the level under the altitude and not beside it: beside
                    // "Sotto i 2200 m" they sent it on two lines, and "Sotto il limite del
                    // bosco" leaves them no room at all.
                    VStack(alignment: .leading, spacing: 1) {
                        Text(band.words() ?? String(localized: "A tutte le quote"))
                            .font(.subheadline.weight(.semibold)).foregroundStyle(Theme.text)
                            .fixedSize(horizontal: false, vertical: true)
                        Text(Self.grade(of: band)).font(.caption).foregroundStyle(Theme.sub)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                }
                .accessibilityElement(children: .combine)
            }
        }
    }

    /// "Pericolo marcato", and before it the part of the day when the band is of one.
    private static func grade(of band: AvalancheReport.Band) -> String {
        let word = String(localized: String.LocalizationValue(AvalancheReport.word(band.level)))
        guard let part = AvalancheReport.part(band.when) else { return word }
        return String(localized: String.LocalizationValue(part)) + " · " + word
    }

    private var problems: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(Array(report.problems.enumerated()), id: \.offset) { _, problem in
                HStack(alignment: .center, spacing: 12) {
                    Image(systemName: AvalancheReport.symbol(problem.type)).font(.body.weight(.semibold))
                        .foregroundStyle(Theme.accent).frame(width: 26).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(LocalizedStringKey(AvalancheReport.problem(problem.type)))
                            .font(.subheadline.weight(.semibold)).foregroundStyle(Theme.text)
                            .fixedSize(horizontal: false, vertical: true)
                        if let detail = detail(of: problem) {
                            Text(detail).font(.caption).foregroundStyle(Theme.sub).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    Spacer(minLength: 6)
                    if !problem.aspects.isEmpty { AspectRose(aspects: problem.aspects) }
                }
            }
        }
    }

    /// Where and when a problem is, and how big its avalanches may be.
    private func detail(of problem: AvalancheReport.Problem) -> String? {
        var parts: [String] = []
        if let altitude = problem.words() { parts.append(altitude) }
        if let part = AvalancheReport.part(problem.when) { parts.append(String(localized: String.LocalizationValue(part))) }
        if let size = problem.size { parts.append(String(localized: "Valanghe fino a grandezza \(size)")) }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    @ViewBuilder private var words: some View {
        if let headline = report.headline {
            Text(headline).prose().font(.subheadline.weight(.semibold)).foregroundStyle(Theme.text)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
        }
        if let text = report.text {
            Text(text).prose().font(.footnote).foregroundStyle(Theme.sub)
                .lineLimit(whole ? nil : 4)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
            if text.count > 200 {
                Button { withAnimation(.snappy) { whole.toggle() } } label: {
                    Text(LocalizedStringKey(whole ? "Riduci" : "Leggi tutto")).font(.footnote.weight(.semibold)).foregroundStyle(Theme.accent)
                        .frame(minHeight: 44, alignment: .leading).contentShape(Rectangle())
                }
                .buttonStyle(PressStyle())
            }
        }
    }

    /// The other services that cover the same place, with their number.
    @ViewBuilder private var others: some View {
        ForEach(Array((report.also ?? []).filter { $0.level > 0 }.enumerated()), id: \.offset) { _, other in
            HStack(spacing: 8) {
                DangerBadge(level: other.level, size: 22)
                Text("Secondo \(other.name): grado \(other.level)").font(.caption).foregroundStyle(Theme.sub)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .accessibilityElement(children: .combine)
        }
    }

    @ViewBuilder private var source: some View {
        if let link = report.source.link {
            Link(destination: link) { SourceLine(name: report.source.name, linked: true) }
        } else if !report.source.name.isEmpty {
            SourceLine(name: report.source.name, linked: false)
        }
    }
}

/// Who says it, and the way to their page when there is one.
private struct SourceLine: View {
    let name: String
    let linked: Bool

    var body: some View {
        HStack(spacing: 6) {
            Text("Fonte: \(name)").font(.caption.weight(.semibold)).foregroundStyle(linked ? Theme.accent : Theme.sub)
                .multilineTextAlignment(.leading)
            if linked {
                Image(systemName: "arrow.up.forward").font(.caption2.weight(.bold)).foregroundStyle(Theme.accent).accessibilityHidden(true)
            }
            Spacer(minLength: 0)
        }
        .frame(minHeight: linked ? 44 : 0)
        .contentShape(Rectangle())
    }
}

/// A place in a region of an avalanche service, which has no bulletin out now: said in a line.
struct NoBulletinNote: View {
    var body: some View {
        Label("Per questa zona non c'è un bollettino valanghe valido in questo momento.", systemImage: "exclamationmark.triangle")
            .font(.caption).foregroundStyle(Theme.sub)
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .card()
    }
}

/// The lifts and the pistes of a ski area open now: how many of how many, and the closed ones
/// by name.
struct LiftsPanel: View {
    let report: LiftsReport
    @State private var showingLifts = false
    @State private var showingPistes = false

    private var updated: (text: String, old: Bool)? {
        guard let at = report.updated else { return nil }
        let date = Date(timeIntervalSince1970: at)
        let text = Calendar.current.isDateInToday(date)
            ? String(localized: "Aggiornato alle \(Fmt.time(date))")
            : String(localized: "Aggiornato il \(date.formatted(.dateTime.day().month(.abbreviated).hour().minute()))")
        return (text, Date().timeIntervalSince(date) > 36 * 3600)
    }

    var body: some View {
        Panel("Aperti ora") {
            HStack(alignment: .top, spacing: 14) {
                gauge(report.lifts, "Impianti", "cablecar")
                if report.pistes.total > 0 { gauge(report.pistes, "Piste", "figure.skiing.downhill") }
            }
            if report.lifts.open == report.lifts.total, report.pistes.open == report.pistes.total {
                Label("Tutto aperto", systemImage: "checkmark.circle.fill").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.good)
            }
            closed(report.lifts, title: String(localized: "Impianti chiusi: \(report.lifts.total - report.lifts.open)"), shown: $showingLifts, pistes: false)
            closed(report.pistes, title: String(localized: "Piste chiuse: \(report.pistes.total - report.pistes.open)"), shown: $showingPistes, pistes: true)
            if let updated {
                Text(updated.text).font(.caption.weight(.semibold)).foregroundStyle(updated.old ? Theme.warn : Theme.sub)
            }
            Text("Impianti e piste entro \(Fmt.distance(report.radius ?? 8000)) dalla stazione, come li comunicano i gestori: prima di partire guarda anche il loro sito.")
                .prose().font(.caption).foregroundStyle(Theme.sub)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
            if let link = report.source.link {
                Link(destination: link) { SourceLine(name: report.source.name, linked: true) }
            } else {
                SourceLine(name: report.source.name, linked: false)
            }
        }
    }

    private func gauge(_ group: LiftsReport.Group, _ label: String, _ symbol: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(verbatim: "\(group.open)").font(.display(.title2)).monospacedDigit().foregroundStyle(Theme.text)
                Text(verbatim: "/ \(group.total)").font(.subheadline).monospacedDigit().foregroundStyle(Theme.sub)
            }
            ProgressBar(fraction: group.fraction, color: group.open == group.total ? Theme.good : Theme.accent)
            Label(LocalizedStringKey(label), systemImage: symbol).font(.caption).foregroundStyle(Theme.sub)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: "\(String(localized: String.LocalizationValue(label))) \(group.open)/\(group.total)"))
    }

    /// The closed ones of a group, behind a line that opens them.
    @ViewBuilder private func closed(_ group: LiftsReport.Group, title: String, shown: Binding<Bool>, pistes: Bool) -> some View {
        if !group.closed.isEmpty {
            Button { withAnimation(.snappy) { shown.wrappedValue.toggle() } } label: {
                HStack {
                    Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.text)
                    Spacer(minLength: 6)
                    Image(systemName: "chevron.down").font(.caption.weight(.bold)).foregroundStyle(Theme.sub)
                        .rotationEffect(.degrees(shown.wrappedValue ? 180 : 0))
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(PressStyle())
            if shown.wrappedValue {
                VStack(alignment: .leading, spacing: 9) {
                    ForEach(Array(group.closed.enumerated()), id: \.offset) { _, one in
                        HStack(spacing: 8) {
                            if pistes {
                                DifficultyDot(difficulty: one.difficulty, size: 10)
                            } else {
                                Image(systemName: "xmark.circle").font(.caption).foregroundStyle(Theme.bad).accessibilityHidden(true)
                            }
                            Text(verbatim: one.number.map { "\($0) · \(one.name)" } ?? one.name)
                                .font(.footnote).foregroundStyle(Theme.text).lineLimit(1)
                            Spacer(minLength: 6)
                            if !pistes {
                                Text(LocalizedStringKey(LiftsReport.kind(one.kind))).font(.caption).foregroundStyle(Theme.sub).lineLimit(1)
                            }
                        }
                    }
                    if let more = group.more, more > 0 {
                        Text("e altri \(more)").font(.caption).foregroundStyle(Theme.sub)
                    }
                }
            }
        }
    }
}
