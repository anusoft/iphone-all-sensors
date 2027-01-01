import CoreLocation
import SceneKit
import XCTest
import SwiftUI
@testable import iPhoneSensors

final class SmokeTests: XCTestCase {
    @MainActor
    func testTargetsSupportAnyCoordinateAndExplicitFavorites() throws {
        let suite = "targets-" + UUID().uuidString
        let prefs = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { prefs.removePersistentDomain(forName: suite) }
        let targets = NavigationTargets(defaults: prefs)
        let pin = try XCTUnwrap(NavigationTarget.parse("−13.75°, 100.50°"))
        XCTAssertEqual(pin.latitude, -13.75)
        XCTAssertEqual(pin.longitude, 100.50)
        XCTAssertNotNil(NavigationTarget.parse("0 0"))
        XCTAssertNotNil(NavigationTarget.parse("-90, -180"))
        for invalid in ["", "181 14", "-91, 3", "45, 181", "NaN,0", "0 inf", "2 3 4", "Bangkok"] {
            XCTAssertNil(NavigationTarget.parse(invalid))
        }
        targets.set(pin, name: "  บ้าน ")
        let target = try XCTUnwrap(targets.selected)
        XCTAssertEqual(target.name, "บ้าน")
        targets.set(.init(latitude: .infinity, longitude: 0))
        XCTAssertEqual(targets.selected, target)
        targets.toggleFavorite(target)
        targets.clear()
        XCTAssertNil(targets.selected)
        let relaunched = NavigationTargets(defaults: prefs)
        XCTAssertEqual(relaunched.favorites, [target])
        XCTAssertNil(relaunched.selected)
        relaunched.reset()
        XCTAssertTrue(NavigationTargets(defaults: prefs).favorites.isEmpty)
    }

    func testTargetDirectionReferencesAndFreshness() throws {
        let now = Date()
        func sample(_ speed: Double = 3, _ age: Double = 0) -> CLLocation {
            CLLocation(coordinate: .init(latitude: 0, longitude: 179), altitude: 0, horizontalAccuracy: 5,
                       verticalAccuracy: -1, course: 135, speed: speed, timestamp: now.addingTimeInterval(-age))
        }
        let east = NavigationTarget(.init(latitude: 0, longitude: -179), name: "Across date line")
        let facing = try XCTUnwrap(TargetDirection(east, fix: sample(), heading: 30, now: now))
        XCTAssertEqual(facing.reference, .device)
        XCTAssertEqual(try XCTUnwrap(facing.rotation), 60, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(facing.bearing), 90, accuracy: 0.001)
        let travel = try XCTUnwrap(TargetDirection(east, fix: sample(), heading: nil, now: now))
        XCTAssertEqual(travel.reference, .course)
        XCTAssertEqual(try XCTUnwrap(travel.rotation), -45, accuracy: 0.001)
        let north = try XCTUnwrap(TargetDirection(east, fix: sample(0), heading: -1, now: now))
        XCTAssertEqual(north.reference, .north)
        XCTAssertEqual(north.bearing, north.rotation)
        XCTAssertNil(TargetDirection(east, fix: sample(1, 31), heading: 0, now: now))
        XCTAssertNil(TargetDirection(east, fix: nil, heading: 0, now: now))
        let here = NavigationTarget(sample().coordinate, name: "Here")
        XCTAssertNil(TargetDirection(here, fix: sample(), heading: 0, now: now)?.rotation)
        let antipode = NavigationTarget(.init(latitude: 0, longitude: -1), name: "Opposite")
        let undefined = try XCTUnwrap(TargetDirection(antipode, fix: sample(), heading: 0, now: now))
        XCTAssertNil(undefined.bearing)
        XCTAssertNil(undefined.rotation)
        XCTAssertFalse(undefined.nearby)
        XCTAssertEqual(TargetDirection.turn(to: 1, from: 359), 2)
        XCTAssertEqual(TargetDirection.turn(to: 358, from: 1), -3)
    }

    func testTransportMeasurementsAndMissingSamples() throws {
        var metrics = GPSTripMetrics()
        let start = Date()
        for index in 0...10 {
            let time = start.addingTimeInterval(10 * Double(index))
            let location = CLLocation(coordinate: .init(latitude: 13 + 0.001 * Double(index), longitude: 100),
                                      altitude: Double(index) * 10, horizontalAccuracy: 3, verticalAccuracy: 2,
                                      course: 0, speed: 11, timestamp: time)
            metrics.append(try XCTUnwrap(GPSTrailPoint(location, now: time)))
        }
        XCTAssertEqual(try XCTUnwrap(metrics.grade), 9.04, accuracy: 0.1)
        XCTAssertEqual(try XCTUnwrap(metrics.climb), 1, accuracy: 0.01)
        XCTAssertEqual(try XCTUnwrap(metrics.ascent), 100)
        XCTAssertEqual(try XCTUnwrap(metrics.kilometres.lastTime), 90.4, accuracy: 0.2)
        XCTAssertEqual(metrics.peakSpeed, 11)
        XCTAssertEqual(metrics.recentSpeeds.count, 7)
        metrics.interrupt()
        XCTAssertTrue(metrics.recentSpeeds.isEmpty)
        XCTAssertEqual(GPSNavigationEstimate.travelTime(distance: 150, speed: 3), 50)
        XCTAssertNil(GPSNavigationEstimate.travelTime(distance: 150, speed: 0.1))
        XCTAssertNil(GPSNavigationEstimate.travelTime(distance: 150, speed: nil))
        XCTAssertEqual(try XCTUnwrap(GPSNavigationEstimate.knots(1852 / 3600)), 1, accuracy: 0.001)
        XCTAssertNil(GPSNavigationEstimate.knots(-1))
    }

