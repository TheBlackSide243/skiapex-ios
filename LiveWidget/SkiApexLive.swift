import ActivityKit
import AppIntents
import SwiftUI
import WidgetKit

/// The extension of Ski Apex: the day under way on the lock screen and in the Dynamic Island, and
/// the widgets for the Home Screen and the Lock Screen (see HomeWidgets.swift).
@main
struct SkiApexLiveBundle: WidgetBundle {
    var body: some Widget {
        SkiLiveActivity()
        RecordWidget()
        SnowWidget()
    }
}

enum Ink {
    static let bg = Color(red: 0.102, green: 0.106, blue: 0.129)
    static let panel = Color(red: 0.165, green: 0.169, blue: 0.188)
    static let text = Color.white
    /// The ice blue of the icon, what is written on it, and the petrol the sheets of the app
    /// begin with at the top.
    static let accent = Color(red: 0.361, green: 0.812, blue: 1.0)
    static let onAccent = Color(red: 0.024, green: 0.125, blue: 0.180)
    static let sky = Color(red: 0.137, green: 0.271, blue: 0.361)
    /// The dot of the button that records.
    static let record = Color(red: 0.949, green: 0.333, blue: 0.353)
    /// The ground of a widget: as the sheets of the app, petrol fading into the dark.
    static var ground: LinearGradient {
        LinearGradient(stops: [.init(color: sky, location: 0), .init(color: bg, location: 0.6)], startPoint: .top, endPoint: .bottom)
    }
    static let lift = Color(red: 0.769, green: 0.710, blue: 0.992)
    static let sub = Color(red: 0.635, green: 0.647, blue: 0.694)

    static func tint(_ phase: String) -> Color {
        switch phase {
        case "run": accent
        case "lift": lift
        default: sub
        }
    }
}

struct SkiLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: SkiActivityAttributes.self) { context in
            LockScreenView(state: context.state, start: context.attributes.start, stale: context.isStale)
                .activityBackgroundTint(Ink.bg)
                .activitySystemActionForegroundColor(.white)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    PhasePill(label: context.state.label, symbol: context.state.symbol, phase: context.state.phase)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Text(context.attributes.start, style: .timer)
                        .font(.system(.caption, design: .rounded, weight: .semibold).monospacedDigit())
                        .multilineTextAlignment(.trailing)
                        .foregroundStyle(.white)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(spacing: 8) {
                        Figures(state: context.state, stale: context.isStale)
                        Footer(state: context.state, stale: context.isStale)
                    }
                }
            } compactLeading: {
                Image(systemName: context.state.symbol).foregroundStyle(Ink.tint(context.state.phase))
            } compactTrailing: {
                // The speed while a run goes on, the runs of the day otherwise.
                Text(context.state.inRun && !context.isStale ? context.state.speedValue : "\(context.state.runs)")
                    .font(.system(.caption, design: .rounded, weight: .bold).monospacedDigit()).foregroundStyle(Ink.accent)
            } minimal: {
                Image(systemName: context.state.symbol).foregroundStyle(Ink.tint(context.state.phase))
            }
        }
    }
}

private struct LockScreenView: View {
    let state: SkiActivityAttributes.ContentState
    let start: Date
    let stale: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                PhasePill(label: state.label, symbol: state.symbol, phase: state.phase)
                Spacer()
                Text(start, style: .timer)
                    .font(.system(.subheadline, design: .rounded, weight: .semibold).monospacedDigit())
                    .multilineTextAlignment(.trailing)
                    .foregroundStyle(.white)
            }
            Figures(state: state, stale: stale)
            Footer(state: state, stale: stale)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
    }
}

/// Three numbers: of the run going on while there is one, of the day otherwise.
private struct Figures: View {
    let state: SkiActivityAttributes.ContentState
    let stale: Bool

