import Foundation

/// The energy a day on the snow takes, estimated: nothing on an iPhone measures it. From how
/// long each stretch lasted, how fast the runs were and the weight said in Settings. It goes
/// with the day when it is saved in Apple Health; a watch that recorded the day measured it
/// itself, and its number is the one kept there.
enum Energy {
    /// Kilograms, until a weight is said in Settings.
    static let usualWeight = 75.0
    static let weights = 30.0...250.0

    /// The weight said in Settings, in kilograms.
    static var weight: Double {
        let kept = UserDefaults.standard.double(forKey: Prefs.weight)
        return weights.contains(kept) ? kept : usualWeight
    }

    /// How hard a stretch is, in MET: how many times the energy of sitting still. For the runs,
    /// the values of the Compendium of Physical Activities for downhill skiing and snowboarding
    /// (light 4.3, moderate 5.3, vigorous 8.0), chosen by the mean speed of the run; sitting on
    /// a lift 1.3, standing and walking about between the two 1.8.
    static func met(_ segment: Segment, sport: Sport) -> Double {
        switch segment.kind {
        case .lift:
            return 1.3
        case .idle:
            return 1.8
        case .run:
            // Sitting on a sled the legs work less: the lift did the climbing.
            if sport == .sled { return 4.3 }
            switch segment.avgSpeed {
            case ..<6: return 4.3
            case ..<11: return 5.3
            case ..<16: return 6.8
            default: return 8.0
            }
        }
    }

    /// Kilocalories a stretch takes over the energy of rest: what Apple Health calls active energy.
    static func active(_ segment: Segment, sport: Sport, weight: Double) -> Double {
        max(0, met(segment, sport: sport) - 1) * weight * max(0, segment.duration) / 3600
    }

    /// The same for a whole day. Nothing for a day written by hand, which has no stretches.
    static func active(_ day: SkiDay, weight: Double) -> Double {
        day.segments.reduce(0) { $0 + active($1, sport: day.sport ?? .ski, weight: weight) }
    }
}