    /// Exercise one editor through consecutive window changes. Include both
    /// Duo displays, a narrow iPad tile and short landscape keyboard heights.
    @MainActor
    func testSignEditorReflowsWithoutLosingPreview() async throws {
        func stage(in view: UIView) -> SignScreen? {
            if let preview = view as? SignScreen { return preview }
            for child in view.subviews {
                if let preview = stage(in: child) { return preview }
            }
            return nil
        }
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive })
        let window = UIWindow(windowScene: scene)
        let parent = UIViewController()
        window.rootViewController = parent
        window.isHidden = false
        defer { window.isHidden = true }
        let host = UIHostingController(rootView: LightSignView(draftStore: SignDraftStore(directory: directory)))
        host.safeAreaRegions = []
        let root = try XCTUnwrap(host.view)
        parent.addChild(host)
        parent.view.addSubview(root)
        host.didMove(toParent: parent)
        try await Task.sleep(for: .milliseconds(150))
        for (width, height) in [(320, 470), (568, 260), (375, 526), (667, 280),
                                (466, 678), (678, 466), (669, 951), (951, 669),
                                (365, 351), (430, 287), (668, 140), (400, 1024),
                                (744, 1133), (1133, 744), (1032, 1376), (1376, 1032), (320, 470)] {
            root.frame = CGRect(x: 0, y: 0, width: width, height: height)
            root.setNeedsLayout()
            root.layoutIfNeeded()
            let screen = try XCTUnwrap(stage(in: root), "Preview missing at \(root.bounds)")
            let frame = root.convert(screen.bounds, from: screen)
            XCTAssertTrue(root.bounds.contains(frame), "Preview \(frame) outside \(root.bounds)")
            XCTAssertGreaterThan(frame.width, 100)
            XCTAssertGreaterThan(frame.height, 40)
            if width >= 560 && width > height {
                // The settings column caps its width on large iPads. The
                // centered pair can therefore have a slightly wider left pane.
                XCTAssertLessThan(frame.width, root.bounds.width / 2)
                XCTAssertLessThan(frame.midX, root.bounds.width / 3)
            } else {
                XCTAssertLessThan(frame.maxY, root.bounds.midY)
            }
        }
    }

    @MainActor
    func testSignFitsSplitWindowsWithoutTurningTheControls() {
        for viewport in [CGSize(width: 340, height: 935), .init(width: 951, height: 410),
                         .init(width: 730, height: 730), .init(width: 744, height: 1133)] {
            for turns in [-1, 0, 1, 2] {
                for wide in [false, true] {
                    let size = SignRotation.fittedSize(in: viewport, turns: turns, wide: wide)
                    XCTAssertEqual(size.width > size.height, wide)
                    XCTAssertLessThanOrEqual(turns.isMultiple(of: 2) ? size.width : size.height, viewport.width)
                    XCTAssertLessThanOrEqual(turns.isMultiple(of: 2) ? size.height : size.width, viewport.height)
                }
            }
            XCTAssertEqual(SignRotation.fittedSize(in: viewport, turns: 0, wide: nil), viewport)
        }
    }

    @MainActor
    func testSignLocksExactDirectionAcrossAllIPadRotations() {
        let directions: [UIInterfaceOrientation] = [.portrait, .landscapeRight, .portraitUpsideDown, .landscapeLeft]
        // Deliberately mismatch some window shapes with the physical display.
        for size in [CGSize(width: 340, height: 935), .init(width: 866, height: 400), .init(width: 560, height: 560)] {
            for (index, current) in directions.enumerated() {
                for mode in SignRotation.Mode.allCases {
                    let turns = SignRotation.fallbackTurns(mode: mode, locked: .portrait, size: size, orientation: current)
                    let displayed = directions[(index + turns + 4) % 4]
                    if mode == .auto { XCTAssertEqual(displayed, current) }
                    if mode == .lock { XCTAssertEqual(displayed, .portrait) }
                    if mode == .portrait { XCTAssertTrue(displayed.isPortrait) }
                    if mode == .landscape { XCTAssertTrue(displayed.isLandscape) }
                    if mode == .landscape && current.isLandscape || mode == .portrait && current.isPortrait {
                        XCTAssertEqual(turns, 0, "A matching interface should stay upright, even in a narrow tile")
                    }
                    let lock = SignRotation.direction(current, size: size, adding: turns)
                    XCTAssertEqual(lock, displayed)
                    for (nextIndex, next) in directions.enumerated() {
                        let adjustment = SignRotation.fallbackTurns(mode: .lock, locked: lock, size: size, orientation: next)
                        XCTAssertEqual(directions[(nextIndex + adjustment + 4) % 4], displayed)
                    }
                }
            }
        }
        XCTAssertEqual(SignRotation.fallbackTurns(mode: .landscape, locked: .portrait, size: .zero, orientation: .unknown), 0)
        XCTAssertEqual(SignRotation.fallbackTurns(mode: .portrait, locked: .portrait,
                                                  size: .init(width: 900, height: 400), orientation: .unknown), -1)
    }

    func testSignTrailTracesInnerContoursAndSeparateMarks() throws {
        var pixels = [UInt8](repeating: 0, count: 16 * 12 * 4)
        for y in 0..<12 {
            for x in 0..<16 {
                let outer = (1...9).contains(x) && (1...9).contains(y)
                let hole = (4...6).contains(x) && (4...6).contains(y)
                if (outer && !hole) || (x >= 12 && y <= 2) {
                    pixels[4 * (16 * y + x) + 3] = 255
                }
            }
        }
        let paths = try pixels.withUnsafeBytes { buffer in
            SignTrail.outlines(bytes: try XCTUnwrap(buffer.baseAddress), rowBytes: 64, pixels: [16, 12],
                               size: [1.6, 1.2], textWidth: 1.6, hue: 0.25)
        }
        XCTAssertEqual(paths.count, 3)
        for path in paths {
            XCTAssertEqual(path.points.first, path.points.last)
            XCTAssertEqual(path.hue, 0.25)
        }
    }

    func testSignTrailFollowsDrawingInOrderAndHandlesTaps() throws {
        let stroke = SignStroke(points: [.zero, .zero, CGPoint(x: 0.75, y: 0)], hue: 0.25, width: 0.04)
        let tap = SignStroke(points: [CGPoint(x: 0.5, y: 0.5)], hue: 0.85, width: 0.02)
        let dots = SignTrail.dots(SignTrail.drawing([stroke, tap], centerX: 0))
        let first = try XCTUnwrap(dots.first)
        XCTAssertEqual(first.point, SIMD4(-1, -0.5, 0, 0.25))
        XCTAssertEqual(first.style.y, 0.04)
        XCTAssertEqual(dots.last?.point, SIMD4(0, 0, 0, 0.85))
        XCTAssertGreaterThan(dots.count, 50)
        for (a, b) in zip(dots, dots.dropFirst().dropLast()) {
            XCTAssertLessThan(a.point.x, b.point.x)
            XCTAssertLessThan(a.point.z, b.point.z)
        }
        XCTAssertLessThan(SignTrail.dots(SignTrail.drawing(Array(repeating: stroke, count: 256),
                                                           centerX: 0)).count, 24_300)
    }

    func testSignLegacyDraftAndTrailLimits() async throws {
        let legacy = #"{"text":"ป้ายไฟ","fontName":"","size":0.65,"hue":0.51,"effect":"fire","motion":"left","speed":80,"strokes":[]}"#
        var sign = try JSONDecoder().decode(SignDesign.self, from: Data(legacy.utf8))
        XCTAssertEqual(sign.resolvedTrailLength, 0.35)
        XCTAssertEqual(sign.resolvedTrailSpeed, 1)
        XCTAssertEqual(SignEffect.allCases.map(\.material), (0..<24).map(Float.init))
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = SignDraftStore(directory: directory)
        sign.effect = .starTrail
        sign.resolvedTrailSpeed = 1.5
        sign.resolvedTrailLength = 0.7
        try await store.save(sign)
        for (length, speed) in [(0.0, 1.0), (1.5, 1), (0.5, 0), (0.5, 4)] {
            var invalid = sign
            invalid.trailLength = length
            invalid.trailSpeed = speed
            do {
                try await store.save(invalid)
                XCTFail("Invalid trail saved")
            } catch {
                let loaded = try await store.load()
                XCTAssertEqual(loaded, sign)
            }
        }
    }

    func testSignDraftKeepsThaiAndDrawing() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = SignDraftStore(directory: directory)
        var sign = SignDesign()
        sign.text = "ป้ายไฟ ✦ สวัสดี"
        sign.strokes = [SignStroke(points: [.zero, .init(x: 0.75, y: 1)], hue: 0.3, width: 0.04)]
        sign.motion = .up
        for effect in SignEffect.allCases {
            sign.effect = effect
            try await store.save(sign)
            let read = try await store.load()
            XCTAssertEqual(read, sign)
        }
        sign.strokes[0].points = [CGPoint(x: 2, y: 0.5)]
        do {
            try await store.save(sign)
            XCTFail("Out-of-bounds stroke persisted")
        } catch {
            let read = try await store.load()
            XCTAssertEqual(read?.strokes[0].points.count, 2)
        }
    }

    func testTapConversionUsesOneSampleAndDropsUnavailableValues() {
        let speed = SOUnitReading(.speed, value: 10)
        XCTAssertEqual(speed.text(in: .metric), "36.0 km/h")
        XCTAssertEqual(speed.text(in: .imperial), "22.4 mph")
        XCTAssertEqual(speed.text(in: .science), "10.00 m/s")
        XCTAssertEqual(SOUnitReading(.temperature, value: 2, delta: true).text(in: .imperial), "3.6°F")
        XCTAssertEqual(SOUnitReading(.speed, value: nil).text(in: .metric), "km/h")
        XCTAssertEqual(SOUnitReading(.acceleration, value: .nan).text(in: .science), "m/s²")
        XCTAssertEqual(SOUnitReading(.data, value: 1_073_741_824, digits: 3).text(in: .science), "1.000 GiB")
    }

    func testGPSActivitiesKeepTheOriginalMapAndResolveInEveryLanguage() {
        let gps = SOSensors.all[0]
        XCTAssertEqual(gps.variants[6], "MAP")
        XCTAssertEqual(gps.variants.count, 16)
        XCTAssertEqual(GPSActivity.allCases.count, 9)
        for language in AppLanguage.allCases {
            let names = gps.localizedVariants(language: language)
            XCTAssertEqual(Set(names).count, gps.variants.count)
            XCTAssertFalse(names.contains { $0.isEmpty || $0.contains("showoff.sensor.") })
        }
    }

    func testRideGateCrossingAndSignedMotion() {
        for ride in Ride.allCases where !ride.mirrorsDevice && ride.lane > 0 && ride != .starship {
            var gates = RideGates(ride)
            let target = gates.target
            XCTAssertLessThanOrEqual(abs(target.x), ride.lane)
            var start = RidePhysics()
            start.distance = gates.distance - 1
            start.lateral = target.x - gates.radius * 1.1
            var end = start
            end.distance += 2
            end.lateral = target.x + gates.radius * 1.1
            XCTAssertTrue(gates.cross(from: start, to: end), ride.rawValue)
            XCTAssertFalse(gates.cross(from: start, to: end), ride.rawValue)
            XCTAssertGreaterThan(gates.target.x, 0)
            start = end
            end.distance = gates.distance + 0.01
            end.lateral = -ride.lane
            XCTAssertFalse(gates.cross(from: start, to: end), ride.rawValue)
            XCTAssertEqual(gates.index, 2)
        }
        var signal = AccelerationState()
        XCTAssertNil(signal.pushG)
        signal.update(old: 0, speed: 1, limit: 6, dt: 0.02, power: true, brake: false, measured: [0,0,-0.32])
        XCTAssertEqual(signal.pushG, 0.32)
        signal.update(old: 1, speed: 0, limit: 6, dt: 0.02, power: false, brake: true, measured: [0,0,0.2])
        XCTAssertEqual(signal.pushG, -0.2)
        signal.rings = 3
        XCTAssertEqual(signal.points, 150)
        var controller = RideController()
        let neutral = simd_quatf(angle: 0, axis: [0,0,1])
        _ = controller.steer(neutral, screen: .portrait, mode: .wheel, sensitivity: 1, dt: 0.03)
        _ = controller.steer(simd_quatf(angle: -.pi/6, axis: [0,0,1]), screen: .portrait, mode: .wheel, sensitivity: 1, dt: 0.03)
        XCTAssertEqual(controller.steeringDegrees ?? 0, 30, accuracy: 0.01)
        _ = controller.steer(nil, screen: .portrait, mode: .wheel, sensitivity: 1, dt: 0.03)
        XCTAssertNil(controller.steeringDegrees)
    }

    /// Exercise the app's orientation mask independently of simulator posture.
    /// A resizable scene can keep its current aspect ratio when the device turns.
    @MainActor
    func testWindowAcceptsLandscapeAndPortrait() async throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }.first { $0.activationState == .foregroundActive })
        let window = try XCTUnwrap(scene.windows.first { $0.isKeyWindow })
        let initial = scene.effectiveGeometry.interfaceOrientation
        // On iPad the system owns rotation. testDashboardAndInstrumentsRotate
        // turns the device, then this host can check each resulting window.
        let pad = scene.traitCollection.userInterfaceIdiom == .pad
        let presenter = try XCTUnwrap(window.rootViewController)
        let pipelines = UIHostingController(rootView: NavigationStack { AIPipelinesHubView() })
        pipelines.modalPresentationStyle = .fullScreen
        defer {
            if pipelines.presentingViewController != nil { pipelines.dismiss(animated: false) }
            if !pad && initial != .unknown {
                scene.requestGeometryUpdate(.iOS(interfaceOrientations: .init(rawValue: 1 << initial.rawValue)))
            }
        }
        let rotations: [(UIInterfaceOrientationMask, UIInterfaceOrientation)] = pad ? [(.all, initial)] : [
            (.landscapeLeft, .landscapeLeft), (.landscapeRight, .landscapeRight), (.portrait, .portrait)
        ]
        for (mask, expected) in rotations {
            if pad || expected == .landscapeRight {
                presenter.present(pipelines, animated: false)
                try await Task.sleep(for: .milliseconds(300))
            }
            if !pad {
                scene.requestGeometryUpdate(.iOS(interfaceOrientations: mask)) { error in
                    XCTFail("Scene rejected rotation: \(error)")
                }
            }
            for _ in 0..<50 {
                if scene.effectiveGeometry.interfaceOrientation == expected { break }
                try await Task.sleep(for: .milliseconds(100))
            }
            XCTAssertEqual(scene.effectiveGeometry.interfaceOrientation, expected)
            try await Task.sleep(for: .milliseconds(500))
            let bounds = window.bounds
            XCTAssertGreaterThan(min(bounds.width, bounds.height), 0)
            if pad || expected != .landscapeLeft {
                XCTAssertEqual(pipelines.view.bounds.width, bounds.width, accuracy: 1)
                XCTAssertEqual(pipelines.view.bounds.height, bounds.height, accuracy: 1)
            }
            if pad, let wide = ProcessInfo.processInfo.environment["PREVIEW_LANDSCAPE"] {
                XCTAssertEqual(bounds.width > bounds.height, wide == "1")
            }
            let image = UIGraphicsImageRenderer(bounds: bounds).image { _ in
                window.drawHierarchy(in: bounds, afterScreenUpdates: true)
            }
            let attachment = XCTAttachment(image: image)
            attachment.name = "Window-\(expected.rawValue)-\(Int(bounds.width))x\(Int(bounds.height))"
            attachment.lifetime = .keepAlways
            add(attachment)
        }
    }

    @MainActor
    func testResponsiveCardRowsAndInstrumentCanvas() {
        let rows = CardRows(minimum: 312, spacing: 16)
        XCTAssertEqual(rows.columns(width: .greatestFiniteMagnitude, count: 3), 3)
        XCTAssertEqual(rows.columns(width: 639, count: 4), 1)
        XCTAssertEqual(rows.columns(width: 640, count: 4), 2)
        XCTAssertEqual(rows.columns(width: 1280, count: 2), 2)
        XCTAssertEqual(CardRows(minimum: .infinity, spacing: 16).columns(width: 1366, count: 8), 1)
        XCTAssertLessThan(InstrumentCanvas(size: CGSize(width: 390, height: 700)).width, 660)
        XCTAssertGreaterThanOrEqual(InstrumentCanvas(size: CGSize(width: 536, height: 230)).width, 660)
        XCTAssertGreaterThanOrEqual(InstrumentCanvas(size: CGSize(width: 780, height: 550)).width, 660)
        XCTAssertGreaterThanOrEqual(InstrumentCanvas(size: CGSize(width: 790, height: 286)).scale, 0.8)
        for width in stride(from: 240, through: 1400, by: 20) {
            for height in stride(from: 140, through: 1300, by: 20) {
                let size = CGSize(width: width, height: height)
                let canvas = InstrumentCanvas(size: size)
                XCTAssertGreaterThan(canvas.scale, 0)
                XCTAssertLessThanOrEqual(canvas.width * canvas.scale, size.width + 0.01)
                XCTAssertEqual(canvas.height * canvas.scale, size.height, accuracy: 0.01)
                XCTAssertGreaterThanOrEqual(canvas.height, canvas.width >= 660 ? 341.99 : 559.99)
            }
        }
    }

    @MainActor
    func testResizeKeepsAllCardsInTheLayout() {
        let cards = AdaptiveCardGrid(minWidth: 290, spacing: 12) {
            Color.blue.frame(height: 72)
            Color.green.frame(height: 96)
            Color.orange.frame(height: 50)
        }
        let host = UIHostingController(rootView: cards)
        // Resize a single hierarchy, including the two Duo display sizes and
        // narrow split windows. The incomplete last row must keep its height.
        for width in [320, 466, 678, 669, 951, 1024, 1366, 540, 320] {
            let size = host.sizeThatFits(in: CGSize(width: width, height: 2000))
            XCTAssertEqual(size.width, CGFloat(width), accuracy: 1)
            let expected: CGFloat = width < 592 ? 242 : (width < 894 ? 158 : 96)
            XCTAssertEqual(size.height, expected, accuracy: 1)
        }
    }

    @MainActor
    func testPanelReflowUsesAvailableWidthAndRespectsLargeText() {
        let panels = AdaptivePanelGrid(minWidth: 290, maximumColumns: 2, spacing: 12) {
            Color.blue.frame(height: 72)
            Color.green.frame(height: 96)
            Color.orange.frame(height: 50)
        }
        let host = UIHostingController(rootView: panels.dynamicTypeSize(.large))
        for width: CGFloat in [320, 466, 592, 678, 951, 1366, 390] {
            let size = host.sizeThatFits(in: CGSize(width: width, height: 2_000))
            XCTAssertEqual(size.width, width, accuracy: 1)
            XCTAssertEqual(size.height, width < 592 ? 242 : 134, accuracy: 1)
        }
        host.rootView = panels.dynamicTypeSize(.accessibility2)
        XCTAssertEqual(host.sizeThatFits(in: CGSize(width: 1024, height: 2_000)).height, 242, accuracy: 1)
    }

    /// A fast way to inspect every rendered page in both orientations. Only
    /// the test host uses the simulator demo feed. Map data comes from simctl.
    @MainActor
    func testShowOffRegistryAndOptionalPreviews() async throws {
        let screens = SOSensors.all.flatMap { sensor in sensor.variants.indices.map { (sensor.id, $0) } }
        XCTAssertEqual(screens.count, 85)
        #if targetEnvironment(simulator)
        let environment = ProcessInfo.processInfo.environment
        guard let path = environment["SHOW_OFF_PREVIEWS"] ?? environment["SENSOR_DETAIL_PREVIEWS"] else { return }
        let folder = URL(fileURLWithPath: path)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive })
        let window = try XCTUnwrap(scene.windows.first { $0.isKeyWindow })
        let root = try XCTUnwrap(window.rootViewController)
        let sensors = SensorManager()
        let localization = LocalizationManager()
        let feed = DemoSensorFeed()
        sensors.environmentManager.subscribeToMotionAltitude(sensors.motionManager)
        sensors.locationManager.startUpdates()
        sensors.systemManager.startUpdates()
        feed.start(sensors)
        let log = LoggingService()
        let theme = ThemeManager()
        let diagnostics = DiagnosticManager()
        let recorder = SensorRecorder()
        let router = ScreenshotRouter()
        let details: [() -> AnyView] = [
            { AnyView(LocationDetailView()) }, { AnyView(HeadingDetailView()) },
            { AnyView(AccelerometerDetailView()) }, { AnyView(GyroscopeDetailView()) },
            { AnyView(MagnetometerDetailView()) }, { AnyView(DeviceMotionDetailView()) },
            { AnyView(AltimeterDetailView()) }, { AnyView(BarometerDetailView()) },
            { AnyView(PedometerDetailView()) }, { AnyView(ActivityDetailView()) },
            { AnyView(BatteryDetailView()) }, { AnyView(ThermalDetailView()) },
            { AnyView(DiskDetailView()) }, { AnyView(MemoryDetailView()) },
            { AnyView(ProcessorDetailView()) }, { AnyView(BluetoothDetailView()) },
            { AnyView(NetworkDetailView()) }, { AnyView(CameraDetailView()) },
            { AnyView(LightDetailView()) }, { AnyView(ProximityDetailView()) },
            { AnyView(TorchDetailView()) }
        ]
        XCTAssertEqual(details.count, SOSensors.all.count)
        var previews: [(name: String, make: () -> AnyView)] = []
        if environment["SHOW_OFF_PREVIEWS"] != nil {
            let selected = environment["SHOW_OFF_SENSOR"]
            for (id, index) in screens {
                if let selected, id != selected { continue }
                previews.append((String(format: "%@-%02d", id, index), {
                    AnyView(ShowOffMode(initialSensorID: id, initialVariant: index, showsTutorial: false))
                }))
            }
        }
        if environment["SENSOR_DETAIL_PREVIEWS"] != nil {
            for (i, makeDetail) in details.enumerated() {
                previews.append(("detail-" + SOSensors.all[i].id, { AnyView(NavigationStack { makeDetail() }) }))
            }
            previews.append(("dashboard", { AnyView(DashboardView()) }))
            previews.append(("tools", { AnyView(NavigationStack { ToolboxHubView() }) }))
            previews.append(("system", { AnyView(SystemInfoView().environment(\.systemSection, .constant(.device))) }))
            previews.append(("environment", { AnyView(EnvironmentView().environment(\.systemSection, .constant(.environment))) }))
            previews.append(("diagnostics", { AnyView(DiagnosticView().environment(\.systemSection, .constant(.diagnostics))) }))
            previews.append(("health", { AnyView(HealthView()) }))
            previews.append(("logger", { AnyView(LoggerOverviewView()) }))
        }
        func page(_ name: String, _ screen: AnyView) -> some View {
            screen.id(name)
                .environmentObject(sensors.healthManager)
                .environmentObject(log)
                .environmentObject(theme)
                .environmentObject(diagnostics)
                .environmentObject(recorder)
                .environmentObject(router)
                .environmentObject(sensors)
                .environmentObject(sensors.motionManager)
                .environmentObject(sensors.locationManager)
                .environmentObject(sensors.environmentManager)
                .environmentObject(sensors.systemManager)
                .environmentObject(sensors.connectivityManager)
                .environmentObject(sensors.cameraManager)
                .environmentObject(localization)
        }
        let first = try XCTUnwrap(previews.first, "No matching preview for the requested sensor")
        let host = UIHostingController(rootView: page(first.name, first.make()))
        host.modalPresentationStyle = .fullScreen
        await withCheckedContinuation { continuation in
            root.present(host, animated: false) { continuation.resume() }
        }
        defer {
            feed.stop()
            sensors.locationManager.stopUpdates()
            sensors.systemManager.stopUpdates()
            if host.presentingViewController != nil { host.dismiss(animated: false) }
        }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        func orient(wide: Bool) async throws {
            let requested: UIInterfaceOrientation = wide ? .landscapeRight : .portrait
            scene.requestGeometryUpdate(.iOS(interfaceOrientations: wide ? .landscapeRight : .portrait)) { error in
                XCTFail("Preview rotation failed: \(error)")
            }
            for _ in 0..<50 {
                if scene.effectiveGeometry.interfaceOrientation == requested { break }
                try await Task.sleep(for: .milliseconds(100))
            }
            XCTAssertEqual(scene.effectiveGeometry.interfaceOrientation, requested)
            try await Task.sleep(for: .milliseconds(650))
        }
        // iPadOS rejects programmatic orientation changes in resizable
        // windows. Capture the current window once per device orientation.
        let pad = scene.traitCollection.userInterfaceIdiom == .pad
        let currentWide = window.bounds.width > window.bounds.height
        let requestedWide = environment["PREVIEW_LANDSCAPE"].map { $0 == "1" } ?? currentWide
        for wide in pad ? [requestedWide] : [false, true] {
            if !pad { try await orient(wide: wide) }
            let size = host.view.bounds.size
            guard (size.width > size.height) == wide else {
                return XCTFail("Preview window has the wrong aspect ratio: \(size)")
            }
            let renderer = UIGraphicsImageRenderer(size: size, format: format)
            for (name, makePage) in previews {
                host.rootView = page(name, makePage())
                let wait = name == "01-02" ? 1500 : name.hasPrefix("01-") ? 480 : 160
                try await Task.sleep(for: .milliseconds(wait))
                try autoreleasepool {
                    let data = renderer.jpegData(withCompressionQuality: 0.88) { _ in
                        host.view.drawHierarchy(in: host.view.bounds, afterScreenUpdates: true)
                    }
                    let prefix = wide ? "wide-" : "tall-"
                    try data.write(to: folder.appendingPathComponent(prefix + name + ".jpg"))
                }
            }
        }
        // Avoid issuing geometry requests during dismissal. UIKit temporarily
        // limits supported orientations to the outgoing controller's orientation.
        if !pad { try await orient(wide: false) }
        await withCheckedContinuation { continuation in
            host.dismiss(animated: false) { continuation.resume() }
        }
        #endif
    }

    @MainActor
    func testControllerCadenceAndPedalRange() {
        let motion = MotionSensorManager()
        let a = UUID(), b = UUID()
        XCTAssertEqual(motion.controllerInterval, 0.1)
        motion.setControllerActive(true, id: a)
        motion.setControllerActive(true, id: b)
        XCTAssertEqual(motion.controllerInterval, 1.0 / 60)
        motion.setControllerActive(false, id: a)
        XCTAssertEqual(motion.controllerInterval, 1.0 / 60)
        motion.setThrottle(true)
        XCTAssertEqual(motion.controllerInterval, 0.5)
        motion.setThrottle(false)
        XCTAssertEqual(motion.controllerInterval, 1.0 / 60)
        motion.setControllerActive(false, id: b)
        XCTAssertEqual(motion.controllerInterval, 0.1)
        XCTAssertEqual(Pedal.amount(0), 1)
        XCTAssertEqual(Pedal.amount(36), 0.2)
        XCTAssertEqual(Pedal.amount(-60), 1.65)
    }

    func testSteeringModesAndRecenter() {
        let flat = simd_quatf(angle: 0, axis: [0,0,1])
        let roll = simd_quatf(angle: -0.45, axis: [0,0,1])
        let yaw = simd_quatf(angle: -0.45, axis: [0,1,0])
        var input = RideController()
        func steer(_ q: simd_quatf?, _ mode: SteeringMode, _ screen: UIInterfaceOrientation = .portrait) -> SIMD2<Float> {
            input.steer(q, screen: screen, mode: mode, sensitivity: 1, dt: 0.05)
        }
        XCTAssertEqual(steer(flat, .wheel), .zero)
        XCTAssertEqual(steer(yaw, .wheel).x, 0, accuracy: 0.001)
        XCTAssertGreaterThan(steer(roll, .wheel).x, 0.3)
        XCTAssertEqual(steer(roll, .touch), .zero)
        XCTAssertEqual(steer(flat, .aim), .zero)
        XCTAssertGreaterThan(steer(yaw, .aim).x, 0.3)
        XCTAssertEqual(steer(roll, .aim, .landscapeLeft), .zero)
        XCTAssertEqual(steer(nil, .wheel), .zero)
        XCTAssertEqual(steer(yaw, .wheel), .zero)
        XCTAssertEqual(RideController.axis(0.035, sensitivity: 1.8), 0)
        XCTAssertGreaterThan(RideController.axis(0.25, sensitivity: 1.8), RideController.axis(0.25, sensitivity: 0.65))
        XCTAssertEqual(RideController.axis(.nan, sensitivity: 1), 0)
    }

    func testControllerTargetsAndPedals() {
        var gauge = SteeringGauge()
        let left = SIMD2<Float>(gauge.target, 0)
        for _ in 0..<20 { gauge.update(left, touch: true, moving: false, enabled: true, dt: 0.05) }
        XCTAssertEqual(gauge.hits, 0)
        for _ in 0..<20 { gauge.update(left, touch: true, moving: true, enabled: true, dt: 0.05) }
        XCTAssertEqual(gauge.hits, 1)
        XCTAssertGreaterThan(gauge.target, 0)
        var low = RidePhysics(), high = RidePhysics()
        low.advance(.photon, dt: 0.05, steer: 0, push: 0, powered: true, brake: false, pedal: 0.2)
        high.advance(.photon, dt: 0.05, steer: 0, push: 0, powered: true, brake: false, pedal: 1.65)
        XCTAssertGreaterThan(high.speed, low.speed)
        low.speed = 10
        high.speed = 10
        low.advance(.photon, dt: 0.05, steer: 0, push: 0, powered: true, brake: true, pedal: 0.2)
        high.advance(.photon, dt: 0.05, steer: 0, push: 0, powered: true, brake: true, pedal: 1.65)
        XCTAssertLessThan(high.speed, low.speed)
    }

    func testUnitSystemsConvertEveryQuantityAndCycleBackToTheStart() {
        XCTAssertEqual(SOUnitSystem.metric.next, .imperial)
        XCTAssertEqual(SOUnitSystem.metric.next.next.next, .metric)

        // One reading, three systems. `digits` is what the metric unit shows.
        XCTAssertEqual(SOUnitSystem.allCases.map { SOU.text(10, .speed, digits: 0, in: $0) },
                       ["36 km/h", "22 mph", "10.0 m/s"])
        XCTAssertEqual(SOUnitSystem.allCases.map { SOU.text(100, .length, digits: 0, in: $0) },
                       ["100 m", "328 ft", "100 m"])
        XCTAssertEqual(SOUnitSystem.allCases.map { SOU.text(1609.344, .distance, digits: 2, in: $0) },
                       ["1.61 km", "1.00 mi", "1609 m"])
        XCTAssertEqual(SOUnitSystem.allCases.map { SOU.text(100, .pressure, digits: 1, in: $0) },
                       ["1000.0 hPa", "29.53 inHg", "100.00 kPa"])
        XCTAssertEqual(SOUnitSystem.allCases.map { SOU.text(100, .temperature, digits: 0, in: $0) },
                       ["100°C", "212°F", "373 K"])
        XCTAssertEqual(SOUnitSystem.allCases.map { SOU.text(1, .acceleration, digits: 2, in: $0) },
                       ["1.00 g", "32.2 ft/s²", "9.8 m/s²"])
        XCTAssertEqual(SOUnitSystem.allCases.map { SOU.text(.pi, .rotation, digits: 0, in: $0) },
                       ["180°/s", "30.0 rpm", "3.14 rad/s"])
        XCTAssertEqual(SOUnitSystem.allCases.map { SOU.text(0.5, .climb, signed: true, in: $0) },
                       ["+0.5 m/s", "+98 ft/min", "+0.50 m/s"])
        XCTAssertEqual(SOUnitSystem.allCases.map { SOU.text(180, .angle, digits: 0, signed: true, in: $0) },
                       ["+180°", "+180°", "+3.14 rad"])
        XCTAssertEqual(SOUnitSystem.allCases.map { SOU.text(48.5, .field, digits: 1, in: $0) },
                       ["48.5 μT", "485 mG", "48500 nT"])
        XCTAssertEqual(SOUnitSystem.allCases.map { SOU.text(1000, .illuminance, digits: 0, in: $0) },
                       ["1000 lux", "92.9 fc", "1000 lux"])
        XCTAssertEqual(SOUnitSystem.allCases.map { SOU.text(80, .bitrate, digits: 0, in: $0) },
                       ["80 Mbps", "10 MB/s", "10 MiB/s"])
        XCTAssertEqual(SOU.bytes(2_147_483_648, in: .science), "2.00 GiB")
        // Memory arrives as UInt64 and storage as Int64; both must keep their size.
        XCTAssertEqual(SOU.bytes(UInt64(8) << 30, binary: true, in: .science), "8.00 GiB")
        XCTAssertEqual(SOU.bytes(Int64(3) << 30, in: .science), "3.00 GiB")
        XCTAssertEqual(SOU.bytes(UInt64(8) << 30, binary: true, in: .imperial).filter(\.isNumber), "8192")
        XCTAssertEqual(SOU.bytes(UInt64?.none, in: .metric), SOU.missing)
        // Whole megabytes, so three of them fit one ticker bar.
        XCTAssertEqual(SOU.bytes(2_000_400_000, in: .imperial).filter(\.isNumber), "2000")
        XCTAssertTrue(SOU.bytes(2_000_400_000, in: .imperial).hasSuffix(" MB"))

        // A difference is scaled but never offset; an accuracy is never negative.
        XCTAssertEqual(SOU.text(1, .temperature, delta: true, in: .imperial), "1.8°F")
        XCTAssertEqual(SOU.accuracy(5, .length, digits: 0, in: .imperial), "±16 ft")
        XCTAssertEqual(SOU.accuracy(-1, .length, in: .metric), SOU.missing)
        // No reading stays a dash in every system.
        for system in SOUnitSystem.allCases {
            XCTAssertEqual(SOU.text(nil, .speed, in: system), SOU.missing)
            XCTAssertEqual(SOU.value(.nan, .pressure, in: system), SOU.missing)
        }
        // Every unit converts back to the reading it came from.
        for quantity in SOQuantity.allCases {
            for system in SOUnitSystem.allCases {
                let unit = quantity.unit(in: system)
                XCTAssertGreaterThan(unit.factor, 0)
                XCTAssertFalse(unit.symbol.isEmpty)
                XCTAssertEqual((unit.convert(12.5) - unit.offset) / unit.factor, 12.5, accuracy: 1e-9)
            }
        }
    }

    func testScalesStepOnRoundNumbersInEveryUnitSystem() {
        // Metric steps stay as they were; other systems get the nearest 1, 2 or 5.
        XCTAssertEqual(SOU.step(5, .length, in: .metric), 5, accuracy: 1e-9)
        XCTAssertEqual(SOU.step(5, .length, in: .imperial), 20, accuracy: 1e-9)      // 16.4 ft
        XCTAssertEqual(SOU.step(10, .length, in: .imperial), 50, accuracy: 1e-9)     // 32.8 ft
        XCTAssertEqual(SOU.step(1, .length, in: .imperial), 5, accuracy: 1e-9)       // 3.28 ft
        XCTAssertEqual(SOU.step(5 / 3.6, .speed, in: .metric), 5, accuracy: 1e-9)
        XCTAssertEqual(SOU.step(5 / 3.6, .speed, in: .imperial), 2, accuracy: 1e-9)  // 3.1 mph
        XCTAssertEqual(SOU.step(5 / 3.6, .speed, in: .science), 1, accuracy: 1e-9)   // 1.39 m/s
        XCTAssertEqual(SOU.step(0.03, .length, in: .metric), 0.02, accuracy: 1e-12)

        XCTAssertEqual(SOU.tick(40.000001, step: 20), "40")
        XCTAssertEqual(SOU.tick(-0.0000001, step: 5), "0")
        XCTAssertEqual(SOU.tick(5, step: 5, signed: true), "+5")
        XCTAssertEqual(SOU.tick(0.3, step: 0.1), "0.3")

        XCTAssertEqual(ARSpeedGauge.fullScale(300, in: .metric), 300, accuracy: 1e-9)
        XCTAssertEqual(ARSpeedGauge.fullScale(300, in: .imperial), 200, accuracy: 1e-9)
        XCTAssertEqual(ARSpeedGauge.fullScale(300, in: .science), 100, accuracy: 1e-9)
    }

    func testUnitChoiceIsStoredAndLabelsNameTheUnitInUse() throws {
        let suite = "so.units.test"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        let units = SOUnits(defaults: defaults)
        XCTAssertEqual(units.system, .metric)
        units.cycle()
        XCTAssertEqual(SOUnits(defaults: defaults).system, .imperial)
        defaults.removePersistentDomain(forName: suite)

        let saved = SOUnits.shared.system
        defer { SOUnits.shared.system = saved }
        SOUnits.shared.system = .imperial
        // The unit keeps its case, the rest is upper-cased, the translation is kept.
        XCTAssertEqual(SOText.label("Ground Speed · km/h", unit: .speed, language: .english), "GROUND SPEED · mph")
        XCTAssertEqual(SOText.label("ALTITUDE · m (MSL)", unit: .length, language: .english), "ALTITUDE · ft (MSL)")
        XCTAssertEqual(SOText.label("SPEED · km/h · session time %@", unit: .speed, part: 1, language: .english,
                                    arguments: ["1:05"]), "SPEED · mph · SESSION TIME 1:05")
        XCTAssertEqual(SOText.label("Field Strength · μT", unit: .field, language: .spanish), "INTENSIDAD DE CAMPO · mG")
        SOUnits.shared.system = .metric
        XCTAssertEqual(SOText.label("Field Strength · μT", unit: .field, language: .english), "FIELD STRENGTH · μT")
        XCTAssertEqual(SOText.label("Attitude Indicator", unit: nil, language: .english), "ATTITUDE INDICATOR")
    }

    func testPulseReachesFartherComponentsLaterAndBurstsAreRepeatable() {
        XCTAssertEqual(SOWave.delay(distance: 0), 0)
        XCTAssertLessThan(SOWave.delay(distance: 100), SOWave.delay(distance: 400))
        XCTAssertEqual(SOWave.delay(distance: 100_000), SOWave.maxDelay)

        let size = CGSize(width: 400, height: 800)
        let pulse = SOPulse(id: 7, origin: CGPoint(x: 200, y: 400), size: size, combo: 1, flips: true, light: false)
        let touched = SOWave(pulse: pulse, frame: CGRect(x: 150, y: 380, width: 100, height: 40))
        let far = SOWave(pulse: pulse, frame: CGRect(x: 150, y: 20, width: 100, height: 40))
        XCTAssertGreaterThan(touched.power, far.power)
        XCTAssertGreaterThan(far.delay, touched.delay)
        // A component straight above the tap leans about the horizontal axis.
        XCTAssertEqual(far.axisX, 1, accuracy: 1e-6)
        XCTAssertEqual(far.axisY, 0, accuracy: 1e-6)
        // No pulse, or a view not laid out yet: nothing moves.
        XCTAssertEqual(SOWave(pulse: nil, frame: CGRect(x: 0, y: 0, width: 10, height: 10)).power, 0)
        XCTAssertEqual(SOWave(pulse: pulse, frame: .zero).power, 0)

        for index in 0..<64 {
            let value = SOBurst.noise(7, index, 3)
            XCTAssertEqual(value, SOBurst.noise(7, index, 3))
            XCTAssertTrue((0..<1).contains(value))
        }
        XCTAssertLessThan(SOBurst.sparkCount(combo: 1, light: false), SOBurst.sparkCount(combo: 5, light: false))
        XCTAssertLessThanOrEqual(SOBurst.sparkCount(combo: 99, light: false), 64)
        XCTAssertLessThan(SOBurst.sparkCount(combo: 5, light: true), SOBurst.sparkCount(combo: 1, light: false))
    }

    func testInputScaleIsIdentityAtOneAndFiniteAtEveryMass() {
        XCTAssertEqual(ControlScale.decade(0.2), 1)
        XCTAssertEqual(ControlScale.decade(4), 10)
        XCTAssertEqual(ControlScale.decade(80), 100)
        XCTAssertEqual(ControlScale.decade(9e9), 1000)
        XCTAssertEqual(ControlScale.decade(.nan), 1)
        let one = ControlScale(ride: .phone, choice: .auto)
        XCTAssertEqual(one.push, 1)
        XCTAssertEqual(one.touch, 1)
        XCTAssertEqual(one.lag, 0)
        // Below the gate nothing moves. Above it the reading is passed whole, in m/s².
        XCTAssertEqual(one.acceleration(0.03), 0)
        XCTAssertEqual(one.acceleration(0.5), 0.5 * 9.80665, accuracy: 0.0001)
        XCTAssertEqual(one.acceleration([0.5, -9, .nan]), [0.5 * 9.80665, -2 * 9.80665, 0])
        XCTAssertEqual(ControlScale(push: 100, touch: 1).acceleration(0.5), 50 * 9.80665, accuracy: 0.01)
        XCTAssertEqual(one.travel(points: 163, pad: false), 0.0254, accuracy: 0.00001)
        XCTAssertEqual(ControlScale(push: 1, touch: 100).travel(points: 132, pad: true), 2.54, accuracy: 0.001)

        // A 0.25 g push for 0.2 s is 0.49 m/s of hand speed. The virtual phone matches it,
        // and gives it back when the hand stops.
        var physics = RidePhysics()
        var stroke = RideStroke()
        var time = 0.0
        func hold(_ g: Double, _ seconds: Double, ride: Ride = .phone, scale: ControlScale? = nil) {
            for _ in 0..<Int((seconds * 60).rounded()) {
                stroke.advance(ride, physics: &physics, dt: 1 / 60, steer: 0, climb: 0, power: true, brake: false,
                               sample: (time, -g), scale: scale)
                time += 1 / 60
            }
        }
        hold(0, 1 / 60)
        hold(0.25, 0.2)
        XCTAssertEqual(Double(physics.speed), stroke.peak ?? 0, accuracy: 0.002)
        XCTAssertEqual(physics.speed, 0.49, accuracy: 0.01)
        hold(-0.25, 0.2)
        XCTAssertEqual(physics.speed, 0, accuracy: 0.002)

        // A real stroke ends softly. A hard push with a long tail below the gate
        // still comes to rest once the hand has been quiet for a moment.
        hold(0.5, 0.1)
        XCTAssertGreaterThan(physics.speed, 0.4)
        hold(-0.03, 0.3)
        XCTAssertEqual(physics.speed, 0)
        // Pulling first and then returning never leaves the phone running forward.
        hold(-0.3, 0.1)
        XCTAssertEqual(physics.speed, 0)
        hold(0.3, 0.1)
        XCTAssertEqual(physics.speed, 0, accuracy: 0.002)
        // The scale multiplies the mirrored speed too.
        physics = RidePhysics()
        stroke = RideStroke()
        hold(0, 1 / 60)
        hold(0.1, 0.1, scale: ControlScale(push: 10, touch: 10))
        XCTAssertEqual(Double(physics.speed), (stroke.peak ?? 0) * 10, accuracy: 0.01)

        // The same stroke at ×10 on a massless object adds ten times the speed.
        physics = RidePhysics()
        stroke = RideStroke()
        hold(0, 1 / 60, ride: .photon)
        hold(0.25, 0.2, ride: .photon, scale: ControlScale(push: 10, touch: 10))
        XCTAssertEqual(stroke.extraSpeed, 4.9, accuracy: 0.25)

        for ride in Ride.allCases {
            let scale = ControlScale(ride: ride, choice: .auto)
            XCTAssertTrue([1, 10, 100, 1000].contains(scale.push), ride.rawValue)
            XCTAssertTrue([1, 10, 100, 1000].contains(scale.touch), ride.rawValue)
            XCTAssertTrue((0...0.36).contains(scale.lag), ride.rawValue)
            var p = RidePhysics()
            for _ in 0..<60 {
                p.advance(ride, dt: 1 / 60, steer: 0, push: ControlScale(push: 1000, touch: 1).acceleration(2),
                          powered: true, brake: false, lag: scale.lag)
            }
            XCTAssertTrue(p.speed.isFinite && p.speed <= ride.topSpeed && p.speed > 0, ride.rawValue)
        }
        XCTAssertEqual(ControlScale(ride: .taxi, choice: .auto).push, 10)
        XCTAssertEqual(ControlScale(ride: .taxi, choice: .auto).touch, 100)
        XCTAssertEqual(ControlScale(ride: .walk, choice: .x1000).push, 1000)
        XCTAssertGreaterThan(ControlScale.lag(mass: Ride.sun.referenceMass), ControlScale.lag(mass: Ride.taxi.referenceMass))
        XCTAssertEqual(ControlScale.lag(mass: Ride.electron.referenceMass), 0)
        XCTAssertEqual(ControlScale.lag(mass: nil), 0)
        XCTAssertEqual(ControlScale.label(newtons: 6600), "6.6 kN")
        XCTAssertEqual(ControlScale.label(1000), "×1,000")
        XCTAssertNil(ControlScale.force(mass: 0, acceleration: 3))
        XCTAssertEqual(ControlScale.force(mass: 1500, acceleration: -4) ?? 0, 6000, accuracy: 0.01)

        // Heavier things answer later, but end at the same speed.
        var light = RidePhysics(), heavy = RidePhysics()
        light.advance(.taxi, dt: 0.05, steer: 0, push: 0, powered: true, brake: false, lag: 0)
        heavy.advance(.taxi, dt: 0.05, steer: 0, push: 0, powered: true, brake: false, lag: 0.3)
        XCTAssertGreaterThan(light.speed, heavy.speed)

        // Solar Flight: the same push reaches ten times further at ×100, under a higher ceiling.
        var slow = SolarPilot(), fast = SolarPilot()
        slow.advance(seconds: 0.05, steering: .zero, acceleration: [0.2, 0, 0], thrust: true, brake: false, scale: .flight(.x10))
        fast.advance(seconds: 0.05, steering: .zero, acceleration: [0.2, 0, 0], thrust: true, brake: false, scale: .flight(.x100))
        XCTAssertEqual(fast.velocity.x, slow.velocity.x * 10, accuracy: 0.001)
        XCTAssertEqual(slow.velocity.x, 0.2 * 9.80665 * 10 * 0.05, accuracy: 0.001)
        XCTAssertEqual(ControlScale.flight(.auto).flightLimit, 12)
        XCTAssertGreaterThan(ControlScale.flight(.x1000).flightLimit, ControlScale.flight(.x100).flightLimit)
        for _ in 0..<400 {
            fast.advance(seconds: 1 / 30, steering: .zero, acceleration: [0, 0, -2], thrust: true, brake: false, scale: .flight(.x1000))
            XCTAssertLessThanOrEqual(simd_length(fast.velocity), 60.001)
            XCTAssertLessThanOrEqual(simd_length(fast.position), 110.001)
            for body in SolarBody.system {
                XCTAssertGreaterThanOrEqual(simd_distance(fast.position, body.position), body.radius + 1.09)
            }
        }
    }

    func testGyroLeadAndTurnInertia() {
        let roll = simd_quatf(angle: -0.2, axis: [0,0,1])
        var plain = RideController(), led = RideController()
        _ = plain.steer(simd_quatf(angle: 0, axis: [0,0,1]), screen: .portrait, mode: .wheel, sensitivity: 1, dt: 0.02)
        _ = led.steer(simd_quatf(angle: 0, axis: [0,0,1]), screen: .portrait, mode: .wheel, sensitivity: 1, dt: 0.02)
        let a = plain.steer(roll, screen: .portrait, mode: .wheel, sensitivity: 1, dt: 0.02)
        let b = led.steer(roll, screen: .portrait, mode: .wheel, sensitivity: 1, dt: 0.02, rate: [0, 0, -2])
        XCTAssertGreaterThan(b.x, a.x)
        XCTAssertEqual(led.attitude.angle, 0.2, accuracy: 0.001)
        XCTAssertEqual(led.steer(roll, screen: .portrait, mode: .wheel, sensitivity: 1, dt: 0.02, rate: [0, 0, .nan]).x.isFinite, true)

        var pilot = SolarPilot()
        pilot.advance(seconds: 0.02, steering: [0.6, 0], acceleration: .zero, thrust: false, brake: false)
        let first = pilot.spin.x
        XCTAssertGreaterThan(first, 0)
        XCTAssertLessThan(first, 1.5)
        for _ in 0..<60 { pilot.advance(seconds: 0.02, steering: [0.6, 0], acceleration: .zero, thrust: false, brake: false) }
        XCTAssertEqual(pilot.spin.x, 1.55, accuracy: 0.01)
        for _ in 0..<120 { pilot.advance(seconds: 0.02, steering: .zero, acceleration: .zero, thrust: false, brake: false) }
        XCTAssertEqual(pilot.spin, .zero)
    }

    func testAccelerationChallenge() {
        var state = AccelerationState()
        state.update(old: 2.9, speed: 3.1, limit: 10, dt: 0.05, power: true, brake: false, measured: [0.1,0,-0.5])
        XCTAssertTrue(state.armed)
        XCTAssertEqual(state.rate, 4, accuracy: 0.001)
        XCTAssertEqual(state.device?.z, -0.5)
        state.update(old: 3.1, speed: 2.9, limit: 10, dt: 0.05, power: false, brake: true, measured: nil)
        XCTAssertEqual(state.rate, -4, accuracy: 0.001)
        XCTAssertEqual(state.status, "Braking")
        XCTAssertNil(state.device)
        state.update(old: 0.2, speed: 0, limit: 10, dt: 0.05, power: false, brake: true, measured: nil)
        XCTAssertEqual(state.stops, 1)
        XCTAssertFalse(state.armed)
        state.update(old: 0, speed: 0, limit: 10, dt: 0.05, power: false, brake: true, measured: nil)
        XCTAssertEqual(state.stops, 1)
        state.update(old: 0, speed: 0, limit: 10, dt: 0, power: false, brake: false, measured: [.nan,0,0])
        XCTAssertNil(state.device)
        XCTAssertEqual(state.rate, 0)
    }

    @MainActor
    func testAccelerationVectorRendering() throws {
        let course = RideCourse(.photon)
        let fx = AccelerationFX(camera: course.camera)
        let size = CGSize(width: 390, height: 844)
        course.fit(size)
        fx.fit(size, fov: 65)
        var state = AccelerationState()
        for braking in [false,true] {
            state.update(old: 5, speed: braking ? 4.4 : 5.4, limit: 16, dt: 0.05,
                         power: !braking, brake: braking, measured: [0.12,0.1,braking ? 0.3 : -0.3])
            fx.update(state, aspect: Float(size.width / size.height), dt: 0.05, reduce: false)
            if let folder = ProcessInfo.processInfo.environment["VECTOR_PREVIEWS"] {
                let renderer = SCNRenderer(device: nil, options: nil)
                renderer.scene = course.scene
                renderer.pointOfView = course.camera
                let image = renderer.snapshot(atTime: 0, with: size, antialiasingMode: .multisampling2X)
                let url = URL(fileURLWithPath: folder).appendingPathComponent(braking ? "brake.png" : "boost.png")
                try XCTUnwrap(image.pngData()).write(to: url)
            }
        }
    }

    func testPulseAndBrakeMotionComparison() {
        var physics = RidePhysics()
        var stroke = RideStroke()
        func advance(_ t: Double, _ z: Double, brake: Bool = false, held: Bool = true) {
            stroke.advance(.photon, physics: &physics, dt: 0.05, steer: 0, climb: 0,
                           power: held && !brake, brake: brake, sample: (t, z))
        }
        advance(0, -1, held: false)
        XCTAssertNil(stroke.peak)
        XCTAssertEqual(physics.speed, 0)
        advance(1, -0.2)
        advance(1.05, -0.2)
        XCTAssertGreaterThan(stroke.extraSpeed, 0)
        XCTAssertGreaterThan(stroke.extraDistance, 0)
        XCTAssertEqual(stroke.peak ?? 0, 0.098, accuracy: 0.001)
        let distance = stroke.phoneDistance
        XCTAssertEqual(distance, 0.00245, accuracy: 0.0001)
        advance(1.05, -0.2)
        advance(2, -0.2)
        XCTAssertEqual(stroke.phoneDistance, distance)
        advance(2.05, 0, held: false)
        XCTAssertFalse(stroke.active)
        physics.speed = 10
        advance(3, 0.25, brake: true)
        advance(3.05, 0.25, brake: true)
        XCTAssertLessThan(stroke.extraSpeed, 0)
        XCTAssertLessThan(stroke.extraDistance, 0)
        XCTAssertLessThan(stroke.speedChange, 0)
        XCTAssertGreaterThan(stroke.travel, 0)
        stroke.end()
        stroke.advance(.photon, physics: &physics, dt: 0.05, steer: 0, climb: 0,
                       power: true, brake: false, sample: nil)
        XCTAssertNil(stroke.peak)
        XCTAssertEqual(stroke.extraSpeed, 0)
        XCTAssertGreaterThan(stroke.speedChange, 0)
        XCTAssertEqual(Ride.photon.referenceMass, 0)
        XCTAssertNil(Ride.neutrino.referenceMass)
        XCTAssertTrue(Ride.electron.massLabel.contains("e-31"))
    }

    @MainActor
    func testSceneAssets() throws {
        XCTAssertEqual(Set(ScenePack.catalog.keys), ["solar","vehicles","landscape","interiors"])
        let paths = ScenePack.catalog.values.flatMap(\.paths)
        XCTAssertEqual(paths.count, 80)
        XCTAssertEqual(Set(paths).count, paths.count)
        XCTAssertNil(SceneAsset.starter("Models/console.usdz"))
        XCTAssertNil(SceneAsset.starter("Solar/Mars.jpg"))
        XCTAssertNotNil(SceneAsset.starter("Models/bicycle.usdz"))
        XCTAssertNil(Bundle.main.url(forResource: "SceneAssets", withExtension: nil))
        XCTAssertEqual(Bundle.main.object(forInfoDictionaryKey: "BAUsesAppleHosting") as? Bool, true)
        XCTAssertEqual(Bundle.main.object(forInfoDictionaryKey: "BAHasManagedAssetPacks") as? Bool, true)
        XCTAssertEqual(Bundle.main.object(forInfoDictionaryKey: "BAAppGroupID") as? String, "group.com.1moby.allsensors")
        for group in ["Solar","Models","Surfaces"] {
            XCTAssertTrue(SceneAsset.credit(group)?.contains("https://") == true, group)
        }
        let full = ProcessInfo.processInfo.environment["SCENE_FIXTURES"] != nil
        for kind in SceneSurface.allCases {
            for channel in ["color","roughness","normal"] {
                let image = try XCTUnwrap(kind.map(channel), "\(kind) \(channel)")
                XCTAssertGreaterThanOrEqual(image.size.width, full ? 256 : 64)
                if channel != "roughness" {
                    XCTAssertEqual(image.cgImage?.colorSpace?.model, .rgb, "Metal requires RGB color and normal maps")
                }
            }
        }
        for model in SimReadyModel.allCases where full || model == .bicycle {
            let instance = try XCTUnwrap(model.node(), model.rawValue)
            XCTAssertFalse(instance === model.node())
            var triangles = 0
            instance.enumerateChildNodes { node, _ in
                guard let geometry = node.geometry else { return }
                XCTAssertFalse(geometry.sources(for: .texcoord).isEmpty, model.rawValue)
                for element in geometry.elements { triangles += element.primitiveCount }
            }
            XCTAssertGreaterThan(triangles, 100, model.rawValue)
        }
        if full {
            for (ride,model) in [(Ride.taxi,"touring"),(.beetle,"sport"),(.kart,"yoke"),(.tractor,"utility"),(.bicycle,"bicycle")] {
                let root = RideCourse(ride).scene.rootNode
                XCTAssertNotNil(root.childNode(withName: "simready." + model, recursively: true), ride.rawValue)
            }
        }
    }

    @MainActor
    func testRideCoursesAndControls() {
        XCTAssertEqual(Ride.allCases.count, 101)
        XCTAssertEqual(Set(Ride.allCases.map(\.id)).count, 101)
        XCTAssertEqual(Set(Ride.allCases.map(\.group)), Set(Ride.Group.allCases))
        XCTAssertTrue(Ride.photon.readout(speed: 1, distance: 1).contains("Scaled"))
        XCTAssertTrue(Ride.sun.readout(speed: 1, distance: 1).contains("Scaled"))
        XCTAssertEqual(Ride.allCases.filter { $0.matches("planet") }.count, 8)
        XCTAssertTrue(Ride.dog.matches("animal"))
        XCTAssertTrue(Ride.plane.matches("vehicle"))
        XCTAssertTrue(Ride.walk.matches("human"))
        XCTAssertTrue(Ride.tuk.matches("tuktuk"))
        XCTAssertTrue(Ride.bicycle.matches("bike"))
        for ride in Ride.allCases where ride != .starship {
            autoreleasepool {
                let course = RideCourse(ride)
                var p = RidePhysics()
                for _ in 0..<300 {
                    p.advance(ride, dt: 1/30, steer: 1, push: 0, powered: true, brake: false, climb: 1)
                }
                XCTAssertGreaterThan(p.speed, 0, ride.rawValue)
                XCTAssertLessThanOrEqual(p.speed, ride.topSpeed)
                XCTAssertEqual(p.lateral, ride.lane, accuracy: 0.01)
                XCTAssertEqual(p.altitude, ride.verticalRange, accuracy: 0.01)
                for size in [CGSize(width: 320, height: 700), CGSize(width: 1024, height: 768)] {
                    course.fit(size)
                    course.apply(p, reduce: size.width > 500)
                    XCTAssertTrue(course.camera.position.y.isFinite)
                }
                if let folder = ProcessInfo.processInfo.environment["RIDE_PREVIEWS"] {
                    let size = CGSize(width: 200, height: 430)
                    course.fit(size)
                    course.apply(RidePhysics(), reduce: false)
                    let renderer = SCNRenderer(device: nil, options: nil)
                    renderer.scene = course.scene
                    renderer.pointOfView = course.camera
                    let image = renderer.snapshot(atTime: 0, with: size, antialiasingMode: .none)
                    let url = URL(fileURLWithPath: folder).appendingPathComponent(ride.rawValue + ".png")
                    do {
                        try XCTUnwrap(image.pngData()).write(to: url)
                        if let detail = ProcessInfo.processInfo.environment["SCENE_HEROES"],
                           [Ride.taxi,.beetle,.kart,.tractor,.motorcycle,.bicycle,.plane,.ski,.dolphin,.earth,.saturn,.speedboat,.racing,.suv,.cat].contains(ride) {
                            for viewport in [CGSize(width: 440, height: 860), CGSize(width: 860, height: 440)] {
                                course.fit(viewport)
                                let shot = renderer.snapshot(atTime: 0, with: viewport, antialiasingMode: .multisampling2X)
                                let name = ride.rawValue + "-\(Int(viewport.width)).png"
                                try XCTUnwrap(shot.pngData()).write(to: URL(fileURLWithPath: detail).appendingPathComponent(name))
                            }
                        }
                    } catch { XCTFail(error.localizedDescription) }
                }
                for _ in 0..<150 {
                    p.advance(ride, dt: 1/30, steer: 0, push: 2, powered: true, brake: true)
                }
                XCTAssertEqual(p.speed, 0, ride.rawValue)
                XCTAssertEqual(p.drive, 0, ride.rawValue)
            }
        }
    }

    func testGaugeFractionStaysWithinBounds() {
        XCTAssertEqual(gaugeFraction(5, maximum: 10), 0.5)
        XCTAssertEqual(gaugeFraction(11, maximum: 10), 1)
        XCTAssertEqual(gaugeFraction(-1, maximum: 10), 0)
        XCTAssertEqual(gaugeFraction(0, maximum: 0), 0)
        XCTAssertEqual(gaugeFraction(.nan, maximum: 10), 0)
    }

    @MainActor
    func testReadingRowsReflowAcrossWindowWidths() {
        let pair = ReadingPair {
            Text("Horizontal accuracy")
        } reading: {
            Text("12.345678, -123.456789").monospacedDigit()
        }
        for size in [DynamicTypeSize.large, .accessibility2] {
            let host = UIHostingController(rootView: pair.dynamicTypeSize(size))
            let heights = [280, 320, 390, 540, 768, 1024, 1366].map { width in
                let measured = host.sizeThatFits(in: CGSize(width: CGFloat(width), height: 2000))
                XCTAssertLessThanOrEqual(measured.width, CGFloat(width) + 1)
                XCTAssertGreaterThan(measured.height, 0)
                return measured.height
            }
            XCTAssertGreaterThan(heights[0], heights[6], "narrow readings need a second line")
        }
    }

    @MainActor
    func testDashboardSearchIncludesEveryCardInEveryLanguage() {
        let keys = [MotionDashboardCards.keys, LocationDashboardCards.keys,
                    EnvironmentDashboardCards.keys, SystemDashboardCards.keys,
                    ConnectivityDashboardCards.keys, CameraDashboardCards.keys].flatMap { $0 }
        XCTAssertEqual(keys.count, 21)
        XCTAssertEqual(Set(keys).count, keys.count)
        for language in AppLanguage.allCases {
            for key in keys + ["showoff.play", "showoff.pause"] {
                XCTAssertNotEqual(Translations.get(key, language: language), key)
            }
        }
    }

    func testHealthKitPurposeStringsAreConfiguredForAppStoreValidation() throws {
        let projectFile = repositoryRoot()
            .appendingPathComponent("iPhoneSensors/iPhoneSensors.xcodeproj/project.pbxproj")
        let project = try String(contentsOf: projectFile, encoding: .utf8)

        XCTAssertTrue(project.contains("INFOPLIST_KEY_NSHealthShareUsageDescription"))
        XCTAssertTrue(project.contains("INFOPLIST_KEY_NSHealthUpdateUsageDescription"))
    }

    func testEveryLanguageDefinesEverySourceUsedLocalizationKey() {
        let englishKeys = sourceUsedLocalizationKeys()

        XCTAssertFalse(englishKeys.isEmpty, "English localization table should not be empty")

        for language in AppLanguage.allCases where language != .english {
            let missing = englishKeys.subtracting(localizationKeys(for: language)).sorted()

            XCTAssertTrue(
                missing.isEmpty,
                "\(language.rawValue) is missing localized entries for: \(missing.joined(separator: ", "))"
            )
        }
    }

    func testLocalizedValuesDoNotUseWrongScript() {
        let nonCJKLanguages: [AppLanguage] = [
            .english,
            .hindi,
            .spanish,
            .french,
            .arabic,
            .bengali,
            .portuguese,
            .russian,
            .urdu,
            .thai,
            .german,
            .italian
        ]

        for language in nonCJKLanguages {
            let mismatches = localizationValues(for: language)
                .filter { _, value in containsCJKScript(value) }

            XCTAssertTrue(
                mismatches.isEmpty,
                "\(language.rawValue) contains CJK-script values: \(mismatches.keys.sorted().joined(separator: ", "))"
            )
        }
    }

    /// The values are passed in the English order, so a translation that swaps `%@` and `%.2f` crashes
    /// when it is shown. The seismometer alarm did in Hindi, Bengali and Urdu.
    func testEveryTranslationTakesItsValuesInTheEnglishOrder() throws {
        let placeholder = try NSRegularExpression(pattern: #"%(?:(\d+)\$)?[-+0#]*\d*(?:\.\d+)?l{0,2}([a-zA-Z@])"#)
        func order(_ text: String) -> [String] {
            let source = text as NSString
            return placeholder.matches(in: text, range: NSRange(location: 0, length: source.length)).enumerated().map { index, match in
                let number = match.range(at: 1)
                return (number.location == NSNotFound ? "\(index + 1)" : source.substring(with: number)) + source.substring(with: match.range(at: 2))
            }.sorted()
        }
        let english = localizationValues(for: .english)
        for language in AppLanguage.allCases {
            for (key, text) in english {
                let translated = Translations.get(key, language: language)
                XCTAssertEqual(order(translated), order(text), "\(language.rawValue) \(key): \(translated)")
            }
            for key in ["seismometer.notificationBody", "seismometer.alarmAxisFormat"] {
                let format = Translations.get(key, language: language)
                guard order(format) == ["1f", "2@"] else { continue } // would crash; reported above
                let alarm = String(format: format, 2.5, "X")
                XCTAssertTrue(alarm.contains("2.50") && alarm.contains("X"), alarm)
            }
        }
    }

    func testVisibleDashboardSensorLabelsResolveToText() {
        let keys = [
            "label.orientation",
            "label.torch",
            "section.altitude"
        ]

        for key in keys {
            XCTAssertNotEqual(Translations.get(key, language: .english), key)
        }
    }

    func testShowOffRegistryChromeTextUsesLocalizedCopy() {
        let gps = SOSensors.all[0]
        XCTAssertEqual(gps.localizedTitle(language: .thai), "GPS · ตำแหน่ง")
        XCTAssertEqual(gps.localizedShort(language: .thai), "GPS")
        XCTAssertEqual(gps.localizedVariantName(at: 2, language: .spanish), "Altimapa")

        let network = SOSensors.all[16]
        XCTAssertEqual(network.localizedTitle(language: .spanish), "Red")
        XCTAssertEqual(network.localizedShort(language: .spanish), "Red")
        XCTAssertEqual(network.localizedVariantName(at: 1, language: .french), "Trafic")

        let battery = SOSensors.all[10]
        XCTAssertEqual(battery.localizedTitle(language: .french), "Batterie")
        XCTAssertEqual(battery.localizedVariantName(at: 2, language: .french), "Charge")
    }

    func testShowOffVariantLabelsResolveThroughLocalizationTable() {
        XCTAssertEqual(
            SOText.localized("Field Strength · μT", language: .spanish),
            "Intensidad de campo · μT"
        )
        XCTAssertEqual(
            SOText.localized("METERS GPS", language: .thai),
            "เมตร GPS"
        )
        XCTAssertEqual(
            SOText.localized("LOOK AROUND UNAVAILABLE HERE", language: .french),
            "Look Around indisponible ici"
        )
    }

    func testShowOffTechnicalTokensFallBackToOriginalText() {
        XCTAssertEqual(SOText.localized("X", language: .spanish), "X")
        XCTAssertEqual(SOText.localized("PDOP", language: .thai), "PDOP")
    }

    func testShowOffFormattedLabelsLocalizeStaticWords() {
        XCTAssertEqual(
            SOText.localizedFormat("%d devices", language: .spanish, 3),
            "3 dispositivos"
        )
        XCTAssertEqual(
            SOText.localizedFormat("%d cores · per-core load", language: .thai, 8),
            "8 คอร์ · โหลดต่อคอร์"
        )
        XCTAssertEqual(
            SOText.localizedFormat("Heading %d°", language: .french, 90),
            "Cap 90°"
        )
    }

    func testMotionModelCentersAndRotatesBeyondQuarterTurn() {
        var pose = MotionPose()
        let start = simd_quatf(angle: 1.1, axis: [0, 1, 0])
        XCTAssertEqual(pose.rotation(start).angle, 0, accuracy: 0.0001)
        let end = start * simd_quatf(angle: .pi, axis: [1, 0, 0])
        XCTAssertEqual(pose.rotation(end).act([0, 0, 1]).z, -1, accuracy: 0.0001)
        pose = MotionPose()
        XCTAssertEqual(pose.rotation(end).angle, 0, accuracy: 0.0001)
    }

    func testSolarPilotHoldCoastBrakeAndDirectionalInput() {
        var pilot = SolarPilot()
        pilot.advance(seconds: 0.05, steering: .zero, acceleration: [1, 1, -1], thrust: false, brake: false)
        XCTAssertEqual(pilot.position, .zero)
        pilot.advance(seconds: 0.05, steering: .zero, acceleration: [0.3, 0.2, -0.3], thrust: true, brake: false)
        XCTAssertGreaterThan(pilot.velocity.x, 0)
        XCTAssertGreaterThan(pilot.velocity.y, 0)
        XCTAssertLessThan(pilot.velocity.z, 0)
        let coasting = pilot.velocity
        pilot.advance(seconds: 0.05, steering: .zero, acceleration: [0, 0, 0.5], thrust: false, brake: false)
        XCTAssertEqual(pilot.velocity, coasting)
        pilot.advance(seconds: 0.05, steering: .zero, acceleration: [0, 0, 0.5], thrust: true, brake: false)
        XCTAssertLessThan(simd_length(pilot.velocity), simd_length(coasting))
        for _ in 0..<5 {
            pilot.advance(seconds: 0.05, steering: .zero, acceleration: [0, 0, -1], thrust: true, brake: true)
        }
        XCTAssertEqual(pilot.velocity, .zero)
        XCTAssertEqual(SolarPilot.screenAcceleration([1,2,3], orientation: .landscapeLeft), [-2,1,3])
    }

    @MainActor
    func testSolarFlightRendering() async throws {
        let scene = SolarArt.scene()
        for body in SolarBody.system {
            XCTAssertNotNil(scene.rootNode.childNode(withName: body.name, recursively: false), body.name)
        }
        XCTAssertTrue(SolarArt.lens().wantsHDR)
        guard let folder = ProcessInfo.processInfo.environment["SOLAR_PREVIEWS"] else { return }
        try await Task.sleep(for: .seconds(2))
        let camera = SCNNode()
        camera.camera = SolarArt.lens()
        scene.rootNode.addChildNode(camera)
        let ship = SolarArt.explorer()
        scene.rootNode.addChildNode(ship)
        for (name, eye, target) in [("Solar Earth", SIMD3<Float>(3, 2.2, -6), SolarBody.system[3].position),
                                    ("Solar Sun", [-6, 6, -22], SolarBody.system[0].position),
                                    ("Solar Saturn", [8, 6, 2], SolarBody.system[6].position)] {
            camera.simdPosition = eye
            camera.simdLook(at: target)
            ship.simdPosition = eye + simd_normalize(target - eye) * 2.3 - [0, 0.25, 0]
            ship.simdOrientation = camera.simdOrientation
            let renderer = SCNRenderer(device: nil, options: nil)
            renderer.scene = scene
            renderer.pointOfView = camera
            let image = renderer.snapshot(atTime: 0, with: CGSize(width: 200, height: 430), antialiasingMode: .multisampling2X)
            try XCTUnwrap(image.pngData()).write(to: URL(fileURLWithPath: folder).appendingPathComponent(name + ".png"))
        }
    }

    func testSolarPilotCanReachEveryPlanetWithoutEnteringItsSurface() {
        for target in SolarBody.system {
            var pilot = SolarPilot()
            pilot.aim(at: target)
            for _ in 0..<360 {
                // A gentle push. A hard one slides the pilot off the apex of the sphere it lands on.
                pilot.advance(seconds: 1 / 60, steering: .zero, acceleration: [0,0,-0.1], thrust: true, brake: false)
                XCTAssertLessThanOrEqual(simd_length(pilot.velocity), 12.001)
            }
            XCTAssertEqual(simd_distance(target.position, pilot.position), target.radius + 1.1, accuracy: 0.04, target.name)
        }
    }

    func testMotionFlightSteersAtCruiseSpeedAndStaysInsideTheRoom() {
        var room = MotionFlightCamera(room: true)
        let start = room.position
        for _ in 0..<30 { room.advance(seconds: 1 / 30, steering: .zero) }
        XCTAssertEqual(simd_distance(start, room.position), 0.48, accuracy: 0.02)

        let left = simd_quatf(angle: 0.6, axis: [0, 1, 0])
        let steering = MotionFlightCamera.steering(left)
        let landscape = MotionFlightCamera.steering(left, orientation: .landscapeLeft)
        XCTAssertEqual(landscape.x, 0, accuracy: 0.001)
        XCTAssertEqual(landscape.y, -0.6, accuracy: 0.001)
        let oldYaw = room.yaw
        room.advance(seconds: 1 / 30, steering: steering)
        XCTAssertGreaterThan(room.yaw, oldYaw)

        for _ in 0..<3_000 { room.advance(seconds: 1 / 30, steering: .zero) }
        XCTAssertLessThanOrEqual(abs(room.position.x), 4.72)
        XCTAssertLessThanOrEqual(abs(room.position.z), 5.18)
        XCTAssertTrue((0.66...3.05).contains(room.position.y))
        let last = room.position
        room.advance(seconds: 1, steering: [.nan, 0])
        XCTAssertEqual(room.position, last)
    }

    func testMotionLibraryHasGeometryAndFlyOrbitsAtFixedRadius() throws {
        for exhibit in MotionExhibit.allCases where exhibit != .phone {
            let asset = exhibit.makeNode()
            XCTAssertGreaterThan(asset.boundingSphere.radius, 0, exhibit.rawValue)
            if exhibit != .livingRoom {
                let model = try MotionAsset.fit(asset)
                XCTAssertEqual(simd_length(model.simdScale) / sqrt(3), 1 / asset.boundingSphere.radius, accuracy: 0.01)
            }
        }
        var camera = MotionFlightCamera(room: false)
        let start = camera.orbitPosition
        for _ in 0..<180 { camera.advance(seconds: 1 / 30, steering: .zero) }
        XCTAssertGreaterThan(simd_distance(start, camera.orbitPosition), 1)
        XCTAssertEqual(simd_length(camera.orbitPosition), simd_length(start), accuracy: 0.001)
    }

    func testMotionAssetLoadsBundledExamples() throws {
        for ext in ["usdz", "obj"] {
            let url = repositoryRoot().appendingPathComponent("docs/models/Pointer.\(ext)")
            let node = try MotionAsset.load(url)
            XCTAssertFalse(node.childNodes.isEmpty)
            XCTAssertGreaterThan(node.boundingSphere.radius, 0)
        }
    }

    func testMotionAssetLoadsOffCenterOBJAndRejectsEmptyFile() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".obj")
        defer { try? FileManager.default.removeItem(at: url) }
        try "v 8 0 0\nv 12 0 0\nv 10 4 0\nf 1 2 3\n".write(to: url, atomically: true, encoding: .utf8)
        let node = try MotionAsset.load(url)
        let (center, radius) = node.boundingSphere
        XCTAssertEqual(node.simdScale.x * Float(radius), 1, accuracy: 0.001)
        XCTAssertEqual(node.simdPivot.columns.3.x, center.x, accuracy: 0.001)
        try Data().write(to: url)
        XCTAssertThrowsError(try MotionAsset.load(url))
    }

    func testDelayedMagneticSamplesUseCaptureTimeAndRespectTrackingGaps() throws {
        var positions = MagneticHistory<Float>()
        positions.append(1, at: 4.98)
        positions.append(2, at: 5.03)
        positions.append(3, at: 5.16)
        positions.append(4, at: 5.16)
        positions.append(5, at: 4.91)
        XCTAssertEqual(positions.samples.count, 3)
        XCTAssertEqual(positions.nearest(to: 5.0, tolerance: 0.065)?.value, 1)
        XCTAssertNil(positions.nearest(to: 5.4, tolerance: 0.065))
        positions.append(6, at: 7.0)
        XCTAssertNil(positions.nearest(to: 5.0, tolerance: 0.065))
    }

    func testMagneticDelayIsIndependentOfSampleIntervalAndSlowFeedLowersSpeedLimit() throws {
        var samples = MagneticHistory<Int>()
        samples.append(1, at: 1)
        samples.append(2, at: 1.1)
        let fast = MagneticTiming(samples, received: 1.14)
        XCTAssertEqual(try XCTUnwrap(fast.interval), 0.1, accuracy: 0.0001)
        XCTAssertEqual(try XCTUnwrap(fast.delay), 0.04, accuracy: 0.0001)
        XCTAssertFalse(fast.tooFast(distance: 0.01, elapsed: 0.1))
        samples.append(3, at: 1.6)
        let slow = MagneticTiming(samples, received: 1.64)
        XCTAssertTrue(slow.tooFast(distance: 0.05, elapsed: 0.5))
        XCTAssertFalse(slow.tooFast(distance: 0.015, elapsed: 0.5))
        XCTAssertTrue(slow.fresh(at: 2.1))
        XCTAssertFalse(slow.fresh(at: 3.2))
    }

    func testMagneticTrailBuildsAStableBaselineAndRejectsStaleOrStationaryPositions() {
        var trail = MagneticTrail()
        XCTAssertNil(trail.add(position: .zero, field: 50, measured: 1, frame: 2))
        XCTAssertNil(trail.add(position: .zero, field: .nan, measured: 2, frame: 2))
        XCTAssertNil(trail.add(position: .zero, field: 84, measured: 2, frame: 2))
        XCTAssertNil(trail.add(position: .zero, field: 52, measured: 2, frame: 2))
        XCTAssertNil(trail.baseline)
        for time in [2.12, 2.24, 2.36, 2.48] {
            XCTAssertNil(trail.add(position: .zero, field: 52, measured: time, frame: time))
        }
        XCTAssertEqual(trail.add(position: .zero, field: 52, measured: 2.6, frame: 2.6)?.delta, 0)
        XCTAssertEqual(trail.baseline, 52)
        XCTAssertNil(trail.add(position: [0.01, 0, 0], field: 56, measured: 2.8, frame: 2.8))
        XCTAssertEqual(trail.add(position: [0.03, 0, 0], field: 46, measured: 3, frame: 3)?.delta, -6)
        XCTAssertEqual(trail.add(position: [0.1, 0, 0], field: 64, measured: 4, frame: 4)?.delta, 12)
        XCTAssertEqual(SOSensors.all[4].localizedVariantName(at: 4, language: .thai), "แผนที่ 3D")
    }

    func testCloseScanRejectsSpikesAndMeasuresWeakChangesAlongOtherAxes() {
        var detector = MagneticCloseDetector()
        let pose = MagneticInertialPose.Pose(gravity: [0, -1, 0], turn: 0)
        detector.zero()
        var state: MagneticCloseDetector.State?
        for i in 0..<9 {
            let time = Double(i) * 0.12
            let field: SIMD3<Double> = i == 0 ? [88, 0, 0] : [45, 0, 0]
            state = detector.sample(field, measured: time, pose: pose, angularSpeed: 0)
        }
        XCTAssertEqual(state, .reading(delta: 0, peak: 0, threshold: 1))
        let rotation = MagneticInertialPose.Pose(gravity: [0, -1, 0], turn: 0.06)
        XCTAssertEqual(detector.sample([45, 0, 0], measured: 1.1, pose: rotation, angularSpeed: 0), .changedAngle)

        for t in [1.2, 1.3, 1.4] {
            state = detector.sample([45, 0, 1.2], measured: t, pose: pose, angularSpeed: 0)
        }
        XCTAssertEqual(state, .reading(delta: 1.2, peak: 1.2, threshold: 1))
        XCTAssertNil(detector.sample([45, 0, 8], measured: 1.4, pose: pose, angularSpeed: 0))

        detector.zero()
        XCTAssertEqual(detector.sample([45, 0, 0], measured: 1.5, pose: pose, angularSpeed: 0), .zeroing)
    }

    func testMagneticInertialPoseDetectsTurnAndRejectsMissingSamples() throws {
        var tracker = MagneticInertialPose()
        let start = try XCTUnwrap(tracker.update(time: 3, gravity: [0, -1, 0], rate: [0, -0.2, 0]))
        let rotated = try XCTUnwrap(tracker.update(time: 3.25, gravity: [0, -1, 0], rate: [0, -0.2, 0]))
        XCTAssertEqual(rotated.angle(from: start), 0.05, accuracy: 0.001)
        XCTAssertNil(tracker.update(time: 4, gravity: [0, -1, 0], rate: .zero))
    }

    func testMagneticTrailMarkersSkipNearCameraAndOccludedPoints() {
        XCTAssertFalse(MagneticMarkerGeometry.visible(depth: -.infinity, sceneDepth: nil))
        XCTAssertFalse(MagneticMarkerGeometry.visible(depth: 0.04, sceneDepth: nil))
        XCTAssertTrue(MagneticMarkerGeometry.visible(depth: 0.40, sceneDepth: nil))
        XCTAssertTrue(MagneticMarkerGeometry.visible(depth: 0.40, sceneDepth: 0.41))
        XCTAssertFalse(MagneticMarkerGeometry.visible(depth: 0.80, sceneDepth: 0.41))
        XCTAssertLessThan(2 * MagneticMarkerGeometry.radius, MagneticMarkerGeometry.spacing)
    }

    func testAppIntentMetadataStringCatalogCoversEveryLanguage() throws {
        let catalogURL = repositoryRoot()
            .appendingPathComponent("iPhoneSensors/iPhoneSensors/Resources/Localizable.xcstrings")
        let data = try Data(contentsOf: catalogURL)
        let catalog = try XCTUnwrap(
            JSONSerialization.jsonObject(with: data) as? [String: Any],
            "Localizable.xcstrings should be a JSON string catalog"
        )
        let strings = try XCTUnwrap(
            catalog["strings"] as? [String: Any],
            "Localizable.xcstrings should contain a strings dictionary"
        )

        for key in appIntentMetadataKeys() {
            let entry = try XCTUnwrap(strings[key] as? [String: Any], "Missing App Intent string: \(key)")
            let localizations = try XCTUnwrap(
                entry["localizations"] as? [String: Any],
                "Missing localizations for App Intent string: \(key)"
            )

            for language in AppLanguage.allCases {
                let localization = try XCTUnwrap(
                    localizations[language.rawValue] as? [String: Any],
                    "Missing \(language.rawValue) localization for App Intent string: \(key)"
                )
                let stringUnit = try XCTUnwrap(
                    localization["stringUnit"] as? [String: Any],
                    "Missing string unit for \(language.rawValue).\(key)"
                )
                let value = try XCTUnwrap(
                    stringUnit["value"] as? String,
                    "Missing string value for \(language.rawValue).\(key)"
                )
                XCTAssertFalse(value.isEmpty, "Empty App Intent string value for \(language.rawValue).\(key)")
            }
        }
    }

    func testGlobalTopLanguagesPlusThaiAreAvailable() {
        let expectedLanguages = Set(["en", "zh", "hi", "es", "fr", "ar", "bn", "pt", "ru", "ur", "th"])
        let availableLanguages = Set(AppLanguage.allCases.map(\.rawValue))

        XCTAssertTrue(
            availableLanguages.isSuperset(of: expectedLanguages),
            "Missing requested app UI languages: \(expectedLanguages.subtracting(availableLanguages).sorted().joined(separator: ", "))"
        )
    }

    func testAppStoreMetadataExistsForGlobalTopLanguagesPlusThai() throws {
        let metadataRoot = repositoryRoot()
            .appendingPathComponent("docs/appstore/metadata")
        let requiredFiles = [
            "name.txt",
            "subtitle.txt",
            "description.txt",
            "keywords.txt",
            "promotional_text.txt",
            "privacy_url.txt",
            "support_url.txt",
            "marketing_url.txt",
            "release_notes.txt"
        ]

        for locale in appStoreMetadataLocales() {
            let localeRoot = metadataRoot.appendingPathComponent(locale)
            var isDirectory: ObjCBool = false
            XCTAssertTrue(
                FileManager.default.fileExists(atPath: localeRoot.path, isDirectory: &isDirectory) && isDirectory.boolValue,
                "Missing App Store metadata directory for \(locale)"
            )

            for file in requiredFiles {
                let url = localeRoot.appendingPathComponent(file)
                let value = try String(contentsOf: url, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)

                XCTAssertFalse(value.isEmpty, "Empty \(locale)/\(file)")
                switch file {
                case "name.txt":
                    XCTAssertLessThanOrEqual(value.count, 30, "\(locale) app name exceeds 30 characters")
                case "subtitle.txt":
                    XCTAssertLessThanOrEqual(value.count, 30, "\(locale) subtitle exceeds 30 characters")
                case "keywords.txt":
                    XCTAssertLessThanOrEqual(value.count, 100, "\(locale) keywords exceed 100 characters")
                case "promotional_text.txt":
                    XCTAssertLessThanOrEqual(value.count, 170, "\(locale) promotional text exceeds 170 characters")
                case "description.txt":
                    XCTAssertLessThanOrEqual(value.count, 4_000, "\(locale) description exceeds 4,000 characters")
                default:
                    break
                }
            }
        }
    }

    func testPermissionPromptActionTranslationsUseNeutralContinueCopy() {
        let permissionPromptKeys = [
            "permission.allowLocation",
            "permission.allowMotion",
            "permission.allowCamera",
            "permission.allowMicrophone",
            "permission.allowBluetooth"
        ]

        for language in AppLanguage.allCases {
            let continueTitle = Translations.get("permission.continue", language: language)
            XCTAssertFalse(continueTitle.isEmpty, "Missing neutral continuation label for \(language.rawValue)")

            for key in permissionPromptKeys {
                XCTAssertEqual(
                    Translations.get(key, language: language),
                    continueTitle,
                    "\(language.rawValue).\(key) must use neutral continuation copy"
                )
            }
        }
    }

    /// App Review 5.1.1(iv): no explanation without a system request behind it.
    func testFirstRunPagesOnlyExplainPermissionsThatCanBeRequested() {
        XCTAssertEqual(FirstRunPage.flow { _ in true }, FirstRunPage.allCases)
        XCTAssertEqual(FirstRunPage.flow { _ in false }, [.consent, .welcome, .allSet])
        XCTAssertEqual(FirstRunPage.flow { $0 != .motion && $0 != .camera },
                       [.consent, .welcome, .location, .microphone, .bluetooth, .health, .allSet])
    }

    func testFirstRunShowsPermissionFlowAsDedicatedRootSurface() {
        XCTAssertEqual(
            RootExperiencePresentation(hasCompletedPermissionFlow: false).surface,
            .permissionFlow
        )
        XCTAssertFalse(RootExperiencePresentation(hasCompletedPermissionFlow: false).showsMainTabs)

        XCTAssertEqual(
            RootExperiencePresentation(hasCompletedPermissionFlow: true).surface,
            .mainTabs
        )
        XCTAssertTrue(RootExperiencePresentation(hasCompletedPermissionFlow: true).showsMainTabs)
    }

    func testDashboardReadinessSummaryCountsEveryVisibleSensor() {
        let readiness = DashboardReadinessSnapshot(
            motion: .init(available: 7, total: 7),
            location: .init(available: 2, total: 2),
            environment: .init(available: 3, total: 3),
            system: .init(available: 5, total: 5),
            connectivity: .init(available: 2, total: 2),
            camera: .init(available: 2, total: 2)
        )

        XCTAssertEqual(readiness.totalSensors, 21)
        XCTAssertEqual(readiness.availableSensors, 21)
        XCTAssertEqual(readiness.readinessValue, "21/21")
    }

    func testDashboardReadinessSummaryReportsPermissionGatedLocationSensors() {
        let readiness = DashboardReadinessSnapshot(
            motion: .init(available: 7, total: 7),
            location: .init(available: 0, total: 2),
            environment: .init(available: 3, total: 3),
            system: .init(available: 5, total: 5),
            connectivity: .init(available: 2, total: 2),
            camera: .init(available: 2, total: 2)
        )

        XCTAssertEqual(readiness.totalSensors, 21)
        XCTAssertEqual(readiness.location.available, 0)
        XCTAssertEqual(readiness.availableSensors, 19)
        XCTAssertEqual(readiness.readinessValue, "19/21")
    }

    private func localizationValues(for language: AppLanguage) -> [String: String] {
        let mainValues: [String: String]

        switch language {
        case .english:
            mainValues = Translations.english
        case .chinese:
            mainValues = Translations.chinese
        case .hindi:
            mainValues = Translations.hindi
        case .spanish:
            mainValues = Translations.spanish
        case .french:
            mainValues = Translations.french
        case .arabic:
            mainValues = Translations.arabic
        case .bengali:
            mainValues = Translations.bengali
        case .portuguese:
            mainValues = Translations.portuguese
        case .russian:
            mainValues = Translations.russian
        case .urdu:
            mainValues = Translations.urdu
        case .thai:
            mainValues = Translations.thai
        case .japanese:
            mainValues = Translations.japanese
        case .korean:
            mainValues = Translations.korean
        case .german:
            mainValues = Translations.german
        case .italian:
            mainValues = Translations.italian
        }

        var values = mainValues
        for (key, value) in Translations.extras[language] ?? [:] {
            values[key] = value
        }
        for (key, value) in Translations.showOffExtras[language] ?? [:] {
            values[key] = value
        }
        for (key, value) in Translations.screenshotExtras[language] ?? [:] {
            values[key] = value
        }
        for (key, value) in Translations.showOffVariantExtras[language] ?? [:] {
            values[key] = value
        }
        return values
    }

    private func containsCJKScript(_ value: String) -> Bool {
        value.unicodeScalars.contains { scalar in
            switch scalar.value {
            case 0x1100...0x11FF, // Hangul Jamo
                 0x3040...0x309F, // Hiragana
                 0x30A0...0x30FF, // Katakana
                 0x3130...0x318F, // Hangul Compatibility Jamo
                 0x31F0...0x31FF, // Katakana Phonetic Extensions
                 0x3400...0x4DBF, // CJK Unified Ideographs Extension A
                 0x4E00...0x9FFF, // CJK Unified Ideographs
                 0xAC00...0xD7AF, // Hangul Syllables
                 0xF900...0xFAFF: // CJK Compatibility Ideographs
                return true
            default:
                return false
            }
        }
    }

    private func sourceUsedLocalizationKeys() -> Set<String> {
        var keys: Set<String> = [
            "theme.system",
            "theme.light",
            "theme.dark",
            "network.wifi",
            "network.cellular",
            "network.ethernet",
            "network.other",
            "network.disconnected",
            "category.motion",
            "category.location",
            "category.environment",
            "category.system",
            "category.connectivity",
            "category.camera",
            "category.health",
            "logger.format.sqlite",
            "logger.format.jsonl",
            "logger.format.csv",
            "logger.interval.everySample"
        ]

        for sensorID in SensorID.allCases {
            keys.insert(sensorID.localizationKey)
        }

        keys.formUnion([
            "tab.sensors", "tab.system", "tab.environment", "tab.health", "tab.logger",
            "diagnostic.title", "permission.continue", "permission.allowLocation",
            "permission.allowMotion", "permission.allowCamera", "permission.allowMicrophone",
            "permission.allowBluetooth", "label.orientation", "label.torch", "section.altitude",
            "permission.subtitle.privacy", "permission.subtitle.allSensors",
            "permission.subtitle.location", "permission.subtitle.motion",
            "permission.subtitle.camera", "permission.subtitle.microphone",
            "permission.subtitle.bluetooth", "permission.subtitle.health"
        ])

        keys.formUnion([
            "dataviewer.title", "dataviewer.tab.sessions", "dataviewer.tab.sensor",
            "dataviewer.tab.files", "dataviewer.delete", "dataviewer.session.active",
            "dataviewer.session.metadata", "dataviewer.session.perSensor",
            "dataviewer.session.title", "dataviewer.sensor", "logger.title",
            "logger.storage", "logger.stream.session", "logger.format", "logger.interval",
            "logger.enabled", "logger.sessionOff", "logger.inlineCard.title",
            "logger.inlineCard.notLogging", "logger.sessionControl.startHint",
            "logger.sessionControl.stopHint", "logger.settings.title", "logger.settings.done",
            "logger.settings.storageSection", "logger.settings.cap",
            "logger.settings.behaviorSection", "logger.settings.disableAutoLock",
            "logger.settings.privacySection", "logger.settings.showExportWarning",
            "logger.settings.sensorSection", "logger.bulk.section", "logger.bulk.allSensors",
            "logger.bulk.enableAll", "logger.bulk.disableAll", "logger.bulk.setFormat",
            "logger.bulk.setInterval", "logger.bulk.reset", "logger.resetSensor",
            "logger.sessionRecording", "logger.sessionIdle"
        ])

        keys.formUnion([
            "network.ssid", "network.ssidUnavailable", "network.ssidRequiresLocation",
            "network.openSettings", "privacy.dataPrivacy", "privacy.localProcessing",
            "privacy.noExternalServers", "privacy.noAnalytics", "privacy.noTracking",
            "privacy.deleteMyData", "privacy.deleteMyDataConfirm", "privacy.consentHistory",
            "privacy.consentGivenAt", "privacy.manageConsent", "health.disclaimer.text",
            "health.disclaimer.agree", "health.error.typeUnavailable", "health.fetch.initial",
            "health.fetch.loading", "health.fetch.permissionFailed", "health.fetch.queryError",
            "health.fetch.queryStarted", "health.fetch.loaded", "health.refreshData", "status.error",
            "health.status.accessRequested", "health.status.needsPermission",
            "consent.title", "consent.description",
            "consent.acceptAll", "barometer.trackSession", "barometer.stopSession",
            "barometer.baseline", "barometer.delta", "barometer.elevationChange",
            "level.title", "level.levelAchieved", "signalMap.title",
            "signalMap.startRecording", "signalMap.stopRecording", "signalMap.exportKML",
            "signalMap.exportCSV", "signalMap.noData", "seismometer.title",
            "seismometer.enable", "seismometer.threshold", "seismometer.alarmHistory",
            "seismometer.alarmAxisFormat", "seismometer.noAlarms", "diagnostic.unavailable",
            "diagnostic.permissionDenied", "diagnostic.permissionRequired", "diagnostic.active"
        ])

        keys.formUnion([
            "showoff.accessibility.close", "showoff.accessibility.sensorSwipe",
            "showoff.accessibility.showAllSensors", "showoff.unknownSensor",
            "sex.notSet", "blood.notSet", "unit.cores"
        ])

        keys.formUnion([
            "intent.getSensor.openApp", "intent.getSensor.unavailable",
            "intent.recording.started", "intent.recording.stopped",
            "intent.export.done"
        ])

        for sensor in SOSensors.all {
            keys.insert(sensor.titleLocalizationKey)
            keys.insert(sensor.shortLocalizationKey)
            for index in sensor.variants.indices {
                keys.insert(sensor.variantLocalizationKey(at: index))
            }
        }

        if let showOffVariantKeys = Translations.showOffVariantExtras[.english]?.keys {
            keys.formUnion(showOffVariantKeys)
        }
        if let screenshotKeys = Translations.screenshotExtras[.english]?.keys {
            keys.formUnion(screenshotKeys)
        }

        return keys
    }

    private func localizationKeys(for language: AppLanguage) -> Set<String> {
        Set(localizationValues(for: language).keys)
    }

    private func repositoryRoot() -> URL {
        var url = URL(fileURLWithPath: #filePath)
        url.deleteLastPathComponent()
        url.deleteLastPathComponent()
        url.deleteLastPathComponent()
        return url
    }

    private func appIntentMetadataKeys() -> [String] {
        [
            "Sensor",
            "Accelerometer",
            "Gyroscope",
            "Magnetometer",
            "GPS",
            "Compass",
            "Barometer",
            "Battery",
            "Get Sensor Reading",
            "Get the current value of a specific sensor.",
            "Start Sensor Recording",
            "Start recording data from a sensor.",
            "Stop Sensor Recording",
            "Stop the active sensor logging session.",
            "Export Sensor Data",
            "Export a snapshot of all current sensor readings as a CSV file.",
            "Open All Sensors and keep it in the foreground, then try again.",
            "Could not write the export file. Check available storage and try again.",
            "Start Sensor Logging Session",
            "Begin a new sensor logging session.",
            "Stop Sensor Logging Session",
            "End the current sensor logging session.",
            "Start sensor recording in ${applicationName}",
            "Start logging sensors in ${applicationName}",
            "Start Recording",
            "Stop sensor recording in ${applicationName}",
            "Stop logging sensors in ${applicationName}",
            "Stop Recording"
        ]
    }

    private func appStoreMetadataLocales() -> [String] {
        [
            "en-US",
            "zh-Hans",
            "hi",
            "es-MX",
            "fr-FR",
            "ar-SA",
            "bn-BD",
            "pt-BR",
            "ru",
            "ur-PK",
            "th"
        ]
    }
}

