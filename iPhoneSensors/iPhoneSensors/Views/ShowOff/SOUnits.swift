import Foundation
import Observation

// MARK: - One unit system for every Show-Off and AR readout
//
// A tap on a Show-Off or AR screen moves every readout to the next system at
// once. Sensors keep reporting in their native units; only the displayed text is
// converted, so geometry (needle angles, bar heights) never depends on the choice.

enum SOUnitSystem: Int, CaseIterable {
    case metric, imperial, science

    var next: SOUnitSystem { SOUnitSystem(rawValue: (rawValue + 1) % Self.allCases.count) ?? .metric }

    /// Localization key of the system's name.
    var titleKey: String {
        switch self {
        case .metric: "showoff.units.metric"
        case .imperial: "showoff.units.imperial"
        case .science: "showoff.units.science"
        }
    }
}

/// One displayed unit: `shown = value × factor + offset`.
struct SOUnit: Equatable {
    let symbol: String
    let factor: Double
    var offset: Double = 0
    /// Decimal places added to (or removed from) what the caller asked for in the
    /// metric unit, so each unit keeps a comparable resolution.
    var digits: Int = 0

    func convert(_ value: Double) -> Double { value * factor + offset }
    /// A difference or an accuracy: scaled, never offset.
    func convert(delta value: Double) -> Double { value * factor }
}

/// A physical quantity. The comment on each case is the unit values are passed in.
enum SOQuantity: CaseIterable {
    case speed          // m/s
    case climb          // m/s — vertical speed
    case length         // m — altitude, accuracy, height
    case distance       // m — travelled distance
    case pressure       // kPa
    case temperature    // °C
    case acceleration   // g
    case rotation       // rad/s
    case angle          // degrees — attitude angles; headings stay in degrees
    case field          // µT
    case illuminance    // lux
    case data           // bytes
    case bitrate        // Mbit/s

    func unit(in system: SOUnitSystem) -> SOUnit {
        switch (self, system) {
        case (.speed, .metric): SOUnit(symbol: "km/h", factor: 3.6)
        case (.speed, .imperial): SOUnit(symbol: "mph", factor: 2.2369362921)
        case (.speed, .science): SOUnit(symbol: "m/s", factor: 1, digits: 1)

        // Vertical speed keeps the units a variometer shows.
        case (.climb, .metric): SOUnit(symbol: "m/s", factor: 1)
        case (.climb, .imperial): SOUnit(symbol: "ft/min", factor: 196.8503937, digits: -1)
        case (.climb, .science): SOUnit(symbol: "m/s", factor: 1, digits: 1)

        case (.length, .imperial): SOUnit(symbol: "ft", factor: 3.280839895)
        case (.length, _): SOUnit(symbol: "m", factor: 1)

        case (.distance, .metric): SOUnit(symbol: "km", factor: 0.001)
        case (.distance, .imperial): SOUnit(symbol: "mi", factor: 1 / 1609.344)
        case (.distance, .science): SOUnit(symbol: "m", factor: 1, digits: -2)

        case (.pressure, .metric): SOUnit(symbol: "hPa", factor: 10)
        case (.pressure, .imperial): SOUnit(symbol: "inHg", factor: 0.2952998, digits: 1)
        case (.pressure, .science): SOUnit(symbol: "kPa", factor: 1, digits: 1)

        case (.temperature, .metric): SOUnit(symbol: "°C", factor: 1)
        case (.temperature, .imperial): SOUnit(symbol: "°F", factor: 1.8, offset: 32)
        case (.temperature, .science): SOUnit(symbol: "K", factor: 1, offset: 273.15)

        case (.acceleration, .metric): SOUnit(symbol: "g", factor: 1)
        case (.acceleration, .imperial): SOUnit(symbol: "ft/s²", factor: 32.17404856, digits: -1)
        case (.acceleration, .science): SOUnit(symbol: "m/s²", factor: 9.80665, digits: -1)

        case (.rotation, .metric): SOUnit(symbol: "°/s", factor: 180 / .pi)
        case (.rotation, .imperial): SOUnit(symbol: "rpm", factor: 30 / .pi, digits: 1)
        case (.rotation, .science): SOUnit(symbol: "rad/s", factor: 1, digits: 2)

        case (.angle, .science): SOUnit(symbol: "rad", factor: .pi / 180, digits: 2)
        case (.angle, _): SOUnit(symbol: "°", factor: 1)

        case (.field, .metric): SOUnit(symbol: "μT", factor: 1)
        case (.field, .imperial): SOUnit(symbol: "mG", factor: 10, digits: -1)
        case (.field, .science): SOUnit(symbol: "nT", factor: 1000, digits: -3)

        case (.illuminance, .imperial): SOUnit(symbol: "fc", factor: 0.09290304, digits: 1)
        case (.illuminance, _): SOUnit(symbol: "lux", factor: 1)

        case (.data, .metric): SOUnit(symbol: "GB", factor: 1e-9)
        case (.data, .imperial): SOUnit(symbol: "MB", factor: 1e-6, digits: -3)
        case (.data, .science): SOUnit(symbol: "GiB", factor: 1 / 1_073_741_824)

        // 8 Mbit = 1 MB = 10⁶ / 2²⁰ MiB. No imperial unit exists; bytes stand in.
        case (.bitrate, .metric): SOUnit(symbol: "Mbps", factor: 1)
        case (.bitrate, .imperial): SOUnit(symbol: "MB/s", factor: 0.125)
        case (.bitrate, .science): SOUnit(symbol: "MiB/s", factor: 0.125 * 1_000_000 / 1_048_576)
        }
    }
}

