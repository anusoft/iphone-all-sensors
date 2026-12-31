// AR Sensor Suite — additional cockpit displays (owned by the AR work package).
//
// Displays 04–10 of `ARDisplayRegistry` (see ARSensorSuite.swift for the registry,
// shared readout, HUD primitives and the bottom instrument strip):
//   04 Warp Helm · 05 Orbital Nav Ring · 06 Fighter Targeting · 07 Magnetic Sonar
//   08 Lander Descent · 09 Exosuit Systems · 10 Deep-Space Astrogation
//
// Every number is a live sensor value or an explicitly-labelled derivation (e.g.
// "WARP*" is a log scale of GPS speed, sun/moon positions are computed from the
// clock + GPS fix with low-precision ephemerides). Decorative motion uses
// `ctx.anim`, which is frozen when Reduce Motion is on.

import SwiftUI
import UIKit

// MARK: - Small shared helpers for the new displays

private func arHash(_ i: Int, _ salt: Double) -> Double {
    let v = sin(Double(i) * 12.9898 + salt * 78.233) * 43758.5453
    return v - floor(v)
}

private struct ARWarningGlyph: View {
    var text: String
    var color: Color = ARTheme.red
    var anim: Double
    var s: CGFloat

    var body: some View {
        let blink = anim == 0 ? 1 : (0.55 + 0.45 * (sin(anim * 8) > 0 ? 1 : 0))
        HStack(spacing: 4) {
            Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 10 * s, weight: .bold))
            Text(text).font(ARTheme.mono(10 * s, .heavy)).tracking(ScreenText.spacing(1.5))
        }
        .foregroundStyle(color)
        .padding(.horizontal, 8).padding(.vertical, 3)
        .background(color.opacity(0.14), in: RoundedRectangle(cornerRadius: 4))
        .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(color, lineWidth: 1))
        .shadow(color: color.opacity(0.7), radius: 6)
        .opacity(blink)
        .accessibilityLabel(L("Warning: \(text)"))
        .soReactive()
    }
}

private func rows<T>(_ items: [T], _ n: Int) -> [[T]] {
    stride(from: 0, to: items.count, by: n).map { Array(items[$0..<min($0 + n, items.count)]) }
}

private struct ARDatumGrid: View {
    let items: [ARDatum]
    var columns: Int
    var accent: Color
    var s: CGFloat

    var body: some View {
        let grid = rows(items, columns)
        VStack(spacing: 6 * s) {
            ForEach(grid.indices, id: \.self) { i in
                HStack(spacing: 6 * s) {
                    ForEach(grid[i]) { d in
                        ARDataCell(label: d.label, value: d.value, tint: d.tint, accent: accent, s: s)
                    }
                }
            }
        }
    }
}

// MARK: - 04 · Warp Helm (star-field parallax driven by attitude + heading)

struct ARWarpHelmDisplay: View {
    let ctx: ARContext

