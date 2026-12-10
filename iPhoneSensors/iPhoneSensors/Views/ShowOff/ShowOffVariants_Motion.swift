import SwiftUI
import CoreLocation
import MapKit

// ════════════════════════════════════════════════════════════
// Sensor 01 — GPS / LOCATION
// ════════════════════════════════════════════════════════════
//
// Every variant shows real CoreLocation data only. Until a fix exists it shows
// `GeoAcquiringView` (status, elapsed time, reason, what is available, actions)
// instead of zeros. Invalid CoreLocation values (negative speed / course /
// accuracies) render as "—". iOS exposes no GNSS satellite data, so nothing
// here pretends to count satellites.

struct SOGPS: View {
    let variant: Int
    @EnvironmentObject var loc: LocationSensorManager
    var body: some View {
        Group {
            switch variant {
            case 0: GPSHud(loc: loc)
            case 1: GPSMinMax(loc: loc)
            case 2: GPSAltimap(loc: loc)
            case 3: GPSCoords(loc: loc)
            case 4: GPSOrbit(loc: loc)
            case 5: GPSTrack(loc: loc)
            default: GPSMap(loc: loc)
            }
        }
        .geoIntelLifecycle(loc)
    }
}

// MARK: - GPS shared helpers

fileprivate extension LocationSensorManager {
    var soSpeedKph: String { speedValid ? String(format: "%.0f", speed * 3.6) : "—" }
    var soSpeedMS: String { speedValid ? String(format: "%.1f m/s", speed) : "—" }
    var soCourse: String { courseValid ? String(format: "%.0f°", course) : "—" }
    var soAlt: String { verticalValid ? String(format: "%.0f m", altitude) : "—" }
    var soAlt1: String { verticalValid ? String(format: "%.1f m", altitude) : "—" }
    var soEllipsoidal: String { verticalValid ? String(format: "%.1f m", ellipsoidalAltitude) : "—" }
    var soHAcc: String { showsFix ? String(format: "%.1f m", horizontalAccuracy) : "—" }
    var soVAcc: String { verticalValid ? String(format: "%.1f m", verticalAccuracy) : "—" }
    var soFloor: String { floor.map(String.init) ?? "—" }
    var soSourceShort: String {
        if isSimulatedBySoftware == true { return "SIM" }
        if isProducedByAccessory == true { return "ACCESSORY" }
        return "DEVICE"
    }
    var soFixColor: Color {
        switch fixState {
        case .fix(let q):
            switch q {
            case .excellent, .good: return .green
            case .fair: return .yellow
            case .poor: return .orange
            }
        case .stale: return .gray
        default: return .yellow
        }
    }
}

