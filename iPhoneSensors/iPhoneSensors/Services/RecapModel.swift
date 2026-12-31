import Foundation
import Observation

/// Counts and timings only, never a health value. Debug builds also print them,
/// so a run on a device can be checked from the Mac.
func recapLog(_ message: String) {
    appLog("[Recap] " + message)
    #if DEBUG
    FileHandle.standardError.write(Data(("[Recap] " + message + "\n").utf8))
    #endif
}

@MainActor @Observable
final class RecapModel {
    enum Phase: Equatable { case checking, ask, loading, ready, empty, unavailable, failed(String) }

    private(set) var phase = Phase.checking
    private(set) var story: RecapStory?
    private(set) var years: [Int] = []
    private(set) var isSample = false
    /// Set when Health hides the start of the year shown.
    private(set) var limitedFrom: Date?
    var year: Int

    @ObservationIgnored private let health = RecapHealth()
    @ObservationIgnored private var loaded: [Int: RecapYear] = [:]
    @ObservationIgnored private var request = 0

    init() { year = RecapCalendar.defaultYear(calendar: RecapCalendar.make()) }

    func start() async {
        guard phase == .checking else { return }
        if CommandLine.arguments.contains("--recap-sample") { return showSample() }
        guard RecapHealth.isAvailable else { phase = .unavailable; return }
        if await health.needsRequest() {
            recapLog("Health access not asked yet")
            phase = .ask
        } else { await load() }
        #if DEBUG
        if CommandLine.arguments.contains("--recap-audit") { await health.audit() }
        #endif
    }

    /// Shows Apple's Health sheet. Its answer is never revealed to the app, so
    /// what comes back decides between the recap and the empty page.
    func askForAccess() async {
        do { try await health.request(); await load() } catch { phase = .failed(error.localizedDescription) }
    }

    func select(_ year: Int) async {
        guard year != self.year else { return }
        self.year = year
        if isSample { showSample() } else { await load() }
    }

    /// Reads Health again, for example after access was switched on in Settings.
    func reload() async {
        loaded = [:]
        years = []
        // "Not Now" on Apple's sheet leaves the question open, so ask again.
        if await health.needsRequest() { await askForAccess() } else { await load() }
    }

    /// Reads Health again behind the clip on screen: a watch's app can take hours to
    /// send its older days. By itself it changes the clip only when more days were
    /// found and `mayReplace` allows it, so today's next step never restarts it.
    func refresh(asked: Bool, mayReplace: () -> Bool = { true }) async {
        guard !isSample, phase == .ready || phase == .empty else { return }
        let current = request, wanted = year
        async let now = health.load(wanted)
        async let before = health.load(wanted - 1)
        guard let this = try? await now, let last = try? await before else { return }
        let known = await health.years(), limit = RecapCalendar.limit(from: await health.limitedFrom(), hiding: wanted, calendar: health.calendar)
        guard current == request, mayReplace() else { return }
        let fresh = RecapStory(this, previous: last, calendar: health.calendar)
        guard asked || fresh.coverage != story?.coverage else { return }
        recapLog("read again: " + this.coverage)
        loaded = [wanted: this, wanted - 1: last]
        years = known.contains(wanted) ? known : years
        limitedFrom = limit
        story = fresh
        phase = this.isEmpty ? .empty : .ready
    }

    func load() async {
        request += 1
        let current = request
        isSample = false
        phase = .loading
        do {
            if years.isEmpty { years = await health.years() }
            if !years.contains(year), let newest = years.first { year = newest }
            let wanted = year
            async let now = data(wanted)
            async let before = data(wanted - 1)
            let (this, last) = try await (now, before)
            let limit = RecapCalendar.limit(from: await health.limitedFrom(), hiding: wanted, calendar: health.calendar)
            guard current == request else { return }
            recapLog(this.coverage)
            recapLog(last.coverage)
            recapLog("history limited: \(limit != nil)")
            limitedFrom = limit
            story = RecapStory(this, previous: last, calendar: health.calendar)
            phase = this.isEmpty ? .empty : .ready
            recapLog("scenes with data: \(story?.availableScenes.count ?? 0)")
        } catch {
            guard current == request else { return }
            recapLog("Reading Health failed: \((error as NSError).domain) \((error as NSError).code)")
            phase = .failed(error.localizedDescription)
        }
    }

    func showSample() {
        request += 1
        isSample = true
        limitedFrom = nil
        years = [year]
        let calendar = health.calendar
        story = RecapStory(.sample(year, calendar: calendar), previous: .sample(year - 1, level: 0.86, calendar: calendar), calendar: calendar)
        phase = .ready
    }

    private func data(_ year: Int) async throws -> RecapYear {
        if let known = loaded[year] { return known }
        let fresh = try await health.load(year)
        loaded[year] = fresh
        return fresh
    }
}
