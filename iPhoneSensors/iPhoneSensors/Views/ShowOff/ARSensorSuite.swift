import SwiftUI
import UIKit
import AVFoundation
import CoreLocation

// MARK: - Augmented Reality · Sensor Suite
//
// Faithful native recreation of the "Sensor Suite" Claude Design handoff
// (futuristic-sensor-dashboard-ui / Sensor Suite.dc.html): three swipeable,
// camera-backed instrument clusters — Spacecraft Cockpit, Racing Telemetry and
// an AR/VR Heads-Up — rendering live GPS / altitude / magnetometer / gyroscope /
// accelerometer readings over the rear camera feed.
//
// The web prototype animated a shared *simulated* sensor field; here every value
// is wired to the real `MotionSensorManager` + `LocationSensorManager` (the few
// car-specific readouts — RPM, gear, throttle, brake — are derived from GPS speed
// and user-acceleration since the iPhone exposes no engine telemetry).
//
// Self-contained in one file on purpose: the project's `project.pbxproj` is
// hand-authored, so a single new source file means a single set of manual edits.

// MARK: Palette + type tokens (mirrors the design's purple/magenta canvas)

enum ARTheme {
    static func hex(_ value: UInt32, _ alpha: Double = 1) -> Color {
        Color(.sRGB,
              red: Double((value >> 16) & 0xFF) / 255,
              green: Double((value >> 8) & 0xFF) / 255,
              blue: Double(value & 0xFF) / 255,
              opacity: alpha)
    }

    static let deepBg   = hex(0x07020E)
    static let screenBg = hex(0x08030F)
    static let magenta  = hex(0xFF3DF0)
    static let purple   = hex(0xB14CFF)
    static let textHi   = hex(0xF3E9FF)
    static let textMid  = hex(0x9A7FB8)
    static let textSoft = hex(0xCDB6EE)
    static let valueCy  = hex(0xCDEBFF)
    static let green    = hex(0x3DFF9E)
    static let yellow   = hex(0xFFD60A)
    static let red      = hex(0xFF5A7A)

    static func panelBorder(_ a: Double = 0.22) -> Color { hex(0xB14CFF, a) }
    static let panelFill = hex(0x160926, 0.55)

    /// Share Tech Mono → SF Mono; Chakra Petch → SF Rounded. The bundled webfonts
    /// aren't shipped, so we approximate their geometry with system designs.
    static func mono(_ size: CGFloat, _ weight: Font.Weight = .semibold) -> Font {
        .system(size: size, weight: weight, design: .monospaced)
    }
    static func display(_ size: CGFloat, _ weight: Font.Weight = .bold) -> Font {
        .system(size: size, weight: weight, design: .rounded)
    }
}

// MARK: - Live readout derived from the real sensor managers

struct ARReadout {
    var pitch: Double = 0        // degrees
    var roll: Double = 0         // degrees
    var heading: Double = 0      // degrees, true (falls back to magnetic)
    var lat: Double = 0
    var lon: Double = 0
    var altitude: Double = 0     // metres (GPS)
    var speedKmh: Double = 0
    var velMs: Double = 0
    var vSpeed: Double = 0       // m/s (barometric climb rate)
    var ax: Double = 0           // raw accelerometer, g
    var ay: Double = 0
    var az: Double = 0
    var gLat: Double = 0         // user acceleration, g
    var gLon: Double = 0
    var hasFix: Bool = false

    var gTotal: Double { (gLat * gLat + gLon * gLon).squareRoot() }
    var rpm: Double { 2400 + (min(speedKmh, 300) / 300) * 5600 }
    var gear: Int {
        switch speedKmh {
        case ..<6: return 1
        case ..<45: return 2
        case ..<95: return 3
        case ..<150: return 4
        case ..<215: return 5
        default: return 6
        }
    }
    var throttle: Double { min(1, max(0, gLon) * 1.4) }
    var brake: Double { min(1, max(0, -gLon) * 1.6) }

    var cardinal: String {
        ["N","NE","E","SE","S","SW","W","NW"][Int((heading / 45).rounded()) % 8]
    }

    init() {}

    @MainActor
    init(motion: MotionSensorManager, location: LocationSensorManager, vSpeed: Double) {
        let deg = 180.0 / .pi
        pitch = motion.pitch * deg
        roll = motion.roll * deg
        let h = location.trueHeading >= 0 ? location.trueHeading : location.magneticHeading
        heading = (h.truncatingRemainder(dividingBy: 360) + 360).truncatingRemainder(dividingBy: 360)
        lat = location.latitude
        lon = location.longitude
        altitude = location.altitude
        velMs = max(0, location.speed)
        speedKmh = velMs * 3.6
        self.vSpeed = vSpeed
        ax = motion.accX; ay = motion.accY; az = motion.accZ
        gLat = motion.userAccX; gLon = motion.userAccY
        hasFix = location.isAuthorized && location.horizontalAccuracy > 0
    }
}

// MARK: - Camera backdrop (own capture session — CameraSensorManager only probes capabilities)

final class ARCameraController: ObservableObject {
    enum Status { case idle, live, denied, unavailable }
    @Published var status: Status = .idle

    let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "com.1moby.allsensors.ar.camera")
    private var configured = false

    func start() {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            configureAndRun()
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
                granted ? self?.configureAndRun() : self?.publish(.denied)
            }
        default:
            publish(.denied)
        }
    }

    func stop() {
        queue.async { [weak self] in
            guard let self, self.session.isRunning else { return }
            self.session.stopRunning()
        }
    }

    private func publish(_ s: Status) {
        DispatchQueue.main.async { [weak self] in self?.status = s }
    }

    private func configureAndRun() {
        queue.async { [weak self] in
            guard let self else { return }
            if !self.configured {
                self.session.beginConfiguration()
                self.session.sessionPreset = .high
                let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back)
                    ?? AVCaptureDevice.default(for: .video)
                guard let device,
                      let input = try? AVCaptureDeviceInput(device: device),
                      self.session.canAddInput(input) else {
                    self.session.commitConfiguration()
                    self.publish(.unavailable)
                    return
                }
                self.session.addInput(input)
                self.session.commitConfiguration()
                self.configured = true
            }
            if !self.session.isRunning { self.session.startRunning() }
            self.publish(.live)
        }
    }
}