/// Shows `content` once a fix exists, the acquiring state otherwise.
private struct GPSGate<Content: View>: View {
    @ObservedObject var loc: LocationSensorManager
    var accent: Color = SO.gpsAccent
    @ViewBuilder var content: () -> Content
    var body: some View {
        if loc.showsFix {
            content()
        } else {
            GeoAcquiringView(loc: loc, accent: accent)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

/// Live "FIX · GOOD" / "STALE 42s" badge (ticks every second).
private struct GPSFixBadge: View {
    @ObservedObject var loc: LocationSensorManager
    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { ctx in
            HStack(spacing: 6) {
                Circle().fill(loc.soFixColor).frame(width: 7, height: 7)
                    .shadow(color: loc.soFixColor, radius: 6)
                SOLabel(text: loc.fixState.hudLabel(now: ctx.date), size: 9)
            }
        }
    }
}

/// Moving heading tape (real heading; "—" when none).
private struct GPSHeadingTape: View {
    let heading: Double?
    let reference: String
    var accent: Color = SO.gpsAccent

    var body: some View {
        VStack(spacing: 6) {
            SOLabel(text: heading.map { "Heading \(Int($0.rounded()))° \(reference)" } ?? "Heading —", size: 9)
            Canvas { ctx, size in
                guard let heading else { return }
                let span = 120.0
                let pxPerDeg = size.width / span
                let start = Int((heading - span / 2).rounded(.down))
                for d in start...(start + Int(span)) where d % 5 == 0 {
                    let x = size.width / 2 + CGFloat(Double(d) - heading) * pxPerDeg
                    let norm = ((d % 360) + 360) % 360
                    let major = norm % 30 == 0
                    var p = Path()
                    p.move(to: .init(x: x, y: size.height))
                    p.addLine(to: .init(x: x, y: size.height - (major ? 7 : 3)))
                    ctx.stroke(p, with: .color(.white.opacity(major ? 0.6 : 0.25)), lineWidth: 1)
                    if major {
                        let label: String = [0: "N", 90: "E", 180: "S", 270: "W"][norm] ?? String(format: "%03d", norm)
                        ctx.draw(Text(label)
                                    .font(.system(size: 9, weight: .semibold, design: .monospaced))
                                    .foregroundColor(label.count == 1 ? accent : .white.opacity(0.7)),
                                 at: .init(x: x, y: 6))
                    }
                }
            }
            .frame(height: 22)
            .background(RoundedRectangle(cornerRadius: 4).fill(Color.black.opacity(0.4)))
            .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(.white.opacity(0.1), lineWidth: 0.5))
            .overlay(Rectangle().fill(accent).frame(width: 1))
            .clipShape(RoundedRectangle(cornerRadius: 4))
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(heading.map { "Heading \(Int($0.rounded())) degrees" } ?? "Heading unavailable")
    }
}

private struct GPSHud: View {
    @ObservedObject var loc: LocationSensorManager
    var body: some View {
        SOVariant(sensor: "GPS", accent: SO.gpsAccent) {
            GPSGate(loc: loc) {
                VStack(spacing: 0) {
                    Spacer().frame(height: 12)
                    HStack {
                        SOLabel(text: "FLR · \(loc.soFloor)", size: 9)
                        Spacer()
                        GPSFixBadge(loc: loc)
                    }
                    .padding(.horizontal, 20)
                    Spacer(minLength: 16)
                    SOLabel(text: "Ground Speed · km/h", opacity: 0.55)
                    SOHero(text: loc.soSpeedKph, size: 140, color: .white)
                        .minimumScaleFactor(0.5)
                        .lineLimit(1)
                        .padding(.top, 8)
                    SOMono(text: loc.speedValid && loc.speedAccuracy >= 0
                           ? String(format: "±%.1f km/h", loc.speedAccuracy * 3.6) : "SPEED ACCURACY —",
                           size: 11, color: .white.opacity(0.5))
                    Spacer(minLength: 20)
                    GPSHeadingTape(heading: tapeHeading, reference: tapeReference)
                        .padding(.horizontal, 18)
                    Spacer().frame(height: 16)
                    SOTickerBar(accent: SO.gpsAccent, items: [
                        .init(label: "ALT",    value: loc.soAlt),
                        .init(label: "H.ACC",  value: loc.soHAcc),
                        .init(label: "V.ACC",  value: loc.soVAcc),
                        .init(label: "COURSE", value: loc.soCourse),
                    ])
                    .padding(.horizontal, 18)
                    Spacer(minLength: 12)
                }
            }
        }
    }

    private var tapeHeading: Double? {
        if loc.headingValid { return loc.bestHeading }
        if loc.courseValid { return loc.course }
        return nil
    }
    private var tapeReference: String {
        if loc.headingValid { return loc.trueHeadingValid ? "TRUE" : "MAG" }
        return loc.courseValid ? "COG" : ""
    }
}

private struct GPSMinMax: View {
    @ObservedObject var loc: LocationSensorManager
    @ObservedObject private var intel = GeoIntelService.shared

    var body: some View {
        SOVariant(sensor: "GPS", accent: SO.gpsAccent) {
            if loc.showsFix || (!intel.stats.isEmpty && !loc.fixState.isBlocked) {
                content
            } else {
                GeoAcquiringView(loc: loc, accent: SO.gpsAccent)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    private var content: some View {
        let s = intel.stats
        return VStack(alignment: .leading, spacing: 0) {
            Spacer().frame(height: 16)
            TimelineView(.periodic(from: .now, by: 1)) { ctx in
                SOFormattedLabel(format: "SPEED · km/h · session time %@", value: GeoIntelService.elapsed(ctx.date.timeIntervalSince(s.startedAt)), size: 9)
            }
            .padding(.horizontal, 18)
            Spacer().frame(height: 14)
            HStack(alignment: .top, spacing: 16) {
                VStack(alignment: .leading, spacing: 14) {
                    statRow("MIN", fmt(s.speedMin), color: .white.opacity(0.5))
                    statRow("AVG", fmt(s.speedAvg), color: .white)
                    statRow("MAX", fmt(s.speedMax), color: SO.gpsAccent, glow: s.speedMax != nil)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                histogram(s.speedHistory)
            }
            .padding(.horizontal, 18)
            Spacer(minLength: 24)
            SOLabel(text: "ALTITUDE · m (MSL)", size: 9).padding(.horizontal, 18)
            HStack {
                altCol("MIN", fmt0(s.altMin), accent: false)
                Spacer()
                altCol("AVG", fmt0(s.altAvg), accent: false)
                Spacer()
                altCol("MAX", fmt0(s.altMax), accent: true)
            }
            .padding(.horizontal, 18).padding(.top, 8)
            SOFormattedLabel(format: "%d speed · %d altitude samples", values: [s.speedCount, s.altCount], size: 8, opacity: 0.4)
                .padding(.horizontal, 18).padding(.top, 8)
            Spacer(minLength: 16)
            Button {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                intel.resetStats()
            } label: {
                SOTextLabel("RESET")
                    .font(.system(size: 11, weight: .semibold).width(.condensed))
                    .tracking(1.5)
                    .foregroundStyle(.white)
                    .padding(.horizontal, 18)
                    .frame(minHeight: 44)
                    .background(Capsule().fill(.white.opacity(0.08)))
                    .overlay(Capsule().strokeBorder(.white.opacity(0.14), lineWidth: 0.5))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Reset session statistics")
            .frame(maxWidth: .infinity)
            .padding(.bottom, 12)
        }
    }

    private func fmt(_ v: Double?) -> String { v.map { String(format: "%.1f", $0) } ?? "—" }
    private func fmt0(_ v: Double?) -> String { v.map { String(format: "%.0f", $0) } ?? "—" }

    private func statRow(_ label: String, _ value: String, color: Color, glow: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            SOLabel(text: label, size: 9)
            Text(value)
                .font(.system(size: 64, weight: .semibold, design: .monospaced))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.5)
                .foregroundStyle(color)
                .shadow(color: glow ? SO.gpsAccent : .clear, radius: glow ? 20 : 0)
        }
    }

    /// Real speed history (last 20 fixes), newest on top.
    private func histogram(_ values: [Double]) -> some View {
        let peak = max(values.max() ?? 0, 1)
        return VStack(alignment: .trailing, spacing: 2) {
            ForEach(Array(values.reversed().enumerated()), id: \.offset) { _, v in
                let h = v / peak
                Capsule()
                    .fill(SO.gpsAccent.opacity(0.25 + 0.75 * h))
                    .frame(width: max(2, 56 * h), height: 8)
            }
            if values.isEmpty {
                SOLabel(text: "no speed yet", size: 8)
            }
            SOFormattedLabel(format: "last %d", value: values.count, size: 8).padding(.top, 4)
        }
        .frame(width: 56, alignment: .trailing)
        .accessibilityHidden(true)
    }

    private func altCol(_ l: String, _ v: String, accent: Bool) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            SOLabel(text: l, size: 8, opacity: 0.5)
            Text(v).font(.system(size: 26, weight: .semibold, design: .monospaced))
                .foregroundStyle(accent ? SO.gpsAccent : .white)
        }
    }
}

private struct GPSAltimap: View {
    @ObservedObject var loc: LocationSensorManager
    @ObservedObject private var intel = GeoIntelService.shared
    var body: some View {
        SOVariant(sensor: "GPS", accent: SO.gpsAccent, bg: .custom(
            LinearGradient(colors: [Color(red: 0.10, green: 0.14, blue: 0.20),
                                    Color(red: 0.05, green: 0.08, blue: 0.14),
                                    Color(red: 0.09, green: 0.13, blue: 0.20)],
                           startPoint: .topLeading, endPoint: .bottomTrailing))) {
            GPSGate(loc: loc) {
                ZStack(alignment: .top) {
                    streets
                    VStack(spacing: 10) {
                        if let place = intel.place {
                            Text(place.title)
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(.white)
                                .lineLimit(2)
                                .multilineTextAlignment(.center)
                                .padding(.horizontal, 12).padding(.vertical, 6)
                                .background(Capsule().fill(.black.opacity(0.55)))
                        }
                        pin
                    }
                    .padding(.top, 90)
                    infoSheet
                }
            }
        }
    }

    // Stylised street decoration (not map data — the pin + sheet carry the real values).
    private var streets: some View {
        Canvas { ctx, size in
            ctx.stroke(streetPath1(size: size), with: .color(.white.opacity(0.18)), lineWidth: 2.5)
            ctx.stroke(streetPath2(size: size), with: .color(.white.opacity(0.18)), lineWidth: 2.5)
        }
        .accessibilityHidden(true)
    }

    private func streetPath1(size: CGSize) -> Path {
        var p = Path()
        p.move(to: .init(x: -20, y: 220))
        p.addQuadCurve(to: .init(x: 220, y: 240), control: .init(x: 100, y: 190))
        p.addLine(to: .init(x: size.width + 20, y: 280))
        return p
    }
    private func streetPath2(size: CGSize) -> Path {
        var p = Path()
        p.move(to: .init(x: 50, y: -10))
        p.addQuadCurve(to: .init(x: 120, y: 300), control: .init(x: 80, y: 150))
        p.addLine(to: .init(x: 200, y: size.height + 20))
        return p
    }

    private var pin: some View {
        // Halo scales with horizontal accuracy (10 m → small, 100 m+ → large).
        let halo = CGFloat(40 + min(80, max(0, loc.horizontalAccuracy)))
        return ZStack {
            Circle().fill(SO.gpsAccent.opacity(0.25))
                .frame(width: halo, height: halo)
            Circle().fill(SO.gpsAccent)
                .frame(width: 16, height: 16)
                .shadow(color: SO.gpsAccent, radius: 12)
                .overlay(Circle().strokeBorder(.white.opacity(0.95), lineWidth: 3))
        }
        .animation(.easeOut(duration: 0.4), value: halo)
        .accessibilityHidden(true)
    }

    private var infoSheet: some View {
        VStack(alignment: .leading, spacing: 14) {
            Spacer()
            VStack(alignment: .leading, spacing: 12) {
                Capsule().fill(.white.opacity(0.3)).frame(width: 36, height: 4)
                    .frame(maxWidth: .infinity)
                HStack {
                    SOLabel(text: "POSITION", size: 9)
                    Spacer()
                    GPSFixBadge(loc: loc)
                }
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
                    infoRow("LAT",      String(format: "%.6f", loc.latitude))
                    infoRow("LON",      String(format: "%.6f", loc.longitude))
                    infoRow("ALT · MSL", loc.soAlt1)
                    infoRow("ALT · WGS84", loc.soEllipsoidal)
                    infoRow("SPEED",    loc.soSpeedMS)
                    infoRow("FLOOR",    loc.soFloor)
                    infoRow("H.ACC",    loc.soHAcc)
                    infoRow("V.ACC",    loc.soVAcc)
                }
            }
            .padding(.horizontal, 24).padding(.top, 14).padding(.bottom, 20)
            .background(
                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .fill(Color.black.opacity(0.85))
                    .overlay(.ultraThinMaterial.opacity(0.6))
            )
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func infoRow(_ k: String, _ v: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            SOLabel(text: k, size: 8)
            Text(v).font(.system(size: 18, weight: .semibold, design: .monospaced))
                .foregroundStyle(.white).monospacedDigit()
                .lineLimit(1).minimumScaleFactor(0.7)
        }
    }
}

private struct GPSCoords: View {
    @ObservedObject var loc: LocationSensorManager
    @State private var useDMS = false
    var body: some View {
        SOVariant(sensor: "GPS", accent: SO.gpsAccent) {
            GPSGate(loc: loc) {
                ZStack {
                    graticule
                    VStack(spacing: 0) {
                        Spacer().frame(height: 24)
                        SOLabel(text: useDMS ? "COORDINATES · DMS" : "COORDINATES · DD")
                        if useDMS {
                            dmsLine(GeoIntelService.dms(loc.latitude, isLatitude: true))
                            dmsLine(GeoIntelService.dms(loc.longitude, isLatitude: false)).padding(.top, 8)
                        } else {
                            coordLine(String(format: "%.6f", loc.latitude))
                            coordLine(String(format: "%.6f", loc.longitude)).padding(.top, 8)
                        }
                        HStack(spacing: 4) {
                            format("DD",  active: !useDMS) { useDMS = false }
                            format("DMS", active: useDMS) { useDMS = true }
                        }
                        .padding(4)
                        .background(Capsule().fill(.black.opacity(0.4)))
                        .padding(.top, 26)
                        SOMono(text: String(format: "±%.1f m · %@", loc.horizontalAccuracy, loc.soSourceShort),
                               size: 12, color: .white.opacity(0.55))
                            .padding(.top, 14)
                        Spacer()
                        SOLabel(text: "FIX · ISO 8601", size: 9)
                        Text(ISO8601DateFormatter().string(from: loc.timestamp))
                            .font(.system(size: 13, weight: .semibold, design: .monospaced))
                            .foregroundStyle(.white.opacity(0.7))
                            .padding(.top, 4)
                        TimelineView(.periodic(from: .now, by: 1)) { ctx in
                            SOFormattedLabel(format: "AGE %@ · FIX #%d",
                                             values: [GeoIntelService.elapsed(ctx.date.timeIntervalSince(loc.timestamp)), loc.fixCount],
                                             size: 8, opacity: 0.45)
                        }
                        .padding(.top, 4)
                        Spacer().frame(height: 16)
                    }
                    .padding(.horizontal, 18)
                }
            }
        }
    }
    private var graticule: some View {
        Canvas { ctx, size in
            ctx.opacity = 0.06
            for i in 0..<18 {
                var p = Path()
                p.addEllipse(in: .init(x: 0, y: 50 + CGFloat(i) * 45 - 6, width: size.width, height: 12))
                ctx.stroke(p, with: .color(.white), lineWidth: 0.4)
            }
        }
        .accessibilityHidden(true)
    }
    private func coordLine(_ s: String) -> some View {
        let parts = s.split(separator: ".", maxSplits: 1)
        return HStack(spacing: 0) {
            Text(parts.first.map(String.init) ?? "").foregroundStyle(.white)
            Text(".").foregroundStyle(.white)
            Text(parts.dropFirst().first.map(String.init) ?? "").foregroundStyle(SO.gpsAccent)
        }
        .font(.system(size: 56, weight: .semibold, design: .monospaced))
        .monospacedDigit()
        .lineLimit(1)
        .minimumScaleFactor(0.4)
    }
    private func dmsLine(_ s: String) -> some View {
        Text(s)
            .font(.system(size: 40, weight: .semibold, design: .monospaced))
            .monospacedDigit()
            .foregroundStyle(.white)
            .lineLimit(1)
            .minimumScaleFactor(0.4)
    }
    private func format(_ t: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(t)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(active ? .white : .white.opacity(0.5))
                .padding(.horizontal, 16)
                .frame(minHeight: 44)
                .background(active ? Capsule().fill(SO.gpsAccent) : Capsule().fill(Color.clear))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(t == "DD" ? "Decimal degrees" : "Degrees minutes seconds")
        .accessibilityAddTraits(active ? .isSelected : [])
    }
}

/// Accuracy rings: 10 m / 30 m / 100 m bands with the live accuracy dot.
/// (Formerly a "satellite lock" mock — iOS exposes no satellite data.)
private struct GPSOrbit: View {
    @ObservedObject var loc: LocationSensorManager
    var body: some View {
        SOVariant(sensor: "GPS", accent: SO.gpsAccent) {
            GPSGate(loc: loc) {
                VStack(spacing: 0) {
                    Spacer().frame(height: 16)
                    SOLabel(text: "Horizontal Accuracy")
                    Text(String(format: "%.1f", loc.horizontalAccuracy))
                        .font(.system(size: 56, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(SO.gpsAccent)
                    + Text("m").font(.system(size: 22, weight: .semibold, design: .rounded))
                        .foregroundStyle(.white.opacity(0.6))
                    Spacer(minLength: 8)
                    rings
                    Spacer(minLength: 8)
                    SOTickerBar(accent: SO.gpsAccent, items: [
                        .init(label: "SOURCE", value: loc.soSourceShort),
                        .init(label: "FIXES",  value: "\(loc.fixCount)"),
                        .init(label: "STATE",  value: stateText, accent: true),
                    ])
                    .padding(.horizontal, 18)
                    SOLabel(text: "iOS does not expose GNSS satellite count or DOP", size: 8, opacity: 0.4)
                        .padding(.top, 8)
                    Spacer().frame(height: 12)
                }
            }
        }
    }

    private var stateText: String {
        if case .fix(let q) = loc.fixState { return q.rawValue.uppercased() }
        if case .stale = loc.fixState { return "STALE" }
        return "—"
    }

    private func ringRadius(for acc: Double) -> CGFloat {
        // 0..10 m → 0..60, 10..30 → 60..100, 30..100 → 100..140, >100 → 150
        switch acc {
        case ..<10: return CGFloat(acc / 10 * 60)
        case ..<30: return CGFloat(60 + (acc - 10) / 20 * 40)
        case ..<100: return CGFloat(100 + (acc - 30) / 70 * 40)
        default: return 150
        }
    }

    private var rings: some View {
        SOTick { t in
            ZStack {
                ForEach([(280, "100 m"), (200, "30 m"), (120, "10 m")], id: \.0) { d, label in
                    Circle()
                        .strokeBorder(SO.gpsAccent.opacity(0.3), style: .init(lineWidth: 1, dash: [3, 4]))
                        .frame(width: CGFloat(d), height: CGFloat(d))
                        .rotationEffect(.degrees(t * 6))
                    Text(label)
                        .font(.system(size: 8, weight: .semibold, design: .monospaced))
                        .foregroundStyle(.white.opacity(0.45))
                        .offset(y: -CGFloat(d) / 2 - 6)
                }
                let r = ringRadius(for: loc.horizontalAccuracy)
                Circle()
                    .fill(SO.gpsAccent.opacity(0.18))
                    .overlay(Circle().strokeBorder(SO.gpsAccent, lineWidth: 1.5))
                    .frame(width: r * 2, height: r * 2)
                    .shadow(color: SO.gpsAccent.opacity(0.6), radius: 8)
                    .animation(.easeOut(duration: 0.5), value: r)
                VStack(spacing: 4) {
                    Text(GeoIntelService.dms(loc.latitude, isLatitude: true))
                    Text(GeoIntelService.dms(loc.longitude, isLatitude: false))
                }
                .font(.system(size: 13, weight: .semibold, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(.white)
                .padding(6)
                .background(RoundedRectangle(cornerRadius: 6).fill(.black.opacity(0.45)))
            }
            .frame(width: 320, height: 320)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(String(format: "Accuracy %.0f meters", loc.horizontalAccuracy))
    }
}

// MARK: - GPS Map View

private struct GPSTrackMapView: UIViewRepresentable {
    var coordinate: CLLocationCoordinate2D
    var course: Double
    var horizontalAccuracy: Double
    var trackCoordinates: [CLLocationCoordinate2D]
    var trackColor: UIColor
    var accuracyBadgeColor: Color

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeUIView(context: Context) -> MKMapView {
        let mapView = MKMapView()
        mapView.delegate = context.coordinator
        mapView.showsUserLocation = false
        mapView.mapType = .hybrid
        mapView.isPitchEnabled = false
        mapView.isRotateEnabled = true
        mapView.isZoomEnabled = true
        mapView.isScrollEnabled = true
        mapView.showsCompass = false
        mapView.showsScale = true
        mapView.setUserTrackingMode(.followWithHeading, animated: true)
        context.coordinator.mapView = mapView
        context.coordinator.setupGestureRecognizer()
        return mapView
    }

    func updateUIView(_ mapView: MKMapView, context: Context) {
        context.coordinator.updateMap(
            mapView,
            coordinate: coordinate,
            course: course,
            horizontalAccuracy: horizontalAccuracy,
            trackCoordinates: trackCoordinates,
            trackColor: trackColor
        )
    }

    class Coordinator: NSObject, MKMapViewDelegate {
        weak var mapView: MKMapView?
        private var trackPolyline: MKPolyline?
        private var accuracyCircle: MKCircle?
        private var currentAnnotation: MKPointAnnotation?
        private var recenterTimer: Timer?
        private var isUserPanning = false
        var trackColor: UIColor = .red

        func setupGestureRecognizer() {
            guard let mv = mapView else { return }
            let pan = UIPanGestureRecognizer(target: self, action: #selector(handlePan))
            pan.delegate = self
            mv.addGestureRecognizer(pan)
        }

        @objc private func handlePan(_ g: UIPanGestureRecognizer) {
            switch g.state {
            case .began:
                isUserPanning = true
                recenterTimer?.invalidate()
            case .ended, .cancelled:
                recenterTimer?.invalidate()
                recenterTimer = Timer.scheduledTimer(withTimeInterval: 4, repeats: false) { [weak self] _ in
                    self?.isUserPanning = false
                    self?.mapView?.setUserTrackingMode(.followWithHeading, animated: true)
                }
            default: break
            }
        }

        func updateMap(
            _ mapView: MKMapView,
            coordinate: CLLocationCoordinate2D,
            course: Double,
            horizontalAccuracy: Double,
            trackCoordinates: [CLLocationCoordinate2D],
            trackColor: UIColor
        ) {
            self.trackColor = trackColor
            // No fix yet → (0,0). Don't fly the camera to "null island".
            guard CLLocationCoordinate2DIsValid(coordinate),
                  coordinate.latitude != 0 || coordinate.longitude != 0 else { return }

            if currentAnnotation == nil {
                let ann = MKPointAnnotation()
                ann.coordinate = coordinate
                mapView.addAnnotation(ann)
                currentAnnotation = ann
            } else {
                UIView.animate(withDuration: 0.3) {
                    self.currentAnnotation?.coordinate = coordinate
                }
            }

            if let old = accuracyCircle { mapView.removeOverlay(old) }
            let circle = MKCircle(center: coordinate, radius: max(0, horizontalAccuracy))
            mapView.addOverlay(circle)
            accuracyCircle = circle

            if !isUserPanning, course >= 0 {
                mapView.setCamera(
                    MKMapCamera(lookingAtCenter: coordinate, fromDistance: 500, pitch: 60, heading: course),
                    animated: true
                )
            }

            if trackCoordinates.count >= 2 {
                if let old = trackPolyline { mapView.removeOverlay(old) }
                let polyline = MKPolyline(coordinates: trackCoordinates, count: trackCoordinates.count)
                polyline.title = "track"
                mapView.addOverlay(polyline)
                trackPolyline = polyline
            }
        }

        func mapView(_ mapView: MKMapView, rendererFor overlay: MKOverlay) -> MKOverlayRenderer {
            if let circle = overlay as? MKCircle {
                let r = MKCircleRenderer(circle: circle)
                if circle.radius < 10 {
                    r.fillColor = UIColor.green.withAlphaComponent(0.12)
                    r.strokeColor = UIColor.green.withAlphaComponent(0.5)
                } else if circle.radius < 30 {
                    r.fillColor = UIColor.yellow.withAlphaComponent(0.12)
                    r.strokeColor = UIColor.yellow.withAlphaComponent(0.5)
                } else {
                    r.fillColor = UIColor.red.withAlphaComponent(0.12)
                    r.strokeColor = UIColor.red.withAlphaComponent(0.5)
                }
                r.lineWidth = 1.5
                return r
            }
            if let polyline = overlay as? MKPolyline, polyline.title == "track" {
                let r = MKPolylineRenderer(polyline: polyline)
                r.strokeColor = self.trackColor
                r.lineWidth = 4
                r.lineCap = .round
                r.lineJoin = .round
                return r
            }
            return MKOverlayRenderer(overlay: overlay)
        }

        func mapView(_ mapView: MKMapView, viewFor annotation: MKAnnotation) -> MKAnnotationView? {
            guard !(annotation is MKUserLocation) else { return nil }
            let id = "com.allsensors.gpsPin"
            var v = mapView.dequeueReusableAnnotationView(withIdentifier: id)
            if v == nil {
                v = MKAnnotationView(annotation: annotation, reuseIdentifier: id)
                v?.canShowCallout = false
            }
            v?.frame = CGRect(x: 0, y: 0, width: 32, height: 44)

            let iv = UIImageView(frame: CGRect(x: 0, y: 0, width: 32, height: 44))
            let img = UIGraphicsImageRenderer(size: CGSize(width: 32, height: 44)).image { ctx in
                let c = ctx.cgContext
                c.setFillColor(UIColor.white.cgColor)
                c.fillEllipse(in: CGRect(x: 8, y: 8, width: 16, height: 16))
                c.setFillColor(self.trackColor.cgColor)
                c.fillEllipse(in: CGRect(x: 12, y: 12, width: 8, height: 8))

                let t = UIBezierPath()
                t.move(to: CGPoint(x: 16, y: 2))
                t.addLine(to: CGPoint(x: 32, y: 44))
                t.addLine(to: CGPoint(x: 0, y: 44))
                t.close()
                self.trackColor.setFill()
                t.fill()
            }
            iv.image = img
            v?.subviews.forEach { $0.removeFromSuperview() }
            v?.addSubview(iv)
            v?.annotation = annotation
            return v
        }
    }
}

extension GPSTrackMapView.Coordinator: UIGestureRecognizerDelegate {
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        true
    }
}

private struct GPSTrack: View {
    @ObservedObject var loc: LocationSensorManager
    @State private var track: [CLLocationCoordinate2D] = []
    @State private var lastCoord: CLLocationCoordinate2D?

    var body: some View {
        SOVariant(sensor: "GPS", accent: SO.gpsAccent, bg: .none) {
            ZStack {
                GPSTrackMapView(
                    coordinate: validCoord,
                    course: loc.course,
                    horizontalAccuracy: max(0, loc.horizontalAccuracy),
                    trackCoordinates: track,
                    trackColor: UIColor(SO.gpsAccent),
                    accuracyBadgeColor: SO.gpsAccent
                )
                .ignoresSafeArea()
                .soInteractive()   // the map owns pans / pinches

                VStack {
                    Spacer()
                    if loc.showsFix {
                        infoSheet
                    } else {
                        GPSAcquiringSheet(loc: loc)
                    }
                }
            }
            .onChange(of: coordKey) { _, _ in
                let coord = validCoord
                guard loc.showsFix, coord.latitude != 0 || coord.longitude != 0 else { return }
                if let last = lastCoord {
                    let l1 = CLLocation(latitude: last.latitude, longitude: last.longitude)
                    let l2 = CLLocation(latitude: coord.latitude, longitude: coord.longitude)
                    guard l2.distance(from: l1) > 0.5 else { return }
                }
                track.append(coord)
                lastCoord = coord
                if track.count > 500 { track.removeFirst(track.count - 500) }
            }
        }
    }

    private var coordKey: String {
        "\(loc.latitude),\(loc.longitude)"
    }

    private var validCoord: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: loc.latitude, longitude: loc.longitude)
    }

    private var infoSheet: some View {
        VStack(alignment: .leading, spacing: 14) {
            Capsule().fill(.white.opacity(0.3)).frame(width: 36, height: 4)
                .frame(maxWidth: .infinity)
            HStack {
                SOFormattedLabel(format: "POSITION · %d PTS", value: track.count, size: 9)
                Spacer()
                GPSFixBadge(loc: loc)
            }
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 14) {
                infoRow("LAT",   String(format: "%.6f", loc.latitude))
                infoRow("LON",   String(format: "%.6f", loc.longitude))
                infoRow("ALT",   loc.soAlt1)
                infoRow("SPEED", loc.soSpeedMS)
                infoRow("COURSE", loc.soCourse)
                infoRow("H.ACC", accBadge)
            }
        }
        .padding(.horizontal, 24).padding(.top, 14).padding(.bottom, 20)
        .background(
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .fill(Color.black.opacity(0.85))
                .overlay(.ultraThinMaterial.opacity(0.6))
        )
    }

    private var accBadge: some View {
        let acc = max(0, loc.horizontalAccuracy)
        let (label, color): (String, Color) = {
            if acc < 10 { return ("OK · \(String(format: "%.1f", acc)) m", .green) }
            if acc < 30 { return ("FAIR · \(String(format: "%.1f", acc)) m", .yellow) }
            return ("POOR · \(String(format: "%.1f", acc)) m", .red)
        }()
        return HStack(spacing: 4) {
            Circle().fill(color).frame(width: 6, height: 6)
            Text(label)
                .font(.system(size: 13, weight: .semibold, design: .monospaced))
                .foregroundStyle(color)
        }
    }

    private func infoRow(_ k: String, _ v: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            SOLabel(text: k, size: 8)
            Text(v).font(.system(size: 18, weight: .semibold, design: .monospaced))
                .foregroundStyle(.white).monospacedDigit()
        }
    }

    private func infoRow(_ k: String, _ v: some View) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            SOLabel(text: k, size: 8)
            v
        }
    }
}

/// Bottom sheet shown over the live map variants until the first fix.
private struct GPSAcquiringSheet: View {
    @ObservedObject var loc: LocationSensorManager
    var body: some View {
        VStack(spacing: 10) {
            Capsule().fill(.white.opacity(0.3)).frame(width: 36, height: 4)
            GeoAcquiringView(loc: loc, accent: SO.gpsAccent, compact: true)
        }
        .padding(.horizontal, 16).padding(.top, 12).padding(.bottom, 16)
        .frame(maxHeight: 420)
        .background(
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .fill(Color.black.opacity(0.85))
                .overlay(.ultraThinMaterial.opacity(0.6))
        )
    }
}

// MARK: - GPS Map Variant

private struct GPSMap: View {
    @ObservedObject var loc: LocationSensorManager
    @ObservedObject private var intel = GeoIntelService.shared

    // Persisted map customization — survives relaunch (MapKit defaults out of the box).
    @AppStorage("gpsmap.style")      private var styleRaw    = SOMapStyleKind.standard.rawValue
    @AppStorage("gpsmap.tracking")   private var trackingRaw = SOMapTracking.heading.rawValue
    @AppStorage("gpsmap.realistic")  private var realistic   = false
    @AppStorage("gpsmap.pitch3D")    private var pitch3D     = false
    @AppStorage("gpsmap.traffic")    private var traffic     = false
    @AppStorage("gpsmap.poi")        private var poi         = true
    @AppStorage("gpsmap.selectable") private var selectable  = false
    @AppStorage("gpsmap.compass")    private var compass     = true
    @AppStorage("gpsmap.scale")      private var scale       = true
    @AppStorage("gpsmap.zoomLimit")  private var zoomLimit   = false
    @AppStorage("gpsmap.flyover")    private var flyover     = false

    @State private var showPanel = false
    @State private var lookAround: SOLookAroundItem?
    @State private var lookAroundBusy = false
    @State private var lookAroundUnavailable = false

    private var config: SOMapConfig {
        SOMapConfig(
            style: SOMapStyleKind(rawValue: styleRaw) ?? .standard,
            realistic: realistic,
            pitch3D: pitch3D,
            traffic: traffic,
            poi: poi,
            selectable: selectable,
            tracking: SOMapTracking(rawValue: trackingRaw) ?? .heading,
            compass: compass,
            scale: scale,
            zoomLimit: zoomLimit,
            flyover: flyover
        )
    }

    var body: some View {
        SOVariant(sensor: "GPS", accent: SO.gpsAccent, bg: .none) {
            ZStack(alignment: .bottom) {
                GPSShowcaseMapView(
                    coordinate: validCoord,
                    course: loc.course,
                    horizontalAccuracy: max(0, loc.horizontalAccuracy),
                    config: config,
                    accent: SO.gpsAccent
                )
                .ignoresSafeArea()
                .soInteractive()   // the map owns pans / pinches

                // Apple-Maps-style control buttons on the trailing edge.
                HStack {
                    Spacer()
                    VStack(spacing: 10) {
                        mapButton(icon: "slider.horizontal.3", active: showPanel) {
                            withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
                                showPanel.toggle()
                            }
                        }
                        mapButton(icon: lookAroundBusy ? "hourglass" : "binoculars.fill", active: false) {
                            requestLookAround()
                        }
                    }
                    .padding(.trailing, 14)
                }
                .padding(.top, 8)   // SOVariant already clears the top chrome
                .frame(maxHeight: .infinity, alignment: .top)

                if lookAroundUnavailable {
                    VStack {
                        SOTextLabel("LOOK AROUND UNAVAILABLE HERE")
                            .font(.system(size: 11, weight: .heavy).width(.condensed))
                            .tracking(1)
                            .foregroundStyle(.white)
                            .padding(.horizontal, 16).padding(.vertical, 10)
                            .background(Capsule().fill(.black.opacity(0.8)))
                        Spacer()
                    }
                    .padding(.top, 110)
                    .transition(.opacity)
                }

                if showPanel {
                    controlPanel
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                } else if loc.showsFix {
                    infoSheet
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                } else {
                    GPSAcquiringSheet(loc: loc)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
        }
        .fullScreenCover(item: $lookAround) { item in
            SOLookAroundSheet(scene: item.scene)
        }
    }

    private var validCoord: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: loc.latitude, longitude: loc.longitude)
    }

    // MARK: Controls

    private func mapButton(icon: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            action()
        } label: {
            Image(systemName: icon)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(active ? .black : .white)
                .frame(width: 44, height: 44)
                .background {
                    if active { Circle().fill(SO.gpsAccent) }
                    else { Circle().fill(.ultraThinMaterial) }
                }
                .overlay(Circle().strokeBorder(.white.opacity(0.15), lineWidth: 0.5))
                .shadow(color: .black.opacity(0.3), radius: 6, y: 2)
        }
        .buttonStyle(.plain)
    }

