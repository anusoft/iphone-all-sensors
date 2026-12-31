import SwiftUI
import CoreMotion
import CoreHaptics

struct SurfaceLevelView: View {
    let roll: Double
    let pitch: Double
    @EnvironmentObject var locManager: LocalizationManager
    @State private var hapticEngine: CHHapticEngine?
    @State private var wasLevel = false

    var body: some View {
        let rollDeg = roll * 180 / .pi
        let pitchDeg = pitch * 180 / .pi
        let isLevel = abs(rollDeg) < 0.5 && abs(pitchDeg) < 0.5

        VStack(spacing: 12) {
            Text(locManager.t("level.title"))
                .font(.headline)

            ZStack {
                Circle()
                    .stroke(Color.gray.opacity(0.3), lineWidth: 2)
                    .frame(width: 120, height: 120)

                Circle()
                    .fill(isLevel ? Color.green.opacity(0.3) : Color.clear)
                    .frame(width: 120, height: 120)

                // Bubble
                let maxOffset: CGFloat = 50
                let xOffset = CGFloat(-pitchDeg / 10.0) * maxOffset
                let yOffset = CGFloat(rollDeg / 10.0) * maxOffset
                Circle()
                    .fill(isLevel ? Color.green : Color.orange)
                    .frame(width: 20, height: 20)
                    .offset(x: max(min(xOffset, maxOffset), -maxOffset),
                            y: max(min(yOffset, maxOffset), -maxOffset))
                    .animation(.easeOut(duration: 0.1), value: roll)
            }
            .frame(width: 120, height: 120)

            HStack(spacing: 20) {
                Text("\(locManager.t("label.roll")): \(String(format: "%.1f°", rollDeg))")
                    .font(.caption)
                Text("\(locManager.t("label.pitch")): \(String(format: "%.1f°", pitchDeg))")
                    .font(.caption)
            }

            if isLevel {
                Text(locManager.t("level.levelAchieved"))
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.green)
            }
        }
        .glassCard()
        .onAppear(perform: prepareHaptics)
        .onChange(of: isLevel) { _, level in
            if level && !wasLevel {
                triggerLevelHaptic()
            }
            wasLevel = level
        }
    }

    private func prepareHaptics() {
        guard CHHapticEngine.capabilitiesForHardware().supportsHaptics else { return }
        do {
            hapticEngine = try CHHapticEngine()
            try hapticEngine?.start()
        } catch {
            appLog("[Haptics] Engine error: \(error)")
        }
    }

    private func triggerLevelHaptic() {
        guard let engine = hapticEngine else { return }
        let intensity = CHHapticEventParameter(parameterID: .hapticIntensity, value: 1.0)
        let sharpness = CHHapticEventParameter(parameterID: .hapticSharpness, value: 1.0)
        let event = CHHapticEvent(eventType: .hapticTransient, parameters: [intensity, sharpness], relativeTime: 0)
        do {
            let pattern = try CHHapticPattern(events: [event], parameters: [])
            let player = try engine.makePlayer(with: pattern)
            try player.start(atTime: 0)
        } catch {
            appLog("[Haptics] Play error: \(error)")
        }
    }
}

struct DeviceMotionDetailView: View {
    @EnvironmentObject var locManager: LocalizationManager
    @EnvironmentObject var motion: MotionSensorManager
    @StateObject private var chartData = SensorChartData()
    @State private var showShareSheet = false
    @State private var exportURL: URL?