struct ARCameraPreview: UIViewRepresentable {
    let session: AVCaptureSession

    func makeUIView(context: Context) -> PreviewView {
        let view = PreviewView()
        view.previewLayer.session = session
        view.previewLayer.videoGravity = .resizeAspectFill
        return view
    }

    func updateUIView(_ uiView: PreviewView, context: Context) {}

    final class PreviewView: UIView {
        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
        var previewLayer: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
    }
}

// MARK: - Shared HUD primitives

/// Status bar atom: glowing dot + label.
private struct ARLiveDot: View {
    var color: Color
    var label: String
    var size: CGFloat = 6

    var body: some View {
        HStack(spacing: 5) {
            Circle()
                .fill(color)
                .frame(width: size, height: size)
                .shadow(color: color, radius: 4)
            Text(label)
                .font(ARTheme.mono(10, .semibold))
                .tracking(1.4)
                .foregroundStyle(color)
        }
    }
}

/// Bordered glass panel used across the clusters.
private struct ARPanel: ViewModifier {
    var border: Double = 0.22
    func body(content: Content) -> some View {
        content
            .background(ARTheme.panelFill, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(ARTheme.panelBorder(border), lineWidth: 1)
            )
    }
}

private extension View {
    func arPanel(_ border: Double = 0.22) -> some View { modifier(ARPanel(border: border)) }
    func arLabel() -> some View {
        font(ARTheme.mono(10, .semibold))
            .tracking(2)
            .foregroundStyle(ARTheme.textMid)
    }
}

/// Scrolling compass tape — fixed centre, ticks every 5°, cardinals every 30°.
private struct ARCompassTape: View {
    var heading: Double
    var span: Double = 120

    var body: some View {
        Canvas { ctx, size in
            let pxPerDeg = size.width / span
            let start = heading - span / 2
            let end = heading + span / 2
            var d = (start / 5).rounded(.up) * 5
            while d <= end {
                let x = (d - start) * pxPerDeg
                let deg = ((Int(d.rounded()) % 360) + 360) % 360
                let major = deg % 30 == 0
                let cardinal = deg % 90 == 0
                let tickH: CGFloat = major ? 14 : 7
                var line = Path()
                line.move(to: CGPoint(x: x, y: size.height))
                line.addLine(to: CGPoint(x: x, y: size.height - tickH))
                ctx.stroke(line,
                           with: .color(cardinal ? ARTheme.magenta : ARTheme.textHi.opacity(0.4)),
                           lineWidth: 1)
                if major {
                    let label = ["N","E","S","W"][((deg / 90) % 4 + 4) % 4]
                    let text = deg % 90 == 0 ? label : "\(deg)"
                    let resolved = ctx.resolve(Text(text)
                        .font(ARTheme.mono(10))
                        .foregroundStyle(ARTheme.textMid))
                    ctx.draw(resolved, at: CGPoint(x: x, y: 6))
                }
                d += 5
            }
        }
        .overlay(alignment: .top) {
            ARTopMarker()
        }
    }
}

private struct ARTopMarker: View {
    var color: Color = ARTheme.magenta
    var body: some View {
        ARTriangle()
            .fill(color)
            .frame(width: 12, height: 9)
    }
}

private struct ARTriangle: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: rect.midX, y: rect.maxY))
        p.addLine(to: CGPoint(x: rect.minX, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        p.closeSubpath()
        return p
    }
}

/// Artificial-horizon attitude disk (pitch + roll).
private struct ARArtificialHorizon: View {
    var pitch: Double
    var roll: Double
    var diameter: CGFloat = 200

    var body: some View {
        ZStack {
            // Sky / ground, translated by pitch and rotated by roll.
            ZStack {
                VStack(spacing: 0) {
                    LinearGradient(colors: [ARTheme.hex(0x5A23A3), ARTheme.hex(0x7B2FD1)],
                                   startPoint: .top, endPoint: .bottom)
                    LinearGradient(colors: [ARTheme.hex(0x1C0A32), ARTheme.hex(0x0A0414)],
                                   startPoint: .top, endPoint: .bottom)
                }
                .overlay(alignment: .center) {
                    Rectangle()
                        .fill(ARTheme.magenta)
                        .frame(height: 2)
                        .shadow(color: ARTheme.magenta, radius: 6)
                }
                .overlay(alignment: .center) {
                    VStack(spacing: 0) {
                        ForEach([-20, -10, 10, 20], id: \.self) { p in
                            pitchRung(p)
                                .offset(y: CGFloat(-p) * 4 - CGFloat(p > 0 ? -1 : 1))
                        }
                    }
                }
                .frame(width: diameter * 1.9, height: diameter * 1.9)
                .offset(y: CGFloat(pitch) * 4)
                .rotationEffect(.degrees(-roll))
            }
            .frame(width: diameter, height: diameter)
            .clipShape(Circle())

            // Fixed aircraft symbol.
            HStack(spacing: 9) {
                Rectangle().fill(ARTheme.yellow).frame(width: 24, height: 3)
                Circle().stroke(ARTheme.yellow, lineWidth: 2).frame(width: 9, height: 9)
                Rectangle().fill(ARTheme.yellow).frame(width: 24, height: 3)
            }
            .shadow(color: ARTheme.yellow, radius: 4)
        }
        .frame(width: diameter, height: diameter)
        .overlay(
            Circle().strokeBorder(ARTheme.purple.opacity(0.45), lineWidth: 2)
        )
        .overlay(alignment: .top) { ARTopMarker().padding(.top, 7) }
        .shadow(color: ARTheme.purple.opacity(0.35), radius: 15)
    }

    private func pitchRung(_ p: Int) -> some View {
        HStack {
            Rectangle().fill(ARTheme.textHi.opacity(0.55)).frame(height: 1)
        }
        .frame(width: p % 20 == 0 ? diameter * 0.32 : diameter * 0.2)
        .padding(.vertical, 14)
    }
}

