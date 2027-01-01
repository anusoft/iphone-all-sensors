import SwiftUI

struct RootExperiencePresentation {
    enum Surface: Equatable {
        case permissionFlow
        case mainTabs
    }

    let hasCompletedPermissionFlow: Bool

    var surface: Surface {
        hasCompletedPermissionFlow ? .mainTabs : .permissionFlow
    }

    var showsMainTabs: Bool {
        surface == .mainTabs
    }
}

struct ContentView: View {
    @EnvironmentObject var sensorManager: SensorManager
    @EnvironmentObject var locManager: LocalizationManager
    @EnvironmentObject var diagnosticManager: DiagnosticManager
    @EnvironmentObject var screenshotRouter: ScreenshotRouter
    @Environment(\.colorScheme) var colorScheme
    @ObservedObject private var tabRouter = AppTabRouter.shared
    @AppStorage("hasCompletedPermissionFlow") private var hasCompletedPermissionFlow = false
    @ObservedObject private var toolboxRouter = ToolboxRouter.shared

    // Screenshot shortcut: launch with `--showoff <sensorID> <variantIdx>`
    // to skip straight into Show-Off Mode at a specific variant.
    private var screenshotShowOff: (String, Int)? {
        let args = CommandLine.arguments
        guard let idx = args.firstIndex(of: "--showoff"),
              idx + 2 < args.count,
              let variant = Int(args[idx + 2]) else { return nil }
        return (args[idx + 1], variant)
    }

    // Deterministic App Store capture: launch with `--screenshot <page-name>`
    // to render ScreenshotHeroView directly. This is collision-proof (unlike the
    // `allsensors://` URL scheme, which LaunchServices may disambiguate when more than one
    // installed app claims it) and drives the exact same routing target as the
    // `.onOpenURL` deep link. Used by screenshot/capture.sh.
    private var screenshotPageArg: ScreenshotPage? {
        let args = CommandLine.arguments
        guard let idx = args.firstIndex(of: "--screenshot"), idx + 1 < args.count else { return nil }
        return ScreenshotPage(pageName: args[idx + 1])
    }

    // Launch with `--ar` to jump straight into the Augmented Reality Sensor Suite
    // (used for runtime verification + App Store capture). Mirrors `--showoff`.
    private var launchesAR: Bool { CommandLine.arguments.contains("--ar") }
    /// Optional 1-based display number after `--ar` (e.g. `--ar 4`).
    private var arPageArg: Int {
        let args = CommandLine.arguments
        guard let idx = args.firstIndex(of: "--ar"), idx + 1 < args.count, let n = Int(args[idx + 1]) else { return 0 }
        return n - 1
    }

    // Launch with `--toolbox <id>` (network|bluetooth|nfc|camera|ai|pipelines|pipeline:<case>|hub) to open a
    // Toolbox directly — used for runtime verification and screenshots.
    private var toolboxArg: String? {
        let args = CommandLine.arguments
        guard let idx = args.firstIndex(of: "--toolbox"), idx + 1 < args.count else { return nil }
        return args[idx + 1]
    }

    /// Launch with `--ride <name>` (`solar` or a `Ride` name such as `Race_car`) to open a cockpit for store captures.
    private var rideArg: String? {
        let args = CommandLine.arguments
        guard let idx = args.firstIndex(of: "--ride"), idx + 1 < args.count else { return nil }
        return args[idx + 1].replacingOccurrences(of: "_", with: " ")
    }

    var body: some View {
        if CommandLine.arguments.contains("--recap") {
            NavigationStack { RecapView() }
        } else if let name = rideArg {
            Group {
                if let ride = Ride(rawValue: name) { RideDestination(ride: ride, direct: true) } else { SolarFlight() }
            }
            .onAppear { sensorManager.startAllSensors() }
        } else if let tool = toolboxArg {
            NavigationStack {
                if tool == "hub" { ToolboxHubView() } else { ToolboxHubView.destination(for: tool) }
            }
            .onAppear { sensorManager.startAllSensors() }
        } else if launchesAR {
            ARSensorSuiteView(initialPage: arPageArg)
                .onAppear { sensorManager.startAllSensors() }
        } else if let page = screenshotRouter.activePage ?? screenshotPageArg {
            // Deep-linked App Store capture surface. Pure mock data — no
            // sensors or permission flow — so the screenshot is deterministic.
            ScreenshotHeroView(page: page)
                .transition(.opacity)
        } else if let (sid, variant) = screenshotShowOff {
            ShowOffMode(initialSensorID: sid, initialVariant: variant, showsTutorial: false)
                .onAppear { sensorManager.startAllSensors() }
        } else {
            mainBody
        }
    }