    var body: some View {
        let r = ctx.r, s = ctx.s
        let yawRef = r.headingValid ? r.heading : ARReadout.wrap360(-r.attYaw)
        let warp = r.speedValid ? log10(1 + r.speedKmh) * 3 : 0
        let drift: Double? = (r.courseValid && r.headingValid && r.speed > 0.5)
            ? ARReadout.angleDiff(r.course, r.heading) : nil
        // `turnRate` is °/s; SOU takes rad/s.
        let turn = SOU.text(r.turnRate * Double.pi / 180, .rotation, digits: 0, signed: true)
        VStack(spacing: 8 * s) {
            ARStatusRow(ctx: ctx, trailing: L("HELM"))
            ARSectionTitle(title: L("WARP HELM"),
                           trailing: r.headingValid ? L("NAV LOCK · ") + (r.isTrueHeading ? L("TRUE") : L("MAG")) : L("NAV · YAW REF"),
                           accent: ctx.accent, s: s)

            ZStack {
                ARStarfield(yaw: yawRef, pitch: r.pitch, roll: r.roll,
                            warp: warp, anim: ctx.anim, accent: ctx.accent)
                ARHelmReticle(drift: drift, roll: r.roll, accent: ctx.accent, anim: ctx.anim)
                VStack {
                    HStack {
                        Text(L("ELEV \(SOU.text(r.pitch, .angle, signed: true))"))
                            .font(ARTheme.mono(10 * s)).foregroundStyle(ARTheme.textSoft)
                            .soReadout(0.6)
                        Spacer()
                        Text(L("BANK \(SOU.text(r.roll, .angle, signed: true))"))
                            .font(ARTheme.mono(10 * s)).foregroundStyle(ARTheme.textSoft)
                            .soReadout(0.6)
                    }
                    Spacer()
                    HStack {
                        Text(warp > 0 ? LF("WARP* %.2f", warp) : L("WARP* 0.00 · STATION KEEPING"))
                            .font(ARTheme.mono(11 * s, .bold)).foregroundStyle(ctx.accent)
                            .shadow(color: ctx.accent, radius: 4)
                        Spacer()
                        Text(r.motionLive ? L("TURN \(turn)") : L("TURN --"))
                            .font(ARTheme.mono(10 * s)).foregroundStyle(ARTheme.textSoft)
                            .soReadout(0.6)
                    }
                }
                .padding(10 * s)
            }
            .frame(maxHeight: .infinity)
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .arPanel(0.35, accent: ctx.accent)

            ARDatumGrid(items: [
                ARDatum(label: r.headingValid ? L("HEADING") : L("YAW (REL)"),
                        value: r.headingValid ? ARFmt.heading(r.heading) + " " + r.cardinal
                                              : String(format: "%.0f°", yawRef)),
                ARDatum(label: L("IMPULSE"), value: r.speedValid ? SOU.text(r.speed, .speed)
                                                              : (r.hasFix ? "--" : L("ACQUIRING")),
                        tint: r.speedValid ? ARTheme.valueCy : ARTheme.amber),
                ARDatum(label: L("DRIFT (CRS-HDG)"), value: drift.map { ARFmt.signed($0, 0) + "°" } ?? "--"),
            ], columns: 3, accent: ctx.accent, s: s)
            Text(L("* WARP = 3·log10(1 + GPS km/h). Stars are a decorative field steered by your real heading & attitude."))
                .font(ARTheme.mono(8 * s)).foregroundStyle(ARTheme.textMid)
                .lineLimit(2).minimumScaleFactor(0.8)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

private struct ARStarfield: View {
    var yaw: Double
    var pitch: Double
    var roll: Double
    var warp: Double
    var anim: Double
    var accent: Color

    var body: some View {
        Canvas { g, size in
            let c = CGPoint(x: size.width / 2, y: size.height / 2)
            var ctx = g
            ctx.translateBy(x: c.x, y: c.y)
            ctx.rotate(by: .degrees(-roll))
            let pxPerDeg = size.width / 70
            let depths: [Double] = [0.35, 0.65, 1.0]
            let counts = [70, 45, 24]
            let streak = min(1.0, warp / 8)
            for (layer, depth) in depths.enumerated() {
                let worldW = 360 * pxPerDeg * depth
                let worldH = size.height * 2.4
                for i in 0..<counts[layer] {
                    let fx = arHash(i, Double(layer) + 1)
                    let fy = arHash(i, Double(layer) + 7.3)
                    var x = (fx * worldW - yaw / 360 * worldW).truncatingRemainder(dividingBy: worldW)
                    if x < 0 { x += worldW }
                    x -= worldW / 2
                    let y = (fy - 0.5) * worldH + pitch * pxPerDeg * depth
                    guard abs(x) < size.width * 0.75, abs(y) < size.height * 0.75 else { continue }
                    let twinkle = 0.6 + 0.4 * sin(anim * (1 + fx * 3) + fy * 20)
                    let rad = 0.6 + depth * 1.4
                    let alpha = (0.25 + depth * 0.6) * twinkle
                    if streak > 0.02 {
                        let len = CGFloat(streak * 40 * depth)
                        let d = max(1, (x * x + y * y).squareRoot())
                        var p = Path()
                        p.move(to: CGPoint(x: x, y: y))
                        p.addLine(to: CGPoint(x: x + x / d * len, y: y + y / d * len))
                        ctx.stroke(p, with: .color(ARTheme.ice.opacity(alpha)), lineWidth: rad)
                    } else {
                        ctx.fill(Path(ellipseIn: CGRect(x: x - rad / 2, y: y - rad / 2, width: rad, height: rad)),
                                 with: .color((layer == 2 ? accent : ARTheme.textHi).opacity(alpha)))
                    }
                }
            }
            // Horizon reference line (real camera elevation).
            var hz = Path()
            let hy = pitch * pxPerDeg
            hz.move(to: CGPoint(x: -size.width, y: hy))
            hz.addLine(to: CGPoint(x: size.width, y: hy))
            ctx.stroke(hz, with: .color(accent.opacity(0.35)), style: StrokeStyle(lineWidth: 1, dash: [6, 6]))
        }
    }
}

private struct ARHelmReticle: View {
    var drift: Double?
    var roll: Double
    var accent: Color
    var anim: Double

    var body: some View {
        Canvas { g, size in
            let c = CGPoint(x: size.width / 2, y: size.height / 2)
            let box = min(size.width, size.height) * 0.42
            let rect = CGRect(x: c.x - box / 2, y: c.y - box / 2, width: box, height: box)
            g.stroke(ARCornerBrackets(length: box * 0.18).path(in: rect), with: .color(accent), lineWidth: 2)
            let ring = box * 0.32
            g.stroke(Path(ellipseIn: CGRect(x: c.x - ring, y: c.y - ring, width: ring * 2, height: ring * 2)),
                     with: .color(accent.opacity(0.5)), style: StrokeStyle(lineWidth: 1, dash: [3, 5]))
            // Rotating outer scan arc.
            var arc = Path()
            arc.addArc(center: c, radius: box * 0.62, startAngle: .radians(anim * 0.8),
                       endAngle: .radians(anim * 0.8 + 1.1), clockwise: false)
            g.stroke(arc, with: .color(accent.opacity(0.6)), lineWidth: 1.5)
            // Crosshair.
            for (dx, dy) in [(1.0, 0.0), (-1.0, 0.0), (0.0, 1.0), (0.0, -1.0)] {
                var p = Path()
                p.move(to: CGPoint(x: c.x + dx * 8, y: c.y + dy * 8))
                p.addLine(to: CGPoint(x: c.x + dx * 22, y: c.y + dy * 22))
                g.stroke(p, with: .color(ARTheme.yellow), lineWidth: 2)
            }
            // Flight-path marker: GPS course relative to heading.
            if let drift {
                let px = c.x + CGFloat(max(-35, min(35, drift))) * size.width / 70
                let fp = CGRect(x: px - 7, y: c.y - 7, width: 14, height: 14)
                g.stroke(Path(ellipseIn: fp), with: .color(ARTheme.green), lineWidth: 2)
                var wings = Path()
                wings.move(to: CGPoint(x: px - 16, y: c.y)); wings.addLine(to: CGPoint(x: px - 7, y: c.y))
                wings.move(to: CGPoint(x: px + 7, y: c.y)); wings.addLine(to: CGPoint(x: px + 16, y: c.y))
                wings.move(to: CGPoint(x: px, y: c.y - 7)); wings.addLine(to: CGPoint(x: px, y: c.y - 13))
                g.stroke(wings, with: .color(ARTheme.green), lineWidth: 2)
            }
        }
        .allowsHitTesting(false)
    }
}

// MARK: - 05 · Orbital Nav Ring (heading rose + horizon + altitude tape)

struct AROrbitalRingDisplay: View {
    let ctx: ARContext

    var body: some View {
        let r = ctx.r, s = ctx.s
        let tapeW = 60 * s
        let ringD = max(150, min(ctx.size.width - tapeW - 24, ctx.size.height * 0.62))
        VStack(spacing: 8 * s) {
            ARStatusRow(ctx: ctx, trailing: L("HDG-UP"))
            ARSectionTitle(title: L("ORBITAL NAV RING"),
                           trailing: r.courseValid ? L("CRS \(ARFmt.heading(r.course))") : L("CRS --"),
                           accent: ctx.accent, s: s)

            HStack(spacing: 10 * s) {
                ZStack {
                    ARNavRing(r: r, accent: ctx.accent, anim: ctx.anim)
                    ARAttitudeBall(pitch: r.pitch, roll: r.roll, accent: ctx.accent)
                        .frame(width: ringD * 0.42, height: ringD * 0.42)
                    VStack(spacing: 0) {
                        Spacer()
                        Text(r.headingValid ? ARFmt.heading(r.heading) : "---°")
                            .font(ARTheme.display(15 * s, .bold)).foregroundStyle(ARTheme.textHi)
                            .padding(.horizontal, 6)
                            .background(ARTheme.deepBg.opacity(0.6), in: Capsule())
                            .offset(y: -ringD * 0.06)
                    }
                    .frame(height: ringD * 0.72)
                }
                .frame(width: ringD, height: ringD)
                .accessibilityElement()
                .accessibilityLabel(r.headingValid ? L("Heading \(Int(r.heading)) degrees") : L("Heading unavailable"))
                .soReactive()

                altitudeTape(width: tapeW, height: ringD)
            }
            .frame(maxWidth: .infinity)

            if r.hasFix {
                ARDatumGrid(items: [
                    ARDatum(label: L("SPEED"), value: r.speedValid ? SOU.text(r.speed, .speed) : "--"),
                    ARDatum(label: L("SPD ACC"), value: r.speedAcc >= 0 ? SOU.accuracy(r.speedAcc, .speed) : "--"),
                    ARDatum(label: L("CRS ACC"), value: r.courseAcc >= 0 ? String(format: "±%.0f°", r.courseAcc) : "--"),
                ], columns: 3, accent: ctx.accent, s: s)
            } else {
                ARAcquiringView(r: r, anim: ctx.anim, s: s, compact: true)
                    .padding(8 * s).arPanel(0.25, accent: ARGeoStyle.color(r.fixState))
            }
            Spacer(minLength: 0)
        }
    }

    private func altitudeTape(width: CGFloat, height: CGFloat) -> some View {
        let r = ctx.r, s = ctx.s
        let caption = r.altitudeValid ? L("ALT MSL") : (r.baroLive ? L("ALT Δ BARO") : L("ALT"))
        return VStack(spacing: 4) {
            Text(caption + " " + SOU.symbol(.length))
                .font(ARTheme.mono(8 * s, .bold)).foregroundStyle(ctx.accent)
                .lineLimit(1).minimumScaleFactor(0.6)
            ZStack {
                if r.altitudeValid {
                    ARVerticalTape(value: r.altitude, step: 5, quantity: .length,
                                   rowH: 20 * s, accent: ctx.accent)
                } else if r.baroLive {
                    ARVerticalTape(value: r.relAltitude, step: 1, quantity: .length, delta: true,
                                   signed: true, rowH: 20 * s, accent: ctx.accent)
                } else {
                    Text("--").font(ARTheme.mono(16 * s, .bold)).foregroundStyle(ARTheme.amber)
                }
                Rectangle().stroke(ctx.accent.opacity(0.7), lineWidth: 1)
                    .frame(height: 22 * s)
            }
            .frame(maxHeight: .infinity)
            .clipped()
            VStack(spacing: 1) {
                Text(r.altitudeValid ? L("ELL \(SOU.value(r.ellipsoidalAltitude, .length, digits: 0))") : L("ELL --"))
                Text(r.vAcc > 0 && r.hasFix ? SOU.accuracy(r.vAcc, .length, digits: 0) : "±--")
                Text(r.baroLive ? SOU.text(r.vSpeed, .climb, signed: true) : "V/S --")
            }
            .font(ARTheme.mono(8 * s)).foregroundStyle(ARTheme.textSoft)
            .lineLimit(1).minimumScaleFactor(0.6)
            .soReadout(0.6)
        }
        .padding(.vertical, 6)
        .frame(width: width, height: height)
        .arPanel(0.4, accent: ctx.accent)
    }
}

private struct ARNavRing: View {
    let r: ARReadout
    let accent: Color
    let anim: Double

    var body: some View {
        Canvas { g, size in
            let c = CGPoint(x: size.width / 2, y: size.height / 2)
            let R = min(size.width, size.height) / 2 - 4
            let hdg = r.headingValid ? r.heading : 0
            // Outer glow rings.
            for (k, a) in [(1.0, 0.55), (0.86, 0.25), (0.62, 0.2)] {
                let rr = R * CGFloat(k)
                g.stroke(Path(ellipseIn: CGRect(x: c.x - rr, y: c.y - rr, width: rr * 2, height: rr * 2)),
                         with: .color(accent.opacity(a)), lineWidth: k == 1 ? 1.5 : 1)
            }
            // Rose ticks (heading-up).
            for d in stride(from: 0, to: 360, by: 5) {
                let ang = Angle.degrees(Double(d) - hdg - 90).radians
                let major = d % 30 == 0
                let len: CGFloat = major ? R * 0.1 : R * 0.045
                var t = Path()
                t.move(to: CGPoint(x: c.x + R * cos(ang), y: c.y + R * sin(ang)))
                t.addLine(to: CGPoint(x: c.x + (R - len) * cos(ang), y: c.y + (R - len) * sin(ang)))
                g.stroke(t, with: .color(d % 90 == 0 ? accent : ARTheme.textHi.opacity(major ? 0.7 : 0.35)),
                         lineWidth: major ? 1.6 : 0.8)
                if major {
                    let label = d % 90 == 0 ? ["N", "E", "S", "W"][d / 90] : "\(d / 10)"
                    let lr = R * 0.8
                    g.draw(Text(label).font(ARTheme.mono(d % 90 == 0 ? 12 : 9, .bold))
                                .foregroundColor(d == 0 ? ARTheme.red : (d % 90 == 0 ? accent : ARTheme.textMid)),
                           at: CGPoint(x: c.x + lr * cos(ang), y: c.y + lr * sin(ang)))
                }
            }
            // Lubber line.
            var lub = Path()
            lub.move(to: CGPoint(x: c.x, y: c.y - R - 2))
            lub.addLine(to: CGPoint(x: c.x - 6, y: c.y - R - 12))
            lub.addLine(to: CGPoint(x: c.x + 6, y: c.y - R - 12))
            lub.closeSubpath()
            g.fill(lub, with: .color(ARTheme.yellow))
            // Course bug.
            if r.courseValid && r.headingValid {
                let ang = Angle.degrees(r.course - hdg - 90).radians
                let p = CGPoint(x: c.x + R * 0.93 * cos(ang), y: c.y + R * 0.93 * sin(ang))
                g.fill(Path(ellipseIn: CGRect(x: p.x - 5, y: p.y - 5, width: 10, height: 10)), with: .color(ARTheme.cyan))
            }
            // Speed arc (left, 0–120 km/h) and v-speed arc (right, ±3 m/s).
            let ar = R * 0.7
            var track = Path()
            track.addArc(center: c, radius: ar, startAngle: .degrees(120), endAngle: .degrees(240), clockwise: false)
            g.stroke(track, with: .color(accent.opacity(0.15)), lineWidth: 5)
            if r.speedValid {
                let f = min(1, r.speedKmh / 120)
                var sp = Path()
                sp.addArc(center: c, radius: ar, startAngle: .degrees(120), endAngle: .degrees(120 + 120 * f), clockwise: false)
                g.stroke(sp, with: .color(ARTheme.cyan), style: StrokeStyle(lineWidth: 5, lineCap: .round))
            }
            var vt = Path()
            vt.addArc(center: c, radius: ar, startAngle: .degrees(-60), endAngle: .degrees(60), clockwise: false)
            g.stroke(vt, with: .color(accent.opacity(0.15)), lineWidth: 5)
            if r.baroLive {
                let f = max(-1, min(1, r.vSpeed / 3))
                var vs = Path()
                vs.addArc(center: c, radius: ar, startAngle: .degrees(0), endAngle: .degrees(-60 * f), clockwise: f > 0)
                g.stroke(vs, with: .color(f >= 0 ? ARTheme.green : ARTheme.amber),
                         style: StrokeStyle(lineWidth: 5, lineCap: .round))
            }
            g.draw(Text(L("SPD")).font(ARTheme.mono(8, .bold)).foregroundColor(ARTheme.cyan),
                   at: CGPoint(x: c.x - ar - 2, y: c.y + ar * 0.95))
            g.draw(Text("V/S").font(ARTheme.mono(8, .bold)).foregroundColor(ARTheme.green),
                   at: CGPoint(x: c.x + ar + 2, y: c.y + ar * 0.95))
            // Orbiting satellite tick (decorative, Reduce-Motion aware).
            let oa = anim * 0.6
            let op = CGPoint(x: c.x + R * 0.62 * cos(oa), y: c.y + R * 0.62 * sin(oa))
            g.fill(Path(ellipseIn: CGRect(x: op.x - 2, y: op.y - 2, width: 4, height: 4)), with: .color(accent))
        }
    }
}

// MARK: - 06 · Fighter Targeting (pitch ladder · bank arc · G meter · stability lock)

struct ARFighterDisplay: View {
    let ctx: ARContext

    var body: some View {
        let r = ctx.r, s = ctx.s
        let locked = r.motionLive && r.steadyFor > 1.5
        VStack(spacing: 6 * s) {
            ARStatusRow(ctx: ctx, trailing: L("MASTER ARM · SAFE"))
            ARSectionTitle(title: L("FIGHTER TARGETING"),
                           trailing: locked ? L("LOCK") : (r.motionLive ? L("TRACKING") : L("NO MOTION")),
                           accent: locked ? ARTheme.green : ARTheme.amber, s: s)
            ZStack {
                ARFighterHUD(r: r, accent: ctx.accent, anim: ctx.anim)
                    .soReactive()
                HStack(alignment: .center) {
                    gMeter
                    Spacer()
                    altBox
                }
                .padding(.horizontal, 6 * s)
                VStack {
                    Spacer()
                    warnings
                }
                .padding(.bottom, 6 * s)
            }
            .frame(maxHeight: .infinity)
            .clipped()

            HStack(spacing: 6 * s) {
                ARDataCell(label: L("ELEV"), value: SOU.text(r.pitch, .angle, signed: true), accent: ctx.accent, s: s)
                ARDataCell(label: L("BANK"), value: SOU.text(r.roll, .angle, signed: true), accent: ctx.accent, s: s)
                ARDataCell(label: L("GND SPD"), value: r.speedValid ? SOU.text(r.speed, .speed, digits: 0) : "--",
                           accent: ctx.accent, s: s)
                ARDataCell(label: L("STEADY"), value: r.motionLive ? String(format: "%.1fs", r.steadyFor) : "--",
                           tint: locked ? ARTheme.green : ARTheme.valueCy, accent: ctx.accent, s: s)
            }
        }
    }

    private var gMeter: some View {
        let r = ctx.r, s = ctx.s
        let load = SOU.text(r.gTotal, .acceleration, digits: 2)
        let peak = SOU.text(r.peakG, .acceleration, digits: 1)
        let spoken: String = L("Load \(load), peak \(peak)")
        return VStack(spacing: 3) {
            Text(SOU.symbol(.acceleration)).font(ARTheme.mono(10 * s, .heavy)).foregroundStyle(ctx.accent)
                .lineLimit(1)
            Canvas { g, size in
                let maxG = 3.0
                let frac = min(1, r.gTotal / maxG)
                let pk = min(1, r.peakG / maxG)
                g.fill(Path(CGRect(x: size.width / 2 - 3, y: 0, width: 6, height: size.height)),
                       with: .color(ctx.accent.opacity(0.15)))
                let h = size.height * frac
                g.fill(Path(CGRect(x: size.width / 2 - 3, y: size.height - h, width: 6, height: h)),
                       with: .color(r.gTotal > 2 ? ARTheme.red : ctx.accent))
                for gv in [1.0, 2.0, 3.0] {
                    let y = size.height * (1 - gv / maxG)
                    var t = Path()
                    t.move(to: CGPoint(x: 0, y: y)); t.addLine(to: CGPoint(x: size.width * 0.3, y: y))
                    g.stroke(t, with: .color(ARTheme.textMid), lineWidth: 1)
                }
                let py = size.height * (1 - pk)
                var p = Path()
                p.move(to: CGPoint(x: size.width * 0.65, y: py)); p.addLine(to: CGPoint(x: size.width, y: py))
                g.stroke(p, with: .color(ARTheme.yellow), lineWidth: 2)
            }
            .frame(width: 22 * s, height: min(140 * s, ctx.size.height * 0.35))
            Text(r.motionLive ? SOU.value(r.gTotal, .acceleration, digits: 2) : "--")
                .font(ARTheme.mono(11 * s, .bold)).foregroundStyle(ARTheme.textHi)
                .lineLimit(1)
                .soReadout(0.8)
            Text(L("PK \(SOU.value(r.peakG, .acceleration, digits: 1))"))
                .font(ARTheme.mono(8 * s)).foregroundStyle(ARTheme.yellow)
                .lineLimit(1)
                .soReadout(0.6)
        }
        .padding(6 * s)
        .arPanel(0.3, accent: ctx.accent, corners: false)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(spoken)
    }

    private var altBox: some View {
        let r = ctx.r, s = ctx.s
        return VStack(alignment: .trailing, spacing: 3) {
            Text(r.altitudeValid ? L("ALT MSL") : L("ALT Δ")).font(ARTheme.mono(9 * s, .bold)).foregroundStyle(ctx.accent)
            Text(r.altitudeValid ? SOU.value(r.altitude, .length, digits: 0)
                                 : (r.baroLive ? SOU.value(r.relAltitude, .length, signed: true, delta: true) : "--"))
                .font(ARTheme.display(18 * s, .bold)).foregroundStyle(ARTheme.textHi).monospacedDigit()
                .lineLimit(1)
                .soReadout()
            Text(SOU.symbol(.length)).font(ARTheme.mono(8 * s)).foregroundStyle(ARTheme.textMid)
            Text(r.baroLive ? L("VS \(SOU.text(r.vSpeed, .climb, signed: true))") : L("VS --"))
                .font(ARTheme.mono(9 * s)).foregroundStyle(ARTheme.textSoft)
                .lineLimit(1)
                .soReadout(0.6)
        }
        .padding(6 * s)
        .arPanel(0.3, accent: ctx.accent, corners: false)
    }

    @ViewBuilder
    private var warnings: some View {
        let r = ctx.r
        HStack(spacing: 6) {
            if r.motionLive && r.gTotal > 2 {
                ARWarningGlyph(text: L("OVER-G"), anim: ctx.anim, s: ctx.s)
            }
            if r.motionLive && abs(r.roll) > 60 {
                ARWarningGlyph(text: L("BANK ANGLE"), color: ARTheme.amber, anim: ctx.anim, s: ctx.s)
            }
            if r.motionLive && r.pitch < -45 {
                ARWarningGlyph(text: L("PULL UP"), anim: ctx.anim, s: ctx.s)
            }
        }
    }
}

private struct ARFighterHUD: View {
    let r: ARReadout
    let accent: Color
    let anim: Double

    var body: some View {
        Canvas { g, size in
            let c = CGPoint(x: size.width / 2, y: size.height / 2)
            let pxPerDeg = size.height / 55
            // Pitch ladder rotated by bank.
            var lad = g
            lad.clip(to: Path(CGRect(x: size.width * 0.14, y: 0, width: size.width * 0.72, height: size.height)))
            lad.translateBy(x: c.x, y: c.y)
            lad.rotate(by: .degrees(-r.roll))
            let base = CGFloat(r.pitch) * pxPerDeg
            for p in stride(from: -90, through: 90, by: 5) {
                let y = base - CGFloat(p) * pxPerDeg
                guard abs(y) < size.height * 0.7 else { continue }
                let w = size.width * (p == 0 ? 0.36 : (p % 10 == 0 ? 0.18 : 0.09))
                var rung = Path()
                if p == 0 {
                    rung.move(to: CGPoint(x: -w, y: y)); rung.addLine(to: CGPoint(x: -18, y: y))
                    rung.move(to: CGPoint(x: 18, y: y)); rung.addLine(to: CGPoint(x: w, y: y))
                    lad.stroke(rung, with: .color(accent), lineWidth: 2)
                    continue
                }
                let gap: CGFloat = 26
                rung.move(to: CGPoint(x: -w - gap, y: y)); rung.addLine(to: CGPoint(x: -gap, y: y))
                rung.move(to: CGPoint(x: gap, y: y)); rung.addLine(to: CGPoint(x: w + gap, y: y))
                let tickDir: CGFloat = p > 0 ? 6 : -6
                rung.move(to: CGPoint(x: -w - gap, y: y)); rung.addLine(to: CGPoint(x: -w - gap, y: y + tickDir))
                rung.move(to: CGPoint(x: w + gap, y: y)); rung.addLine(to: CGPoint(x: w + gap, y: y + tickDir))
                lad.stroke(rung, with: .color(accent.opacity(p % 10 == 0 ? 0.9 : 0.5)),
                           style: StrokeStyle(lineWidth: 1.4, dash: p < 0 ? [6, 4] : []))
                if p % 10 == 0 {
                    let t = Text("\(abs(p))").font(ARTheme.mono(9, .bold)).foregroundColor(accent)
                    lad.draw(t, at: CGPoint(x: -w - gap - 12, y: y))
                    lad.draw(t, at: CGPoint(x: w + gap + 12, y: y))
                }
            }

            // Bank arc + pointer.
            let br = min(size.width, size.height) * 0.42
            var arc = Path()
            arc.addArc(center: c, radius: br, startAngle: .degrees(-150), endAngle: .degrees(-30), clockwise: false)
            g.stroke(arc, with: .color(accent.opacity(0.6)), lineWidth: 1.2)
            for a in [-60.0, -45, -30, -20, -10, 0, 10, 20, 30, 45, 60] {
                let ang = Angle.degrees(a - 90).radians
                let len: CGFloat = a.truncatingRemainder(dividingBy: 30) == 0 ? 10 : 6
                var t = Path()
                t.move(to: CGPoint(x: c.x + br * cos(ang), y: c.y + br * sin(ang)))
                t.addLine(to: CGPoint(x: c.x + (br + len) * cos(ang), y: c.y + (br + len) * sin(ang)))
                g.stroke(t, with: .color(accent), lineWidth: 1.4)
            }
            let pa = Angle.degrees(max(-70, min(70, r.roll)) - 90).radians
            let tip = CGPoint(x: c.x + (br - 2) * cos(pa), y: c.y + (br - 2) * sin(pa))
            let perp = pa + .pi / 2
            var ptr = Path()
            ptr.move(to: tip)
            ptr.addLine(to: CGPoint(x: tip.x - 10 * cos(pa) + 6 * cos(perp), y: tip.y - 10 * sin(pa) + 6 * sin(perp)))
            ptr.addLine(to: CGPoint(x: tip.x - 10 * cos(pa) - 6 * cos(perp), y: tip.y - 10 * sin(pa) - 6 * sin(perp)))
            ptr.closeSubpath()
            g.fill(ptr, with: .color(ARTheme.yellow))

            // Boresight "W".
            var w = Path()
            w.move(to: CGPoint(x: c.x - 22, y: c.y))
            w.addLine(to: CGPoint(x: c.x - 11, y: c.y))
            w.addLine(to: CGPoint(x: c.x - 5, y: c.y + 8))
            w.addLine(to: CGPoint(x: c.x, y: c.y))
            w.addLine(to: CGPoint(x: c.x + 5, y: c.y + 8))
            w.addLine(to: CGPoint(x: c.x + 11, y: c.y))
            w.addLine(to: CGPoint(x: c.x + 22, y: c.y))
            g.stroke(w, with: .color(ARTheme.yellow), lineWidth: 2)

            // Stability target box: closes in as the device holds still (gyro |ω| < 0.06 rad/s).
            let lockT = r.motionLive ? min(1, r.steadyFor / 1.5) : 0
            let boxS = min(size.width, size.height) * CGFloat(0.5 - 0.3 * lockT)
            let locked = lockT >= 1
            let rect = CGRect(x: c.x - boxS / 2, y: c.y - boxS / 2, width: boxS, height: boxS)
            let col = locked ? ARTheme.green : ARTheme.amber
            g.stroke(ARCornerBrackets(length: boxS * 0.22).path(in: rect), with: .color(col), lineWidth: 2)
            if locked {
                var dia = Path()
                let d = boxS * 0.62
                dia.move(to: CGPoint(x: c.x, y: c.y - d / 2)); dia.addLine(to: CGPoint(x: c.x + d / 2, y: c.y))
                dia.addLine(to: CGPoint(x: c.x, y: c.y + d / 2)); dia.addLine(to: CGPoint(x: c.x - d / 2, y: c.y))
                dia.closeSubpath()
                g.stroke(dia, with: .color(col.opacity(0.7)), lineWidth: 1)
            }
            g.draw(Text(locked ? L("LOCK") : L("STABILIZE")).font(ARTheme.mono(9, .heavy)).foregroundColor(col),
                   at: CGPoint(x: c.x, y: rect.maxY + 9))
        }
        .accessibilityElement()
        .accessibilityLabel(spoken)
    }

    private var spoken: String {
        let elevation = SOU.text(r.pitch, .angle, digits: 0)
        let bank = SOU.text(r.roll, .angle, digits: 0)
        return L("Fighter HUD, elevation \(elevation), bank \(bank)")
    }
}

// MARK: - 07 · Magnetic Sonar (magnetometer field returns as contacts)

struct ARSonarDisplay: View {
    let ctx: ARContext

    var body: some View {
        let r = ctx.r, s = ctx.s
        let d = max(140, min(ctx.size.width, ctx.size.height * 0.55))
        let anomaly = r.magCalibrated && r.magField > 80
        let axes: String = SOU.value(r.magX, .field, digits: 0) + "/" + SOU.value(r.magY, .field, digits: 0)
            + "/" + SOU.text(r.magZ, .field, digits: 0)
        VStack(spacing: 8 * s) {
            ARStatusRow(ctx: ctx, trailing: L("PASSIVE ARRAY"))
            ARSectionTitle(title: L("MAGNETIC SONAR"), trailing: L("HORIZONTAL B-FIELD · \(SOU.symbol(.field))"),
                           accent: ctx.accent, s: s)

            ZStack {
                ARSonarScope(r: r, contacts: ctx.memory.contacts, accent: ctx.accent, anim: ctx.anim,
                             reduceMotion: ctx.reduceMotion)
                    .frame(width: d, height: d)
                if !r.magAvailable {
                    Text(L("NO MAGNETOMETER")).font(ARTheme.mono(11 * s, .bold)).foregroundStyle(ARTheme.amber)
                        .padding(6).background(ARTheme.deepBg.opacity(0.7), in: Capsule())
                }
            }
            .frame(maxWidth: .infinity)
            .accessibilityElement()
            .accessibilityLabel(L("Magnetic field \(SOU.text(r.magField, .field))"))
            .soReactive()

            if anomaly {
                ARWarningGlyph(text: L("MAGNETIC ANOMALY · >\(SOU.text(80, .field, digits: 0))"),
                               color: ARTheme.amber, anim: ctx.anim, s: s)
            }

            ARDatumGrid(items: [
                ARDatum(label: "|B|", value: r.magAvailable ? SOU.text(r.magField, .field) : "--",
                        tint: anomaly ? ARTheme.amber : ARTheme.valueCy),
                ARDatum(label: L("CAL"), value: r.magCalibrated ? r.magAccuracyLabel : L("RAW (UNCAL)"),
                        tint: r.magCalibrated ? ARTheme.valueCy : ARTheme.amber),
                ARDatum(label: L("MAG N"), value: r.headingValid ? ARFmt.heading(r.magneticHeading) : "--"),
                ARDatum(label: L("Bx/By/Bz"), value: r.magAvailable ? axes : "--"),
                ARDatum(label: L("DEPTH Δ (BARO)"), value: r.baroLive ? SOU.text(-r.relAltitude, .length, delta: true) : "--"),
                ARDatum(label: L("PRESSURE"), value: r.baroLive ? SOU.text(r.pressureKPa, .pressure) : "--"),
            ], columns: 3, accent: ctx.accent, s: s)
            Spacer(minLength: 0)
        }
    }
}

private struct ARSonarScope: View {
    let r: ARReadout
    let contacts: [ARTelemetryMemory.MagContact]
    let accent: Color
    let anim: Double
    let reduceMotion: Bool

    var body: some View {
        Canvas { g, size in
            let c = CGPoint(x: size.width / 2, y: size.height / 2)
            let R = min(size.width, size.height) / 2 - 2
            let disk = Path(ellipseIn: CGRect(x: c.x - R, y: c.y - R, width: R * 2, height: R * 2))
            g.fill(disk, with: .radialGradient(Gradient(colors: [accent.opacity(0.16), accent.opacity(0.04)]),
                                                 center: c, startRadius: 0, endRadius: R))
            // Range rings — 25 µT each, 100 µT at the rim.
            for k in 1...4 {
                let rr = R * CGFloat(k) / 4
                g.stroke(Path(ellipseIn: CGRect(x: c.x - rr, y: c.y - rr, width: rr * 2, height: rr * 2)),
                         with: .color(accent.opacity(k == 4 ? 0.7 : 0.25)), lineWidth: k == 4 ? 1.5 : 0.8)
                // Leading-anchored so the longer mG / nT numbers stay clear of the crosshair.
                g.draw(Text(SOU.value(Double(k * 25), .field, digits: 0))
                            .font(ARTheme.mono(8)).foregroundColor(accent.opacity(0.7)),
                       at: CGPoint(x: c.x + 4, y: c.y - rr + 7), anchor: .leading)
            }
            var cross = Path()
            cross.move(to: CGPoint(x: c.x - R, y: c.y)); cross.addLine(to: CGPoint(x: c.x + R, y: c.y))
            cross.move(to: CGPoint(x: c.x, y: c.y - R)); cross.addLine(to: CGPoint(x: c.x, y: c.y + R))
            g.stroke(cross, with: .color(accent.opacity(0.2)), lineWidth: 0.8)
            // Bearing ticks (device frame, top = 0°).
            for d in stride(from: 0, to: 360, by: 10) {
                let a = Angle.degrees(Double(d) - 90).radians
                let len: CGFloat = d % 30 == 0 ? 8 : 4
                var t = Path()
                t.move(to: CGPoint(x: c.x + R * cos(a), y: c.y + R * sin(a)))
                t.addLine(to: CGPoint(x: c.x + (R - len) * cos(a), y: c.y + (R - len) * sin(a)))
                g.stroke(t, with: .color(accent.opacity(0.6)), lineWidth: 1)
            }
            // Magnetic north marker (heading-up).
            if r.headingValid {
                let a = Angle.degrees(-r.magneticHeading - 90).radians
                let p = CGPoint(x: c.x + (R + 0) * cos(a), y: c.y + (R + 0) * sin(a))
                g.draw(Text("N").font(ARTheme.mono(11, .heavy)).foregroundColor(ARTheme.red),
                       at: CGPoint(x: p.x - 12 * cos(a), y: p.y - 12 * sin(a)))
            }
            // Sweep with afterglow.
            let sweepDeg = reduceMotion ? 0 : (anim * 90).truncatingRemainder(dividingBy: 360)
            var clipped = g
            clipped.clip(to: disk)
            for k in 0..<10 {
                let a0 = sweepDeg - Double(k + 1) * 5 - 90
                var wedge = Path()
                wedge.move(to: c)
                wedge.addArc(center: c, radius: R, startAngle: .degrees(a0), endAngle: .degrees(a0 + 5), clockwise: false)
                wedge.closeSubpath()
                clipped.fill(wedge, with: .color(accent.opacity(0.22 * (1 - Double(k) / 10))))
            }
            let sa = Angle.degrees(sweepDeg - 90).radians
            var beam = Path()
            beam.move(to: c); beam.addLine(to: CGPoint(x: c.x + R * cos(sa), y: c.y + R * sin(sa)))
            g.stroke(beam, with: .color(accent), lineWidth: 1.6)

            // Contacts: each magnetometer sample → tilt-compensated bearing of the horizontal
            // field relative to "forward" (boresight / top edge); range = total field strength.
            let now = r.now
            for (i, ct) in contacts.enumerated() {
                let age = now.timeIntervalSince(ct.time)
                guard age < 12 else { continue }
                let rr = R * CGFloat(min(1, ct.strength / 100))
                let a = Angle.degrees(ct.bearing - 90).radians
                let p = CGPoint(x: c.x + rr * cos(a), y: c.y + rr * sin(a))
                let since = ARReadout.wrap360(sweepDeg - ct.bearing)
                let lit = reduceMotion ? 0.6 : max(0.15, 1 - since / 200)
                let fade = max(0, 1 - age / 12) * lit
                let isLast = i == contacts.count - 1
                let sz: CGFloat = isLast ? 7 : 4
                let col = ct.strength > 80 ? ARTheme.amber : accent
                g.fill(Path(ellipseIn: CGRect(x: p.x - sz / 2, y: p.y - sz / 2, width: sz, height: sz)),
                       with: .color(col.opacity(fade)))
                if isLast {
                    let box = CGRect(x: p.x - 10, y: p.y - 10, width: 20, height: 20)
                    g.stroke(ARCornerBrackets(length: 5).path(in: box), with: .color(col), lineWidth: 1.2)
                    g.draw(Text(SOU.text(ct.strength, .field, digits: 0)).font(ARTheme.mono(8, .bold)).foregroundColor(col),
                           at: CGPoint(x: p.x, y: p.y + 17))
                }
            }
        }
    }
}

// MARK: - 08 · Lander Descent (baro v-speed, attitude cross-pointers, contact light)

struct ARLanderDisplay: View {
    let ctx: ARContext

    var body: some View {
        let r = ctx.r, s = ctx.s
        let level = r.motionLive && abs(r.attPitch) < 3 && abs(r.attRoll) < 3
        let still = r.motionLive && r.gUser < 0.02 && r.steadyFor > 1
        let contact = level && still && (!r.baroLive || abs(r.vSpeed) < 0.15)
        let crossD = max(110, min(ctx.size.width * 0.48, ctx.size.height * 0.34))
        let gpsAlt: String = r.altitudeValid
            ? L("GPS \(SOU.text(r.altitude, .length, digits: 0)) MSL")
            : (r.hasFix ? L("GPS ALT --") : r.fixLabel)
        let levelSpoken: String = L("Level error pitch \(SOU.text(r.attPitch, .angle)), roll \(SOU.text(r.attRoll, .angle))")
        VStack(spacing: 8 * s) {
            ARStatusRow(ctx: ctx, trailing: "T " + metClock(ctx.elapsed))
            ARSectionTitle(title: L("LANDER DESCENT"), trailing: L("PGNS · BARO"), accent: ctx.accent, s: s)

            HStack(spacing: 8 * s) {
                bigReadout(L("ALT Δ (BARO)"),
                           r.baroLive ? SOU.value(r.relAltitude, .length, signed: true, delta: true) : "--",
                           unit: SOU.symbol(.length), sub: gpsAlt, subReadout: r.altitudeValid)
                bigReadout(L("ALT RATE"),
                           r.baroLive ? SOU.value(r.vSpeed, .climb, signed: true) : "--", unit: SOU.symbol(.climb),
                           sub: r.baroLive ? (r.vSpeed < -0.2 ? L("▼ DESCENDING") : (r.vSpeed > 0.2 ? L("▲ CLIMBING") : L("◆ HOLD")))
                                           : (r.baroAvailable ? L("BARO WARMING UP") : L("NO BAROMETER")),
                           tint: r.vSpeed < -1 ? ARTheme.red : ARTheme.textHi)
            }

            HStack(spacing: 8 * s) {
                ARCrossPointers(pitch: r.attPitch, roll: r.attRoll, accent: ctx.accent, valid: r.motionLive)
                    .frame(width: crossD, height: crossD)
                    .arPanel(0.3, accent: ctx.accent)
                    .accessibilityElement()
                    .accessibilityLabel(levelSpoken)

                VStack(spacing: 6 * s) {
                    contactLight(contact)
                    lampGrid(level: level, still: still)
                }
                .frame(maxWidth: .infinity)
            }

            HStack(spacing: 6 * s) {
                bar(L("PROPELLANT · BATTERY"), value: r.battery < 0 ? nil : Double(r.battery),
                    label: r.batteryLabel + (r.lowPower ? L(" LPM") : ""),
                    color: r.battery >= 0 && r.battery < 0.2 ? ARTheme.red : ARTheme.green)
                VStack(alignment: .leading, spacing: 2) {
                    Text(L("ENGINE TEMP · THERMAL")).arLabel(8 * s)
                    Text(r.thermalLabel).font(ARTheme.mono(12 * s, .bold)).foregroundStyle(r.thermalColor)
                }
                .padding(8 * s)
                .frame(maxWidth: .infinity, alignment: .leading)
                .arPanel(0.2, accent: ctx.accent, corners: false)
            }
            Spacer(minLength: 0)
        }
    }

    /// `subReadout`: the sub line shows a converted quantity, so it folds with the value.
    private func bigReadout(_ label: String, _ value: String, unit: String, sub: String,
                            subReadout: Bool = false, tint: Color = ARTheme.textHi) -> some View {
        let s = ctx.s
        let subLine = Text(sub).font(ARTheme.mono(9 * s)).foregroundStyle(ctx.accent)
            .lineLimit(1).minimumScaleFactor(0.7)
        return VStack(alignment: .leading, spacing: 1) {
            Text(label).arLabel(9 * s)
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(value).font(ARTheme.mono(26 * s, .bold)).foregroundStyle(tint)
                    .lineLimit(1).minimumScaleFactor(0.5)
                    .shadow(color: ctx.accent.opacity(0.5), radius: 8)
                Text(unit).font(ARTheme.mono(10 * s)).foregroundStyle(ARTheme.textMid)
                    .lineLimit(1).fixedSize()
            }
            .soReadout()
            if subReadout { subLine.soReadout(0.6) } else { subLine }
        }
        .padding(9 * s)
        .frame(maxWidth: .infinity, alignment: .leading)
        .arPanel(0.25, accent: ctx.accent)
    }

    private func contactLight(_ on: Bool) -> some View {
        let s = ctx.s
        return VStack(spacing: 2) {
            Text(L("CONTACT"))
            Text(L("LIGHT"))
        }
        .font(ARTheme.mono(12 * s, .heavy))
        .tracking(ScreenText.spacing(2))
        .foregroundStyle(on ? ARTheme.deepBg : ARTheme.amber.opacity(0.35))
        .frame(maxWidth: .infinity, minHeight: 46 * s)
        .background(on ? ARTheme.amber : ARTheme.amber.opacity(0.06), in: RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(ARTheme.amber.opacity(on ? 1 : 0.4)))
        .shadow(color: on ? ARTheme.amber : .clear, radius: 12)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(on ? L("Contact light on: level and still") : L("Contact light off"))
        .soReactive()
    }

    private func lampGrid(level: Bool, still: Bool) -> some View {
        let r = ctx.r
        let lamps: [(String, Color?)] = [
            (L("LEVEL"), level ? ARTheme.green : nil),
            (L("STILL"), still ? ARTheme.green : nil),
            (L("BARO"), r.baroLive ? ARTheme.green : ARTheme.red),
            (L("GPS"), r.fixState.isFix ? ARTheme.green : ARTheme.amber),
            (L("COMPASS"), r.headingValid ? ARTheme.green : ARTheme.amber),
            (L("BATT LOW"), r.battery >= 0 && r.battery < 0.2 ? ARTheme.red : nil),
            (L("TEMP"), r.thermal == .serious || r.thermal == .critical ? ARTheme.red : nil),
            (L("LOW PWR"), r.lowPower ? ARTheme.amber : nil),
        ]
        let grid = rows(lamps.indices.map { $0 }, 2)
        return VStack(spacing: 4) {
            ForEach(grid.indices, id: \.self) { row in
                HStack(spacing: 4) {
                    ForEach(grid[row], id: \.self) { i in
                        let lamp = lamps[i]
                        Text(lamp.0)
                            .font(ARTheme.mono(8 * ctx.s, .bold))
                            .foregroundStyle(lamp.1 ?? ARTheme.textMid.opacity(0.5))
                            .lineLimit(1).minimumScaleFactor(0.6)
                            .frame(maxWidth: .infinity, minHeight: 18 * ctx.s)
                            .background((lamp.1 ?? .clear).opacity(0.15), in: RoundedRectangle(cornerRadius: 3))
                            .overlay(RoundedRectangle(cornerRadius: 3)
                                        .strokeBorder((lamp.1 ?? ARTheme.textMid).opacity(0.5), lineWidth: 0.8))
                    }
                }
            }
        }
        .soReactive()
    }

    private func bar(_ title: String, value: Double?, label: String, color: Color) -> some View {
        let s = ctx.s
        return VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text(title).arLabel(8 * s)
                Spacer()
                Text(label).font(ARTheme.mono(10 * s, .bold)).foregroundStyle(color)
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(color.opacity(0.15))
                    Capsule().fill(color).frame(width: geo.size.width * CGFloat(value ?? 0))
                }
            }
            .frame(height: 6)
        }
        .padding(8 * s)
        .frame(maxWidth: .infinity)
        .arPanel(0.2, accent: ctx.accent, corners: false)
    }
}

