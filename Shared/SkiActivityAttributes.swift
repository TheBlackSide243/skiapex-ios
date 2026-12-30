import ActivityKit
import Foundation
import SwiftUI

/// The day under way as the lock screen and the Dynamic Island show it. This file is in the app,
/// which writes it, and in the extension, which draws it.
struct SkiActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        /// run, lift, idle or paused.
        var phase: String
        var runs: Int
        /// Meters skied down so far.
        var vertical: Double
        /// m/s.
        var maxSpeed: Double
        /// km and meters, or miles and feet.
        var metric: Bool
        // What follows came with 0.14.0: nil in a state written by an older version.
        /// m/s at this moment, while a run goes on.
        var speed: Double?
        /// The run going on: its number, when it began and how far down it is so far, in meters.
        var run: Int?
        var runStart: Date?
        var runDrop: Double?
        /// Meters above the sea, now.
        var altitude: Double?
        /// Beats a minute, when they are known.
        var heart: Int?
        /// When this was written: said on the lock screen when nothing newer came for a while.
        var updated: Date?

        /// A run is going on, and its numbers are known.
        var inRun: Bool { phase == "run" && run != nil && runStart != nil }

        var label: LocalizedStringKey {
            switch phase {
            case "run": "In pista"
            case "lift": "In risalita"
            case "paused": "In pausa"
            default: "Fermo"
            }
        }

        var symbol: String {
            switch phase {
            case "run": "figure.skiing.downhill"
            case "lift": "cablecar"
            case "paused": "pause.fill"
            default: "mountain.2"
            }
        }

        var verticalText: String {
            metric ? "\(Int(vertical.rounded())) m" : "\(Int((vertical * 3.280_84).rounded())) ft"
        }

        var maxSpeedText: String {
            metric ? "\(Int((maxSpeed * 3.6).rounded())) km/h" : "\(Int((maxSpeed * 2.236_94).rounded())) mph"
        }

        /// The speed of the moment, the number alone: for the Dynamic Island.
        var speedValue: String {
            "\(Int((max(0, speed ?? 0) * (metric ? 3.6 : 2.236_94)).rounded()))"
        }

        var speedText: String { "\(speedValue) \(metric ? "km/h" : "mph")" }

        var runDropText: String {
            let drop = max(0, runDrop ?? 0)
            return metric ? "\(Int(drop.rounded())) m" : "\(Int((drop * 3.280_84).rounded())) ft"
        }

        var altitudeText: String {
            let alt = altitude ?? 0
            return metric ? "\(Int(alt.rounded())) m" : "\(Int((alt * 3.280_84).rounded())) ft"
        }
    }

    /// When the day began: the clock on the lock screen counts from here.
    var start: Date
}
