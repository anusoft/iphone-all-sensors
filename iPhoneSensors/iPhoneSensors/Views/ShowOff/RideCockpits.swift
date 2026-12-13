import SceneKit
import SwiftUI
import CoreMotion

enum Ride: String, CaseIterable, Identifiable {
    case piggyback = "Piggyback", horse = "Horse", elephant = "Elephant"
    case rowboat = "Rowboat", jetSki = "Jet ski", fishing = "Fishing boat"
    case bicycle = "Bicycle", mountain = "Mountain bike", motorcycle = "Motorcycle"
    case tuk = "Thai tuk-tuk", taxi = "Taxi", beetle = "VW Beetle", racing = "Race car"
    case crawl = "Crawl", walk = "Walk", run = "Run", treadmill = "Treadmill"
    case upstairs = "Upstairs", downstairs = "Downstairs"
    case waterSlide = "Water slide", iceSlide = "Ice slide", ski = "Ski", snowboard = "Snowboard"
    case skateboard = "Skateboard", inline = "Rollerblades", quad = "Roller skates", skating = "Ice skates"
    case starship = "SpaceX Starship"

    var id: String { rawValue }

    enum Group: String, CaseIterable {
        case passenger = "Riding", road = "Road & trail", marine = "Water", foot = "On foot"
        case sport = "Slides, boards & skates", space = "Space"
    }

    var group: Group {
        switch self {
        case .piggyback, .horse, .elephant: .passenger
        case .bicycle, .mountain, .motorcycle, .tuk, .taxi, .beetle, .racing: .road
        case .rowboat, .jetSki, .fishing: .marine
        case .crawl, .walk, .run, .treadmill, .upstairs, .downstairs: .foot
        case .starship: .space
        default: .sport
        }
    }

    var icon: String {
        switch self {
        case .piggyback: "person.2.fill"
        case .horse: "figure.equestrian.sports"
        case .elephant: "pawprint.fill"
        case .bicycle, .mountain: "bicycle"
        case .motorcycle: "motorcycle.fill"
        case .tuk, .taxi, .beetle, .racing: "car.fill"
        case .rowboat: "figure.rower"
        case .jetSki, .fishing: "ferry.fill"
        case .upstairs, .downstairs: "figure.stairs"
        case .walk, .crawl: "figure.walk"
        case .run, .treadmill: "figure.run"
        case .waterSlide: "water.waves"
        case .iceSlide, .skating: "snowflake"
        case .ski: "figure.skiing.downhill"
        case .snowboard: "figure.snowboarding"
        case .skateboard: "figure.skateboarding"
        case .inline, .quad: "figure.roll"
        case .starship: "sparkles"
        }
    }

    var topSpeed: Float {
        switch self {
        case .crawl: 0.9
        case .upstairs, .downstairs: 1.5
        case .walk, .piggyback: 2
        case .elephant, .rowboat: 3
        case .run, .treadmill: 5
        case .horse, .bicycle, .mountain, .fishing: 10
        case .motorcycle: 30
        case .tuk: 16
        case .taxi, .beetle, .jetSki: 22
        case .racing: 55
        case .ski, .snowboard: 18
        case .starship: 12
        default: 8
        }
    }

    var action: String {
        switch self {
        case .rowboat: "Row"
        case .bicycle, .mountain: "Pedal"
        case .upstairs, .downstairs: "Step"
        case .crawl, .walk, .run: rawValue
        case .treadmill: "Run"
        case .piggyback, .horse, .elephant: "Ride"
        case .waterSlide, .iceSlide: "Slide"
        case .ski, .snowboard: "Glide"
        case .inline, .quad, .skating, .skateboard: "Push"
        default: "Throttle"
        }
    }

    var grade: Float {
        switch self {
        case .upstairs: 0.45
        case .downstairs: -0.45
        case .waterSlide, .iceSlide: -0.19
        case .ski, .snowboard: -0.12
        default: 0
        }
    }

    var lane: Float {
        switch self {
        case .treadmill: 0
        case .upstairs, .downstairs, .waterSlide, .iceSlide: 0.56
        case .rowboat, .fishing, .jetSki: 6
        default: 2.55
        }
    }

