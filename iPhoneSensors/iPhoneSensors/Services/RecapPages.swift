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
    case open, steps, distance, best, streak, rings, workouts, sports, energy, sleep, heart, change, end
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
        value.scenes += RecapScene.allCases.filter { !value.scenes.contains($0) }
        return value
    }
    func save(in defaults: UserDefaults = .standard) {
        if let data = try? JSONEncoder().encode(self) { defaults.set(data, forKey: Self.key) }
    }
}

struct RecapValue: Equatable, Sendable {
    enum Unit: Equatable, Sendable { case none, kilometers, miles, kilocalories }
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
        case .kilocalories: return Self.measure(shown, UnitEnergy.kilocalories, number, locale)
        }
    }

    private static func measure<U: Dimension>(_ value: Double, _ unit: U, _ number: FloatingPointFormatStyle<Double>, _ locale: Locale) -> String {
        Measurement(value: value, unit: unit)
            .formatted(.measurement(width: .abbreviated, usage: .asProvided, numberFormatStyle: number).locale(locale))
    }
}

enum RecapArt: Equatable, Sendable {
    struct Row: Equatable, Sendable { let symbol: String, name: String, share: Double, value: String? }
    struct Pair: Equatable, Sendable { let name: String, now: Double, before: Double, change: String? }
    struct Ring: Equatable, Sendable { let name: String, share: Double, value: String? }
    case none
    /// One mark a day, 0...1, nil where nothing was recorded.
    case year([Double?], highlight: Range<Int>)
    /// Twelve values and the name of each month. `floor` lifts the axis for
    /// values such as heart rate, where the change matters and not the zero.
    case months([Double?], names: [String], floor: Bool)
    case rings([Ring])
    case rows([Row])
    case pairs([Pair])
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
        let language = settings.appLanguage, locale = RecapText.locale(language), hides = settings.hidesNumbers
        func t(_ key: String, _ values: [String: String] = [:]) -> String { RecapText.t(key, language, values) }
        func number(_ value: Double, _ digits: Int = 0) -> String { RecapValue(amount: value, digits: digits).text(1, locale) }
        func note(_ key: String, _ value: Double, _ digits: Int = 0) -> String? { hides ? nil : t(key, ["n": number(value, digits)]) }
        func shown(_ value: RecapValue) -> RecapValue? { hides ? nil : value }
        var gregorian = Calendar(identifier: .gregorian)
        gregorian.locale = locale
        // Thai has no one-letter month names: twelve abbreviations do not fit.
        let short = gregorian.veryShortStandaloneMonthSymbols
        let months = short.contains { $0.count > 3 } ? (1...12).map { number(Double($0)) } : short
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
                             note: meters >= Self.marathonMeters ? note("marathons", meters / Self.marathonMeters, 1) : nil)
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
            let top = sports.prefix(4)
            guard top.count > 1, let most = top.first?.count else { return nil }
            return RecapPage(scene: scene, title: t("sports"), art: .rows(top.map {
                RecapArt.Row(symbol: $0.sport.symbol, name: t("sport." + $0.sport.rawValue), share: Double($0.count) / Double(most), value: hides ? nil : number(Double($0.count)))
            }))
        case .energy:
            guard let kilocalories else { return nil }
            return RecapPage(scene: scene, title: t("energy"), value: shown(RecapValue(amount: kilocalories, unit: .kilocalories)))
        case .sleep:
            guard let sleepAverage, sleepNights >= 7 else { return nil }
            return RecapPage(scene: scene, title: t("sleep"), value: shown(RecapValue(amount: sleepAverage, digits: 1)), note: note("nights", Double(sleepNights)),
                             art: hasTrend(sleepByMonth) ? .months(sleepByMonth, names: months, floor: true) : .none)
        case .heart:
            guard let heartAverage, heartDays >= 7 else { return nil }
            guard hasTrend(heartByMonth) else { return RecapPage(scene: scene, title: t("heart"), value: shown(RecapValue(amount: heartAverage))) }
            return RecapPage(scene: scene, title: t("heart"), value: shown(RecapValue(amount: heartAverage)), note: t("monthly"),
                             art: .months(heartByMonth, names: months, floor: true))
        case .change:
            let all = [("stepsDay", stepsChange), ("workouts", workoutsChange), ("sleepNight", sleepChange)].compactMap { key, change in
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
    var duration: Double { (starts.last ?? 0) + (lengths.last ?? 0) }

    init(_ pages: [RecapPage], tempo: Double) {
        let tempo = min(max(tempo, 0.5), 2)
        overlap = 0.7 / tempo
        lengths = pages.map { page in
            let base: Double
            switch page.art {
            case .none: base = page.scene == .open ? 3.0 : 3.4
            case .rows, .pairs, .rings: base = 4.6
            case .year, .months: base = 4.2
            }
            return base / tempo
        }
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