    private var styleBinding: Binding<SOMapStyleKind> {
        Binding(get: { SOMapStyleKind(rawValue: styleRaw) ?? .standard },
                set: { styleRaw = $0.rawValue })
    }
    private var trackingBinding: Binding<SOMapTracking> {
        Binding(get: { SOMapTracking(rawValue: trackingRaw) ?? .heading },
                set: { trackingRaw = $0.rawValue })
    }

    private var controlPanel: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                SOLabel(text: "MAP OPTIONS", size: 9)
                Spacer()
                Button {
                    withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) { showPanel = false }
                } label: {
                    Image(systemName: "chevron.down")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(.white.opacity(0.6))
                }
                .buttonStyle(.plain)
            }

            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    segRow("STYLE", selection: styleBinding, options: SOMapStyleKind.allCases)
                    segRow("CAMERA TRACKING", selection: trackingBinding, options: SOMapTracking.allCases)
                    Divider().overlay(.white.opacity(0.1))
                    toggleRow("3D REALISTIC TERRAIN", $realistic)
                    toggleRow("3D TILT · MANUAL MODE", $pitch3D)
                    toggleRow("FLYOVER ORBIT", $flyover)
                    Divider().overlay(.white.opacity(0.1))
                    toggleRow("TRAFFIC", $traffic)
                    toggleRow("POINTS OF INTEREST", $poi)
                    toggleRow("TAPPABLE MAP FEATURES", $selectable)
                    Divider().overlay(.white.opacity(0.1))
                    toggleRow("COMPASS", $compass)
                    toggleRow("SCALE BAR", $scale)
                    toggleRow("ZOOM LIMIT", $zoomLimit)
                }
            }
            .soInteractive()
            .frame(maxHeight: 280)
        }
        .padding(20)
        .padding(.bottom, 90)
        .frame(maxWidth: .infinity)
        .background(
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .fill(Color.black.opacity(0.85))
                .overlay(.ultraThinMaterial.opacity(0.6))
        )
    }

    private func segRow<T: SOSegOption>(_ title: String, selection: Binding<T>, options: [T]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            SOLabel(text: title, size: 8)
            Picker(title, selection: selection) {
                ForEach(options) { Text($0.label).tag($0) }
            }
            .pickerStyle(.segmented)
        }
    }

    private func toggleRow(_ title: String, _ value: Binding<Bool>) -> some View {
        Toggle(isOn: value) {
            Text(title)
                .font(.system(size: 12, weight: .semibold).width(.condensed))
                .tracking(1)
                .foregroundStyle(.white)
        }
        .tint(SO.gpsAccent)
    }

    // MARK: Look Around

    private func requestLookAround() {
        let coord = validCoord
        guard CLLocationCoordinate2DIsValid(coord), coord.latitude != 0 || coord.longitude != 0 else {
            showUnavailable(); return
        }
        lookAroundBusy = true
        Task {
            let request = MKLookAroundSceneRequest(coordinate: coord)
            let scene = try? await request.scene
            await MainActor.run {
                lookAroundBusy = false
                if let scene {
                    lookAround = SOLookAroundItem(scene: scene)
                } else {
                    showUnavailable()
                }
            }
        }
    }

    private func showUnavailable() {
        withAnimation { lookAroundUnavailable = true }
        Task {
            try? await Task.sleep(nanoseconds: 2_200_000_000)
            await MainActor.run { withAnimation { lookAroundUnavailable = false } }
        }
    }

    private var infoSheet: some View {
        VStack(alignment: .leading, spacing: 14) {
            Capsule().fill(.white.opacity(0.3)).frame(width: 36, height: 4)
                .frame(maxWidth: .infinity)
            HStack {
                SOLabel(text: "CURRENT POSITION", size: 9)
                Spacer()
                GPSFixBadge(loc: loc)
            }
            if let place = intel.place {
                Text(place.title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.85))
                    .lineLimit(1)
            }
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], spacing: 14) {
                mapInfoRow("LAT",   String(format: "%.6f", loc.latitude))
                mapInfoRow("LON",   String(format: "%.6f", loc.longitude))
                mapInfoRow("ALT",   loc.soAlt)
                mapInfoRow("SPEED", loc.soSpeedMS)
                mapInfoRow("COURSE", loc.soCourse)
                mapInfoRow("H.ACC", accBadge)
            }
        }
        .padding(.horizontal, 24).padding(.top, 14).padding(.bottom, 20)
        .background(
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .fill(Color.black.opacity(0.85))
                .overlay(.ultraThinMaterial.opacity(0.6))
        )
    }

    private var accBadge: some View {
        let acc = max(0, loc.horizontalAccuracy)
        let (label, color): (String, Color) = {
            if acc < 10 { return ("OK", .green) }
            if acc < 30 { return ("FAIR", .yellow) }
            return ("POOR", .red)
        }()
        return HStack(spacing: 4) {
            Circle().fill(color).frame(width: 6, height: 6)
            Text("\(label) \(String(format: "%.1f", acc))m")
                .font(.system(size: 13, weight: .semibold, design: .monospaced))
                .foregroundStyle(color)
                .lineLimit(1).minimumScaleFactor(0.7)
        }
    }

    private func mapInfoRow(_ k: String, _ v: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            SOLabel(text: k, size: 8)
            Text(v).font(.system(size: 16, weight: .semibold, design: .monospaced))
                .foregroundStyle(.white).monospacedDigit()
                .lineLimit(1).minimumScaleFactor(0.7)
        }
    }

    private func mapInfoRow(_ k: String, _ v: some View) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            SOLabel(text: k, size: 8)
            v
        }
    }
}

