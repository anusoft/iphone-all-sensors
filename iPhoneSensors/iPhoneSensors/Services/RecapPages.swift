import Foundation

enum RecapShape: String, CaseIterable, Codable, Sendable {
    case portrait, square, wide
    /// Even numbers: H.264 needs them.
    var size: CGSize {
        switch self {
        case .portrait: return CGSize(width: 1080, height: 1920)
        case .square: return CGSize(width: 1080, height: 1080)
        case .wide: return CGSize(width: 1920, height: 1080)
        }
    }
    var label: String {
        switch self {
        case .portrait: return "9:16"
        case .square: return "1:1"
        case .wide: return "16:9"
        }
    }
}

enum RecapScene: String, CaseIterable, Codable, Identifiable, Sendable {
    case open, steps, week, best, streak, distance, climb, rings, effort, workouts, sports, clock, distances, records,
         energy, moves, heart, fitness, vitals, sleep, nights, weight, body, daylight, mindful, habits, intake, badges, change, end
    var id: String { rawValue }
}

/// What the person chose. Saved as JSON; it holds no health values.
struct RecapSettings: Codable, Equatable, Sendable {
    var style = "pulse"
    var palette = "night"
    /// nil uses the style's own font.
    var font: String?
    var language = AppLanguage.current.rawValue
    var shape = RecapShape.portrait
    var scenes = RecapScene.allCases
    var hidden: Set<RecapScene> = []
    var hidesNumbers = false

    var appLanguage: AppLanguage { AppLanguage(rawValue: language) ?? .english }
    var look: RecapStyle? { RecapStyle.all.first { $0.id == style } ?? RecapStyle.all.first }

    /// The sample launch used by tests keeps its choices apart from the person's.
    private static let key = CommandLine.arguments.contains("--recap-sample") ? "recap.settings.sample" : "recap.settings"
    static func saved(in defaults: UserDefaults = .standard) -> RecapSettings {
        guard let data = defaults.data(forKey: key), var value = try? JSONDecoder().decode(RecapSettings.self, from: data) else { return RecapSettings() }
        // A scene added by an update goes to its usual place, not after the last page.
        var previous: RecapScene?
        for scene in RecapScene.allCases {
            if !value.scenes.contains(scene) {
                value.scenes.insert(scene, at: previous.flatMap(value.scenes.firstIndex).map { $0 + 1 } ?? 0)
            }
            previous = scene
        }
        return value
    }
    func save(in defaults: UserDefaults = .standard) {
        if let data = try? JSONEncoder().encode(self) { defaults.set(data, forKey: Self.key) }
    }
}

struct RecapValue: Equatable, Sendable {
    enum Unit: Equatable, Sendable { case none, kilometers, miles, meters, yards, kilocalories, milliseconds, percent, kilograms, pounds }
    let amount: Double
    var digits = 0
    var unit = Unit.none

    func text(_ progress: Double, _ locale: Locale) -> String {
        let shown = amount * progress
        let number = FloatingPointFormatStyle<Double>.number.precision(.fractionLength(digits)).locale(locale)
        switch unit {
        case .none: return shown.formatted(number)
        case .kilometers: return Self.measure(shown, UnitLength.kilometers, number, locale)
        case .miles: return Self.measure(shown, UnitLength.miles, number, locale)
        case .meters: return Self.measure(shown, UnitLength.meters, number, locale)
        case .yards: return Self.measure(shown, UnitLength.yards, number, locale)
        case .milliseconds: return Self.measure(shown, UnitDuration.milliseconds, number, locale)
        case .kilograms: return Self.measure(shown, UnitMass.kilograms, number, locale)
        case .pounds: return Self.measure(shown, UnitMass.pounds, number, locale)
        case .percent: return shown.formatted(.percent.precision(.fractionLength(digits)).locale(locale))
        case .kilocalories: return Self.measure(shown, UnitEnergy.kilocalories, number, locale)
        }
    }

