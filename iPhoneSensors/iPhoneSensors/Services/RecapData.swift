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
}

struct RecapWorkout: Sendable, Equatable {
    /// `HKWorkoutActivityType.rawValue`.
    let activity: UInt
    let start: Date
    let seconds: Double
    var meters: Double?
    var kilocalories: Double?
    var end: Date { start.addingTimeInterval(seconds) }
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

    /// How much there is of each kind. Safe to log: it holds no health values.
    var coverage: String {
        func count(_ value: KeyPath<RecapDay, Double?>) -> Int { days.lazy.filter { $0[keyPath: value] != nil }.count }
        return "year \(year): days with steps \(count(\.steps)), distance \(count(\.meters)), energy \(count(\.kilocalories)), "
            + "exercise \(count(\.exerciseMinutes)), flights \(count(\.flights)), resting heart rate \(count(\.restingHeartRate)), "
            + "sleep \(count(\.sleepHours)), rings \(rings.count); workouts \(workouts.count)"
    }

    var isEmpty: Bool {
        workouts.isEmpty && rings.isEmpty && days.allSatisfy {
            $0.steps == nil && $0.meters == nil && $0.kilocalories == nil && $0.exerciseMinutes == nil
                && $0.flights == nil && $0.restingHeartRate == nil && $0.sleepHours == nil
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
        var nights: [Date: Double] = [:]
        var current: DateInterval?
        func close(_ stretch: DateInterval) {
            nights[calendar.startOfDay(for: stretch.start.addingTimeInterval(6 * 3600)), default: 0] += stretch.duration / 3600
        }
        for stretch in stretches.sorted(by: { $0.start < $1.start }) {
            guard let open = current else { current = stretch; continue }
            if stretch.start <= open.end {
                current = DateInterval(start: open.start, end: max(open.end, stretch.end))
            } else {
                close(open)
                current = stretch
            }
        }
        if let current { close(current) }
        return nights
    }

    /// Two apps can save the same workout. Keep the longer one when they share
    /// more than half of the shorter one's time.
    static func workouts(_ all: [RecapWorkout]) -> [RecapWorkout] {
        var kept: [RecapWorkout] = []
        for workout in all.sorted(by: { $0.seconds > $1.seconds }) where workout.seconds > 0 {
            let duplicate = kept.contains { other in
                let shared = min(workout.end, other.end).timeIntervalSince(max(workout.start, other.start))
                return shared > workout.seconds / 2
            }
            if !duplicate { kept.append(workout) }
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
        stepsChange = change(\.steps)
        sleepChange = change(\.sleepHours)
        workoutsChange = workoutsBefore >= 5 && workouts.count > 0
            ? Change(now: Double(workouts.count), before: Double(workoutsBefore)) : nil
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
            result.days.append(day)
            result.rings.append(RecapRings(date: date, move: steps > 6_500, exercise: (day.exerciseMinutes ?? 0) > 30, stand: random() > 0.2))
            if random() < 0.42 * level {
                let kind = kinds[Int(random() * Double(kinds.count)) % kinds.count]
                result.workouts.append(RecapWorkout(activity: kind, start: date.addingTimeInterval(7 * 3600), seconds: 1_500 + 2_700 * random()))
            }
        }
        return result
    }

    /// The same year as an iPhone without a Watch records it: only the Move ring,
    /// no exercise minutes, two days of heart rate and a few weeks of sleep.
    func phoneOnly() -> RecapYear {
        var result = self
        for index in result.days.indices {
            result.days[index].exerciseMinutes = nil
            if index != 40, index != 200 { result.days[index].restingHeartRate = nil }
            if !(60..<78).contains(index), !(210..<225).contains(index) { result.days[index].sleepHours = nil }
        }
        result.rings = rings.map { RecapRings(date: $0.date, move: $0.move, exercise: false, stand: false) }
        result.workouts = Array(workouts.prefix(25))
        return result
    }
}