// MARK: - GPS Map showcase — configuration model

protocol SOSegOption: Identifiable, Hashable {
    var label: String { get }
}

enum SOMapStyleKind: String, CaseIterable, SOSegOption {
    case standard, hybrid, imagery
    var id: String { rawValue }
    var label: String {
        switch self {
        case .standard: return "Standard"
        case .hybrid:   return "Hybrid"
        case .imagery:  return "Satellite"
        }
    }
}

enum SOMapTracking: String, CaseIterable, SOSegOption {
    case off, follow, heading
    var id: String { rawValue }
    var label: String {
        switch self {
        case .off:     return "Off"
        case .follow:  return "Follow"
        case .heading: return "Heading"
        }
    }
}

struct SOMapConfig {
    var style: SOMapStyleKind
    var realistic: Bool
    var pitch3D: Bool
    var traffic: Bool
    var poi: Bool
    var selectable: Bool
    var tracking: SOMapTracking
    var compass: Bool
    var scale: Bool
    var zoomLimit: Bool
    var flyover: Bool

    var trackingMode: MKUserTrackingMode {
        switch tracking {
        case .off:     return .none
        case .follow:  return .follow
        case .heading: return .followWithHeading
        }
    }

    // Properties that only affect the static map presentation (so we can skip
    // re-applying the preferredConfiguration on every camera tick).
    func displayEquals(_ o: SOMapConfig) -> Bool {
        style == o.style && realistic == o.realistic && traffic == o.traffic &&
        poi == o.poi && selectable == o.selectable && compass == o.compass &&
        scale == o.scale && zoomLimit == o.zoomLimit
    }
}

// MARK: - GPS Map showcase — MKMapView wrapper

private struct GPSShowcaseMapView: UIViewRepresentable {
    var coordinate: CLLocationCoordinate2D
    var course: Double
    var horizontalAccuracy: Double
    var config: SOMapConfig
    var accent: Color

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> MKMapView {
        let map = MKMapView()
        map.delegate = context.coordinator
        map.showsUserLocation = true     // native dot + accuracy halo + heading
        map.isPitchEnabled = true
        map.isRotateEnabled = true
        map.isZoomEnabled = true
        map.isScrollEnabled = true
        context.coordinator.accent = UIColor(accent)
        context.coordinator.map = map
        return map
    }

    func updateUIView(_ map: MKMapView, context: Context) {
        context.coordinator.accent = UIColor(accent)
        context.coordinator.update(map,
                                   coordinate: coordinate,
                                   course: course,
                                   accuracy: horizontalAccuracy,
                                   config: config)
    }

    final class Coordinator: NSObject, MKMapViewDelegate {
        weak var map: MKMapView?
        var accent: UIColor = .systemBlue
        private var applied: SOMapConfig?
        private var didInitialCenter = false
        private var flyoverTimer: Timer?
        private var flyoverHeading: Double = 0

        deinit { flyoverTimer?.invalidate() }

        func update(_ map: MKMapView,
                    coordinate: CLLocationCoordinate2D,
                    course: Double,
                    accuracy: Double,
                    config c: SOMapConfig) {
            self.map = map
            let valid = CLLocationCoordinate2DIsValid(coordinate) &&
                        (coordinate.latitude != 0 || coordinate.longitude != 0)

            if applied?.displayEquals(c) != true {
                applyDisplay(map, c)
            }

            if c.flyover {
                if flyoverTimer == nil {
                    startFlyover(map, around: valid ? coordinate : map.centerCoordinate)
                }
            } else {
                if flyoverTimer != nil {
                    stopFlyover()
                    map.setUserTrackingMode(c.trackingMode, animated: true)
                }
                if applied?.tracking != c.tracking {
                    map.setUserTrackingMode(c.trackingMode, animated: true)
                }
                if c.tracking == .off, valid {
                    let pitchChanged = applied?.pitch3D != c.pitch3D
                    if !didInitialCenter || pitchChanged {
                        if c.pitch3D {
                            map.setCamera(
                                MKMapCamera(lookingAtCenter: coordinate,
                                            fromDistance: 600,
                                            pitch: 55,
                                            heading: course >= 0 ? course : 0),
                                animated: true)
                        } else if !didInitialCenter {
                            map.setRegion(
                                MKCoordinateRegion(center: coordinate,
                                                   latitudinalMeters: 500,
                                                   longitudinalMeters: 500),
                                animated: true)
                        }
                        didInitialCenter = true
                    }
                }
            }

            applied = c
        }