/// 270° racing speed gauge with needle + redline ticks.
private struct ARSpeedGauge: View {
    var speed: Double
    var maxSpeed: Double = 300
    var diameter: CGFloat = 240

    var body: some View {
        Canvas { ctx, size in
            let c = CGPoint(x: size.width / 2, y: size.height / 2)
            let r = size.width / 2 - 18
            let sweep = 270.0
            let frac = min(max(speed / maxSpeed, 0), 1)

            // Track arc.
            ctx.stroke(arc(center: c, radius: r, start: 135, sweep: sweep),
                       with: .color(ARTheme.purple.opacity(0.16)),
                       style: StrokeStyle(lineWidth: 9, lineCap: .round))
            // Progress arc.
            ctx.stroke(arc(center: c, radius: r, start: 135, sweep: sweep * frac),
                       with: .color(ARTheme.magenta),
                       style: StrokeStyle(lineWidth: 9, lineCap: .round))

            // Ticks.
            for i in 0...10 {
                let a = Angle.degrees(135 + Double(i) * 27).radians
                let big = i % 2 == 0
                let r1 = r + 6
                let r2 = r + (big ? -8 : -3)
                var tick = Path()
                tick.move(to: CGPoint(x: c.x + r1 * cos(a), y: c.y + r1 * sin(a)))
                tick.addLine(to: CGPoint(x: c.x + r2 * cos(a), y: c.y + r2 * sin(a)))
                ctx.stroke(tick,
                           with: .color(i >= 9 ? ARTheme.red : ARTheme.textHi.opacity(0.55)),
                           lineWidth: big ? 2.5 : 1.5)
            }

            // Needle.
            let na = Angle.degrees(135 + frac * sweep).radians
            var needle = Path()
            needle.move(to: c)
            needle.addLine(to: CGPoint(x: c.x + (r - 14) * cos(na), y: c.y + (r - 14) * sin(na)))
            ctx.stroke(needle, with: .color(ARTheme.yellow),
                       style: StrokeStyle(lineWidth: 3, lineCap: .round))
            ctx.fill(Path(ellipseIn: CGRect(x: c.x - 8, y: c.y - 8, width: 16, height: 16)),
                     with: .color(ARTheme.hex(0x1A0A2E)))
            ctx.stroke(Path(ellipseIn: CGRect(x: c.x - 8, y: c.y - 8, width: 16, height: 16)),
                       with: .color(ARTheme.yellow), lineWidth: 2)
        }
        .frame(width: diameter, height: diameter)
        .ignoresSafeArea(.all, edges: [])
        .overlay(speedGaugeOverlay)
    }

    private var speedGaugeOverlay: some View { Color.clear }

    private func arc(center: CGPoint, radius: CGFloat, start: Double, sweep: Double) -> Path {
        var p = Path()
        p.addArc(center: center, radius: radius,
                 startAngle: .degrees(start), endAngle: .degrees(start + sweep),
                 clockwise: false)
        return p
    }
}

/// Vertical sliding tape (SPD / ALT) for the HUD.
private struct ARVerticalTape: View {
    var value: Double
    var step: Double
    var format: (Double) -> String

    var body: some View {
        let rowH: CGFloat = 22
        let base = (value / step).rounded() * step
        let offset = CGFloat((value - base) / step) * rowH
        VStack(spacing: 0) {
            ForEach((-5...5).reversed(), id: \.self) { i in
                let v = base + Double(i) * step
                let cur = i == 0
                Text(format(v))
                    .font(ARTheme.mono(cur ? 16 : 12, cur ? .bold : .regular))
                    .foregroundStyle(cur ? .white : ARTheme.textHi.opacity(0.4))
                    .shadow(color: cur ? ARTheme.magenta.opacity(0.7) : .clear, radius: 6)
                    .frame(height: rowH)
            }
        }
        .offset(y: offset)
    }
}

/// Fighter-style pitch ladder + horizon for the HUD centre.
private struct ARPitchLadder: View {
    var pitch: Double
    var roll: Double

    var body: some View {
        ZStack {
            Rectangle()
                .fill(ARTheme.magenta)
                .frame(height: 2)
                .shadow(color: ARTheme.magenta, radius: 5)
                .padding(.horizontal, 14)
            ForEach([20, 10, -10, -20], id: \.self) { p in
                HStack {
                    Rectangle().fill(ARTheme.magenta.opacity(0.5)).frame(width: 26, height: 1)
                    Text((p > 0 ? "+" : "") + "\(p)")
                        .font(ARTheme.mono(9))
                        .foregroundStyle(ARTheme.magenta.opacity(0.85))
                    Spacer()
                    Text((p > 0 ? "+" : "") + "\(p)")
                        .font(ARTheme.mono(9))
                        .foregroundStyle(ARTheme.magenta.opacity(0.85))
                    Rectangle().fill(ARTheme.magenta.opacity(0.5)).frame(width: 26, height: 1)
                }
                .padding(.horizontal, 28)
                .offset(y: CGFloat(-p) * 5)
            }
        }
        .offset(y: CGFloat(pitch) * 5)
        .rotationEffect(.degrees(-roll))
    }
}

// MARK: - Scanline + grid overlays

private struct ARScanlines: View {
    var opacity: Double = 0.5
    var body: some View {
        GeometryReader { geo in
            let line: CGFloat = 3
            Path { p in
                var y: CGFloat = 0
                while y < geo.size.height {
                    p.addRect(CGRect(x: 0, y: y, width: geo.size.width, height: 1))
                    y += line
                }
            }
            .fill(Color.black.opacity(opacity))
        }
        .allowsHitTesting(false)
    }
}