/// Apollo-FDAI-style cross pointers: vertical needle = roll error, horizontal = pitch error.
private struct ARCrossPointers: View {
    var pitch: Double
    var roll: Double
    var accent: Color
    var valid: Bool

    var body: some View {
        Canvas { g, size in
            let c = CGPoint(x: size.width / 2, y: size.height / 2)
            let R = min(size.width, size.height) / 2 - 10
            for k in [0.33, 0.66, 1.0] {
                let rr = R * CGFloat(k)
                g.stroke(Path(ellipseIn: CGRect(x: c.x - rr, y: c.y - rr, width: rr * 2, height: rr * 2)),
                         with: .color(accent.opacity(0.3)), lineWidth: 1)
            }
            for i in -5...5 where i != 0 {
                let off = R * CGFloat(i) / 5
                var t = Path()
                t.move(to: CGPoint(x: c.x + off, y: c.y - 3)); t.addLine(to: CGPoint(x: c.x + off, y: c.y + 3))
                t.move(to: CGPoint(x: c.x - 3, y: c.y + off)); t.addLine(to: CGPoint(x: c.x + 3, y: c.y + off))
                g.stroke(t, with: .color(ARTheme.textMid), lineWidth: 1)
            }
            guard valid else {
                g.draw(Text(L("NO MOTION")).font(ARTheme.mono(10, .bold)).foregroundColor(ARTheme.amber), at: c)
                return
            }
            // Full scale ±15°.
            let rx = CGFloat(max(-1, min(1, roll / 15))) * R
            let py = CGFloat(max(-1, min(1, pitch / 15))) * R
            var v = Path()
            v.move(to: CGPoint(x: c.x + rx, y: c.y - R)); v.addLine(to: CGPoint(x: c.x + rx, y: c.y + R))
            var h = Path()
            h.move(to: CGPoint(x: c.x - R, y: c.y + py)); h.addLine(to: CGPoint(x: c.x + R, y: c.y + py))
            let ok = abs(pitch) < 3 && abs(roll) < 3
            g.stroke(v, with: .color(ok ? ARTheme.green : ARTheme.yellow), lineWidth: 2.5)
            g.stroke(h, with: .color(ok ? ARTheme.green : ARTheme.yellow), lineWidth: 2.5)
            g.draw(Text(L("LEVEL \(SOU.accuracy(15, .angle, digits: 0))")).font(ARTheme.mono(8)).foregroundColor(ARTheme.textMid),
                   at: CGPoint(x: c.x, y: size.height - 7))
        }
    }
}

