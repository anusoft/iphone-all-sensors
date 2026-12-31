import Foundation
import HealthKit

/// Reads whole years from Apple Health for the recap. Read-only, and the values
/// stay in memory: nothing is written to disk or sent anywhere.
struct RecapHealth: Sendable {
    private let store = HKHealthStore()
    let calendar: Calendar

    init(calendar: Calendar = RecapCalendar.make()) { self.calendar = calendar }

    static var isAvailable: Bool { HKHealthStore.isHealthDataAvailable() }

    /// Kept apart from `HealthSensorManager.healthReadTypes()`: that set decides
    /// what the first-run page asks for, and the recap must not change it.
    static var readTypes: Set<HKObjectType> {
        let quantities: [HKQuantityTypeIdentifier] = [
            .stepCount, .distanceWalkingRunning, .distanceCycling, .distanceSwimming,
            .activeEnergyBurned, .appleExerciseTime, .flightsClimbed, .restingHeartRate
        ]
        var types = Set<HKObjectType>(quantities.map { HKQuantityType($0) })
        types.insert(HKCategoryType(.sleepAnalysis))
        types.insert(HKObjectType.workoutType())
        types.insert(HKObjectType.activitySummaryType())
        return types
    }

    func needsRequest() async -> Bool {
        (try? await store.statusForAuthorizationRequest(toShare: [], read: Self.readTypes)) != .unnecessary
    }

    func request() async throws {
        try await store.requestAuthorization(toShare: [], read: Self.readTypes)
    }

    /// Since iOS 27 a person can share only the past 30 days. Unlike a refusal,
    /// Health does report this, so the recap can say why the year looks short.
    func limitedFrom() async -> Date? {
        guard #available(iOS 27.0, *) else { return nil }
        return try? await store.earliestAuthorizedSampleDate(for: Self.readTypes).values.max()
    }

    /// Years that hold steps or workouts, newest first.
    func years(now: Date = Date()) async -> [Int] {
        let current = calendar.component(.year, from: now)
        let steps = HKSampleQueryDescriptor(predicates: [.quantitySample(type: HKQuantityType(.stepCount))],
                                            sortDescriptors: [SortDescriptor(\.startDate)], limit: 1)
        let workouts = HKSampleQueryDescriptor(predicates: [.workout()], sortDescriptors: [SortDescriptor(\.startDate)], limit: 1)
        let first = [try? await steps.result(for: store).first?.startDate, try? await workouts.result(for: store).first?.startDate]
            .compactMap { $0 }.min()
        guard let first else { return [current] }
        return Array((min(calendar.component(.year, from: first), current)...current).reversed())
    }

    func load(_ year: Int) async throws -> RecapYear {
        guard let span = RecapCalendar.interval(of: year, calendar: calendar) else { return RecapYear(year: year) }
        async let steps = daily(.stepCount, .count(), .cumulativeSum, span)
        async let meters = daily(.distanceWalkingRunning, .meter(), .cumulativeSum, span)
        async let energy = daily(.activeEnergyBurned, .kilocalorie(), .cumulativeSum, span)
        async let exercise = daily(.appleExerciseTime, .minute(), .cumulativeSum, span)
        async let flights = daily(.flightsClimbed, .count(), .cumulativeSum, span)
        async let heart = daily(.restingHeartRate, .count().unitDivided(by: .minute()), .discreteAverage, span)
        async let sleep = sleepHours(span)
        async let workouts = workouts(span)
        async let rings = rings(span)

        let (s, m, e, x, f, h, z) = try await (steps, meters, energy, exercise, flights, heart, sleep)
        var result = RecapYear(year: year)
        var day = span.start
        while day < span.end {
            let item = RecapDay(date: day, steps: s[day], meters: m[day], kilocalories: e[day], exerciseMinutes: x[day],
                                flights: f[day], restingHeartRate: h[day], sleepHours: z[day])
            result.days.append(item)
            guard let next = calendar.date(byAdding: .day, value: 1, to: day) else { break }
            day = calendar.startOfDay(for: next)
        }
        result.workouts = try await workouts
        result.rings = try await rings
        return result
    }

