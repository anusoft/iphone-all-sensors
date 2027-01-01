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
