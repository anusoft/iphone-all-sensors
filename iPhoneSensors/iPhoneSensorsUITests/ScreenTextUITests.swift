import XCTest

/// Opens the Toolbox, the sensor pages and the Show-Off screens in the languages of `UITEST_LANGS`,
/// saves a picture of each and lists every text on them, to find what is still English
/// or no longer fits. Needs `UITEST_SHOTS`; does nothing in an ordinary run.
/// `UITEST_PICTURES_ONLY=1` is quicker and leaves the lists out.
final class ScreenTextUITests: XCTestCase {
    private var app: XCUIApplication!
    private var folder: URL!
    private var language = "en"
    private var texts: [String: String] = [:]
    private let listsTexts = ProcessInfo.processInfo.environment["UITEST_PICTURES_ONLY"] == nil

    override func setUpWithError() throws {
        continueAfterFailure = true
        let environment = ProcessInfo.processInfo.environment
        guard let shots = environment["UITEST_SHOTS"], environment["UITEST_LANGS"] != nil else {
            throw XCTSkip("set UITEST_SHOTS and UITEST_LANGS")
        }
        folder = URL(fileURLWithPath: shots)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        app = XCUIApplication()
    }

    func testNetworkAndBluetooth() {
        each { open("network"); sections("network", scrolls: 6, each: 1); open("bluetooth"); sections("bluetooth", scrolls: 2, each: 1) }
    }

    func testCamera() {
        each { open("camera", "--depth-demo"); sections("camera", scrolls: 2, each: 2) }
    }

    func testNFCAndModels() {
        each {
            open("hub"); page("hub", scrolls: 2)
            open("nfc"); menu("nfc", count: 5)
        }
    }

    func testAI() {
        each {
            open("ai"); page("ai", scrolls: 2)
            for tool in ["stt", "tts", "ocr", "vision", "language", "translation", "pipeline", "llm", "sound", "models", "profiler", "capabilities"] {
                let back = app.navigationBars.buttons["BackButton"].firstMatch
                if back.exists { back.tap() }
                let row = app.buttons["ai.tool.\(tool)"].firstMatch
                for _ in 0..<6 where !isOnScreen(row) { app.swipeUp() }
                guard isOnScreen(row) else { XCTFail("\(tool) can't be reached"); continue }
                row.tap()
                sleep(1)
                if tool == "models" { menu("ai-models", count: 4) } else { page("ai-\(tool)", scrolls: 3) }
            }
        }
    }

    func testPipelines() {
        each {
            for id in ["asr-translate", "interpreter", "ocr-translate", "text-translate-speak", "ocr-speak", "speech-summary", "doc-ask", "photo-describe"] {
                open("pipeline:\(id)"); page("pipeline-\(id)", scrolls: 1)
            }
        }
    }

    /// Opens every card of the Sensors tab. Their names differ by language, so they are found by place.
    func testSensorPages() {
        each {
            launch(["--demo-sensors"])
            var opened: [String] = []
            for _ in 0..<12 {
                while let card = app.scrollViews.buttons.allElementsBoundByIndex.first(where: {
                    isOnScreen($0) && $0.frame.height > 60 && !opened.contains(cardName($0))
                }) {
                    opened.append(cardName(card))
                    card.tap()
                    let back = app.navigationBars.buttons["BackButton"].firstMatch
                    guard back.waitForExistence(timeout: 5) else { continue }
                    page("page-\(opened.count)", scrolls: 3)
                    back.tap()
                    _ = back.waitForNonExistence(timeout: 5)
                }
                app.swipeUp(velocity: .slow)
            }
            XCTAssertGreaterThan(opened.count, 15, language)
        }
    }

    private func cardName(_ card: XCUIElement) -> String {
        String(card.label.prefix { !",،、".contains($0) })
    }

    func testAR() {
        each {
            for n in 1...10 {
                launch(["--demo-sensors", "--ar", "\(n)"]); sleep(2); page("ar-\(n)", scrolls: 0)
            }
        }
    }

    func testShowOff() {
        each {
            let screens = (7...15).map { ("01", $0) } + [("03", 0), ("05", 1), ("05", 2), ("05", 4), ("06", 0), ("06", 1), ("04", 0)]
            for (sensor, variant) in screens {
                launch(["--demo-sensors", "--showoff", sensor, "\(variant)"]); sleep(2); page("show-\(sensor)-\(variant)", scrolls: 0)
            }
        }
    }

    // MARK: Steps

