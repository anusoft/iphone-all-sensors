import SwiftUI

// MARK: - Per-sensor animated backdrop
// Each sensor gets a unique animated backdrop related to its domain.
// Uses simple SwiftUI primitives for fast compilation.

struct SensorBackdrop: View {
    let sensorID: String
    let accent: Color
    let reduceMotion: Bool

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: reduceMotion)) { tl in
            let t = reduceMotion ? 0 : tl.date.timeIntervalSinceReferenceDate
            backdropContent(t)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private func backdropContent(_ t: TimeInterval) -> some View {
        switch sensorID {
        case "01": gps(t)
        case "02": compass(t)
        case "03": accel(t)
        case "04": gyro(t)
        case "05": mag(t)
        case "06": motion(t)
        case "07": alt(t)
        case "08": baro(t)
        case "09": ped(t)
        case "10": activity(t)
        case "11": battery(t)
        case "12": thermal(t)
        case "13": disk(t)
        case "14": mem(t)
        case "15": cpu(t)
        case "16": bt(t)
        case "17": net(t)
        case "18": cam(t)
        case "19": light(t)
        case "20": prox(t)
        case "21": torch(t)
        default:   generic(t)
        }
    }

    // ── GPS: orbital rings ──────────────────────────────────
    func gps(_ t: TimeInterval) -> some View {
        ZStack {
            ForEach(0..<4, id: \.self) { i in
                let r = 70.0 + Double(i) * 40.0
                Circle()
                    .stroke(accent.opacity(0.12), style: StrokeStyle(lineWidth: 1, dash: [6, 8]))
                    .frame(width: r * 2, height: r * 2)
                    .scaleEffect(x: 1, y: 0.5 + Double(i) * 0.08)
                    .rotationEffect(.radians(t * (0.08 + Double(i) * 0.015)))
            }
            Circle().stroke(accent.opacity(0.25), lineWidth: 1.5).frame(width: 40, height: 40)
            Rectangle().fill(accent.opacity(0.15)).frame(width: 36, height: 1)
            Rectangle().fill(accent.opacity(0.15)).frame(width: 1, height: 36)
        }
    }

    // ── Compass: rotating rose ──────────────────────────────
    func compass(_ t: TimeInterval) -> some View {
        ZStack {
            ForEach(0..<36, id: \.self) { i in
                let a = Double(i) * .pi / 18.0 + t * 0.2
                let major = i % 9 == 0
                Rectangle()
                    .fill(major ? accent.opacity(0.4) : .white.opacity(0.1))
                    .frame(width: major ? 2 : 0.8, height: major ? 18 : 10)
                    .offset(y: -90)
                    .rotationEffect(.radians(a))
            }
            Circle().stroke(accent.opacity(0.18), lineWidth: 2).frame(width: 200, height: 200)
            Circle().stroke(accent.opacity(0.08), lineWidth: 1).frame(width: 140, height: 140)
            Circle().fill(accent.opacity(0.2)).frame(width: 30, height: 30).blur(radius: 12)
                .offset(y: -70).rotationEffect(.radians(t * 0.2))
        }
    }

    // ── Accelerometer: waveform ribbons ─────────────────────
    func accel(_ t: TimeInterval) -> some View {
        ZStack {
            SOSpark(accent: accent, amp: 0.6, freq: 1.2, phase: t * 0.6).frame(height: 60).offset(y: -18)
            SOSpark(accent: .cyan, amp: 0.8, freq: 1.6, phase: t * 0.85).frame(height: 60)
            SOSpark(accent: .orange, amp: 1.0, freq: 2.0, phase: t * 1.1).frame(height: 60).offset(y: 18)
            Circle().fill(.white.opacity(0.1)).frame(width: 16, height: 16)
                .offset(x: sin(t * 0.3) * 40, y: cos(t * 0.25) * 20)
        }
    }

    // ── Gyroscope: gimbal rings ─────────────────────────────
    func gyro(_ t: TimeInterval) -> some View {
        ZStack {
            ForEach(0..<3, id: \.self) { i in
                let r = 80.0 + Double(i) * 28.0
                Circle()
                    .trim(from: 0, to: 0.78)
                    .stroke(accent.opacity(0.7 - Double(i) * 0.18),
                            style: StrokeStyle(lineWidth: 3, lineCap: .round))
                    .frame(width: r * 2, height: r * 2)
                    .scaleEffect(x: 1, y: 0.3 + Double(i) * 0.15)
                    .rotationEffect(.degrees(t * (40.0 + Double(i) * 25.0)))
            }
            Circle().fill(accent.opacity(0.12)).frame(width: 44, height: 44)
            Circle().fill(accent.opacity(0.25)).frame(width: 44, height: 44).blur(radius: 8)
        }
    }

    // ── Magnetometer: field particles ───────────────────────
    func mag(_ t: TimeInterval) -> some View {
        ZStack {
            Circle().fill(accent.opacity(0.1 + 0.05 * sin(t * 0.8)))
                .frame(width: 160, height: 160).blur(radius: 30)
            ForEach(0..<8, id: \.self) { i in
                let a = Double(i) * .pi / 4.0 + t * 0.4
                let r = 50.0 + Double(i % 3) * 30.0
                Circle().fill(accent.opacity(0.4)).frame(width: 4, height: 4)
                    .offset(x: cos(a) * r, y: sin(a) * r * 0.55)
            }
            ForEach(0..<6, id: \.self) { i in
                Rectangle().fill(accent.opacity(0.08)).frame(width: 1, height: 120)
                    .offset(y: -60).rotationEffect(.radians(Double(i) * .pi / 3.0 + t * 0.1))
            }
        }
    }

    // ── Device Motion: floating phone ───────────────────────
    func motion(_ t: TimeInterval) -> some View {
        ZStack {
            Rectangle().fill(accent.opacity(0.05)).frame(height: 1).offset(y: 60)
            RoundedRectangle(cornerRadius: 12)
                .stroke(accent.opacity(0.3), lineWidth: 2)
                .frame(width: 70, height: 140)
                .rotationEffect(.degrees(sin(t * 0.4) * 12.0))
                .offset(y: -20)
            RoundedRectangle(cornerRadius: 12)
                .fill(accent.opacity(0.06)).frame(width: 90, height: 160)
                .blur(radius: 14).offset(y: -20)
            Circle().fill(.green.opacity(0.35)).frame(width: 6, height: 6)
                .offset(x: sin(t * 0.4) * 30, y: 20 + cos(t * 0.35) * 20)
        }
    }

    // ── Altimeter: pressure rings ───────────────────────────
    func alt(_ t: TimeInterval) -> some View {
        ZStack {
            ForEach(0..<5, id: \.self) { i in
                let r = 30.0 + Double(i) * 28.0
                let pulse = 0.85 + 0.15 * sin(t * 0.6)
                Circle()
                    .stroke(accent.opacity(0.18 - Double(i) * 0.03),
                            style: StrokeStyle(lineWidth: 1, dash: [3, 4]))
                    .frame(width: r * 2 * pulse, height: r * 2 * pulse)
                    .offset(x: 60)
            }
            Image(systemName: sin(t * 0.3) > 0 ? "arrow.up" : "arrow.down")
                .font(.system(size: 20, weight: .bold))
                .foregroundStyle(accent.opacity(0.35))
                .offset(x: 60, y: sin(t * 0.5) * 20)
        }
    }

    // ── Barometer: storm rings ──────────────────────────────
    func baro(_ t: TimeInterval) -> some View {
        ZStack {
            Circle().fill(.yellow.opacity(0.06 + 0.03 * sin(t * 0.15)))
                .frame(width: 100, height: 100).blur(radius: 20)
            ForEach(0..<6, id: \.self) { i in
                let r = 40.0 + Double(i) * 32.0
                let pulse = 1.0 + 0.08 * sin(t * 0.7 + Double(i) * 0.5)
                Circle()
                    .stroke(accent.opacity(0.22 - Double(i) * 0.03),
                            style: StrokeStyle(lineWidth: 1.5, dash: [4, 6]))
                    .frame(width: r * 2 * pulse, height: r * 2 * pulse)
            }
        }
    }

    // ── Pedometer: step pulses ──────────────────────────────
    func ped(_ t: TimeInterval) -> some View {
        let stepPeriod = 0.6
        let stepPhase = t.truncatingRemainder(dividingBy: stepPeriod) / stepPeriod
        return ZStack {
            ForEach(0..<4, id: \.self) { i in
                let delay = Double(i) * 0.15
                let ringPhase = max(0.0, min(1.0, (stepPhase - delay) / 0.4))
                let r = 20.0 + ringPhase * 120.0
                Circle()
                    .stroke(accent.opacity((1.0 - ringPhase) * 0.3),
                            style: StrokeStyle(lineWidth: 2, lineCap: .round))
                    .frame(width: r * 2, height: r * 2)
            }
            Circle()
                .trim(from: 0.5, to: 0.5 + (t.truncatingRemainder(dividingBy: 12.0) / 12.0) * 0.4)
                .stroke(accent.opacity(0.35), style: StrokeStyle(lineWidth: 4, lineCap: .round))
                .frame(width: 160, height: 160).rotationEffect(.degrees(180))
            if sin(t * .pi / stepPeriod) > 0.7 {
                Circle().fill(accent.opacity(0.6)).frame(width: 12, height: 12)
            }
        }
    }

    // ── Activity: confidence rings ─────────────────────────
    func activity(_ t: TimeInterval) -> some View {
        ZStack {
            ForEach(0..<3, id: \.self) { i in
                let r = 50.0 + Double(i) * 30.0
                Circle()
                    .stroke(accent.opacity(0.12), style: StrokeStyle(lineWidth: 1, dash: [2, 4]))
                    .frame(width: r * 2, height: r * 2)
            }
            ForEach(0..<12, id: \.self) { i in
                let seed = Double(i) * 0.31
                let a = t * 1.2 + seed
                let r = 30.0 + seed * 70.0
                Circle().fill(.green.opacity(0.25)).frame(width: 3, height: 3)
                    .offset(x: cos(a) * r, y: sin(a) * r)
            }
        }
    }

    // ── Battery: liquid cell ────────────────────────────────
    func battery(_ t: TimeInterval) -> some View {
        let fillLevel = 0.5 + 0.3 * sin(t * 0.2)
        return ZStack {
            RoundedRectangle(cornerRadius: 20)
                .stroke(accent.opacity(0.25), lineWidth: 2)
                .frame(width: 100, height: 200)
            Rectangle().fill(accent.opacity(0.18))
                .frame(width: 92, height: 200 * fillLevel)
                .offset(y: 100 * (1 - fillLevel))
                .clipShape(RoundedRectangle(cornerRadius: 18))
            ForEach(0..<10, id: \.self) { i in
                let seed = Double(i) * 0.19
                let py = (100.0 - (t * 30.0 + Double(i) * 12.0).truncatingRemainder(dividingBy: 200.0))
                Circle().fill(accent.opacity(0.35)).frame(width: 3, height: 3)
                    .offset(x: seed * 80 - 40, y: py)
            }
        }
    }

    // ── Thermal: heat gradient ──────────────────────────────
    func thermal(_ t: TimeInterval) -> some View {
        let heatLevel = 0.3 + 0.3 * sin(t * 0.3)
        return ZStack {
            VStack(spacing: 0) {
                Rectangle().fill(.blue.opacity(0.12)).frame(height: 60)
                Rectangle().fill(.orange.opacity(0.08 + heatLevel * 0.15)).frame(height: 60)
                Rectangle().fill(.red.opacity(0.08 + heatLevel * 0.25)).frame(height: 60)
            }
            ForEach(0..<12, id: \.self) { i in
                Rectangle().fill(.white.opacity(0.05)).frame(width: 1, height: 160)
                    .offset(x: Double(i) * 30 - 165)
            }
            if heatLevel > 0.5 && sin(t * 4) > 0.5 {
                Circle().fill(.red.opacity(0.2)).frame(width: 80, height: 80).blur(radius: 10)
                    .offset(y: 60)
            }
        }
    }

    // ── Disk: sector wheel ──────────────────────────────────
    func disk(_ t: TimeInterval) -> some View {
        ZStack {
            Circle().stroke(accent.opacity(0.18), lineWidth: 2).frame(width: 200, height: 200)
            Circle().fill(accent.opacity(0.03)).frame(width: 200, height: 200)
            Circle().fill(.black.opacity(0.35)).frame(width: 16, height: 16)
            Circle().stroke(accent.opacity(0.25), lineWidth: 1).frame(width: 16, height: 16)
            Rectangle().fill(.white.opacity(0.2)).frame(width: 1.5, height: 80)
                .offset(y: -40).rotationEffect(.degrees(t * 40))
            Circle().fill(accent.opacity(0.5)).frame(width: 6, height: 6)
                .offset(y: -80).rotationEffect(.degrees(t * 40))
            ForEach(0..<3, id: \.self) { i in
                let r = 40.0 + Double(i) * 30.0
                Circle()
                    .stroke(.white.opacity(0.05), style: StrokeStyle(lineWidth: 0.5, dash: [2, 6]))
                    .frame(width: r * 2, height: r * 2)
            }
        }
    }

    // ── Memory: RAM bars ────────────────────────────────────
    func mem(_ t: TimeInterval) -> some View {
        ZStack {
            VStack(spacing: 6) {
                ForEach(0..<20, id: \.self) { _ in
                    Rectangle().fill(.white.opacity(0.025)).frame(height: 1)
                }
            }
            HStack(alignment: .bottom, spacing: 4) {
                ForEach(0..<16, id: \.self) { i in
                    let pressure = 0.3 + 0.4 * abs(sin(t * 0.4 + Double(i) * 0.3))
                    let color: Color = i < 6 ? accent : i < 10 ? .orange : .gray
                    Rectangle().fill(color.opacity(0.35))
                        .frame(width: 16, height: 120 * pressure)
                }
            }.frame(height: 120, alignment: .bottom)
        }
    }

    // ── Processor: core grid ────────────────────────────────
    func cpu(_ t: TimeInterval) -> some View {
        ZStack {
            VStack(spacing: 20) {
                ForEach(0..<3, id: \.self) { r in
                    HStack(spacing: 20) {
                        ForEach(0..<4, id: \.self) { c in
                            let load = 0.3 + 0.5 * abs(sin(t * 0.7 + Double(r * 4 + c) * 0.4))
                            let coreR = 16.0 + load * 10.0
                            Circle().fill(accent.opacity(0.08 + load * 0.18))
                                .frame(width: coreR * 2, height: coreR * 2)
                                .overlay(Circle().stroke(accent.opacity(0.3), lineWidth: 1))
                        }
                    }
                }
            }
            ForEach(0..<6, id: \.self) { i in
                Rectangle().fill(accent.opacity(0.1)).frame(width: 60, height: 0.8)
                    .offset(x: Double(i % 2) * 40 - 20, y: Double(i / 2) * 40 - 40)
            }
        }
    }

    // ── Bluetooth: radar sweep ──────────────────────────────
    func bt(_ t: TimeInterval) -> some View {
        ZStack {
            ForEach(0..<4, id: \.self) { i in
                let r = 40.0 + Double(i) * 35.0
                Circle()
                    .stroke(accent.opacity(0.12), style: StrokeStyle(lineWidth: 1, dash: [3, 5]))
                    .frame(width: r * 2, height: r * 2)
            }
            Rectangle().fill(accent.opacity(0.35)).frame(width: 1.5, height: 160)
                .offset(y: -80).rotationEffect(.degrees(t * 90))
            ForEach(0..<6, id: \.self) { i in
                let seed = Double(i) * 0.17
                let a = seed * .pi * 2.0 + t * 0.05
                let r = 30.0 + seed * 100.0
                Circle().fill(accent.opacity(0.4)).frame(width: 4, height: 4)
                    .offset(x: cos(a) * r, y: sin(a) * r)
            }
        }
    }

    // ── Network: city skyline ───────────────────────────────
    func net(_ t: TimeInterval) -> some View {
        ZStack {
            HStack(alignment: .bottom, spacing: 4) {
                netBar(0); netBar(1); netBar(2); netBar(3)
                netBar(4); netBar(5); netBar(6); netBar(7)
            }.offset(y: 40)
            netDot(0, t); netDot(1, t); netDot(2, t); netDot(3, t)
            netDot(4, t); netDot(5, t); netDot(6, t); netDot(7, t)
        }
    }
    func netBar(_ i: Int) -> some View {
        let h = 40.0 + Double((i * 7 + 3) % 13) * 8.0
        return Rectangle().fill(accent.opacity(0.06))
            .frame(width: 36, height: h)
            .overlay(Rectangle().stroke(accent.opacity(0.12), lineWidth: 0.8))
    }
    func netDot(_ i: Int, _ t: TimeInterval) -> some View {
        let progress = (t * (0.8 + Double(i) * 0.05) + Double(i) * 0.3).truncatingRemainder(dividingBy: 1.0)
        return Circle().fill(accent.opacity(0.4)).frame(width: 4, height: 4)
            .offset(x: Double(i) * 40 - 140 + progress * 80,
                    y: -20 - sin(progress * .pi) * 20)
    }

    // ── Camera: lens aperture ───────────────────────────────
    func cam(_ t: TimeInterval) -> some View {
        let apertureOpen = 0.5 + 0.4 * sin(t * 0.3)
        return ZStack {
            Circle().stroke(.white.opacity(0.1), lineWidth: 2).frame(width: 180, height: 180)
            ForEach(0..<7, id: \.self) { i in
                let a = Double(i) * 2.0 * .pi / 7.0 + t * 0.1
                Rectangle().fill(accent.opacity(0.04)).frame(width: 2, height: 50)
                    .offset(y: -25).rotationEffect(.radians(a))
            }
            Rectangle().fill(.white.opacity(0.05)).frame(width: 120, height: 0.5)
            Rectangle().fill(.white.opacity(0.05)).frame(width: 0.5, height: 80)
        }
    }

    // ── Light: lux gradient ─────────────────────────────────
    func light(_ t: TimeInterval) -> some View {
        let luxLevel = 0.3 + 0.5 * abs(sin(t * 0.25))
        return ZStack {
            Circle().fill(accent.opacity(luxLevel * 0.2))
                .frame(width: 200 * luxLevel, height: 200 * luxLevel).blur(radius: 40)
            ForEach(0..<5, id: \.self) { i in
                let r = 30.0 + Double(i) * 35.0
                Circle()
                    .stroke(accent.opacity(luxLevel * (0.2 - Double(i) * 0.03)),
                            style: StrokeStyle(lineWidth: 1, dash: [2, 3]))
                    .frame(width: r * 2, height: r * 2)
            }
            ForEach(0..<12, id: \.self) { i in
                let a = Double(i) * .pi / 6.0
                Rectangle().fill(accent.opacity(luxLevel * 0.08))
                    .frame(width: 0.8, height: 60 + luxLevel * 80)
                    .offset(y: -(30 + luxLevel * 40)).rotationEffect(.radians(a))
            }
        }
    }

    // ── Proximity: ripple surface ───────────────────────────
    func prox(_ t: TimeInterval) -> some View {
        let objectNear = sin(t * 0.4) > 0.3
        let rippleCount = objectNear ? 6 : 2
        return ZStack {
            ForEach(0..<rippleCount, id: \.self) { i in
                let delay = Double(i) * 0.2
                let ripplePhase = (t * 1.5 + delay).truncatingRemainder(dividingBy: 1.0)
                let r = 10.0 + ripplePhase * 140.0
                Circle()
                    .stroke(accent.opacity((1.0 - ripplePhase) * (objectNear ? 0.25 : 0.08)),
                            style: StrokeStyle(lineWidth: 1.5, lineCap: .round))
                    .frame(width: r * 2, height: r * 2)
            }
            Circle().fill(accent.opacity(objectNear ? 0.18 : 0.03))
                .frame(width: 60, height: 60).blur(radius: 15)
        }
    }

    // ── Torch: lighthouse beam ──────────────────────────────
    func torch(_ t: TimeInterval) -> some View {
        ZStack {
            Rectangle().fill(accent.opacity(0.06)).frame(width: 40, height: 300)
                .offset(y: -150).rotationEffect(.degrees(t * 45), anchor: .bottom)
            Rectangle().fill(accent.opacity(0.2)).frame(width: 3, height: 280)
                .offset(y: -140).rotationEffect(.degrees(t * 45), anchor: .bottom)
            Circle().fill(accent.opacity(0.25)).frame(width: 40, height: 40).blur(radius: 10)
            Circle().fill(.white.opacity(0.4)).frame(width: 12, height: 12)
            let intensity = 0.5 + 0.5 * sin(t * 0.5)
            if intensity > 0.8 && sin(t * 6) > 0.5 {
                Circle().fill(.red.opacity(0.35)).frame(width: 24, height: 24)
            }
        }
    }

    // ── Generic fallback ────────────────────────────────────
    func generic(_ t: TimeInterval) -> some View {
        ZStack {
            Circle().fill(accent.opacity(0.06 + 0.03 * sin(t * 0.5)))
                .frame(width: 120, height: 120).blur(radius: 30)
            ForEach(0..<15, id: \.self) { i in
                let seed = Double(i) * 0.13
                Circle().fill(accent.opacity(0.12)).frame(width: 2, height: 2)
                    .offset(x: sin(t * 0.2 + seed) * 80, y: cos(t * 0.18 + seed) * 60)
            }
        }
    }
}
