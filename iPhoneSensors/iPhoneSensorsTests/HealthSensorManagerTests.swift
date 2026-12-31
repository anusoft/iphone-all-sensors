import HealthKit
import XCTest
@testable import iPhoneSensors

final class HealthSensorManagerTests: XCTestCase {
    func testAuthorizationStatusTextShowsUnavailableBeforePermissionState() {
        let status = HealthSensorManager.authorizationStatusText(
            isHealthDataAvailable: false,
            authorizationRequested: true,
            authorizationError: nil
        )

        XCTAssertEqual(status, "status.unavailable")
    }

    func testAuthorizationStatusTextShowsErrorKeyWhenAuthorizationFails() {
        let status = HealthSensorManager.authorizationStatusText(
            isHealthDataAvailable: true,
            authorizationRequested: true,
            authorizationError: "Denied"
        )

        XCTAssertEqual(status, "status.error")
    }

    func testAuthorizationStatusTextShowsRequestNeededUntilPromptProcessed() {
        let status = HealthSensorManager.authorizationStatusText(
            isHealthDataAvailable: true,
            authorizationRequested: false,
            authorizationError: nil
        )

        XCTAssertEqual(status, "health.status.needsPermission")
    }

    func testAuthorizationStatusTextShowsRequestProcessedAfterPromptProcessed() {
        let status = HealthSensorManager.authorizationStatusText(
            isHealthDataAvailable: true,
            authorizationRequested: true,
            authorizationError: nil
        )

        XCTAssertEqual(status, "health.status.accessRequested")
    }

    func testHealthReadTypesCanBeBuiltWithoutForceUnwraps() throws {
        let readTypes = try XCTUnwrap(HealthSensorManager.healthReadTypes())

        for case let type as HKQuantityType in readTypes {
            let id = HKQuantityTypeIdentifier(rawValue: type.identifier)
            XCTAssertTrue(type.is(compatibleWith: HealthSensorManager.preferredUnit(for: id)), type.identifier)
        }
        XCTAssertEqual(readTypes.count, 24)
        XCTAssertTrue(readTypes.contains(HKQuantityType(.heartRate)))
        XCTAssertTrue(readTypes.contains(HKCharacteristicType(.dateOfBirth)))
    }

    func testMissingHealthDataIsNotAnError() {
        for code in [HKError.Code.errorNoData, .errorAuthorizationNotDetermined, .errorAuthorizationDenied] {
            XCTAssertTrue(HealthSensorManager.isMissingData(HKError(code)))
        }
        XCTAssertFalse(HealthSensorManager.isMissingData(HKError(.errorDatabaseInaccessible)))
        XCTAssertFalse(HealthSensorManager.isMissingData(CocoaError(.fileNoSuchFile)))
    }
}