        private func applyDisplay(_ map: MKMapView, _ c: SOMapConfig) {
            let elevation: MKMapConfiguration.ElevationStyle = c.realistic ? .realistic : .flat
            let poiFilter: MKPointOfInterestFilter = c.poi ? .includingAll : .excludingAll

            switch c.style {
            case .standard:
                let cfg = MKStandardMapConfiguration(elevationStyle: elevation, emphasisStyle: .default)
                cfg.showsTraffic = c.traffic
                cfg.pointOfInterestFilter = poiFilter
                map.preferredConfiguration = cfg
            case .hybrid:
                let cfg = MKHybridMapConfiguration(elevationStyle: elevation)
                cfg.showsTraffic = c.traffic
                cfg.pointOfInterestFilter = poiFilter
                map.preferredConfiguration = cfg
            case .imagery:
                map.preferredConfiguration = MKImageryMapConfiguration(elevationStyle: elevation)
            }

            map.selectableMapFeatures = c.selectable
                ? [.pointsOfInterest, .physicalFeatures, .territories]
                : []
            map.showsCompass = c.compass
            map.showsScale = c.scale

            let range = c.zoomLimit
                ? MKMapView.CameraZoomRange(minCenterCoordinateDistance: 150,
                                            maxCenterCoordinateDistance: 4000)
                : MKMapView.CameraZoomRange(minCenterCoordinateDistance: 1)
            if let range { map.setCameraZoomRange(range, animated: true) }
        }

        private func startFlyover(_ map: MKMapView, around coord: CLLocationCoordinate2D) {
            map.setUserTrackingMode(.none, animated: false)
            flyoverHeading = map.camera.heading
            flyoverTimer = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { [weak self, weak map] _ in
                guard let self, let map else { return }
                self.flyoverHeading = (self.flyoverHeading + 0.25).truncatingRemainder(dividingBy: 360)
                let cam = MKMapCamera(lookingAtCenter: coord,
                                      fromDistance: 900,
                                      pitch: 62,
                                      heading: self.flyoverHeading)
                map.setCamera(cam, animated: false)
            }
        }

        private func stopFlyover() {
            flyoverTimer?.invalidate()
            flyoverTimer = nil
        }
    }
}

// MARK: - GPS Map showcase — Look Around

private struct SOLookAroundItem: Identifiable {
    let id = UUID()
    let scene: MKLookAroundScene
}

private struct SOLookAroundSheet: View {
    let scene: MKLookAroundScene
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        ZStack(alignment: .topTrailing) {
            SOLookAroundContainer(scene: scene)
                .ignoresSafeArea()
            Button { dismiss() } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 36, height: 36)
                    .background(.ultraThinMaterial, in: Circle())
            }
            .buttonStyle(.plain)
            .padding(.top, 16)
            .padding(.trailing, 16)
        }
        .preferredColorScheme(.dark)
        .statusBarHidden(true)
    }
}

private struct SOLookAroundContainer: UIViewControllerRepresentable {
    let scene: MKLookAroundScene
    func makeUIViewController(context: Context) -> MKLookAroundViewController {
        let vc = MKLookAroundViewController(scene: scene)
        vc.isNavigationEnabled = true
        vc.showsRoadLabels = true
        return vc
    }
    func updateUIViewController(_ vc: MKLookAroundViewController, context: Context) {
        vc.scene = scene
    }
}

// ════════════════════════════════════════════════════════════
// Sensor 02 — HEADING / COMPASS
// ════════════════════════════════════════════════════════════
//
// Heading comes from the magnetometer and does NOT need a GPS fix; only true
// north (and therefore declination / Qibla bearing) needs a location. Variants
// gate on `headingValid` and show the acquiring/calibrating state otherwise.

struct SOHeading: View {
    let variant: Int
    @EnvironmentObject var loc: LocationSensorManager
    var body: some View {
        Group {
            switch variant {
            case 0: HeadingRose(loc: loc)
            case 1: HeadingRadar(loc: loc)
            case 2: HeadingBearing(loc: loc)
            default: HeadingDual(loc: loc)
            }
        }
        .geoIntelLifecycle(loc)
    }
}

/// Shows `content` once a valid heading sample exists, the calibrating state otherwise.
private struct HeadingGate<Content: View>: View {
    @ObservedObject var loc: LocationSensorManager
    var accent: Color = SO.headingAccent
    @ViewBuilder var content: () -> Content
    var body: some View {
        if loc.headingValid {
            content()
        } else {
            GeoAcquiringView(loc: loc, accent: accent, title: "HEADING", headingMode: true)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

/// "ACC ±4° · GOOD" capsule coloured by calibration level.
private struct HeadingAccuracyPill: View {
    let accuracy: Double
    var body: some View {
        let cal = GeoIntelService.calibration(accuracy: accuracy)
        let color: Color = cal.level >= 3 ? .green : (cal.level == 2 ? .yellow : .orange)
        return HStack(spacing: 6) {
            Circle().fill(color).frame(width: 5, height: 5)
            Text(accuracy >= 0 ? "ACC ±\(Int(accuracy.rounded()))° · \(cal.label)" : "ACC · \(cal.label)")
                .font(.system(size: 10, weight: .semibold))
                .lineLimit(1)
        }
        .padding(.horizontal, 10).padding(.vertical, 6)
        .background(Capsule().fill(color.opacity(0.15)))
        .foregroundStyle(color)
        .accessibilityElement(children: .combine)
    }
}

private struct HeadingRose: View {
    @ObservedObject var loc: LocationSensorManager
    @State private var useTrue = true
    var body: some View {
        SOVariant(sensor: "HEADING", accent: SO.headingAccent) {
            HeadingGate(loc: loc) {
                let showTrue = useTrue && loc.trueHeadingValid
                let deg = showTrue ? loc.trueHeading : loc.magneticHeading
                VStack(spacing: 0) {
                    Spacer().frame(height: 12)
                    ZStack {
                        SOCompassRose(heading: deg, accent: SO.headingAccent, size: 300)
                        VStack(spacing: 4) {
                            Text("\(Int(deg.rounded()) % 360)°")
                                .font(.system(size: 72, weight: .semibold, design: .rounded))
                                .monospacedDigit()
                                .foregroundStyle(.white)
                            Text(GeoIntelService.cardinal(deg))
                                .font(.system(size: 22, weight: .heavy).width(.condensed))
                                .tracking(8)
                                .foregroundStyle(SO.headingAccent)
                        }
                        .accessibilityElement(children: .combine)
                    }
                    Spacer(minLength: 12)
                    HStack(spacing: 10) {
                        HStack(spacing: 4) {
                            toggle("TRUE", active: showTrue, enabled: loc.trueHeadingValid) { useTrue = true }
                            toggle("MAG",  active: !showTrue, enabled: true) { useTrue = false }
                        }
                        .padding(4).background(Capsule().fill(.black.opacity(0.4)))
                        HeadingAccuracyPill(accuracy: loc.headingAccuracy)
                    }
                    SOLabel(text: footnote, size: 8, opacity: 0.45)
                        .multilineTextAlignment(.center)
                        .padding(.top, 10)
                        .padding(.horizontal, 18)
                    Spacer().frame(height: 12)
                }
            }
        }
    }
    private var footnote: String {
        if !loc.trueHeadingValid { return "True north needs a location fix · showing magnetic" }
        let cal = GeoIntelService.calibration(accuracy: loc.headingAccuracy)
        return cal.level >= 3 ? "CLHeading · magnetometer + location" : cal.hint
    }
    private func toggle(_ s: String, active: Bool, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(s)
                .font(.system(size: 10, weight: .heavy))
                .tracking(1)
                .padding(.horizontal, 14)
                .frame(minHeight: 44)
                .background(active ? Capsule().fill(SO.headingAccent) : Capsule().fill(Color.clear))
                .foregroundStyle(active ? .white : .white.opacity(enabled ? 0.5 : 0.25))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .accessibilityLabel(s == "TRUE" ? "True north" : "Magnetic north")
        .accessibilityAddTraits(active ? .isSelected : [])
    }
}

private struct HeadingRadar: View {
    @ObservedObject var loc: LocationSensorManager
    private let scope = Color(red: 0x22/255.0, green: 0xc5/255.0, blue: 0x5e/255.0)
    var body: some View {
        SOVariant(sensor: "HEADING", accent: scope, bg: .custom(
            LinearGradient(colors: [Color(red: 0.03, green: 0.15, blue: 0.10),
                                    Color(red: 0.01, green: 0.04, blue: 0.03)],
                           startPoint: .top, endPoint: .bottom))) {
            HeadingGate(loc: loc, accent: scope) {
                VStack(spacing: 0) {
                    Spacer().frame(height: 16)
                    Triangle().fill(scope).frame(width: 14, height: 20)
                    Text("\(Int(loc.bestHeading.rounded()) % 360)° \(loc.trueHeadingValid ? "T" : "M")")
                        .font(.system(size: 22, weight: .semibold, design: .monospaced))
                        .foregroundStyle(scope)
                        .padding(.top, 4)
                    Spacer(minLength: 16)
                    radar
                    Spacer(minLength: 16)
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("BRG: \(Int(loc.bestHeading.rounded()) % 360)° \(loc.trueHeadingValid ? "TRUE" : "MAG")")
                            Text(loc.headingAccuracy >= 0 ? "ACC: ±\(Int(loc.headingAccuracy.rounded()))°" : "ACC: —")
                            Text(loc.courseValid ? "COG: \(Int(loc.course.rounded()))°" : "COG: — (not moving)")
                        }
                        .font(.system(size: 11, weight: .semibold, design: .monospaced))
                        .foregroundStyle(scope.opacity(0.85))
                        Spacer()
                    }
                    .padding(.horizontal, 24).padding(.bottom, 12)
                }
            }
        }
    }
    /// Scope rotates with the device: N marker always points at real north;
    /// the hollow marker is course over ground when moving.
    private var radar: some View {
        SOTick { t in
            ZStack {
                ForEach([260, 200, 140, 80], id: \.self) { d in
                    Circle().strokeBorder(scope.opacity(0.27), lineWidth: 1)
                        .frame(width: CGFloat(d), height: CGFloat(d))
                }
                Rectangle().fill(scope.opacity(0.13)).frame(width: 260, height: 1)
                Rectangle().fill(scope.opacity(0.13)).frame(width: 1, height: 260)
                Path { p in
                    p.move(to: .init(x: 130, y: 130))
                    p.addArc(center: .init(x: 130, y: 130), radius: 130,
                             startAngle: .degrees(-90), endAngle: .degrees(-30), clockwise: false)
                    p.closeSubpath()
                }
                .fill(LinearGradient(colors: [scope.opacity(0.55), scope.opacity(0)],
                                     startPoint: .leading, endPoint: .trailing))
                .frame(width: 260, height: 260)
                .rotationEffect(.degrees(t * 120))
                ForEach(Array(["N", "E", "S", "W"].enumerated()), id: \.offset) { i, c in
                    Text(c)
                        .font(.system(size: 12, weight: .heavy, design: .monospaced))
                        .foregroundStyle(c == "N" ? Color(red: 0.52, green: 0.94, blue: 0.69) : scope.opacity(0.6))
                        .offset(y: -142)
                        .rotationEffect(.degrees(Double(i) * 90 - loc.bestHeading))
                }
                if loc.courseValid {
                    Circle().strokeBorder(Color(red: 0.52, green: 0.94, blue: 0.69), lineWidth: 2)
                        .frame(width: 10, height: 10)
                        .offset(y: -100)
                        .rotationEffect(.degrees(loc.course - loc.bestHeading))
                }
            }
            .frame(width: 300, height: 300)
        }
        .accessibilityHidden(true)
    }
}

private struct HeadingBearing: View {
    enum Target: String, CaseIterable { case magN = "MAG.N", trueN = "TRUE.N", qibla = "QIBLA" }
    @ObservedObject var loc: LocationSensorManager
    @State private var target: Target = .qibla
    private static let mecca = CLLocationCoordinate2D(latitude: 21.4225, longitude: 39.8262)

