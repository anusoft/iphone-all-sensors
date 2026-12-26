import SwiftUI

struct CameraDashboardCards: View {
    @EnvironmentObject var cam: CameraSensorManager
    @EnvironmentObject var locManager: LocalizationManager

    static let keys = ["sensor.camera", "sensor.torch"]
    var matches: Set<String>? = nil

    var body: some View {
        AdaptiveCardGrid(minWidth: 260, spacing: 10) {
            if matches?.contains("sensor.camera") ?? true {
                NavigationLink {
                    CameraDetailView()
                } label: {
                    SensorCard(
                        title: locManager.t("sensor.camera"),
                        icon: "camera.fill",
                        value: cam.isRearCameraAvailable ? locManager.t("status.available") : "",
                        unit: "",
                        color: .yellow,
                        isAvailable: cam.isRearCameraAvailable
                    )
                }
            }
            if matches?.contains("sensor.torch") ?? true {
                NavigationLink {
                    TorchDetailView()
                } label: {
                    SensorCard(
                        title: locManager.t("sensor.torch"),
                        icon: "flashlight.on.fill",
                        value: cam.isTorchAvailable ? LocalizedDisplayValue.numberNoSpace("%.0f", Double(cam.torchLevel) * 100, unitKey: "unit.percent", localization: locManager) : "",
                        unit: "",
                        color: .orange,
                        isAvailable: cam.isTorchAvailable
                    )
                }
            }
        }
    }
}