// MARK: - 09 · Exosuit Systems (vector gizmo · power/thermal · sensor servos · load trace)

struct ARExosuitDisplay: View {
    let ctx: ARContext

    var body: some View {
        let r = ctx.r, s = ctx.s
        let gizmoD = max(110, min(ctx.size.width * 0.46, ctx.size.height * 0.42))
        let warn = (r.battery >= 0 && r.battery < 0.2) || r.thermal == .serious || r.thermal == .critical
        let loadNow: String = L("NOW \(SOU.value(r.gTotal, .acceleration, digits: 2)) · PK \(SOU.value(r.peakG, .acceleration, digits: 2))")
        let gizmoSpoken: String = L("Acceleration \(SOU.text(r.gTotal, .acceleration, digits: 2)), rotation \(SOU.text(r.gyroMag, .rotation, digits: 0))")
        VStack(spacing: 8 * s) {
            ARStatusRow(ctx: ctx, trailing: L("MK-II"))
            ARSectionTitle(title: L("EXOSUIT SYSTEMS"), trailing: warn ? L("CAUTION") : L("ALL SYSTEMS"),
                           accent: warn ? ARTheme.amber : ctx.accent, s: s)

            HStack(alignment: .center, spacing: 8 * s) {
                VStack(spacing: 6 * s) {
                    sysCell(L("POWER"), r.batteryLabel, sub: r.batteryStateLabel,
                            tint: r.battery >= 0 && r.battery < 0.2 ? ARTheme.red : ARTheme.green)
                    sysCell(L("THERMAL"), r.thermalLabel, sub: r.lowPower ? L("LOW POWER MODE") : L("CORE"), tint: r.thermalColor)
                    sysCell(L("CPU"), L("\(r.cores) CORES"),
                            sub: L("\(SOU.bytes(Double(r.memoryBytes), binary: true)) RAM"), subReadout: true)
                }
                .frame(maxWidth: .infinity)

                ARVectorGizmo(r: r, accent: ctx.accent, anim: ctx.anim)
                    .frame(width: gizmoD, height: gizmoD)
                    .accessibilityElement()
                    .accessibilityLabel(gizmoSpoken)
                    .soReactive()

                VStack(alignment: .leading, spacing: 3 * s) {
                    Text(L("SERVOS / SENSORS")).arLabel(8 * s)
                    servo(L("ACCEL"), r.motionLive)
                    servo(L("GYRO"), r.gyroAvailable && r.motionLive)
                    servo(L("MAG \(r.magAccuracyLabel)"), r.magAvailable && r.magAccuracyKey != "magaccuracy.uncalibrated")
                    servo(L("BARO"), r.baroLive)
                    servo(L("GPS"), r.fixState.isFix)
                    servo(L("COMPASS"), r.headingValid)
                    Text(L("UP \(ARFmt.duration(r.uptime))")).font(ARTheme.mono(8 * s)).foregroundStyle(ARTheme.textMid)
                        .lineLimit(1).minimumScaleFactor(0.6)
                }
                .padding(7 * s)
                .frame(maxWidth: .infinity, alignment: .leading)
                .arPanel(0.25, accent: ctx.accent, corners: false)
            }

            VStack(alignment: .leading, spacing: 3) {
                HStack {
                    Text(L("LOAD TRACE · |a| \(SOU.symbol(.acceleration))")).arLabel(8 * s)
                    Spacer()
                    Text(loadNow)
                        .font(ARTheme.mono(9 * s, .bold)).foregroundStyle(ctx.accent)
                        .lineLimit(1).minimumScaleFactor(0.7)
                        .soReadout(0.8)
                }
                ARSparkline(values: ctx.memory.gTrace, range: 0...2.5, accent: ctx.accent)
                    .frame(height: max(34, ctx.size.height * 0.1))
            }
            .padding(8 * s)
            .arPanel(0.25, accent: ctx.accent)

            if warn {
                ARWarningGlyph(text: r.thermal == .serious || r.thermal == .critical ? L("THERMAL LIMIT") : L("POWER LOW"),
                               color: ARTheme.amber, anim: ctx.anim, s: s)
            }
            Spacer(minLength: 0)
        }
    }

