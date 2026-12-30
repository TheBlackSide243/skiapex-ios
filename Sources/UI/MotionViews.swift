import SwiftUI
import UIKit

/// The turns and the jumps of a run or of a day, as the motion sensors of the iPhone counted them.
struct MotionPanel: View {
    let stats: MotionStats

    var body: some View {
        Panel("Curve e salti") {
            if stats.turns > 0 {
                HStack(alignment: .top, spacing: 12) {
                    StatTile(value: "\(stats.turns)", label: "Curve", symbol: "arrow.left.arrow.right")
                    StatTile(value: "\(Fmt.number(stats.leanMax))°", label: "Piega massima", symbol: "angle")
                }
                HStack(alignment: .top, spacing: 12) {
                    StatTile(value: "\(Fmt.number(stats.leanAvg))°", label: "Piega media", symbol: "angle")
                    StatTile(value: "\(Fmt.number(stats.gMax, decimals: 1)) g", label: "Forza massima", symbol: "gauge.with.dots.needle.67percent")
                }
                TurnBalance(left: stats.left, right: stats.right)
            }
            if stats.jumps > 0 {
                if stats.turns > 0 { Divider().overlay(Theme.line) }
                HStack(alignment: .top, spacing: 12) {
                    StatTile(value: "\(stats.jumps)", label: "Salti", symbol: "arrow.up.forward")
                    StatTile(value: Fmt.air(stats.airMax), label: "Più a lungo in aria", symbol: "timer")
                }
                HStack(alignment: .top, spacing: 12) {
                    StatTile(value: Fmt.jump(stats.highest), label: "Salto più alto", symbol: "arrow.up.to.line")
                    StatTile(value: Fmt.air(stats.airTotal), label: "In aria in tutto", symbol: "wind")
                }
            }
            Text("Stime dai sensori di movimento dell'iPhone: cambiano con la tasca in cui lo tieni.")
                .prose().font(.caption).foregroundStyle(Theme.sub)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// How the turns are shared between the two sides: a bar in two pieces.
private struct TurnBalance: View {
    let left: Int
    let right: Int

    var body: some View {
        let total = CGFloat(max(1, left + right))
        VStack(spacing: 6) {
            GeometryReader { geo in
                HStack(spacing: 3) {
                    Capsule().fill(Theme.accent)
                        .frame(width: max(6, min(geo.size.width - 9, (geo.size.width - 3) * CGFloat(left) / total)))
                    Capsule().fill(Theme.sky)
                }
            }
            .frame(height: 8)
            HStack {
                Text("A sinistra \(left)")
                Spacer()
                Text("A destra \(right)")
            }
            .font(.caption).monospacedDigit().foregroundStyle(Theme.sub)
        }
        .accessibilityElement(children: .combine)
    }
}

/// The jumps of a stretch of a day as points for the map.
enum MotionMarks {
    static func jumps(of day: SkiDay, in range: ClosedRange<Int>) -> [MapMark] {
        guard let log = day.motion, !log.jumps.isEmpty, range.lowerBound >= 0, range.upperBound < day.points.count else { return [] }
        let points = day.points[range]
        guard let first = points.first, let last = points.last else { return [] }
        return log.jumps.filter { $0.t >= first.t && $0.t <= last.t }.enumerated().compactMap { index, jump -> MapMark? in
            // Where the iPhone was when the snow was left.
            guard let spot = points.min(by: { abs($0.t.timeIntervalSince(jump.t)) < abs($1.t.timeIntervalSince(jump.t)) }) else { return nil }
            return MapMark(id: "jump\(index)", lat: spot.lat, lon: spot.lon, title: "\(Fmt.air(jump.a)) · \(Fmt.jump(jump.height))",
                           symbol: "arrow.up.forward", color: UIColor(Theme.warn))
        }
    }
}
