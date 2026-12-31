import Foundation

// Plain values behind the yearly recap. Nothing here reads HealthKit, so every
// figure can be checked with sample data. A missing value stays nil: the recap
// leaves a scene out rather than showing a zero nobody measured.

struct RecapDay: Sendable, Equatable {
    let date: Date
    var steps: Double?
    var meters: Double?
    var kilocalories: Double?
    var exerciseMinutes: Double?
    var flights: Double?
    var restingHeartRate: Double?
    var sleepHours: Double?
    /// VO₂ max, in ml/kg/min.
    var fitness: Double?
    /// Heart rate variability (SDNN), in milliseconds.
    var variability: Double?
    var walkingHeartRate: Double?
    /// Breaths per minute.
    var breathing: Double?
    /// Blood oxygen, 0...1.
    var oxygen: Double?
    var daylightMinutes: Double?
    var mindfulMinutes: Double?
    /// Kilograms.
    var weight: Double?
}

/// A stretch of sleep as one device recorded it.
struct RecapSleep: Sendable, Equatable {
    enum Stage: Sendable { case deep, core, rem, other }
    let stage: Stage, source: String, span: DateInterval
}

struct RecapNight: Sendable, Equatable {
    let date: Date
    var hours: Double
    var start: Date
    var end: Date
    var deep = 0.0, core = 0.0, rem = 0.0
    fileprivate(set) var mainHours = 0.0
}

/// Everything else in Health that a year can be summed up in: one figure each.
enum RecapMetric: String, CaseIterable, Sendable {
    case walkingSpeed, stepLength, runningSpeed, runningPower, cyclingSpeed, cyclingPower
    case pulse, recovery, wristTemperature
    case bodyFat, leanMass, bodyMassIndex
    case standMinutes, headphones, surroundings, handwashing, toothbrushing, strokes, pushes
    case water, food, protein, caffeine

    /// How the days of a year become one figure.
    enum Rule: Sendable { case mean, sum, latest }
    var rule: Rule {
        switch self {
        case .standMinutes, .handwashing, .toothbrushing, .strokes, .pushes, .water: return .sum
        case .bodyFat, .leanMass, .bodyMassIndex: return .latest
        default: return .mean
        }
    }
    func figure(_ days: [Date: Double]) -> Double? {
        switch rule {
        case _ where days.isEmpty: return nil
        case .sum: return days.values.reduce(0, +)
        case .mean: return days.values.reduce(0, +) / Double(days.count)
        case .latest: return days.max { $0.key < $1.key }?.value
        }
    }
}

struct RecapWorkout: Sendable, Equatable {
    /// `HKWorkoutActivityType.rawValue`.
    let activity: UInt
    let start: Date
    let seconds: Double
    var meters: Double?
    var kilocalories: Double?
    var averagePulse: Double?
    var topPulse: Double?
    var end: Date { start.addingTimeInterval(seconds) }
    var sport: RecapSport { RecapSport(activity: activity) }

    /// Fills gaps from another app's copy, which often holds what this one lacks.
    func filled(from copy: RecapWorkout) -> RecapWorkout {
        var result = self
        result.meters = meters ?? copy.meters
        result.kilocalories = kilocalories ?? copy.kilocalories
        result.averagePulse = averagePulse ?? copy.averagePulse
        result.topPulse = topPulse ?? copy.topPulse
        return result
    }
}

struct RecapRings: Sendable, Equatable {
    let date: Date
    let move: Bool
    let exercise: Bool
    let stand: Bool
    var allClosed: Bool { move && exercise && stand }
}

struct RecapYear: Sendable, Equatable {
    let year: Int
    var days: [RecapDay] = []
    var workouts: [RecapWorkout] = []
    var rings: [RecapRings] = []
    /// Metres for each sport that Health measures by itself, beside walking and running.
    var sportMeters: [RecapSport: Double] = [:]
    var nights: [RecapNight] = []
    var metrics: [RecapMetric: Double] = [:]