    /// `subReadout`: the sub line shows a converted quantity, so it folds when units change.
    private func sysCell(_ label: String, _ value: String, sub: String, subReadout: Bool = false,
                         tint: Color = ARTheme.valueCy) -> some View {
        let s = ctx.s
        let subLine = Text(sub).font(ARTheme.mono(8 * s)).foregroundStyle(ARTheme.textMid)
            .lineLimit(1).minimumScaleFactor(0.6)
        return VStack(alignment: .leading, spacing: 1) {
            Text(label).arLabel(8 * s)
            Text(value).font(ARTheme.mono(12 * s, .bold)).foregroundStyle(tint)
                .lineLimit(1).minimumScaleFactor(0.6)
            if subReadout { subLine.soReadout(0.6) } else { subLine }
        }
        .padding(7 * s)
        .frame(maxWidth: .infinity, alignment: .leading)
        .arPanel(0.25, accent: ctx.accent, corners: false)
    }

    private func servo(_ name: String, _ ok: Bool) -> some View {
        HStack(spacing: 4) {
            Circle().fill(ok ? ARTheme.green : ARTheme.amber).frame(width: 5, height: 5)
            Text(name).font(ARTheme.mono(8 * ctx.s, .semibold)).foregroundStyle(ok ? ARTheme.textSoft : ARTheme.amber)
                .lineLimit(1).minimumScaleFactor(0.6)
        }
    }
}