/// The unit system in use. Views that format through `SOU` re-render when it changes.
@Observable
final class SOUnits {
    static let shared = SOUnits()
    static let storageKey = "so.units.system"

    var system: SOUnitSystem {
        didSet {
            guard system != oldValue else { return }
            defaults.set(system.rawValue, forKey: Self.storageKey)
        }
    }

    @ObservationIgnored private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        system = SOUnitSystem(rawValue: defaults.integer(forKey: Self.storageKey)) ?? .metric
    }

    func cycle() { system = system.next }
}

/// Formatting for display. `digits` is the number of decimals wanted in the
/// metric unit; other units adjust it to keep a similar resolution.
enum SOU {
    static let missing = "—"

    static var system: SOUnitSystem { SOUnits.shared.system }

    static func unit(_ quantity: SOQuantity, in system: SOUnitSystem = system) -> SOUnit {
        quantity.unit(in: system)
    }

    static func symbol(_ quantity: SOQuantity, in system: SOUnitSystem = system) -> String {
        quantity.unit(in: system).symbol
    }

    /// The converted number, without a symbol.
    static func converted(_ value: Double, _ quantity: SOQuantity, delta: Bool = false,
                          in system: SOUnitSystem = system) -> Double {
        let unit = quantity.unit(in: system)
        return delta ? unit.convert(delta: value) : unit.convert(value)
    }

    /// A round step for a scale in the unit in use. `step` is the metric step in
    /// the quantity's passed-in unit; the result is in the unit in use and is 1, 2
    /// or 5 times a power of ten (5 m is 20 ft, 5 km/h is 2 mph).
    static func step(_ step: Double, _ quantity: SOQuantity, in system: SOUnitSystem = system) -> Double {
        let raw = abs(quantity.unit(in: system).convert(delta: step))
        guard raw.isFinite, raw > 0 else { return 1 }
        let magnitude = pow(10, floor(log10(raw)))
        let leading = raw / magnitude
        // Nearest of 1, 2, 5, 10 on a log scale.
        let nice: Double = leading < 1.42 ? 1 : leading < 3.17 ? 2 : leading < 7.08 ? 5 : 10
        return nice * magnitude
    }

