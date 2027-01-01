import Foundation
import Combine
import UIKit
import GRDB

@MainActor
final class LoggingService: ObservableObject {
    let storage: LogStorageManager
    let configStore: LoggingConfigStore
    let bus: SensorEventBus
    let coordinator: LoggingCoordinator
    let sessionManager: SessionManager

    /// Wall-clock at which the current session was started from the UI.
    /// Drives `sessionElapsed()` for the status header.
    @Published var sessionStartedAt: Date?

    /// Mirror of `sessionManager.activeSessionID` for SwiftUI binding.
    @Published var activeSessionDisplayID: UUID?

    /// Last user-visible logging failure. Kept until a successful start or flush clears it.
    @Published var lastLoggingError: String?

    /// The last recording ended because the recordings reached the storage cap. Cleared by the next start.
    @Published private(set) var stoppedAtStorageCap = false
    private var capWatch: Task<Void, Never>?
    var capCheckInterval = Duration.seconds(15)

    private var scopedSessionConfigSnapshot: [SensorID: LoggingConfiguration]?
    private var cancellables = Set<AnyCancellable>()

    init(storage: LogStorageManager? = nil,
         configStore: LoggingConfigStore? = nil) {
        let s = storage ?? LogStorageManager()
        let c = configStore ?? LoggingConfigStore()
        self.storage = s
        self.configStore = c
        self.bus = SensorEventBus()
        self.coordinator = LoggingCoordinator(storage: s, configStore: c)
        self.sessionManager = SessionManager(storage: s)

        // Forward config-store mutations so any view bound to LoggingService
        // (e.g. the Logger overview rows) refreshes when a batch action runs.
        c.objectWillChange
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &cancellables)
    }

    private var didBootstrap = false

    @discardableResult
    func bootstrap() async -> Bool {
        // WindowGroup shares one service across windows. Only the first
        // caller should wire publishers and install the flush observer.
        guard !didBootstrap else { return false }
        didBootstrap = true
        AppDelegate.loggingService = self
        let coord = self.coordinator
        await bus.setIngest { sample in await coord.ingest(sample) }
        await coordinator.start()
        NotificationCenter.default.publisher(for: UIApplication.willResignActiveNotification)
            .sink { [weak self] _ in
                Task { @MainActor in await self?.flush() }
            }
            .store(in: &cancellables)
        return true
    }

    func attach(_ publisher: AnyPublisher<SensorSample, Never>) {
        bus.attach(publisher)
    }

    /// Smoke helper for tests / preview.
    func enableContinuousAccelerometer() {
        configStore.set(LoggingConfiguration(
            continuous: .on(format: .jsonl, intervalMs: 100, options: .default),
            session: .off), for: .accelerometer)
    }

    func flush() async {
        if let error = await coordinator.flushAll() {
            lastLoggingError = error
        } else {
            lastLoggingError = nil
        }
    }
}

// MARK: - UI helpers (Logger tab)

extension LoggingService {
    /// Master logging switch. Logging is opt-in and disabled by default;
    /// no session can be started while this is off. Backed by `@AppStorage`.
    static let masterEnabledKey = "logger.masterEnabled"

    /// Reads through the config store's `UserDefaults` (which is `.standard`
    /// in production — the same store the UI's `@AppStorage` writes to — and an
    /// isolated suite under test), so behavior stays consistent and testable.
    @MainActor
    var isLoggingEnabled: Bool {
        configStore.isLoggingEnabled
    }

    /// Number of sensors with a continuous stream currently configured `on`.
    @MainActor
    func continuousActiveCount() -> Int {
        SensorID.allCases.filter { configStore.config(for: $0).continuous.isOn }.count
    }

    /// Seconds elapsed since the current session was started via the UI.
    /// Returns 0 when no session is active.
    @MainActor
    func sessionElapsed() -> TimeInterval {
        _sessionElapsed()
    }

