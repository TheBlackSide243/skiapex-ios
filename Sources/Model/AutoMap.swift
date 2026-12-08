import Foundation
import Observation

/// The pistes of where a day is recorded, kept on the iPhone by themselves: asked for at the
/// first point of the day, and again when it moves to a place that no map kept covers. With
/// them the map and the names of the pistes are there for the rest of the day, also where
/// there is no signal.
@MainActor @Observable final class AutoMap {
    static let shared = AutoMap()

    enum State: Equatable {
        case idle
        case loading
        /// Kept, with the name it has in "Mappe scaricate".
        case kept(String)
        case failed
    }

    private(set) var state = State.idle
    /// The place last looked at, and when its map was last asked for.
    @ObservationIgnored private var checked: (lat: Double, lon: Double)?
    @ObservationIgnored private var tried: Date?
    @ObservationIgnored private var busy = false

    /// On unless set off in Settings, and only with the internet allowed.
    static var isOn: Bool {
        let defaults = UserDefaults.standard
        return (defaults.object(forKey: Prefs.autoMap) as? Bool ?? true) && (defaults.object(forKey: Prefs.online) as? Bool ?? true)
    }

    /// What to do for a place, from what is known: nothing while a map kept covers it, or
    /// while the same place was looked at already (but a map that failed is asked for again
    /// after a couple of minutes).
    static func shouldAsk(lat: Double, lon: Double, covered: Bool, checked: (lat: Double, lon: Double)?, failed: Bool,
                          tried: Date?, now: Date) -> Bool {
        if covered { return false }
        guard let checked, Geo.distance(lat1: checked.lat, lon1: checked.lon, lat2: lat, lon2: lon) < 1000 else { return true }
        guard failed, let tried else { return false }
        return now.timeIntervalSince(tried) > 120
    }

    /// The name of a map kept by itself: the square of the map it is in, about a kilometer wide.
    static func id(lat: Double, lon: Double) -> String {
        "auto-\(Int((lat * 100).rounded()))-\(Int((lon * 100).rounded()))".replacingOccurrences(of: "--", with: "-m")
    }

    /// Called with the points of the day under way: keeps the map of the place when there is none.
    func cover(lat: Double, lon: Double, now: Date = Date(), store: Terrains = .shared) {
        guard Self.isOn, !busy else { return }
        let covered = store.savedMap(lat: lat, lon: lon) != nil
        guard Self.shouldAsk(lat: lat, lon: lon, covered: covered, checked: checked, failed: state == .failed, tried: tried, now: now) else {
            if covered, state == .loading || state == .failed { state = .idle }
            return
        }
        checked = (lat, lon)
        tried = now
        busy = true
        state = .loading
        Task {
            defer { busy = false }
            do {
                let terrain = try await store.terrain(lat: lat, lon: lon)
                // Not a ski area: nothing to keep, and nothing to ask again while staying here.
                guard !terrain.ways.isEmpty else {
                    state = .idle
                    return
                }
                let name = await Places.name(lat: lat, lon: lon) ?? String(localized: "Mappa di oggi")
                try store.save(terrain, id: Self.id(lat: lat, lon: lon), name: name, lat: lat, lon: lon)
                state = .kept(name)
            } catch {
                state = .failed
            }
        }
    }

    /// The day ended: what was said about its map is not for the next one.
    func rest() {
        if state != .loading { state = .idle }
        checked = nil
    }
}