    private func each(_ body: () -> Void) {
        for code in (ProcessInfo.processInfo.environment["UITEST_LANGS"] ?? "").split(separator: " ") {
            language = String(code)
            texts = [:]
            body()
            let list = texts.sorted { ($0.value, $0.key) < ($1.value, $1.key) }.map { "\($0.value)\t\($0.key.replacingOccurrences(of: "\n", with: "\\n"))" }
            let file = folder.appendingPathComponent("texts-\(language)-\(name.filter(\.isLetter)).txt")
            try? list.joined(separator: "\n").write(to: file, atomically: true, encoding: .utf8)
        }
    }

    private func launch(_ arguments: [String]) {
        app.launchArguments = ["-hasCompletedPermissionFlow", "YES", "-hasSeenShowOffTutorial", "YES",
                               "-so.units.system", "0", "-appLanguage", language] + arguments
        app.launch()
    }

    private func open(_ tool: String, _ extra: String...) {
        launch(["--demo-sensors", "--toolbox", tool] + extra)
        _ = app.navigationBars.firstMatch.waitForExistence(timeout: 15)
        sleep(1)
    }

    /// One picture and one list of texts per section button.
    private func sections(_ name: String, scrolls: Int, each: Int) {
        page(name, scrolls: scrolls)
        let buttons = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'section.'"))
        for id in buttons.allElementsBoundByIndex.map(\.identifier).dropFirst() {
            let button = app.buttons[id].firstMatch
            for _ in 0..<8 where !isOnScreen(buttons.firstMatch, vertically: true) { app.swipeDown() }
            for _ in 0..<8 where !isOnScreen(button) {
                let visible = buttons.allElementsBoundByIndex.filter { isOnScreen($0) }
                if button.frame.midX < app.frame.midX { visible.first?.swipeRight() } else { visible.last?.swipeLeft() }
            }
            guard isOnScreen(button) else { XCTFail("\(name): \(id) can't be reached"); continue }
            button.tap()
            page("\(name)-\(id.dropFirst(8))", scrolls: each)
        }
    }

    /// The same for a picker, which is a menu where its segments don't fit.
    private func menu(_ name: String, count: Int) {
        for index in 0..<count {
            let segments = app.segmentedControls["sections"].firstMatch
            for _ in 0..<8 where !(isOnScreen(segments) || isOnScreen(app.buttons["sections"].firstMatch)) { app.swipeDown() }
            if segments.exists {
                segments.buttons.element(boundBy: index).tap()
            } else {
                app.buttons["sections"].firstMatch.tap()
                app.collectionViews.buttons.element(boundBy: index).tap()
            }
            page("\(name)-\(index)", scrolls: 2)
        }
    }

    /// `isHittable` fails the test for a button scrolled out of its bar.
    private func isOnScreen(_ element: XCUIElement, vertically: Bool = false) -> Bool {
        guard element.exists else { return false }
        let frame = element.frame, screen = app.frame
        let height = screen.minY + 100 < frame.midY && frame.midY < screen.maxY - 60
        return vertically ? height : height && screen.minX < frame.midX && frame.midX < screen.maxX && !frame.isEmpty
    }

    private func allowEverything() {
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        for _ in 0..<4 where springboard.alerts.firstMatch.exists {
            let alert = springboard.alerts.firstMatch
            let allow = alert.buttons["Allow While Using App"].exists ? alert.buttons["Allow While Using App"] : alert.buttons["Allow"]
            guard allow.exists else { return }
            allow.tap()
            sleep(1)
        }
    }

    private func page(_ name: String, scrolls: Int) {
        usleep(400_000)
        allowEverything()
        for step in 0...(UIDevice.current.userInterfaceIdiom == .pad ? (scrolls + 1) / 2 : scrolls) {
            if step > 0 {
                // From the lower part: the camera page keeps its picture above the list.
                app.coordinate(withNormalizedOffset: CGVector(dx: 0.96, dy: 0.9))
                    .press(forDuration: 0.02, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.96, dy: name.hasPrefix("camera") ? 0.62 : 0.2)))
                usleep(500_000)
            }
            if listsTexts, let tree = try? app.snapshot() { collect(tree, name) }
            let file = folder.appendingPathComponent("\(language)-\(name)-\(step).jpg")
            try? XCUIScreen.main.screenshot().image.jpegData(compressionQuality: 0.6)?.write(to: file)
        }
    }

    private func collect(_ element: XCUIElementSnapshot, _ page: String) {
        for text in [element.label, element.placeholderValue ?? "", element.value as? String ?? ""] where !text.isEmpty && texts[text] == nil {
            texts[text] = page
        }
        element.children.forEach { collect($0, page) }
    }
}