private struct ARSynthwaveGrid: View {
    var body: some View {
        GeometryReader { geo in
            ZStack {
                // Sun glow.
                Circle()
                    .fill(RadialGradient(colors: [ARTheme.magenta.opacity(0.5),
                                                  ARTheme.purple.opacity(0.15),
                                                  .clear],
                                         center: .center, startRadius: 0, endRadius: 80))
                    .frame(width: 160, height: 160)
                    .position(x: geo.size.width / 2, y: geo.size.height * 0.30)
                    .blur(radius: 2)

                // Perspective grid floor.
                GridFloor()
                    .stroke(ARTheme.magenta.opacity(0.55), lineWidth: 1)
                    .frame(width: geo.size.width * 1.6, height: geo.size.height * 0.46)
                    .rotation3DEffect(.degrees(68), axis: (x: 1, y: 0, z: 0),
                                      anchor: .bottom, perspective: 0.5)
                    .position(x: geo.size.width / 2, y: geo.size.height * 0.78)
                    .opacity(0.55)
            }
        }
        .allowsHitTesting(false)
    }
}

private struct GridFloor: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        let cols = 12, rows = 8
        for i in 0...cols {
            let x = rect.width / CGFloat(cols) * CGFloat(i)
            p.move(to: CGPoint(x: x, y: 0))
            p.addLine(to: CGPoint(x: x, y: rect.height))
        }
        for j in 0...rows {
            let y = rect.height / CGFloat(rows) * CGFloat(j)
            p.move(to: CGPoint(x: 0, y: y))
            p.addLine(to: CGPoint(x: rect.width, y: y))
        }
        return p
    }
}

// MARK: - Dashboard 01 · Spacecraft Cockpit

private struct ARSpacecraftDashboard: View {
    let readout: ARReadout
    let elapsed: TimeInterval
    let clock: String
    let camLabel: String

    var body: some View {
        VStack(spacing: 13) {
            // Status row.
            HStack {
                Text(clock).font(ARTheme.mono(13, .semibold)).foregroundStyle(ARTheme.textSoft)
                Spacer()
                ARLiveDot(color: ARTheme.green, label: camLabel)
                HStack(spacing: 4) {
                    Text("SAT \(readout.hasFix ? 11 : 0)")
                        .font(ARTheme.mono(11)).foregroundStyle(ARTheme.textMid)
                    HStack(alignment: .bottom, spacing: 2) {
                        ForEach([4, 7, 10], id: \.self) { h in
                            Rectangle().fill(ARTheme.textMid)
                                .frame(width: 3, height: CGFloat(readout.hasFix ? h : 2))
                        }
                    }
                }
            }

            sectionTitle("ORBITAL ATTITUDE", trailing: "MET " + metClock(elapsed))

            // Artificial horizon with pitch/roll labels.
            HStack(alignment: .center) {
                attitudeReadout("PITCH", String(format: "%.1f°", readout.pitch))
                Spacer()
                attitudeReadout("ROLL", String(format: "%.1f°", readout.roll))
            }
            .overlay(ARArtificialHorizon(pitch: readout.pitch, roll: readout.roll, diameter: 200))
            .frame(height: 220)

            // Velocity + vertical speed.
            HStack(spacing: 11) {
                metricCard("VELOCITY · m/s", String(format: "%.1f", readout.velMs), ARTheme.textHi)
                metricCard("V·SPEED · m/s",
                           String(format: "%+.2f", readout.vSpeed), ARTheme.magenta)
            }

            // Compass strip.
            VStack(spacing: 4) {
                HStack(spacing: 6) {
                    Text(String(format: "%03d°", Int(readout.heading)))
                        .font(ARTheme.display(18, .bold)).foregroundStyle(ARTheme.textHi)
                    Text(readout.cardinal)
                        .font(ARTheme.mono(13)).foregroundStyle(ARTheme.purple)
                }
                ARCompassTape(heading: readout.heading)
                    .frame(height: 30)
                    .padding(.horizontal, 14)
            }
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity)
            .arPanel()

            // GPS grid.
            HStack(spacing: 11) {
                gpsCard("LAT", String(format: "%.5f°", readout.lat))
                gpsCard("LON", String(format: "%.5f°", readout.lon))
                gpsCard("ALT·m", String(format: "%.0f", readout.altitude))
            }

            Spacer(minLength: 0)

            // Accel footer.
            HStack {
                ARLiveDot(color: ARTheme.green, label: readout.hasFix ? "GPS LOCK" : "NO FIX")
                Spacer()
                Text(String(format: "ACC %.2f · %.2f · %.2f g", readout.ax, readout.ay, readout.az))
                    .font(ARTheme.mono(11)).foregroundStyle(ARTheme.textMid)
            }
            .padding(.top, 11)
            .overlay(alignment: .top) {
                Rectangle().fill(ARTheme.purple.opacity(0.18)).frame(height: 1)
            }
        }
    }

    private func sectionTitle(_ title: String, trailing: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title).font(ARTheme.display(14, .bold)).tracking(4)
                .foregroundStyle(ARTheme.magenta)
            Spacer()
            Text(trailing).font(ARTheme.mono(12)).foregroundStyle(ARTheme.textMid)
        }
    }

    private func attitudeReadout(_ label: String, _ value: String) -> some View {
        VStack(spacing: 2) {
            Text(label).font(ARTheme.mono(11)).tracking(2).foregroundStyle(ARTheme.textMid)
            Text(value).font(ARTheme.display(22, .semibold)).foregroundStyle(ARTheme.textHi)
        }
    }

    private func metricCard(_ label: String, _ value: String, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).arLabel()
            Text(value).font(ARTheme.display(30, .semibold)).foregroundStyle(color)
        }
        .padding(.horizontal, 13).padding(.vertical, 11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .arPanel()
    }

    private func gpsCard(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label).arLabel()
            Text(value).font(ARTheme.mono(15)).foregroundStyle(ARTheme.valueCy)
                .lineLimit(1).minimumScaleFactor(0.7)
        }
        .padding(.horizontal, 12).padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .arPanel()
    }
}

// MARK: - Dashboard 02 · Racing Telemetry

private struct ARRacingDashboard: View {
    let readout: ARReadout
    let elapsed: TimeInterval
    let clock: String
    let camLabel: String

