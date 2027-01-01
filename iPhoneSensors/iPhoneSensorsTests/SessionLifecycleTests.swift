import XCTest
import UIKit
import GRDB
@testable import iPhoneSensors

final class SessionLifecycleTests: XCTestCase {
    @MainActor
    func testLoggingServiceStartStopSessionUpdatesPublishedState() async throws {
        let tmp = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent(UUID().uuidString, isDirectory: true)
        let storage = LogStorageManager(rootURL: tmp)
        let defaults = try XCTUnwrap(UserDefaults(suiteName: UUID().uuidString))
        defaults.set(true, forKey: "logger.masterEnabled")  // logging is opt-in
        let service = LoggingService(storage: storage, configStore: LoggingConfigStore(defaults: defaults))

        await service.bootstrap()
        await service.startSessionFromUI(note: "control")

        XCTAssertNotNil(service.activeSessionDisplayID)
        XCTAssertNotNil(service.sessionStartedAt)

        await service.stopSessionFromUI()

        XCTAssertNil(service.activeSessionDisplayID)
        XCTAssertNil(service.sessionStartedAt)
    }

    @MainActor
    func testScopedSessionTemporarilyRecordsOnlySelectedSensor() async throws {
        let tmp = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent(UUID().uuidString, isDirectory: true)
        let storage = LogStorageManager(rootURL: tmp)
        let defaults = try XCTUnwrap(UserDefaults(suiteName: UUID().uuidString))
        defaults.set(true, forKey: "logger.masterEnabled")  // logging is opt-in
        let service = LoggingService(storage: storage, configStore: LoggingConfigStore(defaults: defaults))

        // Give gyroscope a known prior state so we can verify it's restored.
        service.configStore.set(LoggingConfiguration.default(for: .gyroscope), for: .gyroscope)
        XCTAssertTrue(service.configStore.config(for: .gyroscope).session.isOn)

        await service.bootstrap()
        await service.startSessionFromUI(note: "accelerometer", only: .accelerometer)

        XCTAssertTrue(service.configStore.config(for: .accelerometer).session.isOn)
        XCTAssertFalse(service.configStore.config(for: .gyroscope).session.isOn)

        await service.stopSessionFromUI()

        // Prior gyroscope state is restored after the scoped session ends.
        XCTAssertTrue(service.configStore.config(for: .gyroscope).session.isOn)
    }

    @MainActor
    func testSessionDoesNotStartWhenLoggingDisabled() async throws {
        // Master switch off (the default) means no session may start.
        let tmp = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent(UUID().uuidString, isDirectory: true)
        let storage = LogStorageManager(rootURL: tmp)
        let defaults = try XCTUnwrap(UserDefaults(suiteName: UUID().uuidString))
        let service = LoggingService(storage: storage, configStore: LoggingConfigStore(defaults: defaults))

        await service.bootstrap()
        await service.startSessionFromUI(note: "blocked")

        XCTAssertNil(service.activeSessionDisplayID)
        XCTAssertNil(service.sessionStartedAt)
    }