    var body: some View {
        ScrollView {
            AdaptivePanelGrid {
                LoggerInlineCard(sensorID: .deviceMotion)
                SensorChartView(chartData: chartData, title: locManager.t("section.attitude"), unit: locManager.t("unit.rad"))

                VStack(spacing: 12) {
                    Text(locManager.t("section.attitude"))
                        .font(.headline)
                    AdaptiveCardGrid(minWidth: 84, spacing: 8) {
                        CircularGauge(value: motion.roll * 180 / .pi, maxValue: 180, title: locManager.t("label.roll"), unit: "°", color: .red, size: 100)
                        CircularGauge(value: motion.pitch * 180 / .pi, maxValue: 180, title: locManager.t("label.pitch"), unit: "°", color: .green, size: 100)
                        CircularGauge(value: motion.yaw * 180 / .pi, maxValue: 180, title: locManager.t("label.yaw"), unit: "°", color: .blue, size: 100)
                    }
                    Image(systemName: "iphone.gen3")
                        .font(.system(size: 60))
                        .foregroundStyle(.blue)
                        .rotation3DEffect(.degrees(motion.roll * 180 / .pi), axis: (x: 1, y: 0, z: 0))
                        .rotation3DEffect(.degrees(motion.pitch * 180 / .pi), axis: (x: 0, y: 1, z: 0))
                        .rotation3DEffect(.degrees(motion.yaw * 180 / .pi), axis: (x: 0, y: 0, z: 1))
                }
                .glassCard()

                VStack(alignment: .leading, spacing: 12) {
                    Text(locManager.t("section.gravity"))
                        .font(.headline)
                    DataRow(label: "X", value: LocalizedDisplayValue.number("%.4f", motion.gravX, unitKey: "unit.g", localization: locManager), icon: "arrow.left.and.right")
                    DataRow(label: "Y", value: LocalizedDisplayValue.number("%.4f", motion.gravY, unitKey: "unit.g", localization: locManager), icon: "arrow.up.and.down")
                    DataRow(label: "Z", value: LocalizedDisplayValue.number("%.4f", motion.gravZ, unitKey: "unit.g", localization: locManager), icon: "arrow.up")
                }
                .glassCard()

                VStack(alignment: .leading, spacing: 12) {
                    Text(locManager.t("section.userAcceleration"))
                        .font(.headline)
                    DataRow(label: "X", value: LocalizedDisplayValue.number("%.4f", motion.userAccX, unitKey: "unit.g", localization: locManager), icon: "arrow.left.and.right")
                    DataRow(label: "Y", value: LocalizedDisplayValue.number("%.4f", motion.userAccY, unitKey: "unit.g", localization: locManager), icon: "arrow.up.and.down")
                    DataRow(label: "Z", value: LocalizedDisplayValue.number("%.4f", motion.userAccZ, unitKey: "unit.g", localization: locManager), icon: "arrow.up")
                }
                .glassCard()

                VStack(alignment: .leading, spacing: 12) {
                    Text(locManager.t("section.rotationRate"))
                        .font(.headline)
                    DataRow(label: "X", value: LocalizedDisplayValue.number("%.4f", motion.rotX, unitKey: "unit.rads", localization: locManager), icon: "arrow.left.and.right")
                    DataRow(label: "Y", value: LocalizedDisplayValue.number("%.4f", motion.rotY, unitKey: "unit.rads", localization: locManager), icon: "arrow.up.and.down")
                    DataRow(label: "Z", value: LocalizedDisplayValue.number("%.4f", motion.rotZ, unitKey: "unit.rads", localization: locManager), icon: "arrow.clockwise")
                }
                .glassCard()

                VStack(alignment: .leading, spacing: 12) {
                    Text(locManager.t("section.quaternion"))
                        .font(.headline)
                    DataRow(label: "W", value: String(format: "%.4f", motion.quatW))
                    DataRow(label: "X", value: String(format: "%.4f", motion.quatX))
                    DataRow(label: "Y", value: String(format: "%.4f", motion.quatY))
                    DataRow(label: "Z", value: String(format: "%.4f", motion.quatZ))
                }
                .glassCard()

                DeviceMotionSDKCards(motion: motion)

                // Surface Level
                SurfaceLevelView(roll: motion.roll, pitch: motion.pitch)
            }
            .responsivePage()
        }
        .appBackground()
        .showOffEntry(sensorID: "06", accent: SO.motionAccent)
        .sheet(isPresented: $showShareSheet) {
            if let url = exportURL {
                ShareSheet(items: [url])
            }
        }
        .onChange(of: motion.roll) { _, _ in
            chartData.addPoint(x: motion.roll, y: motion.pitch, z: motion.yaw)
        }
        // Head tracking is on-demand only, and the reference frame is app-wide:
        // restore both when leaving the page.
        .onDisappear {
            motion.headphones.stop()
            motion.resetReferenceFrame()
        }
        .navigationTitle(locManager.t("sensor.deviceMotion"))
        .navigationBarTitleDisplayMode(.large)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                HStack(spacing: 12) {
                    Button(action: {
                        exportURL = DataExportManager.shared.exportRecording(dataPoints: chartData.dataPoints, sensorName: "DeviceMotion", unit: locManager.t("unit.rad"), format: .csv)
                        showShareSheet = true
                    }) {
                        Image(systemName: "square.and.arrow.up")
                    }
                    SettingsToolbarButton()
                }
                }
            }
    }
}