    /// A scale label in the unit in use: whole numbers unless the step is below 1.
    static func tick(_ shown: Double, step: Double, signed: Bool = false) -> String {
        let places = step >= 1 ? 0 : Int(ceil(-log10(step)))
        let rounded = (shown / step).rounded() * step
        return String(format: signed ? "%+.\(places)f" : "%.\(places)f", rounded == 0 ? 0 : rounded)
    }

    /// The number alone, e.g. "12.3".
    static func value(_ value: Double?, _ quantity: SOQuantity, digits: Int = 1, signed: Bool = false,
                      delta: Bool = false, in system: SOUnitSystem = system) -> String {
        guard let value, value.isFinite else { return missing }
        let unit = quantity.unit(in: system)
        let places = max(0, digits + unit.digits)
        let shown = delta ? unit.convert(delta: value) : unit.convert(value)
        return String(format: signed ? "%+.\(places)f" : "%.\(places)f", shown)
    }

    /// Number and symbol, e.g. "12.3 m" or "21.5°C".
    static func text(_ value: Double?, _ quantity: SOQuantity, digits: Int = 1, signed: Bool = false,
                     delta: Bool = false, in system: SOUnitSystem = system) -> String {
        guard let value, value.isFinite else { return missing }
        let symbol = quantity.unit(in: system).symbol
        let number = self.value(value, quantity, digits: digits, signed: signed, delta: delta, in: system)
        return ScreenText.value(symbol.hasPrefix("°") ? number + symbol : number + " " + symbol)
    }

    /// "12.3 m" with a leading "±".
    static func accuracy(_ value: Double?, _ quantity: SOQuantity, digits: Int = 1,
                         in system: SOUnitSystem = system) -> String {
        guard let value, value.isFinite, value >= 0 else { return missing }
        return ScreenText.value("±" + text(value, quantity, digits: digits, delta: true, in: system))
    }

    /// Storage and memory sizes. There is no imperial byte, so megabytes stand in
    /// for it: decimal GB/MB, then MB only, then binary GiB/MiB. `binary` keeps
    /// the 1024-based "GB" iOS uses for memory in the first two systems.
    static func bytes(_ bytes: Double?, binary: Bool = false, in system: SOUnitSystem = system) -> String {
        guard let bytes, bytes.isFinite else { return missing }
        switch system {
        case .science:
            let value = abs(bytes)
            if value >= 1_073_741_824 { return String(format: "%.2f GiB", bytes / 1_073_741_824) }
            if value >= 1_048_576 { return String(format: "%.0f MiB", bytes / 1_048_576) }
            return String(format: "%.0f KiB", bytes / 1024)
        case .imperial:
            // Whole megabytes: the long form has to fit a third of a ticker bar.
            let mega = binary ? 1_048_576.0 : 1_000_000.0
            if abs(bytes) >= mega {
                return (bytes / mega).formatted(.number.precision(.fractionLength(0))) + " MB"
            }
            return (bytes / (binary ? 1024 : 1000)).formatted(.number.precision(.fractionLength(0))) + " kB"
        case .metric:
            let formatter = ByteCountFormatter()
            formatter.countStyle = binary ? .memory : .file
            return formatter.string(fromByteCount: Int64(bytes))
        }
    }

    /// Byte counts as the system reports them: `UInt64` for memory, `Int64` for
    /// storage. Converting here keeps call sites away from `.map(Double.init)`,
    /// which for a `UInt64` resolves to `Double(bitPattern:)` and turns gigabytes
    /// into a number close to zero.
    static func bytes<Count: BinaryInteger>(_ bytes: Count?, binary: Bool = false,
                                            in system: SOUnitSystem = system) -> String {
        Self.bytes(bytes.map { Double($0) }, binary: binary, in: system)
    }

    static func sample(_ system: SOUnitSystem) -> String {
        [SOQuantity.speed, .length, .pressure, .temperature]
            .map { $0.unit(in: system).symbol }
            .joined(separator: " · ")
    }
}
