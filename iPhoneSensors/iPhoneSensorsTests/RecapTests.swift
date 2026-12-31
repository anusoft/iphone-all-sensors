import AVFoundation
import SwiftUI
import XCTest
@testable import iPhoneSensors

final class RecapTests: XCTestCase {
    private let calendar = RecapCalendar.make(timeZone: TimeZone(identifier: "Asia/Bangkok") ?? .current)
    private static let styles: [RecapStyle] = {
        let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("iPhoneSensors/RecapStyles")
        return RecapStyle.load((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil))?.filter { $0.pathExtension == "json" } ?? [])
    }()

    private func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 0, _ minute: Int = 0) throws -> Date {
        try XCTUnwrap(calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute)))
    }
    private func sampleStory(level: Double = 0.86) -> RecapStory {
        RecapStory(.sample(2026, calendar: calendar), previous: .sample(2025, level: level, calendar: calendar), calendar: calendar)
    }
    private func film(_ look: RecapStyle, _ language: AppLanguage = .english, _ shape: RecapShape = .portrait) -> RecapFilm {
        var settings = RecapSettings()
        settings.language = language.rawValue
        settings.shape = shape
        let pages = sampleStory().pages(settings, metric: true, isSample: true)
        return RecapFilm(pages: pages, timeline: RecapTimeline(pages, tempo: look.tempo), look: look, palette: look.palettes[0],
                         font: RecapFont.with(look.font), language: language, size: shape.size)
    }

    // MARK: Figures

    func testPhoneAndWatchSleepCountsOnce() throws {
        let watch = DateInterval(start: try date(2026, 3, 1, 23), end: try date(2026, 3, 2, 6))
        let phone = DateInterval(start: try date(2026, 3, 1, 22, 30), end: try date(2026, 3, 2, 5))
        let nap = DateInterval(start: try date(2026, 3, 2, 14), end: try date(2026, 3, 2, 15))
        let nights = RecapMerge.sleepHours([watch, nap, phone, watch], calendar: calendar)
        XCTAssertEqual(nights.count, 1)
        XCTAssertEqual(try XCTUnwrap(nights[date(2026, 3, 2)]), 8.5, accuracy: 0.001)
    }

    func testSameWorkoutFromTwoAppsCountsOnce() throws {
        let start = try date(2026, 5, 4, 7)
        let run = RecapWorkout(activity: 37, start: start, seconds: 3_600)
        let copy = RecapWorkout(activity: 37, start: start.addingTimeInterval(60), seconds: 3_300)
        let later = RecapWorkout(activity: 57, start: start.addingTimeInterval(3_500), seconds: 1_800)
        XCTAssertEqual(RecapMerge.workouts([copy, later, run]), [run, later])
    }

    func testStreakNeedsConsecutiveDays() throws {
        var year = RecapYear(year: 2026)
        for (day, steps) in [(1, 9_000.0), (2, 8_000), (3, 7_999), (4, 9_000), (5, 12_000), (6, 8_500), (8, 20_000)] {
            year.days.append(RecapDay(date: try date(2026, 1, day), steps: steps))
        }
        let story = RecapStory(year, calendar: calendar)
        XCTAssertEqual(story.streakDays, 3)
        XCTAssertEqual(story.streak, 3..<6)
        XCTAssertEqual(story.bestDay, .init(date: try date(2026, 1, 8), value: 20_000))
        XCTAssertEqual(story.totalSteps, 74_499)
        XCTAssertNil(story.stepsByDay[6])
    }

    func testUnfinishedYearIsComparedWithTheSameStretch() throws {
        var now = RecapYear(year: 2026), before = RecapYear(year: 2025)
        for offset in 0..<60 { now.days.append(RecapDay(date: try date(2026, 1, 1 + offset), steps: 6_000)) }
        for offset in 0..<365 { before.days.append(RecapDay(date: try date(2025, 1, 1 + offset), steps: offset < 60 ? 5_000 : 50_000)) }
        let story = RecapStory(now, previous: before, now: try date(2026, 3, 2), calendar: calendar)
        XCTAssertEqual(try XCTUnwrap(story.stepsChange).ratio, 0.2, accuracy: 0.001)
    }

    func testNothingRecordedShowsNothing() {
        let story = RecapStory(RecapYear(year: 2026), previous: RecapYear(year: 2025), calendar: calendar)
        XCTAssertEqual(story.pages(RecapSettings()).map(\.scene), [.open, .end])
        XCTAssertTrue(RecapYear(year: 2026).isEmpty)
    }

    /// Without a Watch there is only a Move ring, so "every ring" would always be 0.
    func testPhoneWithoutWatchCountsTheMoveRing() throws {
        let year = RecapYear.sample(2026, calendar: calendar).phoneOnly()
        let story = RecapStory(year, calendar: calendar), pages = story.pages(RecapSettings())
        let rings = try XCTUnwrap(pages.first { $0.scene == .rings })
        XCTAssertGreaterThan(story.moveClosed, 0)
        XCTAssertEqual(rings.title, RecapText.t("moveRing", .english))
        XCTAssertEqual(rings.value?.amount, Double(story.moveClosed))
        guard case .rings(let drawn) = rings.art else { return XCTFail("no rings") }
        XCTAssertEqual(drawn.count, 1)
    }

    func testAWatchYearStillCountsEveryRing() throws {
        let story = RecapStory(.sample(2026, calendar: calendar), calendar: calendar)
        let rings = try XCTUnwrap(story.pages(RecapSettings()).first { $0.scene == .rings })
        XCTAssertEqual(rings.title, RecapText.t("rings", .english))
        XCTAssertEqual(rings.value?.amount, Double(story.ringsClosed))
    }

    func testAFewHeartRateDaysAreNotAYear() {
        let year = RecapYear.sample(2026, calendar: calendar).phoneOnly()
        XCTAssertFalse(RecapStory(year, calendar: calendar).pages(RecapSettings()).contains { $0.scene == .heart })
    }

    func testAFewWeeksOfSleepShowTheAverageWithoutAChart() throws {
        let year = RecapYear.sample(2026, calendar: calendar)
        func sleep(_ year: RecapYear) throws -> RecapPage {
            try XCTUnwrap(RecapStory(year, calendar: calendar).pages(RecapSettings()).first { $0.scene == .sleep })
        }
        XCTAssertEqual(try sleep(year.phoneOnly()).art, .none)
        XCTAssertNotEqual(try sleep(year).art, .none)
    }

    func testYearIsGregorianAndJanuaryLooksBack() throws {
        XCTAssertEqual(RecapCalendar.defaultYear(now: try date(2026, 12, 31, 23), calendar: calendar), 2026)
        XCTAssertEqual(RecapCalendar.defaultYear(now: try date(2027, 1, 5), calendar: calendar), 2026)
    }

    func testThirtyDayAccessIsNoticedOnlyWhenItHidesTheYear() throws {
        let calendar = RecapCalendar.make()
        let december = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: 1)))
        XCTAssertEqual(RecapCalendar.limit(from: december, hiding: 2026, calendar: calendar), december)
        XCTAssertNil(RecapCalendar.limit(from: december, hiding: 2027, calendar: calendar))
        XCTAssertNil(RecapCalendar.limit(from: nil, hiding: 2026, calendar: calendar))
    }

    func testHiddenNumbersLeaveNoFigures() {
        var settings = RecapSettings()
        settings.hidesNumbers = true
        for page in sampleStory().pages(settings, metric: true) {
            XCTAssertNil(page.value, page.scene.rawValue)
            switch page.art {
            case .rows(let rows): XCTAssertTrue(rows.allSatisfy { $0.value == nil })
            case .rings(let rings): XCTAssertTrue(rings.allSatisfy { $0.value == nil })
            case .pairs(let pairs): XCTAssertTrue(pairs.allSatisfy { $0.change == nil })
            default: break
            }
        }
    }

    // MARK: Words and styles

    func testEveryLanguageHasEveryWord() {
        XCTAssertEqual(Set(RecapText.languages), Set(AppLanguage.allCases))
        for (key, row) in RecapText.table {
            XCTAssertEqual(row.count, RecapText.languages.count, key)
            for text in row {
                XCTAssertFalse(text.isEmpty, key)
                for mark in ["{n}", "{year}", "{date}"] { XCTAssertEqual(text.contains(mark), row[0].contains(mark), "\(key): \(text)") }
            }
        }
        for scene in RecapScene.allCases { XCTAssertNotNil(RecapText.table[scene.rawValue], scene.rawValue) }
        for sport in RecapSport.allCases { XCTAssertNotNil(RecapText.table["sport." + sport.rawValue], sport.rawValue) }
    }

    func testStylesAreCompleteAndReadable() {
        XCTAssertGreaterThanOrEqual(Self.styles.count, 6)
        XCTAssertEqual(Set(Self.styles.map(\.id)).count, Self.styles.count)
        for style in Self.styles {
            XCTAssertTrue(RecapFont.all.contains { $0.id == style.font }, style.id)
            for palette in style.palettes {
                for scene in 0..<12 {
                    let paint = RecapPaint(palette, scene: scene), name = "\(style.id) \(palette.id) \(scene)"
                    XCTAssertGreaterThanOrEqual(paint.ink.contrast(with: paint.background), 4.5, name)
                    XCTAssertGreaterThanOrEqual(paint.muted.contrast(with: paint.background), 3, name)
                    XCTAssertGreaterThanOrEqual(paint.accent.contrast(with: paint.background), 3, name)
                    XCTAssertEqual(Set(paint.trio).count, 3, name)
                }
            }
        }
    }

    func testScenesOverlapAndTheClipIsShort() {
        for style in Self.styles {
            let timeline = film(style).timeline
            XCTAssertTrue((25...75).contains(timeline.duration), "\(style.id): \(timeline.duration)")
            for index in timeline.starts.indices.dropFirst() {
                XCTAssertEqual(timeline.starts[index - 1] + timeline.lengths[index - 1] - timeline.starts[index], timeline.overlap, accuracy: 0.001)
            }
        }
    }

    // MARK: Pictures and video

    private func pixels(_ image: CGImage) -> [UInt32] {
        var pixels = [UInt32](repeating: 0, count: 60 * 60)
        pixels.withUnsafeMutableBytes { buffer in
            guard let space = CGColorSpace(name: CGColorSpace.sRGB) else { return }
            CGContext(data: buffer.baseAddress, width: 60, height: 60, bitsPerComponent: 8, bytesPerRow: 240, space: space,
                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?.draw(image, in: CGRect(x: 0, y: 0, width: 60, height: 60))
        }
        return pixels
    }

    @MainActor func testSameTimeGivesTheSamePicture() throws {
        for style in Self.styles {
            let film = film(style)
            for time in [1.8, film.timeline.starts[1] + 0.2, film.timeline.starts[5] + 2.5] {
                let first = pixels(try XCTUnwrap(RecapVideo.image(film.frame(at: time))))
                XCTAssertGreaterThan(Set(first).count, 20, "\(style.id) at \(time) looks blank")
                XCTAssertEqual(first, pixels(try XCTUnwrap(RecapVideo.image(film.frame(at: time)))), "\(style.id) at \(time)")
            }
        }
    }

    @MainActor func testVideoHasTheChosenShapeAndLength() async throws {
        let look = try XCTUnwrap(Self.styles.first)
        for shape in RecapShape.allCases {
            let film = film(look, .thai, shape)
            let url = try await RecapVideo.write(size: film.size, duration: 0.5, name: "test-\(shape.rawValue)", frame: { film.frame(at: $0 + 2) }, progress: { _ in })
            let asset = AVURLAsset(url: url)
            let track = try await asset.loadTracks(withMediaType: .video).first
            let size = try await XCTUnwrap(track).load(.naturalSize)
            let duration = try await asset.load(.duration).seconds
            XCTAssertEqual(size, shape.size)
            XCTAssertEqual(duration, 0.5, accuracy: 0.05)
        }
        RecapVideo.clean()
        XCTAssertFalse(FileManager.default.fileExists(atPath: RecapVideo.folder.path))
    }

    @MainActor func testCancelledVideoLeavesNoFile() async throws {
        let film = film(try XCTUnwrap(Self.styles.first))
        let task = Task { try await RecapVideo.write(size: film.size, duration: 30, name: "cancel", frame: { film.frame(at: $0) }, progress: { _ in }) }
        try await Task.sleep(for: .milliseconds(300))
        task.cancel()
        do { _ = try await task.value; XCTFail("The video finished") } catch { XCTAssertTrue(error is CancellationError, "\(error)") }
        XCTAssertFalse(FileManager.default.fileExists(atPath: RecapVideo.folder.path))
    }
}