    static func measure<U: Dimension>(_ value: Double, _ unit: U, _ number: FloatingPointFormatStyle<Double>, _ locale: Locale) -> String {
        Measurement(value: value, unit: unit)
            .formatted(.measurement(width: .abbreviated, usage: .asProvided, numberFormatStyle: number).locale(locale))
    }
}

enum RecapArt: Equatable, Sendable {
    struct Row: Equatable, Sendable { let symbol: String, name: String, share: Double, value: String? }
    struct Pair: Equatable, Sendable { let name: String, now: Double, before: Double, change: String? }
    struct Ring: Equatable, Sendable { let name: String, share: Double, value: String? }
    struct Tile: Equatable, Sendable { let symbol: String, name: String, value: String }
    case none
    /// One mark a day, 0...1, nil where nothing was recorded.
    case year([Double?], highlight: Range<Int>)
    /// Twelve values and the name of each month. `floor` lifts the axis for
    /// values such as heart rate, where the change matters and not the zero.
    case months([Double?], names: [String], floor: Bool)
    case rings([Ring])
    case rows([Row])
    case pairs([Pair])
    /// Bars around a circle, clockwise from the top: weekdays or the hours of a day.
    case dial([Double?], names: [String])
    case tiles([Tile])
    /// A route up a mountain, 0...1 of the way.
    case mountain(Double)
}

struct RecapPage: Equatable, Sendable {
    let scene: RecapScene
    let title: String
    var value: RecapValue?
    var note: String?
    var art = RecapArt.none
}

extension RecapStory {
    /// The pages this year can fill, in the chosen order. A scene without data
    /// is left out.
    func pages(_ settings: RecapSettings, metric: Bool = Locale.current.measurementSystem == .metric, isSample: Bool = false) -> [RecapPage] {
        settings.scenes.filter { !settings.hidden.contains($0) }.compactMap { page($0, settings, metric: metric, isSample: isSample) }
    }

    /// Scenes with something to show, whatever the person hid.
    var availableScenes: Set<RecapScene> {
        Set(RecapScene.allCases.filter { page($0, RecapSettings(), metric: true, isSample: false) != nil })
    }

    /// Fewer than six months say nothing about how a year went.
    private func hasTrend(_ months: [Double?]) -> Bool { months.compactMap { $0 }.count >= 6 }