    var body: some View {
        SOVariant(sensor: "HEADING", accent: SO.headingAccent) {
            HeadingGate(loc: loc) {
                VStack(spacing: 0) {
                    Spacer().frame(height: 16)
                    SOLabel(text: "BEARING TO")
                    SOTextLabel(targetTitle)
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(.white).padding(.top, 4)
                    Text(targetSubtitle)
                        .font(.system(size: 12, weight: .semibold, design: .monospaced))
                        .foregroundStyle(.white.opacity(0.5))
                        .multilineTextAlignment(.center)
                        .padding(.top, 2)
                    Spacer(minLength: 16)
                    if let rot = arrowRotation {
                        arrow.rotationEffect(.degrees(rot))
                            .animation(.easeOut(duration: 0.25), value: rot)
                            .accessibilityLabel("Turn \(Int(((rot.truncatingRemainder(dividingBy: 360)) + 360).truncatingRemainder(dividingBy: 360))) degrees")
                    } else {
                        GeoAcquiringView(loc: loc, accent: SO.headingAccent, compact: true)
                    }
                    Spacer(minLength: 16)
                    if let km = distanceKm {
                        SOLabel(text: "DISTANCE", size: 9)
                        Text(km.formatted(.number.precision(.fractionLength(0))))
                            .font(.system(size: 56, weight: .semibold, design: .rounded))
                            .foregroundStyle(.white)
                        + Text(" km")
                            .font(.system(size: 18, weight: .semibold, design: .rounded))
                            .foregroundStyle(.white.opacity(0.5))
                        Spacer().frame(height: 16)
                    }
                    HStack(spacing: 6) {
                        ForEach(Target.allCases, id: \.self) { t in
                            chip(t, active: target == t, enabled: t != .trueN || loc.trueHeadingValid)
                        }
                    }
                    Spacer().frame(height: 12)
                }
            }
        }
    }

    private var targetTitle: String {
        switch target {
        case .magN: return "MAGNETIC NORTH"
        case .trueN: return "TRUE NORTH"
        case .qibla: return "QIBLA · MECCA"
        }
    }
    private var targetSubtitle: String {
        switch target {
        case .magN: return String(format: "Heading %.1f° magnetic", loc.magneticHeading)
        case .trueN: return loc.trueHeadingValid ? String(format: "Heading %.1f° true", loc.trueHeading) : "Needs a location fix"
        case .qibla:
            if let b = qiblaBearing { return String(format: "21.4225° N · 39.8262° E · bearing %.1f°", b) }
            return "21.4225° N · 39.8262° E · needs a location fix"
        }
    }
    private var qiblaBearing: Double? {
        guard let here = loc.lastLocation?.coordinate else { return nil }
        return GeoIntelService.bearing(from: here, to: Self.mecca)
    }
    private var distanceKm: Double? {
        guard target == .qibla, let here = loc.lastLocation else { return nil }
        return here.distance(from: CLLocation(latitude: Self.mecca.latitude, longitude: Self.mecca.longitude)) / 1000
    }
    /// Arrow rotation relative to the top of the device.
    private var arrowRotation: Double? {
        switch target {
        case .magN: return -loc.magneticHeading
        case .trueN: return loc.trueHeadingValid ? -loc.trueHeading : nil
        case .qibla:
            guard let b = qiblaBearing else { return nil }
            return b - loc.bestHeading
        }
    }

    private var arrow: some View {
        Image(systemName: "arrow.up")
            .font(.system(size: 140, weight: .black))
            .foregroundStyle(
                LinearGradient(colors: [SO.headingAccent, SO.headingAccent.opacity(0.4)],
                               startPoint: .top, endPoint: .bottom))
            .shadow(color: SO.headingAccent, radius: 16)
    }
    private func chip(_ t: Target, active: Bool, enabled: Bool) -> some View {
        Button { target = t } label: {
            Text(t.rawValue)
                .font(.system(size: 9.5, weight: .heavy)).tracking(1)
                .padding(.horizontal, 12)
                .frame(minHeight: 44)
                .background(Capsule().fill(active ? SO.headingAccent : Color.white.opacity(0.06)))
                .foregroundStyle(active ? .white : .white.opacity(enabled ? 0.6 : 0.25))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .accessibilityAddTraits(active ? .isSelected : [])
    }
}

private struct HeadingDual: View {
    @ObservedObject var loc: LocationSensorManager
    @ObservedObject private var intel = GeoIntelService.shared
    var body: some View {
        SOVariant(sensor: "HEADING", accent: SO.headingAccent) {
            HeadingGate(loc: loc) {
                let decl = GeoIntelService.declination(trueHeading: loc.trueHeading, magneticHeading: loc.magneticHeading)
                VStack(spacing: 0) {
                    Spacer().frame(height: 16)
                    HStack(spacing: 30) {
                        halfArc("MAGNETIC", deg: loc.magneticHeading,
                                color: Color(red: 0.38, green: 0.64, blue: 0.98))
                        halfArc("TRUE", deg: loc.trueHeadingValid ? loc.trueHeading : nil,
                                color: Color(red: 0.97, green: 0.44, blue: 0.44))
                    }
                    Spacer(minLength: 24)
                    SOLabel(text: "MAGNETIC DECLINATION", size: 9)
                    declinationBar(decl).padding(.horizontal, 18).padding(.top, 10)
                    Spacer().frame(height: 20)
                    SOFormattedLabel(format: "DECLINATION · LAST %d SAMPLES", value: intel.declinationHistory.count, size: 9)
                        .padding(.horizontal, 18)
                    Group {
                        if intel.declinationHistory.count >= 2 {
                            GeoSparkline(values: intel.declinationHistory, color: SO.headingAccent, symmetric: true)
                        } else {
                            SOLabel(text: decl == nil ? "needs a location fix for true north" : "collecting…",
                                    size: 8, opacity: 0.4)
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                        }
                    }
                    .frame(height: 48)
                    .padding(.horizontal, 18).padding(.top, 6)
                    Spacer().frame(height: 12)
                }
            }
        }
    }
    private func halfArc(_ label: String, deg: Double?, color: Color) -> some View {
        VStack(spacing: 4) {
            SOLabel(text: label, size: 9, opacity: 0.85).foregroundStyle(color)
            ZStack {
                Circle()
                    .trim(from: 0, to: 0.5)
                    .stroke(.white.opacity(0.08), lineWidth: 3)
                    .rotationEffect(.degrees(180))
                    .frame(width: 110, height: 110)
                if let deg {
                    Circle()
                        .trim(from: 0, to: max(0, min(0.5, (deg.truncatingRemainder(dividingBy: 360)) / 720)))
                        .stroke(color, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                        .rotationEffect(.degrees(180))
                        .frame(width: 110, height: 110)
                    Rectangle().fill(.white).frame(width: 2, height: 50)
                        .offset(y: -25)
                        .rotationEffect(.degrees(deg))
                }
                Circle().fill(.white).frame(width: 8, height: 8)
            }
            Text(deg.map { String(format: "%.1f°", $0) } ?? "—")
                .font(.system(size: 26, weight: .semibold, design: .monospaced))
                .foregroundStyle(color)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(deg.map { "\(label) \(Int($0.rounded())) degrees" } ?? "\(label) unavailable")
    }
    /// Marker offset proportional to declination over a ±30° scale.
    private func declinationBar(_ decl: Double?) -> some View {
        GeometryReader { geo in
            ZStack(alignment: .center) {
                RoundedRectangle(cornerRadius: 12).fill(.white.opacity(0.04))
                    .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(.white.opacity(0.08), lineWidth: 0.5))
                Rectangle().fill(.white.opacity(0.15)).frame(width: 1, height: 60)
                if let decl {
                    let half = geo.size.width / 2 - 20
                    Rectangle().fill(SO.headingAccent)
                        .frame(width: 24, height: 24)
                        .cornerRadius(4)
                        .shadow(color: SO.headingAccent, radius: 14)
                        .offset(x: CGFloat(max(-30, min(30, decl)) / 30) * half)
                }
                VStack {
                    Spacer()
                    Text(decl.map { String(format: "%+.1f° %@", $0, $0 >= 0 ? "E" : "W") } ?? "— (needs location fix)")
                        .font(.system(size: 9, weight: .semibold, design: .monospaced))
                        .foregroundStyle(.white.opacity(0.6))
                        .padding(.bottom, 4)
                }
                HStack {
                    Text("30°W"); Spacer(); Text("30°E")
                }
                .font(.system(size: 8, weight: .semibold, design: .monospaced))
                .foregroundStyle(.white.opacity(0.3))
                .padding(.horizontal, 8)
            }
        }
        .frame(height: 60)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(decl.map { String(format: "Declination %.1f degrees", $0) } ?? "Declination unavailable")
    }
}

// ════════════════════════════════════════════════════════════
// Sensor 03 — ACCELEROMETER
// ════════════════════════════════════════════════════════════
//
// Live CMAccelerometerData only. MAX / RMS / events / rate are statistics of
// the samples received while the variant is visible ("session").

private let soNoAccelDetail = "This device (or the Simulator) has no accelerometer."
private let soNoGyroDetail = "Device motion (gyroscope fusion) isn't available on this device or the Simulator."

/// Accelerometer samples → per-axis histories + session statistics.
private struct AccelSession {
    var x = SOLiveSeries(capacity: 100)
    var y = SOLiveSeries(capacity: 100)
    var z = SOLiveSeries(capacity: 100)
    var mag = SOLiveSeries(capacity: 100)
    /// |a| − 1 g (dynamic part) for the RMS figure.
    var dyn = SOLiveSeries(capacity: 2)
    private(set) var stamps: [Date] = []

    mutating func add(x ax: Double, y ay: Double, z az: Double, at t: Date) {
        let m = (ax * ax + ay * ay + az * az).squareRoot()
        x.add(ax, at: t); y.add(ay, at: t); z.add(az, at: t)
        mag.add(m, at: t)
        dyn.add(m - 1, at: t)
        stamps.append(t)
        if stamps.count > 40 { stamps.removeFirst(stamps.count - 40) }
    }

