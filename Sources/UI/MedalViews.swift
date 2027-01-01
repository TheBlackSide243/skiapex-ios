import SwiftUI

/// The metal of a medal: bronze, silver, gold.
enum Metal {
    static func light(_ level: Int) -> Color {
        switch level {
        case 1: Color(hex: 0xe3a777)
        case 2: Color(hex: 0xe8edf3)
        default: Color(hex: 0xffdf7e)
        }
    }

    static func dark(_ level: Int) -> Color {
        switch level {
        case 1: Color(hex: 0xa9683a)
        case 2: Color(hex: 0x98a4b3)
        default: Color(hex: 0xd69e17)
        }
    }

    /// What is drawn on it.
    static func ink(_ level: Int) -> Color {
        switch level {
        case 1: Color(hex: 0x4a2a12)
        case 2: Color(hex: 0x2e3744)
        default: Color(hex: 0x5a3d00)
        }
    }
}

/// The two ends of the ribbon a medal hangs from.
private struct Ribbon: Shape {
    func path(in r: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: r.minX + r.width * 0.10, y: r.minY))
        p.addLine(to: CGPoint(x: r.minX + r.width * 0.42, y: r.minY))
        p.addLine(to: CGPoint(x: r.midX + r.width * 0.12, y: r.maxY))
        p.addLine(to: CGPoint(x: r.midX - r.width * 0.20, y: r.maxY))
        p.closeSubpath()
        p.move(to: CGPoint(x: r.maxX - r.width * 0.10, y: r.minY))
        p.addLine(to: CGPoint(x: r.maxX - r.width * 0.42, y: r.minY))
        p.addLine(to: CGPoint(x: r.midX - r.width * 0.12, y: r.maxY))
        p.addLine(to: CGPoint(x: r.midX + r.width * 0.20, y: r.maxY))
        p.closeSubpath()
        return p
    }
}

/// A medal: a disc of bronze, silver or gold on its ribbon, with the symbol of what it is for.
/// Not won yet (level 0): the outline of one.
struct MedalBadge: View {
    let symbol: String
    let level: Int
    var size: CGFloat = 56

    var body: some View {
        let won = level > 0
        ZStack(alignment: .top) {
            Ribbon()
                .fill(won ? Theme.accent : Theme.line)
                .frame(width: size * 0.72, height: size * 0.46)
            ZStack {
                if won {
                    Circle().fill(LinearGradient(colors: [Metal.light(level), Metal.dark(level)], startPoint: .topLeading, endPoint: .bottomTrailing))
                    Circle().strokeBorder(Metal.dark(level), lineWidth: max(1.5, size * 0.05))
                    Circle().strokeBorder(Color.white.opacity(0.45), lineWidth: 1).padding(size * 0.1)
                } else {
                    Circle().fill(Theme.input)
                    Circle().strokeBorder(Theme.line, style: StrokeStyle(lineWidth: 1.5, dash: [4, 4]))
                }
                Image(systemName: symbol)
                    .font(.system(size: size * 0.36, weight: .bold))
                    .foregroundStyle(won ? Metal.ink(level) : Theme.sub)
            }
            .frame(width: size, height: size)
            .padding(.top, size * 0.3)
        }
        .frame(width: size, height: size * 1.3)
        .accessibilityHidden(true)
    }
}

/// How many golds, silvers and bronzes: three small discs with their count.
struct MedalTally: View {
    let medals: [Medal]

    var body: some View {
        let tally = Medals.tally(medals)
        HStack(spacing: 18) {
            count(3, tally.gold)
            count(2, tally.silver)
            count(1, tally.bronze)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("\(tally.gold) ori, \(tally.silver) argenti, \(tally.bronze) bronzi"))
    }