extension SmokeTests {
    func testGPSActivityCameraRangesAndInvalidFixes() throws {
        XCTAssertEqual(GPSActivity.allCases, [.walk, .hike, .bicycle, .run, .motorcycle, .car, .train, .aircraft, .boat])
        for (index, activity) in GPSActivity.allCases.enumerated() {
            XCTAssertEqual(GPSActivity.variant(index + 7), activity)
            XCTAssertEqual(activity.variantIndex, index + 7)
            let stationary = activity.cameraDistance(speed: 0)
            XCTAssertGreaterThan(stationary, 0)
            for speed in [nil, -1.0, .nan, .infinity] as [Double?] {
                XCTAssertEqual(activity.cameraDistance(speed: speed), stationary)
            }
            XCTAssertGreaterThan(activity.cameraDistance(speed: 5), stationary)
            XCTAssertGreaterThan(activity.cameraDistance(speed: 10), activity.cameraDistance(speed: 5))
            XCTAssertLessThanOrEqual(activity.cameraDistance(speed: .greatestFiniteMagnitude), 100_000)
        }
        XCTAssertNil(GPSActivity.variant(6))
        XCTAssertNil(GPSActivity.variant(16))

        let now = Date()
        func fix(lat: Double, accuracy: Double = 5, age: TimeInterval = 0) -> GPSTrailPoint? {
            let location = CLLocation(coordinate: .init(latitude: lat, longitude: 0),
                                      altitude: 820, horizontalAccuracy: accuracy, verticalAccuracy: -1,
                                      course: -1, speed: -1, timestamp: now.addingTimeInterval(-age))
            return GPSTrailPoint(location, now: now)
        }
        XCTAssertNil(fix(lat: 0))
        XCTAssertNil(fix(lat: 2, accuracy: -1))
        XCTAssertNil(fix(lat: 2, age: 31))
        XCTAssertNil(fix(lat: 2, age: -60))
        let point = try XCTUnwrap(fix(lat: 2))
        XCTAssertNil(point.speed)
        XCTAssertNil(point.course)
        XCTAssertNil(point.altitude)
    }

