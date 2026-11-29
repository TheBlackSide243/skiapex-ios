import CoreLocation
import Foundation
import HealthKit

enum HealthError: LocalizedError {
    case unavailable
    case refused(String)

    var errorDescription: String? {
        switch self {
        case .unavailable:
            String(localized: "Salute non è disponibile su questo dispositivo.")
        case .refused(let why):
            String(localized: "Non sono riuscito a usare Salute. Con l'app installata da Feather può non essere disponibile: usa la versione di TestFlight. (\(why))")
        }
    }
}

/// A day in Apple Health: saved as a skiing or snowboarding workout with its route, and the heart
/// rate of those hours read back (from an Apple Watch, if one was worn).
enum HealthSync {
    private static let store = HKHealthStore()

    static var available: Bool { HKHealthStore.isHealthDataAvailable() }

    /// Saves the day in Health if it is not there yet, and reads its heart rate: the average,
    /// the highest, and the beats of each moment for the points of the day. With `workout`
    /// false nothing is written to Health: the heart rate is only read.
    @MainActor static func save(_ id: UUID, workout: Bool = true) async throws {
        guard available else { throw HealthError.unavailable }
        guard let day = Shared.library.day(id) else { return }
        let distanceType = HKQuantityType(.distanceDownhillSnowSports)
        let heartType = HKQuantityType(.heartRate)
        do {
            let share: Set<HKSampleType> = workout ? [HKObjectType.workoutType(), HKSeriesType.workoutRoute(), distanceType] : []
            try await store.requestAuthorization(toShare: share, read: [heartType])
            var saved = day.inHealth == true
            if workout, !saved {
                let configuration = HKWorkoutConfiguration()
                configuration.activityType = day.sport == .snowboard ? .snowboarding : .downhillSkiing
                configuration.locationType = .outdoor
                let builder = HKWorkoutBuilder(healthStore: store, configuration: configuration, device: .local())
                try await builder.beginCollection(at: day.start)
                if day.stats.runDistance > 0 {
                    let distance = HKQuantitySample(type: distanceType,
                                                    quantity: HKQuantity(unit: .meter(), doubleValue: day.stats.runDistance),
                                                    start: day.start, end: day.end)
                    try await builder.addSamples([distance])
                }
                try await builder.endCollection(at: day.end)
                if let workout = try await builder.finishWorkout() {
                    saved = true
                    // The route is extra: the workout stays even if it cannot be added.
                    try? await addRoute(of: day, to: workout)
                }
            }
            let heart = await heartRate(heartType, from: day.start, to: day.end)
            let beats = await Self.beats(from: day.start.addingTimeInterval(-60), to: day.end.addingTimeInterval(60))
            // Read again: the day may have changed in the meantime.
            guard var fresh = Shared.library.day(id) else { return }
            let had = fresh.inHealth == true
            if saved { fresh.inHealth = true }
            if let heart {
                fresh.heartAvg = heart.average
                fresh.heartMax = heart.top
            }
            let given = Effort.stamp(&fresh.points, with: beats)
            // Nothing new: the day is left as it is.
            guard given > 0 || heart != nil || had != saved else { return }
            try Shared.library.save(fresh)
        } catch let error as HealthError {
            throw error
        } catch {
            throw HealthError.refused(error.localizedDescription)
        }
    }

    private static func addRoute(of day: SkiDay, to workout: HKWorkout) async throws {
        let route = HKWorkoutRouteBuilder(healthStore: store, device: nil)
        let locations = day.points.map {
            CLLocation(coordinate: $0.coordinate, altitude: $0.alt, horizontalAccuracy: max(1, $0.hAcc), verticalAccuracy: 5,
                       course: -1, speed: max(0, $0.speed), timestamp: $0.t)
        }
        var i = 0
        while i < locations.count {
            let end = min(locations.count, i + 2000)
            try await route.insertRouteData(Array(locations[i..<end]))
            i = end
        }
        _ = try await route.finishRoute(with: workout, metadata: nil)
    }

    /// Every reading of the heart between two moments as Health has it, oldest first.
    static func beats(from: Date, to: Date) async -> [Beat] {
        guard available else { return [] }
        return await withCheckedContinuation { continuation in
            let predicate = HKQuery.predicateForSamples(withStart: from, end: to)
            let order = [NSSortDescriptor(key: HKSampleSortIdentifierStartDate, ascending: true)]
            let query = HKSampleQuery(sampleType: HKQuantityType(.heartRate), predicate: predicate, limit: HKObjectQueryNoLimit,
                                      sortDescriptors: order) { _, samples, _ in
                continuation.resume(returning: Pulse.beats(samples))
            }
            store.execute(query)
        }
    }

    /// The average and the highest heart rate between two moments; nil when Health has none.
    private static func heartRate(_ type: HKQuantityType, from: Date, to: Date) async -> (average: Double, top: Double)? {
        await withCheckedContinuation { continuation in
            let predicate = HKQuery.predicateForSamples(withStart: from, end: to)
            let query = HKStatisticsQuery(quantityType: type, quantitySamplePredicate: predicate,
                                          options: [.discreteAverage, .discreteMax]) { _, statistics, _ in
                let unit = HKUnit.count().unitDivided(by: .minute())
                if let average = statistics?.averageQuantity()?.doubleValue(for: unit),
                   let top = statistics?.maximumQuantity()?.doubleValue(for: unit) {
                    continuation.resume(returning: (average, top))
                } else {
                    continuation.resume(returning: nil)
                }
            }
            store.execute(query)
        }
    }
}
