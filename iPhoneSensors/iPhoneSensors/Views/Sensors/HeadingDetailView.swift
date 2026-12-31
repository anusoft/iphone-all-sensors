import SwiftUI

struct HeadingDetailView: View {
    @EnvironmentObject var locManager: LocalizationManager
    @EnvironmentObject var loc: LocationSensorManager
    @ObservedObject private var intel = GeoIntelService.shared

    private var declination: Double? {
        GeoIntelService.declination(trueHeading: loc.trueHeading, magneticHeading: loc.magneticHeading)
    }

    var body: some View {
        ScrollView {
            AdaptivePanelGrid {
                NavigationTargetCard()
                LoggerInlineCard(sensorID: .heading)
                if loc.headingValid {
                    compassCard
                } else {
                    GeoStatusCard(loc: loc, headingMode: true)
                }

                detailsCard
            }
            .responsivePage()
        }
        .appBackground()
        .showOffEntry(sensorID: "02", accent: SO.headingAccent)
        .geoIntelLifecycle(loc)
        .navigationTitle(locManager.t("sensor.compass"))
        .navigationBarTitleDisplayMode(.large)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    SettingsToolbarButton()
                }
            }
    }

    private var compassCard: some View {
        VStack(spacing: 16) {
            Text(locManager.t("section.compass"))
                .font(.headline)
            CompassView(heading: loc.bestHeading)
                .frame(height: 200)
            AdaptiveCardGrid(minWidth: 110) {
                headingColumn(locManager.t("label.trueHeading"),
                              loc.trueHeadingValid ? String(format: "%.1f°", loc.trueHeading) : "—")
                headingColumn(locManager.t("label.magneticHeading"),
                              String(format: "%.1f°", loc.magneticHeading))
            }
            if !loc.trueHeadingValid {
                Text(locManager.t("detail.heading.trueNorthNeedsALocationFix"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
        }
        .glassCard()
    }

    private func headingColumn(_ label: String, _ value: String) -> some View {
        VStack {
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.title)
                .fontWeight(.bold)
                .monospacedDigit()
        }
        .accessibilityElement(children: .combine)
    }

    private var detailsCard: some View {
        let cal = GeoIntelService.calibration(accuracy: loc.headingAccuracy)
        return VStack(alignment: .leading, spacing: 12) {
            Text(locManager.t("section.details"))
                .font(.headline)
            DataRow(label: locManager.t("label.trueHeading"),
                    value: loc.trueHeadingValid ? String(format: "%.1f°", loc.trueHeading) : L("— (needs location)"),
                    icon: "safari")
            DataRow(label: locManager.t("label.magneticHeading"),
                    value: loc.headingValid ? String(format: "%.1f°", loc.magneticHeading) : "—",
                    icon: "safari")
            DataRow(label: locManager.t("detail.heading.magneticDeclination"),
                    value: declination.map { String(format: "%+.1f° %@", $0, $0 >= 0 ? "E" : "W") } ?? "—",
                    icon: "plusminus")
            DataRow(label: locManager.t("label.headingAccuracy"),
                    value: loc.headingValid ? String(format: "±%.1f°", loc.headingAccuracy) : "—",
                    icon: "scope")
            DataRow(label: locManager.t("label.calibration"), value: loc.headingCount > 0 ? SOText.shown(cal.label).capitalized : "—", icon: "gyroscope")
            DataRow(label: locManager.t("label.direction"),
                    value: loc.headingValid ? cardinalDirection(loc.bestHeading) : "—",
                    icon: "location.north")
            DataRow(label: locManager.t("detail.heading.courseOverGround"),
                    value: loc.courseValid ? String(format: "%.1f°", loc.course) : L("— (not moving)"),
                    icon: "arrow.up.right")
            DataRow(label: locManager.t("detail.heading.compassHardware"), value: loc.headingAvailable ? locManager.t("detail.value.available") : locManager.t("detail.value.notAvailable"), icon: "cpu")
            DataRow(label: locManager.t("detail.heading.samplesThisSession"), value: "\(loc.headingCount)", icon: "number")

            if intel.headingAccuracyHistory.count >= 2 {
                Text(String(format: locManager.t("detail.heading.accuracyLastSamples"), intel.headingAccuracyHistory.count))
                    .font(.caption).foregroundStyle(.secondary)
                GeoSparkline(values: intel.headingAccuracyHistory, color: .mint)
                    .frame(height: 40)
            }

            if loc.headingCount > 0 && cal.level < 3 {
                GeoLimitNote(text: cal.hint, icon: "figure.walk.motion")
            }
            GeoLimitNote(text: L("Heading comes from the magnetometer via CLHeading. iOS doesn't let apps trigger calibration directly — it shows its own calibration prompt when needed. Declination = true − magnetic heading and requires a location fix."),
                         icon: "info.circle")
        }
        .glassCard()
    }

    private func cardinalDirection(_ heading: Double) -> String {
        switch heading {
        case 0..<22.5, 337.5...360: return locManager.t("compass.north")
        case 22.5..<67.5: return locManager.t("compass.northeast")
        case 67.5..<112.5: return locManager.t("compass.east")
        case 112.5..<157.5: return locManager.t("compass.southeast")
        case 157.5..<202.5: return locManager.t("compass.south")
        case 202.5..<247.5: return locManager.t("compass.southwest")
        case 247.5..<292.5: return locManager.t("compass.west")
        case 292.5..<337.5: return locManager.t("compass.northwest")
        default: return locManager.t("compass.unknown")
        }
    }
}