    @MainActor
    func testRecordingStopsAtTheStorageCapAndKeepsItsFiles() async throws {
        let tmp = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tmp) }
        let storage = LogStorageManager(rootURL: tmp)
        let defaults = try XCTUnwrap(UserDefaults(suiteName: UUID().uuidString))
        defaults.set(true, forKey: "logger.masterEnabled")
        defaults.set(1, forKey: LoggingService.storageCapKey)
        let service = LoggingService(storage: storage, configStore: LoggingConfigStore(defaults: defaults))

        await service.startSessionFromUI()
        await service.stopAtStorageCap()
        XCTAssertNotNil(service.activeSessionDisplayID, "Below the cap the recording goes on")

        let recorded = try storage.sessionDir(XCTUnwrap(service.activeSessionDisplayID)).appendingPathComponent("gps.jsonl")
        try Data(count: 2 * 1024 * 1024).write(to: recorded)
        await service.stopAtStorageCap()
        XCTAssertNil(service.activeSessionDisplayID)
        XCTAssertTrue(service.stoppedAtStorageCap)
        XCTAssertTrue(FileManager.default.fileExists(atPath: recorded.path))

        await service.startSessionFromUI()
        XCTAssertNil(service.activeSessionDisplayID, "Still full, so nothing starts")
        defaults.set(512, forKey: LoggingService.storageCapKey)
        await service.startSessionFromUI()
        XCTAssertNotNil(service.activeSessionDisplayID)
        XCTAssertFalse(service.stoppedAtStorageCap)
        await service.stopSessionFromUI()
    }

    /// The regular check ends the recording by itself. The last readings and the end time must still reach the file.
    @MainActor
    func testStorageCapCheckSavesTheLastReadings() async throws {
        let tmp = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tmp) }
        let storage = LogStorageManager(rootURL: tmp)
        let defaults = try XCTUnwrap(UserDefaults(suiteName: UUID().uuidString))
        defaults.set(true, forKey: "logger.masterEnabled")
        defaults.set(1, forKey: LoggingService.storageCapKey)
        let service = LoggingService(storage: storage, configStore: LoggingConfigStore(defaults: defaults))
        service.capCheckInterval = .milliseconds(100)
        service.configStore.set(LoggingConfiguration(continuous: .off, session: .on(format: .sqlite, intervalMs: 0, options: .default)), for: .accelerometer)

        await service.startSessionFromUI()
        let id = try XCTUnwrap(service.activeSessionDisplayID)
        for _ in 0..<3 { await service.coordinator.ingest(SensorSample(sensorID: .accelerometer, payload: .acceleration(x: 1, y: 2, z: 3))) }
        let folder = try storage.sessionDir(id)
        try Data(count: 2 * 1024 * 1024).write(to: folder.appendingPathComponent("gps.jsonl"))
        for _ in 0..<100 where !service.stoppedAtStorageCap { try await Task.sleep(for: .milliseconds(50)) }

        XCTAssertTrue(service.stoppedAtStorageCap)
        XCTAssertNil(service.lastLoggingError)
        let pool = try DatabasePool(path: folder.appendingPathComponent("log.sqlite").path)
        let saved = try await pool.read { try SensorLogEntry.fetchCount($0) }
        let session = try await pool.read { try SensorLogSession.fetchOne($0, key: id) }
        XCTAssertEqual(saved, 3)
        XCTAssertNotNil(session?.endedAt)
    }

    @MainActor
    func testScreenStaysOnOnlyWhileRecordingAndIfWanted() async throws {
        let tmp = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tmp) }
        let defaults = try XCTUnwrap(UserDefaults(suiteName: UUID().uuidString))
        defaults.set(true, forKey: "logger.masterEnabled")
        let service = LoggingService(storage: LogStorageManager(rootURL: tmp), configStore: LoggingConfigStore(defaults: defaults))

        await service.startSessionFromUI()
        XCTAssertTrue(UIApplication.shared.isIdleTimerDisabled)
        ScreenAwake.set(true, for: "another part")
        ScreenAwake.set(false, for: "another part")
        XCTAssertTrue(UIApplication.shared.isIdleTimerDisabled, "Another part of the app that finishes must not end it")
        defaults.set(false, forKey: LoggingService.screenAwakeKey)
        service.updateScreenAwake()
        XCTAssertFalse(UIApplication.shared.isIdleTimerDisabled)
        defaults.set(true, forKey: LoggingService.screenAwakeKey)
        service.updateScreenAwake()
        await service.stopSessionFromUI()
        XCTAssertFalse(UIApplication.shared.isIdleTimerDisabled)
    }

    @MainActor
    func testMotionRateFollowsHeatAndLowPowerModeBothWays() {
        let sensors = SensorManager()
        sensors.updateThrottleState(thermal: .nominal, lowPower: true)
        XCTAssertTrue(sensors.isThrottled)
        XCTAssertEqual(sensors.throttleReason, "power.lowPowerMode")
        sensors.updateThrottleState(thermal: .serious, lowPower: true)
        XCTAssertEqual(sensors.throttleReason, "power.thermalThrottling")
        sensors.updateThrottleState(thermal: .fair, lowPower: false)
        XCTAssertFalse(sensors.isThrottled)
        XCTAssertEqual(sensors.throttleReason, "")
    }

    @MainActor
    func testSensorDataComesFromTheNewestRecording() throws {
        let root = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        // The names sort the other way round, as random ids often do.
        for (name, age) in [("F-oldest", 300.0), ("A-newest", 100.0), ("Z-without-log", 0.0)] {
            let folder = root.appendingPathComponent(name, isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            if age > 0 { try Data().write(to: folder.appendingPathComponent("log.sqlite")) }
            try FileManager.default.setAttributes([.creationDate: Date.now.addingTimeInterval(-age)], ofItemAtPath: folder.path)
        }
        XCTAssertEqual(SensorDataView.newestLog(in: root)?.deletingLastPathComponent().lastPathComponent, "A-newest")
    }

    /// The session page lists every recorded sensor, whatever format it was written in.
    func testSessionContentsCountEveryFormat() async throws {
        let folder = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let pool = try DatabaseSchema.openPool(at: folder.appendingPathComponent("log.sqlite"))
        func file(_ sensor: SensorID, _ format: LogFormat) -> URL {
            folder.appendingPathComponent(LogStorageManager.sessionFileName(for: sensor, format: format))
        }
        let writers: [(any LogWriter, SensorSample)] = [
            (SQLiteLogWriter(pool: pool, sensorID: .lowPower, sessionID: nil, batchSize: 5), SensorSample(sensorID: .lowPower, payload: .lowPower(enabled: true))),
            (CSVLogWriter(url: file(.uptime, .csv), options: .default), SensorSample(sensorID: .uptime, payload: .uptime(seconds: 1))),
            (JSONLogWriter(url: file(.network, .jsonl)), SensorSample(sensorID: .network, payload: .network(type: "wifi", connected: true)))
        ]
        for (index, (writer, sample)) in writers.enumerated() {
            for _ in 0...index { await writer.write(sample) }
            await writer.flush()
        }
        XCTAssertEqual(SessionContents.entriesPerSensor(in: folder), ["system.lowPower": 1, "system.uptime": 2, "connectivity.network": 3])
    }

    @MainActor
    func testStartSessionFailurePublishesLoggingError() async throws {
        let rootFile = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("\(UUID().uuidString)-not-a-directory")
        try? "file".write(to: rootFile, atomically: true, encoding: .utf8)
        let storage = LogStorageManager(rootURL: rootFile)
        let defaults = try XCTUnwrap(UserDefaults(suiteName: UUID().uuidString))
        defaults.set(true, forKey: "logger.masterEnabled")
        let service = LoggingService(storage: storage, configStore: LoggingConfigStore(defaults: defaults))

        await service.bootstrap()
        await service.startSessionFromUI(note: "unwritable")

        XCTAssertNil(service.activeSessionDisplayID)
        XCTAssertNotNil(service.lastLoggingError)
    }

    func testStartAndStop() async throws {
        let tmp = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent(UUID().uuidString, isDirectory: true)
        let storage = LogStorageManager(rootURL: tmp)
        let mgr = SessionManager(storage: storage)
        let session = try await mgr.startSession(note: "trial")
        let active = await mgr.activeSessionID
        XCTAssertNotNil(active)
        try await mgr.stopSession()
        let after = await mgr.activeSessionID
        XCTAssertNil(after)

        // Verify ended_at written.
        let url = try storage.sessionSQLiteURL(session.id)
        let pool = try DatabasePool(path: url.path)
        let s = try await pool.read { try SensorLogSession.fetchOne($0) }
        XCTAssertNotNil(s?.endedAt)
    }

    func testResumeDetectsUnfinished() async throws {
        let tmp = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent(UUID().uuidString, isDirectory: true)
        let storage = LogStorageManager(rootURL: tmp)
        let mgr1 = SessionManager(storage: storage)
        let s = try await mgr1.startSession(note: nil)
        // Simulate kill: don't call stop.
        let mgr2 = SessionManager(storage: storage)
        let unfinished = try await mgr2.unfinishedSessions()
        XCTAssertTrue(unfinished.contains { $0.id == s.id })
    }

    func testRecordingsStayOutOfBackups() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let folders: [(LogStorageManager) throws -> URL] = [
            { try $0.sessionDir(UUID()) }, { try $0.continuousSQLiteURL() }, { try $0.continuousDayDir(Date()) },
        ]
        for (index, make) in folders.enumerated() {
            let folder = root.appendingPathComponent("\(index)")
            _ = try make(LogStorageManager(rootURL: folder))
            // A fresh URL, because the old one keeps its cached values.
            let values = try URL(fileURLWithPath: folder.path).resourceValues(forKeys: [.isExcludedFromBackupKey])
            XCTAssertEqual(values.isExcludedFromBackup, true, "folder \(index)")
        }
    }
}
