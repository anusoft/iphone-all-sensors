import SwiftUI

struct LocationDashboardCards: View {
    @EnvironmentObject var loc: LocationSensorManager
    @EnvironmentObject var locManager: LocalizationManager

    static let keys = ["sensor.gps", "sensor.compass"]
    var matches: Set<String>? = nil

    var body: some View {
        AdaptiveCardGrid(minWidth: 260, spacing: 10) {
            if matches?.contains("sensor.gps") ?? true {
                NavigationLink {
                    LocationDetailView()
                } label: {
                    // Ticks once a second so "Acquiring 12 s" stays current.
                    TimelineView(.periodic(from: .now, by: 1)) { ctx in
                        SensorCard(
                            title: locManager.t("sensor.gps"),
                            icon: "location.fill",
                            value: gpsValue(now: ctx.date),
                            unit: gpsUnit,
                            color: .green,
                            isAvailable: gpsAvailable
                        )
                    }
                }
                .accessibilityIdentifier("dashboard.gps")
            }
            if matches?.contains("sensor.compass") ?? true {
                NavigationLink {
                    HeadingDetailView()
                } label: {
                    SensorCard(
                        title: locManager.t("sensor.compass"),
                        icon: "safari",
                        value: headingValue,
                        unit: loc.headingValid ? cardinalDirection(loc.bestHeading) : "",
                        color: .mint,
                        isAvailable: loc.headingAvailable && gpsAvailable
                    )
                }
            }
        }
    }

    /// Denied / restricted / services off → "Unavailable" badge; everything else is live or loading.
    private var gpsAvailable: Bool {
        switch loc.fixState {
        case .servicesOff, .denied, .restricted: return false
        default: return true
        }
    }

    private func gpsValue(now: Date) -> String {
        if loc.showsFix { return String(format: "%.4f, %.4f", loc.latitude, loc.longitude) }
        switch loc.fixState {
        case .notDetermined: return locManager.t("dashboard.gps.tapToAllow")
        case .searching(let since, _):
            if let since { return String(format: locManager.t("dashboard.gps.acquiringSeconds"), Int(now.timeIntervalSince(since))) }
            return locManager.t("dashboard.gps.acquiring")
        default: return ""   // unavailable badge explains it
        }
    }

    private var gpsUnit: String {
        guard loc.showsFix else { return "" }
        if case .stale = loc.fixState { return locManager.t("dashboard.gps.stale") }
        return "±" + LocalizedDisplayValue.number("%.0f", loc.horizontalAccuracy, unitKey: "unit.meters", localization: locManager)
    }

    private var headingValue: String {
        if loc.headingValid { return String(format: "%.0f°", loc.bestHeading) }
        guard loc.headingAvailable, gpsAvailable else { return "" }
        if case .notDetermined = loc.fixState { return locManager.t("dashboard.gps.tapToAllow") }
        return loc.headingCount > 0 ? locManager.t("dashboard.heading.calibrating") : locManager.t("dashboard.heading.waiting")
    }

    private func cardinalDirection(_ heading: Double) -> String {
        switch heading {
        case 0..<22.5, 337.5...360: return "N"
        case 22.5..<67.5: return "NE"
        case 67.5..<112.5: return "E"
        case 112.5..<157.5: return "SE"
        case 157.5..<202.5: return "S"
        case 202.5..<247.5: return "SW"
        case 247.5..<292.5: return "W"
        case 292.5..<337.5: return "NW"
        default: return ""
        }
    }
}