    var eyeHeight: Float {
        switch self {
        case .piggyback, .horse: 2.1
        case .elephant: 2.85
        case .crawl, .iceSlide, .waterSlide: 0.55
        case .racing, .rowboat: 0.88
        case .taxi, .beetle, .jetSki: 1.22
        default: 1.6
        }
    }

    func matches(_ query: String) -> Bool {
        let aliases: [Ride: String] = [.piggyback: "riding on a person's back", .inline: "rollerblade inline skates",
                                      .tuk: "tuktuk tuk tuk", .beetle: "bettle volkswagen car", .jetSki: "jetski",
                                      .racing: "racing car", .bicycle: "bike", .upstairs: "walking up stairs",
                                      .downstairs: "walking down stairs", .starship: "rocket spacecraft"]
        return [rawValue, group.rawValue, aliases[self] ?? "", "Cockpits"].contains { $0.localizedStandardContains(query) }
    }
}

struct RideLauncher: View {
    var query = ""
    @State private var open = false
    private var choices: [Ride] { query.isEmpty ? Ride.allCases : Ride.allCases.filter { $0.matches(query) } }

    var body: some View {
        Button {
            open = true
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "steeringwheel").font(.title2)
                Text(choices.count == 1 ? choices[0].rawValue : "Ride Cockpits").font(.headline)
                Spacer()
                Image(systemName: "chevron.forward").font(.caption)
            }
            .foregroundStyle(.white).padding(.horizontal, 16).frame(minHeight: 52)
            .background(LinearGradient(colors: [Color(red: 0.04, green: 0.30, blue: 0.33), Color(red: 0, green: 0.46, blue: 0.51)],
                                       startPoint: .leading, endPoint: .trailing), in: RoundedRectangle(cornerRadius: 14))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("rides.open")
        .fullScreenCover(isPresented: $open) {
            if choices.count == 1, let ride = choices.first {
                RideDestination(ride: ride, direct: true)
            } else {
                RidePicker(initialQuery: query)
            }
        }
    }
}

private struct RidePicker: View {
    @Environment(\.dismiss) private var dismiss
    @State private var selected: Ride?
    @State private var filter: String

    init(initialQuery: String) {
        _filter = State(initialValue: initialQuery)
    }

    var body: some View {
        NavigationStack {
            let rides = Ride.allCases.filter { filter.isEmpty || $0.matches(filter) }
            List {
                ForEach(Ride.Group.allCases, id: \.self) { group in
                    let items = rides.filter { $0.group == group }
                    if !items.isEmpty {
                        Section(group.rawValue) {
                            ForEach(items) { ride in
                                Button { selected = ride } label: {
                                    HStack {
                                        Label(ride.rawValue, systemImage: ride.icon)
                                        Spacer()
                                        Image(systemName: "chevron.forward").font(.caption).foregroundStyle(.secondary)
                                    }
                                }.accessibilityIdentifier("ride." + ride.rawValue)
                            }
                        }
                    }
                }
            }
            .overlay { if rides.isEmpty { ContentUnavailableView.search(text: filter) } }
            .searchable(text: $filter, prompt: "Search rides and activities")
            .navigationTitle("Ride Cockpits")
            .toolbar { Button("Done") { dismiss() } }
        }
        .fullScreenCover(item: $selected) { RideDestination(ride: $0) }
    }
}

private struct RideDestination: View {
    let ride: Ride
    var direct = false

    var body: some View {
        if ride == .starship {
            SolarFlight(starship: true)
        } else {
            RideScreen(ride: ride, direct: direct)
        }
    }
}

struct RidePhysics {
    var speed: Float = 0
    var distance: Float = 0
    var lateral: Float = 0
    var turn: Float = 0
    var cycle: Float = 0