    /// How much there is of each kind. Safe to log: it holds no health values.
    var coverage: String {
        func count(_ value: KeyPath<RecapDay, Double?>) -> Int { days.lazy.filter { $0[keyPath: value] != nil }.count }
        return "year \(year): days with steps \(count(\.steps)), distance \(count(\.meters)), energy \(count(\.kilocalories)), "
            + "exercise \(count(\.exerciseMinutes)), flights \(count(\.flights)), resting heart rate \(count(\.restingHeartRate)), "
            + "sleep \(count(\.sleepHours)), rings \(rings.count), fitness \(count(\.fitness)), variability \(count(\.variability)), "
            + "walking heart rate \(count(\.walkingHeartRate)), breathing \(count(\.breathing)), oxygen \(count(\.oxygen)), "
            + "daylight \(count(\.daylightMinutes)), mindful \(count(\.mindfulMinutes)); sports with distance \(sportMeters.count); "
            + "weight \(count(\.weight)), nights with stages \(nights.filter { $0.deep + $0.core + $0.rem > 0 }.count), other kinds \(metrics.keys.map(\.rawValue).sorted().joined(separator: " ")); "
            + "workouts \(workouts.count), with heart rate \(workouts.filter { $0.topPulse != nil }.count), with distance \(workouts.filter { $0.meters != nil }.count)"
    }

    var isEmpty: Bool {
        workouts.isEmpty && rings.isEmpty && days.allSatisfy {
            $0.steps == nil && $0.meters == nil && $0.kilocalories == nil && $0.exerciseMinutes == nil
                && $0.flights == nil && $0.restingHeartRate == nil && $0.sleepHours == nil && $0.fitness == nil
                && $0.variability == nil && $0.walkingHeartRate == nil && $0.breathing == nil && $0.oxygen == nil
                && $0.daylightMinutes == nil && $0.mindfulMinutes == nil && $0.weight == nil
        }
    }
}

enum RecapCalendar {
    /// The first readable day, when Health's "past 30 days" choice hides part of
    /// this year. Nil when the whole year can be read.
    static func limit(from first: Date?, hiding year: Int, calendar: Calendar) -> Date? {
        guard let first, let span = interval(of: year, calendar: calendar), first > span.start else { return nil }
        return first
    }

    /// Always Gregorian. `Calendar.current` is Buddhist on many Thai devices, and
    /// its year 2569 would ask Health for a year that has not happened.
    static func make(timeZone: TimeZone = .current) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        return calendar
    }

    static func interval(of year: Int, calendar: Calendar) -> DateInterval? {
        guard let start = calendar.date(from: DateComponents(year: year, month: 1, day: 1)),
              let end = calendar.date(from: DateComponents(year: year + 1, month: 1, day: 1)) else { return nil }
        return DateInterval(start: start, end: end)
    }

    /// Years to choose from, newest first. None when Health is empty, so the page keeps the default year.
    static func years(since first: Date?, now: Date, calendar: Calendar) -> [Int] {
        let current = calendar.component(.year, from: now)
        guard let first else { return [] }
        return Array((min(calendar.component(.year, from: first), current)...current).reversed())
    }

    /// In January people look back at the year that just ended.
    static func defaultYear(now: Date = Date(), calendar: Calendar) -> Int {
        let parts = calendar.dateComponents([.year, .month], from: now)
        return (parts.year ?? 2026) - (parts.month == 1 ? 1 : 0)
    }
}

enum RecapMerge {
    /// Hours asleep per night. Phone and Watch often record the same night, so
    /// overlapping stretches count once. A night belongs to the day it ends on:
    /// sleep that starts after 18:00 counts for the next day.
    static func sleepHours(_ stretches: [DateInterval], calendar: Calendar) -> [Date: Double] {
        nights(stretches.map { RecapSleep(stage: .other, source: "", span: $0) }, calendar: calendar).reduce(into: [:]) { $0[$1.date] = $1.hours }
    }

