import XCTest

/// Opens the Toolbox, the sensor pages and the Show-Off screens in the languages of `UITEST_LANGS`,
/// saves a picture of each and lists every text on them, to find what is still English
/// or no longer fits. Needs `UITEST_SHOTS`; does nothing in an ordinary run.
/// `UITEST_PICTURES_ONLY=1` is quicker and leaves the lists out. `UITEST_PAGES="2 9"` opens only these
/// cards of the Sensors tab, counted from the top.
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

    func testLightSign() {
        each {
            open("sign")
            for tab in ["text", "draw", "motion", "effects"] {
                app.buttons["sign.edit.\(tab)"].firstMatch.tap()
                if tab == "motion" { page("sign-motion", scrolls: 0); app.buttons["sign.motion.still"].firstMatch.tap() }
                page(tab == "motion" ? "sign-still" : "sign-\(tab)", scrolls: tab == "effects" ? 3 : tab == "text" ? 1 : 0)
            }
            app.buttons["sign.orientation"].firstMatch.tap()
            page("sign-orientation", scrolls: 0)
        }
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
            let all = ["stt", "tts", "ocr", "vision", "language", "translation", "pipeline", "llm", "sound", "models", "profiler", "capabilities"]
            for tool in ProcessInfo.processInfo.environment["UITEST_AI_TOOLS"]?.components(separatedBy: " ") ?? all {
                let back = app.navigationBars.buttons["BackButton"].firstMatch
                if back.exists { back.tap() }
                let row = app.buttons["ai.tool.\(tool)"].firstMatch
                for _ in 0..<4 where !isOnScreen(row) { app.swipeDown() }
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
            _ = app.navigationBars.firstMatch.waitForExistence(timeout: 15)
            var opened: [String] = []
            let only = ProcessInfo.processInfo.environment["UITEST_PAGES"]?.split(separator: " ").compactMap { Int($0) }
            for _ in 0..<12 {
                while let card = cards().first(where: { !opened.contains($0.name) }) {
                    opened.append(card.name)
                    print("card \(opened.count): \(card.name)")
                    if let only, !only.contains(opened.count) { continue }
                    app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: card.frame.midX, dy: card.frame.midY)).tap()
                    let back = app.navigationBars.buttons["BackButton"].firstMatch
                    guard back.waitForExistence(timeout: 5) else { XCTFail("\(language): \(card.name) did not open"); return }
                    page("page-\(opened.count)", scrolls: 3)
                    back.tap()
                    _ = back.waitForNonExistence(timeout: 5)
                }
                app.swipeUp(velocity: .slow)
            }
            XCTAssertGreaterThan(opened.count, 15, language)
        }
    }

    /// The sensor cards on the screen, from one look at it. The banners above them open other screens.
    private func cards() -> [(name: String, frame: CGRect)] {
        guard let tree = try? app.snapshot() else { return [] }
        let screen = tree.frame.insetBy(dx: 0, dy: 100)
        var found: [(name: String, frame: CGRect)] = []
        func look(_ element: XCUIElementSnapshot, inList: Bool) {
            let inList = inList || element.elementType == .scrollView
            if inList, element.elementType == .button, element.frame.height > 60, element.frame.width > 100,
               screen.contains(CGPoint(x: element.frame.midX, y: element.frame.midY)),
               !["dashboard.showoff", "dashboard.ar"].contains(element.identifier) {
                found.append((String(element.label.prefix { !",،、".contains($0) }), element.frame))
            }
            element.children.forEach { look($0, inList: inList) }
        }
        look(tree, inList: false)
        return found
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

    /// One picture and one list of texts per section button. The buttons are found in one reading of the
    /// screen per step: asking for each of them takes minutes on the network page.
    private func sections(_ name: String, scrolls: Int, each: Int) {
        let screen = app.frame
        let start = sectionButtons().first?.frame.midY ?? 0
        page(name, scrolls: scrolls)
        // The camera page keeps its picture above the list, so its buttons can be behind it.
        let camera = name.hasPrefix("camera")
        func row(_ frame: CGRect) -> Bool {
            camera ? frame.midY > start - 4 : screen.minY + 100 < frame.midY && frame.midY < screen.maxY - 60
        }
        let ids = sectionButtons().map(\.id)
        for id in ids.dropFirst() {
            var target: CGRect?
            let margin: CGFloat = id == ids.last ? 20 : 48 // the last one can't come further in
            for attempt in 0..<24 {
                let buttons = sectionButtons()
                guard let first = buttons.first, let (_, frame, bar) = buttons.first(where: { $0.id == id }) else { break }
                if !row(first.frame) {
                    if camera { drag(from: 0.62, to: 0.9) } else { app.swipeDown() }
                } else if bar.minX + margin < frame.midX, frame.midX < bar.maxX - margin {
                    target = frame
                    break
                } else {
                    let line = app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: bar.midX - screen.minX, dy: frame.midY - screen.minY))
                    // Bring the button to the middle, holding at the end so that the row doesn't run past it.
                    let way = min(max((bar.midX - frame.midX) / 2, -bar.width * 0.35), bar.width * 0.35)
                    // A shorter one now and then, or the row can swing past the button for ever.
                    let step = attempt % 3 == 2 ? way / 2 : way
                    line.withOffset(CGVector(dx: -step, dy: 0)).press(
                        forDuration: 0.02, thenDragTo: line.withOffset(CGVector(dx: step, dy: 0)),
                        withVelocity: .default, thenHoldForDuration: 0.1)
                }
            }
            guard let target else { XCTFail("\(name): \(id) can't be reached"); continue }
            app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: target.midX - screen.minX, dy: target.midY - screen.minY)).tap()
            page("\(name)-\(id.dropFirst(8))", scrolls: each)
        }
    }

    /// `bar` is the visible part of the row a button scrolls in; on an iPad that is only one column.
    private func sectionButtons() -> [(id: String, frame: CGRect, bar: CGRect)] {
        var found: [(id: String, frame: CGRect, bar: CGRect)] = []
        func look(_ element: XCUIElementSnapshot, bar: CGRect) {
            let bar = element.elementType == .scrollView ? element.frame.intersection(bar) : bar
            if element.identifier.hasPrefix("section."), !found.contains(where: { $0.id == element.identifier }) {
                found.append((element.identifier, element.frame, bar))
            }
            element.children.forEach { look($0, bar: bar) }
        }
        if let screen = try? app.snapshot() { look(screen, bar: screen.frame) }
        return found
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
                drag(from: 0.9, to: name.hasPrefix("camera") ? 0.62 : 0.2)
            }
            if listsTexts, let tree = try? app.snapshot() { collect(tree, name) }
            let file = folder.appendingPathComponent("\(language)-\(name)-\(step).jpg")
            try? XCUIScreen.main.screenshot().image.jpegData(compressionQuality: 0.6)?.write(to: file)
        }
    }

    /// Up or down along the edge. Slow, because a quick drag would skip a part.
    private func drag(from: Double, to: Double) {
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.96, dy: from))
            .press(forDuration: 0.02, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.96, dy: to)))
        usleep(300_000)
    }

    private func collect(_ element: XCUIElementSnapshot, _ page: String) {
        for text in [element.label, element.placeholderValue ?? "", element.value as? String ?? ""] where !text.isEmpty && texts[text] == nil {
            texts[text] = page
        }
        element.children.forEach { collect($0, page) }
    }
}