    mutating func advance(_ ride: Ride, dt: Float, steer: Float, push: Float, powered: Bool, brake: Bool) {
        guard dt.isFinite, dt > 0, steer.isFinite, push.isFinite else { return }
        let step = min(0.06, dt)
        let steering = min(1, max(-1, steer))
        turn += (steering - turn) * (1 - exp(-step * 7))
        if abs(steering - turn) < 0.001 { turn = steering }
        let old = speed
        let limit = ride.topSpeed
        let coast: Float = ride.group == .foot ? 1.2 : ride.group == .sport ? 0.08 : 0.23
        let effort: Float = ride == .rowboat ? max(0, sin(cycle)) * 2.5 : 1
        let force = limit * (ride.group == .foot ? 0.95 : 0.38) * (effort + max(-2, min(2, push)))
        if brake { speed = max(0, speed - step * limit * 1.35) }
        else if powered { speed = min(limit, max(0, speed + step * (force - 0.16 * speed))) }
        else { speed = max(0, speed - step * coast * (speed + limit * 0.18)) }
        let travel = (old + speed) * (step / 2)
        distance += travel
        lateral = min(ride.lane, max(-ride.lane, lateral + turn * min(3.2, speed) * step))
        let stride: Float
        switch ride {
        case .crawl: stride = 0.71
        case .upstairs, .downstairs: stride = 0.80
        case .run, .treadmill: stride = 2.7
        case .horse, .ski: stride = 5
        case .inline, .quad, .skating: stride = 4
        default: stride = 1.6
        }
        let rate = ride == .rowboat ? (powered && !brake ? step * 3.7 : 0) : travel * 2 * Float.pi / stride
        cycle = (cycle + rate).truncatingRemainder(dividingBy: 2 * .pi)
    }
}

private struct RideScreen: View {
    let ride: Ride
    let direct: Bool
    @EnvironmentObject private var motion: MotionSensorManager
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @GestureState private var power = false
    @GestureState private var brake = false
    @State private var paused = false
    @State private var reset = 0
    @State private var center = 0
    @State private var display = RideDisplay()

    var body: some View {
        ZStack {
            RideViewport(ride: ride, motion: motion, active: !paused && phase == .active,
                         power: power, brake: brake, reduceMotion: reduceMotion,
                         reset: reset, center: center, display: $display).ignoresSafeArea()
            VStack(spacing: 5) {
                HStack {
                    Button { dismiss() } label: { Image(systemName: "chevron.backward").frame(width: 40, height: 42) }
                        .accessibilityLabel(direct ? "Back to search" : "Back to rides")
                    Spacer()
                    VStack(spacing: 2) {
                        Text(ride.rawValue).font(.headline).lineLimit(1).minimumScaleFactor(0.65)
                        Text(display.text).font(.caption.monospacedDigit()).accessibilityIdentifier("ride.speed")
                    }
                    Spacer()
                    Button { paused.toggle(); center += 1 } label: {
                        Image(systemName: paused ? "play.fill" : "pause.fill").frame(width: 40, height: 42)
                    }.accessibilityLabel(paused ? "Resume" : "Pause")
                }
                .padding(4).background(.black.opacity(0.70), in: RoundedRectangle(cornerRadius: 20))
                Spacer()
                Text(paused ? "Paused" : display.live ? "Simulation · Tilt to steer · Hold and push" : "Simulation · Drag to steer · Hold to move")
                    .font(.caption.bold()).lineLimit(1).minimumScaleFactor(0.65)
                    .padding(.horizontal, 10).padding(.vertical, 5).background(.black.opacity(0.7), in: Capsule())
                HStack(spacing: 10) {
                    hold("Brake", $brake, .orange)
                    VStack(spacing: 1) {
                        Button("Center") { center += 1 }
                        Button("Reset") { reset += 1; center += 1 }
                    }.font(.caption.bold()).buttonStyle(.bordered).background(.black.opacity(0.65), in: RoundedRectangle(cornerRadius: 12))
                    hold(ride.action, $power, .cyan)
                }
            }
            .padding(.horizontal, 12).padding(.vertical, 5)
        }
        .preferredColorScheme(.dark).foregroundStyle(.white)
        .onChange(of: phase) { _, state in if state != .active { paused = true } }
    }

    private func hold(_ title: String, _ held: GestureState<Bool>, _ tint: Color) -> some View {
        Text(title).font(.headline).lineLimit(1).minimumScaleFactor(0.7)
            .frame(maxWidth: 175, minHeight: 56)
            .background(held.wrappedValue ? tint.opacity(0.8) : .black.opacity(0.78), in: Capsule())
            .overlay(Capsule().stroke(tint, lineWidth: 2))
            .contentShape(Capsule())
            .gesture(DragGesture(minimumDistance: 0).updating(held) { _, active, _ in active = true })
            .disabled(paused).accessibilityAddTraits(.isButton)
            .accessibilityIdentifier(title == "Brake" ? "ride.brake" : "ride.power")
    }
}

private struct RideDisplay: Equatable {
    var text = "0.0 km/h · 0 m"
    var live = false
}

