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
    ///
    /// Every type here fills a scene. App Review allows no others, so leave out
    /// what the recap does not show.
    static var readTypes: Set<HKObjectType> {
        let quantities: [HKQuantityTypeIdentifier] = [
            .stepCount, .distanceWalkingRunning, .activeEnergyBurned, .appleExerciseTime, .flightsClimbed,
            .heartRate, .restingHeartRate, .walkingHeartRateAverage, .heartRateVariabilitySDNN, .vo2Max,
            .oxygenSaturation, .respiratoryRate, .timeInDaylight, .bodyMass
        ]
        var types = Set<HKObjectType>((quantities + sportDistances.map(\.id) + metricTypes.map(\.id)).map { HKQuantityType($0) })
        types.formUnion(eventTypes.map { HKCategoryType($0.id) })
        types.insert(HKCategoryType(.sleepAnalysis))
        types.insert(HKCategoryType(.mindfulSession))
        types.insert(HKObjectType.workoutType())
        types.insert(HKObjectType.activitySummaryType())
        return types
    }

    /// Distances that Health keeps apart from walking and running.
    private static var sportDistances: [(id: HKQuantityTypeIdentifier, sport: RecapSport)] {
        var all: [(HKQuantityTypeIdentifier, RecapSport)] = [(.distanceCycling, .cycle), (.distanceSwimming, .swim),
                                                             (.distanceWheelchair, .wheelchair), (.distanceDownhillSnowSports, .snow)]
        if #available(iOS 18.0, *) {
            all += [(.distanceCrossCountrySkiing, .snow), (.distanceSkatingSports, .skate), (.distancePaddleSports, .water), (.distanceRowing, .water)]
        }
        return all
    }

    static var metricTypes: [(metric: RecapMetric, id: HKQuantityTypeIdentifier, unit: HKUnit, options: HKStatisticsOptions)] {
        let perMinute = HKUnit.count().unitDivided(by: .minute()), speed = HKUnit.meter().unitDivided(by: .second())
        let loudness = HKUnit.decibelAWeightedSoundPressureLevel()
        return [(.walkingSpeed, .walkingSpeed, speed, .discreteAverage), (.stepLength, .walkingStepLength, .meter(), .discreteAverage),
                (.runningSpeed, .runningSpeed, speed, .discreteAverage), (.runningPower, .runningPower, .watt(), .discreteAverage),
                (.cyclingSpeed, .cyclingSpeed, speed, .discreteAverage), (.cyclingPower, .cyclingPower, .watt(), .discreteAverage),
                (.pulse, .heartRate, perMinute, .discreteAverage), (.recovery, .heartRateRecoveryOneMinute, perMinute, .discreteAverage),
                (.wristTemperature, .appleSleepingWristTemperature, .degreeCelsius(), .discreteAverage),
                (.bodyFat, .bodyFatPercentage, .percent(), .discreteAverage), (.leanMass, .leanBodyMass, .gramUnit(with: .kilo), .discreteAverage),
                (.bodyMassIndex, .bodyMassIndex, .count(), .discreteAverage),
                (.standMinutes, .appleStandTime, .minute(), .cumulativeSum), (.headphones, .headphoneAudioExposure, loudness, .discreteAverage),
                (.surroundings, .environmentalAudioExposure, loudness, .discreteAverage),
                (.strokes, .swimmingStrokeCount, .count(), .cumulativeSum), (.pushes, .pushCount, .count(), .cumulativeSum),
                (.water, .dietaryWater, .liter(), .cumulativeSum), (.food, .dietaryEnergyConsumed, .kilocalorie(), .cumulativeSum),
                (.protein, .dietaryProtein, .gram(), .cumulativeSum), (.caffeine, .dietaryCaffeine, .gramUnit(with: .milli), .cumulativeSum)]
    }
    private static let eventTypes: [(metric: RecapMetric, id: HKCategoryTypeIdentifier)] = [(.handwashing, .handwashingEvent), (.toothbrushing, .toothbrushingEvent)]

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
        let perMinute = HKUnit.count().unitDivided(by: .minute())
        async let heart = daily(.restingHeartRate, perMinute, .discreteAverage, span)
        async let walking = daily(.walkingHeartRateAverage, perMinute, .discreteAverage, span)
        async let variability = daily(.heartRateVariabilitySDNN, .secondUnit(with: .milli), .discreteAverage, span)
        async let fitness = daily(.vo2Max, HKUnit(from: "ml/kg*min"), .discreteAverage, span)
        async let oxygen = daily(.oxygenSaturation, .percent(), .discreteAverage, span)
        async let breathing = daily(.respiratoryRate, perMinute, .discreteAverage, span)
        async let daylight = daily(.timeInDaylight, .minute(), .cumulativeSum, span)
        async let mindful = mindfulMinutes(span)
        async let sports = sportMeters(span)
        async let weight = daily(.bodyMass, .gramUnit(with: .kilo), .discreteAverage, span)
        async let others = metrics(span)
        async let sleep = nights(span)
        async let workouts = workouts(span)
        async let rings = rings(span)

        let (s, m, e, x, f, h, kg) = try await (steps, meters, energy, exercise, flights, heart, weight)
        let nights = try await sleep, z = Dictionary(uniqueKeysWithValues: nights.map { ($0.date, $0.hours) })
        let (w, v, o2, ox, b, d, mi) = try await (walking, variability, fitness, oxygen, breathing, daylight, mindful)
        var result = RecapYear(year: year)
        var day = span.start
        while day < span.end {
            let item = RecapDay(date: day, steps: s[day], meters: m[day], kilocalories: e[day], exerciseMinutes: x[day],
                                flights: f[day], restingHeartRate: h[day], sleepHours: z[day], fitness: o2[day], variability: v[day],
                                walkingHeartRate: w[day], breathing: b[day], oxygen: ox[day], daylightMinutes: d[day], mindfulMinutes: mi[day], weight: kg[day])
            result.days.append(item)
            guard let next = calendar.date(byAdding: .day, value: 1, to: day) else { break }
            day = calendar.startOfDay(for: next)
        }
        result.workouts = try await workouts
        result.rings = try await rings
        result.sportMeters = try await sports
        result.nights = nights.filter { $0.date >= span.start }
        result.metrics = try await others
        return result
    }

    private func metrics(_ span: DateInterval) async throws -> [RecapMetric: Double] {
        var result = try await withThrowingTaskGroup(of: (RecapMetric, Double?).self, returning: [RecapMetric: Double].self) { group in
            for item in Self.metricTypes {
                group.addTask { (item.metric, item.metric.figure(try await daily(item.id, item.unit, item.options, span))) }
            }
            return try await group.reduce(into: [:]) { $0[$1.0] = $1.1 }
        }
        for item in Self.eventTypes {
            let samples = HKQuery.predicateForSamples(withStart: span.start, end: span.end, options: .strictStartDate)
            let query = HKSampleQueryDescriptor(predicates: [.categorySample(type: HKCategoryType(item.id), predicate: samples)], sortDescriptors: [SortDescriptor(\.startDate)])
            let count = try await orEmpty { try await query.result(for: store).count } ?? 0
            if count > 0 { result[item.metric] = Double(count) }
        }
        return result
    }

    private func sportMeters(_ span: DateInterval) async throws -> [RecapSport: Double] {
        var totals: [RecapSport: Double] = [:]
        for (id, sport) in Self.sportDistances {
            let samples = HKQuery.predicateForSamples(withStart: span.start, end: span.end, options: .strictStartDate)
            let query = HKStatisticsQueryDescriptor(predicate: .quantitySample(type: HKQuantityType(id), predicate: samples), options: .cumulativeSum)
            let found = try await orEmpty { try await query.result(for: store) } ?? nil
            if let meters = found?.sumQuantity()?.doubleValue(for: .meter()), meters > 0 { totals[sport, default: 0] += meters }
        }
        return totals
    }

    private func mindfulMinutes(_ span: DateInterval) async throws -> [Date: Double] {
        let samples = HKQuery.predicateForSamples(withStart: span.start, end: span.end, options: .strictStartDate)
        let query = HKSampleQueryDescriptor(predicates: [.categorySample(type: HKCategoryType(.mindfulSession), predicate: samples)],
                                            sortDescriptors: [SortDescriptor(\.startDate)])
        let found = try await orEmpty { try await query.result(for: store) } ?? []
        return RecapMerge.minutes(found.map { DateInterval(start: $0.startDate, end: $0.endDate) }, calendar: calendar)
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

    private func nights(_ span: DateInterval) async throws -> [RecapNight] {
        // The first night of the year starts the evening before.
        let samples = HKQuery.predicateForSamples(withStart: span.start.addingTimeInterval(-6 * 3600), end: span.end)
        let query = HKSampleQueryDescriptor(predicates: [.categorySample(type: HKCategoryType(.sleepAnalysis), predicate: samples)],
                                            sortDescriptors: [SortDescriptor(\.startDate)])
        let asleep = Set(HKCategoryValueSleepAnalysis.allAsleepValues.map(\.rawValue))
        let stages: [Int: RecapSleep.Stage] = [HKCategoryValueSleepAnalysis.asleepDeep.rawValue: .deep, HKCategoryValueSleepAnalysis.asleepCore.rawValue: .core,
                                               HKCategoryValueSleepAnalysis.asleepREM.rawValue: .rem]
        let sleep = (try await orEmpty { try await query.result(for: store) } ?? []).filter { asleep.contains($0.value) }.map {
            RecapSleep(stage: stages[$0.value] ?? .other, source: $0.sourceRevision.source.bundleIdentifier, span: DateInterval(start: $0.startDate, end: $0.endDate))
        }
        return RecapMerge.nights(sleep, calendar: calendar)
    }

    private func workouts(_ span: DateInterval) async throws -> [RecapWorkout] {
        let samples = HKQuery.predicateForSamples(withStart: span.start, end: span.end, options: .strictStartDate)
        let query = HKSampleQueryDescriptor(predicates: [.workout(samples)], sortDescriptors: [SortDescriptor(\.startDate)])
        let found = try await orEmpty { try await query.result(for: store) } ?? []
        return RecapMerge.workouts(found.map { workout in
            let meters = ([.distanceWalkingRunning] + Self.sportDistances.map(\.id))
                .compactMap { workout.statistics(for: HKQuantityType($0))?.sumQuantity()?.doubleValue(for: .meter()) }.reduce(0, +)
            let pulse = workout.statistics(for: HKQuantityType(.heartRate)), perMinute = HKUnit.count().unitDivided(by: .minute())
            return RecapWorkout(activity: workout.workoutActivityType.rawValue, start: workout.startDate, seconds: workout.duration,
                                meters: meters > 0 ? meters : nil,
                                kilocalories: workout.statistics(for: HKQuantityType(.activeEnergyBurned))?.sumQuantity()?.doubleValue(for: .kilocalorie()),
                                averagePulse: pulse?.averageQuantity()?.doubleValue(for: perMinute), topPulse: pulse?.maximumQuantity()?.doubleValue(for: perMinute))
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

    /// "No data" is an answer, not a failure, and so is one kind nobody was asked
    /// about: it must not hide the rest of the year. A locked device is a failure.
    private func orEmpty<T>(_ body: () async throws -> T) async throws -> T? {
        do { return try await body() } catch let error as HKError where [.errorNoData, .errorAuthorizationNotDetermined].contains(error.code) { return nil }
    }
}

extension RecapHealth {
    /// An app or device that saved to Health, and the first and last day it did so in one year.
    struct Source: Identifiable, Sendable, Equatable {
        let name: String
        var first: Date, last: Date
        var id: String { name }
    }

    /// Shows whether a watch's app has sent its older days yet. Nothing here leaves the device.
    func sources(_ year: Int) async -> [Source] {
        guard Self.isAvailable, let span = RecapCalendar.interval(of: year, calendar: calendar) else { return [] }
        let inYear = HKQuery.predicateForSamples(withStart: span.start, end: span.end, options: .strictStartDate)
        let types: [HKSampleType] = [HKCategoryType(.sleepAnalysis), HKQuantityType(.stepCount), HKQuantityType(.heartRate), HKQuantityType(.bodyMass), .workoutType()]
        var found: [String: Source] = [:]
        for type in types {
            for source in (try? await HKSourceQueryDescriptor(predicate: .sample(type: type, predicate: inYear)).result(for: store)) ?? [] {
                let own = NSCompoundPredicate(andPredicateWithSubpredicates: [inYear, HKQuery.predicateForObjects(from: source)])
                func edge(_ order: SortOrder) async -> Date? {
                    let query = HKSampleQueryDescriptor(predicates: [.sample(type: type, predicate: own)], sortDescriptors: [SortDescriptor(\.startDate, order: order)], limit: 1)
                    return (try? await query.result(for: store))?.first?.startDate
                }
                guard let first = await edge(.forward), let last = await edge(.reverse) else { continue }
                let known = found[source.name]
                found[source.name] = Source(name: source.name, first: min(first, known?.first ?? first), last: max(last, known?.last ?? last))
            }
        }
        return found.values.sorted { ($1.last, $0.name) < ($0.last, $1.name) }
    }
}

#if DEBUG
extension RecapHealth {
    /// Launch with `--recap-audit` to see what Health hands over and whether two
    /// devices are counted once. Counts and app identifiers only, never a value.
    func audit() async {
        let now = Date.now
        func name(_ revision: HKSourceRevision) -> String {
            let id = revision.source.bundleIdentifier
            guard id.hasPrefix("com.apple.health") else { return id }
            return ["Watch", "iPhone", "iPad"].first { revision.productType?.hasPrefix($0) == true } ?? "Apple"
        }
        func daysAgo(_ date: Date?) -> String { date.map { "\(calendar.dateComponents([.day], from: $0, to: now).day ?? 0)d ago" } ?? "never" }
        for type in Self.readTypes.compactMap({ $0 as? HKSampleType }).sorted(by: { $0.identifier < $1.identifier }) {
            let short = type.identifier.replacingOccurrences(of: "HKQuantityTypeIdentifier", with: "").replacingOccurrences(of: "HKCategoryTypeIdentifier", with: "")
            do {
                var found: [String] = []
                for source in try await HKSourceQueryDescriptor(predicate: .sample(type: type)).result(for: store) {
                    let only = HKSamplePredicate.sample(type: type, predicate: HKQuery.predicateForObjects(from: source))
                    let first = try await HKSampleQueryDescriptor(predicates: [only], sortDescriptors: [SortDescriptor(\.startDate)], limit: 1).result(for: store).first
                    let last = try await HKSampleQueryDescriptor(predicates: [only], sortDescriptors: [SortDescriptor(\.startDate, order: .reverse)], limit: 1).result(for: store).first
                    if let last { found.append("\(name(last.sourceRevision)) [\(daysAgo(first?.startDate)) to \(daysAgo(last.startDate))]") }
                }
                recapLog("audit \(short): " + (found.isEmpty ? "nothing" : found.sorted().joined(separator: ", ")))
            } catch { recapLog("audit \(short) failed: \((error as NSError).code)") }
        }
        guard let span = calendar.dateInterval(of: .year, for: now) else { return }
        let year = HKQuery.predicateForSamples(withStart: span.start, end: span.end, options: .strictStartDate)
        for id in [HKQuantityTypeIdentifier.stepCount, .distanceWalkingRunning, .activeEnergyBurned] {
            let query = HKStatisticsCollectionQueryDescriptor(predicate: .quantitySample(type: HKQuantityType(id), predicate: year), options: [.cumulativeSum, .separateBySource],
                                                              anchorDate: span.start, intervalComponents: DateComponents(day: 1))
            guard let days = try? await query.result(for: store) else { continue }
            let unit: HKUnit = id == .stepCount ? .count() : id == .activeEnergyBurned ? .kilocalorie() : .meter()
            var shared = 0, once = 0, wrong = 0
            days.enumerateStatistics(from: span.start, to: now) { day, _ in
                let parts = (day.sources ?? []).compactMap { day.sumQuantity(for: $0)?.doubleValue(for: unit) }.filter { $0 > 0 }
                guard parts.count > 1, let total = day.sumQuantity()?.doubleValue(for: unit) else { return }
                shared += 1
                if total < parts.reduce(0, +) - 0.5 { once += 1 }
                if total > parts.reduce(0, +) + 0.5 { wrong += 1 }
            }
            recapLog("audit overlap \(id.rawValue.dropFirst(24)): days with 2+ sources \(shared), overlaps taken out on \(once), above the plain sum on \(wrong)")
        }
        let workouts = (try? await HKSampleQueryDescriptor(predicates: [.workout(year)], sortDescriptors: [SortDescriptor(\.startDate)]).result(for: store)) ?? []
        let kept = RecapMerge.workouts(workouts.map { RecapWorkout(activity: $0.workoutActivityType.rawValue, start: $0.startDate, seconds: $0.duration) })
        let touching = zip(kept, kept.dropFirst()).filter { $1.start < $0.end }.count
        recapLog("audit workouts this year: \(workouts.count) in Health, \(kept.count) kept, still overlapping \(touching); "
            + Dictionary(grouping: workouts) { name($0.sourceRevision) }.map { "\($0.key) \($0.value.count)" }.sorted().joined(separator: ", "))
        let nights = (try? await HKSampleQueryDescriptor(predicates: [.categorySample(type: HKCategoryType(.sleepAnalysis), predicate: year)],
                                                         sortDescriptors: [SortDescriptor(\.startDate)]).result(for: store)) ?? []
        for (source, list) in Dictionary(grouping: nights, by: { name($0.sourceRevision) }).sorted(by: { $0.key < $1.key }) {
            let kinds = Dictionary(grouping: list, by: \.value).map { "kind \($0.key): \($0.value.count)" }.sorted().joined(separator: ", ")
            let dates = Set(list.map { calendar.startOfDay(for: $0.startDate.addingTimeInterval(6 * 3600)) }), recent = dates.filter { now.timeIntervalSince($0) < 14 * 86_400 }
            recapLog("audit sleep \(source): nights \(dates.count), in the last 14 days \(recent.count); \(kinds)")
        }
        let asleep = Set(nights.filter { HKCategoryValueSleepAnalysis.allAsleepValues.map(\.rawValue).contains($0.value) }.map { calendar.startOfDay(for: $0.startDate.addingTimeInterval(6 * 3600)) })
        recapLog("audit sleep nights in Health this year \(Set(nights.map { calendar.startOfDay(for: $0.startDate.addingTimeInterval(6 * 3600)) }).count), with sleep recorded \(asleep.count)")
        let listed = await sources(calendar.component(.year, from: now))
        recapLog("audit guide lists \(listed.count) apps and devices: " + listed.map { "\(daysAgo($0.first)) to \(daysAgo($0.last))" }.joined(separator: "; "))
        recapLog("audit done")
    }
}
#endif