    /// Measured delivery rate over the last ≤40 samples.
    var rateHz: Double? {
        guard stamps.count >= 3, let f = stamps.first, let l = stamps.last else { return nil }
        let dt = l.timeIntervalSince(f)
        return dt > 0 ? Double(stamps.count - 1) / dt : nil
    }
}

private extension View {
    func accelSamples(_ motion: MotionSensorManager, _ handle: @escaping (Double, Double, Double, Date) -> Void) -> some View {
        onReceive(motion.samplePublisher) { s in
            guard s.sensorID == .accelerometer, case let .acceleration(x, y, z) = s.payload else { return }
            handle(x, y, z, s.wallTime)
        }
    }
}

struct SOAccel: View {
    let variant: Int
    @EnvironmentObject var motion: MotionSensorManager
    var body: some View {
        switch variant {
        case 0: AccelGForce(motion: motion)
        case 1: AccelLevel(motion: motion)
        case 2: AccelScope(motion: motion)
        default: AccelShake(motion: motion)
        }
    }
}

private struct AccelGForce: View {
    @ObservedObject var motion: MotionSensorManager
    @State private var session = AccelSession()
    var body: some View {
        let mag = (motion.accX * motion.accX + motion.accY * motion.accY + motion.accZ * motion.accZ).squareRoot()
        SOVariant(sensor: "ACCEL", accent: SO.accelAccent) {
            SOLiveGate(available: motion.isAccelerometerAvailable, icon: "move.3d",
                       title: "No accelerometer", detail: soNoAccelDetail, accent: SO.accelAccent) {
                VStack(spacing: 0) {
                    Spacer().frame(height: 12)
                    SOLabel(text: "G-Force · Lateral")
                    Spacer().frame(height: 16)
                    gBall.frame(width: 270, height: 270)
                    Spacer().frame(height: 14)
                    SOLabel(text: session.mag.max.map { String(format: "PEAK %.2f G · session", $0) } ?? "PEAK — · session", size: 9)
                    (Text(String(format: "%.2f", mag))
                        .font(.system(size: 60, weight: .semibold, design: .rounded))
                        .foregroundStyle(.white)
                    + Text("g").font(.system(size: 24, weight: .semibold, design: .rounded))
                        .foregroundStyle(.white.opacity(0.5)))
                        .monospacedDigit()
                        .lineLimit(1).minimumScaleFactor(0.5)
                    Spacer(minLength: 12)
                    SOTickerBar(accent: SO.accelAccent, items: [
                        .init(label: "MAG", value: String(format: "%.2f g", mag)),
                        .init(label: "MAX", value: SOLiveFormat.opt(session.mag.max, "%.2f g"), accent: true),
                        .init(label: "RMS Δ", value: SOLiveFormat.opt(session.dyn.rms, "%.2f g")),
                    ])
                    .padding(.horizontal, 18)
                    SOLiveCaption("MAX and RMS of (|a| − 1 g) since this screen opened. Red ring = 2 g lateral.")
                        .padding(.top, 6)
                    Spacer().frame(height: 12)
                }
            }
        }
        .accelSamples(motion) { x, y, z, t in session.add(x: x, y: y, z: z, at: t) }
    }
    private var gBall: some View {
        ZStack {
            ForEach([0.25, 0.5, 0.75, 1.0], id: \.self) { r in
                Circle()
                    .strokeBorder(r == 1.0 ? Color.red : .white.opacity(0.12),
                                  style: .init(lineWidth: 1, dash: r == 1.0 ? [] : [2, 4]))
                    .frame(width: 250 * r, height: 250 * r)
            }
            Rectangle().fill(.white.opacity(0.1)).frame(width: 250, height: 0.5)
            Rectangle().fill(.white.opacity(0.1)).frame(width: 0.5, height: 250)
            // ball: lateral x / y, ±2 g at the red ring
            let x = max(-1, min(1, motion.accX / 2)) * 110
            let y = max(-1, min(1, -motion.accY / 2)) * 110
            Circle().fill(SO.accelAccent.opacity(0.15)).frame(width: 44, height: 44)
                .offset(x: CGFloat(x), y: CGFloat(y))
            Circle().fill(SO.accelAccent).frame(width: 28, height: 28)
                .overlay(Circle().strokeBorder(.white, lineWidth: 2))
                .shadow(color: SO.accelAccent, radius: 14)
                .offset(x: CGFloat(x), y: CGFloat(y))
        }
        .accessibilityHidden(true)
    }
}

private struct AccelLevel: View {
    @ObservedObject var motion: MotionSensorManager
    /// Tilt of an axis from horizontal, from the gravity component it carries.
    private func tilt(_ g: Double) -> Double { asin(max(-1, min(1, g))) * 180 / .pi }
    var body: some View {
        SOVariant(sensor: "ACCEL", accent: SO.accelAccent) {
            SOLiveGate(available: motion.isAccelerometerAvailable, icon: "move.3d",
                       title: "No accelerometer", detail: soNoAccelDetail, accent: SO.accelAccent) {
                VStack(spacing: 0) {
                    Spacer().frame(height: 12)
                    SOLabel(text: "Spirit Level · Tilt")
                    Spacer().frame(height: 14)
                    vial
                    Spacer().frame(height: 24)
                    HStack {
                        tiltCol("X TILT", value: tilt(motion.accX))
                        Spacer()
                        tiltCol("Y TILT", value: tilt(motion.accY))
                    }
                    .padding(.horizontal, 40)
                    Spacer().frame(height: 22)
                    SOLabel(text: "HORIZONTAL · X-AXIS", size: 9).padding(.horizontal, 18)
                    horizontalVial.frame(height: 32)
                        .padding(.horizontal, 18).padding(.top, 8)
                    SOLiveCaption("Lay the phone flat on its back; tilt = asin(gravity component).")
                        .padding(.top, 8)
                    Spacer(minLength: 12)
                }
            }
        }
    }
    private var vial: some View {
        ZStack {
            Circle().fill(
                RadialGradient(colors: [Color(red: 0.10, green: 0.19, blue: 0.31),
                                        Color(red: 0.04, green: 0.08, blue: 0.14)],
                               center: .center, startRadius: 0, endRadius: 130))
                .overlay(Circle().strokeBorder(.white.opacity(0.12), lineWidth: 1.5))
                .frame(width: 250, height: 250)
            Rectangle().fill(.white.opacity(0.18)).frame(width: 250, height: 1)
            Rectangle().fill(.white.opacity(0.18)).frame(width: 1, height: 250)
            Circle().strokeBorder(.white.opacity(0.18), style: .init(lineWidth: 1, dash: [3, 4]))
                .frame(width: 68, height: 68)
            // bubble floats to the high side
            let bx = max(-1, min(1, -motion.accX)) * 70
            let by = max(-1, min(1, motion.accY)) * 70
            Circle().fill(.white.opacity(0.2))
                .frame(width: 60, height: 60)
                .overlay(Circle().fill(.white.opacity(0.5)).frame(width: 24, height: 24).offset(x: -8, y: -8))
                .offset(x: CGFloat(bx), y: CGFloat(by))
        }
        .accessibilityHidden(true)
    }
    private func tiltCol(_ l: String, value: Double) -> some View {
        VStack(spacing: 4) {
            SOLabel(text: l, size: 9)
            Text(String(format: "%+.1f°", value))
                .font(.system(size: 36, weight: .semibold, design: .monospaced))
                .monospacedDigit()
                .lineLimit(1).minimumScaleFactor(0.6)
                .foregroundStyle(.white)
        }
    }
    private var horizontalVial: some View {
        ZStack(alignment: .center) {
            Capsule()
                .fill(LinearGradient(colors: [Color(red: 0.04, green: 0.08, blue: 0.14),
                                              Color(red: 0.10, green: 0.19, blue: 0.31),
                                              Color(red: 0.04, green: 0.08, blue: 0.14)],
                                     startPoint: .leading, endPoint: .trailing))
                .overlay(Capsule().strokeBorder(.white.opacity(0.12), lineWidth: 1))
            Rectangle().fill(.white.opacity(0.18)).frame(width: 1)
            Circle().fill(.white.opacity(0.25)).frame(width: 24, height: 24)
                .overlay(Circle().strokeBorder(.white, lineWidth: 1))
                .offset(x: CGFloat(max(-1, min(1, -motion.accX)) * 80))
        }
        .accessibilityHidden(true)
    }
}

private struct AccelScope: View {
    @ObservedObject var motion: MotionSensorManager
    @State private var session = AccelSession()
    var body: some View {
        SOVariant(sensor: "ACCEL", accent: SO.accelAccent) {
            SOLiveGate(available: motion.isAccelerometerAvailable, icon: "move.3d",
                       title: "No accelerometer", detail: soNoAccelDetail, accent: SO.accelAccent) {
                VStack(spacing: 0) {
                    Spacer().frame(height: 12)
                    SOLabel(text: "Triple-Axis · Oscilloscope")
                    Spacer().frame(height: 12)
                    trace("X", session.x, value: motion.accX, color: .red)
                    trace("Y", session.y, value: motion.accY, color: .green)
                    trace("Z", session.z, value: motion.accZ, color: SO.accelAccent)
                    SOLiveCaption("Last \(session.x.capacity) real samples per axis (g).")
                    Spacer(minLength: 12)
                    SOTickerBar(accent: SO.accelAccent, items: [
                        .init(label: "RATE", value: SOLiveFormat.opt(session.rateHz, "%.0f Hz")),
                        .init(label: "SAMPLES", value: "\(session.mag.count)"),
                        .init(label: "PEAK |a|", value: SOLiveFormat.opt(session.mag.max, "%.2f g"), accent: true),
                    ])
                    .padding(.horizontal, 18)
                    Spacer().frame(height: 12)
                }
            }
        }
        .accelSamples(motion) { x, y, z, t in session.add(x: x, y: y, z: z, at: t) }
    }
    private func trace(_ axis: String, _ series: SOLiveSeries, value: Double, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                SOLabel(text: axis, size: 9, opacity: 0.85)
                    .foregroundStyle(color)
                Spacer()
                Text(String(format: "%+.3f g", value))
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(color)
            }
            SOLiveChart(values: series.values, accent: color, minSpan: 0.2, fill: false)
                .frame(height: 56)
                .background(.white.opacity(0.04))
                .clipShape(RoundedRectangle(cornerRadius: 8))
        }
        .padding(.horizontal, 18).padding(.vertical, 6)
    }
}

private struct AccelShake: View {
    @ObservedObject var motion: MotionSensorManager
    private let threshold = 1.6
    @State private var events = 0
    @State private var above = false
    @State private var lastEvent = Date.distantPast
    @State private var bins: [Double] = []
    @State private var binStart = Date()
    @State private var binMax = 0.0