    private func page(_ scene: RecapScene, _ settings: RecapSettings, metric: Bool, isSample: Bool) -> RecapPage? {
        let isMetric = metric, language = settings.appLanguage, locale = RecapText.locale(language), hides = settings.hidesNumbers
        func t(_ key: String, _ values: [String: String] = [:]) -> String { RecapText.t(key, language, values) }
        func number(_ value: Double, _ digits: Int = 0) -> String { RecapValue(amount: value, digits: digits).text(1, locale) }
        func note(_ key: String, _ value: Double, _ digits: Int = 0) -> String? { hides ? nil : t(key, ["n": number(value, digits)]) }
        func shown(_ value: RecapValue) -> RecapValue? { hides ? nil : value }
        var gregorian = Calendar(identifier: .gregorian)
        gregorian.locale = locale
        // Thai has no one-letter month names: twelve abbreviations do not fit.
        let short = gregorian.veryShortStandaloneMonthSymbols
        let months = short.contains { $0.count > 3 } ? (1...12).map { number(Double($0)) } : short
        func length(_ meters: Double, short: Bool = false) -> RecapValue {
            if short { return metric ? RecapValue(amount: meters, unit: .meters) : RecapValue(amount: meters / 0.9144, unit: .yards) }
            let amount = meters / (metric ? 1_000 : 1_609.344)
            return RecapValue(amount: amount, digits: amount < 100 ? 1 : 0, unit: metric ? .kilometers : .miles)
        }
        /// A bar for each month, once there are two to compare.
        func bars(_ values: [Double]) -> RecapArt {
            values.filter { $0 > 0 }.count > 1 ? .months(values.map { $0 > 0 ? $0 : nil }, names: months, floor: false) : .none
        }
        /// Tiles are nothing but numbers, so hiding numbers leaves the page out.
        func tiles(_ all: [(symbol: String, key: String, value: String?)]) -> RecapPage? {
            let known = all.compactMap { item in item.value.map { RecapArt.Tile(symbol: item.symbol, name: t(item.key), value: $0) } }
            return hides || known.count < 2 ? nil : RecapPage(scene: scene, title: t(scene.rawValue), art: .tiles(Array(known.prefix(8))))
        }
        func measured<U: Dimension>(_ value: Double?, _ unit: U, _ digits: Int = 0) -> String? {
            value.map { RecapValue.measure($0, unit, .number.precision(.fractionLength(digits)).locale(locale), locale) }
        }
        func speed(_ metric: RecapMetric) -> String? { metrics[metric].flatMap { measured($0 * (isMetric ? 3.6 : 2.236_936), isMetric ? UnitSpeed.kilometersPerHour : .milesPerHour, 1) } }
        func mass(_ kilograms: Double) -> RecapValue { RecapValue(amount: isMetric ? kilograms : kilograms / 0.453_592_37, digits: 1, unit: isMetric ? .kilograms : .pounds) }
        func span(_ hours: Double?) -> String? {
            hours.map { Duration.seconds(($0 * 60).rounded() * 60).formatted(.units(allowed: [.hours, .minutes], width: .narrow).locale(locale)) }
        }
        func yearText(_ year: Int) -> String { year.formatted(.number.grouping(.never).locale(locale)) }

        switch scene {
        case .open:
            return RecapPage(scene: scene, title: yearText(year), note: t("open"))
        case .steps:
            guard let totalSteps, let averageSteps else { return nil }
            return RecapPage(scene: scene, title: t("steps"), value: shown(RecapValue(amount: totalSteps)),
                             note: note("average", averageSteps), art: .months(stepsByMonth.map { $0 > 0 ? $0 : nil }, names: months, floor: false))
        case .distance:
            guard let meters, meters >= 1_000 else { return nil }
            return RecapPage(scene: scene, title: t("distance"),
                             value: shown(metric ? RecapValue(amount: meters / 1_000, unit: .kilometers) : RecapValue(amount: meters / 1_609.344, unit: .miles)),
                             note: meters >= Self.marathonMeters ? note("marathons", meters / Self.marathonMeters, 1) : nil, art: bars(metersByMonth))
        case .best:
            guard let bestDay else { return nil }
            let style = Date.FormatStyle(locale: locale, calendar: gregorian).weekday(.wide).day().month(.wide)
            let calendar = RecapCalendar.make()
            return RecapPage(scene: scene, title: t("best"), value: shown(RecapValue(amount: bestDay.value)), note: bestDay.date.formatted(style),
                             art: .year(shares, highlight: calendar.dateComponents([.day], from: start, to: bestDay.date).day.map { $0..<($0 + 1) } ?? 0..<0))
        case .streak:
            guard streakDays >= 3 else { return nil }
            return RecapPage(scene: scene, title: t("streak"), value: shown(RecapValue(amount: Double(streakDays))),
                             note: t("goal", ["n": number(Self.streakGoal)]), art: .year(shares.map { $0.map { $0 * 0.45 } }, highlight: streak))
        case .week:
            guard stepsByWeekday.allSatisfy({ $0 != nil }), stepsByDay.compactMap({ $0 }).count >= 28,
                  let top = stepsByWeekday.indices.max(by: { (stepsByWeekday[$0] ?? 0) < (stepsByWeekday[$1] ?? 0) }) else { return nil }
            let order = (0..<7).map { ($0 + gregorian.firstWeekday - 1) % 7 }
            return RecapPage(scene: scene, title: t("week"), note: t("busiest", ["n": gregorian.standaloneWeekdaySymbols[top]]),
                             art: .dial(order.map { stepsByWeekday[$0] }, names: order.map { gregorian.shortStandaloneWeekdaySymbols[$0] }))
        case .climb:
            guard let flights, flights >= 30 else { return nil }
            let times = flights / Self.everestFlights
            return RecapPage(scene: scene, title: t("climb"), value: shown(RecapValue(amount: flights)), note: note("everest", times, times < 1 ? 2 : 1),
                             art: .mountain(min(1, times)))
        case .effort:
            guard let exerciseMinutes, exerciseMinutes >= 60 else { return nil }
            return RecapPage(scene: scene, title: t("effort"), value: shown(RecapValue(amount: exerciseMinutes)), note: note("hours", exerciseMinutes / 60),
                             art: bars(minutesByMonth))
        case .clock:
            guard workoutCount >= 5, let top = workoutsByHour.indices.max(by: { workoutsByHour[$0] < workoutsByHour[$1] }) else { return nil }
            func hour(_ hour: Int) -> String {
                let style = Date.FormatStyle(locale: locale, calendar: gregorian).hour()
                return (gregorian.date(from: DateComponents(year: 2026, month: 1, day: 1, hour: hour)) ?? start).formatted(style)
            }
            return RecapPage(scene: scene, title: t("clock"), note: t("busiest", ["n": hour(top)]),
                             art: .dial(workoutsByHour.map { $0 > 0 ? Double($0) : nil }, names: (0..<24).map { $0.isMultiple(of: 6) ? hour($0) : "" }))
        case .distances:
            guard distances.count > 1, let most = distances.first?.meters else { return nil }
            return RecapPage(scene: scene, title: t("distances"), art: .rows(distances.prefix(5).map {
                RecapArt.Row(symbol: ($0.sport ?? .walk).symbol, name: t($0.sport.map { "sport." + $0.rawValue } ?? "walkRun"), share: $0.meters / most,
                             value: hides ? nil : length($0.meters).text(1, locale))
            }))
        case .records:
            let unit = MeasurementFormatter()
            unit.locale = locale
            unit.unitStyle = .short
            let pace = records.pace.map {
                Duration.seconds(($0 * (metric ? 1_000 : 1_609.344)).rounded()).formatted(.time(pattern: .minuteSecond).locale(locale))
                    + " /" + unit.string(from: metric ? UnitLength.kilometers : UnitLength.miles)
            }
            func far(_ meters: Double?, short: Bool = false) -> String? { meters.map { length($0, short: short).text(1, locale) } }
            return tiles([
                ("stopwatch.fill", "rec.long", records.seconds.map { Duration.seconds($0).formatted(.units(allowed: [.hours, .minutes], width: .narrow).locale(locale)) }),
                (RecapSport.run.symbol, "rec.run", far(records.run)), ("speedometer", "rec.pace", pace),
                (RecapSport.cycle.symbol, "rec.ride", far(records.ride)),
                ("flame.fill", "rec.energy", records.kilocalories.map { RecapValue(amount: $0, unit: .kilocalories).text(1, locale) }),
                ("bolt.heart.fill", "rec.pulse", records.pulse.map { number($0) }),
                (RecapSport.swim.symbol, "rec.swim", far(records.swim, short: true)), (RecapSport.walk.symbol, "rec.walk", far(records.walk))
            ])
        case .fitness:
            guard let fitnessAverage else { return nil }
            let trend = hasTrend(fitnessByMonth)
            return RecapPage(scene: scene, title: t("fitness"), value: shown(RecapValue(amount: fitnessAverage, digits: 1)), note: trend ? t("monthly") : nil,
                             art: trend ? .months(fitnessByMonth, names: months, floor: true) : .none)
        case .vitals:
            return tiles([
                ("heart.fill", "vit.pulse", metrics[.pulse].map { number($0) }),
                ("figure.walk", "vit.walking", vitals.walkingHeartRate.map { number($0) }),
                ("bolt.heart.fill", "vit.workout", vitals.workoutPulse.map { number($0) }),
                ("waveform.path.ecg", "vit.variability", vitals.variability.map { RecapValue(amount: $0, unit: .milliseconds).text(1, locale) }),
                ("drop.fill", "vit.oxygen", vitals.oxygen.map { RecapValue(amount: $0, unit: .percent).text(1, locale) }),
                ("lungs.fill", "vit.breathing", vitals.breathing.map { number($0, 1) }),
                ("arrow.down.heart.fill", "vit.recovery", metrics[.recovery].map { number($0) }),
                ("thermometer.medium", "vit.temperature", metrics[.wristTemperature].flatMap { measured(isMetric ? $0 : $0 * 1.8 + 32, isMetric ? UnitTemperature.celsius : .fahrenheit, 1) })
            ])
        case .moves:
            return tiles([
                ("figure.walk", "move.walk", speed(.walkingSpeed)),
                ("ruler.fill", "move.step", metrics[.stepLength].flatMap { measured(isMetric ? $0 * 100 : $0 / 0.0254, isMetric ? UnitLength.centimeters : .inches) }),
                (RecapSport.run.symbol, "move.run", speed(.runningSpeed)), ("bolt.fill", "move.runPower", measured(metrics[.runningPower], UnitPower.watts)),
                (RecapSport.cycle.symbol, "move.ride", speed(.cyclingSpeed)), ("bolt.circle.fill", "move.ridePower", measured(metrics[.cyclingPower], UnitPower.watts))
            ])
        case .nights:
            guard let nights else { return nil }
            func time(_ seconds: Double) -> String {
                let minutes = Int((seconds / 60).rounded()) % 1_440
                return (gregorian.date(from: DateComponents(year: 2026, month: 1, day: 1, hour: minutes / 60, minute: minutes % 60)) ?? start)
                    .formatted(Date.FormatStyle(locale: locale, calendar: gregorian).hour().minute())
            }
            return tiles([
                ("moon.zzz.fill", "night.deep", span(nights.deep)), ("sparkles", "night.rem", span(nights.rem)), ("moon.fill", "night.core", span(nights.core)),
                ("trophy.fill", "night.long", span(nights.longest)), ("bed.double.fill", "night.bed", time(nights.bed)), ("sun.max.fill", "night.wake", time(nights.wake))
            ])
        case .weight:
            guard let weight else { return nil }
            let change = hides ? nil : weight.change.flatMap { change in
                let value = mass(change)
                return RecapValue.measure(value.amount, isMetric ? UnitMass.kilograms : .pounds, .number.precision(.fractionLength(1)).sign(strategy: .always(includingZero: false)).locale(locale), locale)
            }
            return RecapPage(scene: scene, title: t("weight"), value: shown(mass(weight.latest)), note: change.map { t("weightChange", ["n": $0]) },
                             art: hasTrend(weight.byMonth) ? .months(weight.byMonth, names: months, floor: true) : .none)
        case .body:
            return tiles([
                ("percent", "body.fat", metrics[.bodyFat].map { RecapValue(amount: $0, digits: 1, unit: .percent).text(1, locale) }),
                ("figure.strengthtraining.traditional", "body.lean", metrics[.leanMass].map { mass($0).text(1, locale) }),
                ("figure.stand", "body.bmi", metrics[.bodyMassIndex].map { number($0, 1) })
            ])
        case .habits:
            func loud(_ metric: RecapMetric) -> String? { metrics[metric].map { number($0) + " dB" } }
            func count(_ metric: RecapMetric) -> String? { metrics[metric].map { number($0) } }
            return tiles([
                ("figure.stand", "hab.stand", metrics[.standMinutes].map { number($0 / 60) }), ("headphones", "hab.headphones", loud(.headphones)),
                ("ear.fill", "hab.surroundings", loud(.surroundings)), ("hands.sparkles.fill", "hab.hands", count(.handwashing)),
                ("mouth.fill", "hab.teeth", count(.toothbrushing)), (RecapSport.swim.symbol, "hab.strokes", count(.strokes)),
                (RecapSport.wheelchair.symbol, "hab.pushes", count(.pushes))
            ])
        case .intake:
            return tiles([
                ("drop.fill", "in.water", metrics[.water].flatMap { measured(isMetric ? $0 : $0 / 3.785_41, isMetric ? UnitVolume.liters : .gallons) }),
                ("fork.knife", "in.food", measured(metrics[.food], UnitEnergy.kilocalories)), ("fish.fill", "in.protein", measured(metrics[.protein], UnitMass.grams)),
                ("cup.and.saucer.fill", "in.caffeine", measured(metrics[.caffeine], UnitMass.milligrams))
            ])
        case .daylight:
            guard let daylightHours, daylightHours >= 10 else { return nil }
            return RecapPage(scene: scene, title: t("daylight"), value: shown(RecapValue(amount: daylightHours)), art: bars(daylightByMonth))
        case .mindful:
            guard let mindfulMinutes, mindfulMinutes >= 10 else { return nil }
            return RecapPage(scene: scene, title: t("mindful"), value: shown(RecapValue(amount: mindfulMinutes)), art: bars(mindfulByMonth))
        case .badges:
            func badge(_ symbol: String, _ key: String, _ count: Int, from least: Int) -> (symbol: String, key: String, value: String?) {
                (symbol, key, count >= least ? number(Double(count)) : nil)
            }
            return tiles([badge("trophy.fill", "b.bigDays", bigDays, from: 1), badge("calendar", "b.workoutDays", workoutDays, from: 1),
                          badge("repeat", "b.workoutWeeks", workoutWeeks, from: 2), badge("checkmark.seal.fill", "b.moveStreak", moveStreak, from: 3)])
        case .rings:
            guard ringDays >= 7, moveClosed + exerciseClosed + standClosed > 0 else { return nil }
            func ring(_ key: String, _ closed: Int) -> RecapArt.Ring {
                RecapArt.Ring(name: t(key), share: Double(closed) / Double(ringDays), value: hides ? nil : number(Double(closed)))
            }
            if hasOnlyMoveRing {
                return RecapPage(scene: scene, title: t("moveRing"), value: shown(RecapValue(amount: Double(moveClosed))), art: .rings([ring("move", moveClosed)]))
            }
            return RecapPage(scene: scene, title: t("rings"), value: shown(RecapValue(amount: Double(ringsClosed))),
                             art: .rings([ring("move", moveClosed), ring("exercise", exerciseClosed), ring("stand", standClosed)]))
        case .workouts:
            guard workoutCount > 0 else { return nil }
            return RecapPage(scene: scene, title: t("workouts"), value: shown(RecapValue(amount: Double(workoutCount))), note: note("hours", workoutSeconds / 3600),
                             art: .months(workoutsByMonth.map { $0 > 0 ? Double($0) : nil }, names: months, floor: false))
        case .sports:
            let top = sports.prefix(5)
            guard top.count > 1, let most = top.first?.count else { return nil }
            return RecapPage(scene: scene, title: t("sports"), art: .rows(top.map {
                RecapArt.Row(symbol: $0.sport.symbol, name: t("sport." + $0.sport.rawValue), share: Double($0.count) / Double(most), value: hides ? nil : number(Double($0.count)))
            }))
        case .energy:
            guard let kilocalories else { return nil }
            return RecapPage(scene: scene, title: t("energy"), value: shown(RecapValue(amount: kilocalories, unit: .kilocalories)), art: bars(energyByMonth))
        case .sleep:
            guard let sleepAverage, sleepNights >= 7 else { return nil }
            return RecapPage(scene: scene, title: t("sleep"), value: shown(RecapValue(amount: sleepAverage, digits: 1)), note: note("nightCount", Double(sleepNights)),
                             art: hasTrend(sleepByMonth) ? .months(sleepByMonth, names: months, floor: true) : .none)
        case .heart:
            guard let heartAverage, heartDays >= 7 else { return nil }
            guard hasTrend(heartByMonth) else { return RecapPage(scene: scene, title: t("heart"), value: shown(RecapValue(amount: heartAverage))) }
            return RecapPage(scene: scene, title: t("heart"), value: shown(RecapValue(amount: heartAverage)), note: t("monthly"),
                             art: .months(heartByMonth, names: months, floor: true))
        case .change:
            let all = [("stepsDay", stepsChange), ("effort", minutesChange), ("workouts", workoutsChange), ("sleepNight", sleepChange)].compactMap { key, change in
                change.map { RecapArt.Pair(name: t(key), now: $0.now, before: $0.before,
                                           change: hides ? nil : $0.ratio.formatted(.percent.precision(.fractionLength(0)).sign(strategy: .always(includingZero: false)).locale(locale))) }
            }
            return all.isEmpty ? nil : RecapPage(scene: scene, title: t("change", ["year": yearText(year - 1)]), art: .pairs(all))
        case .end:
            return RecapPage(scene: scene, title: t("end", ["year": yearText(year)]), note: t(isSample ? "sample" : "made"), art: .year(shares, highlight: 0..<0))
        }
    }