    var body: some View {
        VStack(spacing: 13) {
            HStack {
                Text(clock).font(ARTheme.mono(13, .semibold)).foregroundStyle(ARTheme.textSoft)
                Spacer()
                ARLiveDot(color: ARTheme.green, label: camLabel)
                HStack(spacing: 5) {
                    Text("REC").font(ARTheme.mono(11)).foregroundStyle(ARTheme.textMid)
                    Circle().fill(ARTheme.red).frame(width: 7, height: 7)
                        .shadow(color: ARTheme.red, radius: 4)
                        .opacity(blink)
                }
            }

            HStack(alignment: .firstTextBaseline) {
                Text("TRACK TELEMETRY").font(ARTheme.display(14, .bold)).tracking(4)
                    .foregroundStyle(ARTheme.magenta)
                Spacer()
                Text("LAP " + lapClock(elapsed)).font(ARTheme.mono(12))
                    .foregroundStyle(ARTheme.textMid)
            }

            // RPM tach.
            VStack(spacing: 8) {
                HStack {
                    Text("ENGINE · RPM").arLabel()
                    Spacer()
                    Text(String(format: "%.1fk", readout.rpm / 1000))
                        .font(ARTheme.display(14, .semibold)).foregroundStyle(ARTheme.textHi)
                }
                ARRpmTach(fraction: min(readout.rpm, 8000) / 8000)
                    .frame(height: 22)
            }
            .padding(.horizontal, 13).padding(.vertical, 11)
            .frame(maxWidth: .infinity)
            .arPanel()

            // Speed gauge with overlaid digits.
            ZStack {
                ARSpeedGauge(speed: readout.speedKmh)
                VStack(spacing: 2) {
                    Text("\(Int(readout.speedKmh))")
                        .font(ARTheme.display(58, .bold)).foregroundStyle(ARTheme.textHi)
                        .shadow(color: ARTheme.magenta.opacity(0.5), radius: 18)
                    Text("KM / H").font(ARTheme.mono(11)).tracking(4).foregroundStyle(ARTheme.textMid)
                    HStack(spacing: 6) {
                        Text("GEAR").font(ARTheme.mono(10)).tracking(1.6).foregroundStyle(ARTheme.textMid)
                        Text("\(readout.gear)").font(ARTheme.display(20, .bold))
                            .foregroundStyle(ARTheme.magenta)
                    }
                    .padding(.horizontal, 12).padding(.vertical, 4)
                    .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(ARTheme.magenta.opacity(0.4)))
                    .background(ARTheme.magenta.opacity(0.1), in: RoundedRectangle(cornerRadius: 8))
                    .padding(.top, 6)
                }
            }
            .frame(height: 248)

            // G-force + pedals.
            HStack(spacing: 11) {
                VStack(spacing: 6) {
                    HStack {
                        Text("G-FORCE").font(ARTheme.mono(10)).tracking(1.8).foregroundStyle(ARTheme.textMid)
                        Spacer()
                        Text(String(format: "%.2fg", readout.gTotal))
                            .font(ARTheme.display(13, .semibold)).foregroundStyle(ARTheme.textHi)
                    }
                    ARGForcePad(gLat: readout.gLat, gLon: readout.gLon)
                        .frame(width: 106, height: 106)
                }
                .padding(10)
                .frame(width: 128)
                .arPanel()

                VStack(spacing: 12) {
                    pedal("THROTTLE", readout.throttle, ARTheme.magenta,
                          [ARTheme.purple, ARTheme.magenta])
                    pedal("BRAKE", readout.brake, ARTheme.red,
                          [ARTheme.magenta, ARTheme.red])
                }
                .frame(maxWidth: .infinity)
            }

            Spacer(minLength: 0)

            HStack {
                Text(String(format: "HDG %03d° %@", Int(readout.heading), readout.cardinal))
                    .font(ARTheme.mono(11)).foregroundStyle(ARTheme.textMid)
                Spacer()
                Text(String(format: "ALT %.0f m", readout.altitude))
                    .font(ARTheme.mono(11)).foregroundStyle(ARTheme.textMid)
            }
            .padding(.top, 11)
            .overlay(alignment: .top) {
                Rectangle().fill(ARTheme.purple.opacity(0.18)).frame(height: 1)
            }
        }
    }

    private var blink: Double { (sin(elapsed * 5) + 1) / 2 * 0.75 + 0.25 }

    private func pedal(_ label: String, _ value: Double, _ valueColor: Color, _ fill: [Color]) -> some View {
        VStack(spacing: 5) {
            HStack {
                Text(label).font(ARTheme.mono(10)).tracking(1.8).foregroundStyle(ARTheme.textMid)
                Spacer()
                Text("\(Int(value * 100))%").font(ARTheme.mono(10)).foregroundStyle(valueColor)
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(ARTheme.purple.opacity(0.14))
                    Capsule()
                        .fill(LinearGradient(colors: fill, startPoint: .leading, endPoint: .trailing))
                        .frame(width: geo.size.width * value)
                }
            }
            .frame(height: 10)
        }
    }
}

private struct ARRpmTach: View {
    var fraction: Double
    var body: some View {
        GeometryReader { geo in
            HStack(alignment: .bottom, spacing: 2) {
                ForEach(0..<24, id: \.self) { i in
                    let on = Double(i) / 24 <= fraction
                    let color = i >= 20 ? ARTheme.red : i >= 16 ? ARTheme.yellow : ARTheme.magenta
                    RoundedRectangle(cornerRadius: 2)
                        .fill(on ? color : ARTheme.purple.opacity(0.14))
                        .frame(height: 8 + CGFloat(i) * 0.5)
                        .shadow(color: on ? color.opacity(0.8) : .clear, radius: 3)
                }
            }
            .frame(height: geo.size.height, alignment: .bottom)
        }
    }
}