    /// One entry per night. Time that two devices both recorded counts once. The
    /// stages come from the one device that recorded most of them that night, because
    /// two devices never agree on where a stage begins.
    static func nights(_ sleep: [RecapSleep], calendar: Calendar) -> [RecapNight] {
        // Waking up for less than an hour does not end the night.
        let blocks = merged(sleep.map(\.span)).reduce(into: [[DateInterval]]()) { result, span in
            if let end = result.last?.last?.end, span.start.timeIntervalSince(end) < 3_600 { result[result.count - 1].append(span) } else { result.append([span]) }
        }
        func hours(_ spans: [DateInterval]) -> Double { spans.reduce(0) { $0 + $1.duration } / 3_600 }
        let sorted = sleep.sorted { $0.span.start < $1.span.start }
        var place = 0
        var nights: [Date: RecapNight] = [:]
        for block in blocks {
            guard let start = block.first?.start, let end = block.last?.end else { continue }
            let from = place
            while place < sorted.count, sorted[place].span.start <= end { place += 1 }
            let date = calendar.startOfDay(for: start.addingTimeInterval(6 * 3_600)), total = hours(block)
            var night = nights[date] ?? RecapNight(date: date, hours: 0, start: start, end: end)
            // The longest stretch of the day is the night; a nap only adds hours.
            if total > night.mainHours {
                night.start = start
                night.end = end
                night.mainHours = total
                let bySource = Dictionary(grouping: sorted[from..<place].filter { $0.stage != .other }, by: \.source)
                let stages = bySource.max { (hours($0.value.map(\.span)), $1.key) < (hours($1.value.map(\.span)), $0.key) }?.value ?? []
                func time(_ stage: RecapSleep.Stage) -> Double { hours(merged(stages.filter { $0.stage == stage }.map(\.span))) }
                (night.deep, night.core, night.rem) = (time(.deep), time(.core), time(.rem))
            }
            night.hours += total
            nights[date] = night
        }
        return nights.values.sorted { $0.date < $1.date }
    }

    /// Minutes per day, on the day each stretch starts.
    static func minutes(_ stretches: [DateInterval], calendar: Calendar) -> [Date: Double] {
        merged(stretches).reduce(into: [:]) { $0[calendar.startOfDay(for: $1.start), default: 0] += $1.duration / 60 }
    }

    private static func merged(_ stretches: [DateInterval]) -> [DateInterval] {
        stretches.sorted { $0.start < $1.start }.reduce(into: []) { result, stretch in
            if let open = result.last, stretch.start <= open.end {
                result[result.count - 1] = DateInterval(start: open.start, end: max(open.end, stretch.end))
            } else { result.append(stretch) }
        }
    }

    /// Two apps can save the same workout. Keep the longer one when they share more
    /// than half of the shorter one's time. A short workout of another sport inside a
    /// long one, such as a swim during a day's hike, is a workout of its own.
    static func workouts(_ all: [RecapWorkout]) -> [RecapWorkout] {
        var kept: [RecapWorkout] = []
        for workout in all.sorted(by: { $0.seconds > $1.seconds }) where workout.seconds > 0 {
            let copy = kept.firstIndex { other in
                let shared = min(workout.end, other.end).timeIntervalSince(max(workout.start, other.start))
                return shared > workout.seconds / 2 && (workout.sport == other.sport || workout.seconds > other.seconds / 2)
            }
            if let copy { kept[copy] = kept[copy].filled(from: workout) } else { kept.append(workout) }
        }
        return kept.sorted { $0.start < $1.start }
    }
}

// MARK: - The figures shown

struct RecapStory: Sendable, Equatable {
    struct Best: Sendable, Equatable { let date: Date; let value: Double }
    struct Activity: Sendable, Equatable { let activity: UInt; let count: Int; let seconds: Double }
    struct Change: Sendable, Equatable {
        let now: Double, before: Double
        var ratio: Double { before > 0 ? now / before - 1 : 0 }
    }

