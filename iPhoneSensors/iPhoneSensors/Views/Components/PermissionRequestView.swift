import SwiftUI
import CoreLocation
import AVFoundation
import CoreMotion
import CoreBluetooth

/// The first-run pages in order.
///
/// App Review 5.1.1(iv): once a page explains a permission, its only way forward
/// is the system request. Never add a skip, "Not Now" or close control to these
/// pages. The person answers in Apple's own prompt.
enum FirstRunPage: CaseIterable {
    case consent, welcome, location, motion, camera, microphone, bluetooth, health, allSet

    var asksForPermission: Bool {
        switch self {
        case .consent, .welcome, .allSet: return false
        case .location, .motion, .camera, .microphone, .bluetooth, .health: return true
        }
    }

    /// Leaves out a permission iOS would not ask about, so that no explanation
    /// appears without a request behind it.
    static func flow(canAsk: (FirstRunPage) -> Bool) -> [FirstRunPage] {
        allCases.filter { !$0.asksForPermission || canAsk($0) }
    }
}

struct PermissionRequestView: View {
    var onComplete: () -> Void
    @EnvironmentObject var locManager: LocalizationManager
    @EnvironmentObject var sensorManager: SensorManager
    @Environment(\.colorScheme) var colorScheme

    @State private var pages = FirstRunPage.allCases
    @State private var currentStep = 0
    @State private var isProcessing = false
    /// No answer for a while. The button works again so that nobody gets stuck if
    /// iOS shows no prompt. An open prompt covers it, so it cannot skip one.
    @State private var isOverdue = false
    @State private var request = 0

    @AppStorage("consentGivenAt") private var consentGivenAt: Double = 0
    @AppStorage("consentAccepted") private var consentAccepted = false

    private var steps: [PermissionStep] { pages.map(step(for:)) }

    private func step(for page: FirstRunPage) -> PermissionStep {
        switch page {
        case .consent:
            return PermissionStep(
                title: locManager.t("consent.title"),
                subtitle: locManager.t("permission.subtitle.privacy"),
                icon: "hand.raised.fill",
                color: .blue,
                description: locManager.t("consent.description"),
                buttonTitle: locManager.t("permission.continue")
            )
        case .welcome:
            return PermissionStep(
                title: locManager.t("permission.welcome"),
                subtitle: locManager.t("permission.subtitle.allSensors"),
                icon: "sensor.tag.radiowaves.forward",
                color: .blue,
                description: locManager.t("permission.welcome.desc"),
                buttonTitle: locManager.t("permission.getStarted")
            )
        case .location:
            return PermissionStep(
                title: locManager.t("permission.location"),
                subtitle: locManager.t("permission.subtitle.location"),
                icon: "location.fill",
                color: .green,
                description: locManager.t("permission.location.desc"),
                buttonTitle: locManager.t("permission.continue")
            )
        case .motion:
            return PermissionStep(
                title: locManager.t("permission.motion"),
                subtitle: locManager.t("permission.subtitle.motion"),
                icon: "figure.walk",
                color: .blue,
                description: locManager.t("permission.motion.desc"),
                buttonTitle: locManager.t("permission.continue")
            )
        case .camera:
            return PermissionStep(
                title: locManager.t("permission.camera"),
                subtitle: locManager.t("permission.subtitle.camera"),
                icon: "camera.fill",
                color: .yellow,
                description: locManager.t("permission.camera.desc"),
                buttonTitle: locManager.t("permission.continue")
            )
        case .microphone:
            return PermissionStep(
                title: locManager.t("permission.microphone"),
                subtitle: locManager.t("permission.subtitle.microphone"),
                icon: "mic.fill",
                color: .orange,
                description: locManager.t("permission.microphone.desc"),
                buttonTitle: locManager.t("permission.continue")
            )
        case .bluetooth:
            return PermissionStep(
                title: locManager.t("permission.bluetooth"),
                subtitle: locManager.t("permission.subtitle.bluetooth"),
                icon: "antenna.radiowaves.left.and.right",
                color: .cyan,
                description: locManager.t("permission.bluetooth.desc"),
                buttonTitle: locManager.t("permission.continue")
            )
        case .health:
            return PermissionStep(
                title: locManager.t("tab.health"),
                subtitle: locManager.t("permission.subtitle.health"),
                icon: "heart.text.square",
                color: .red,
                description: locManager.t("health.disclaimer.text"),
                buttonTitle: locManager.t("permission.continue")
            )
        case .allSet:
            return PermissionStep(
                title: locManager.t("permission.allSet"),
                subtitle: "",
                icon: "checkmark.circle.fill",
                color: .green,
                description: locManager.t("permission.allSet.desc"),
                buttonTitle: locManager.t("permission.startUsing")
            )
        }
    }