private struct ARGForcePad: View {
    var gLat: Double
    var gLon: Double
    var body: some View {
        GeometryReader { geo in
            let r = geo.size.width / 2
            let gx = max(-1, min(1, gLat / 2))
            let gy = max(-1, min(1, gLon / 2))
            ZStack {
                Circle().strokeBorder(ARTheme.purple.opacity(0.3), lineWidth: 1)
                    .background(Circle().fill(
                        RadialGradient(colors: [ARTheme.purple.opacity(0.08), .clear],
                                       center: .center, startRadius: 0, endRadius: r)))
                Rectangle().fill(ARTheme.purple.opacity(0.25)).frame(width: 1)
                Rectangle().fill(ARTheme.purple.opacity(0.25)).frame(height: 1)
                Circle().strokeBorder(ARTheme.purple.opacity(0.3),
                                      style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                    .frame(width: r, height: r)
                Circle().fill(ARTheme.magenta)
                    .frame(width: 18, height: 18)
                    .overlay(Circle().strokeBorder(.white.opacity(0.5), lineWidth: 2))
                    .shadow(color: ARTheme.magenta, radius: 8)
                    .offset(x: gx * (r - 9), y: -gy * (r - 9))
            }
        }
    }
}

// MARK: - Dashboard 03 · AR / VR Heads-Up

private struct ARHeadsUpDashboard: View {
    let readout: ARReadout
    let camLabel: String

    var body: some View {
        ZStack {
            ARSynthwaveGrid()

            VStack(spacing: 0) {
                // Heading tape.
                VStack(spacing: 3) {
                    Text(String(format: "%03d°", Int(readout.heading)))
                        .font(ARTheme.display(16, .bold)).tracking(3)
                        .foregroundStyle(.white)
                        .shadow(color: ARTheme.magenta.opacity(0.7), radius: 6)
                    ARCompassTape(heading: readout.heading)
                        .frame(height: 26).padding(.horizontal, 8)
                }

                // Centre HUD: side tapes + pitch ladder + reticle + waypoint.
                ZStack {
                    ARPitchLadder(pitch: readout.pitch, roll: readout.roll)
                        .padding(.horizontal, 62)
                        .clipped()

                    HStack {
                        sideTape("SPD") {
                            ARVerticalTape(value: readout.velMs, step: 5) { "\(Int($0))" }
                        }
                        Spacer()
                        sideTape("ALT") {
                            ARVerticalTape(value: readout.altitude, step: 20) { "\(Int($0))" }
                        }
                    }

                    waypoint

                    // Fixed reticle.
                    HStack(spacing: 7) {
                        Rectangle().fill(ARTheme.yellow).frame(width: 18, height: 2)
                        Circle().stroke(ARTheme.yellow, lineWidth: 2).frame(width: 8, height: 8)
                        Rectangle().fill(ARTheme.yellow).frame(width: 18, height: 2)
                    }
                    .shadow(color: ARTheme.yellow, radius: 4)
                }
                .frame(maxHeight: .infinity)
                .padding(.vertical, 8)

                // Bottom clusters.
                HStack(spacing: 10) {
                    hudCluster("◈ POSITION") {
                        Text(String(format: "%.5f°", readout.lat)) + Text("\n") +
                        Text(String(format: "%.5f°", readout.lon))
                    }
                    hudCluster("◈ MAG / GYRO") {
                        Text(String(format: "HDG %03d°", Int(readout.heading))) + Text("\n") +
                        Text(String(format: "TILT %.0f° / %.0f°", readout.pitch, readout.roll))
                    }
                }
            }
            .padding(.top, 4)

            VStack {
                HStack {
                    Spacer()
                    ARLiveDot(color: ARTheme.green, label: camLabel)
                }
                Spacer()
            }
        }
    }

    private var waypoint: some View {
        let wpOff = max(-120, min(120, (205 - readout.heading) * 2.6))
        return VStack(spacing: 4) {
            Rectangle().fill(.clear)
                .frame(width: 14, height: 14)
                .overlay(Rectangle().stroke(ARTheme.yellow, lineWidth: 2).rotationEffect(.degrees(45)))
                .shadow(color: ARTheme.yellow, radius: 6)
            Text("WP·07").font(ARTheme.mono(8)).tracking(1.2).foregroundStyle(ARTheme.yellow)
        }
        .offset(x: wpOff, y: -40)
    }

    private func sideTape<Content: View>(_ label: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(spacing: 4) {
            Text(label).font(ARTheme.mono(8)).tracking(2).foregroundStyle(ARTheme.magenta.opacity(0.85))
            content()
        }
        .frame(width: 54, height: 120)
        .background(ARTheme.hex(0x0A0414, 0.35), in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(ARTheme.magenta.opacity(0.4)))
        .overlay(
            VStack(spacing: 20) {
                Rectangle().fill(ARTheme.magenta.opacity(0.6)).frame(height: 1)
                Rectangle().fill(ARTheme.magenta.opacity(0.6)).frame(height: 1)
            }
            .frame(height: 22)
        )
        .clipped()
    }

    private func hudCluster(_ title: String, @ViewBuilder content: () -> Text) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(ARTheme.mono(9)).tracking(2).foregroundStyle(ARTheme.magenta.opacity(0.8))
            content()
                .font(ARTheme.mono(12)).foregroundStyle(ARTheme.valueCy)
                .lineSpacing(3).fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 11).padding(.vertical, 9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(ARTheme.hex(0x0A0414, 0.4), in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(ARTheme.magenta.opacity(0.35)))
    }
}

// MARK: - Modern VR Effects

/// Depth-of-field vignette — darkens edges, focuses center like a VR lens.
private struct ARVRVignette: View {
    var body: some View {
        GeometryReader { geo in
            let cx = geo.size.width / 2, cy = geo.size.height / 2
            let maxR = max(cx, cy) * 1.2
            RadialGradient(
                colors: [
                    .clear,
                    .clear,
                    ARTheme.deepBg.opacity(0.3),
                    ARTheme.deepBg.opacity(0.7),
                    ARTheme.deepBg.opacity(0.9)
                ],
                center: .center,
                startRadius: maxR * 0.35,
                endRadius: maxR
            )
        }
    }
}