/// Isometric device-frame axes with gravity (amber), user acceleration ×4 (accent) and
/// per-axis rotation-rate arcs.
private struct ARVectorGizmo: View {
    let r: ARReadout
    let accent: Color
    let anim: Double

    var body: some View {
        Canvas { g, size in
            let c = CGPoint(x: size.width / 2, y: size.height / 2)
            let R = min(size.width, size.height) / 2 - 6
            // Scan rings.
            g.stroke(Path(ellipseIn: CGRect(x: c.x - R, y: c.y - R, width: R * 2, height: R * 2)),
                     with: .color(accent.opacity(0.35)), lineWidth: 1)
            var scan = Path()
            scan.addArc(center: c, radius: R, startAngle: .radians(-anim * 1.2),
                        endAngle: .radians(-anim * 1.2 + 0.9), clockwise: false)
            g.stroke(scan, with: .color(accent), lineWidth: 2.5)

            // Isometric projection of device axes.
            func proj(_ x: Double, _ y: Double, _ z: Double) -> CGPoint {
                let px = (x - z) * cos(.pi / 6)
                let py = -y + (x + z) * sin(.pi / 6)
                return CGPoint(x: c.x + CGFloat(px) * R * 0.55, y: c.y + CGFloat(py) * R * 0.55)
            }
            let axes: [(String, (Double, Double, Double), Color, Double)] = [
                ("X", (1, 0, 0), ARTheme.red, r.gyroX),
                ("Y", (0, 1, 0), ARTheme.green, r.gyroY),
                ("Z", (0, 0, 1), ARTheme.cyan, r.gyroZ),
            ]
            for a in axes {
                var p = Path()
                p.move(to: c)
                let e = proj(a.1.0, a.1.1, a.1.2)
                p.addLine(to: e)
                g.stroke(p, with: .color(a.2.opacity(0.6)), lineWidth: 1.2)
                g.draw(Text(a.0).font(ARTheme.mono(9, .bold)).foregroundColor(a.2),
                       at: CGPoint(x: e.x + (e.x - c.x) * 0.15, y: e.y + (e.y - c.y) * 0.15))
                // Rotation-rate arc around the axis tip.
                let sweep = max(-1, min(1, a.3 / 3)) * 300
                if abs(sweep) > 4 {
                    var arc = Path()
                    arc.addArc(center: e, radius: 9, startAngle: .degrees(-90),
                               endAngle: .degrees(-90 + sweep), clockwise: sweep < 0)
                    g.stroke(arc, with: .color(a.2), style: StrokeStyle(lineWidth: 2, lineCap: .round))
                }
            }
            // Gravity (raw accel) and user acceleration ×4.
            let gEnd = proj(r.ax, r.ay, r.az)
            var gv = Path(); gv.move(to: c); gv.addLine(to: gEnd)
            g.stroke(gv, with: .color(ARTheme.amber), style: StrokeStyle(lineWidth: 3, lineCap: .round))
            g.fill(Path(ellipseIn: CGRect(x: gEnd.x - 4, y: gEnd.y - 4, width: 8, height: 8)), with: .color(ARTheme.amber))
            let uEnd = proj(r.userAx * 4, r.userAy * 4, r.userAz * 4)
            var uv = Path(); uv.move(to: c); uv.addLine(to: uEnd)
            g.stroke(uv, with: .color(accent), style: StrokeStyle(lineWidth: 2, lineCap: .round))
            g.draw(Text("g").font(ARTheme.mono(9, .bold)).foregroundColor(ARTheme.amber),
                   at: CGPoint(x: gEnd.x + 8, y: gEnd.y - 8))
            g.draw(Text("a×4").font(ARTheme.mono(8)).foregroundColor(accent), at: CGPoint(x: c.x, y: size.height - 6))
        }
    }
}

