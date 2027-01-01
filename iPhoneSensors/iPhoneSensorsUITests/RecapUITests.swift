import XCTest

/// Taps through the Yearly Recap with made-up data. It never opens the real one,
/// so it is safe on a person's own device. Saving leaves one sample clip in Photos.
final class RecapUITests: XCTestCase {
    private let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")

    @MainActor private func open() -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-hasCompletedPermissionFlow", "YES", "-hasSeenShowOffTutorial", "YES", "--recap", "--recap-sample"]
        app.launch()
        XCTAssertTrue(app.buttons["recap.style.pulse"].waitForExistence(timeout: 15), "recap did not open")
        return app
    }

    @MainActor private func any(_ app: XCUIApplication, _ id: String) -> XCUIElement { app.descendants(matching: .any)[id].firstMatch }

    /// Brings a control of the list on screen. The clip above the list stays put.
    @MainActor private func reach(_ app: XCUIApplication, _ id: String, up: Bool = true) -> XCUIElement {
        let item = any(app, id), list = app.collectionViews.firstMatch
        // A drag that ends with a hold. A swipe keeps rolling and passed short sections on a tall screen.
        let low = list.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.8)), high = list.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3))
        for _ in 0..<16 where !(item.exists && item.isHittable) {
            (up ? low : high).press(forDuration: 0.05, thenDragTo: up ? high : low, withVelocity: .default, thenHoldForDuration: 0.2)
        }
        XCTAssertTrue(item.exists && item.isHittable, "\(id) not reachable")
        return item
    }

    @MainActor private func pick(_ app: XCUIApplication, _ id: String, _ option: String) {
        reach(app, id).tap()
        let choice = app.buttons[option].firstMatch
        XCTAssertTrue(choice.waitForExistence(timeout: 5), "\(id) does not offer \(option)")
        choice.tap()
        let chosen = NSPredicate(format: "label CONTAINS %@ OR value CONTAINS %@", option, option)
        let shown = expectation(for: chosen, evaluatedWith: any(app, id))
        XCTAssertEqual(XCTWaiter().wait(for: [shown], timeout: 5), .completed, "\(id) shows \(any(app, id).label), \(any(app, id).value ?? "no value") instead of \(option)")
    }

    @MainActor private func make(_ app: XCUIApplication) {
        reach(app, "recap.make", up: false).tap()
        XCTAssertTrue(app.buttons["recap.share"].waitForExistence(timeout: 90), "no video")
    }

    @MainActor func testEveryChoiceCanBeChangedAndMade() {
        let app = open()
        for style in ["poster", "journal", "arcade"] {
            let card = reach(app, "recap.style." + style, up: false)
            card.tap()
            let selected = expectation(for: NSPredicate(format: "isSelected == true"), evaluatedWith: card)
            XCTAssertEqual(XCTWaiter().wait(for: [selected], timeout: 5), .completed, "\(style) not selected")
        }
        pick(app, "recap.font", "New York")
        pick(app, "recap.language", "ไทย")
        pick(app, "recap.shape", "1:1")
        reach(app, "recap.hide").switches.firstMatch.tap()
        make(app)
        // Last year's comparison is one switch, tied to its scene.
        let compare = reach(app, "recap.compare").switches.firstMatch
        // The choice is kept between launches, so it may start either way.
        let before = compare.value as? String
        compare.tap()
        XCTAssertNotEqual(compare.value as? String, before, "the comparison cannot be switched")
        make(app)
        // A finished video no longer matches a changed choice.
        reach(app, "recap.hide").switches.firstMatch.tap()
        XCTAssertTrue(reach(app, "recap.make", up: false).exists, "an old video is still offered")
    }

    @MainActor func testVideoCanBeSharedAndSaved() {
        let app = open()
        make(app)
        app.buttons["recap.share"].tap()
        let sheet = app.otherElements["ActivityListView"].firstMatch
        XCTAssertTrue(sheet.waitForExistence(timeout: 10), "share sheet did not open")
        let close = app.buttons["header.closeButton"].firstMatch
        if close.waitForExistence(timeout: 3) { close.tap() } else { app.swipeDown(velocity: .fast) }
        XCTAssertTrue(sheet.waitForNonExistence(timeout: 8), "share sheet did not close")
        reach(app, "recap.save", up: false).tap()
        let allow = springboard.alerts.buttons["Allow"].firstMatch
        if allow.waitForExistence(timeout: 4) { allow.tap() }
        XCTAssertTrue(any(app, "recap.saved").waitForExistence(timeout: 20), "not saved to Photos")
    }

    /// After "Not Now" on Apple's sheet the Health tab shows no error, and its button asks again.
    @MainActor func testHealthTabAsksAgainAfterNotNow() throws {
        #if !targetEnvironment(simulator)
        throw XCTSkip("Would open a person's own Health data")
        #endif
        let app = XCUIApplication()
        app.resetAuthorizationStatus(for: .health)
        app.launchArguments = ["-appLanguage", "en", "-hasCompletedPermissionFlow", "YES", "-hasSeenShowOffTutorial", "YES", "-healthAuthorizationRequested", "YES"]
        app.launch()
        app.buttons["Health"].firstMatch.tap()
        let refresh = app.buttons["Refresh Health Data"]
        XCTAssertTrue(refresh.waitForExistence(timeout: 15))
        Thread.sleep(forTimeInterval: 3)
        XCTAssertFalse(app.staticTexts["HealthKit query error."].exists)
        keep(app, "health-tab")
        refresh.tap()
        XCTAssertTrue(app.navigationBars["Health Access"].waitForExistence(timeout: 20), "the button does not ask again")
    }

    /// What App Review does: a device whose Health is empty, from the Health tab to a
    /// saved sample. Simulator only, because it opens the real recap.
    @MainActor func testEmptyHealthLeadsToASample() throws {
        #if !targetEnvironment(simulator)
        throw XCTSkip("Would open a person's own Health data")
        #endif
        continueAfterFailure = false
        let app = XCUIApplication()
        app.resetAuthorizationStatus(for: .health)
        app.launchArguments = ["-appLanguage", "en", "-hasCompletedPermissionFlow", "YES", "-hasSeenShowOffTutorial", "YES"]
        app.launch()
        app.buttons["Health"].firstMatch.tap()
        let card = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Yearly Recap'")).firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 15), "no recap in the Health tab")
        card.tap()
        let ask = app.buttons["recap.continue"], sample = app.buttons["Watch a sample"]
        if ask.waitForExistence(timeout: 10) {
            keep(app, "recap-ask")
            XCTAssertFalse(app.buttons["Not Now"].exists)
            ask.tap()
            let sheet = app.navigationBars["Health Access"]
            XCTAssertTrue(sheet.waitForExistence(timeout: 20), "no Health request")
            keep(app, "recap-request")
            let decline = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Don'")).firstMatch
            for _ in 0..<12 where !(decline.exists && decline.isHittable) { app.swipeUp(velocity: .fast) }
            decline.tap()
            for title in ["OK", "Not Now"] {
                let button = app.buttons[title].firstMatch
                if button.waitForExistence(timeout: 4) { button.tap() }
            }
        }
        XCTAssertTrue(sample.waitForExistence(timeout: 20), "declining leads nowhere")
        keep(app, "recap-empty")
        let today = Calendar(identifier: .gregorian).dateComponents([.year, .month], from: Date())
        let year = (today.year ?? 0) - (today.month == 1 ? 1 : 0)
        XCTAssertTrue(app.staticTexts["Nothing to show for \(year)"].exists, "not the year the recap looks back on")
        app.buttons["recap.guide"].tap()
        let done = app.buttons["recap.guide.done"]
        XCTAssertTrue(done.waitForExistence(timeout: 10), "no guide")
        keep(app, "recap-guide")
        done.tap()
        XCTAssertTrue(sample.waitForExistence(timeout: 10))
        sample.tap()
        XCTAssertTrue(app.buttons["recap.style.pulse"].waitForExistence(timeout: 15), "no sample")
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        Thread.sleep(forTimeInterval: 2)
        keep(app, "recap-landscape")
        make(app)
        keep(app, "recap-made")
        reach(app, "recap.save", up: false).tap()
        let allow = springboard.alerts.buttons["Allow"].firstMatch
        if allow.waitForExistence(timeout: 4) { allow.tap() }
        XCTAssertTrue(any(app, "recap.saved").waitForExistence(timeout: 20), "not saved to Photos")
    }

    @MainActor private func keep(_ app: XCUIApplication, _ name: String) {
        guard let folder = ProcessInfo.processInfo.environment["UITEST_SHOTS"] else { return }
        try? app.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: folder).appendingPathComponent(name + ".png"))
    }
}