/// Floating holographic particle field — tiny glowing specks drifting in 3D space.
private struct ARVRParticleField: View {
    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { timeline in
            let time = timeline.date.timeIntervalSinceReferenceDate
            Canvas { ctx, size in
                // Layer 1: slow distant particles (background depth)
                for i in 0..<40 {
                    let seed = Double(i) * 0.137
                    let x = CGFloat((seed * 7.3).truncatingRemainder(dividingBy: 1)) * size.width
                    let y = CGFloat((seed * 11.7).truncatingRemainder(dividingBy: 1)) * size.height
                    let driftX = CGFloat(sin(time * 0.15 + seed * 6.28)) * 12
                    let driftY = CGFloat(cos(time * 0.12 + seed * 6.28)) * 8
                    let px = (x + driftX).truncatingRemainder(dividingBy: size.width + 20) - 10
                    let py = (y + driftY).truncatingRemainder(dividingBy: size.height + 20) - 10
                    let r: CGFloat = 0.6 + seed * 1.2
                    let opacity = 0.08 + seed * 0.2
                    ctx.fill(
                        Path(ellipseIn: CGRect(x: px, y: py, width: r, height: r)),
                        with: .color(ARTheme.magenta.opacity(opacity))
                    )
                }

                // Layer 2: mid-field brighter particles
                for i in 0..<25 {
                    let seed = Double(i + 100) * 0.149
                    let x = CGFloat((seed * 5.1).truncatingRemainder(dividingBy: 1)) * size.width
                    let y = CGFloat((seed * 9.3).truncatingRemainder(dividingBy: 1)) * size.height
                    let driftX = CGFloat(sin(time * 0.3 + seed * 6.28)) * 20
                    let driftY = CGFloat(cos(time * 0.25 + seed * 6.28)) * 15
                    let px = (x + driftX).truncatingRemainder(dividingBy: size.width + 30) - 15
                    let py = (y + driftY).truncatingRemainder(dividingBy: size.height + 30) - 15
                    let r: CGFloat = 1.0 + seed * 2.0
                    let opacity = 0.12 + seed * 0.35
                    ctx.fill(
                        Path(ellipseIn: CGRect(x: px, y: py, width: r, height: r)),
                        with: .color(ARTheme.purple.opacity(opacity))
                    )
                    // Glow halo
                    ctx.addFilter(.blur(radius: 3))
                    ctx.fill(
                        Path(ellipseIn: CGRect(x: px - r, y: py - r, width: r * 3, height: r * 3)),
                        with: .color(ARTheme.purple.opacity(opacity * 0.3))
                    )
                }

                // Layer 3: fast foreground streaks
                for i in 0..<12 {
                    let seed = Double(i + 200) * 0.173
                    let angle = time * (0.5 + seed * 0.3) + seed * 6.28
                    let r = 40 + seed * min(size.width, size.height) * 0.3
                    let cx = size.width / 2 + CGFloat(cos(angle * 0.7)) * 30
                    let cy = size.height / 2 + CGFloat(sin(angle * 0.6)) * 20
                    let px = cx + CGFloat(cos(angle)) * r
                    let py = cy + CGFloat(sin(angle)) * r
                    var streak = Path()
                    streak.move(to: CGPoint(x: px, y: py))
                    streak.addLine(to: CGPoint(x: px + CGFloat(cos(angle)) * 6, y: py + CGFloat(sin(angle)) * 6))
                    ctx.stroke(streak, with: .color(ARTheme.magenta.opacity(0.25)), lineWidth: 1)
                }
            }
        }
    }
}

/// Chromatic aberration — subtle RGB fringe at screen edges for VR immersion.
private struct ARVRChromaticEdge: View {
    var body: some View {
        GeometryReader { geo in
            ZStack {
                // Red channel fringe (top-right edge)
                Rectangle()
                    .fill(
                        LinearGradient(
                            colors: [.red.opacity(0.06), .clear],
                            startPoint: .topTrailing,
                            endPoint: .center
                        )
                    )
                // Blue channel fringe (bottom-left edge)
                Rectangle()
                    .fill(
                        LinearGradient(
                            colors: [.blue.opacity(0.05), .clear],
                            startPoint: .bottomLeading,
                            endPoint: .center
                        )
                    )
                // Green subtle center correction
                Rectangle()
                    .fill(
                        RadialGradient(
                            colors: [.green.opacity(0.03), .clear],
                            center: .center,
                            startRadius: geo.size.width * 0.3,
                            endRadius: geo.size.width * 0.6
                        )
                    )
            }
        }
    }
}

// MARK: - Container

struct ARSensorSuiteView: View {
    @EnvironmentObject private var motion: MotionSensorManager
    @EnvironmentObject private var location: LocationSensorManager
    @EnvironmentObject private var locManager: LocalizationManager
    @Environment(\.dismiss) private var dismiss

    @StateObject private var camera = ARCameraController()
    @State private var page = 0
    @State private var startDate = Date()
    @State private var vSpeed: Double = 0
    @State private var lastAlt: Double = .nan
    @State private var lastAltTime: Date = Date()

    private let pageCount = 3

    private var camLabel: String {
        switch camera.status {
        case .live: return "CAM LIVE"
        case .denied, .unavailable: return "NO CAM"
        case .idle: return "CAM…"
        }
    }

    private var pageTitle: String {
        ["01 · SPACECRAFT COCKPIT", "02 · RACING TELEMETRY", "03 · AR / VR HEADS-UP"][page]
    }

    var body: some View {
        ZStack {
            // Camera backdrop (or tinted fallback) + darkening + scanlines.
            backdrop

            TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { timeline in
                let elapsed = timeline.date.timeIntervalSince(startDate)
                let readout = ARReadout(motion: motion, location: location, vSpeed: vSpeed)
                let clock = wallClock(timeline.date)

                TabView(selection: $page) {
                    ARSpacecraftDashboard(readout: readout, elapsed: elapsed,
                                          clock: clock, camLabel: camLabel)
                        .dashboardChrome().tag(0)
                    ARRacingDashboard(readout: readout, elapsed: elapsed,
                                      clock: clock, camLabel: camLabel)
                        .dashboardChrome().tag(1)
                    ARHeadsUpDashboard(readout: readout, camLabel: camLabel)
                        .dashboardChrome().tag(2)
                }
                .tabViewStyle(.page(indexDisplayMode: .never))
            }

            topBar
        }
        .background(ARTheme.deepBg.ignoresSafeArea())
        .statusBarHidden(true)
        .onAppear {
            startDate = Date()
            camera.start()
        }
        .onDisappear { camera.stop() }
        .onChange(of: motion.relativeAltitude) { _, newAlt in
            updateVerticalSpeed(newAlt)
        }
    }