    var body: some View {
        HStack {
            if state.inRun, !stale, let began = state.runStart, let number = state.run {
                Figure(value: state.speedText, label: "Velocità")
                Figure(value: state.runDropText, label: "Discesa \(number)")
                TimerFigure(since: began, label: "Tempo")
            } else {
                Figure(value: "\(state.runs)", label: "Discese")
                Figure(value: state.verticalText, label: "Dislivello")
                Figure(value: state.maxSpeedText, label: "Velocità max")
            }
        }
    }
}

/// Under the numbers: what else there is to say, and the button. Pausing asks for the iPhone to
/// be unlocked (see `LivePauseIntent`); going on opens the app, where the GPS can start again.
private struct Footer: View {
    let state: SkiActivityAttributes.ContentState
    let stale: Bool

    var body: some View {
        HStack(spacing: 10) {
            Group {
                if stale, let updated = state.updated {
                    // Nothing new for a while: the app was closed, or the GPS is gone.
                    Label {
                        Text("Aggiornato alle \(updated, style: .time)")
                    } icon: {
                        Image(systemName: "clock.arrow.circlepath")
                    }
                } else if state.inRun {
                    Text("\(state.runs) discese · \(state.verticalText) · max \(state.maxSpeedText)")
                } else if let heart = state.heart {
                    Label("\(heart) bpm", systemImage: "heart.fill")
                } else if state.altitude != nil {
                    Label(state.altitudeText, systemImage: "mountain.2")
                }
            }
            .font(.system(.caption2, design: .rounded, weight: .semibold))
            .foregroundStyle(Ink.sub)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            Spacer(minLength: 0)
            if state.phase == "paused" {
                if let resume = URL(string: "skiapex://resume") {
                    Link(destination: resume) { ControlLabel(text: "Riprendi", symbol: "play.fill", strong: true) }
                }
            } else {
                Button(intent: LivePauseIntent()) { ControlLabel(text: "Pausa", symbol: "pause.fill", strong: false) }
                    .buttonStyle(.plain)
            }
        }
    }
}

/// A button of the Live Activity: in the accent the one that goes on, quiet the one that pauses.
private struct ControlLabel: View {
    let text: LocalizedStringKey
    let symbol: String
    let strong: Bool

    var body: some View {
        Label {
            Text(text)
        } icon: {
            Image(systemName: symbol)
        }
        .font(.system(.caption, design: .rounded, weight: .bold))
        .foregroundStyle(strong ? Ink.onAccent : Color.white)
        .padding(.horizontal, 14).padding(.vertical, 7)
        .background(strong ? Ink.accent : Ink.panel, in: Capsule())
    }
}

/// What is happening now, in a pill of its color: skiing, on a lift, standing.
private struct PhasePill: View {
    let label: LocalizedStringKey
    let symbol: String
    let phase: String

    var body: some View {
        Label {
            Text(label)
        } icon: {
            Image(systemName: symbol)
        }
        .font(.system(.caption, design: .rounded, weight: .bold))
        .foregroundStyle(Ink.tint(phase))
        .padding(.horizontal, 9).padding(.vertical, 4)
        .background(Ink.tint(phase).opacity(0.2), in: Capsule())
    }
}

/// One number, bold, with its unit small beside it and what it counts under it.
private struct Figure: View {
    let value: String
    let label: LocalizedStringKey

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(UnitText.styled(value, big: .system(.title3, design: .rounded, weight: .bold),
                                 small: .system(.caption2, design: .rounded, weight: .bold)))
                .monospacedDigit().foregroundStyle(.white).lineLimit(1).minimumScaleFactor(0.6)
            Text(label).font(.system(.caption2, design: .rounded)).foregroundStyle(Ink.sub).lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A clock that counts by itself from a moment: how long the run has been going on.
private struct TimerFigure: View {
    let since: Date
    let label: LocalizedStringKey

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(since, style: .timer)
                .font(.system(.title3, design: .rounded, weight: .bold))
                .monospacedDigit().foregroundStyle(.white).lineLimit(1).minimumScaleFactor(0.6)
                .multilineTextAlignment(.leading)
            Text(label).font(.system(.caption2, design: .rounded)).foregroundStyle(Ink.sub).lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