    var body: some View {
        ZStack {
            // Midnight gradient background (dark) or warm off-white (light)
            Group {
                if colorScheme == .dark {
                    GeometryReader { geo in
                        RadialGradient(
                            gradient: Gradient(stops: [
                                .init(color: Color(red: 0.114, green: 0.227, blue: 0.369), location: 0.0),
                                .init(color: Color(red: 0.039, green: 0.039, blue: 0.094), location: 0.55),
                                .init(color: .black, location: 1.0)
                            ]),
                            center: .init(x: 0.3, y: 0.2),
                            startRadius: 0,
                            endRadius: geo.size.width * 1.2
                        )
                        .ignoresSafeArea()
                    }
                } else {
                    Color(red: 0.941, green: 0.933, blue: 0.914)
                        .ignoresSafeArea()
                }
            }

            PermissionPage {
                VStack(spacing: 16) {
                    // Glow icon
                    GlowIcon(
                        icon: steps[currentStep].icon,
                        color: steps[currentStep].color,
                        size: 68
                    )
                    .padding(.bottom, 8)

                    VStack(spacing: 8) {
                        Text(steps[currentStep].title)
                            .font(.system(size: 28, weight: .bold, design: .rounded))
                            .multilineTextAlignment(.center)
                            .foregroundStyle(colorScheme == .dark ? .white : .black)

                        if !steps[currentStep].subtitle.isEmpty {
                            Text(steps[currentStep].subtitle)
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.center)
                        }
                    }
                }
                VStack(spacing: 20) {
                    Text(steps[currentStep].description)
                        .font(.body)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .lineSpacing(4)

                    Button(action: handleMainButton) {
                        HStack(spacing: 8) {
                            if isProcessing, !isOverdue {
                                ProgressView()
                                    .tint(.white)
                            }
                            Text(steps[currentStep].buttonTitle)
                        }
                    }
                    .accessibilityIdentifier("permission.primary")
                    .buttonStyle(AppPrimaryButtonStyle(color: steps[currentStep].color))
                    .disabled(isProcessing && !isOverdue)

                    // Page indicators
                    HStack(spacing: 8) {
                        ForEach(0..<steps.count, id: \.self) { index in
                            Circle()
                                .fill(index == currentStep
                                      ? steps[currentStep].color
                                      : Color.gray.opacity(0.3))
                                .frame(width: 8, height: 8)
                                .scaleEffect(index == currentStep ? 1.0 : 0.85)
                                .animation(.easeInOut(duration: 0.2), value: currentStep)
                        }
                    }
                }
            }
        }
        .task { await preparePages() }
    }

    private func handleMainButton() {
        switch pages[currentStep] {
        case .consent:
            consentAccepted = true
            consentGivenAt = Date().timeIntervalSince1970
            nextStep()
        case .welcome: nextStep()
        case .allSet: onComplete()
        case .location: ask(requestLocation)
        case .motion: ask(requestMotion)
        case .camera: ask { _ = await AVCaptureDevice.requestAccess(for: .video) }
        case .microphone: ask { _ = await AVCaptureDevice.requestAccess(for: .audio) }
        case .bluetooth: ask(requestBluetooth)
        case .health: ask(requestHealth)
        }
    }

    private func nextStep() {
        withAnimation(.easeInOut(duration: 0.3)) {
            if currentStep < pages.count - 1 { currentStep += 1 }
        }
    }

    /// Shows the system request and moves on only once it has been answered.
    private func ask(_ show: @escaping @MainActor () async -> Void) {
        guard !isProcessing else { return finish(request) }
        isProcessing = true
        request += 1
        let current = request
        Task { @MainActor in
            await show()
            finish(current)
        }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(5))
            if isProcessing, request == current { isOverdue = true }
        }
    }

    /// Ignores a late answer to a request the person has already moved on from.
    private func finish(_ answered: Int) {
        guard isProcessing, request == answered else { return }
        isProcessing = false
        isOverdue = false
        nextStep()
    }

    private func canAsk(_ page: FirstRunPage) -> Bool {
        switch page {
        case .consent, .welcome, .allSet: return false
        case .location: return CLLocationManager().authorizationStatus == .notDetermined
        case .motion:
            return CMMotionActivityManager.isActivityAvailable()
                && CMMotionActivityManager.authorizationStatus() == .notDetermined
        case .camera: return AVCaptureDevice.authorizationStatus(for: .video) == .notDetermined
        case .microphone: return AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined
        case .bluetooth: return CBManager.authorization == .notDetermined
        case .health: return true // HealthKit only answers asynchronously, see `preparePages`.
        }
    }

    private func preparePages() async {
        guard currentStep == 0 else { return }
        pages = FirstRunPage.flow(canAsk: canAsk)
        let healthCanAsk = await sensorManager.healthManager.canRequestAuthorization()
        // Only a page still ahead may go, or the current one would shift.
        if !healthCanAsk, let index = pages.firstIndex(of: .health), index > currentStep {
            pages.remove(at: index)
        }
    }

    private func requestLocation() async {
        // Releasing the manager can take its request down with it.
        let manager = CLLocationManager()
        manager.requestWhenInUseAuthorization()
        await waitForAnswer { manager.authorizationStatus != .notDetermined }
    }

    private func requestMotion() async {
        // Motion has no request call. Starting updates brings up the prompt.
        let manager = CMMotionActivityManager()
        manager.startActivityUpdates(to: .main) { _ in }
        await waitForAnswer { CMMotionActivityManager.authorizationStatus() != .notDetermined }
        manager.stopActivityUpdates()
    }

    private func requestBluetooth() async {
        // Creating a manager brings up the prompt. Keep it until there is an answer.
        let manager = CBCentralManager(delegate: nil, queue: nil)
        await waitForAnswer { CBManager.authorization != .notDetermined }
        withExtendedLifetime(manager) {}
    }

    private func requestHealth() async {
        await withCheckedContinuation { continuation in
            sensorManager.healthManager.requestAuthorization { _ in continuation.resume() }
        }
    }

    /// Waits for the answer itself. The app state is no guide here: on iPad the
    /// app stays active behind a system prompt.
    private func waitForAnswer(_ answered: () -> Bool) async {
        let current = request
        while !answered(), isProcessing, request == current {
            try? await Task.sleep(for: .milliseconds(100))
        }
    }
}

struct PermissionStep {
    let title: String
    let subtitle: String
    let icon: String
    let color: Color
    let description: String
    let buttonTitle: String
}

/// The two parts stay together during rotation. Scrolling remains available
/// for long translations, short windows and accessibility text.
struct PermissionPage<Content: View>: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    @ViewBuilder var content: Content

    var body: some View {
        GeometryReader { geo in
            let short = geo.size.height < 480
            let paired = geo.size.width >= (short ? 524 : 620) && !typeSize.isAccessibilitySize
            let layout = paired
                ? AnyLayout(HStackLayout(spacing: short ? 16 : 32))
                : AnyLayout(VStackLayout(spacing: short ? 12 : 28))
            ScrollView {
                layout { content }
                    .padding(short ? 12 : 20)
                    .frame(maxWidth: paired ? 920 : 520, minHeight: geo.size.height)
                    .frame(maxWidth: .infinity)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
    }
}