    var body: some View {
        let mag = (motion.accX * motion.accX + motion.accY * motion.accY + motion.accZ * motion.accZ).squareRoot()
        let shaking = mag > threshold
        SOVariant(sensor: "ACCEL", accent: SO.accelAccent) {
            SOLiveGate(available: motion.isAccelerometerAvailable, icon: "move.3d",
                       title: "No accelerometer", detail: soNoAccelDetail, accent: SO.accelAccent) {
                VStack(spacing: 0) {
                    Spacer().frame(height: 12)
                    SOLabel(text: "Shake Detector")
                    Text(shaking ? "SHAKE" : "STILL")
                        .font(.system(size: 96, weight: .heavy).width(.condensed))
                        .tracking(4)
                        .lineLimit(1).minimumScaleFactor(0.5)
                        .foregroundStyle(shaking ? SO.accelAccent : .white.opacity(0.4))
                        .shadow(color: shaking ? SO.accelAccent : .clear, radius: 28)
                    Spacer().frame(height: 12)
                    SOLabel(text: "PEAK |a| PER SECOND · last 24 s", size: 9).padding(.horizontal, 18)
                    peakBars
                        .frame(height: 80, alignment: .bottom)
                        .padding(.horizontal, 18).padding(.top, 8)
                    SOLiveCaption("A shake event = |a| crossing \(String(format: "%.1f", threshold)) g, counted since this screen opened.")
                        .padding(.horizontal, 24).padding(.top, 8)
                    Spacer(minLength: 12)
                    SOTickerBar(accent: SO.accelAccent, items: [
                        .init(label: "THRESH", value: String(format: "%.2f g", threshold)),
                        .init(label: "CURR",   value: String(format: "%.2f g", mag), accent: shaking),
                        .init(label: "EVENTS", value: "\(events)"),
                    ])
                    .padding(.horizontal, 18)
                    Spacer().frame(height: 12)
                }
            }
        }
        .accelSamples(motion) { x, y, z, t in
            let m = (x * x + y * y + z * z).squareRoot()
            if m > threshold, !above, t.timeIntervalSince(lastEvent) > 0.5 {
                events += 1
                lastEvent = t
            }
            above = m > threshold
            binMax = max(binMax, m)
            if t.timeIntervalSince(binStart) >= 1 {
                bins.append(binMax)
                if bins.count > 24 { bins.removeFirst(bins.count - 24) }
                binMax = 0
                binStart = t
            }
        }
    }
    private var peakBars: some View {
        let top = max(2.0, bins.max() ?? 0)
        return HStack(alignment: .bottom, spacing: 4) {
            ForEach(0..<24, id: \.self) { i in
                let idx = i - (24 - bins.count)
                let v = idx >= 0 ? bins[idx] : 0
                Capsule().fill(v > threshold ? SO.accelAccent : SO.accelAccent.opacity(idx >= 0 ? 0.45 : 0.08))
                    .frame(maxWidth: 10)
                    .frame(height: max(4, 76 * v / top))
            }
        }
        .accessibilityHidden(true)
    }
}

// ════════════════════════════════════════════════════════════
// Sensor 04 — GYROSCOPE
// ════════════════════════════════════════════════════════════

struct SOGyro: View {
    let variant: Int
    @EnvironmentObject var motion: MotionSensorManager
    var body: some View {
        switch variant {
        case 0: GyroCockpit(motion: motion)
        case 1: GyroGimbal(motion: motion)
        case 2: GyroSpin(motion: motion)
        default: GyroIntegrator(motion: motion)
        }
    }
}

private struct GyroCockpit: View {
    @ObservedObject var motion: MotionSensorManager
    var body: some View {
        SOVariant(sensor: "GYRO", accent: SO.gyroAccent) {
            SOLiveGate(available: motion.isDeviceMotionAvailable, icon: "gyroscope",
                       title: "No gyroscope", detail: soNoGyroDetail, accent: SO.gyroAccent) {
                VStack(spacing: 0) {
                    Spacer().frame(height: 12)
                    SOLabel(text: "Attitude Indicator")
                    Spacer().frame(height: 24)
                    horizon.frame(width: 260, height: 260)
                    Spacer().frame(height: 24)
                    HStack {
                        metric("PITCH", value: motion.pitch * 180 / .pi)
                        Spacer()
                        metric("ROLL",  value: motion.roll * 180 / .pi)
                        Spacer()
                        metric("YAW",   value: motion.yaw * 180 / .pi)
                    }
                    .padding(.horizontal, 28)
                    Spacer(minLength: 12)
                }
            }
        }
    }
    private var horizon: some View {
        ZStack {
            Circle().strokeBorder(.white.opacity(0.2), lineWidth: 2)
            Circle()
                .fill(LinearGradient(colors: [Color(red: 0.40, green: 0.62, blue: 0.85),
                                              Color(red: 0.40, green: 0.62, blue: 0.85),
                                              Color(red: 0.55, green: 0.40, blue: 0.20),
                                              Color(red: 0.55, green: 0.40, blue: 0.20)],
                                     startPoint: .top, endPoint: .bottom))
                .clipShape(Circle())
                .rotationEffect(.degrees(motion.roll * 180 / .pi))
                .offset(y: CGFloat(motion.pitch) * 60)
                .clipShape(Circle())
            // pitch ladder (10° steps)
            ForEach([-30, -20, -10, 10, 20, 30], id: \.self) { p in
                Rectangle().fill(.white.opacity(0.4))
                    .frame(width: 60, height: 1)
                    .offset(y: CGFloat(-p) * 3)
            }
            Triangle().fill(SO.gyroAccent).frame(width: 16, height: 14)
                .offset(y: -120)
            Rectangle().fill(.white).frame(width: 60, height: 2)
            Circle().fill(.white).frame(width: 6, height: 6)
        }
        .accessibilityHidden(true)
    }
    private func metric(_ l: String, value: Double) -> some View {
        VStack(spacing: 2) {
            SOLabel(text: l, size: 9)
            Text(String(format: "%+.0f°", value))
                .font(.system(size: 24, weight: .semibold, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(SO.gyroAccent)
        }
    }
}

private struct GyroGimbal: View {
    @ObservedObject var motion: MotionSensorManager
    var body: some View {
        SOVariant(sensor: "GYRO", accent: SO.gyroAccent) {
            SOLiveGate(available: motion.isDeviceMotionAvailable, icon: "gyroscope",
                       title: "No gyroscope", detail: soNoGyroDetail, accent: SO.gyroAccent) {
                VStack(spacing: 0) {
                    Spacer().frame(height: 12)
                    SOLabel(text: "3-Axis Gimbal")
                    Spacer().frame(height: 30)
                    gimbal.frame(width: 280, height: 280)
                    Spacer(minLength: 12)
                    SOTickerBar(accent: SO.gyroAccent, items: [
                        .init(label: "ROLL",  value: String(format: "%.0f°", motion.roll * 180 / .pi)),
                        .init(label: "PITCH", value: String(format: "%.0f°", motion.pitch * 180 / .pi)),
                        .init(label: "YAW",   value: String(format: "%.0f°", motion.yaw * 180 / .pi), accent: true),
                    ])
                    .padding(.horizontal, 18)
                    Spacer().frame(height: 12)
                }
            }
        }
    }
    private var gimbal: some View {
        ZStack {
            Circle().strokeBorder(SO.gyroAccent.opacity(0.6), lineWidth: 2)
                .frame(width: 260, height: 260)
                .rotationEffect(.degrees(motion.roll * 180 / .pi))
            Circle().strokeBorder(SO.gyroAccent.opacity(0.4), lineWidth: 2)
                .frame(width: 200, height: 200)
                .rotationEffect(.degrees(motion.pitch * 180 / .pi))
            Circle().strokeBorder(SO.gyroAccent.opacity(0.25), lineWidth: 2)
                .frame(width: 140, height: 140)
                .rotationEffect(.degrees(motion.yaw * 180 / .pi))
            ForEach(0..<3, id: \.self) { i in
                Circle().fill(SO.gyroAccent)
                    .frame(width: 10, height: 10)
                    .shadow(color: SO.gyroAccent, radius: 6)
                    .offset(y: -CGFloat([130, 100, 70][i]))
                    .rotationEffect(.degrees([motion.roll, motion.pitch, motion.yaw][i] * 180 / .pi))
            }
            Circle().fill(.white).frame(width: 8, height: 8)
        }
        .accessibilityHidden(true)
    }
}

private struct GyroSpin: View {
    @ObservedObject var motion: MotionSensorManager
    @State private var peak = SOLiveSeries(capacity: 2)
    var body: some View {
        let mag = (motion.rotX * motion.rotX + motion.rotY * motion.rotY + motion.rotZ * motion.rotZ).squareRoot()
        SOVariant(sensor: "GYRO", accent: SO.gyroAccent) {
            SOLiveGate(available: motion.isDeviceMotionAvailable, icon: "gyroscope",
                       title: "No gyroscope", detail: soNoGyroDetail, accent: SO.gyroAccent) {
                VStack(spacing: 0) {
                    Spacer().frame(height: 12)
                    SOLabel(text: "Spin Rate · rad/s")
                    Spacer().frame(height: 16)
                    SORadialGauge(value: min(1.0, mag / 5.0),
                                  label: "rotation rate",
                                  valueText: String(format: "%.2f", mag),
                                  accent: SO.gyroAccent, ticks: 14, size: 240)
                    SOLabel(text: peak.max.map { String(format: "PEAK %.2f rad/s · session", $0) } ?? "PEAK — · session", size: 9)
                        .padding(.top, 6)
                    Spacer().frame(height: 18)
                    axisStrip
                    Spacer(minLength: 12)
                    SOTickerBar(accent: SO.gyroAccent, items: [
                        .init(label: "X",   value: String(format: "%+.2f", motion.rotX)),
                        .init(label: "Y",   value: String(format: "%+.2f", motion.rotY)),
                        .init(label: "Z",   value: String(format: "%+.2f", motion.rotZ), accent: true),
                    ])
                    .padding(.horizontal, 18)
                    Spacer().frame(height: 12)
                }
            }
        }
        .onReceive(motion.samplePublisher) { s in
            guard s.sensorID == .deviceMotion, case let .deviceMotion(p) = s.payload else { return }
            peak.add((p.rotationX * p.rotationX + p.rotationY * p.rotationY + p.rotationZ * p.rotationZ).squareRoot(), at: s.wallTime)
        }
    }
    private var axisStrip: some View {
        HStack(spacing: 8) {
            ForEach(["X","Y","Z"], id: \.self) { axis in
                let val = axis == "X" ? motion.rotX : axis == "Y" ? motion.rotY : motion.rotZ
                let color: Color = axis == "X" ? .red : axis == "Y" ? .green : SO.gyroAccent
                VStack(spacing: 4) {
                    Text(axis).font(.system(size: 11, weight: .heavy)).foregroundStyle(color)
                    GeometryReader { geo in
                        ZStack(alignment: .center) {
                            RoundedRectangle(cornerRadius: 3).fill(.white.opacity(0.06))
                            let w = max(2, min(1, abs(val) / 5.0) * geo.size.width / 2)
                            RoundedRectangle(cornerRadius: 3).fill(color)
                                .frame(width: w)
                                .offset(x: CGFloat(val < 0 ? -w/2 : w/2))
                        }
                    }
                    .frame(height: 8)
                }
            }
        }
        .padding(.horizontal, 24)
        .accessibilityHidden(true)
    }
}

private struct GyroIntegrator: View {
    @ObservedObject var motion: MotionSensorManager
    /// Signed integrated angle per axis (rad) — drives the rings.
    @State private var angle: [Double] = [0, 0, 0]
    /// Absolute rotation travelled per axis (rad).
    @State private var travel: [Double] = [0, 0, 0]
    /// ∫|ω| dt (rad).
    @State private var total = 0.0
    @State private var lastT: Date?

    var body: some View {
        let turns = travel.map { $0 / (2 * .pi) }
        SOVariant(sensor: "GYRO", accent: SO.gyroAccent) {
            SOLiveGate(available: motion.isDeviceMotionAvailable, icon: "gyroscope",
                       title: "No gyroscope", detail: soNoGyroDetail, accent: SO.gyroAccent) {
                VStack(spacing: 0) {
                    Spacer().frame(height: 12)
                    SOLabel(text: "Total Rotations · session")
                    Spacer().frame(height: 10)
                    SOHero(text: String(format: "%.1f", total / (2 * .pi)), size: 120, color: SO.gyroAccent,
                           glow: SO.gyroAccent)
                        .lineLimit(1).minimumScaleFactor(0.5)
                    SOTextLabel("REVOLUTIONS")
                        .font(.system(size: 12, weight: .heavy))
                        .tracking(3)
                        .foregroundStyle(.white.opacity(0.4))
                    Spacer().frame(height: 18)
                    ringStack.frame(width: 240, height: 240)
                    SOLiveCaption("∫|ω| dt (0.02 rad/s noise deadband) since this screen opened; rings turn with the integrated X / Y / Z angle.")
                        .padding(.horizontal, 24).padding(.top, 8)
                    Spacer(minLength: 10)
                    SOLiveButton(title: "Reset", icon: "arrow.counterclockwise", accent: SO.gyroAccent) {
                        angle = [0, 0, 0]; travel = [0, 0, 0]; total = 0; lastT = nil
                    }
                    Spacer().frame(height: 10)
                    SOTickerBar(accent: SO.gyroAccent, items: [
                        .init(label: "X TURNS", value: String(format: "%.2f", turns[0])),
                        .init(label: "Y TURNS", value: String(format: "%.2f", turns[1])),
                        .init(label: "Z TURNS", value: String(format: "%.2f", turns[2]), accent: true),
                    ])
                    .padding(.horizontal, 18)
                    Spacer().frame(height: 12)
                }
            }
        }
        .onReceive(motion.samplePublisher) { s in
            guard s.sensorID == .deviceMotion, case let .deviceMotion(p) = s.payload else { return }
            defer { lastT = s.wallTime }
            guard let prev = lastT else { return }
            let dt = s.wallTime.timeIntervalSince(prev)
            // Skip gaps (throttling / backgrounding) rather than integrating across them.
            guard dt > 0, dt < 1 else { return }
            // 0.02 rad/s deadband so sensor noise at rest doesn't creep into the totals.
            let w = [p.rotationX, p.rotationY, p.rotationZ].map { abs($0) < 0.02 ? 0 : $0 }
            for i in 0..<3 {
                angle[i] += w[i] * dt
                travel[i] += abs(w[i]) * dt
            }
            total += (w[0] * w[0] + w[1] * w[1] + w[2] * w[2]).squareRoot() * dt
        }
    }
    private var ringStack: some View {
        ZStack {
            ForEach(0..<3, id: \.self) { i in
                Circle()
                    .trim(from: 0, to: 0.78)
                    .stroke(SO.gyroAccent.opacity(0.7 - Double(i) * 0.18),
                            style: .init(lineWidth: 4, lineCap: .round))
                    .rotationEffect(.radians(angle[i]))
                    .frame(width: CGFloat(220 - i * 60), height: CGFloat(220 - i * 60))
            }
        }
        .accessibilityHidden(true)
    }
}