    @MainActor
    func startSessionFromUI(note: String? = nil, only sensorID: SensorID? = nil) async {
        // Respect the master switch: logging is disabled by default and no
        // session may start until the user opts in.
        guard isLoggingEnabled else { return }

        if activeSessionDisplayID != nil {
            await stopSessionFromUI()
        }
        stoppedAtStorageCap = storage.totalBytes() >= storageCapBytes
        guard !stoppedAtStorageCap else { return }

        if let sensorID {
            scopedSessionConfigSnapshot = configStore.all()
            var scoped = Dictionary(uniqueKeysWithValues: SensorID.allCases.map { ($0, LoggingConfiguration.allOff) })
            scoped[sensorID] = .default(for: sensorID)
            configStore.setMany(scoped)
        }

        do {
            try await sessionManager.startSession(note: note)
            let id = await sessionManager.activeSessionID
            let pool = await sessionManager.activePool
            await coordinator.setActiveSession(id, pool: pool)
            sessionStartedAt = Date()
            activeSessionDisplayID = id
            lastLoggingError = nil
            updateScreenAwake()
            watchStorageCap()
        } catch {
            restoreScopedSessionConfigIfNeeded()
            sessionStartedAt = nil
            activeSessionDisplayID = nil
            lastLoggingError = error.localizedDescription
        }
    }

    @MainActor
    func stopSessionFromUI() async {
        capWatch?.cancel()
        capWatch = nil
        if let error = await coordinator.finishSession() {
            lastLoggingError = error
        }
        do {
            try await sessionManager.stopSession()
        } catch {
            lastLoggingError = error.localizedDescription
        }
        restoreScopedSessionConfigIfNeeded()
        sessionStartedAt = nil
        activeSessionDisplayID = nil
        updateScreenAwake()
    }

    static var storageCapMessage: String {
        L("Storage cap reached, so nothing is being recorded. Everything recorded so far is kept. Raise the cap in Logger Settings or delete old sessions.")
    }

    static let storageCapKey = "logger.storageCapMB"
    static let screenAwakeKey = "logger.disableAutoLockDuringSession"

    var storageCapMB: Int {
        let chosen = configStore.defaults.integer(forKey: Self.storageCapKey)
        return chosen > 0 ? chosen : 1024
    }

    var storageCapBytes: Int64 { Int64(storageCapMB) * 1024 * 1024 }

    /// Keeps the screen on while a recording runs, if the person wants that: iOS pauses the sensors once it locks.
    func updateScreenAwake() {
        let wanted = configStore.defaults.object(forKey: Self.screenAwakeKey) as? Bool ?? true
        ScreenAwake.set(wanted && activeSessionDisplayID != nil, for: "recording")
    }

    private func watchStorageCap() {
        capWatch = Task { [weak self, capCheckInterval] in
            while !Task.isCancelled {
                try? await Task.sleep(for: capCheckInterval)
                guard !Task.isCancelled, let self else { return }
                // A task of its own: stopping cancels this one, and the database refuses a cancelled task's last writes.
                await Task { await self.stopAtStorageCap() }.value
            }
        }
    }

    /// Ends the recording once all recordings together fill the cap. Nothing that was recorded is deleted.
    func stopAtStorageCap() async {
        guard activeSessionDisplayID != nil, storage.totalBytes() >= storageCapBytes else { return }
        await stopSessionFromUI()
        stoppedAtStorageCap = true
    }

    @MainActor
    private func restoreScopedSessionConfigIfNeeded() {
        guard let snapshot = scopedSessionConfigSnapshot else { return }
        configStore.setMany(snapshot)
        scopedSessionConfigSnapshot = nil
    }

    @MainActor
    private func _sessionElapsed() -> TimeInterval {
        sessionStartedAt.map { Date().timeIntervalSince($0) } ?? 0
    }

    /// Returns the on-disk folder URL for a session, suitable for sharing
    /// via `UIActivityViewController`. Returns `nil` if the directory cannot
    /// be resolved (e.g., the storage root is not writable).
    @MainActor
    func shareSession(_ id: UUID) -> URL? {
        try? storage.sessionDir(id)
    }