    /// Health's own daily statistics: they already count iPhone and Watch once.
    private func daily(_ id: HKQuantityTypeIdentifier, _ unit: HKUnit, _ options: HKStatisticsOptions,
                       _ span: DateInterval) async throws -> [Date: Double] {
        let samples = HKQuery.predicateForSamples(withStart: span.start, end: span.end, options: .strictStartDate)
        let query = HKStatisticsCollectionQueryDescriptor(
            predicate: .quantitySample(type: HKQuantityType(id), predicate: samples),
            options: options, anchorDate: span.start, intervalComponents: DateComponents(day: 1))
        let collection = try await orEmpty { try await query.result(for: store) }
        var days: [Date: Double] = [:]
        for statistics in collection?.statistics() ?? [] {
            let quantity = options.contains(.cumulativeSum) ? statistics.sumQuantity() : statistics.averageQuantity()
            if let quantity { days[calendar.startOfDay(for: statistics.startDate)] = quantity.doubleValue(for: unit) }
        }
        return days
    }

    private func sleepHours(_ span: DateInterval) async throws -> [Date: Double] {
        // The first night of the year starts the evening before.
        let samples = HKQuery.predicateForSamples(withStart: span.start.addingTimeInterval(-6 * 3600), end: span.end)
        let query = HKSampleQueryDescriptor(predicates: [.categorySample(type: HKCategoryType(.sleepAnalysis), predicate: samples)],
                                            sortDescriptors: [SortDescriptor(\.startDate)])
        let asleep = Set(HKCategoryValueSleepAnalysis.allAsleepValues.map(\.rawValue))
        let stretches = (try await orEmpty { try await query.result(for: store) } ?? [])
            .filter { asleep.contains($0.value) }.map { DateInterval(start: $0.startDate, end: $0.endDate) }
        return RecapMerge.sleepHours(stretches, calendar: calendar)
    }

    private func workouts(_ span: DateInterval) async throws -> [RecapWorkout] {
        let samples = HKQuery.predicateForSamples(withStart: span.start, end: span.end, options: .strictStartDate)
        let query = HKSampleQueryDescriptor(predicates: [.workout(samples)], sortDescriptors: [SortDescriptor(\.startDate)])
        let found = try await orEmpty { try await query.result(for: store) } ?? []
        return RecapMerge.workouts(found.map { workout in
            let meters = [HKQuantityTypeIdentifier.distanceWalkingRunning, .distanceCycling, .distanceSwimming]
                .compactMap { workout.statistics(for: HKQuantityType($0))?.sumQuantity()?.doubleValue(for: .meter()) }.reduce(0, +)
            return RecapWorkout(activity: workout.workoutActivityType.rawValue, start: workout.startDate, seconds: workout.duration,
                                meters: meters > 0 ? meters : nil,
                                kilocalories: workout.statistics(for: HKQuantityType(.activeEnergyBurned))?.sumQuantity()?.doubleValue(for: .kilocalorie()))
        })
    }

    private func rings(_ span: DateInterval) async throws -> [RecapRings] {
        func parts(_ date: Date) -> DateComponents {
            var parts = calendar.dateComponents([.era, .year, .month, .day], from: date)
            parts.calendar = calendar
            return parts
        }
        let predicate = HKQuery.predicate(forActivitySummariesBetweenStart: parts(span.start), end: parts(span.end.addingTimeInterval(-1)))
        let found = try await orEmpty { try await HKActivitySummaryQueryDescriptor(predicate: predicate).result(for: store) } ?? []
        return found.compactMap { summary in
            guard let date = calendar.date(from: summary.dateComponents(for: calendar)) else { return nil }
            func closed(_ value: HKQuantity, _ goal: HKQuantity?, _ unit: HKUnit) -> Bool {
                guard let goal = goal?.doubleValue(for: unit), goal > 0 else { return false }
                return value.doubleValue(for: unit) >= goal
            }
            let move = summary.activityMoveMode == .appleMoveTime
                ? closed(summary.appleMoveTime, summary.appleMoveTimeGoal, .minute())
                : closed(summary.activeEnergyBurned, summary.activeEnergyBurnedGoal, .kilocalorie())
            return RecapRings(date: calendar.startOfDay(for: date), move: move,
                              exercise: closed(summary.appleExerciseTime, summary.exerciseTimeGoal, .minute()),
                              stand: closed(summary.appleStandHours, summary.standHoursGoal, .count()))
        }.sorted { $0.date < $1.date }
    }

    /// "No data" is an answer, not a failure. A locked device is a failure.
    private func orEmpty<T>(_ body: () async throws -> T) async throws -> T? {
        do { return try await body() } catch let error as HKError where error.code == .errorNoData { return nil }
    }
}
