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
        // `-so.units.system 0` starts every run in the metric system, whatever an
        // earlier test left stored by tapping through the unit systems.
        app.launchArguments = ["-hasCompletedPermissionFlow", "YES", "-hasSeenShowOffTutorial", "YES",
                               "-so.units.system", "0"] + extra
        addUIInterruptionMonitor(withDescription: "system alert") { alert in
            for label in ["Allow While Using App", "Allow", "OK", "Continue"] where alert.buttons[label].firstMatch.exists {
                alert.buttons[label].firstMatch.tap(); return true
            }
            return false
        }
        app.launch()
    }

    private func shot(_ name: String) {
        #if !targetEnvironment(simulator)
        // A device cannot write to the Mac. Export these with `xcresulttool export attachments`.
        let picture = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        picture.name = name
        picture.lifetime = .keepAlways
        add(picture)
        #endif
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

    /// Scrolls until the whole element is above the home indicator. `isHittable` is already true for a
    /// thin strip at the bottom edge, where a tap goes to the system instead of the app.
    private func liftAboveBottomEdge(_ element: XCUIElement) {
        for _ in 0..<5 where element.frame.maxY > app.frame.maxY - 44 {
            drag(from: CGVector(dx: 0.5, dy: 0.92), to: CGVector(dx: 0.5, dy: 0.78))
        }
    }

    /// Taps the middle of a control that lies over a map. In landscape XCTest reports every such control
    /// as not hittable, on all map screens, although taps and VoiceOver reach it. Check what the tap did.
    private func tapOverMap(_ element: XCUIElement) {
        element.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
    }

    // MARK: Destinations, GPS and LED signs

    /// Requires a working connection to Apple Maps.
    func testPlaceSearch() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["GPS_SEARCH"] == "1")
        launch(["--showoff", "01", "12", "-appLanguage", "en"])
        let open = app.buttons["target.open"].firstMatch
        guard open.waitForExistence(timeout: 15) else { return XCTFail("Destination missing") }
        open.tap()
        let query = app.textFields["target.query"].firstMatch
        guard query.waitForExistence(timeout: 10) else { return XCTFail("Search missing") }
        query.tap()
        query.typeText("Lumphini Park Bangkok")
        let submit = app.buttons["target.search"].firstMatch
        XCTAssertTrue(submit.wait(for: \.isHittable, toEqual: true, timeout: 5))
        submit.tap()
        let result = app.buttons["target.result"].firstMatch
        guard result.waitForExistence(timeout: 20) else {
            shot("search-response")
            return XCTFail("Apple Maps place search has no results")
        }
        shot("place-results")
        result.tap()
        app.buttons["target.confirm"].firstMatch.tap()
        guard app.buttons["gps.clearDestination"].waitForExistence(timeout: 7) else {
            return XCTFail("Destination missing after choosing a place")
        }
        app.buttons["gps.targetOverview"].firstMatch.tap()
        let follow = app.buttons["gps.follow"].firstMatch
        XCTAssertEqual(follow.value as? String, "Explore")
        // Give MapKit time to render the tiles for the wider camera.
        sleep(2)
        shot("car-overview")
    }

    func testDestinationOnMapAndAR() {
        defer { XCUIDevice.shared.orientation = .portrait }
        launch(["--showoff", "01", "6", "-appLanguage", "en"])
        let open = app.buttons["target.open"].firstMatch
        guard open.waitForExistence(timeout: 16) else { return XCTFail("Map destination missing") }
        open.tap()
        let mecca = app.buttons["target.mecca"].firstMatch
        guard mecca.waitForExistence(timeout: 8) else { return XCTFail("Mecca preset missing") }
        mecca.tap()
        let set = app.buttons["target.confirm"].firstMatch
        XCTAssertTrue(set.waitForExistence(timeout: 6))
        set.tap()
        let target = app.descendants(matching: .any)["target.guidance"].firstMatch
        guard target.waitForExistence(timeout: 8) else { return XCTFail("Map guidance missing") }
        shot("map-guidance")
        XCUIDevice.shared.orientation = .landscapeLeft
        let wide = NSPredicate { _, _ in self.app.frame.width > self.app.frame.height }
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: wide, object: nil)], timeout: 8), .completed)
        // MapKit can mask the overlay in an iPad accessibility hit test.
        // Exercise the physical tap point and assert that the picker responds.
        let frame = open.frame
        XCTAssertTrue(app.frame.contains(frame))
        XCTAssertGreaterThanOrEqual(frame.width, 44)
        XCTAssertGreaterThanOrEqual(frame.height, 44)
        shot("map-guidance-wide")
        app.coordinate(withNormalizedOffset: .zero)
            .withOffset(.init(dx: frame.midX - app.frame.minX, dy: frame.midY - app.frame.minY)).tap()
        XCTAssertTrue(mecca.waitForExistence(timeout: 6))
        shot("target-wide")
        let clear = app.buttons["target.clear"].firstMatch
        clear.tap()
        XCTAssertTrue(clear.waitForNonExistence(timeout: 6))
        XCTAssertFalse(target.exists)
        launch(["--ar", "1", "-appLanguage", "en"])
        guard open.waitForExistence(timeout: 15) else { return XCTFail("AR destination missing") }
        open.tap()
        guard mecca.waitForExistence(timeout: 8) else { return XCTFail("AR destination picker missing") }
        mecca.tap()
        set.tap()
        XCTAssertTrue(target.waitForExistence(timeout: 6))
        shot("ar-guidance")
    }

    func testThaiSignAndFont() {
        launch(["--toolbox", "sign", "-appLanguage", "th"])
        let text = app.textFields["sign.text"].firstMatch
        guard text.waitForExistence(timeout: 15) else { return XCTFail("Sign editor missing") }
        if app.buttons["sign.clearText"].firstMatch.exists { app.buttons["sign.clearText"].firstMatch.tap() }
        text.tap()
        text.typeText("ป้ายไฟ\n")
        let font = app.buttons["sign.font.Thonburi-Bold"].firstMatch
        guard font.waitForExistence(timeout: 8) else { return XCTFail("Thai font missing") }
        font.tap()
        XCTAssertTrue(font.isSelected)
        app.buttons["sign.edit.effects"].firstMatch.tap()
        app.buttons["sign.effect.fire"].firstMatch.tap()
        shot("thai-fire")
        app.buttons["sign.edit.motion"].firstMatch.tap()
        app.buttons["sign.motion.still"].firstMatch.tap()
        app.buttons["sign.fullscreen"].firstMatch.tap()
        let player = app.buttons["sign.player"].firstMatch
        XCTAssertTrue(player.waitForExistence(timeout: 8))
        XCTAssertEqual(player.value as? String, "ป้ายไฟ")
        shot("thai-player")
    }

    func testCustomDestinationAndMapLayers() {
        launch(["--showoff", "02", "2", "-appLanguage", "en"])
        let destination = app.buttons["target.open"].firstMatch
        guard destination.waitForExistence(timeout: 18) else { return XCTFail("Bearing target control missing") }
        shot("bearing")
        destination.tap()
        let query = app.textFields["target.query"].firstMatch
        guard query.waitForExistence(timeout: 10) else { return XCTFail("Missing destination search") }
        query.tap()
        query.typeText("13.7563, 100.5018")
        let submit = app.buttons["target.search"].firstMatch
        XCTAssertTrue(submit.wait(for: \.isHittable, toEqual: true, timeout: 5))
        submit.tap()
        let save = app.buttons["target.save"].firstMatch
        guard save.waitForExistence(timeout: 8) else { shot("coordinate-search"); return XCTFail("Coordinate preview missing") }
        shot("choose-destination")
        save.tap()
        app.buttons["target.confirm"].firstMatch.tap()
        let expected = NSPredicate(format: "value CONTAINS '13.7563'")
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: expected, object: destination)], timeout: 9), .completed)
        shot("bearing-custom")
        app.buttons["showoff.rail.previous"].firstMatch.tap()
        let title = app.buttons["showoff.title"].firstMatch
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", "01"), object: title)], timeout: 8), .completed)
        XCTAssertTrue((app.buttons["target.open"].firstMatch.value as? String)?.contains("13.7563") == true)
        shot("gps-shared")
        app.buttons["target.open"].firstMatch.tap()
        let clear = app.buttons["target.clear"].firstMatch
        XCTAssertTrue(clear.waitForExistence(timeout: 7))
        clear.tap()
        XCTAssertTrue(clear.waitForNonExistence(timeout: 6))
        launch(["--showoff", "01", "12", "-appLanguage", "en"])
        let layers = app.buttons["navigation.layers"].firstMatch
        XCTAssertTrue(layers.waitForExistence(timeout: 12))
        layers.tap()
        let satellite = app.buttons["Satellite"].firstMatch
        guard satellite.waitForExistence(timeout: 5) else { return XCTFail("Satellite option missing") }
        satellite.tap()
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", "Satellite"), object: layers)], timeout: 8), .completed)
        shot("car-satellite")
        layers.tap()
        app.buttons["Standard"].firstMatch.tap()
    }

    /// Rebuilding an open menu on every sensor reading used to dim it and ignore taps.
    /// The simulator has no motion sensors, so there `--demo-sensors` stands in for them.
    func testMenusWorkWhileSensorsUpdate() {
        launch(["--showoff", "01", "12", "--demo-sensors", "-appLanguage", "en"])
        let layers = app.buttons["navigation.layers"].firstMatch
        XCTAssertTrue(layers.waitForExistence(timeout: 12))
        for style in ["Satellite", "Standard"] {
            layers.tap()
            let option = app.buttons[style].firstMatch
            XCTAssertTrue(option.wait(for: \.isHittable, toEqual: true, timeout: 6), "\(style) can be tapped")
            shot("live-menu-\(style)")
            option.tap()
            let chosen = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", style), object: layers)
            XCTAssertEqual(XCTWaiter.wait(for: [chosen], timeout: 8), .completed, "\(style) was chosen")
        }

        launch(["--demo-sensors", "-appLanguage", "en"])
        let solar = app.buttons["solar.open"].firstMatch
        XCTAssertTrue(solar.waitForExistence(timeout: 12))
        solar.tap()
        let thrust = app.descendants(matching: .any)["solar.thrust"].firstMatch
        XCTAssertTrue(thrust.waitForExistence(timeout: 15))
        thrust.press(forDuration: 0.8)
        let target = app.buttons["solar.target"].firstMatch
        target.tap()
        app.buttons["Saturn"].firstMatch.tap()
        XCTAssertTrue(target.wait(for: \.label, toEqual: "Saturn", timeout: 6), "a planet can be chosen while flying")
        app.buttons["Close flight"].firstMatch.tap()

        func open(_ name: String) {
            let card = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", name + ",")).firstMatch
            for _ in 0..<4 where !card.exists || !card.isHittable { app.swipeUp(velocity: .slow) }
            card.tap()
        }
        open("Accelerometer")
        let row = app.staticTexts["Y-Axis"].firstMatch
        for _ in 0..<4 where !row.exists || !row.isHittable { app.swipeUp(velocity: .slow) }
        row.press(forDuration: 1.2)
        let copy = app.buttons["Copy value"].firstMatch
        XCTAssertTrue(copy.waitForExistence(timeout: 5))
        shot("live-row-menu")
        copy.tap()
        // The "Copied" message is gone before a query finds it; a menu that ignores the tap stays open.
        XCTAssertTrue(copy.waitForNonExistence(timeout: 5), "a live reading can be copied")
        app.navigationBars.buttons["BackButton"].firstMatch.tap()

        open("Device Motion")
        let picker = app.buttons.matching(NSPredicate(format: "label CONTAINS 'ZVertical' OR value CONTAINS 'ZVertical'")).firstMatch
        for _ in 0..<6 where !picker.exists || !picker.isHittable { app.swipeUp(velocity: .slow) }
        shot("live-picker-closed")
        #if !targetEnvironment(simulator)   // the simulator reports no reference frames
        XCTAssertTrue(picker.exists)
        picker.tap()
        let frame = app.buttons["xArbitraryCorrectedZVertical"].firstMatch
        XCTAssertTrue(frame.wait(for: \.isHittable, toEqual: true, timeout: 6))
        shot("live-picker")
        frame.tap()
        XCTAssertTrue(frame.waitForNonExistence(timeout: 6) || picker.label.contains("Corrected"), "the picker closes after a choice")
        shot("live-picker-chosen")
        #endif
    }

    func testActivityInstruments() {
        launch(["--showoff", "01", "7", "-appLanguage", "en"])
        for (offset, id) in ["walk","hike","bicycle","run","motorcycle","car","train","aircraft","boat"].enumerated() {
            if offset > 0 {
                let pill = app.buttons["showoff.pill.\(offset + 7)"].firstMatch
                guard pill.waitForExistence(timeout: 8) else { return XCTFail("Missing pill " + id) }
                pill.tap()
            }
            let cockpit = app.descendants(matching: .any)["gps.cockpit." + id].firstMatch
            guard cockpit.waitForExistence(timeout: 15) else { return XCTFail("Missing cockpit " + id) }
            XCTAssertTrue(app.buttons["target.open"].firstMatch.isHittable)
            XCTAssertTrue(app.buttons["navigation.layers"].firstMatch.isHittable)
            shot("cockpit-" + id)
        }
    }

    /// The playback controls now follow the system UI. Measure the actual
    /// stationary word in the center of the Metal output, excluding the toolbar.
    private func assertPlayerLandscape(_ expected: Bool, file: StaticString = #filePath, line: UInt = #line) {
        guard let image = XCUIScreen.main.screenshot().image.cgImage else {
            return XCTFail("No player screenshot", file: file, line: line)
        }
        let w = 200, h = 200 * image.height / image.width
        guard let context = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
                                      space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue),
              let pixels = context.data?.assumingMemoryBound(to: UInt8.self) else {
            return XCTFail("No pixel buffer", file: file, line: line)
        }
        context.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        var ink = CGRect.null
        for y in h/5..<(h - h/5) {
            for x in w/5..<(w - w/5) where pixels[y * w + x] > 55 {
                ink = ink.union(CGRect(x: x, y: y, width: 1, height: 1))
            }
        }
        XCTAssertFalse(ink.isEmpty, "Word missing", file: file, line: line)
        let landscape = (ink.width > ink.height) == (w > h)
        XCTAssertEqual(landscape, expected, "Word \(ink) inside \(w) × \(h)", file: file, line: line)
    }

    func testIPadSignEditorAndPlayerStayAligned() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad)
        XCUIDevice.shared.orientation = .portrait
        defer { XCUIDevice.shared.orientation = .portrait }
        launch(["--toolbox", "sign", "-appLanguage", "en"])
        let preview = app.descendants(matching: .any)["sign.preview"].firstMatch
        let field = app.textFields["sign.text"].firstMatch
        let menu = app.buttons["sign.orientation"].firstMatch
        let full = app.buttons["sign.fullscreen"].firstMatch
        let done = app.buttons["sign.done"].firstMatch
        guard field.waitForExistence(timeout: 15) else { return XCTFail("Editor did not open") }

        func checkEditor(_ name: String) {
            let window = app.windows.firstMatch.frame
            let text = app.buttons["sign.edit.text"].firstMatch.frame
            let motion = app.buttons["sign.edit.motion"].firstMatch.frame
            let image = preview.frame
            let input = field.frame
            shot(name)
            XCTAssertLessThan(text.midX, motion.midX, name)
            XCTAssertEqual(text.midY, motion.midY, accuracy: 2, name)
            XCTAssertGreaterThan(input.width, input.height, name)
            XCTAssertTrue(field.isHittable, name)
            XCTAssertTrue(full.isHittable, name)
            if window.width > window.height {
                XCTAssertLessThan(image.maxX, input.minX, name)
            } else {
                XCTAssertLessThan(image.maxY, input.minY, name)
                XCTAssertEqual(image.midX, window.midX, accuracy: 10, name)
            }
        }

        func setSign(_ mode: String) {
            menu.tap()
            app.buttons["sign.orientation." + mode].firstMatch.tap()
            Thread.sleep(forTimeInterval: 0.7)
        }
        func checkPlayer(_ name: String) {
            let leading = app.buttons["sign.playerPlayback"].firstMatch.frame
            let trailing = done.frame
            shot(name)
            XCTAssertLessThan(leading.midX, trailing.midX, name)
            XCTAssertEqual(leading.midY, trailing.midY, accuracy: 2, name)
            XCTAssertTrue(done.isHittable, name)
        }

        checkEditor("pad-portrait")
        field.tap()
        Thread.sleep(forTimeInterval: 0.8)
        checkEditor("pad-portrait-keyboard")
        field.typeText("\n")
        setSign("landscape")
        checkEditor("pad-forced-landscape")
        full.tap()
        let player = app.buttons["sign.player"].firstMatch
        guard player.waitForExistence(timeout: 8) else { return XCTFail("Player missing") }
        if !done.exists { player.tap() }
        checkPlayer("pad-player-landscape")
        XCUIDevice.shared.orientation = .landscapeLeft
        Thread.sleep(forTimeInterval: 1)
        checkPlayer("pad-turned-left")
        setSign("portrait")
        checkPlayer("pad-player-portrait")
        done.tap()
        XCTAssertTrue(field.waitForExistence(timeout: 6))
        checkEditor("pad-forced-portrait")
        setSign("auto")
        checkEditor("pad-landscape")
        field.tap()
        Thread.sleep(forTimeInterval: 0.8)
        checkEditor("pad-landscape-keyboard")
        field.typeText("\n")
        XCUIDevice.shared.orientation = .landscapeRight
        Thread.sleep(forTimeInterval: 0.8)
        checkEditor("pad-turned-right")
        XCUIDevice.shared.orientation = .portrait
        Thread.sleep(forTimeInterval: 0.8)
        checkEditor("pad-restored")
    }

    func testSignOrientation() {
        XCUIDevice.shared.orientation = .portrait
        defer { XCUIDevice.shared.orientation = .portrait }
        launch(["--toolbox", "sign", "-appLanguage", "en"])
        let menu = app.buttons["sign.orientation"].firstMatch
        let fullscreen = app.buttons["sign.fullscreen"].firstMatch
        guard menu.waitForExistence(timeout: 15) else { return XCTFail("Rotation menu missing") }
        func choose(_ id: String, _ title: String) {
            menu.tap()
            let choice = app.buttons["sign.orientation." + id].firstMatch
            if choice.waitForExistence(timeout: 2) { choice.tap() }
            else { app.buttons[title].firstMatch.tap() }
            XCTAssertTrue(menu.waitForExistence(timeout: 4))
            XCTAssertEqual(menu.value as? String, title)
            // A size-restricted scene can rotate only the content.
            Thread.sleep(forTimeInterval: 0.65)
        }
        app.buttons["sign.edit.draw"].firstMatch.tap()
        let clearInk = app.buttons["sign.clearDrawing"].firstMatch
        if clearInk.isEnabled { clearInk.tap() }
        app.buttons["sign.edit.text"].firstMatch.tap()
        let clear = app.buttons["sign.clearText"].firstMatch
        if clear.exists { clear.tap() }
        let field = app.textFields["sign.text"].firstMatch
        field.tap()
        field.typeText("GLOW\n")
        app.buttons["sign.edit.effects"].firstMatch.tap()
        app.buttons["sign.effect.neon"].firstMatch.tap()
        app.buttons["sign.edit.motion"].firstMatch.tap()
        app.buttons["sign.motion.still"].firstMatch.tap()
        shot("orientation-start")
        choose("landscape", "Landscape")
        shot("orientation-landscape")
        XCTAssertTrue(fullscreen.isHittable)
        XCTAssertTrue(app.buttons["sign.edit.draw"].firstMatch.isHittable)
        fullscreen.tap()
        let player = app.buttons["sign.player"].firstMatch
        guard player.waitForExistence(timeout: 7) else { return XCTFail("Sign player missing") }
        if !app.buttons["sign.done"].firstMatch.exists { player.tap() }
        XCTAssertEqual(menu.value as? String, "Landscape")
        assertPlayerLandscape(true)
        shot("orientation-player-wide")
        choose("portrait", "Portrait")
        assertPlayerLandscape(false)
        shot("orientation-player-tall")
        choose("lock", "Lock current orientation")
        XCUIDevice.shared.orientation = .landscapeRight
        Thread.sleep(forTimeInterval: 1)
        XCTAssertEqual(menu.value as? String, "Lock current orientation")
        XCTAssertTrue(app.buttons["sign.done"].firstMatch.isHittable)
        assertPlayerLandscape(false)
        shot("orientation-locked")
        if UIDevice.current.userInterfaceIdiom == .pad {
            for (side, name) in [(UIDeviceOrientation.landscapeLeft, "opposite"), (.portraitUpsideDown, "inverted")] {
                XCUIDevice.shared.orientation = side
                Thread.sleep(forTimeInterval: 1)
                assertPlayerLandscape(false)
                XCTAssertTrue(app.buttons["sign.done"].firstMatch.isHittable)
                shot("orientation-locked-" + name)
            }
        }
        app.buttons["sign.done"].firstMatch.tap()
        XCTAssertTrue(fullscreen.waitForExistence(timeout: 6))
        XCTAssertEqual(menu.value as? String, "Lock current orientation")
        choose("auto", "Auto rotate")
        XCTAssertTrue(fullscreen.isHittable)
        shot("orientation-auto")
    }

    func testSignRotationStaysInToolboxSession() {
        XCUIDevice.shared.orientation = .portrait
        launch(["--toolbox", "hub", "-appLanguage", "en"])
        let sign = app.buttons["toolbox.row.sign"].firstMatch
        guard sign.waitForExistence(timeout: 12) else { return XCTFail("Sign row missing") }
        sign.tap()
        let menu = app.buttons["sign.orientation"].firstMatch
        guard menu.waitForExistence(timeout: 8) else { return XCTFail("Editor menu missing") }
        menu.tap()
        app.buttons["sign.orientation.landscape"].firstMatch.tap()
        Thread.sleep(forTimeInterval: 0.8)
        XCTAssertEqual(menu.value as? String, "Landscape")
        shot("sign-from-hub-wide")
        let back = app.buttons["Back"].firstMatch
        if back.exists && back.isHittable { back.tap() }
        else { app.navigationBars.buttons.element(boundBy: 0).tap() }
        guard sign.waitForExistence(timeout: 8) else { return XCTFail("Couldn't leave the rotated sign") }
        XCTAssertFalse(menu.exists)
        sign.tap()
        XCTAssertTrue(menu.waitForExistence(timeout: 6))
        XCTAssertEqual(menu.value as? String, "Auto rotate")
        shot("sign-new-session")
    }

    func testSignTrails() {
        launch(["--toolbox", "sign", "-appLanguage", "en"])
        let draw = app.buttons["sign.edit.draw"].firstMatch
        guard draw.waitForExistence(timeout: 15) else { return XCTFail("Sign editor missing") }
        draw.tap()
        let canvas = app.descendants(matching: .any)["sign.canvas"].firstMatch
        guard canvas.waitForExistence(timeout: 6) else { return XCTFail("Missing drawing board") }
        if app.buttons["sign.clearDrawing"].firstMatch.isEnabled { app.buttons["sign.clearDrawing"].firstMatch.tap() }
        let start = canvas.coordinate(withNormalizedOffset: .init(dx: 0.15, dy: 0.75))
        start.press(forDuration: 0.12, thenDragTo: canvas.coordinate(withNormalizedOffset: .init(dx: 0.83, dy: 0.25)))
        for id in ["neonTrail", "starTrail"] {
            let trail = app.buttons["sign.trail." + id].firstMatch
            XCTAssertTrue(trail.waitForExistence(timeout: 4))
            trail.tap()
            XCTAssertTrue(trail.isSelected)
            shot("sign-" + id)
        }
        for id in ["trailSpeed", "trailLength"] {
            let slider = app.sliders["sign." + id].firstMatch
            guard slider.waitForExistence(timeout: 4) else { return XCTFail("Missing " + id) }
            slider.adjust(toNormalizedSliderPosition: 0.6)
        }
        shot("sign-trail-controls")
        app.buttons["sign.fullscreen"].firstMatch.tap()
        XCTAssertTrue(app.buttons["sign.player"].firstMatch.waitForExistence(timeout: 7))
        shot("sign-trail-player")
    }

    func testSignEditorAndPlayer() {
        launch(["--toolbox", "sign", "-appLanguage", "en"])
        let editor = app.textFields["sign.text"].firstMatch
        guard editor.waitForExistence(timeout: 15) else { return XCTFail("Sign did not open") }
        if app.buttons["sign.clearText"].firstMatch.exists { app.buttons["sign.clearText"].firstMatch.tap() }
        editor.tap()
        editor.typeText("GLOW\n")
        shot("sign-text")
        app.buttons["sign.edit.draw"].firstMatch.tap()
        let art = app.descendants(matching: .any)["sign.canvas"].firstMatch
        guard art.waitForExistence(timeout: 6) else { return XCTFail("Drawing board missing") }
        let start = art.coordinate(withNormalizedOffset: .init(dx: 0.18, dy: 0.76))
        let end = art.coordinate(withNormalizedOffset: .init(dx: 0.75, dy: 0.24))
        start.press(forDuration: 0.12, thenDragTo: end)
        let undo = app.buttons["sign.undo"].firstMatch
        XCTAssertTrue(undo.isEnabled)
        shot("sign-draw")
        undo.tap()
        XCTAssertTrue(app.buttons["sign.redo"].firstMatch.isEnabled)
        app.buttons["sign.edit.effects"].firstMatch.tap()
        for id in ["neon","led","fire","snow","water","rainbow","chrome","orbit"] {
            let button = app.buttons["sign.effect." + id].firstMatch
            guard button.waitForExistence(timeout: 5) else { return XCTFail("Missing effect " + id) }
            if !button.isHittable { app.swipeUp() }
            button.tap()
            shot("effect-" + id)
        }
        app.buttons["sign.edit.motion"].firstMatch.tap()
        app.buttons["sign.motion.right"].firstMatch.tap()
        shot("sign-motion")
        app.buttons["sign.fullscreen"].firstMatch.tap()
        let player = app.buttons["sign.player"].firstMatch
        guard player.waitForExistence(timeout: 7) else { return XCTFail("Sign player missing") }
        shot("sign-player")
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        let scene = app.windows.firstMatch
        let wide = NSPredicate { _, _ in scene.frame.width > scene.frame.height }
        let turned = XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: wide, object: nil)], timeout: 5)
        if turned != .completed {
            // Some Duo simulator postures report a device turn without resizing
            // the scene. Record it separately and exercise the explicit control.
            shot("sign-auto-constrained")
            XCTAssertTrue(XCUIDevice.shared.orientation.isLandscape)
            if !app.buttons["sign.done"].firstMatch.exists { player.tap() }
            app.buttons["sign.orientation"].firstMatch.tap()
            app.buttons["sign.orientation.landscape"].firstMatch.tap()
            Thread.sleep(forTimeInterval: 0.8)
        }
        shot("sign-wide")
        if !app.buttons["sign.done"].firstMatch.exists { player.tap() }
        XCTAssertTrue(scene.frame.width > scene.frame.height ||
                      app.buttons["sign.orientation"].firstMatch.value as? String == "Landscape")
        app.buttons["sign.playerPlayback"].firstMatch.tap()
        shot("sign-paused")
        app.buttons["sign.done"].firstMatch.tap()
        XCTAssertTrue(app.buttons["sign.edit.text"].firstMatch.waitForExistence(timeout: 6))
        shot("sign-editor-wide")
    }

    // MARK: Toolbox

    func testToolsTabOpensEveryTool() throws {
        // iPadOS shows the same five tabs in a top bar that XCUITest does not expose
        // as a tab bar; this flow is asserted on iPhone.
        try XCTSkipIf(UIDevice.current.userInterfaceIdiom == .pad)
        launch()
        let bar = app.tabBars.firstMatch
        XCTAssertTrue(bar.waitForExistence(timeout: 15))
        XCTAssertEqual(bar.buttons.count, 5, "five direct tabs, no More overflow")
        bar.buttons.element(boundBy: 1).tap()
        for id in ["sign", "network", "bluetooth", "nfc", "camera", "ai"] {
            let row = app.buttons["toolbox.row.\(id)"]
            XCTAssertTrue(row.waitForExistence(timeout: 5), "row \(id)")
            row.tap()
            _ = row.waitForNonExistence(timeout: 5)
            sleep(1)
            // The broken state was an untitled page with a warning triangle.
            let title = app.navigationBars.element(boundBy: 0).identifier
            XCTAssertFalse(title.isEmpty, "tool page \(id) has no title (blank destination)")
            XCTAssertNotEqual(title, "Toolbox", "tool page \(id) did not open")
            XCTAssertFalse(bar.isHittable, "tab bar is hidden inside a tool")
            shot("toolbox_\(id)")
            app.navigationBars.buttons.element(boundBy: 0).tap()
            XCTAssertTrue(app.buttons["toolbox.row.network"].waitForExistence(timeout: 5))
            XCTAssertTrue(bar.isHittable, "tab bar returns after leaving a tool")
        }
        XCTAssertTrue(app.buttons["toolbox.row.network"].waitForExistence(timeout: 5))
    }

    /// A tool left open in the Toolbox tab must not stay in the old language.
    func testToolboxFollowsALanguageChange() throws {
        try XCTSkipIf(UIDevice.current.userInterfaceIdiom == .pad, "the tab bar isn't exposed on iPad")
        launch()
        let bar = app.tabBars.firstMatch
        XCTAssertTrue(bar.waitForExistence(timeout: 15))
        func choose(_ language: String) {
            bar.buttons.element(boundBy: 0).tap()
            let gear = app.navigationBars.buttons.matching(NSPredicate(format: "identifier == 'gear' OR label == 'gear' OR label == 'Settings'")).firstMatch
            XCTAssertTrue(gear.waitForExistence(timeout: 5))
            gear.tap()
            let row = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", language)).firstMatch
            for _ in 0..<5 where !(row.exists && row.isHittable) { app.swipeUp() }
            row.tap()
            app.swipeDown(velocity: .fast)
            app.swipeDown(velocity: .fast)
            XCTAssertTrue(bar.waitForExistence(timeout: 5))
        }
        bar.buttons.element(boundBy: 1).tap()
        let row = app.buttons["toolbox.row.network"]
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        let english = row.label
        row.tap()
        _ = row.waitForNonExistence(timeout: 5)
        app.navigationBars.buttons.element(boundBy: 0).tap()
        choose("Deutsch")
        bar.buttons.element(boundBy: 1).tap()
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        XCTAssertNotEqual(row.label, english)
        shot("toolbox_after_language_change")
        choose("English")
        bar.buttons.element(boundBy: 1).tap()
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        XCTAssertEqual(row.label, english)
    }

    /// `UITEST_LANGS="de ar"` runs it in other languages; `UITEST_LOOKUP=1` also asks Apple for the place.
    func testPlaceButtonFitsAndProximityNeedsItsSensor() throws {
        let env = ProcessInfo.processInfo.environment
        for language in (env["UITEST_LANGS"] ?? "en").split(separator: " ").map(String.init) {
            launch(["-appLanguage", language])
            // At the page margin: a swipe that starts on the map card moves the map.
            func scroll(to item: XCUIElement) {
                for _ in 0..<8 where !item.exists || !item.isHittable {
                    drag(from: CGVector(dx: 0.015, dy: 0.8), to: CGVector(dx: 0.015, dy: 0.35))
                }
            }
            func open(_ id: String) -> Bool {
                let card = app.buttons[id].firstMatch
                scroll(to: card)
                guard card.waitForExistence(timeout: 5), card.isHittable else { XCTFail("\(language): no \(id)"); return false }
                card.tap()
                return app.navigationBars.buttons["BackButton"].firstMatch.waitForExistence(timeout: 8)
            }
            guard open("dashboard.gps") else { continue }
            let place = app.buttons["location.lookUpPlace"].firstMatch
            scroll(to: place)
            guard place.waitForExistence(timeout: 5) else { XCTFail("\(language): no place button"); continue }
            XCTAssertLessThan(place.frame.height, 44, "\(language): “\(place.label)” wraps")
            shot("place-\(language)")
            if env["UITEST_LOOKUP"] == "1", place.isEnabled {
                let before = place.label
                place.tap()
                let changed = NSPredicate { _, _ in place.exists && place.label != before && place.isEnabled }
                if XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: changed, object: nil)], timeout: 8) == .completed {
                    XCTAssertLessThan(place.frame.height, 44, "\(language): “\(place.label)” wraps")
                    shot("place-\(language)-done")
                }
            }
            app.navigationBars.buttons["BackButton"].firstMatch.tap()
            guard open("dashboard.proximity") else { continue }
            sleep(1)
            shot("proximity-\(language)")
            #if targetEnvironment(simulator)
            // Simulators, like iPads, have no proximity sensor.
            guard language == "en" else { continue }
            XCTAssertTrue(app.staticTexts["No Proximity Sensor"].exists)
            XCTAssertFalse(app.staticTexts["No Object Nearby"].exists)
            #endif
        }
    }

    /// The iPhone walks above rely on the tab bar. This opens the same pages on an iPad:
    /// every sensor page, every tab, the System sections and every tool.
    func testEveryPageOpensOnIPad() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad)
        launch(["-appLanguage", "en"])
        for name in ["Accelerometer", "Gyroscope", "Magnetometer", "Device Motion", "Pedometer", "Altimeter", "Activity",
                     "GPS Location", "Compass Heading", "Barometer", "Proximity", "Screen Brightness", "Battery", "Processor",
                     "Memory", "Storage", "Thermal State", "Bluetooth", "Network", "Camera", "Torch"] {
            let card = app.buttons.matching(NSPredicate(format: "label == %@ OR label BEGINSWITH %@", name, name + ",")).firstMatch
            for _ in 0..<6 where !card.exists || !card.isHittable { app.swipeUp(velocity: .slow) }
            guard card.waitForExistence(timeout: 5), card.isHittable else { XCTFail("no card for \(name)"); continue }
            card.tap()
            let back = app.navigationBars.buttons["BackButton"].firstMatch
            guard back.waitForExistence(timeout: 8) else { shot("page-\(name)"); XCTFail("\(name) did not open"); continue }
            sleep(1); shot("page-\(name)")
            app.swipeUp(); shot("page-\(name)-below")
            back.tap()
            _ = back.waitForNonExistence(timeout: 5)
        }
        for tab in ["Toolbox", "System", "Health", "Logger"] {
            let button = app.buttons[tab].firstMatch
            guard button.waitForExistence(timeout: 5) else { XCTFail("no tab \(tab)"); continue }
            button.tap(); sleep(2)
            XCTAssertEqual(app.navigationBars.count, 1, "\(tab) must show one navigation bar")
            shot("tab-\(tab)")
            let sections = app.segmentedControls["system.sections"].firstMatch
            guard tab == "System", sections.waitForExistence(timeout: 5) else { continue }
            for i in 0..<sections.buttons.count {
                sections.buttons.element(boundBy: i).tap(); sleep(1); shot("system-\(i)")
                app.swipeUp(); shot("system-\(i)-below"); app.swipeDown(velocity: .fast)
            }
        }
        for id in ["network", "bluetooth", "nfc", "camera", "ai", "pipelines"] {
            launch(["--toolbox", id, "-appLanguage", "en"])
            XCTAssertTrue(app.navigationBars.firstMatch.waitForExistence(timeout: 10), id)
            sleep(2); shot("tool-\(id)")
            app.swipeUp(); shot("tool-\(id)-below")
        }
    }

    func testEveryTabHasExactlyOneNavigationBar() throws {
        // iPadOS shows the same five tabs in a top bar that XCUITest does not expose
        // as a tab bar; this flow is asserted on iPhone.
        try XCTSkipIf(UIDevice.current.userInterfaceIdiom == .pad)
        launch()
        let bar = app.tabBars.firstMatch
        XCTAssertTrue(bar.waitForExistence(timeout: 15))
        for i in 0..<bar.buttons.count {
            bar.buttons.element(boundBy: i).tap()
            sleep(2)
            XCTAssertEqual(app.navigationBars.count, 1, "tab \(i) must show one navigation bar")
            shot("tab_\(i)")
        }
        // System tab: Device · Environment · Diagnostics switcher.
        bar.buttons.element(boundBy: 2).tap()
        let sections = app.segmentedControls["system.sections"].firstMatch
        XCTAssertTrue(sections.waitForExistence(timeout: 5))
        for j in 0..<3 {
            sections.buttons.element(boundBy: j).tap()
            sleep(1)
            XCTAssertEqual(app.navigationBars.count, 1)
            XCTAssertTrue(app.segmentedControls["system.sections"].firstMatch.exists)
            shot("system_\(j)")
        }
        app.segmentedControls["system.sections"].firstMatch.buttons.element(boundBy: 0).tap()
    }

    // MARK: Show-Off gestures

    private var sensorID: String { (app.descendants(matching: .any)["showoff.title"].firstMatch.value as? String) ?? "" }
    private func selectedPill() -> Int {
        let pill = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'showoff.pill.' AND selected == true")).firstMatch
        return pill.exists ? Int(pill.identifier.split(separator: ".").last ?? "") ?? -1 : -1
    }

    func testDashboardSearchOpensLiveCard() {
        launch(["-appLanguage", "en"])
        let search = app.searchFields.firstMatch
        if !search.waitForExistence(timeout: 5) || !search.isHittable {
            // An upright iPad shows a Search button instead of the field.
            let button = app.navigationBars.buttons["Search"].firstMatch
            if button.exists { button.tap() } else { app.swipeDown() }
        }
        XCTAssertTrue(search.waitForExistence(timeout: 8))
        search.tap()
        search.typeText("Thermal")
        let result = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Thermal State'")).firstMatch
        XCTAssertTrue(result.waitForExistence(timeout: 8))
        if !result.isHittable { app.swipeUp() }
        result.tap()
        XCTAssertTrue(app.navigationBars["Thermal State"].waitForExistence(timeout: 8))
        shot("search-thermal")
    }

    func testDashboard3DShortcutsOpenTheirVisualsDirectly() {
        launch(["-appLanguage", "en"])
        let models = app.buttons["showoff.3d.models"]
        let magneticMap = app.buttons["showoff.3d.magneticMap"]
        XCTAssertTrue(models.waitForExistence(timeout: 12))
        XCTAssertTrue(models.isHittable)
        XCTAssertTrue(magneticMap.isHittable)
        shot("3d-shortcuts")

        models.tap()
        XCTAssertTrue(app.buttons["Load 3D"].waitForExistence(timeout: 8))
        XCTAssertEqual(selectedPill(), 1)
        app.buttons["showoff.close"].tap()

        XCTAssertTrue(magneticMap.waitForExistence(timeout: 8))
        magneticMap.tap()
        XCTAssertTrue(app.staticTexts["Magnetic field map"].waitForExistence(timeout: 8))
        XCTAssertEqual(selectedPill(), 4)
    }

    func testSearchFinds3DModelByFileExtensionAndMotionDetailHasShortcut() {
        launch(["-appLanguage", "en"])
        let search = focusSensorSearch()
        search.typeText("USDZ")
        let models = app.buttons["showoff.3d.models"]
        XCTAssertTrue(models.waitForExistence(timeout: 8))
        XCTAssertFalse(app.buttons["showoff.3d.magneticMap"].exists)
        models.tap()
        XCTAssertTrue(app.buttons["Load 3D"].waitForExistence(timeout: 8))
        app.buttons["showoff.close"].tap()

        let restoredSearch = focusSensorSearch()
        if let text = restoredSearch.value as? String, text == "USDZ" {
            restoredSearch.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: text.count))
        }
        restoredSearch.typeText("Device Motion")
        let sensorCard = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Device Motion'")).firstMatch
        XCTAssertTrue(sensorCard.waitForExistence(timeout: 8))
        sensorCard.tap()
        XCTAssertTrue(app.navigationBars["Device Motion"].waitForExistence(timeout: 8))
        XCTAssertTrue(models.isHittable)
        models.tap()
        XCTAssertTrue(app.buttons["Load 3D"].waitForExistence(timeout: 8))
    }

    private func focusSensorSearch() -> XCUIElement {
        let search = app.searchFields.firstMatch
        if !search.exists || !search.isHittable {
            let searchButton = app.buttons["Search"].firstMatch
            if searchButton.waitForExistence(timeout: 3), searchButton.isHittable {
                searchButton.tap()
            } else {
                app.swipeDown()
            }
        }
        XCTAssertTrue(search.waitForExistence(timeout: 8))
        search.tap()
        return search
    }

    func testShowOffPickerJumpsToMagneticMap() {
        launch(["--showoff", "06", "1", "-appLanguage", "en"])
        let index = app.buttons["showoff.index"]
        XCTAssertTrue(index.waitForExistence(timeout: 12))
        index.tap()
        let magneticMap = app.buttons["showoff.3d.magneticMap"]
        XCTAssertTrue(magneticMap.waitForExistence(timeout: 8))
        magneticMap.tap()
        XCTAssertTrue(app.staticTexts["Magnetic field map"].waitForExistence(timeout: 8))
        XCTAssertEqual(selectedPill(), 4)
    }

    func testMagneticCloseScanCanBeOpenedWithoutCameraOrSensorData() {
        launch(["-appLanguage", "en"])
        let map = app.buttons["showoff.3d.magneticMap"]
        XCTAssertTrue(map.waitForExistence(timeout: 12))
        map.tap()
        XCTAssertTrue(app.staticTexts["Magnetic field map"].waitForExistence(timeout: 8))
        shot("magnetic-trail-controls")

        let mode = app.segmentedControls["magnetic.mode"]
        XCTAssertTrue(mode.waitForExistence(timeout: 8))
        mode.buttons["Close Scan"].tap()
        #if targetEnvironment(simulator)
        XCTAssertTrue(app.staticTexts["A live magnetometer and device motion are required."].waitForExistence(timeout: 8))
        XCTAssertFalse(app.buttons["magnetic.close.zero"].exists)
        #else
        XCTAssertTrue(app.buttons["magnetic.close.zero"].waitForExistence(timeout: 8), "A device with a magnetometer can zero")
        #endif
        shot("magnetic-close-scan")

        app.buttons["showoff.pill.2"].tap()
        XCTAssertTrue(app.staticTexts["Close Scan"].waitForExistence(timeout: 8))
        XCTAssertFalse(mode.exists)
    }

    func testPulseGuide() {
        defer { XCUIDevice.shared.orientation = .portrait }
        launch(["--demo-sensors", "-appLanguage", "en"])
        let open = app.buttons["rides.open"].firstMatch
        XCTAssertTrue(open.waitForExistence(timeout: 20))
        open.tap()
        app.buttons["category.Particles & molecules"].tap()
        app.buttons["ride.Photon"].tap()
        let guide = app.staticTexts["ride.guide"].firstMatch
        XCTAssertTrue(guide.waitForExistence(timeout: 15))
        XCTAssertTrue(guide.label.contains("Hold Pulse"))
        XCTAssertTrue(guide.label.contains("Brake"))
        let panel = app.buttons["ride.comparison"].firstMatch
        XCTAssertTrue(panel.label.contains("0 kg rest mass"))
        let vector = app.descendants(matching: .any)["motion.vector"].firstMatch
        XCTAssertTrue(vector.waitForExistence(timeout: 10))
        XCTAssertTrue(vector.label.contains("u/s²"))
        shot("pulse-guide")
        let options = app.buttons["controller.options"].firstMatch
        XCTAssertTrue(options.waitForExistence(timeout: 5))
        options.tap()
        XCTAssertTrue(app.navigationBars["Controller"].waitForExistence(timeout: 8))
        shot("controller-settings")
        let modes = app.segmentedControls.firstMatch
        // Live motion redraws this panel constantly, which used to lose about every other tap.
        for mode in ["Aim", "Touch", "Wheel", "Aim", "Wheel", "Touch"] {
            modes.buttons[mode].tap()
            let chosen = XCTNSPredicateExpectation(predicate: NSPredicate(format: "selected == true"), object: modes.buttons[mode])
            XCTAssertEqual(XCTWaiter.wait(for: [chosen], timeout: 4), .completed, "\(mode) was chosen")
        }
        shot("controller-touch")
        modes.buttons["Wheel"].tap()
        app.buttons["Done"].firstMatch.tap()
        XCTAssertTrue(guide.waitForExistence(timeout: 10))
        app.descendants(matching: .any)["ride.power"].firstMatch.press(forDuration: 1.8)
        XCTAssertTrue(panel.label.contains("Pulse"))
        shot("pulse-speed")
        // The iPad simulator delivers a synthesized press about 0.75 s late, so hold well past a full stop.
        app.descendants(matching: .any)["ride.brake"].firstMatch.press(forDuration: 2.2)
        XCTAssertTrue(panel.label.contains("Brake"))
        XCTAssertTrue(vector.label.contains("100 pts"))
        shot("pulse-reward")
        panel.tap()
        XCTAssertTrue(app.navigationBars["Motion & mass"].waitForExistence(timeout: 10))
        shot("pulse-comparison")
        app.buttons["Done"].firstMatch.tap()
        XCUIDevice.shared.orientation = .landscapeLeft
        XCTAssertTrue(guide.waitForExistence(timeout: 10))
        shot("pulse-landscape")
        app.buttons["Reset"].tap()
        XCTAssertFalse(panel.label.contains("Brake"))
        XCTAssertTrue(vector.label.contains("0 pts"))
        XCTAssertFalse(vector.label.contains("100 pts"))
    }

    func testVirtualPhoneAndInputScale() {
        launch(["--demo-sensors", "-appLanguage", "en"])
        focusSensorSearch().typeText("virtual phone")
        let match = app.buttons["rides.open"].firstMatch
        XCTAssertTrue(match.waitForExistence(timeout: 10))
        match.tap()
        let speed = app.staticTexts["ride.speed"].firstMatch
        XCTAssertTrue(speed.waitForExistence(timeout: 10))
        XCTAssertTrue(speed.label.hasPrefix("0.00 m/s"))
        let chip = app.buttons["controller.scale"].firstMatch
        let picker = app.segmentedControls["controller.scalePicker"].firstMatch
        func choose(_ title: String) {
            chip.tap()
            XCTAssertTrue(app.navigationBars["Controller"].waitForExistence(timeout: 8))
            for _ in 0..<4 {
                if picker.exists && picker.isHittable { break }
                let from = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.62))
                from.press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.47)),
                           withVelocity: .slow, thenHoldForDuration: 0.2)
            }
            picker.buttons[title].tap()
            if title == "×100" { shot("controller-scale") }
            app.buttons["Done"].firstMatch.tap()
            XCTAssertTrue(speed.waitForExistence(timeout: 10))
        }
        // Accessibility labels refresh a moment after the panel closes, so wait for them.
        func expectChip(_ text: String) {
            let shows = NSPredicate(format: "label CONTAINS %@", text)
            wait(for: [expectation(for: shows, evaluatedWith: chip)], timeout: 10)
        }
        // The choice is stored per ride, so an interrupted run can leave another scale behind.
        choose("Auto")
        expectChip("Push ×1 · Drag ×1")
        shot("phone-one-to-one")
        choose("×100")
        expectChip("Push ×100 · Drag ×100")
        choose("Auto")
        expectChip("Push ×1 · Drag ×1")
    }

    func testRideSearch() {
        launch(["-appLanguage", "en"])
        focusSensorSearch().typeText("tuktuk")
        let match = app.buttons["rides.open"].firstMatch
        XCTAssertTrue(match.waitForExistence(timeout: 10))
        match.tap()
        XCTAssertTrue(app.buttons["Back to search"].waitForExistence(timeout: 10))
        app.buttons["Pause"].tap()
        shot("ride-tuk")
        app.buttons["Back to search"].tap()
        XCTAssertTrue(match.waitForExistence(timeout: 10))
    }

    func testSceneDownloads() throws {
        guard #available(iOS 26, *) else { throw XCTSkip("Managed downloads require iOS 26") }
        launch(["-appLanguage", "en"])
        let open = app.buttons["rides.open"].firstMatch
        XCTAssertTrue(open.waitForExistence(timeout: 15))
        open.tap()
        let packs = app.buttons["scenes.downloads"].firstMatch
        XCTAssertTrue(packs.waitForExistence(timeout: 10))
        packs.tap()
        XCTAssertTrue(app.navigationBars["3D Downloads"].waitForExistence(timeout: 10))
        let vehicles = app.buttons["scenes.scenes-vehicles-v1"].firstMatch
        XCTAssertTrue(vehicles.waitForExistence(timeout: 10))
        shot("scene-packs")
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        let window = app.windows.firstMatch
        let rotated = NSPredicate { _, _ in window.frame.width > window.frame.height }
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: rotated, object: nil)],
                                      timeout: 10), .completed)
        let finish = app.buttons["scenes.scenes-interiors-v1"].firstMatch
        func visible() -> Bool {
            guard finish.exists && finish.isHittable else { return false }
            let bounds = window.frame.inset(by: UIEdgeInsets(top: 52, left: 0, bottom: 12, right: 0))
            return bounds.contains(finish.frame)
        }
        for _ in 0..<5 {
            if visible() { break }
            drag(from: CGVector(dx: 0.48, dy: 0.82), to: CGVector(dx: 0.48, dy: 0.19))
        }
        XCTAssertTrue(visible(), "Pack action must be on screen after scrolling")
        shot("scene-packs-wide")
    }

    func testRideCockpits() {
        launch(["-appLanguage", "en"])
        let open = app.buttons["rides.open"].firstMatch
        XCTAssertTrue(open.waitForExistence(timeout: 15))
        open.tap()
        func category(_ name: String) {
            let button = app.buttons["category." + name].firstMatch
            for _ in 0..<3 {
                if button.exists && button.isHittable && button.frame.midY < app.frame.maxY - 95 { break }
                app.swipeUp()
            }
            button.tap()
            XCTAssertTrue(app.navigationBars[name].waitForExistence(timeout: 15))
        }
        let first = app.buttons["category.Particles & molecules"].firstMatch
        XCTAssertTrue(first.waitForExistence(timeout: 10))
        shot("ride-categories")
        first.tap()
        app.buttons["ride.Photon"].tap()
        let scaled = app.staticTexts["ride.speed"].firstMatch
        XCTAssertTrue(scaled.waitForExistence(timeout: 10))
        XCTAssertTrue(scaled.label.contains("Scaled"))
        app.descendants(matching: .any)["ride.power"].firstMatch.press(forDuration: 1)
        shot("ride-photon")
        app.buttons["Back to rides"].tap()
        app.navigationBars.buttons.element(boundBy: 0).tap()
        category("Riding")
        let horse = app.buttons["ride.Horse"].firstMatch
        XCTAssertTrue(horse.waitForExistence(timeout: 10))
        shot("ride-picker")
        horse.tap()
        let speed = app.staticTexts["ride.speed"].firstMatch
        XCTAssertTrue(speed.waitForExistence(timeout: 10))
        app.descendants(matching: .any)["ride.power"].firstMatch.press(forDuration: 2.4)
        // The first hold after a ride opens must count in full, not be lost to a loading stall.
        XCTAssertGreaterThan(Double(speed.label.split(separator: " ").first ?? "") ?? 0, 5)
        shot("ride-horse")
        app.buttons["Pause"].tap()
        app.buttons["Reset"].tap()
        XCTAssertTrue(speed.label.hasPrefix("0.0 km/h"))
        app.buttons["Back to rides"].tap()
        app.navigationBars.buttons.element(boundBy: 0).tap()
        category("Road & trail")
        let car = app.buttons["ride.VW Beetle"].firstMatch
        XCTAssertTrue(car.waitForExistence(timeout: 10))
        car.tap()
        XCTAssertTrue(speed.waitForExistence(timeout: 10))
        shot("ride-car")
        app.buttons["Back to rides"].tap()
        app.navigationBars.buttons.element(boundBy: 0).tap()
        category("Space & Solar System")
        let sun = app.buttons["ride.Sun"].firstMatch
        for _ in 0..<5 {
            if sun.exists && sun.isHittable { break }
            app.swipeUp()
        }
        XCTAssertTrue(sun.isHittable)
        sun.tap()
        XCTAssertTrue(scaled.waitForExistence(timeout: 10))
        XCTAssertTrue(scaled.label.contains("Scaled"))
        shot("ride-sun")
        app.buttons["Back to rides"].tap()
        let ship = app.buttons["ride.SpaceX Starship"].firstMatch
        for _ in 0..<5 {
            if ship.exists && ship.isHittable { break }
            app.swipeDown()
        }
        ship.tap()
        XCTAssertTrue(app.segmentedControls.buttons["Starship"].waitForExistence(timeout: 10))
        shot("ride-starship")
        app.segmentedControls.buttons["Chase"].tap()
        shot("ride-chase")
        app.buttons["Close flight"].tap()
        app.buttons["Done"].tap()
    }

    func testSolarFlightControlsAndPOV() {
        launch(["--demo-sensors", "-appLanguage", "en"])
        let open = app.buttons["solar.open"].firstMatch
        XCTAssertTrue(open.waitForExistence(timeout: 15))
        open.tap()
        let camera = app.segmentedControls.firstMatch
        XCTAssertTrue(camera.waitForExistence(timeout: 15))
        let speed = app.staticTexts["solar.speed"].firstMatch
        XCTAssertTrue(speed.waitForExistence(timeout: 5))
        shot("solar-chase")
        app.descendants(matching: .any)["solar.thrust"].firstMatch.press(forDuration: 1.0)
        XCTAssertFalse(speed.label.hasPrefix("0.0 u/s"))
        app.descendants(matching: .any)["solar.brake"].firstMatch.press(forDuration: 1.1)
        XCTAssertTrue(speed.label.hasPrefix("0.0 u/s"))
        for view in ["Front", "Chase", "Helmet", "Front", "Chase"] {
            camera.buttons[view].tap()
            let chosen = XCTNSPredicateExpectation(predicate: NSPredicate(format: "selected == true"), object: camera.buttons[view])
            XCTAssertEqual(XCTWaiter.wait(for: [chosen], timeout: 4), .completed, "\(view) was chosen")
        }
        camera.buttons["Helmet"].tap()
        shot("solar-helmet")
        camera.buttons["Front"].tap()
        shot("solar-front")
        app.buttons["solar.target"].firstMatch.tap()
        app.buttons["Saturn"].firstMatch.tap()
        camera.buttons["Chase"].tap()
        shot("solar-saturn")
        app.buttons["Pause"].tap()
        XCTAssertTrue(app.buttons["Resume"].waitForExistence(timeout: 4))
        app.buttons["Reset"].tap()
        app.buttons["Close flight"].tap()
        XCTAssertTrue(open.waitForExistence(timeout: 5))
    }

    func testMotionLibraryAndFlightControls() {
        launch(["-appLanguage", "en"])
        app.buttons["showoff.3d.models"].tap()
        let library = app.buttons["Library"]
        XCTAssertTrue(library.waitForExistence(timeout: 12))
        library.tap()
        let room = app.buttons["motion.exhibit.livingRoom"]
        XCTAssertTrue(room.waitForExistence(timeout: 8))
        shot("motion-library")
        room.tap()
        XCTAssertTrue(app.staticTexts["Living Room"].waitForExistence(timeout: 8))
        shot("living-room")
        let flight = app.buttons["motion.flight.play"]
        XCTAssertTrue(flight.isHittable)
        flight.tap()
        XCTAssertEqual(flight.label, "Pause")
        let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.35, dy: 0.49))
        let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.65, dy: 0.49))
        start.press(forDuration: 0.05, thenDragTo: end)
        XCTAssertEqual(sensorID, "06")
        XCTAssertEqual(selectedPill(), 1)
        shot("living-room-flight")
        flight.tap()
        XCTAssertEqual(flight.label, "Start Flight")
        app.buttons["Reset"].tap()

        library.tap()
        app.buttons["motion.exhibit.cat"].tap()
        XCTAssertTrue(app.staticTexts["Cat"].waitForExistence(timeout: 8))
        shot("motion-cat")
        app.buttons["Fly"].tap()
        flight.tap()
        XCTAssertEqual(flight.label, "Pause")
        app.buttons["Inspect"].tap()
        XCTAssertTrue(app.buttons["Flip"].waitForExistence(timeout: 8))

        library.tap()
        app.buttons["motion.exhibit.lamp"].tap()
        XCTAssertTrue(app.staticTexts["Table Lamp"].waitForExistence(timeout: 8))
        shot("motion-lamp")
    }

    // Permission sheets block hit testing and can hold a scene in portrait.
    private func dismissPermissionSheet() {
        let alert = XCUIApplication(bundleIdentifier: "com.apple.springboard").alerts.firstMatch
        guard alert.waitForExistence(timeout: 3) else { return }
        let decline = alert.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Don'")).firstMatch
        if decline.exists { decline.tap() }
    }

    /// App Review 5.1.1(iv): an explanation page may only lead to the system
    /// request. Nothing on it can skip or delay the request, and the page stays
    /// put until the person has answered.
    ///
    /// The launch argument forces the flow and also keeps it from being marked as
    /// done. With `TEST_RUNNER_FIRST_RUN_FRESH=1` on a new simulator, where
    /// the app was never installed, the test also checks that the main screen follows.
    func testFirstRunPagesAlwaysReachTheSystemRequest() {
        let fresh = ProcessInfo.processInfo.environment["FIRST_RUN_FRESH"] == "1"
        if !fresh {
            for resource in [XCUIProtectedResource.location, .camera, .microphone, .bluetooth, .health] {
                app.resetAuthorizationStatus(for: resource)
            }
        }
        let forced = ["-hasCompletedPermissionFlow", "NO"]
        app.launchArguments = ["-appLanguage", "en"] + (fresh ? [] : forced)
        app.launch()
        let primary = app.buttons["permission.primary"]
        XCTAssertTrue(primary.waitForExistence(timeout: 15))
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let requests = ["Location Access", "Motion & Fitness", "Camera Access", "Microphone Access", "Bluetooth", "Health"]
        var asked: [String] = []
        var healthAnswered = true
        var healthStillOpen = false

        for _ in 0..<9 {
            guard primary.waitForExistence(timeout: 10) else { break }
            XCTAssertTrue(primary.wait(for: \.isEnabled, toEqual: true, timeout: 5))
            let others = app.buttons.allElementsBoundByIndex.filter { $0.identifier != "permission.primary" }.map(\.label)
            XCTAssertEqual(others, [], "Only the button that leads to the request belongs here")
            guard let page = requests.first(where: { app.staticTexts[$0].exists }) else {
                let last = primary.label == "Start Using App"
                primary.tap()
                if last { break }
                continue
            }
            XCTAssertEqual(primary.label, "Continue", page)
            shot("first-run-\(page)")
            primary.tap()
            asked.append(page)
            if page == "Health" {
                guard app.navigationBars["Health Access"].waitForExistence(timeout: 20) else {
                    // The Health service never answers on the iOS 27.2 iPhone simulators,
                    // from the Health tab either. Nobody may get stuck behind it.
                    XCTAssertEqual(UIDevice.current.userInterfaceIdiom, .phone, "No Health request")
                    healthAnswered = false
                    XCTAssertTrue(primary.isEnabled, "Stuck on a request that never appeared")
                    primary.tap()
                    XCTAssertTrue(primary.wait(for: \.label, toEqual: "Start Using App", timeout: 5))
                    continue
                }
                Thread.sleep(forTimeInterval: 2)
                shot("first-run-health-request")
                // Apple's sheet keeps its two answers below the list of topics.
                let decline = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Don'")).firstMatch
                for _ in 0..<12 where !(decline.exists && decline.isHittable) { app.swipeUp(velocity: .fast) }
                guard decline.exists, decline.isHittable else { shot("first-run-health-end"); return XCTFail("No answer on the Health request") }
                decline.tap()
                let notice = app.alerts.buttons["OK"].firstMatch
                if notice.waitForExistence(timeout: 5) { notice.tap() }
                // iPadOS adds its own sheet when Health is not synced with iCloud, once per
                // device. "Not Now" there also leaves the Health request itself unanswered.
                let sync = app.staticTexts["iCloud Health Data Sync is Off"]
                if sync.waitForExistence(timeout: 5) {
                    app.buttons["Not Now"].firstMatch.tap()
                    healthStillOpen = true
                }
                XCTAssertTrue(primary.wait(for: \.label, toEqual: "Start Using App", timeout: 10))
                continue
            }
            let alert = springboard.alerts.firstMatch
            guard alert.waitForExistence(timeout: 10) else { XCTFail("No system request after \(page)"); continue }
            // The old flow moved on after one second, behind the open request.
            // Stay past the five seconds after which the button works again.
            Thread.sleep(forTimeInterval: 7)
            shot("first-run-\(page)-request")
            XCTAssertTrue(alert.exists, "The request for \(page) closed by itself")
            XCTAssertTrue(app.staticTexts[page].exists, "\(page) moved on before an answer")
            // Declining must move on just like accepting does.
            alert.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Don'")).firstMatch.tap()
            XCTAssertTrue(app.staticTexts[page].waitForNonExistence(timeout: 5), "\(page) stayed after an answer")
        }
        for page in ["Location Access", "Camera Access", "Microphone Access", "Health"] {
            XCTAssertTrue(asked.contains(page), "\(page) was never requested")
        }
        print("FIRST-RUN asked:", asked, "Health answered:", healthAnswered)
        if fresh {
            XCTAssertTrue(app.buttons["dashboard.showoff"].firstMatch.waitForExistence(timeout: 20))
            shot("first-run-main")
        }

        // A page may only explain a permission again while iOS still has a request to show.
        guard healthAnswered else { return }
        app.launchArguments = ["-appLanguage", "en"] + forced
        app.launch()
        XCTAssertTrue(primary.waitForExistence(timeout: 15))
        Thread.sleep(forTimeInterval: 1)
        primary.tap()
        XCTAssertTrue(primary.wait(for: \.label, toEqual: "Get Started", timeout: 5))
        primary.tap()
        if healthStillOpen {
            XCTAssertTrue(app.staticTexts["Health"].waitForExistence(timeout: 5), "Health is still unanswered")
            shot("first-run-again")
            primary.tap()
            XCTAssertTrue(app.navigationBars["Health Access"].waitForExistence(timeout: 20), "No Health request the second time")
            return
        }
        XCTAssertTrue(primary.wait(for: \.label, toEqual: "Start Using App", timeout: 5))
        shot("first-run-again")
    }

    func testShortWindowControls() {
        defer { XCUIDevice.shared.orientation = .portrait }
        XCUIDevice.shared.orientation = .landscapeLeft
        app.launchArguments = ["-hasCompletedPermissionFlow", "NO", "-appLanguage", "en"]
        app.launch()
        let action = app.buttons["permission.primary"]
        XCTAssertTrue(action.waitForExistence(timeout: 15))
        if !action.isHittable { app.swipeUp() }
        XCTAssertTrue(action.isHittable)
        shot("permissions-wide")

        launch(["--showoff", "11", "0"])
        let close = app.buttons["showoff.close"]
        XCTAssertTrue(close.waitForExistence(timeout: 15))
        XCTAssertTrue(close.isHittable)
        shot("battery-wide")
        XCUIDevice.shared.orientation = .portrait
        XCTAssertTrue(close.wait(for: \.isHittable, toEqual: true, timeout: 5))
        shot("battery-tall")

        launch(["--toolbox", "camera", "--depth-demo"])
        let legend = app.descendants(matching: .any)["camera.depth.legend"].firstMatch
        XCTAssertTrue(legend.waitForExistence(timeout: 15))
        shot("camera-tall")
        XCUIDevice.shared.orientation = .landscapeRight
        XCTAssertTrue(legend.waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["Take photo"].exists)
        shot("camera-wide")
        launch(["--ar", "1"])
        let exit = app.buttons.matching(NSPredicate(format: "label CONTAINS[c] %@", "close")).firstMatch
        XCTAssertTrue(exit.waitForExistence(timeout: 15))
        dismissPermissionSheet()
        XCTAssertTrue(exit.wait(for: \.isHittable, toEqual: true, timeout: 5))
        shot("ar-wide")
    }

    private func chooseOrientation(_ name: String) {
        let menu = app.buttons["dashboard.orientation"].firstMatch
        if !menu.exists && app.buttons["More"].firstMatch.exists {
            app.buttons["More"].firstMatch.tap()
        }
        let option = app.buttons["orientation." + name].firstMatch
        if !option.exists {
            let label = menu.exists ? menu : app.buttons["Orientation"].firstMatch
            guard label.waitForExistence(timeout: 5) else { return XCTFail("Missing orientation menu") }
            label.tap()
        }
        guard option.waitForExistence(timeout: 5) else { return XCTFail("Missing orientation choice " + name) }
        option.tap()
    }

    func testDashboardAndInstrumentsRotate() {
        let pad = UIDevice.current.userInterfaceIdiom == .pad
        defer {
            // An opt-in preview pass can use this device turn to prepare a
            // wide iPad window for the unit test host. Restore portrait normally.
            let wide = pad && ProcessInfo.processInfo.environment["PREVIEW_LANDSCAPE"] == "1"
            XCUIDevice.shared.orientation = wide ? .landscapeRight : .portrait
        }
        launch(["-appLanguage", "en"])
        let entry = app.buttons["dashboard.showoff"].firstMatch
        guard entry.waitForExistence(timeout: 20) else { return XCTFail("Dashboard unavailable") }
        dismissPermissionSheet()
        var needsMenu = false
        for orientation in [UIDeviceOrientation.portrait, .landscapeLeft, .landscapeRight] {
            XCUIDevice.shared.orientation = orientation
            let scene = app.windows.firstMatch
            let rotated = NSPredicate { _, _ in
                let frame = scene.frame
                return (frame.width > frame.height) == orientation.isLandscape
            }
            // Some simulator postures do not forward the device turn to the
            // scene. Exercise the same explicit choice available to the user.
            if !pad && orientation.isLandscape && (needsMenu || scene.frame.width <= scene.frame.height) {
                needsMenu = true
                chooseOrientation(orientation == .landscapeLeft ? "landscaperight" : "landscapeleft")
            }
            XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: rotated, object: nil)],
                                          timeout: 6), .completed, "Window did not rotate: \(scene.frame)")
            let window = scene.frame
            XCTAssertTrue(entry.isHittable)
            for name in ["dashboard.showoff", "dashboard.ar", "showoff.3d.models", "showoff.3d.magneticMap",
                         "rides.open", "solar.open"] {
                let button = app.buttons[name].firstMatch
                XCTAssertTrue(button.waitForExistence(timeout: 5))
                XCTAssertGreaterThanOrEqual(button.frame.minX, window.minX - 1)
                XCTAssertLessThanOrEqual(button.frame.maxX, window.maxX + 1)
                if orientation.isLandscape && window.width >= 740 && (360...460).contains(window.height) {
                    XCTAssertTrue(button.isHittable, name)
                    XCTAssertLessThanOrEqual(button.frame.maxY, window.maxY - 60, name)
                }
            }
            shot("dashboard-\(orientation.rawValue)")
        }
        entry.tap()
        let close = app.buttons["showoff.close"].firstMatch
        XCTAssertTrue(close.waitForExistence(timeout: 10))
        XCTAssertTrue(close.isHittable)
        XCTAssertTrue(app.buttons["showoff.index"].isHittable)
        shot("instrument-wide")
        XCUIDevice.shared.orientation = .portrait
        if pad {
            let portrait = NSPredicate { _, _ in self.app.frame.width < self.app.frame.height }
            XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: portrait, object: nil)],
                                          timeout: 6), .completed)
        }
        XCTAssertTrue(close.wait(for: \.isHittable, toEqual: true, timeout: 5))
        if app.frame.width < app.frame.height { shot("instrument-tall") }
        close.tap()
        XCTAssertTrue(entry.waitForExistence(timeout: 10))
        if needsMenu && app.frame.width > app.frame.height {
            chooseOrientation("portrait")
            XCTAssertLessThan(app.frame.width, app.frame.height)
        }
    }

    /// The menus with long names show two lines; picking an option in them must still change the choice.
    /// Speech → Translate has one too, but SpeechTranscriber supports no language on the simulator, so its list is empty there.
    func testLongChoicesTakeANewOption() {
        for (tool, row, title) in [("nfc", nil, "Command"), ("pipeline:speech-summary", nil, "Language"),
                                   ("ai", "ai.tool.stt", "Locale"), ("ai", "ai.tool.ocr", "Language")] as [(String, String?, String)] {
            launch(["--toolbox", tool, "-appLanguage", "en"])
            if let row {
                XCTAssertTrue(app.buttons[row].firstMatch.waitForExistence(timeout: 20), row)
                app.buttons[row].firstMatch.tap()
            } else if tool == "nfc" {
                let sections = app.segmentedControls["sections"].firstMatch
                XCTAssertTrue(sections.waitForExistence(timeout: 20))
                sections.buttons.element(boundBy: 2).tap()
            }
            let choice = app.buttons[title].firstMatch
            XCTAssertTrue(choice.waitForExistence(timeout: 20), "\(tool): no \(title)")
            for _ in 0..<6 where !choice.isHittable { app.swipeUp(velocity: .slow) }
            let before = choice.value as? String
            let options = app.collectionViews.buttons
            choice.tap()
            XCTAssertTrue(options.firstMatch.waitForExistence(timeout: 5), "\(tool): \(title) has no menu")
            guard let other = options.allElementsBoundByIndex.first(where: { $0.isHittable && !$0.isSelected && $0.label != before }) else {
                XCTFail("\(tool): \(title) offers nothing else"); continue
            }
            let picked = other.label
            other.tap()
            let changed = NSPredicate { _, _ in choice.exists && (choice.value as? String) == picked }
            XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: changed, object: nil)], timeout: 6), .completed,
                           "\(tool): \(title) shows \(choice.value ?? "nothing") after picking \(picked)")
        }
    }

    func testPipelineLayoutAfterRotation() {
        launch(["--toolbox", "pipelines", "-appLanguage", "de"])
        defer { XCUIDevice.shared.orientation = .portrait }
        let title = app.navigationBars["AI-Pipelines"]
        XCTAssertTrue(title.waitForExistence(timeout: 20))
        for orientation in [UIDeviceOrientation.portrait, .landscapeLeft] {
            XCUIDevice.shared.orientation = orientation
            let row = app.buttons["pipeline.asr-translate"].firstMatch
            XCTAssertTrue(row.waitForExistence(timeout: 10))
            XCTAssertLessThanOrEqual(row.frame.maxX, app.frame.maxX + 1)
            XCTAssertGreaterThanOrEqual(row.frame.minX, app.frame.minX - 1)
            XCTAssertGreaterThan(row.frame.height, 44)
            shot(orientation.isLandscape ? "pipelines-landscape" : "pipelines-portrait")
        }
    }

    func testGPSActivityControlsAndDestination() throws {
        defer { XCUIDevice.shared.orientation = .portrait }
        XCUIDevice.shared.orientation = .portrait
        launch(["--showoff", "01", "7", "-appLanguage", "en"])
        let walking = app.descendants(matching: .any)["gps.activity.walk"].firstMatch
        guard walking.waitForExistence(timeout: 20) else { return XCTFail("Missing Walk screen") }
        let follow = app.buttons["gps.follow"].firstMatch
        XCTAssertTrue(follow.waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["gps.record"].isHittable)
        XCTAssertEqual(selectedPill(), 7)
        shot("walk")
        app.buttons["gps.destination"].tap()
        let wide = app.frame.width > app.frame.height
        app.coordinate(withNormalizedOffset: CGVector(dx: wide ? 0.23 : 0.37, dy: wide ? 0.47 : 0.30)).tap()
        let clear = app.buttons["gps.clearDestination"].firstMatch
        guard clear.waitForExistence(timeout: 6) else { return XCTFail("Pin did not land") }
        XCTAssertFalse(app.descendants(matching: .any)["showoff.units"].exists)
        shot("walk-pin")
        clear.tap()
        let change = app.buttons["showoff.changeUnits"].firstMatch
        XCTAssertEqual(change.value as? String, "Metric", "Clearing a pin must preserve units")
        change.tap()
        let notice = app.descendants(matching: .any)["showoff.units"].firstMatch
        XCTAssertTrue(notice.waitForExistence(timeout: 3))
        let conversion = notice.value as? String ?? ""
        #if targetEnvironment(simulator)
        XCTAssertTrue(conversion.contains("km/h") && conversion.contains("mph"), conversion)
        #else
        // A device that isn't moving has no speed, so another live reading is the example.
        let sides = conversion.components(separatedBy: " → ")
        XCTAssertTrue(sides.count == 2 && sides[0] != sides[1], conversion)
        #endif
        shot("walk-conversion")
        XCTAssertTrue(notice.waitForNonExistence(timeout: 5), "The comparison should clear by itself")
        XCUIDevice.shared.orientation = .landscapeRight
        // `isHittable` can't tell here, see `tapOverMap`. Wait until the button has settled inside the
        // turned window, clear of the buttons around the map.
        var last = CGRect.null
        let ready = NSPredicate { _, _ in
            guard follow.exists else { return false }
            let frame = follow.frame, settled = frame == last
            last = frame
            let around = ["showoff.title", "showoff.close", "showoff.play", "showoff.changeUnits", "gps.record"]
            return settled && self.app.frame.contains(frame) && frame.width >= 44 && frame.height >= 43.9
                && !around.contains { self.app.buttons[$0].firstMatch.frame.intersects(frame) }
        }
        let result = XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: ready, object: nil)], timeout: 10)
        XCTAssertEqual(result, .completed, "Follow \(follow.frame) in \(app.frame)")
        tapOverMap(follow)
        XCTAssertEqual(follow.value as? String, "Auto")
        shot("walk-wide")
        let landscape = app.frame.width > app.frame.height
        drag(from: .init(dx: landscape ? 0.36 : 0.61, dy: landscape ? 0.5 : 0.32),
             to: .init(dx: 0.16, dy: landscape ? 0.43 : 0.3))
        XCTAssertEqual(selectedPill(), 7)
        XCTAssertEqual(follow.value as? String, "Explore")
        tapOverMap(follow)
        XCTAssertEqual(follow.value as? String, "Auto")
        app.buttons["gps.sensors"].firstMatch.tap()
        let done = app.buttons["Done"].firstMatch
        XCTAssertTrue(done.waitForExistence(timeout: 6))
        shot("walk-movement")
        done.tap()
        XCTAssertTrue(walking.waitForExistence(timeout: 6))
        XCTAssertEqual(follow.value as? String, "Auto", "Follow should survive the end of the map's glide")
        shot("walk-following")
    }

    /// Enable only on a dedicated simulator with a route set by simctl.
    func testRecordGPSTrailAcrossPages() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["GPS_ROUTE"] == "1")
        launch(["--showoff", "01", "9", "-appLanguage", "en"])
        let fix = app.buttons["gps.fix"].firstMatch
        guard fix.waitForExistence(timeout: 12) else { return XCTFail("Missing GPS controls") }
        let ready = NSPredicate(format: "label CONTAINS 'SIM' OR label CONTAINS 'GPS ±'")
        guard XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: ready, object: fix)], timeout: 10) == .completed
        else { shot("missing-route"); return XCTFail("No simulated fix – \(fix.label)") }
        let record = app.buttons["gps.record"].firstMatch
        record.tap()
        let running = app.buttons["showoff.recording"].firstMatch
        XCTAssertTrue(running.waitForExistence(timeout: 5))
        app.buttons["showoff.pill.10"].firstMatch.tap()
        XCTAssertEqual(selectedPill(), 10)
        shot("run-recording")
        running.tap()
        XCTAssertEqual(selectedPill(), 9)
        shot("bicycle-recording")
        record.tap()
        XCTAssertFalse(running.exists)
        app.buttons["gps.trails"].firstMatch.tap()
        XCTAssertTrue(app.buttons["gps.deleteTrail"].firstMatch.waitForExistence(timeout: 8))
        shot("saved-trails")
        let trail = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Bicycle'")).firstMatch
        guard trail.waitForExistence(timeout: 5) else { return XCTFail("Recorded trip missing") }
        trail.tap()
        XCTAssertTrue(app.descendants(matching: .any)["gps.savedMap"].firstMatch.waitForExistence(timeout: 6))
        shot("saved-trail-map")
        app.buttons["gps.trailStart"].firstMatch.tap()
        let target = app.buttons["target.open"].firstMatch
        XCTAssertTrue(app.buttons.matching(identifier: "target.open").allElementsBoundByIndex.contains {
            $0.value as? String == "Trail start"
        })
        shot("saved-trail-start")
        if app.buttons["gps.trailEnd"].firstMatch.exists {
            app.buttons["gps.trailEnd"].firstMatch.tap()
            XCTAssertEqual(target.value as? String, "Trail end")
            shot("saved-trail-end")
        }
    }

    func testRideCruiseAndBrake() {
        defer { XCUIDevice.shared.orientation = .portrait }
        launch(["-appLanguage", "en"])
        let open = app.buttons["rides.open"].firstMatch
        XCTAssertTrue(open.waitForExistence(timeout: 20))
        open.tap()
        app.buttons["category.Particles & molecules"].firstMatch.tap()
        app.buttons["ride.Photon"].firstMatch.tap()
        let cruise = app.buttons["ride.cruise"].firstMatch
        guard cruise.waitForExistence(timeout: 10) else { return XCTFail("Cruise control missing") }
        cruise.tap()
        XCTAssertEqual(cruise.value as? String, "On")
        shot("cruise")
        XCUIDevice.shared.orientation = .landscapeLeft
        let brake = app.descendants(matching: .any)["ride.brake"].firstMatch
        XCTAssertTrue(brake.wait(for: \.isHittable, toEqual: true, timeout: 6))
        shot("cruise-wide")
        brake.press(forDuration: 1.8)
        XCTAssertEqual(cruise.value as? String, "Off")
    }

    /// Records, opens the recording and shares it: the question comes first, and only "Share" opens the sheet.
    func testARecordingAsksBeforeItIsShared() {
        launch(["--demo-sensors", "--tab", "logger", "--record", "-appLanguage", "en", "-logger.showExportWarning", "YES"])
        let stop = app.buttons["Stop Log Session"]
        XCTAssertTrue(stop.waitForExistence(timeout: 20))
        XCTAssertTrue(app.staticTexts["All sensors"].exists, "The label of the bulk row must be visible")
        sleep(2)
        shot("logger-recording")
        stop.tap()
        XCTAssertTrue(app.buttons["Start Log Session"].waitForExistence(timeout: 10))

        app.buttons["logger.data"].tap()
        let session = app.cells.firstMatch
        XCTAssertTrue(session.waitForExistence(timeout: 10))
        session.tap()
        let share = app.buttons["session.share"]
        XCTAssertTrue(share.waitForExistence(timeout: 10))
        share.tap()
        let question = app.alerts["Share this recording?"]
        XCTAssertTrue(question.waitForExistence(timeout: 5))
        shot("logger-share-question")
        question.buttons["Cancel"].tap()
        XCTAssertTrue(question.waitForNonExistence(timeout: 5))
        XCTAssertFalse(app.otherElements["ActivityListView"].waitForExistence(timeout: 2))

        share.tap()
        question.buttons["Share"].tap()
        XCTAssertTrue(app.otherElements["ActivityListView"].waitForExistence(timeout: 15))
        shot("logger-share-sheet")
    }

    func testShowOffPlaybackAndManualSelection() {
        launch(["--showoff", "03", "0"])
        let play = app.buttons["showoff.play"]
        XCTAssertTrue(play.waitForExistence(timeout: 20))
        play.tap()
        let second = app.buttons["showoff.pill.1"].firstMatch
        let advanced = expectation(for: NSPredicate(format: "selected == true"), evaluatedWith: second)
        wait(for: [advanced], timeout: 16)
        app.buttons["showoff.pill.0"].firstMatch.tap()
        XCTAssertEqual(selectedPill(), 0)
        shot("playback")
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
        // GPS (sensor 01) screen 6 is the interactive map.
        launch(["--showoff", "01", "6"])
        XCTAssertTrue(app.buttons["showoff.pill.6"].waitForExistence(timeout: 15))
        sleep(3)
        let start = sensorID
        shot("map_before")
        // Apple's terms ask for its logo and "Legal" link to stay in view.
        let legal = app.descendants(matching: .any).matching(NSPredicate(format: "label ==[c] 'Legal'")).firstMatch
        XCTAssertTrue(legal.waitForExistence(timeout: 5))
        for control in ["showoff.changeUnits", "showoff.pill.0", "showoff.pill.6"] {
            let frame = app.buttons[control].firstMatch.frame
            XCTAssertFalse(frame.isEmpty, "\(control) is missing")
            XCTAssertFalse(legal.frame.intersects(frame), "Legal \(legal.frame) is under \(control) \(frame)")
        }
        XCTAssertLessThan(legal.frame.maxY, app.staticTexts["CURRENT POSITION"].firstMatch.frame.minY, "Legal is under the sheet")
        // All three start on the map itself, above the bottom sheet.
        drag(from: CGVector(dx: 0.7, dy: 0.3), to: CGVector(dx: 0.25, dy: 0.3))
        drag(from: CGVector(dx: 0.5, dy: 0.35), to: CGVector(dx: 0.5, dy: 0.15))
        drag(from: CGVector(dx: 0.3, dy: 0.2), to: CGVector(dx: 0.6, dy: 0.35))
        sleep(2)
        shot("map_after")
        XCTAssertEqual(selectedPill(), 6, "dragging the map must not change screen")
        XCTAssertEqual(sensorID, start, "dragging the map must not change sensor")
        // Turning the map brings up Apple's compass, which must stay clear of the buttons.
        // It is there from the start, with no size while north is up. On a device the first
        // turn can end there, because the map may already face where the device points.
        let compass = app.buttons["Compass"].firstMatch
        for _ in 0..<3 where !compass.isHittable {
            app.maps.firstMatch.rotate(0.9, withVelocity: 1.5)
            _ = compass.wait(for: \.isHittable, toEqual: true, timeout: 4)
        }
        XCTAssertTrue(compass.isHittable, "Compass \(compass.frame) is covered")
        shot("map_compass")
        XCTAssertGreaterThanOrEqual(compass.frame.minY, app.descendants(matching: .any)["showoff.title"].firstMatch.frame.maxY)
        compass.tap()
        XCTAssertTrue(compass.wait(for: \.isHittable, toEqual: false, timeout: 8), "The compass did not turn the map back to north")
        // A horizontal swipe on the bottom sheet (not the map) does change screen.
        let title = app.staticTexts["CURRENT POSITION"].firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        let line = (title.frame.maxY + 4) / app.frame.height
        drag(from: CGVector(dx: 0.3, dy: line), to: CGVector(dx: 0.8, dy: line))
        sleep(1)
        XCTAssertEqual(selectedPill(), 5, "swiping the info sheet navigates")
        XCTAssertEqual(sensorID, start)
        app.buttons["showoff.pill.6"].firstMatch.tap()
        sleep(1)
        // Pills still navigate away from the map.
        app.buttons["showoff.pill.0"].firstMatch.tap()
        sleep(1)
        XCTAssertEqual(selectedPill(), 0)
    }

    func testSwipeAcrossTappableArtDoesNotTriggerItsTap() {
        // Disk (13) first screen: the wheel is one big tappable that cycles the
        // centre metric USED -> PURGEABLE -> FREE.
        launch(["--showoff", "13", "0"])
        XCTAssertTrue(app.buttons["showoff.pill.0"].waitForExistence(timeout: 15))
        let used = app.staticTexts["USED"].firstMatch
        XCTAssertTrue(used.waitForExistence(timeout: 5))
        // Swipe right on the wheel: there is no previous screen, so it bounces back
        // and the same screen stays up. The wheel's tap must not have fired.
        // Coordinates are relative to the wheel's centre label, so this works on
        // iPhone and on the scaled iPad canvas.
        let centre = used.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        centre.withOffset(CGVector(dx: -40, dy: -20)).press(forDuration: 0.05, thenDragTo: centre.withOffset(CGVector(dx: 130, dy: -20)))
        sleep(1)
        XCTAssertEqual(selectedPill(), 0)
        XCTAssertTrue(used.exists, "a swipe over a tappable must not trigger its tap")
        // Same for a short drag that never becomes a swipe.
        centre.withOffset(CGVector(dx: -15, dy: -20)).press(forDuration: 0.05, thenDragTo: centre.withOffset(CGVector(dx: 20, dy: -12)))
        sleep(1)
        XCTAssertTrue(used.exists, "a short drag over a tappable must not trigger its tap")
        // A real tap still works.
        centre.withOffset(CGVector(dx: 0, dy: -20)).tap()
        let notice = app.descendants(matching: .any)["showoff.modeChange"].firstMatch
        XCTAssertTrue(notice.waitForExistence(timeout: 3))
        XCTAssertEqual(notice.value as? String, "USED → PURGEABLE")
        shot("disk_wheel_tapped")
        // The wheel has its own action, so the same tap must not change units too.
        XCTAssertFalse(app.descendants(matching: .any)["showoff.units"].waitForExistence(timeout: 1.5),
                       "a tappable with its own action keeps the units")
        // The previous value is deliberately visible in the comparison for 2.4 seconds.
        XCTAssertTrue(used.waitForNonExistence(timeout: 4), "tapping the wheel should change the metric")
        XCTAssertTrue(app.staticTexts["PURGEABLE"].firstMatch.exists)
    }

    func testTappingTheScreenChangesEveryReadoutUnit() {
        // Disk (13) second screen: free space as a big number plus a ticker bar.
        launch(["--showoff", "13", "1"])
        XCTAssertTrue(app.buttons["showoff.pill.1"].waitForExistence(timeout: 15))
        func readout(_ text: String) -> XCUIElement {
            app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
        }
        XCTAssertTrue(readout("GB · 10⁹ BYTES").waitForExistence(timeout: 5))
        shot("units_metric")
        // Tap a plain label, not the number: every readout moves to the next system.
        let title = app.staticTexts.matching(NSPredicate(format: "label CONTAINS[c] %@", "REFRESHED EVERY")).firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        title.tap()
        XCTAssertTrue(app.descendants(matching: .any)["showoff.units"].waitForExistence(timeout: 3))
        let feedback = app.descendants(matching: .any)["showoff.units"].firstMatch
        let comparison = feedback.value as? String ?? ""
        XCTAssertTrue(comparison.contains("GB") && comparison.contains("MB"), comparison)
        XCTAssertFalse(readout("GB · 10⁹ BYTES").exists, "the big number left the metric unit")
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label ENDSWITH %@", " MB")).firstMatch
            .waitForExistence(timeout: 3), "the ticker bar changed with it")
        shot("units_imperial")
        // A control with its own action pulses the screen but keeps the units.
        let pin = app.buttons.matching(NSPredicate(format: "label CONTAINS[c] %@", "pin")).firstMatch
        XCTAssertTrue(pin.waitForExistence(timeout: 3))
        pin.tap()
        sleep(1)
        XCTAssertFalse(readout("GiB · 2³⁰ BYTES").exists, "a button must not change units")
        // Two more taps go through the binary units and back to the start.
        title.tap()
        XCTAssertTrue(readout("GiB · 2³⁰ BYTES").waitForExistence(timeout: 3))
        shot("units_science")
        sleep(1)
        title.tap()
        XCTAssertTrue(readout("GB · 10⁹ BYTES").waitForExistence(timeout: 3))
        XCTAssertEqual(selectedPill(), 1, "taps never navigate")
    }

    func testEveryShowOffScreenAnswersATap() {
        // Visits every screen of every sensor, taps it and checks the tap stayed
        // on that screen. With UITEST_SHOTS set, each screen is captured mid-pulse.
        launch(["--demo-sensors", "--showoff", "01", "0"])
        XCTAssertTrue(app.buttons["showoff.pill.0"].waitForExistence(timeout: 20))
        let screens = [16, 4, 4, 4, 5, 4, 5, 3, 4, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3]
        for (sensor, count) in screens.enumerated() {
            for screen in 0..<count {
                if screen > 0 { app.buttons["showoff.pill.\(screen)"].firstMatch.tap() }
                usleep(700_000)
                app.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.42)).tap()
                shot(String(format: "walk_%02d_%d", sensor + 1, screen))
                usleep(900_000)
                XCTAssertEqual(selectedPill(), screen, "a tap on sensor \(sensor + 1) screen \(screen) must not navigate")
            }
            if sensor < screens.count - 1 {
                app.buttons["showoff.rail.next"].firstMatch.tap()
                usleep(600_000)
            }
        }
        XCTAssertEqual(sensorID, "21")
    }

    func testARDisplaysAnswerATap() {
        launch(["--ar", "1"])
        let close = app.buttons.matching(NSPredicate(format: "label CONTAINS[c] %@", "close")).firstMatch
        XCTAssertTrue(close.waitForExistence(timeout: 20))
        sleep(2)
        shot("ar_before_tap")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.45)).tap()
        XCTAssertTrue(app.descendants(matching: .any)["showoff.units"].waitForExistence(timeout: 3))
        shot("ar_after_tap")
    }

    func testShowOffFromDashboardAndBack() {
        // The real entry path: Dashboard button -> full-screen Show-Off -> close.
        launch()
        let entry = app.buttons["dashboard.showoff"]
        XCTAssertTrue(entry.waitForExistence(timeout: 15))
        entry.tap()
        XCTAssertTrue(app.buttons["showoff.pill.0"].waitForExistence(timeout: 8))
        let first = sensorID
        drag(from: CGVector(dx: 0.5, dy: 0.6), to: CGVector(dx: 0.5, dy: 0.3))   // next sensor
        sleep(1)
        XCTAssertNotEqual(sensorID, first)
        // After a swipe the screen must still take taps (not left disabled).
        app.buttons["showoff.pill.1"].firstMatch.tap()
        sleep(1)
        XCTAssertEqual(selectedPill(), 1)
        // Right rail steps back to the first sensor.
        app.buttons["showoff.rail.previous"].firstMatch.tap()
        sleep(1)
        XCTAssertEqual(sensorID, first)
        app.buttons["showoff.close"].firstMatch.tap()
        XCTAssertTrue(entry.waitForExistence(timeout: 5), "closing returns to the Dashboard")
        XCTAssertTrue(app.tabBars.firstMatch.exists || UIDevice.current.userInterfaceIdiom == .pad)
    }

    // MARK: Copy

    /// Opens the page copy menu and picks `item` (the "Copied" toast is checked in screenshots).
    private func copyViaMenu(_ item: String) {
        let menu = app.buttons["copy.menu"].firstMatch
        XCTAssertTrue(menu.waitForExistence(timeout: 10), "page has a copy menu")
        menu.tap()
        let entry = app.buttons[item].firstMatch
        XCTAssertTrue(entry.waitForExistence(timeout: 5), "\(item) is offered")
        entry.tap()
    }

    func testToolboxPagesCanCopyDataJSONAndAPI() {
        for id in ["network", "bluetooth", "nfc", "camera"] {
            launch(["--toolbox", id])
            let menu = app.buttons["copy.menu"].firstMatch
            XCTAssertTrue(menu.waitForExistence(timeout: 10), "\(id) page has a copy menu")
            for item in ["Copy displayed data", "Copy raw JSON", "Copy API name", "Copy everything"] {
                menu.tap()
                XCTAssertTrue(app.buttons[item].firstMatch.waitForExistence(timeout: 5), "\(id): \(item)")
                if item == "Copy raw JSON" {
                    app.buttons[item].firstMatch.tap()
                    usleep(300_000); shot("copy_toast_\(id)")
                } else {
                    // Dismiss the menu without choosing.
                    app.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.5)).tap()
                }
                sleep(1)
            }
            app.terminate()
        }
    }

    func testSensorPageCanCopyDisplayedDataAndRawJSON() {
        launch()
        let page = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'Thermal State'")).firstMatch
        for _ in 0..<8 where !page.exists || !page.isHittable { app.swipeUp() }
        shot("copy_dashboard_scrolled")
        XCTAssertTrue(page.waitForExistence(timeout: 10))
        page.tap()
        sleep(2); shot("copy_sensor_opened")
        copyViaMenu("Copy displayed data")
        sleep(2)
        copyViaMenu("Copy raw JSON")
        shot("copy_sensor_page")
    }

    /// Drives every copy action with pauses so a host-side `simctl pbpaste` loop can record
    /// what actually lands on the pasteboard (run with CLIPBOARD_TRAIL=1 only).
    func testCopyClipboardTrail() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["CLIPBOARD_TRAIL"] != nil)
        func menuItem(_ name: String) {
            let menu = app.buttons["copy.menu"].firstMatch
            XCTAssertTrue(menu.waitForExistence(timeout: 10))
            menu.tap()
            let item = app.buttons[name].firstMatch
            XCTAssertTrue(item.waitForExistence(timeout: 5), name)
            item.tap(); sleep(3)
        }
        func longPressRow(_ prefix: String, choose: String) {
            let row = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", prefix)).firstMatch
            XCTAssertTrue(row.waitForExistence(timeout: 10), prefix)
            row.press(forDuration: 1.2)
            let item = app.buttons[choose].firstMatch
            XCTAssertTrue(item.waitForExistence(timeout: 5), choose)
            item.tap(); sleep(3)
        }
        let items = ["Copy displayed data", "Copy raw JSON", "Copy API name", "Copy everything"]

        launch(["--toolbox", "network"])
        for i in items { menuItem(i) }
        let panel = app.buttons["Copy Overview data"].firstMatch
        XCTAssertTrue(panel.waitForExistence(timeout: 10)); panel.tap(); sleep(3)
        longPressRow("Link quality", choose: "Copy value")
        longPressRow("Link quality", choose: "Copy label & value")
        app.terminate()

        launch(["--toolbox", "camera"])
        for i in items { menuItem(i) }
        app.terminate()

        launch()
        let page = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'Thermal State'")).firstMatch
        for _ in 0..<8 where !page.exists || !page.isHittable { app.swipeUp() }
        page.tap()
        for i in items { menuItem(i) }
        longPressRow("Low Power Mode", choose: "Copy value")
    }

    // MARK: Depth

    func testDepthDemoShowsOverlayProbeAndExportsFiles() {
        // `--depth-demo` feeds a synthetic depth scene through the real publish/export path (the
        // simulator has no LiDAR / TrueDepth camera).
        launch(["--toolbox", "camera", "--depth-demo"])
        func element(_ id: String) -> XCUIElement { app.descendants(matching: .any).matching(identifier: id).firstMatch }

        let legend = element("camera.depth.legend")
        XCTAssertTrue(legend.waitForExistence(timeout: 15), "depth legend is shown over the preview")
        XCTAssertTrue(legend.label.contains("Center"), legend.label)
        XCTAssertTrue(legend.label.contains("absolute"), legend.label)
        sleep(1); shot("depth_overlay")

        // Tap-to-measure: tapping the preview puts a distance label on screen.
        let preview = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.25))
        preview.tap()
        sleep(1); shot("depth_probe")

        // Scroll the Depth tab down to the export buttons.
        let frameButton = element("camera.depth.exportFrame")
        for _ in 0..<10 where !(frameButton.exists && frameButton.isHittable) { drag(from: CGVector(dx: 0.5, dy: 0.92), to: CGVector(dx: 0.5, dy: 0.6)) }
        XCTAssertTrue(frameButton.exists, "export button reachable")
        liftAboveBottomEdge(frameButton)
        frameButton.tap()
        sleep(2); shot("depth_after_export_tap")
        let summary = element("camera.depth.summary")
        XCTAssertTrue(summary.waitForExistence(timeout: 10), "frame export finished")
        XCTAssertTrue(summary.label.contains("files"), summary.label)
        let share = element("camera.depth.share")
        XCTAssertTrue(share.waitForExistence(timeout: 5), "share sheet entry")
        shot("depth_export_frame")
        // The share sheet is the user's only route to the files — open it for real.
        liftAboveBottomEdge(share)
        sleep(1)
        share.tap()
        let sheetShown = app.otherElements["ActivityListView"].waitForExistence(timeout: 8)
            || app.navigationBars["UIActivityContentView"].waitForExistence(timeout: 2)
            || app.buttons["Copy"].waitForExistence(timeout: 2)
            || app.buttons["Close"].waitForExistence(timeout: 2)
        shot("depth_share_sheet")
        XCTAssertTrue(sheetShown, "the system share sheet opened")
        if app.buttons["Close"].exists { app.buttons["Close"].tap() } else { app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.05)).tap() }
        sleep(1)

        let photoButton = element("camera.depth.exportPhoto")
        for _ in 0..<10 where !(photoButton.exists && photoButton.isHittable) { drag(from: CGVector(dx: 0.5, dy: 0.6), to: CGVector(dx: 0.5, dy: 0.92)) }
        photoButton.tap()
        sleep(2)
        shot("depth_export_photo")
    }
}