// MARK: - SDK sections (reference frame, heading, rotation matrix, AirPods)

struct DeviceMotionSDKCards: View {
    @EnvironmentObject var locManager: LocalizationManager
    @ObservedObject var motion: MotionSensorManager

    private var frames: [CMAttitudeReferenceFrame] {
        MotionSensorManager.allReferenceFrames.filter { motion.availableReferenceFrames.contains($0) }
    }

    var body: some View {
        SDKSectionCard(title: L("Reference Frame"), subtitle: "CMMotionManager.startDeviceMotionUpdates(using:)") {
            if frames.isEmpty {
                SensorLimitNote(text: L("Device motion is not available on this device (or simulator), so no attitude reference frames are reported."))
            } else {
                Steady(key: [motion.referenceFrame.rawValue] + frames.map(\.rawValue)) {
                    Picker(locManager.t("detail.deviceMotion.referenceFrame"), selection: Binding(
                        get: { motion.referenceFrame.rawValue },
                        set: { motion.setReferenceFrame(CMAttitudeReferenceFrame(rawValue: $0)) }
                    )) {
                        ForEach(frames, id: \.rawValue) { f in
                            Text(MotionSensorManager.referenceFrameName(f)).tag(f.rawValue)
                        }
                    }
                    .pickerStyle(.menu)
                }
                .frame(minHeight: 44)
                if motion.referenceFrame == .xTrueNorthZVertical {
                    SensorLimitNote(text: L("xTrueNorthZVertical also needs Location Services permission to correct for magnetic declination."), icon: "location")
                }
                if let err = motion.referenceFrameError {
                    SensorLimitNote(text: err, icon: "exclamationmark.triangle")
                }
                Text(locManager.t("detail.deviceMotion.appliesAppWideWhileThisPage"))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            DataRow(label: locManager.t("detail.deviceMotion.headingCmdevicemotion"),
                    value: motion.deviceMotionHeading >= 0 ? String(format: "%.1f°", motion.deviceMotionHeading) : "--",
                    icon: "location.north.line")
            DataRow(label: locManager.t("detail.deviceMotion.headingAccuracy"),
                    value: SDKFormat.number(motion.deviceMotionHeadingAccuracy.flatMap { $0 >= 0 ? $0 : nil }, "±%.1f°"),
                    icon: "scope")
            DataRow(label: locManager.t("detail.deviceMotion.sensorLocation"), value: motion.deviceMotionSensorLocation == "default" ? L("default", meaning: "sensor position") : motion.deviceMotionSensorLocation, icon: "iphone")
            DataRow(label: locManager.t("detail.deviceMotion.magCalibration"),
                    value: LS(motion.calMagAccuracy.replacingOccurrences(of: "magaccuracy.", with: "")),
                    icon: "checkmark.shield")
            if motion.deviceMotionHeadingAccuracy == nil {
                SensorLimitNote(text: L("CMDeviceMotion.headingAccuracy is reported on iOS 27 and later."), icon: "info.circle")
            }
        }

        SDKSectionCard(title: L("Rotation Matrix"), subtitle: "CMAttitude.rotationMatrix") {
            Grid(horizontalSpacing: 12, verticalSpacing: 6) {
                ForEach(0..<3, id: \.self) { r in
                    GridRow {
                        ForEach(0..<3, id: \.self) { c in
                            Text(String(format: "%+.3f", cell(r, c)))
                                .font(.system(.callout, design: .monospaced))
                                .lineLimit(1).minimumScaleFactor(0.7)
                                .frame(maxWidth: .infinity)
                        }
                    }
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel(locManager.t("detail.deviceMotion.rotationMatrix"))
        }

        HeadphoneMotionCard(service: motion.headphones)
    }

    private func cell(_ r: Int, _ c: Int) -> Double {
        guard motion.rotMat.indices.contains(r), motion.rotMat[r].indices.contains(c) else { return 0 }
        return motion.rotMat[r][c]
    }
}

struct HeadphoneMotionCard: View {
    @EnvironmentObject var locManager: LocalizationManager
    @ObservedObject var service: HeadphoneMotionService

    var body: some View {
        SDKSectionCard(title: L("AirPods Head Tracking"), subtitle: "CMHeadphoneMotionManager") {
            if !service.isDeviceMotionAvailable {
                SensorLimitNote(text: L("CMHeadphoneMotionManager.isDeviceMotionAvailable is false here. Head tracking needs headphones that support it, used with a real device."), icon: "airpods")
            } else {
                BadgeRows(spacing: 8) {
                    StatusBadge(text: service.isConnected ? L("Connected") : L("Not connected"),
                                color: service.isConnected ? .green : .gray)
                    StatusBadge(text: LS(MotionSensorManager.authorizationName(service.authorizationStatus)),
                                color: service.authorizationStatus == .authorized ? .green : .orange)
                }
                Button {
                    if service.isRunning { service.stop() } else { service.start() }
                } label: {
                    Label(service.isRunning ? L("Stop head tracking") : L("Start head tracking"),
                          systemImage: service.isRunning ? "stop.fill" : "airpods")
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.borderedProminent)
                if service.isRunning {
                    DataRow(label: locManager.t("label.roll"), value: String(format: "%.1f°", service.roll * 180 / .pi), icon: "arrow.left.and.right")
                    DataRow(label: locManager.t("label.pitch"), value: String(format: "%.1f°", service.pitch * 180 / .pi), icon: "arrow.up.and.down")
                    DataRow(label: locManager.t("label.yaw"), value: String(format: "%.1f°", service.yaw * 180 / .pi), icon: "arrow.clockwise")
                    DataRow(label: locManager.t("detail.deviceMotion.sensorLocation"), value: service.sensorLocation, icon: "airpod.right")
                    DataRow(label: locManager.t("detail.deviceMotion.samples"), value: "\(service.updateCount)", icon: "number")
                    if service.activityAvailable || service.activityStatus != "--" {
                        DataRow(label: locManager.t("detail.deviceMotion.headphoneActivity"), value: service.activitySummary.components(separatedBy: " · ").map { $0.components(separatedBy: ", ").map(LS).joined(separator: ", ") }.joined(separator: " · "), icon: "figure.walk")
                        DataRow(label: locManager.t("detail.deviceMotion.activityStatus"), value: LS(service.activityStatus), icon: "dot.radiowaves.left.and.right")
                    }
                    if service.updateCount == 0 {
                        SensorLimitNote(text: L("Waiting for data. Head-tracking data only flows while supported headphones are worn and connected."), icon: "ear")
                    }
                }
            }
            if let err = service.lastError {
                SensorLimitNote(text: LS(err), icon: "exclamationmark.triangle")
            }
        }
    }
}
