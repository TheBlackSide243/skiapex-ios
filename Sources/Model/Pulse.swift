import Foundation
import HealthKit

/// The heart rate while a day is recorded on the iPhone, from Apple Health: whatever writes it
/// there (an Apple Watch on the wrist, a chest strap) is heard as it comes. Only for who turned
/// it on: the first time, iOS asks whether Ski Apex may read the heart rate.
final class Pulse {
    static let shared = Pulse()

    /// Chosen in Settings or in the presentation: off unless set on.
    static var isOn: Bool { UserDefaults.standard.bool(forKey: Prefs.heartLive) && HKHealthStore.isHealthDataAvailable() }

    private let store = HKHealthStore()
    private var query: HKAnchoredObjectQuery?
    /// Goes up at every start and stop: an answer of iOS for an older one is dropped.
    private var turn = 0

    /// Asks iOS whether the heart rate may be read. False when Health cannot be used here (the
    /// app installed with Feather is signed without it).
    @discardableResult static func ask() async -> Bool {
        guard HKHealthStore.isHealthDataAvailable() else { return false }
        do {
            try await shared.store.requestAuthorization(toShare: [], read: [HKQuantityType(.heartRate)])
            return true
        } catch {
            return false
        }
    }

    /// The readings of the heart from a moment on, as they come. Called on the main queue.
    func start(from: Date, heard: @escaping ([Beat]) -> Void) {
        stop()
        turn += 1
        let mine = turn
        Task { @MainActor in
            guard await Pulse.ask(), mine == self.turn else { return }
            let type = HKQuantityType(.heartRate)
            let predicate = HKQuery.predicateForSamples(withStart: from, end: nil, options: .strictStartDate)
            let made = HKAnchoredObjectQuery(type: type, predicate: predicate, anchor: nil, limit: HKObjectQueryNoLimit) { _, samples, _, _, _ in
                let beats = Pulse.beats(samples)
                DispatchQueue.main.async { if mine == self.turn, !beats.isEmpty { heard(beats) } }
            }
            made.updateHandler = { _, samples, _, _, _ in
                let beats = Pulse.beats(samples)
                DispatchQueue.main.async { if mine == self.turn, !beats.isEmpty { heard(beats) } }
            }
            self.query = made
            self.store.execute(made)
        }
    }

    func stop() {
        turn += 1
        if let query { store.stop(query) }
        query = nil
    }

    /// The samples of Health as readings: when, and beats a minute.
    static func beats(_ samples: [HKSample]?) -> [Beat] {
        let unit = HKUnit.count().unitDivided(by: .minute())
        return (samples ?? []).compactMap { sample in
            guard let quantity = (sample as? HKQuantitySample)?.quantity else { return nil }
            return Beat(t: sample.startDate, bpm: quantity.doubleValue(for: unit))
        }
    }
}