    private var peak: Double { stepsByDay.compactMap { $0 }.max() ?? 1 }
    private var shares: [Double?] {
        let peak = max(peak, 1)
        return stepsByDay.map { $0.map { $0 / peak } }
    }
}

// MARK: - Timing

/// Where each page sits in the clip. Pages overlap while one wipes in.
struct RecapTimeline: Equatable, Sendable {
    let starts: [Double]
    let lengths: [Double]
    let overlap: Double
    static let longest = 90.0
    var duration: Double { (starts.last ?? 0) + (lengths.last ?? 0) }

    init(_ pages: [RecapPage], tempo: Double) {
        let tempo = min(max(tempo, 0.5), 2)
        overlap = 0.7 / tempo
        let full = pages.map { page in
            let base: Double
            switch page.art {
            case .none: base = page.scene == .open ? 3.0 : 3.4
            case .tiles: base = 5.4
            case .rows, .pairs, .rings: base = 4.6
            case .year, .months, .dial, .mountain: base = 4.2
            }
            return base / tempo
        }
        // With every scene on, a full year would run for two minutes: play it faster instead.
        let overlaps = overlap * Double(max(pages.count - 1, 0)), pace = min(1, (Self.longest + overlaps) / max(full.reduce(0, +), 1))
        lengths = full.map { $0 * pace }
        var next = 0.0, starts: [Double] = []
        for length in lengths { starts.append(next); next += length - overlap }
        self.starts = starts
    }