    @MainActor
    func testGPSTrailsPauseDisconnectAndPersistLocally() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let archive = GPSTrailArchive(directory: directory)
        let recorder = GPSTrailSession(archive: archive)
        let now = Date()
        func point(_ seconds: Double, _ latitude: Double) throws -> GPSTrailPoint {
            let time = now.addingTimeInterval(seconds)
            let location = CLLocation(coordinate: .init(latitude: latitude, longitude: 99),
                                      altitude: 70, horizontalAccuracy: 3, verticalAccuracy: 2,
                                      course: 0, speed: 5, timestamp: time)
            return try XCTUnwrap(GPSTrailPoint(location, now: time))
        }
        let start = try point(0, 14)
        recorder.start(.hike, point: start, now: now)
        recorder.start(.aircraft, point: nil, now: now)
        XCTAssertEqual(recorder.recordingActivity, .hike)
        recorder.record(try point(0, 14.02))
        recorder.record(try point(1, 14.000001))
        recorder.record(try point(2, 14.0001))
        recorder.record(try point(1, 14.12))
        XCTAssertEqual(recorder.trail?.count, 2)
        let before = try XCTUnwrap(recorder.trail?.distance)
        XCTAssertEqual(before, 11, accuracy: 1)
        recorder.setActive(false)
        recorder.record(try point(4, 15))
        recorder.setActive(true, now: now.addingTimeInterval(7))
        recorder.record(try point(6, 15.1))
        recorder.record(try point(8, 15.2))
        recorder.record(try point(40, 15.3))
        XCTAssertEqual(recorder.trail?.count, 4)
        XCTAssertEqual(recorder.trail?.legs.count, 3)
        XCTAssertEqual(recorder.trail?.distance, before)
        let whileRecording = try await recorder.savedTrails()
        XCTAssertTrue(whileRecording.isEmpty)
        recorder.stop()
        XCTAssertNil(recorder.recordingActivity)
        let summaries = try await recorder.savedTrails()
        XCTAssertEqual(summaries.count, 1)
        let item = try XCTUnwrap(summaries.first)
        let loaded = try await archive.load(item.id)
        XCTAssertEqual(loaded.activity, .hike)
        XCTAssertEqual(loaded.legs.count, 3)
        XCTAssertEqual(loaded.distance, before, accuracy: 0.001)
        XCTAssertEqual(loaded.last?.latitude, 15.3)
        XCTAssertEqual(loaded.last?.speed, 5)
        try await archive.delete(item.id)
        recorder.start(.walk, point: nil)
        recorder.stop()
        XCTAssertNotNil(recorder.message)
        let empty = try await recorder.savedTrails()
        XCTAssertTrue(empty.isEmpty)
    }
}