    static let streakGoal = 8_000.0
    static let marathonMeters = 42_195.0
    static let bigDay = 10_000.0
    /// Apple counts about 3 metres as one flight.
    static let everestFlights = 8_849.0 / 3

    let year: Int
    let start: Date
    let dayCount: Int
    /// Steps for each day of the year, nil where Health has none.
    let stepsByDay: [Double?]
    let stepsByMonth: [Double]
    let totalSteps: Double?
    let averageSteps: Double?
    let bestDay: Best?
    /// The longest run of days that reached the goal, as places in `stepsByDay`.
    let streak: Range<Int>
    let meters: Double?
    let kilocalories: Double?
    let exerciseMinutes: Double?
    let flights: Double?
    let workoutCount: Int
    let workoutSeconds: Double
    let activities: [Activity]
    let workoutsByMonth: [Int]
    let sleepAverage: Double?
    let sleepNights: Int
    let sleepByMonth: [Double?]
    let heartAverage: Double?
    let heartDays: Int
    let heartByMonth: [Double?]
    let ringDays: Int
    let ringsClosed: Int
    let moveClosed: Int, exerciseClosed: Int, standClosed: Int
    let stepsChange: Change?
    let workoutsChange: Change?
    let sleepChange: Change?
    let minutesChange: Change?

    /// Mean steps for each weekday, Sunday first.
    let stepsByWeekday: [Double?]
    let minutesByMonth: [Double]
    let energyByMonth: [Double]
    let metersByMonth: [Double]
    /// Metres for each sport, longest first. Walking and running count as one.
    let distances: [Distance]
    /// Workouts by the hour they start.
    let workoutsByHour: [Int]
    let records: Records
    let fitnessAverage: Double?
    let fitnessByMonth: [Double?]
    /// Yearly averages, left out below seven days.
    let vitals: Vitals
    let daylightHours: Double?
    let daylightByMonth: [Double]
    let mindfulMinutes: Double?
    let mindfulByMonth: [Double]
    let bigDays: Int
    let workoutDays: Int
    let workoutWeeks: Int
    let moveStreak: Int
    let weight: Weight?
    let nights: Nights?
    let metrics: [RecapMetric: Double]
    let coverage: [Coverage]

    struct Weight: Sendable, Equatable { let latest: Double, change: Double?, byMonth: [Double?], days: Int }
    /// Averages of the year's nights: hours, and times as seconds after midnight.
    struct Nights: Sendable, Equatable { let deep: Double?, core: Double?, rem: Double?, bed: Double, wake: Double, longest: Double }
    struct Distance: Sendable, Equatable { let sport: RecapSport?; let meters: Double }
    struct Records: Sendable, Equatable {
        var seconds: Double?, run: Double?, ride: Double?, swim: Double?, walk: Double?
        /// Seconds per metre of the quickest run of 3 km or more.
        var pace: Double?
        var kilocalories: Double?, pulse: Double?
    }
    struct Vitals: Sendable, Equatable {
        var variability: Double?, walkingHeartRate: Double?, breathing: Double?, oxygen: Double?, workoutPulse: Double?
    }
    /// What Health handed over, so a person can see what is missing. `days` is nil for workouts.
    struct Coverage: Sendable, Equatable { let key: String; let count: Int; let isDays: Bool }

    var streakDays: Int { streak.count }

    /// An iPhone without a Watch has only the Move ring.
    var hasOnlyMoveRing: Bool { exerciseMinutes == nil && exerciseClosed == 0 && standClosed == 0 }