    func index(at time: Double) -> Int { max(0, starts.lastIndex { $0 <= time } ?? 0) }
}

/// Easing curves. Every motion is worked out from the clock, so the same time
/// always gives the same picture.
enum RecapEase {
    static func progress(_ time: Double, from start: Double, over length: Double) -> Double {
        length <= 0 ? (time >= start ? 1 : 0) : min(max((time - start) / length, 0), 1)
    }
    static func out(_ x: Double) -> Double { 1 - pow(1 - x, 4) }
    static func inOut(_ x: Double) -> Double { x < 0.5 ? 4 * x * x * x : 1 - pow(-2 * x + 2, 3) / 2 }
    static func back(_ x: Double) -> Double { x <= 0 ? 0 : x >= 1 ? 1 : 1 + 2.4 * pow(x - 1, 3) + 1.4 * pow(x - 1, 2) }
    /// The same "random" number for the same input, on every device.
    static func noise(_ n: Int) -> Double {
        var x = UInt64(bitPattern: Int64(n)) &+ 0x9E37_79B9_7F4A_7C15
        x = (x ^ (x >> 30)) &* 0xBF58_476D_1CE4_E5B9
        x = (x ^ (x >> 27)) &* 0x94D0_49BB_1331_11EB
        return Double((x ^ (x >> 31)) >> 11) / Double(UInt64(1) << 53)
    }
}