private struct RideViewport: UIViewRepresentable {
    let ride: Ride
    let motion: MotionSensorManager
    let active: Bool
    let power: Bool
    let brake: Bool
    let reduceMotion: Bool
    let reset: Int
    let center: Int
    @Binding var display: RideDisplay

    func makeUIView(context: Context) -> Stage { Stage(input: self) }
    func updateUIView(_ view: Stage, context: Context) { view.update(self) }
    static func dismantleUIView(_ view: Stage, coordinator: Void) { view.stop() }

    final class Stage: SCNView {
        private var input: RideViewport
        private var physics = RidePhysics()
        private var origin = MotionPose()
        private var link: CADisplayLink?
        private var lastFrame: Double?
        private var lastHUD = 0.0
        private var touch: Float?
        private var orientation = UIInterfaceOrientation.unknown
        private let course: RideCourse

        init(input: RideViewport) {
            self.input = input
            course = RideCourse(input.ride)
            super.init(frame: .zero, options: nil)
            backgroundColor = .systemTeal
            scene = course.scene
            pointOfView = course.camera
            antialiasingMode = .multisampling2X
            addGestureRecognizer(UIPanGestureRecognizer(target: self, action: #selector(drag(_:))))
        }

        required init?(coder: NSCoder) { nil }

        override func layoutSubviews() {
            super.layoutSubviews()
            course.fit(bounds.size)
        }

        func update(_ next: RideViewport) {
            if next.center != input.center { origin = MotionPose(); touch = nil }
            if next.reset != input.reset {
                physics = RidePhysics()
                course.apply(physics, reduce: next.reduceMotion)
                DispatchQueue.main.async { [weak self] in self?.input.display = RideDisplay() }
            }
            input = next
            if !next.active { stop() }
            else if link == nil {
                let timer = CADisplayLink(target: self, selector: #selector(tick(_:)))
                timer.preferredFrameRateRange = CAFrameRateRange(minimum: 24, maximum: 60, preferred: 30)
                timer.add(to: .main, forMode: .common)
                link = timer
            }
        }

        func stop() {
            link?.invalidate()
            link = nil
            lastFrame = nil
            touch = nil
        }

        @objc private func drag(_ gesture: UIPanGestureRecognizer) {
            if gesture.state == .changed && input.active {
                touch = Float(gesture.translation(in: self).x / max(40, bounds.width * 0.25))
            } else { touch = nil }
        }

        @objc private func tick(_ timer: CADisplayLink) {
            let dt = Float(timer.timestamp - (lastFrame ?? timer.timestamp))
            lastFrame = timer.timestamp
            let screen = window?.windowScene?.interfaceOrientation ?? .portrait
            if orientation != screen { orientation = screen; origin = MotionPose() }
            let data = input.motion.lastDeviceMotion
            let live = data.map { abs(ProcessInfo.processInfo.systemUptime - $0.timestamp) < 0.3 } ?? false
            var turn: Float = 0
            var push: Float = 0
            if live, let data {
                let q = data.attitude.quaternion
                let pose = origin.rotation(simd_quatf(ix: Float(q.x), iy: Float(q.y), iz: Float(q.z), r: Float(q.w)))
                let angle = MotionFlightCamera.steering(pose, orientation: screen)
                let right = pose.act(SIMD3<Float>(1,0,0))
                let lean = atan2(right.y, right.x)
                let steering = -angle.x - lean
                turn = abs(steering) > 0.045 ? steering * 2.1 : 0
                let a = data.userAcceleration
                push = abs(a.z) > 0.04 ? -Float(a.z) * 6 : 0
            } else { origin = MotionPose() }
            let previousTurn = physics.turn
            let previousDistance = physics.distance
            physics.advance(input.ride, dt: dt, steer: touch ?? turn, push: push, powered: input.power, brake: input.brake)
            if physics.speed > 0 || physics.turn != previousTurn || physics.distance != previousDistance || input.power {
                course.apply(physics, reduce: input.reduceMotion)
            }
            if timer.timestamp - lastHUD > 0.1 {
                lastHUD = timer.timestamp
                let text = String(format: "%.1f km/h · %.0f m", physics.speed * 3.6, physics.distance)
                let value = RideDisplay(text: text, live: live)
                if value != input.display { input.display = value }
            }
        }
    }
}
