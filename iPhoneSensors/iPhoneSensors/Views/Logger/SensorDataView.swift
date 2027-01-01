import SwiftUI
import Charts
import GRDB

private struct ChartPoint: Identifiable {
    let id = UUID()
    let time: Date
    let series: String
    let value: Double
}

struct SensorDataView: View {
    @EnvironmentObject var loggingService: LoggingService
    @EnvironmentObject var localization: LocalizationManager
    @State private var sensorFilter: SensorID = .accelerometer
    @State private var rows: [SensorLogEntry] = []
    @State private var page: Int = 0
    private let pageSize = 100

    var body: some View {
        List {
            Picker(localization.t("dataviewer.sensor"), selection: $sensorFilter) {
                ForEach(SensorID.allCases, id: \.self) { id in
                    Text(id.rawValue).tag(id)
                }
            }
            .pickerStyle(.menu)

            let points = chartPoints(rows)
            if !points.isEmpty {
                Chart(points) { p in
                    LineMark(x: .value("t", p.time), y: .value("v", p.value))
                        .foregroundStyle(by: .value("series", p.series))
                }
                .frame(height: 160)
                .padding(.horizontal)
            }
            ForEach(rows, id: \.id) { row in
                NavigationLink(destination: LogEntryDetailView(entry: row)) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(row.payloadKind).font(.caption.bold())
                        Text(Date(timeIntervalSince1970: row.wallTime).description)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        Text(row.payloadJSON)
                            .font(.system(.caption, design: .monospaced))
                            .lineLimit(2)
                    }
                }
            }
            if !rows.isEmpty {
                AdaptiveCardGrid(minWidth: 92, spacing: 8) {
                    Button(localization.t("dataviewer.pagination.previous")) {
                        if page > 0 { page -= 1; reload() }
                    }
                    .disabled(page == 0)
                    Text("\(localization.t("dataviewer.pagination.page")) \(page + 1)")
                    Button(localization.t("dataviewer.pagination.next")) {
                        page += 1
                        reload()
                    }
                    .disabled(rows.count < pageSize)
                }
                .buttonStyle(.borderless)
                .multilineTextAlignment(.center)
            }
        }
        .onAppear { reload() }
        .onChange(of: sensorFilter) { _, _ in page = 0; reload() }
    }

    private func reload() {
        let storage = loggingService.storage
        let url: URL? = {
            guard let root = try? storage.sessionsRoot() else { return nil }
            return Self.newestLog(in: root)
        }()
        guard let url, FileManager.default.fileExists(atPath: url.path),
              let pool = try? DatabasePool(path: url.path) else {
            rows = []
            return
        }
        let sensor = sensorFilter.rawValue
        let offset = page * pageSize
        let pageSize = self.pageSize
        let fetched = (try? pool.read { db in
            try SensorLogEntry
                .filter(Column("sensor_id") == sensor)
                .order(Column("wall_time").desc)
                .limit(pageSize, offset: offset)
                .fetchAll(db)
        }) ?? []
        rows = fetched
    }

    /// The log of the recording started last. Session folders have random names, so the name says nothing about the age.
    static func newestLog(in root: URL) -> URL? {
        let folders = (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: [.creationDateKey])) ?? []
        func created(_ url: URL) -> Date { (try? url.resourceValues(forKeys: [.creationDateKey]))?.creationDate ?? .distantPast }
        return folders.filter { FileManager.default.fileExists(atPath: $0.appendingPathComponent("log.sqlite").path) }
            .max { created($0) < created($1) }?
            .appendingPathComponent("log.sqlite")
    }

    private func chartPoints(_ rows: [SensorLogEntry]) -> [ChartPoint] {
        var out: [ChartPoint] = []
        for r in rows {
            guard let data = r.payloadJSON.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }
            let t = Date(timeIntervalSince1970: r.wallTime)
            // Try x/y/z first
            if let x = obj["x"] as? Double, let y = obj["y"] as? Double, let z = obj["z"] as? Double {
                out.append(.init(time: t, series: "x", value: x))
                out.append(.init(time: t, series: "y", value: y))
                out.append(.init(time: t, series: "z", value: z))
                continue
            }
            // Single-scalar
            for key in ["level", "relative", "pressure", "value", "rssi", "trueHeading", "magneticHeading", "alt"] {
                if let v = obj[key] as? Double {
                    out.append(.init(time: t, series: key, value: v))
                    break
                }
            }
        }
        return out
    }
}
