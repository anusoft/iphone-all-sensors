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
                    Text("\(localization.t("dataviewer.session.started")): \(Date(timeIntervalSince1970: s.startedAt).description)")
                    if let e = s.endedAt {
                        Text("\(localization.t("dataviewer.session.ended")): \(Date(timeIntervalSince1970: e).description)")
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
        let dbURL = item.dirURL.appendingPathComponent("log.sqlite")
        guard FileManager.default.fileExists(atPath: dbURL.path),
              let pool = try? DatabasePool(path: dbURL.path) else { return }
        let rows = (try? pool.read { db in
            try Row.fetchAll(db, sql: "SELECT sensor_id, COUNT(*) AS c FROM entries GROUP BY sensor_id ORDER BY sensor_id")
        }) ?? []
        perSensor = rows.map { PerSensorRow(id: $0["sensor_id"] ?? "?", count: $0["c"] ?? 0) }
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
