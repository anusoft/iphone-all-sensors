import SwiftUI
import MapKit

struct LocationDetailView: View {
    @EnvironmentObject var locManager: LocalizationManager
    @EnvironmentObject var loc: LocationSensorManager
    @ObservedObject private var intel = GeoIntelService.shared

    var body: some View {
        ScrollView {
            AdaptiveCardGrid(spacing: 20) {
                if loc.showsFix {
                    mapCard
                } else {
                    GeoStatusCard(loc: loc)
                }

                positionCard

                if loc.showsFix || intel.place != nil {
                    placeCard
                }

                sourcesCard
            }
            .padding()
        }
        .appBackground()
        .loggerInlineCard(.gps)
        .showOffEntry(sensorID: "01", accent: SO.gpsAccent)
        .geoIntelLifecycle(loc)
        .navigationTitle(locManager.t("sensor.gps"))
        .navigationBarTitleDisplayMode(.large)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    SettingsToolbarButton()
                }
            }
    }

    // MARK: Map + coordinates (only with a real fix — never a map of 0,0)

    private var mapCard: some View {
        VStack(spacing: 8) {
            LocationMapView(
                coordinate: CLLocationCoordinate2D(latitude: loc.latitude, longitude: loc.longitude),
                horizontalAccuracy: loc.horizontalAccuracy,
                course: loc.course
            )
            .frame(height: 220)
            .clipShape(RoundedRectangle(cornerRadius: 16))

            HStack(spacing: 16) {
                coordinateColumn(locManager.t("label.latitude"), String(format: "%.6f°", loc.latitude))
                Divider().frame(height: 28)
                coordinateColumn(locManager.t("label.longitude"), String(format: "%.6f°", loc.longitude))
            }
            .padding(.vertical, 4)

            TimelineView(.periodic(from: .now, by: 1)) { ctx in
                HStack(spacing: 6) {
                    Circle().fill(fixColor).frame(width: 8, height: 8)
                    Text(loc.fixState.hudLabel(now: ctx.date))
                        .font(.caption.weight(.bold))
                    Spacer()
                    Text("Fix age \(GeoIntelService.elapsed(ctx.date.timeIntervalSince(loc.timestamp)))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
            }
            .accessibilityElement(children: .combine)
        }
        .glassCard()
    }

    private func coordinateColumn(_ label: String, _ value: String) -> some View {
        VStack(spacing: 2) {
            Text(label)
                .font(.caption2)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.subheadline)
                .fontWeight(.semibold)
                .monospacedDigit()
                .textSelection(.enabled)
        }
        .frame(maxWidth: .infinity)
    }

    private var fixColor: Color {
        switch loc.fixState {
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

    // MARK: Position / accuracy (— for values CoreLocation marks invalid)

    private func meters(_ v: Double, valid: Bool, format: String = "%.1f") -> String {
        valid ? LocalizedDisplayValue.number(format, v, unitKey: "unit.meters", localization: locManager) : "—"
    }

    private var sourceText: String {
        guard loc.showsFix else { return "—" }
        if loc.isSimulatedBySoftware == true { return "Simulated (software)" }
        if loc.isProducedByAccessory == true { return "External accessory" }
        return "This device (GNSS + Wi-Fi + cell)"
    }

    private var positionCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(locManager.t("section.position"))
                .font(.headline)
            DataRow(label: locManager.t("label.latitude"),
                    value: loc.showsFix ? String(format: "%.6f°  %@", loc.latitude, GeoIntelService.dms(loc.latitude, isLatitude: true)) : "—",
                    icon: "location")
            DataRow(label: locManager.t("label.longitude"),
                    value: loc.showsFix ? String(format: "%.6f°  %@", loc.longitude, GeoIntelService.dms(loc.longitude, isLatitude: false)) : "—",
                    icon: "location")
            DataRow(label: "\(locManager.t("label.altitude")) (MSL)", value: meters(loc.altitude, valid: loc.verticalValid), icon: "altimeter")
            DataRow(label: "Ellipsoidal altitude (WGS84)", value: meters(loc.ellipsoidalAltitude, valid: loc.verticalValid), icon: "globe")
            DataRow(label: locManager.t("label.speed"),
                    value: loc.speedValid
                        ? LocalizedDisplayValue.number("%.1f", loc.speed, unitKey: "unit.metersPerSecond", localization: locManager)
                          + String(format: "  (%.1f km/h)", loc.speed * 3.6)
                        : "—",
                    icon: "speedometer")
            DataRow(label: locManager.t("label.course"),
                    value: loc.courseValid ? String(format: "%.1f° %@", loc.course, GeoIntelService.cardinal(loc.course)) : "—",
                    icon: "safari")
            DataRow(label: "Floor", value: loc.floor.map { "Level \($0)" } ?? "—", icon: "building.2")
            Divider()
            Text(locManager.t("section.accuracy"))
                .font(.headline)
            DataRow(label: locManager.t("label.horizontal"), value: meters(loc.horizontalAccuracy, valid: loc.showsFix), icon: "scope")
            DataRow(label: locManager.t("label.vertical"), value: meters(loc.verticalAccuracy, valid: loc.verticalValid), icon: "scope")
            DataRow(label: "Speed accuracy",
                    value: loc.showsFix && loc.speedAccuracy >= 0 ? String(format: "±%.2f m/s", loc.speedAccuracy) : "—",
                    icon: "speedometer")
            DataRow(label: "Course accuracy",
                    value: loc.showsFix && loc.courseAccuracy >= 0 ? String(format: "±%.1f°", loc.courseAccuracy) : "—",
                    icon: "safari")
            DataRow(label: "Precise location", value: loc.locationAccuracy == .fullAccuracy ? "Full" : "Reduced (approximate)", icon: "location.viewfinder")
            Divider()
            DataRow(label: "Source", value: sourceText, icon: "antenna.radiowaves.left.and.right")
            DataRow(label: "Fixes this session", value: "\(loc.fixCount)", icon: "number")
            DataRow(label: locManager.t("label.authorization"), value: locManager.t(loc.authorizationDescriptionKey), icon: "lock.shield")
            if let err = loc.lastErrorDescription {
                DataRow(label: "Last error", value: err, icon: "exclamationmark.triangle")
            }
            GeoLimitNote(text: "iOS does not expose GNSS satellite count, signal strength (SNR), DOP or raw NMEA to apps — CoreLocation only reports the fused position and its accuracy, so none are shown here.",
                         icon: "antenna.radiowaves.left.and.right.slash")
        }
        .glassCard()
    }

    // MARK: Reverse geocoded place

    private var placeCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Place").font(.headline)
                Spacer()
                if intel.isGeocoding { ProgressView().controlSize(.small) }
            }
            if let p = intel.place {
                if let name = p.name { DataRow(label: "Name", value: name, icon: "mappin.and.ellipse") }
                if let city = p.cityWithContext ?? p.locality { DataRow(label: "City", value: city, icon: "building.2.crop.circle") }
                if let admin = p.administrativeArea { DataRow(label: "Region", value: admin, icon: "map") }
                if let country = p.country {
                    DataRow(label: "Country", value: p.countryCode.map { "\(country) (\($0))" } ?? country, icon: "flag")
                }
                if let tz = p.timeZone { DataRow(label: "Time zone", value: tz, icon: "clock") }
                if let addr = p.fullAddress, !addr.isEmpty {
                    Text(addr).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                }
                Text(p.provider).font(.caption2).foregroundStyle(.tertiary)
            } else if let err = intel.geocodeError {
                Text("Reverse geocoding failed: \(err)").font(.caption).foregroundStyle(.secondary)
            } else if intel.isGeocoding {
                Text("Looking up place name…").font(.caption).foregroundStyle(.secondary)
            } else {
                Text("Place names come from Apple's geocoder, which receives your coordinates. Nothing is sent until you tap.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            HStack {
                Button {
                    intel.lookUpPlace()
                } label: {
                    Label(intel.place == nil ? "Look up place" : "Refresh place", systemImage: "mappin.and.ellipse")
                }
                .buttonStyle(.bordered)
                .disabled(!intel.canLookUpPlace || intel.isGeocoding)
                Spacer()
                Toggle("Auto", isOn: $intel.autoPlaceLookup)
                    .fixedSize()
                    .font(.caption)
            }
            if !intel.canLookUpPlace {
                Text("Waiting for a location fix.").font(.caption2).foregroundStyle(.tertiary)
            }
        }
        .glassCard()
    }

    // MARK: Every geolocation source iOS offers

    private var sourcesCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Geolocation sources").font(.headline)
            Text("What iOS exposes on this device, and what is live right now.")
                .font(.caption).foregroundStyle(.secondary)
            ForEach(intel.sources(for: loc)) { source in
                GeoSourceRow(source: source)
                if source.id == "ip" && intel.ipResult == nil {
                    Button { intel.locateViaIP() } label: {
                        Label(intel.isLocatingViaIP ? "Locating…" : "Locate via IP", systemImage: "network")
                            .frame(maxWidth: .infinity, minHeight: 32)
                    }
                    .buttonStyle(.bordered)
                    .disabled(intel.isLocatingViaIP)
                }
            }
        }
        .glassCard()
    }
}
