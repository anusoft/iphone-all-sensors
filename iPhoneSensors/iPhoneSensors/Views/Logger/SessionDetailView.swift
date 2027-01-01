import SwiftUI
import GRDB
import UIKit

struct SessionDetailView: View {
    let item: SessionsListView.SessionListItem
    @EnvironmentObject var loggingService: LoggingService
    @EnvironmentObject var localization: LocalizationManager
    @State private var perSensor: [PerSensorRow] = []
    @State private var sharing: URL?

    struct PerSensorRow: Identifiable {
        let id: String   // sensor_id
        let count: Int
    }

    var body: some View {
        Form {
            if let s = item.session {
                Section(header: Text(localization.t("dataviewer.session.metadata"))) {
                    Text("\(localization.t("dataviewer.session.id")): \(s.id.uuidString)")
                        .font(.caption)
                        .textSelection(.enabled)
                    Text("\(localization.t("dataviewer.session.started")): \(SessionContents.date(s.startedAt))")
                    if let e = s.endedAt {
                        Text("\(localization.t("dataviewer.session.ended")): \(SessionContents.date(e))")
                    }
                    Text("\(localization.t("dataviewer.session.device")): \(s.deviceModel) iOS \(s.osVersion)")
                    Text("\(localization.t("dataviewer.session.app")): \(s.appVersion)")
                    if let note = s.note, !note.isEmpty {
                        Text("\(localization.t("dataviewer.session.note")): \(note)")
                    }
                }
            }
            Section(header: Text(localization.t("dataviewer.session.perSensor"))) {
                ForEach(perSensor) { row in
                    ReadingPair {
                        Text(row.id).font(.system(.body, design: .monospaced))
                    } reading: {
                        Text("\(row.count)")
                    }
                }
            }
        }
        .navigationTitle(localization.t("dataviewer.session.title"))
        .toolbar {
            Button(action: { sharing = item.dirURL }) {
                Image(systemName: "square.and.arrow.up")
            }
            .accessibilityLabel(localization.t("button.share"))
            .accessibilityIdentifier("session.share")
        }
        .modifier(RecordingShare(url: $sharing))
        .onAppear { loadPerSensor() }
    }

    private func loadPerSensor() {
        let folder = item.dirURL
        Task {
            let counts = await Task.detached { SessionContents.entriesPerSensor(in: folder) }.value
            perSensor = counts.sorted { $0.key < $1.key }.map { PerSensorRow(id: $0.key, count: $0.value) }
        }
    }
}

/// What one recording holds. A sensor set to CSV or JSON Lines has a file of its own next to `log.sqlite`.
enum SessionContents {
    static func entriesPerSensor(in folder: URL) -> [String: Int] {
        var counts: [String: Int] = [:]
        let database = folder.appendingPathComponent("log.sqlite")
        if FileManager.default.fileExists(atPath: database.path), let pool = try? DatabasePool(path: database.path) {
            let rows = (try? pool.read { db in
                try Row.fetchAll(db, sql: "SELECT sensor_id, COUNT(*) AS c FROM entries GROUP BY sensor_id")
            }) ?? []
            for row in rows { counts[row["sensor_id"] ?? "?", default: 0] += row["c"] ?? 0 }
        }
        for sensor in SensorID.allCases {
            for format in [LogFormat.csv, .jsonl] {
                let file = folder.appendingPathComponent(LogStorageManager.sessionFileName(for: sensor, format: format))
                guard let data = try? Data(contentsOf: file, options: .mappedIfSafe) else { continue }
                let lines = data.withUnsafeBytes { bytes in bytes.reduce(into: 0) { if $1 == 0x0A { $0 += 1 } } }
                let entries = format == .csv ? lines - 1 : lines   // A CSV file starts with the column names.
                if entries > 0 { counts[sensor.rawValue, default: 0] += entries }
            }
        }
        return counts
    }

    static func date(_ unix: Double) -> String {
        Date(timeIntervalSince1970: unix).formatted(Date.FormatStyle(date: .abbreviated, time: .standard, locale: ScreenText.dates))
    }
}

/// Opens the share sheet for a recording. Asks first, unless the person turned that off in Logger Settings.
struct RecordingShare: ViewModifier {
    static let warningKey = "logger.showExportWarning"
    private struct Item: Identifiable { let id: URL }

    @Binding var url: URL?
    @AppStorage(RecordingShare.warningKey) private var warns = true
    @State private var asked: URL?
    @State private var shared: Item?

    func body(content: Content) -> some View {
        content
            .onChange(of: url) { _, new in
                guard let new else { return }
                if warns { asked = new } else { shared = Item(id: new) }
                url = nil
            }
            .alert(L("Share this recording?"), isPresented: Binding(get: { asked != nil }, set: { if !$0 { asked = nil } }), presenting: asked) { file in
                Button(L("Share")) { shared = Item(id: file) }
                Button(L("Cancel"), role: .cancel) {}
            } message: { _ in
                Text(L("It can contain your location, motion and Health readings. Share it only with people you trust."))
            }
            .sheet(item: $shared) { ActivityView(items: [$0.id]) }
    }
}

struct ActivityView: UIViewControllerRepresentable {
    let items: [Any]
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }
    func updateUIViewController(_ vc: UIActivityViewController, context: Context) {}
}