    init(_ data: RecapYear, previous: RecapYear? = nil, now: Date = Date(), calendar: Calendar) {
        let span = RecapCalendar.interval(of: data.year, calendar: calendar) ?? DateInterval(start: now, duration: 86_400)
        year = data.year
        start = span.start
        dayCount = calendar.dateComponents([.day], from: span.start, to: span.end).day ?? 365
        let days = data.days.filter { span.start <= $0.date && $0.date < span.end }

        func values(_ path: KeyPath<RecapDay, Double?>, in days: [RecapDay]) -> [Double] { days.compactMap { $0[keyPath: path] } }
        func total(_ path: KeyPath<RecapDay, Double?>) -> Double? {
            let sum = values(path, in: days).reduce(0, +)
            return sum > 0 ? sum : nil
        }
        func mean(_ list: [Double]) -> Double? { list.isEmpty ? nil : list.reduce(0, +) / Double(list.count) }
        func month(_ date: Date) -> Int { calendar.component(.month, from: date) - 1 }
        func monthlyMean(_ path: KeyPath<RecapDay, Double?>) -> [Double?] {
            (0..<12).map { index in mean(values(path, in: days.filter { month($0.date) == index })) }
        }

        var byDay = [Double?](repeating: nil, count: dayCount)
        var byMonth = [Double](repeating: 0, count: 12)
        for day in days {
            guard let steps = day.steps else { continue }
            if let index = calendar.dateComponents([.day], from: span.start, to: day.date).day, byDay.indices.contains(index) {
                byDay[index] = steps
            }
            byMonth[month(day.date)] += steps
        }
        stepsByDay = byDay
        stepsByMonth = byMonth
        totalSteps = total(\.steps)
        averageSteps = mean(values(\.steps, in: days))
        bestDay = days.compactMap { day in day.steps.map { Best(date: day.date, value: $0) } }.max { $0.value < $1.value }

        var longest = 0..<0, began = 0
        for (index, steps) in byDay.enumerated() {
            if (steps ?? 0) < Self.streakGoal { began = index + 1 }
            if index + 1 - began > longest.count { longest = began..<(index + 1) }
        }
        streak = longest

        meters = total(\.meters)
        kilocalories = total(\.kilocalories)
        exerciseMinutes = total(\.exerciseMinutes)
        flights = total(\.flights)

        let workouts = data.workouts.filter { span.start <= $0.start && $0.start < span.end }
        workoutCount = workouts.count
        workoutSeconds = workouts.reduce(0) { $0 + $1.seconds }
        activities = Dictionary(grouping: workouts, by: \.activity)
            .map { Activity(activity: $0.key, count: $0.value.count, seconds: $0.value.reduce(0) { $0 + $1.seconds }) }
            .sorted { ($0.count, $0.seconds, $1.activity) > ($1.count, $1.seconds, $0.activity) }
        workoutsByMonth = (0..<12).map { index in workouts.filter { month($0.start) == index }.count }

        let sleep = values(\.sleepHours, in: days)
        sleepAverage = mean(sleep)
        sleepNights = sleep.count
        sleepByMonth = monthlyMean(\.sleepHours)
        let heart = values(\.restingHeartRate, in: days)
        heartAverage = mean(heart)
        heartDays = heart.count
        heartByMonth = monthlyMean(\.restingHeartRate)

        let rings = data.rings.filter { span.start <= $0.date && $0.date < span.end }
        ringDays = rings.count
        ringsClosed = rings.filter(\.allClosed).count
        moveClosed = rings.filter(\.move).count
        exerciseClosed = rings.filter(\.exercise).count
        standClosed = rings.filter(\.stand).count

        // A year still under way is compared with the same stretch of last year.
        var before: [RecapDay] = [], workoutsBefore = 0
        if let previous, let last = RecapCalendar.interval(of: previous.year, calendar: calendar) {
            let reached = min(now, span.end)
            let limit = reached >= span.end ? last.end
                : calendar.date(byAdding: .year, value: previous.year - data.year, to: reached) ?? last.end
            before = previous.days.filter { last.start <= $0.date && $0.date < limit }
            workoutsBefore = previous.workouts.filter { last.start <= $0.start && $0.start < limit }.count
        }
        /// Too few days on either side would compare noise.
        func change(_ path: KeyPath<RecapDay, Double?>) -> Change? {
            let a = values(path, in: days), b = values(path, in: before)
            guard a.count >= 30, b.count >= 30, let now = mean(a), let then = mean(b), then > 0 else { return nil }
            return Change(now: now, before: then)
        }
        minutesChange = change(\.exerciseMinutes)
        stepsChange = change(\.steps)
        sleepChange = change(\.sleepHours)
        workoutsChange = workoutsBefore >= 5 && !workouts.isEmpty
            ? Change(now: Double(workouts.count), before: Double(workoutsBefore)) : nil

        func monthlyTotal(_ path: KeyPath<RecapDay, Double?>) -> [Double] {
            days.reduce(into: [Double](repeating: 0, count: 12)) { $0[month($1.date)] += $1[keyPath: path] ?? 0 }
        }
        func weekday(_ date: Date) -> Int { calendar.component(.weekday, from: date) - 1 }
        stepsByWeekday = (0..<7).map { index in mean(values(\.steps, in: days.filter { weekday($0.date) == index })) }
        minutesByMonth = monthlyTotal(\.exerciseMinutes)
        energyByMonth = monthlyTotal(\.kilocalories)
        metersByMonth = monthlyTotal(\.meters)

        distances = ([Distance(sport: nil, meters: meters ?? 0)] + data.sportMeters.map { Distance(sport: $0.key, meters: $0.value) })
            .filter { $0.meters >= 100 }.sorted { ($0.meters, $1.sport?.rawValue ?? "") > ($1.meters, $0.sport?.rawValue ?? "") }
        workoutsByHour = workouts.reduce(into: [Int](repeating: 0, count: 24)) { $0[calendar.component(.hour, from: $1.start)] += 1 }

        func farthest(_ sports: Set<RecapSport>) -> Double? { workouts.filter { sports.contains($0.sport) }.compactMap(\.meters).max() }
        records = Records(seconds: workouts.map(\.seconds).max(), run: farthest([.run]), ride: farthest([.cycle]), swim: farthest([.swim]),
                          walk: farthest([.walk, .hike]),
                          // Quicker than 2 minutes a kilometre is a car or a bad GPS fix.
                          pace: workouts.filter { $0.sport == .run && ($0.meters ?? 0) >= 3_000 }.map { $0.seconds / ($0.meters ?? 1) }.filter { $0 >= 0.12 }.min(),
                          kilocalories: workouts.compactMap(\.kilocalories).max(), pulse: workouts.compactMap(\.topPulse).max())

        fitnessAverage = mean(values(\.fitness, in: days))
        fitnessByMonth = monthlyMean(\.fitness)
        func vital(_ path: KeyPath<RecapDay, Double?>) -> Double? {
            let known = values(path, in: days)
            return known.count >= 7 ? mean(known) : nil
        }
        let pulses = workouts.compactMap(\.averagePulse)
        vitals = Vitals(variability: vital(\.variability), walkingHeartRate: vital(\.walkingHeartRate), breathing: vital(\.breathing),
                        oxygen: vital(\.oxygen), workoutPulse: pulses.count >= 5 ? mean(pulses) : nil)
        daylightHours = total(\.daylightMinutes).map { $0 / 60 }
        daylightByMonth = monthlyTotal(\.daylightMinutes)
        mindfulMinutes = total(\.mindfulMinutes)
        mindfulByMonth = monthlyTotal(\.mindfulMinutes)

        bigDays = days.filter { ($0.steps ?? 0) >= Self.bigDay }.count
        workoutDays = Set(workouts.map { calendar.startOfDay(for: $0.start) }).count
        /// The longest chain of dates that are `step` days apart.
        func chain(_ dates: Set<Date>, step: Int) -> Int {
            var best = 0, run = 0, last: Date?
            for date in dates.sorted() {
                run = last.flatMap { calendar.date(byAdding: .day, value: step, to: $0) }.map { calendar.isDate($0, inSameDayAs: date) } == true ? run + 1 : 1
                best = max(best, run)
                last = date
            }
            return best
        }
        workoutWeeks = chain(Set(workouts.compactMap { calendar.dateInterval(of: .weekOfYear, for: $0.start)?.start }), step: 7)
        moveStreak = chain(Set(rings.filter(\.move).map(\.date)), step: 1)

        let weighed = days.compactMap { day in day.weight.map { (date: day.date, value: $0) } }
        weight = weighed.last.map { last in
            let far = weighed.first.map { last.date.timeIntervalSince($0.date) >= 14 * 86_400 } == true
            return Weight(latest: last.value, change: far ? weighed.first.map { last.value - $0.value } : nil, byMonth: monthlyMean(\.weight), days: weighed.count)
        }
        metrics = data.metrics
        let slept = data.nights.filter { $0.hours >= 2 }, staged = slept.filter { $0.deep + $0.core + $0.rem > 0 }
        func stage(_ path: KeyPath<RecapNight, Double>) -> Double? { staged.count >= 7 ? mean(staged.map { $0[keyPath: path] }) : nil }
        // Counted from noon, so that 23:30 and 00:30 average to midnight.
        func clock(_ path: KeyPath<RecapNight, Date>) -> Double {
            let times = slept.map { night in
                (night[keyPath: path].timeIntervalSince(calendar.startOfDay(for: night[keyPath: path])) + 43_200).truncatingRemainder(dividingBy: 86_400)
            }
            return ((mean(times) ?? 0) + 43_200).truncatingRemainder(dividingBy: 86_400)
        }
        nights = slept.count < 7 ? nil : Nights(deep: stage(\.deep), core: stage(\.core), rem: stage(\.rem), bed: clock(\.start), wake: clock(\.end),
                                                longest: slept.map(\.hours).max() ?? 0)

        coverage = [("steps", \RecapDay.steps), ("effort", \.exerciseMinutes), ("climb", \.flights), ("heart", \.restingHeartRate), ("fitness", \.fitness),
                    ("vit.variability", \.variability), ("vit.oxygen", \.oxygen), ("sleep", \.sleepHours), ("daylight", \.daylightMinutes), ("mindful", \.mindfulMinutes), ("weight", \.weight)]
            .map { Coverage(key: $0.0, count: values($0.1, in: days).count, isDays: true) }
        + [Coverage(key: "workouts", count: workouts.count, isDays: false)]
    }
}