    /// Produce a sanitized copy of a session folder with all location data
    /// removed. The copy lives next to the original in `<sessionsRoot>/`,
    /// suffixed with `-stripped`. Returns the new folder URL on success.
    @MainActor
    func exportSessionStrippingLocation(_ id: UUID) async throws -> URL? {
        guard let src = try? storage.sessionDir(id) else { return nil }
        let dstName = "\(id.uuidString)-stripped"
        let dst = src.deletingLastPathComponent().appendingPathComponent(dstName, isDirectory: true)
        if FileManager.default.fileExists(atPath: dst.path) {
            try FileManager.default.removeItem(at: dst)
        }
        try FileManager.default.copyItem(at: src, to: dst)

        // Derive what "location" means from the model itself, not ad-hoc string
        // tokens, so a future location-bearing SensorID is stripped automatically.
        let locationIDs = SensorID.allCases.filter { $0.category == .location }

        // Remove location-related flat files (jsonl/csv per-sensor outputs).
        // Per-sensor files are named after the SensorID raw value (e.g.
        // "location.gps.jsonl"), so match on the full raw value and on the
        // category prefix ("location.") — both derived from `SensorID`.
        if let contents = try? FileManager.default.contentsOfDirectory(at: dst, includingPropertiesForKeys: nil) {
            let needles = Set(locationIDs.map { $0.rawValue.lowercased() }
                              + locationIDs.map { "\($0.category.rawValue.lowercased())." })
            for url in contents {
                let name = url.lastPathComponent.lowercased()
                if needles.contains(where: { name.contains($0) }) {
                    try? FileManager.default.removeItem(at: url)
                }
            }
        }
        // Strip location rows from log.sqlite, scoped to the exact location
        // SensorIDs (parameterized — no string interpolation into SQL).
        let dbURL = dst.appendingPathComponent("log.sqlite")
        if FileManager.default.fileExists(atPath: dbURL.path), !locationIDs.isEmpty {
            let rawValues = locationIDs.map { $0.rawValue }
            let pool = try DatabasePool(path: dbURL.path)
            try await pool.write { db in
                let placeholders = databaseQuestionMarks(count: rawValues.count)
                try db.execute(
                    sql: "DELETE FROM entries WHERE sensor_id IN (\(placeholders))",
                    arguments: StatementArguments(rawValues)
                )
                try db.execute(sql: "VACUUM")
            }
        }
        return dst
    }
}

// MARK: - Batch configuration (Logger overview bulk actions)

extension LoggingService {
    /// All sensors belonging to a category, in declaration order.
    @MainActor
    func sensorIDs(in category: SensorCategory) -> [SensorID] {
        SensorID.allCases.filter { $0.category == category }
    }

    /// Enable session logging (using each sensor's curated default format and
    /// interval) or disable it, for a set of sensors. One store write.
    @MainActor
    func setSessionEnabled(_ on: Bool, for ids: [SensorID]) {
        var updates: [SensorID: LoggingConfiguration] = [:]
        for id in ids {
            var cfg = configStore.config(for: id)
            cfg.session = on ? LoggingConfiguration.default(for: id).session : .off
            updates[id] = cfg
        }
        configStore.setMany(updates)
    }

    /// Change the output format for every *enabled* sensor in the set.
    /// Sensors that are off are left untouched (we don't silently enable them).
    @MainActor
    func setSessionFormat(_ format: LogFormat, for ids: [SensorID]) {
        var updates: [SensorID: LoggingConfiguration] = [:]
        for id in ids {
            var cfg = configStore.config(for: id)
            guard case let .on(_, ms, options) = cfg.session else { continue }
            cfg.session = .on(format: format, intervalMs: ms, options: options)
            updates[id] = cfg
        }
        configStore.setMany(updates)
    }

    /// Change the sampling interval for every *enabled* sensor in the set.
    /// Per-sensor clamping to the native minimum happens in the config store.
    @MainActor
    func setSessionInterval(_ intervalMs: Int, for ids: [SensorID]) {
        var updates: [SensorID: LoggingConfiguration] = [:]
        for id in ids {
            var cfg = configStore.config(for: id)
            guard case let .on(format, _, options) = cfg.session else { continue }
            cfg.session = .on(format: format, intervalMs: intervalMs, options: options)
            updates[id] = cfg
        }
        configStore.setMany(updates)
    }

    /// Restore curated defaults for a set of sensors.
    @MainActor
    func resetToDefaults(_ ids: [SensorID]) {
        configStore.resetToDefaults(ids)
    }

    /// Restore curated defaults for every sensor.
    @MainActor
    func resetAllToDefaults() {
        configStore.resetToDefaults(SensorID.allCases)
    }

    /// Count of sensors with session logging currently enabled.
    @MainActor
    func sessionEnabledCount(in ids: [SensorID]) -> Int {
        ids.filter { configStore.config(for: $0).session.isOn }.count
    }
}