    @ViewBuilder
    private var backdrop: some View {
        Group {
            if camera.status == .live {
                ARCameraPreview(session: camera.session)
                    .ignoresSafeArea()
                    .overlay(
                        LinearGradient(colors: [ARTheme.hex(0x0F051C, 0.62),
                                                ARTheme.hex(0x280B37, 0.5),
                                                ARTheme.hex(0x0F051C, 0.7)],
                                       startPoint: .top, endPoint: .bottom)
                            .ignoresSafeArea()
                    )
            } else {
                RadialGradient(colors: [ARTheme.purple.opacity(0.20),
                                        ARTheme.magenta.opacity(0.10), .clear],
                               center: .top, startRadius: 0, endRadius: 600)
                    .background(ARTheme.deepBg)
                    .ignoresSafeArea()
            }
        }
        .overlay {
            Image("ShowOffCockpitBackdrop")
                .resizable()
                .scaledToFill()
                .opacity(camera.status == .live ? 0.18 : 0.62)
                .saturation(1.2)
                .blendMode(.screen)
                .ignoresSafeArea()
                .allowsHitTesting(false)
        }
        .overlay(ARScanlines(opacity: camera.status == .live ? 0.5 : 0.35).ignoresSafeArea())
        .overlay {
            // Modern VR depth-of-field vignette
            ARVRVignette()
                .ignoresSafeArea()
                .allowsHitTesting(false)
        }
        .overlay {
            // Floating particle system
            ARVRParticleField()
                .ignoresSafeArea()
                .allowsHitTesting(false)
        }
        .overlay {
            // Chromatic aberration edge glow
            ARVRChromaticEdge()
                .ignoresSafeArea()
                .allowsHitTesting(false)
        }
    }

    private var topBar: some View {
        VStack {
            HStack(alignment: .center) {
                Button { dismiss() } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(ARTheme.textHi)
                        .frame(width: 38, height: 38)
                        .background(.ultraThinMaterial, in: Circle())
                        .overlay(Circle().strokeBorder(ARTheme.purple.opacity(0.4)))
                }
                .accessibilityLabel(locManager.t("ar.close"))

                Spacer()

                Text(pageTitle)
                    .font(ARTheme.display(11, .semibold)).tracking(3)
                    .foregroundStyle(ARTheme.textMid)
                    .animation(.none, value: page)

                Spacer()

                // Page dots.
                HStack(spacing: 6) {
                    ForEach(0..<pageCount, id: \.self) { i in
                        Capsule()
                            .fill(i == page ? ARTheme.magenta : ARTheme.purple.opacity(0.3))
                            .frame(width: i == page ? 16 : 6, height: 6)
                    }
                }
                .frame(width: 38, alignment: .trailing)
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            Spacer()
        }
    }

    private func updateVerticalSpeed(_ newAlt: Double) {
        let now = Date()
        defer { lastAlt = newAlt; lastAltTime = now }
        guard !lastAlt.isNaN else { return }
        let dt = now.timeIntervalSince(lastAltTime)
        guard dt > 0.2 else { return }
        let instantaneous = (newAlt - lastAlt) / dt
        vSpeed = vSpeed * 0.7 + instantaneous * 0.3   // EMA smoothing
    }

    private func wallClock(_ date: Date) -> String {
        let c = Calendar.current.dateComponents([.hour, .minute], from: date)
        return String(format: "%02d:%02d", c.hour ?? 0, c.minute ?? 0)
    }
}

private extension View {
    /// Common per-page padding so each cluster sits inside the safe area.
    func dashboardChrome() -> some View {
        self.padding(.horizontal, 18)
            .padding(.top, 56)
            .padding(.bottom, 24)
    }
}

private func metClock(_ t: TimeInterval) -> String {
    let s = Int(t)
    return String(format: "+%d:%02d:%02d", s / 3600, (s / 60) % 60, s % 60)
}

private func lapClock(_ t: TimeInterval) -> String {
    let lap = t.truncatingRemainder(dividingBy: 95)
    return String(format: "%02d:%05.2f", Int(lap / 60), lap.truncatingRemainder(dividingBy: 60))
}

// MARK: - Dashboard launcher (sits under the Show-Off button)

/// Hero call-to-action on the Dashboard that opens the AR Sensor Suite.
struct DashboardARButton: View {
    @State private var present = false
    @EnvironmentObject private var locManager: LocalizationManager

    private let accent = ARTheme.purple

    var body: some View {
        Button {
            present = true
        } label: {
            HStack(spacing: 14) {
                ZStack {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(.white.opacity(0.18))
                    Image(systemName: "arkit")
                        .font(.title3.weight(.bold))
                        .symbolRenderingMode(.hierarchical)
                }
                .frame(width: 46, height: 46)

                VStack(alignment: .leading, spacing: 4) {
                    Text(locManager.t("ar.button.title"))
                        .font(.headline.weight(.heavy))
                        .lineLimit(1)
                    Text(locManager.t("ar.button.subtitle"))
                        .font(.subheadline.weight(.medium))
                        .lineLimit(2)
                        .opacity(0.86)
                }

                Spacer(minLength: 8)

                Image(systemName: "chevron.forward")
                    .font(.headline.weight(.bold))
                    .opacity(0.74)
            }
            .padding(16)
            .frame(maxWidth: .infinity, minHeight: 82)
            .background(
                LinearGradient(
                    colors: [accent, ARTheme.magenta],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            )
            .overlay(alignment: .topTrailing) {
                Image(systemName: "cube.transparent")
                    .font(.system(size: 54, weight: .bold))
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(.white.opacity(0.16))
                    .padding(.trailing, 16)
                    .padding(.top, 8)
            }
            .foregroundStyle(.white)
            .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
            .shadow(color: accent.opacity(0.30), radius: 14, x: 0, y: 7)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(locManager.t("ar.button.title"))
        .accessibilityHint(locManager.t("ar.button.subtitle"))
        .fullScreenCover(isPresented: $present) {
            ARSensorSuiteView()
        }
    }
}