    @ViewBuilder
    private var mainBody: some View {
        switch RootExperiencePresentation(hasCompletedPermissionFlow: hasCompletedPermissionFlow).surface {
        case .permissionFlow:
            PermissionRequestView(onComplete: {
                hasCompletedPermissionFlow = true
                sensorManager.startAllSensors()
            })
            .environmentObject(locManager)
            .transition(.opacity)
        case .mainTabs:
            mainTabs
                .onAppear { sensorManager.startAllSensors() }
                .fullScreenCover(item: $toolboxRouter.route) { route in
                    ToolboxDeepLinkHost(route: route)
                }
        }
    }

    // Five direct tabs — no system "More" overflow (which nested a second
    // navigation bar over Health and Logger). Environment and Diagnostics live
    // under System behind a pinned section switcher.
    private var mainTabs: some View {
        TabView(selection: $tabRouter.selected) {
            DashboardView()
                .tabItem { Label(locManager.t("tab.sensors"), systemImage: "sensor.tag.radiowaves.forward") }
                .tag(AppTab.sensors)

            // The tools read the language when they are drawn, so a new one starts the tab over.
            NavigationStack { ToolboxHubView() }
                .id(locManager.currentLanguage)
                .tabItem { Label(locManager.t("toolbox.hub.toolbox"), systemImage: "wrench.and.screwdriver") }
                .tag(AppTab.tools)

            SystemHubView()
                .tabItem { Label(locManager.t("tab.system"), systemImage: "iphone.gen3") }
                .tag(AppTab.system)

            HealthView()
                .tabItem { Label(locManager.t("tab.health"), systemImage: "heart.text.square") }
                .tag(AppTab.health)

            LoggerOverviewView()
                .tabItem { Label(locManager.t("tab.logger"), systemImage: "record.circle") }
                .tag(AppTab.logger)
        }
        .tint(.blue)
        .toolbarBackground(.visible, for: .tabBar)
        .toolbarBackground(colorScheme == .dark
                           ? Color.black.opacity(0.3)
                           : Color.white.opacity(0.3),
                           for: .tabBar)
    }
}

// MARK: - App tabs

enum AppTab: String {
    case sensors, tools, system, health, logger
}

/// Lets any view switch the root tab (e.g. a dashboard shortcut).
@MainActor
final class AppTabRouter: ObservableObject {
    static let shared = AppTabRouter()
    @Published var selected: AppTab = {
        // Launch with `--tab <name>` (sensors|tools|system|health|logger) for runtime checks and store captures.
        let args = CommandLine.arguments
        guard let idx = args.firstIndex(of: "--tab"), idx + 1 < args.count else { return .sensors }
        return AppTab(rawValue: args[idx + 1]) ?? .sensors
    }()
}

// MARK: - System tab: Device · Environment · Diagnostics

enum SystemSection: String, CaseIterable, Identifiable {
    case device, environment, diagnostics
    var id: String { rawValue }
    var titleKey: String {
        switch self {
        case .device: return "tab.system"
        case .environment: return "tab.environment"
        case .diagnostics: return "diagnostic.title"
        }
    }
}

private struct SystemSectionKey: EnvironmentKey {
    static let defaultValue: Binding<SystemSection>? = nil
}

extension EnvironmentValues {
    var systemSection: Binding<SystemSection>? {
        get { self[SystemSectionKey.self] }
        set { self[SystemSectionKey.self] = newValue }
    }
}

/// One tab, three pages. Only the selected page exists, so the other two do no work.
struct SystemHubView: View {
    @AppStorage("system.section") private var section: SystemSection = .device

    var body: some View {
        Group {
            switch section {
            case .device: SystemInfoView()
            case .environment: EnvironmentView()
            case .diagnostics: DiagnosticView()
            }
        }
        .environment(\.systemSection, $section)
    }
}

/// Pinned segmented switcher shown under the navigation bar of each System page.
private struct SystemSectionBar: ViewModifier {
    @Environment(\.systemSection) private var section
    @Environment(\.verticalSizeClass) private var verticalSize
    @EnvironmentObject private var locManager: LocalizationManager

    func body(content: Content) -> some View {
        if let section {
            content.safeAreaInset(edge: .top, spacing: 0) {
                Picker("", selection: section) {
                    ForEach(SystemSection.allCases) { s in
                        Text(locManager.t(s.titleKey)).tag(s)
                    }
                }
                .pickerStyle(.segmented)
                .frame(maxWidth: 680)
                .padding(.horizontal, 12)
                .padding(.vertical, verticalSize == .compact ? 4 : 8)
                .frame(maxWidth: .infinity)
                .background(.bar)
                .accessibilityIdentifier("system.sections")
            }
        } else {
            content
        }
    }
}

extension View {
    /// Adds the System tab's section switcher when the page is hosted by `SystemHubView`.
    func systemSectionBar() -> some View { modifier(SystemSectionBar()) }
}
