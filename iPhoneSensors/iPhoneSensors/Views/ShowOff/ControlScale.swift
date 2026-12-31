import Foundation
import simd

/// How far one unit of device input reaches in the simulation.
enum ScaleChoice: Int, CaseIterable, Identifiable {
    case auto = 0, x1 = 1, x10 = 10, x100 = 100, x1000 = 1000

    var id: Int { rawValue }
    var title: String { self == .auto ? L("Auto") : ControlScale.label(Float(rawValue)) }
}

/// Converts raw sensor readings to SI and applies one multiplier, so the same
/// hand movement can drive a phone-sized object 1:1 or something far larger.
///
/// - Accelerometer: gravity-free g becomes m/s², then `push` times that.
/// - Touch: finger travel on glass becomes metres, then `touch` times that.
/// - Mass never changes how far a push reaches. It only adds response lag,
///   which keeps an electron and the Sun equally controllable.
struct ControlScale: Equatable {
    static let gravity: Float = 9.80665
    /// Readings below this are treated as a still hand.
    static let quiet: Float = 0.04
    /// A comfortable one-handed push and a comfortable thumb drag.
    static let handSpeed: Float = 6
    static let thumbReach: Float = 0.03
    static let deviceMass = 0.2

    let push: Float
    let touch: Float
    let lag: Float
    let automatic: Bool

    init(push: Float, touch: Float, lag: Float = 0, automatic: Bool = false) {
        self.push = push
        self.touch = touch
        self.lag = lag
        self.automatic = automatic
    }

    /// Nearest of ×1, ×10, ×100 and ×1000.
    static func decade(_ ratio: Float) -> Float {
        guard ratio.isFinite, ratio > 0 else { return 1 }
        return pow(10, min(3, max(0, log10(ratio).rounded())))
    }

    /// Heavier objects answer later. Anything up to the device's own mass
    /// answers at once, and the lag stops growing past 10¹² device masses.
    static func lag(mass: Double?) -> Float {
        guard let mass, mass.isFinite, mass > deviceMass else { return 0 }
        return 0.03 * Float(min(12, log10(mass / deviceMass)))
    }

    /// Gravity-free acceleration in g to scaled m/s². Each axis is gated, not
    /// offset, so a real push keeps its full size.
    func acceleration(_ g: SIMD3<Float>) -> SIMD3<Float> {
        var out = SIMD3<Float>.zero
        for i in 0..<3 where g[i].isFinite && abs(g[i]) > Self.quiet {
            out[i] = min(2, max(-2, g[i])) * Self.gravity * push
        }
        return out
    }

    func acceleration(_ g: Float) -> Float { acceleration([0, 0, g]).z }

    /// Finger travel in points to scaled metres. Point density is nominal
    /// (163 per inch on iPhone, 132 on iPad), so treat the result as approximate.
    func travel(points: Float, pad: Bool) -> Float {
        guard points.isFinite else { return 0 }
        return points * 0.0254 / (pad ? 132 : 163) * touch
    }

    /// Force that would give `mass` this acceleration, in newtons.
    static func force(mass: Double?, acceleration: Float) -> Double? {
        guard let mass, mass > 0, acceleration.isFinite else { return nil }
        return mass * Double(abs(acceleration))
    }

    static func label(_ multiplier: Float) -> String {
        "×" + (multiplier >= 1000 ? "1,000" : String(format: "%.0f", multiplier))
    }

    static func label(newtons: Double) -> String {
        guard newtons.isFinite else { return "—" }
        if newtons >= 1e12 || (newtons > 0 && newtons < 1e-6) { return String(format: "%.1e N", newtons) }
        for (size, unit) in [(1e9, L("GN")), (1e6, L("MN")), (1e3, "kN"), (1.0, "N"), (1e-3, "mN")] where newtons >= size {
            return String(format: "%.3g %@", newtons / size, unit)
        }
        return String(format: "%.3g µN", newtons * 1e6)
    }

    var summary: String { L("Push \(Self.label(push)) · Drag \(Self.label(touch))") }
}

extension ControlScale {
    init(ride: Ride, choice: ScaleChoice) {
        let lag = Self.lag(mass: ride.referenceMass)
        if choice != .auto {
            self.init(push: Float(choice.rawValue), touch: Float(choice.rawValue), lag: lag)
        } else if ride.mirrorsDevice {
            self.init(push: 1, touch: 1, lag: lag, automatic: true)
        } else {
            self.init(push: Self.decade(ride.topSpeed / Self.handSpeed),
                      touch: Self.decade(ride.lane / Self.thumbReach), lag: lag, automatic: true)
        }
    }

    /// Solar Flight is a model in scene units, flown at ×10 unless chosen otherwise.
    static func flight(_ choice: ScaleChoice) -> ControlScale {
        let value: Float = choice == .auto ? 10 : Float(choice.rawValue)
        return ControlScale(push: value, touch: value, automatic: choice == .auto)
    }

    /// Faster scales get a higher ceiling so the multiplier stays meaningful.
    var flightLimit: Float { push >= 1000 ? 60 : push >= 100 ? 30 : 12 }
}