    private func count(_ level: Int, _ n: Int) -> some View {
        HStack(spacing: 8) {
            Circle()
                .fill(LinearGradient(colors: [Metal.light(level), Metal.dark(level)], startPoint: .topLeading, endPoint: .bottomTrailing))
                .overlay(Circle().strokeBorder(Metal.dark(level), lineWidth: 1.5))
                .frame(width: 22, height: 22)
            VStack(alignment: .leading, spacing: 0) {
                Text("\(n)").font(.display(.headline)).monospacedDigit().foregroundStyle(Theme.text)
                Text(LocalizedStringKey(Medals.levelName(level))).font(.caption2).foregroundStyle(Theme.sub)
            }
        }
    }
}

/// The medals someone has, season by season: on your profile and on a friend's.
struct MedalShelf: View {
    let medals: [Medal]

    var body: some View {
        let seasons = Medals.bySeason(medals)
        VStack(alignment: .leading, spacing: 14) {
            MedalTally(medals: medals)
            ForEach(seasons, id: \.season) { entry in
                VStack(alignment: .leading, spacing: 8) {
                    Text("Stagione \(Season(year: entry.season).label)").font(.caption.weight(.semibold)).foregroundStyle(Theme.sub)
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(alignment: .top, spacing: 14) {
                            ForEach(entry.medals) { medal in
                                if let kind = medal.kind {
                                    VStack(spacing: 6) {
                                        MedalBadge(symbol: kind.symbol, level: medal.l, size: 46)
                                        Text(LocalizedStringKey(kind.title)).font(.caption2.weight(.semibold)).foregroundStyle(Theme.text)
                                            .lineLimit(1).minimumScaleFactor(0.8)
                                        Text(LocalizedStringKey(Medals.levelName(medal.l))).font(.caption2).foregroundStyle(Theme.sub)
                                    }
                                    .frame(width: 74)
                                    .accessibilityElement(children: .ignore)
                                    .accessibilityLabel(Text("\(String(localized: String.LocalizationValue(kind.title))): \(String(localized: String.LocalizationValue(Medals.levelName(medal.l))))"))
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}

/// One of the seven of a season: its medal, how much there is and what the next one takes.
struct MedalTile: View {
    let standing: Medals.Standing

    var body: some View {
        let kind = standing.kind
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top) {
                MedalBadge(symbol: kind.symbol, level: standing.level, size: 50)
                Spacer(minLength: 4)
                if standing.level > 0 {
                    Text(LocalizedStringKey(Medals.levelName(standing.level))).font(.caption2.weight(.bold))
                        .padding(.horizontal, 9).padding(.vertical, 4)
                        .foregroundStyle(Metal.ink(standing.level))
                        .background(Metal.light(standing.level), in: Capsule())
                }
            }
            Text(LocalizedStringKey(kind.title)).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.text)
                .lineLimit(1).minimumScaleFactor(0.8)
            FigureText(kind.text(standing.value), big: .system(.title3, design: .rounded, weight: .bold),
                       small: .system(.caption, design: .rounded, weight: .bold))
                .foregroundStyle(Theme.text).lineLimit(1).minimumScaleFactor(0.6)
            Spacer(minLength: 0)
            if let next = standing.next {
                ProgressBar(fraction: standing.progress, color: standing.level > 0 ? Metal.dark(standing.level + 1) : Theme.sub)
                Text("\(String(localized: String.LocalizationValue(Medals.levelName(standing.level + 1)))) a \(kind.text(next))")
                    .font(.caption2).foregroundStyle(Theme.sub).lineLimit(1).minimumScaleFactor(0.8)
            } else {
                Text("Il massimo: oro").font(.caption2.weight(.semibold)).foregroundStyle(Metal.dark(3))
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, minHeight: 190, alignment: .topLeading)
        .card()
        .accessibilityElement(children: .combine)
    }
}

/// Your medals: the seven of each season, and how many you have in all.
struct MedalsView: View {
    @Environment(Library.self) private var library
    @State private var season: Season?

    private var seasons: [Season] { Array(Set(library.seasons + [Season(Date())])).sorted(by: >) }
    private var current: Season { season ?? seasons.first ?? Season(Date()) }

    var body: some View {
        let all = Medals.all(library.days)
        let standings = Medals.standings(current, days: library.days)
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Panel {
                    MedalTally(medals: all)
                    Text("Ogni stagione ne mette in palio sette: bronzo, argento e oro. Ripartono da zero ogni inverno; quelle vinte restano. Gli amici le vedono sul tuo profilo.")
                        .prose().font(.caption).foregroundStyle(Theme.sub)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if seasons.count > 1 {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(seasons) { one in
                                Button { withAnimation(.snappy) { season = one } } label: {
                                    Text(one.label).font(.subheadline.weight(.semibold))
                                        .padding(.horizontal, 16).padding(.vertical, 9)
                                        .foregroundStyle(one == current ? Theme.onAccent : Theme.text)
                                        .background(one == current ? Theme.accent : Theme.input, in: Capsule())
                                }
                                .buttonStyle(PressStyle())
                                .accessibilityAddTraits(one == current ? .isSelected : [])
                            }
                        }
                    }
                } else {
                    SectionTitle(String(localized: "Stagione \(current.label)"))
                }
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
                    ForEach(standings) { MedalTile(standing: $0) }
                }
            }
            .padding(16)
        }
        .screen()
        .navigationTitle("Medaglie")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// A friend: the picture, since when, the season among you two and the medals.
struct FriendProfileView: View {
    let friend: Friend
    /// Reporting and blocking are asked by the screen this was opened from, which stays when
    /// this one closes: blocked, the friend goes from the lists, what was opened from their row
    /// closes with it, and the thanks of the report would close in the middle if it hung from here.
    @Binding var reporting: Friend?
    @Binding var blocking: Friend?
    @Environment(Social.self) private var social
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        // The friend as the server last said: the medals may have come after this was opened.
        let now = social.friends.first { $0.id == friend.id } ?? friend
        let row = social.rows.first { $0.id == friend.id }
        ScrollView {
            VStack(spacing: 14) {
                VStack(spacing: 10) {
                    Avatar(id: now.id, name: now.name, photo: now.photo, size: 112)
                    Text(now.name).font(.display(.title3)).foregroundStyle(Theme.text)
                    if let since = now.since, since > 0 {
                        Text("Amici dal \(Fmt.dayShort(Date(timeIntervalSince1970: since / 1000)))")
                            .font(.caption).foregroundStyle(Theme.sub)
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
                Panel("Medaglie") {
                    if let medals = now.medals, !medals.isEmpty {
                        MedalShelf(medals: medals)
                    } else if now.medals == nil {
                        Text("Qui non si vedono ancora: arrivano quando il suo iPhone le manda.")
                            .prose().font(.subheadline).foregroundStyle(Theme.sub)
                            .fixedSize(horizontal: false, vertical: true)
                    } else {
                        Text("Ancora nessuna medaglia.").font(.subheadline).foregroundStyle(Theme.sub)
                    }
                }
                if let row {
                    SectionTitle("La sua stagione")
                    StatGrid {
                        StatTile(value: "\(row.days)", label: "Giornate", symbol: "calendar")
                        StatTile(value: "\(row.runs)", label: "Discese", symbol: "figure.skiing.downhill")
                        StatTile(value: Fmt.height(row.vertical), label: "Dislivello", symbol: "arrow.down.right")
                        StatTile(value: Fmt.distance(row.distance), label: "Sciati", symbol: "point.topleft.down.to.point.bottomright.curvepath")
                        StatTile(value: Fmt.speed(row.maxSpeed), label: "Velocità max", symbol: "speedometer")
                        StatTile(value: Fmt.duration(row.time), label: "Tempo in pista", symbol: "stopwatch")
                    }
                }
            }
            .padding(16)
        }
        .screen()
        .navigationTitle(now.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button { reporting = now } label: { Label("Segnala", systemImage: "exclamationmark.bubble") }
                    Button(role: .destructive) { blocking = now } label: { Label("Blocca", systemImage: "hand.raised") }
                } label: {
                    Label("Altro", systemImage: "ellipsis.circle")
                }
            }
        }
        // Blocked, they are no longer a friend: there is nothing left to show here.
        .onChange(of: social.friends.contains { $0.id == friend.id }) { _, still in
            if !still { dismiss() }
        }
    }
}