private struct ARSparkline: View {
    let values: [Double]
    let range: ClosedRange<Double>
    let accent: Color

    var body: some View {
        Canvas { g, size in
            let span = range.upperBound - range.lowerBound
            var base = Path()
            let y1 = size.height * CGFloat(1 - (1 - range.lowerBound) / span)
            base.move(to: CGPoint(x: 0, y: y1)); base.addLine(to: CGPoint(x: size.width, y: y1))
            g.stroke(base, with: .color(ARTheme.textMid.opacity(0.5)), style: StrokeStyle(lineWidth: 0.8, dash: [3, 3]))
            guard values.count > 1 else { return }
            let step = size.width / CGFloat(max(1, 119))
            let x0 = size.width - CGFloat(values.count - 1) * step
            var p = Path()
            for (i, v) in values.enumerated() {
                let f = (min(range.upperBound, max(range.lowerBound, v)) - range.lowerBound) / span
                let pt = CGPoint(x: x0 + CGFloat(i) * step, y: size.height * CGFloat(1 - f))
                if i == 0 { p.move(to: pt) } else { p.addLine(to: pt) }
            }
            g.stroke(p, with: .color(accent), lineWidth: 1.5)
        }
    }
}

// MARK: - 10 · Deep-Space Astrogation (sidereal time, zenith RA/Dec, sun & moon)

/// Low-precision ephemerides (sun ≈0.01°, moon ≈1° — enough for a HUD).
enum ARAstro {
    struct Sky {
        var jd: Double
        var gmstHours: Double
        var lstHours: Double
        var sunAz: Double, sunEl: Double
        var moonAz: Double, moonEl: Double
        var moonIllum: Double
    }

    static func solve(date: Date, lat: Double, lon: Double) -> Sky {
        let rad = Double.pi / 180
        let jd = date.timeIntervalSince1970 / 86400 + 2440587.5
        let n = jd - 2451545.0
        let gmstDeg = ARReadout.wrap360(280.46061837 + 360.98564736629 * n)
        let lstDeg = ARReadout.wrap360(gmstDeg + lon)
        let eps = (23.439 - 0.0000004 * n) * rad

        // Sun.
        let L = ARReadout.wrap360(280.460 + 0.9856474 * n)
        let g = ARReadout.wrap360(357.528 + 0.9856003 * n) * rad
        let lamS = (L + 1.915 * sin(g) + 0.020 * sin(2 * g)) * rad
        let sunRA = atan2(cos(eps) * sin(lamS), cos(lamS))
        let sunDec = asin(sin(eps) * sin(lamS))
        let sunHz = horizontal(ra: sunRA, dec: sunDec, lstDeg: lstDeg, lat: lat)

        // Moon.
        let Lm = ARReadout.wrap360(218.316 + 13.176396 * n)
        let Mm = ARReadout.wrap360(134.963 + 13.064993 * n) * rad
        let F = ARReadout.wrap360(93.272 + 13.229350 * n) * rad
        let lamM = (Lm + 6.289 * sin(Mm)) * rad
        let betM = 5.128 * sin(F) * rad
        let moonRA = atan2(sin(lamM) * cos(eps) - tan(betM) * sin(eps), cos(lamM))
        let moonDec = asin(sin(betM) * cos(eps) + cos(betM) * sin(eps) * sin(lamM))
        let moonHz = horizontal(ra: moonRA, dec: moonDec, lstDeg: lstDeg, lat: lat)
        let elong = acos(max(-1, min(1, cos(betM) * cos(lamM - lamS))))
        let illum = (1 - cos(elong)) / 2

        return Sky(jd: jd, gmstHours: gmstDeg / 15, lstHours: lstDeg / 15,
                   sunAz: sunHz.az, sunEl: sunHz.el,
                   moonAz: moonHz.az, moonEl: moonHz.el, moonIllum: illum)
    }

    /// Equatorial (radians) → horizontal (degrees; azimuth from north, eastward).
    private static func horizontal(ra: Double, dec: Double, lstDeg: Double, lat: Double) -> (az: Double, el: Double) {
        let rad = Double.pi / 180
        let H = (lstDeg * rad) - ra
        let phi = lat * rad
        let el = asin(sin(phi) * sin(dec) + cos(phi) * cos(dec) * cos(H))
        let az = atan2(-sin(H) * cos(dec), sin(dec) * cos(phi) - cos(dec) * sin(phi) * cos(H))
        return (ARReadout.wrap360(az / rad), el / rad)
    }

