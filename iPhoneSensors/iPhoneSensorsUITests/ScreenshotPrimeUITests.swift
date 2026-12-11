import XCTest

/// One-shot helper for App Store captures: launches the app and accepts every system permission prompt
/// (motion, location, …) so later `simctl launch --showoff/--toolbox` captures aren't covered by alerts.
/// Run: xcodebuild … -scheme iPhoneSensorsUITests -only-testing:iPhoneSensorsUITests/ScreenshotPrimeUITests test
final class ScreenshotPrimeUITests: XCTestCase {
    func testAcceptAllPermissionPrompts() {
        let app = XCUIApplication()
        app.launchArguments = ["-hasCompletedPermissionFlow", "YES", "-hasSeenShowOffTutorial", "YES", "--toolbox", "hub"]
        app.launch()
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let labels = ["Allow While Using App", "Allow", "OK", "Continue", "Allow Full Access"]
        var accepted = 0
        let deadline = Date().addingTimeInterval(25)
        while Date() < deadline {
            var tapped = false
            for l in labels {
                let b = springboard.buttons[l].firstMatch
                if b.exists { b.tap(); accepted += 1; tapped = true; break }
            }
            if !tapped { _ = springboard.buttons.firstMatch.waitForExistence(timeout: 1.5) }
        }
        print("accepted \(accepted) prompts")
    }
}