// MARK: - Sample year

extension RecapYear {
    /// A made-up year for previews and tests. The recap labels it as a sample.
    static func sample(_ year: Int, level: Double = 1, calendar: Calendar) -> RecapYear {
        guard let span = RecapCalendar.interval(of: year, calendar: calendar) else { return RecapYear(year: year) }
        var seed = UInt64(truncatingIfNeeded: year) &* 0x9E37_79B9_7F4A_7C15
        func random() -> Double {
            seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Double(seed >> 33) / Double(UInt64(1) << 31)
        }
        var result = RecapYear(year: year)
        let count = calendar.dateComponents([.day], from: span.start, to: span.end).day ?? 365
        let kinds: [UInt] = [37, 37, 37, 52, 52, 13, 20, 57, 46]
        for index in 0..<count {
            guard let date = calendar.date(byAdding: .day, value: index, to: span.start) else { continue }
            let season = 0.85 + 0.35 * sin(Double(index) / Double(count) * 2 * .pi - 0.9)
            let steps = (4_200 + 9_500 * random() * season) * level + (random() > 0.97 ? 11_000 : 0)
            var day = RecapDay(date: date)
            day.steps = steps.rounded()
            day.meters = steps * 0.74
            day.kilocalories = 240 + steps * 0.035
            day.exerciseMinutes = (12 + 45 * random() * season).rounded()
            day.flights = (3 + 12 * random()).rounded()
            day.restingHeartRate = 60 - 4 * season + 3 * random()
            day.sleepHours = 6.3 + 1.6 * random()
            day.fitness = index.isMultiple(of: 6) ? 41 + 4 * Double(index) / Double(count) + random() : nil
            day.variability = 44 + 16 * random()
            day.walkingHeartRate = 96 + 8 * random()
            day.breathing = 13.6 + 1.8 * random()
            day.oxygen = 0.955 + 0.03 * random()
            day.daylightMinutes = 35 + 120 * random() * season
            day.mindfulMinutes = random() > 0.7 ? (5 + 10 * random()).rounded() : nil
            day.weight = index.isMultiple(of: 4) ? 74 - 4.5 * Double(index) / Double(count) + random() : nil
            let asleep = day.sleepHours ?? 7, bed = date.addingTimeInterval((-3_600 + 5_400 * random()).rounded())
            result.nights.append(RecapNight(date: date, hours: asleep, start: bed, end: bed.addingTimeInterval((asleep * 3_600 + 900).rounded()),
                                            deep: asleep * 0.16, core: asleep * 0.6, rem: asleep * 0.24))
            result.days.append(day)
            result.rings.append(RecapRings(date: date, move: steps > 6_500, exercise: (day.exerciseMinutes ?? 0) > 30, stand: random() > 0.2))
            if random() < 0.42 * level {
                let kind = kinds[Int(random() * Double(kinds.count)) % kinds.count]
                let hour = random() < 0.65 ? 5 + 3 * random() : 17 + 3 * random(), seconds = 1_500 + 2_700 * random() + (random() > 0.95 ? 5_400 : 0)
                // Metres per second, for the kinds that cover a distance.
                let speed: Double? = [37: 2.9, 52: 1.5, 13: 6.8, 46: 0.8][kind]
                result.workouts.append(RecapWorkout(activity: kind, start: date.addingTimeInterval((hour * 3600).rounded()), seconds: seconds.rounded(),
                                                    meters: speed.map { $0 * seconds * (0.9 + 0.2 * random()) }, kilocalories: seconds / 60 * (6 + 5 * random()),
                                                    averagePulse: 118 + 28 * random(), topPulse: 158 + 26 * random()))
            }
        }
        result.metrics = [.walkingSpeed: 1.36, .stepLength: 0.74, .runningSpeed: 2.9, .runningPower: 248, .cyclingSpeed: 6.8, .cyclingPower: 164,
                          .pulse: 71, .recovery: 31, .wristTemperature: 35.9, .bodyFat: 0.182, .leanMass: 57.4, .bodyMassIndex: 22.9,
                          .standMinutes: 41_800, .headphones: 71, .surroundings: 58, .handwashing: 1_640, .toothbrushing: 655, .strokes: 24_300,
                          .water: 612, .food: 2_140, .protein: 96, .caffeine: 148]
        for sport in [RecapSport.cycle, .swim] {
            result.sportMeters[sport] = result.workouts.filter { $0.sport == sport }.compactMap(\.meters).reduce(0, +)
        }
        return result
    }

    /// The same year as an iPhone without a Watch records it: only the Move ring,
    /// no exercise minutes, two days of heart rate and a few weeks of sleep.
    func phoneOnly() -> RecapYear {
        var result = self
        for index in result.days.indices {
            result.days[index].exerciseMinutes = nil
            for path in [\RecapDay.fitness, \.variability, \.walkingHeartRate, \.breathing, \.oxygen, \.daylightMinutes, \.mindfulMinutes, \.weight] {
                result.days[index][keyPath: path] = nil
            }
            if index != 40, index != 200 { result.days[index].restingHeartRate = nil }
            if !(60..<78).contains(index), !(210..<225).contains(index) { result.days[index].sleepHours = nil }
        }
        result.rings = rings.map { RecapRings(date: $0.date, move: $0.move, exercise: false, stand: false) }
        result.workouts = workouts.prefix(25).map { RecapWorkout(activity: $0.activity, start: $0.start, seconds: $0.seconds, meters: $0.meters) }
        result.sportMeters = [:]
        result.nights = Array(nights.prefix(20))
        result.metrics = metrics.filter { [.walkingSpeed, .stepLength].contains($0.key) }
        return result
    }
}
