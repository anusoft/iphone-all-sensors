import SwiftUI

struct LoggerStatusHeaderView: View {
    @EnvironmentObject var loggingService: LoggingService
    @EnvironmentObject var localization: LocalizationManager
    let elapsed: TimeInterval

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Image(systemName: loggingService.activeSessionDisplayID != nil ? "record.circle.fill" : "circle")
                    .foregroundStyle(loggingService.activeSessionDisplayID != nil ? .red : .secondary)
                Text(loggingService.activeSessionDisplayID != nil
                     ? localization.t("logger.sessionRecording") + " " + format(elapsed)
                     : localization.t("logger.sessionIdle"))
            }

            if let error = loggingService.lastLoggingError {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if loggingService.stoppedAtStorageCap {
                Label(LoggingService.storageCapMessage,
                      systemImage: "externaldrive.badge.exclamationmark")
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("logger.capReached")
            }

            ReadingPair {
                Text(localization.t("logger.storage"))
            } reading: {
                Text(storageDescription()).monospacedDigit()
            }
            ProgressView(value: storageRatio())
                .accessibilityLabel(localization.t("logger.storage"))
        }
        .font(.subheadline)
    }

    private func format(_ t: TimeInterval) -> String {
        let h = Int(t) / 3600
        let m = (Int(t) % 3600) / 60
        let s = Int(t) % 60
        return String(format: "%02d:%02d:%02d", h, m, s)
    }

    private func storageRatio() -> Double {
        let used = Double(loggingService.storage.totalBytes())
        return min(1.0, used / Double(loggingService.storageCapBytes))
    }

    private func storageDescription() -> String {
        let used = ScreenText.bytes(loggingService.storage.totalBytes(), style: .file)
        return "\(used) / \(LocalizedDisplayValue.number("%.0f", Double(loggingService.storageCapMB), unitKey: "unit.mb", localization: localization))"
    }
}