    static func hms(_ hours: Double) -> String {
        let h = (hours.truncatingRemainder(dividingBy: 24) + 24).truncatingRemainder(dividingBy: 24)
        let total = Int(h * 3600)
        return String(format: "%02dh%02dm%02ds", total / 3600, (total / 60) % 60, total % 60)
    }
}

struct ARAstrogationDisplay: View {
    let ctx: ARContext

    var body: some View {
        let r = ctx.r, s = ctx.s
        let sky = ARAstro.solve(date: r.now, lat: r.lat, lon: r.lon)
        let domeD = max(120, min(ctx.size.width * 0.6, ctx.size.height * 0.42))
        VStack(spacing: 8 * s) {
            ARStatusRow(ctx: ctx, trailing: L("UTC \(utc(r.now))"))
            ARSectionTitle(title: L("ASTROGATION"), trailing: L("LOW-PRECISION EPHEMERIS"), accent: ctx.accent, s: s)

            HStack(alignment: .top, spacing: 8 * s) {
                ZStack {
                    ARSkyDome(r: r, sky: r.hasFix ? sky : nil, accent: ctx.accent)
                    if !r.hasFix {
                        Text(L("SKY SOLUTION\nNEEDS A FIX")).multilineTextAlignment(.center)
                            .font(ARTheme.mono(9 * s, .bold)).foregroundStyle(ARTheme.amber)
                            .padding(5).background(ARTheme.deepBg.opacity(0.7), in: RoundedRectangle(cornerRadius: 4))
                    }
                }
                .frame(width: domeD, height: domeD)
                .accessibilityElement()
                .accessibilityLabel(r.hasFix
                                    ? LF("Sun azimuth %.0f, elevation %.0f degrees", sky.sunAz, sky.sunEl)
                                    : L("Sky dome waiting for location fix"))
                .soReactive()

                VStack(spacing: 5 * s) {
                    ARDataCell(label: L("JULIAN DATE"), value: String(format: "%.4f", sky.jd), accent: ctx.accent, s: s)
                    ARDataCell(label: L("GMST"), value: ARAstro.hms(sky.gmstHours), accent: ctx.accent, s: s)
                    ARDataCell(label: L("LST"), value: r.hasFix ? ARAstro.hms(sky.lstHours) : "--", accent: ctx.accent, s: s)
                }
                .frame(maxWidth: .infinity)
            }

            if r.hasFix {
                ARDatumGrid(items: items(r, sky), columns: 2, accent: ctx.accent, s: s)
            } else {
                ARAcquiringView(r: r, anim: ctx.anim, s: s)
                    .padding(10 * s).arPanel(0.25, accent: ARGeoStyle.color(r.fixState))
            }
            Spacer(minLength: 0)
        }
    }

    private func items(_ r: ARReadout, _ sky: ARAstro.Sky) -> [ARDatum] {
        var list: [ARDatum] = [
            ARDatum(label: L("LAT (DMS)"), value: ARFmt.dms(r.lat, pos: "N", neg: "S")),
            ARDatum(label: L("LON (DMS)"), value: ARFmt.dms(r.lon, pos: "E", neg: "W")),
            ARDatum(label: L("ZENITH RA"), value: ARAstro.hms(sky.lstHours)),
            ARDatum(label: L("ZENITH DEC"), value: String(format: "%+.3f°", r.lat)),
            ARDatum(label: L("SUN AZ / EL"), value: String(format: "%03.0f° / %+.1f°", sky.sunAz, sky.sunEl),
                    tint: sky.sunEl > 0 ? ARTheme.yellow : ARTheme.textMid),
            ARDatum(label: L("MOON AZ / EL ≈"), value: String(format: "%03.0f° / %+.0f° · %.0f%%",
                                                         sky.moonAz, sky.moonEl, sky.moonIllum * 100),
                    tint: sky.moonEl > 0 ? ARTheme.ice : ARTheme.textMid),
        ]
        if r.headingValid {
            let rel = ARReadout.angleDiff(sky.sunAz, r.heading)
            list.append(ARDatum(label: L("SUN BEARING"),
                                value: abs(rel) < 2 ? L("DEAD AHEAD") : LF("TURN %.0f° %@", abs(rel), rel > 0 ? "R" : "L"),
                                tint: ARTheme.yellow))
        }
        if r.altitudeValid {
            list.append(ARDatum(label: L("ALT MSL / ELL"),
                                value: SOU.value(r.altitude, .length, digits: 0) + " / "
                                    + SOU.text(r.ellipsoidalAltitude, .length, digits: 0)))
        }
        return list
    }

    private func utc(_ d: Date) -> String {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC") ?? .current
        let c = cal.dateComponents([.hour, .minute, .second], from: d)
        return String(format: "%02d:%02d:%02d", c.hour ?? 0, c.minute ?? 0, c.second ?? 0)
    }
}

/// Heading-up polar sky plot: centre = zenith, rim = horizon.
private struct ARSkyDome: View {
    let r: ARReadout
    let sky: ARAstro.Sky?
    let accent: Color

    var body: some View {
        Canvas { g, size in
            let c = CGPoint(x: size.width / 2, y: size.height / 2)
            let R = min(size.width, size.height) / 2 - 12
            let hdg = r.headingValid ? r.heading : 0
            g.fill(Path(ellipseIn: CGRect(x: c.x - R, y: c.y - R, width: R * 2, height: R * 2)),
                   with: .radialGradient(Gradient(colors: [accent.opacity(0.12), accent.opacity(0.02)]),
                                         center: c, startRadius: 0, endRadius: R))
            for el in [0.0, 30, 60] {
                let rr = R * CGFloat((90 - el) / 90)
                g.stroke(Path(ellipseIn: CGRect(x: c.x - rr, y: c.y - rr, width: rr * 2, height: rr * 2)),
                         with: .color(accent.opacity(el == 0 ? 0.7 : 0.25)),
                         style: StrokeStyle(lineWidth: el == 0 ? 1.4 : 0.8, dash: el == 0 ? [] : [3, 4]))
            }
            func point(az: Double, el: Double) -> CGPoint {
                let rr = R * CGFloat((90 - max(-10, el)) / 90)
                let a = Angle.degrees(az - hdg - 90).radians
                return CGPoint(x: c.x + rr * cos(a), y: c.y + rr * sin(a))
            }
            for (i, name) in ["N", "E", "S", "W"].enumerated() {
                let a = Angle.degrees(Double(i) * 90 - hdg - 90).radians
                g.draw(Text(name).font(ARTheme.mono(10, .heavy)).foregroundColor(i == 0 ? ARTheme.red : accent),
                       at: CGPoint(x: c.x + (R + 7) * cos(a), y: c.y + (R + 7) * sin(a)))
            }
            if let sky {
                // Sun.
                let sp = point(az: sky.sunAz, el: sky.sunEl)
                let up = sky.sunEl > 0
                g.fill(Path(ellipseIn: CGRect(x: sp.x - 6, y: sp.y - 6, width: 12, height: 12)),
                       with: .color(ARTheme.yellow.opacity(up ? 1 : 0.35)))
                for k in 0..<8 {
                    let a = Double(k) * .pi / 4
                    var ray = Path()
                    ray.move(to: CGPoint(x: sp.x + 8 * cos(a), y: sp.y + 8 * sin(a)))
                    ray.addLine(to: CGPoint(x: sp.x + 12 * cos(a), y: sp.y + 12 * sin(a)))
                    g.stroke(ray, with: .color(ARTheme.yellow.opacity(up ? 0.9 : 0.3)), lineWidth: 1)
                }
                // Moon (lit fraction as fill alpha).
                let mp = point(az: sky.moonAz, el: sky.moonEl)
                let mup = sky.moonEl > 0
                let mRect = CGRect(x: mp.x - 5, y: mp.y - 5, width: 10, height: 10)
                g.fill(Path(ellipseIn: mRect), with: .color(ARTheme.ice.opacity((mup ? 0.25 : 0.1) + 0.7 * sky.moonIllum * (mup ? 1 : 0.4))))
                g.stroke(Path(ellipseIn: mRect), with: .color(ARTheme.ice.opacity(mup ? 0.9 : 0.35)), lineWidth: 1)
            }
            // Camera boresight (heading-up → always straight up the plot at its elevation).
            let bp = point(az: hdg, el: r.pitch)
            var bx = Path()
            bx.move(to: CGPoint(x: bp.x - 8, y: bp.y)); bx.addLine(to: CGPoint(x: bp.x + 8, y: bp.y))
            bx.move(to: CGPoint(x: bp.x, y: bp.y - 8)); bx.addLine(to: CGPoint(x: bp.x, y: bp.y + 8))
            g.stroke(bx, with: .color(ARTheme.green), lineWidth: 1.6)
            g.stroke(Path(ellipseIn: CGRect(x: bp.x - 5, y: bp.y - 5, width: 10, height: 10)),
                     with: .color(ARTheme.green), lineWidth: 1)
            g.draw(Text(L("ZENITH")).font(ARTheme.mono(7)).foregroundColor(ARTheme.textMid), at: CGPoint(x: c.x, y: c.y + 8))
        }
    }
}
