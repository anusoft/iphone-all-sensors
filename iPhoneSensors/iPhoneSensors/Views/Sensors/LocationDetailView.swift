import SwiftUI
import MapKit

struct LocationDetailView: View {
    @EnvironmentObject var locManager: LocalizationManager
    @EnvironmentObject var loc: LocationSensorManager
    @AppStorage(NavigationMapStyle.key) private var style = NavigationMapStyle.standard
    @ObservedObject private var intel = GeoIntelService.shared

    var body: some View {
        ScrollView {
            AdaptivePanelGrid {
                NavigationTargetCard()
                LoggerInlineCard(sensorID: .gps)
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
            .responsivePage()
        }
        .appBackground()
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
                course: loc.course, mapType: style.native
            )
            .frame(height: 220)
            .overlay(alignment: .topLeading) { NavigationMapStyleButton().padding(6) }
            .clipShape(RoundedRectangle(cornerRadius: 16))

            AdaptiveCardGrid(minWidth: 116) {
                coordinateColumn(locManager.t("label.latitude"), String(format: "%.6f°", loc.latitude))
                coordinateColumn(locManager.t("label.longitude"), String(format: "%.6f°", loc.longitude))
            }
            .padding(.vertical, 4)

            TimelineView(.periodic(from: .now, by: 1)) { ctx in
                HStack(spacing: 6) {
                    Circle().fill(fixColor).frame(width: 8, height: 8)
                    Text(loc.fixState.hudLabel(now: ctx.date))
                        .font(.caption.weight(.bold))
                    Spacer()
                    Text(String(format: locManager.t("detail.location.fixAge"), GeoIntelService.elapsed(ctx.date.timeIntervalSince(loc.timestamp))))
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
        if loc.isSimulatedBySoftware == true { return locManager.t("detail.location.sourceSimulated") }
        if loc.isProducedByAccessory == true { return locManager.t("detail.location.sourceAccessory") }
        return locManager.t("detail.location.sourceDevice")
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
            DataRow(label: "\(locManager.t("label.altitude")) (MSL)", value: meters(loc.altitude, valid: loc.verticalValid), icon: "mountain.2")
            DataRow(label: locManager.t("detail.location.ellipsoidalAltitudeWgs84"), value: meters(loc.ellipsoidalAltitude, valid: loc.verticalValid), icon: "globe")
            DataRow(label: locManager.t("label.speed"),
                    value: loc.speedValid
                        ? LocalizedDisplayValue.number("%.1f", loc.speed, unitKey: "unit.metersPerSecond", localization: locManager)
                          + "  (" + LocalizedDisplayValue.number("%.1f", loc.speed * 3.6, unitKey: "unit.kmh", localization: locManager) + ")"
                        : "—",
                    icon: "speedometer")
            DataRow(label: locManager.t("label.course"),
                    value: loc.courseValid ? String(format: "%.1f° %@", loc.course, GeoIntelService.cardinal(loc.course)) : "—",
                    icon: "safari")
            DataRow(label: locManager.t("detail.location.floor"), value: loc.floor.map { String(format: locManager.t("detail.location.floorLevel"), $0) } ?? "—", icon: "building.2")
            Divider()
            Text(locManager.t("section.accuracy"))
                .font(.headline)
            DataRow(label: locManager.t("label.horizontal"), value: meters(loc.horizontalAccuracy, valid: loc.showsFix), icon: "scope")
            DataRow(label: locManager.t("label.vertical"), value: meters(loc.verticalAccuracy, valid: loc.verticalValid), icon: "scope")
            DataRow(label: locManager.t("detail.location.speedAccuracy"),
                    value: loc.showsFix && loc.speedAccuracy >= 0 ? "±" + LocalizedDisplayValue.number("%.2f", loc.speedAccuracy, unitKey: "unit.metersPerSecond", localization: locManager) : "—",
                    icon: "speedometer")
            DataRow(label: locManager.t("detail.location.courseAccuracy"),
                    value: loc.showsFix && loc.courseAccuracy >= 0 ? String(format: "±%.1f°", loc.courseAccuracy) : "—",
                    icon: "safari")
            DataRow(label: locManager.t("detail.location.preciseLocation"), value: loc.locationAccuracy == .fullAccuracy ? locManager.t("detail.location.accuracyFull") : locManager.t("detail.location.accuracyReduced"), icon: "location.viewfinder")
            Divider()
            DataRow(label: locManager.t("detail.location.source"), value: sourceText, icon: "antenna.radiowaves.left.and.right")
            DataRow(label: locManager.t("detail.location.fixesThisSession"), value: "\(loc.fixCount)", icon: "number")
            DataRow(label: locManager.t("label.authorization"), value: locManager.t(loc.authorizationDescriptionKey), icon: "lock.shield")
            if let err = loc.lastErrorDescription {
                DataRow(label: locManager.t("detail.location.lastError"), value: err, icon: "exclamationmark.triangle")
            }
            GeoLimitNote(text: L("iOS does not expose GNSS satellite count, signal strength (SNR), DOP or raw NMEA to apps — CoreLocation only reports the fused position and its accuracy, so none are shown here."),
                         icon: "antenna.radiowaves.left.and.right.slash")
        }
        .glassCard()
    }

    // MARK: Reverse geocoded place

    private var placeCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(locManager.t("detail.location.place")).font(.headline)
                Spacer()
                if intel.isGeocoding { ProgressView().controlSize(.small) }
            }
            if let p = intel.place {
                if let name = p.name { DataRow(label: locManager.t("detail.location.name"), value: name, icon: "mappin.and.ellipse") }
                if let city = p.cityWithContext ?? p.locality { DataRow(label: locManager.t("detail.location.city"), value: city, icon: "building.2.crop.circle") }
                if let admin = p.administrativeArea { DataRow(label: locManager.t("detail.location.region"), value: admin, icon: "map") }
                if let country = p.country {
                    DataRow(label: locManager.t("detail.location.country"), value: p.countryCode.map { "\(country) (\($0))" } ?? country, icon: "flag")
                }
                if let tz = p.timeZone { DataRow(label: locManager.t("detail.location.timeZone"), value: tz, icon: "clock") }
                if let addr = p.fullAddress, !addr.isEmpty {
                    Text(addr).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                }
                Text(p.provider).font(.caption2).foregroundStyle(.tertiary)
            } else if let err = intel.geocodeError {
                Text(String(format: locManager.t("detail.location.reverseGeocodingFailed"), err)).font(.caption).foregroundStyle(.secondary)
            } else if intel.isGeocoding {
                Text(locManager.t("detail.location.lookingUpPlaceName")).font(.caption).foregroundStyle(.secondary)
            } else {
                Text(locManager.t("detail.location.placeNamesComeFromAppleS"))
                    .font(.caption).foregroundStyle(.secondary)
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) {
                    placeButton.lineLimit(1).fixedSize()
                    Spacer(minLength: 0)
                    autoPlaceToggle.fixedSize()
                }
                VStack(alignment: .leading, spacing: 12) {
                    placeButton
                    autoPlaceToggle
                }
            }
            if !intel.canLookUpPlace {
                Text(locManager.t("detail.location.waitingForALocationFix")).font(.caption2).foregroundStyle(.tertiary)
            }
        }
        .glassCard()
    }

    private var placeButton: some View {
        Button {
            intel.lookUpPlace()
        } label: {
            Label(intel.place == nil ? locManager.t("detail.location.lookUpPlace") : locManager.t("detail.location.refreshPlace"), systemImage: "mappin.and.ellipse")
        }
        .buttonStyle(.bordered)
        .disabled(!intel.canLookUpPlace || intel.isGeocoding)
        .accessibilityIdentifier("location.lookUpPlace")
    }

    private var autoPlaceToggle: some View {
        Toggle(locManager.t("detail.location.auto"), isOn: $intel.autoPlaceLookup)
            .font(.caption)
    }

    // MARK: Every geolocation source iOS offers

    private var sourcesCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(locManager.t("detail.location.geolocationSources")).font(.headline)
            Text(locManager.t("detail.location.whatIosExposesOnThisDevice"))
                .font(.caption).foregroundStyle(.secondary)
            ForEach(intel.sources(for: loc)) { source in
                GeoSourceRow(source: source)
                if source.id == "ip" && intel.ipResult == nil {
                    Button { intel.locateViaIP() } label: {
                        Label(intel.isLocatingViaIP ? L("Locating…") : L("Locate via IP"), systemImage: "network")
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
