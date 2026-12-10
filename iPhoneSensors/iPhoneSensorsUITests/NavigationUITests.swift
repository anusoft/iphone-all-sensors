import XCTest

/// Real taps and swipes through the app's navigation. Screenshots are written to
/// `UITEST_SHOTS` (a host path; the simulator shares the Mac's filesystem) when set.
final class NavigationUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = true
        app = XCUIApplication()
    }

    private func launch(_ extra: [String] = []) {
        app.launchArguments = ["-hasCompletedPermissionFlow", "YES", "-hasSeenShowOffTutorial", "YES"] + extra
        addUIInterruptionMonitor(withDescription: "system alert") { alert in
            for label in ["Allow While Using App", "Allow", "OK", "Continue"] where alert.buttons[label].firstMatch.exists {
                alert.buttons[label].firstMatch.tap(); return true
            }
            return false
        }
        app.launch()
    }

    private func shot(_ name: String) {
        guard let dir = ProcessInfo.processInfo.environment["UITEST_SHOTS"] else { return }
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        let png = XCUIScreen.main.screenshot().pngRepresentation
        try? png.write(to: URL(fileURLWithPath: dir).appendingPathComponent("\(name).png"))
    }

    private func drag(from: CGVector, to: CGVector) {
        let a = app.coordinate(withNormalizedOffset: from)
        let b = app.coordinate(withNormalizedOffset: to)
        a.press(forDuration: 0.05, thenDragTo: b)
    }

    // MARK: Toolbox

    func testToolboxHubOpensEveryToolFromDashboard() {
        launch()
        let hub = app.buttons["dashboard.toolbox"]
        XCTAssertTrue(hub.waitForExistence(timeout: 15))
        for id in ["network", "bluetooth", "nfc", "camera", "ai"] {
            hub.tap()
            let row = app.buttons["toolbox.row.\(id)"]
            XCTAssertTrue(row.waitForExistence(timeout: 5), "row \(id)")
            row.tap()
            // The broken state is an untitled page with a warning triangle, so a real
            // tool page is identified by its own (non-empty, non-hub) navigation title.
            _ = row.waitForNonExistence(timeout: 5)
            sleep(1)
            let title = app.navigationBars.element(boundBy: 0).identifier
            XCTAssertFalse(title.isEmpty, "tool page \(id) has no title (blank destination)")
            XCTAssertNotEqual(title, "Toolbox", "tool page \(id) did not open")
            shot("toolbox_\(id)")
            app.navigationBars.buttons.element(boundBy: 0).tap()
            app.navigationBars.buttons.element(boundBy: 0).tap()
            XCTAssertTrue(hub.waitForExistence(timeout: 5))
        }
    }

    // MARK: Show-Off gestures

    private var sensorID: String { (app.descendants(matching: .any)["showoff.title"].firstMatch.value as? String) ?? "" }
    private func selectedPill() -> Int {
        for i in 0..<8 where app.buttons["showoff.pill.\(i)"].firstMatch.exists && app.buttons["showoff.pill.\(i)"].firstMatch.isSelected { return i }
        return -1
    }

    func testShowOffSwipesChangeScreenAndSensor() {
        launch(["--showoff", "03", "0"])
        XCTAssertTrue(app.buttons["showoff.pill.0"].waitForExistence(timeout: 15))
        let start = sensorID
        XCTAssertEqual(selectedPill(), 0)
        drag(from: CGVector(dx: 0.75, dy: 0.5), to: CGVector(dx: 0.2, dy: 0.5))   // swipe left
        sleep(1)
        XCTAssertEqual(selectedPill(), 1, "swipe left = next screen")
        drag(from: CGVector(dx: 0.2, dy: 0.5), to: CGVector(dx: 0.75, dy: 0.5))   // swipe right
        sleep(1)
        XCTAssertEqual(selectedPill(), 0, "swipe right = previous screen")
        drag(from: CGVector(dx: 0.5, dy: 0.65), to: CGVector(dx: 0.5, dy: 0.3))   // swipe up
        sleep(1)
        XCTAssertNotEqual(sensorID, start, "swipe up = next sensor")
        drag(from: CGVector(dx: 0.5, dy: 0.3), to: CGVector(dx: 0.5, dy: 0.65))   // swipe down
        sleep(1)
        XCTAssertEqual(sensorID, start, "swipe down = previous sensor")
        shot("showoff_swipes")
    }

    func testDraggingTheMapDoesNotNavigate() {
        // GPS (sensor 01) last screen is the interactive map.
        launch(["--showoff", "01", "6"])
        XCTAssertTrue(app.buttons["showoff.pill.6"].waitForExistence(timeout: 15))
        sleep(3)
        let start = sensorID
        shot("map_before")
        drag(from: CGVector(dx: 0.7, dy: 0.45), to: CGVector(dx: 0.25, dy: 0.45))
        drag(from: CGVector(dx: 0.5, dy: 0.6), to: CGVector(dx: 0.5, dy: 0.3))
        drag(from: CGVector(dx: 0.3, dy: 0.4), to: CGVector(dx: 0.6, dy: 0.6))
        sleep(2)
        shot("map_after")
        XCTAssertEqual(selectedPill(), 6, "dragging the map must not change screen")
        XCTAssertEqual(sensorID, start, "dragging the map must not change sensor")
        // Pills still navigate away from the map.
        app.buttons["showoff.pill.0"].firstMatch.tap()
        sleep(1)
        XCTAssertEqual(selectedPill(), 0)
    }
}
