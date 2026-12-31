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
    case phone = "Virtual phone"

    case photon = "Photon"
    case electron = "Electron"
    case proton = "Proton"
    case neutron = "Neutron"
    case neutrino = "Neutrino"
    case atom = "Hydrogen atom"
    case water = "Water molecule"
    case oxygen = "Oxygen molecule"
    case cell = "Red blood cell"
    case pollen = "Pollen"
    case ant = "Ant"
    case bee = "Honeybee"
    case butterfly = "Butterfly"
    case dragonfly = "Dragonfly"
    case cat = "Cat"
    case dog = "Dog"
    case rabbit = "Rabbit"
    case tiger = "Tiger"
    case lion = "Lion"
    case cheetah = "Cheetah"
    case wolf = "Wolf"
    case deer = "Deer"
    case kangaroo = "Kangaroo"
    case panda = "Panda"
    case dolphin = "Dolphin"
    case shark = "Shark"
    case whale = "Blue whale"
    case turtle = "Sea turtle"
    case clownfish = "Clownfish"
    case ray = "Manta ray"
    case octopus = "Octopus"
    case penguin = "Penguin"
    case eagle = "Eagle"
    case owl = "Owl"
    case parrot = "Macaw"
    case duck = "Duck"
    case hummingbird = "Hummingbird"
    case swim = "Swim"
    case dive = "Scuba dive"
    case skydive = "Skydive"
    case scooter = "Kick scooter"
    case kart = "Go-kart"
    case suv = "SUV"
    case pickup = "Pickup truck"
    case bus = "City bus"
    case semi = "Semi truck"
    case tractor = "Tractor"
    case ambulance = "Ambulance"
    case kayak = "Kayak"
    case canoe = "Canoe"
    case sail = "Sailboat"
    case speedboat = "Speedboat"
    case sub = "Submarine"
    case plane = "Airliner"
    case heli = "Helicopter"
    case glider = "Glider"
    case balloon = "Hot air balloon"
    case drone = "Drone"
    case biplane = "Biplane"
    case seaplane = "Seaplane"
    case paraglider = "Paraglider"
    case comet = "Comet"
    case moon = "Moon"
    case mercury = "Mercury"
    case venus = "Venus"
    case earth = "Earth"
    case mars = "Mars"
    case jupiter = "Jupiter"
    case saturn = "Saturn"
    case uranus = "Uranus"
    case neptune = "Neptune"
    case sun = "Sun"

    var id: String { rawValue }

    enum Group: String, CaseIterable {
        case micro = "Particles & molecules"
        case tiny = "Tiny life"
        case land = "Land animals"
        case ocean = "Ocean animals"
        case bird = "Birds"
        case foot = "Human movement"
        case passenger = "Riding"
        case sport = "Slides, boards & skates"
        case road = "Road & trail"
        case marine = "Boats & water"
        case air = "Aircraft"
        case space = "Space & Solar System"

        var icon: String {
            switch self {
            case .micro: "atom"
            case .tiny: "leaf.fill"
            case .land: "pawprint.fill"
            case .ocean: "fish.fill"
            case .bird: "bird.fill"
            case .foot: "figure.walk"
            case .passenger: "figure.equestrian.sports"
            case .sport: "figure.skiing.downhill"
            case .road: "car.fill"
            case .marine: "ferry.fill"
            case .air: "airplane"
            case .space: "sparkles"
            }
        }

        var action: String {
            switch self {
            case .micro: "Pulse"
            case .tiny: "Move"
            case .land: "Run"
            case .ocean: "Swim"
            case .bird: "Flap"
            case .foot: "Move"
            case .passenger: "Ride"
            case .sport: "Glide"
            case .road: "Drive"
            case .marine: "Sail"
            case .air: "Fly"
            case .space: "Orbit"
            }
        }
    }

    struct Profile {
        let group: Group
        let tint: Int
        let speed: Float

        init(_ group: Group, _ tint: Int, _ speed: Float) {
            self.group = group
            self.tint = tint
            self.speed = speed
        }
    }

    var profile: Profile? {
        switch self {
        case .photon: Profile(.micro, 0xffda46, 16)
        case .electron: Profile(.micro, 0x41dfff, 12)
        case .proton: Profile(.micro, 0xff5575, 9)
        case .neutron: Profile(.micro, 0xa1bddb, 8)
        case .neutrino: Profile(.micro, 0xae87ff, 15)
        case .atom: Profile(.micro, 0x48e5b6, 6)
        case .water: Profile(.micro, 0x599aff, 5)
        case .oxygen: Profile(.micro, 0xef695a, 7)
        case .cell: Profile(.tiny, 0xe33e51, 4)
        case .pollen: Profile(.tiny, 0xffb13b, 3)
        case .ant: Profile(.tiny, 0x743932, 3)
        case .bee: Profile(.tiny, 0xffc430, 7)
        case .butterfly: Profile(.tiny, 0xc987fc, 4)
        case .dragonfly: Profile(.tiny, 0x18bdaa, 9)
        case .cat: Profile(.land, 0xf2934a, 7)
        case .dog: Profile(.land, 0xb6723d, 9)
        case .rabbit: Profile(.land, 0xe2d2c3, 6)
        case .tiger: Profile(.land, 0xf67c25, 13)
        case .lion: Profile(.land, 0xd99437, 12)
        case .cheetah: Profile(.land, 0xe5ad54, 24)
        case .wolf: Profile(.land, 0x7f94a6, 10)
        case .deer: Profile(.land, 0xaa6540, 11)
        case .kangaroo: Profile(.land, 0xbb7356, 8)
        case .panda: Profile(.land, 0xf5f1e5, 4)
        case .dolphin: Profile(.ocean, 0x65b3de, 11)
        case .shark: Profile(.ocean, 0x7995ab, 9)
        case .whale: Profile(.ocean, 0x316aa5, 6)
        case .turtle: Profile(.ocean, 0x63b476, 3)
        case .clownfish: Profile(.ocean, 0xff7629, 2)
        case .ray: Profile(.ocean, 0x344365, 5)
        case .octopus: Profile(.ocean, 0xd070a8, 4)
        case .penguin: Profile(.ocean, 0x192f49, 7)
        case .eagle: Profile(.bird, 0x77432a, 16)
        case .owl: Profile(.bird, 0xc68c67, 9)
        case .parrot: Profile(.bird, 0xf04739, 12)
        case .duck: Profile(.bird, 0x209570, 10)
        case .hummingbird: Profile(.bird, 0x27c59b, 8)
        case .swim: Profile(.foot, 0x249bd1, 2)
        case .dive: Profile(.foot, 0x173457, 1.5)
        case .skydive: Profile(.foot, 0xed6a38, 18)
        case .scooter: Profile(.road, 0xfcb037, 6)
        case .kart: Profile(.road, 0xf64e35, 14)
        case .suv: Profile(.road, 0x356da5, 24)
        case .pickup: Profile(.road, 0xcf4737, 21)
        case .bus: Profile(.road, 0xedae26, 15)
        case .semi: Profile(.road, 0x4371b2, 20)
        case .tractor: Profile(.road, 0x67a846, 8)
        case .ambulance: Profile(.road, 0xf1f5f8, 27)
        case .kayak: Profile(.marine, 0xe74429, 4)
        case .canoe: Profile(.marine, 0xb56f44, 3)
        case .sail: Profile(.marine, 0xfff2d1, 7)
        case .speedboat: Profile(.marine, 0xff6734, 18)
        case .sub: Profile(.marine, 0xf3b337, 6)
        case .plane: Profile(.air, 0xd3e5ee, 28)
        case .heli: Profile(.air, 0xef5346, 16)
        case .glider: Profile(.air, 0xecf7ff, 13)
        case .balloon: Profile(.air, 0xda7742, 4)
        case .drone: Profile(.air, 0x505973, 12)
        case .biplane: Profile(.air, 0xe94835, 14)
        case .seaplane: Profile(.air, 0xffa42e, 15)
        case .paraglider: Profile(.air, 0x4cd3ac, 8)
        case .comet: Profile(.space, 0xb8ecff, 13)
        case .moon: Profile(.space, 0x9dabb9, 5)
        case .mercury: Profile(.space, 0xb49580, 11)
        case .venus: Profile(.space, 0xf3bb68, 10)
        case .earth: Profile(.space, 0x3280dc, 9)
        case .mars: Profile(.space, 0xdb5c37, 8)
        case .jupiter: Profile(.space, 0xe9ab7d, 7)
        case .saturn: Profile(.space, 0xe0be77, 6)
        case .uranus: Profile(.space, 0x75dfea, 5)
        case .neptune: Profile(.space, 0x4368e8, 4)
        case .sun: Profile(.space, 0xffab22, 3)
        default: nil
        }
    }

    /// The one ride that follows the device 1:1, with no engine of its own.
    var mirrorsDevice: Bool { self == .phone }

    var scaled: Bool { group == .micro || group == .space || group == .tiny }
    var verticalRange: Float {
        if airborne || group == .space { return 3 }
        if submerged || group == .micro || self == .cell { return 1.35 }
        return 0
    }

    var submerged: Bool { group == .ocean || self == .dive || self == .sub || self == .swim }
    var airborne: Bool { group == .air || group == .bird || self == .skydive || [.bee,.butterfly,.dragonfly,.pollen].contains(self) }

    var group: Group {
        switch self {
        case .piggyback, .horse, .elephant: .passenger
        case .bicycle, .mountain, .motorcycle, .tuk, .taxi, .beetle, .racing: .road
        case .rowboat, .jetSki, .fishing: .marine
        case .crawl, .walk, .run, .treadmill, .upstairs, .downstairs, .phone: .foot
        case .starship: .space
        default: profile?.group ?? .sport
        }
    }

    var icon: String {
        switch self {
        case .phone: "iphone"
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
        default: group.icon
        }
    }

    var topSpeed: Float {
        switch self {
        case .crawl: 0.9
        case .phone: 3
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
        default: profile?.speed ?? 8
        }
    }

    func readout(speed: Float, distance: Float) -> String {
        // A hand-held object moves at hand speeds, so show it in the units the sensor uses.
        if mirrorsDevice { return String(format: "%.2f m/s · %.2f m", speed, distance) }
        return scaled ? LF("Scaled · %.1f u/s · %.0f u", speed, distance)
               : LF("%.1f km/h · %.0f m", speed * 3.6, distance)
    }

    var action: String {
        switch self {
        case .rowboat: "Row"
        case .bicycle, .mountain: "Pedal"
        case .upstairs, .downstairs: "Step"
        case .crawl, .walk, .run: rawValue
        case .treadmill: "Run"
        case .phone: "Move"
        case .piggyback, .horse, .elephant: "Ride"
        case .waterSlide, .iceSlide: "Slide"
        case .ski, .snowboard: "Glide"
        case .inline, .quad, .skating, .skateboard: "Push"
        case .kayak, .canoe: "Paddle"
        case .dive, .swim: "Swim"
        case .skydive: "Dive"
        case .rabbit, .kangaroo: "Hop"
        case .bee, .butterfly, .dragonfly: "Fly"
        case .sub: "Dive"
        default: profile?.group.action ?? "Throttle"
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
        case .phone: 0.3
        case .upstairs, .downstairs, .waterSlide, .iceSlide: 0.56
        case .rowboat, .fishing, .jetSki: 6
        default: 2.55
        }
    }

    var eyeHeight: Float {
        switch self {
        case .phone: 1.3
        case .piggyback, .horse: 2.1
        case .elephant: 2.85
        case .crawl, .iceSlide, .waterSlide: 0.55
        case .racing, .rowboat: 0.88
        case .taxi, .beetle, .jetSki: 1.22
        case .bus, .semi, .tractor: 2.6
        case .kart, .kayak, .canoe, .rabbit, .cat, .ant: 0.65
        default: group == .land ? 1.0 : 1.6
        }
    }

    private static let aliases: [Ride: String] = [.piggyback: "riding on a person's back", .inline: "rollerblade inline skates",
                                      .tuk: "tuktuk tuk tuk", .beetle: "bettle volkswagen car", .jetSki: "jetski",
                                      .racing: "racing car", .bicycle: "bike", .upstairs: "walking up stairs",
                                      .downstairs: "walking down stairs", .starship: "rocket spacecraft",
                                      .plane: "airplane jet", .bee: "bee insect", .parrot: "parrot",
                                      .photon: "light", .sun: "star", .earth: "world",
                                      .phone: "iphone ipad 1:1 hand scale"]

    func matches(_ query: String) -> Bool {
        let family = switch group {
        case .land, .ocean, .bird: "animals"
        case .space: self == .sun || self == .moon || self == .starship || self == .comet ? "" : "planet"
        case .road, .marine, .air: "vehicles"
        case .foot, .sport: "human"
        default: ""
        }
        return [rawValue, LS(rawValue), group.rawValue, LS(group.rawValue), Self.aliases[self] ?? "", family, "Cockpits"].contains { $0.localizedStandardContains(query) }
    }
}

struct RideLauncher: View {
    @Environment(\.verticalSizeClass) private var heightClass
    var query = ""
    @State private var open = false
    private var choices: [Ride] { query.isEmpty ? Ride.allCases : Ride.allCases.filter { $0.matches(query) } }

    var body: some View {
        Button {
            open = true
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "steeringwheel").font(.title2)
                VStack(alignment: .leading, spacing: 2) {
                    Text(choices.count == 1 ? LS(choices[0].rawValue) : L("Ride Cockpits")).font(.headline)
                    if query.isEmpty {
                        Text(heightClass == .compact ? L("\(choices.count) rides") : L("\(choices.count) first-person rides · Motion or touch")).font(.caption)
                    }
                }.lineLimit(1).minimumScaleFactor(0.7)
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

    private func row(_ ride: Ride) -> some View {
        Button { selected = ride } label: {
            HStack {
                Image(systemName: ride.icon)
                    .font(.headline)
                    .frame(width: 36, height: 36)
                    .foregroundStyle(.cyan)
                    .background(.cyan.opacity(0.13), in: RoundedRectangle(cornerRadius: 11))
                VStack(alignment: .leading, spacing: 3) {
                    Text(LS(ride.rawValue)).font(.headline).foregroundStyle(.primary)
                    Text(ride == .starship ? L("Free flight") : ride.mirrorsDevice ? L("Device motion") :
                         ride.verticalRange > 0 ? L("Steer and climb") : ride == .treadmill ? L("Belt speed") : L("Steer and brake"))
                        .font(.caption).foregroundStyle(.secondary)
                }.lineLimit(1).minimumScaleFactor(0.75)
                Spacer(minLength: 3)
                if ride != .starship && !ride.mirrorsDevice {
                    let limit = ride.scaled ? String(format: "%.0f u/s", ride.topSpeed) : String(format: "%.1f km/h", ride.topSpeed * 3.6)
                    Text(limit)
                        .font(.caption.monospacedDigit().bold())
                        .lineLimit(1).minimumScaleFactor(0.75)
                        .foregroundStyle(.mint)
                        .accessibilityLabel(L("Simulation speed limit, \(limit)"))
                }
                Image(systemName: "chevron.forward").font(.caption).foregroundStyle(.secondary)
            }
        }.accessibilityIdentifier("ride." + ride.rawValue)
    }

    var body: some View {
        NavigationStack {
            let rides = Ride.allCases.filter { filter.isEmpty || $0.matches(filter) }
            List {
                ForEach(Ride.Group.allCases, id: \.self) { group in
                    let items = rides.filter { $0.group == group }
                    if filter.isEmpty {
                        NavigationLink {
                            List(items) { row($0) }
                                .navigationTitle(LS(group.rawValue))
                                .navigationBarTitleDisplayMode(.inline)
                                .toolbar { Button(L("Done")) { dismiss() } }
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: group.icon)
                                    .frame(width: 36, height: 36)
                                    .background(.cyan.opacity(0.14), in: RoundedRectangle(cornerRadius: 10))
                                    .foregroundStyle(.cyan)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(LS(group.rawValue)).font(.headline)
                                    Text(items.prefix(3).map { LS($0.rawValue) }.joined(separator: " · "))
                                        .font(.caption).foregroundStyle(.secondary)
                                }.lineLimit(1).minimumScaleFactor(0.75)
                                Spacer()
                                Text("\(items.count)").font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
                            }
                        }.accessibilityIdentifier("category." + group.rawValue)
                    } else if !items.isEmpty {
                        Section(LS(group.rawValue)) { ForEach(items) { row($0) } }
                    }
                }
            }
            .overlay { if rides.isEmpty { ContentUnavailableView.search(text: filter) } }
            .searchable(text: $filter, placement: .navigationBarDrawer(displayMode: .always), prompt: L("Search rides and activities"))
            .navigationTitle(L("Ride Cockpits"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    NavigationLink { SceneDownloadsView() } label: {
                        Label(L("3D Downloads"), systemImage: "arrow.down.circle")
                    }.accessibilityIdentifier("scenes.downloads")
                }
                ToolbarItem(placement: .confirmationAction) { Button(L("Done")) { dismiss() } }
            }
        }
        .preferredColorScheme(.dark)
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

// Representative simulation masses in kg. Particle values use rounded NIST
// CODATA constants and planet values use JPL's planetary parameters.
extension Ride {
    var referenceMass: Double? {
        switch self {
        case .photon: 0
        case .phone: ControlScale.deviceMass
        case .neutrino: nil
        case .electron: 9.109e-31
        case .proton: 1.673e-27
        case .neutron: 1.675e-27
        case .atom: 1.674e-27
        case .water: 2.99e-26
        case .oxygen: 5.31e-26
        case .cell: 1e-13
        case .pollen: 1e-11
        case .ant: 5e-6
        case .bee: 1e-4
        case .butterfly, .dragonfly: 3e-4
        case .cat, .duck, .eagle: 4
        case .dog: 22
        case .rabbit: 2
        case .tiger, .lion: 180
        case .cheetah, .wolf, .kangaroo: 50
        case .deer, .panda, .turtle: 100
        case .dolphin: 180
        case .shark: 800
        case .whale: 120_000
        case .clownfish: 0.02
        case .ray: 1_000
        case .octopus, .penguin: 8
        case .owl, .parrot: 1
        case .hummingbird: 0.004
        case .piggyback: 140
        case .horse: 500
        case .elephant: 4_000
        case .scooter, .skateboard, .inline, .quad, .skating, .ski, .snowboard: 75
        case .crawl, .walk, .run, .treadmill, .upstairs, .downstairs, .swim, .waterSlide, .iceSlide: 70
        case .dive, .skydive: 90
        case .bicycle, .mountain: 85
        case .motorcycle: 220
        case .tuk: 400
        case .taxi: 1_500
        case .beetle, .racing: 850
        case .kart: 150
        case .suv, .pickup: 2_200
        case .bus, .semi: 12_000
        case .tractor, .ambulance: 4_500
        case .kayak, .canoe: 100
        case .rowboat: 160
        case .jetSki: 330
        case .fishing, .sail: 5_000
        case .speedboat: 1_700
        case .sub: 2_000_000
        case .plane: 75_000
        case .heli: 2_500
        case .glider: 450
        case .balloon: 600
        case .drone: 0.8
        case .biplane, .seaplane: 1_200
        case .paraglider: 95
        case .starship: 1_200_000
        case .comet: 1e13
        case .moon: 7.35e22
        case .mercury: 3.30e23
        case .venus: 4.87e24
        case .earth: 5.97e24
        case .mars: 6.42e23
        case .jupiter: 1.898e27
        case .saturn: 5.68e26
        case .uranus: 8.68e25
        case .neptune: 1.02e26
        case .sun: 1.989e30
        }
    }

    var massLabel: String {
        guard let mass = referenceMass else { return L("Unknown") }
        if mass == 0 { return L("0 kg rest mass") }
        return String(format: mass < 0.001 || mass > 1e7 ? "%.2e kg" : "%.6g kg", mass)
    }
}

// Compare a single hold with the same starting state and button but no
// accelerometer input. Integrate only fresh, gravity-free screen-normal samples.
struct RideStroke {
    private(set) var braking: Bool?
    private(set) var peak: Double?
    private(set) var phoneDistance = 0.0
    private var velocity = 0.0
    private var quiet = 0.0
    private var timestamp: Double?
    private var reference = RidePhysics()
    private var start = RidePhysics()
    private(set) var speedChange: Float = 0
    private(set) var travel: Float = 0
    private(set) var extraSpeed: Float = 0
    private(set) var extraDistance: Float = 0
    private(set) var active = false

    mutating func end() {
        active = false
        timestamp = nil
        velocity = 0
    }

    mutating func advance(_ ride: Ride, physics: inout RidePhysics, dt: Float, steer: Float, climb: Float,
                          power: Bool, brake: Bool, sample: (time: Double, z: Double)?, pedal: Float = 1,
                          scale: ControlScale? = nil) {
        let scale = scale ?? ControlScale(ride: ride, choice: .auto)
        let held = power || brake
        if held && (!active || braking != brake) {
            self = RideStroke()
            start = physics
            reference = physics
            braking = brake
            active = true
        }
        if !held { end() }
        var push: Float = 0
        if held, let sample, sample.time.isFinite, sample.z.isFinite {
            let g = max(-2, min(2, -sample.z))
            let delta = sample.time - (timestamp ?? sample.time)
            if delta > 0 && delta <= 0.12 {
                let before = velocity
                if abs(g) > Double(ControlScale.quiet) {
                    quiet = 0
                    velocity += g * 9.80665 * delta
                } else {
                    quiet += delta
                    if quiet > 0.15 { velocity = 0 }
                }
                phoneDistance += abs(before + velocity) * delta / 2
                peak = max(peak ?? 0, abs(velocity))
                if ride.mirrorsDevice && !brake {
                    // The 1:1 ride follows the device's own velocity estimate, sign and
                    // all, so it stops when the hand stops and never runs on after a
                    // soft finish or a pull. It cannot travel backward along the path.
                    let target = min(ride.topSpeed, max(0, Float(velocity) * scale.push))
                    if dt > 0 { push = (target - physics.speed) / min(dt, 0.06) }
                } else {
                    // The same samples, in m/s², times the scale. Weight by sensor time so
                    // the simulated speed change equals scale × the device's speed change.
                    // The end of a stroke must not take back what the button gave.
                    let directed = max(0, scale.acceleration(Float(brake ? -g : g)))
                    if dt > 0 { push = directed * Float(delta) / min(dt, 0.06) }
                }
            } else if delta < 0 || delta > 0.12 { velocity = 0 }
            timestamp = sample.time
        } else {
            velocity = 0
            timestamp = nil
        }
        // The 1:1 ride has no engine while the device is supplying the motion.
        let assist = !(ride.mirrorsDevice && sample != nil)
        physics.advance(ride, dt: dt, steer: steer, push: push, powered: power, brake: brake, climb: climb,
                        pedal: pedal, assist: assist, lag: scale.lag)
        guard held else { return }
        reference.advance(ride, dt: dt, steer: steer, push: 0, powered: power, brake: brake, climb: climb,
                          pedal: pedal, assist: assist, lag: scale.lag)
        speedChange = physics.speed - start.speed
        travel = physics.distance - start.distance
        extraSpeed = physics.speed - reference.speed
        extraDistance = physics.distance - reference.distance
    }
}

/// Full-pedal figures in the ride's own units per second squared. Times are
/// representative: a sprinter is at pace in about a second, a car in about six.
struct RideDynamics {
    let accel: Float
    let brake: Float
    let coast: Float

    init(_ ride: Ride) {
        let top = ride.topSpeed
        let reach: Float, stop: Float
        switch ride.group {
        case .foot: (reach, stop) = (1, 0.5)
        case .micro: (reach, stop) = (1.4, 0.6)
        case .tiny, .land, .bird, .ocean: (reach, stop) = (2, 0.7)
        case .passenger: (reach, stop) = (2.5, 0.8)
        case .sport: (reach, stop) = (3.5, 1.2)
        case .road: (reach, stop) = (max(3, top / 4.5), min(3, max(0.8, top / 9)))
        case .marine: (reach, stop) = (5, 2.5)
        case .air: (reach, stop) = (6, 3)
        case .space: (reach, stop) = (3, 1.5)
        }
        accel = top / reach
        brake = top / stop
        coast = ride.group == .foot ? 1.2 : ride.group == .sport ? 0.08 : 0.23
    }
}

struct RidePhysics {
    var speed: Float = 0
    var distance: Float = 0
    var lateral: Float = 0
    var altitude: Float = 0
    var turn: Float = 0
    var cycle: Float = 0
    /// Acceleration currently applied by the pedals and the device, after inertia lag.
    var drive: Float = 0

    /// `push` is an acceleration in the ride's units per second squared, already scaled.
    mutating func advance(_ ride: Ride, dt: Float, steer: Float, push: Float, powered: Bool, brake: Bool,
                          climb: Float = 0, pedal: Float = 1, assist: Bool = true, lag: Float? = nil) {
        guard pedal.isFinite, dt.isFinite, dt > 0, steer.isFinite, push.isFinite, climb.isFinite else { return }
        let step = min(0.06, dt)
        let steering = min(1, max(-1, steer))
        turn += (steering - turn) * (1 - exp(-step * 7))
        if abs(steering - turn) < 0.001 { turn = steering }
        let old = speed
        let limit = ride.topSpeed
        let dynamics = RideDynamics(ride)
        let strength = min(1.65, max(0.2, pedal))
        let reach = max(-20_000, min(20_000, push))
        var command: Float = 0
        if brake {
            command = -(dynamics.brake * strength + max(0, reach))
        } else if powered {
            // The pedal sets a cruise speed: thrust falls with the square of speed,
            // as drag does, and reaches zero at √pedal of top speed.
            let effort: Float = ride == .rowboat ? max(0, sin(cycle)) * 2.5 : 1
            let fraction = speed / limit
            let engine = assist ? dynamics.accel * (effort * strength - fraction * fraction) : 0
            command = engine + (ride.mirrorsDevice ? reach : max(0, reach))
        }
        let inertia = lag ?? ControlScale.lag(mass: ride.referenceMass)
        drive = inertia > 0.001 ? drive + (command - drive) * (1 - exp(-step / inertia)) : command
        if !powered && !brake && abs(drive) < 0.001 { drive = 0 }
        let drag = powered || brake ? 0 : dynamics.coast * (speed + limit * 0.18)
        speed = min(limit, max(0, speed + step * (drive - drag)))
        if speed == 0 && drive < 0 { drive = 0 }
        let travel = (old + speed) * (step / 2)
        distance += travel
        // Sideways speed comes from heading change, so it grows with forward speed
        // and then levels off where grip would give out. A hand-held object is free.
        let sideways = ride.mirrorsDevice ? 1 : min(speed * 0.6, 3.2 + speed * 0.05)
        lateral = min(ride.lane, max(-ride.lane, lateral + turn * sideways * step))
        let range = ride.verticalRange
        if range > 0 {
            let change = max(-1, min(1, climb)) * min(2.3, speed) * step
            altitude = min(range, max(-range, altitude + change))
        }
        let stride: Float
        switch ride {
        case .crawl: stride = 0.71
        case .upstairs, .downstairs: stride = 0.80
        case .run, .treadmill: stride = 2.7
        case .horse, .ski: stride = 5
        case .inline, .quad, .skating: stride = 4
        default: stride = 1.6
        }
        let rate = ride == .rowboat ? (powered && !brake ? step * 3.7 : 0) : travel * 2 * Float.pi / (ride.profile == nil ? stride : max(1, limit * 0.65))
        cycle = (cycle + rate).truncatingRemainder(dividingBy: 2 * .pi)
    }
}

/// World-space targets. Interpolate the crossing, since a fast ride can move
/// several metres in a single frame. Disabled courses still advance past gates.
struct RideGates {
    let interval: Float
    let radius: Float
    private let reach: Float
    private let lift: Float
    private(set) var distance: Float
    private(set) var index = 0
    var target: SIMD2<Float> {
        let x: Float = index.isMultiple(of: 2) ? -reach : reach
        let y: Float = [0, lift, -lift, 0][index % 4]
        return [x, y]
    }

    init(_ ride: Ride) {
        interval = min(90, max(6, ride.topSpeed * 3.5))
        distance = min(24, interval)
        reach = min(2.1, ride.lane * 0.60)
        lift = ride.verticalRange * 0.44
        radius = min(1.35, max(0.29, reach * 0.83))
    }

    mutating func cross(from start: RidePhysics, to end: RidePhysics) -> Bool {
        guard end.distance >= distance, end.distance > start.distance else { return false }
        let t = (distance - start.distance) / (end.distance - start.distance)
        let a = SIMD2(start.lateral, start.altitude)
        let b = SIMD2(end.lateral, end.altitude)
        let hit = t >= 0 && simd_distance(a + (b - a) * t, target) <= radius
        index += 1
        distance += interval
        return hit
    }
}

private struct RideScreen: View {
    let ride: Ride
    let direct: Bool
    @EnvironmentObject private var motion: MotionSensorManager
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("controller.mode") private var mode = SteeringMode.wheel
    @AppStorage("controller.sensitivity") private var sensitivity = 1.0
    @AppStorage("controller.targets") private var challenge = true
    @AppStorage("controller.haptics") private var feedback = true
    @State private var options = false
    @State private var motionClient = UUID()
    @GestureState private var throttle: Float = 0
    @GestureState private var braking: Float = 0
    private var brake: Bool { braking > 0 }
    @State private var cruise = false
    private var pedal: Float { brake ? braking : throttle > 0 ? throttle : cruise ? 0.65 : 0 }
    private var power: Bool { (throttle > 0 || cruise) && !brake }
    @State private var paused = false
    @State private var reset = 0
    @State private var center = 0
    @State private var display = RideDisplay()
    @State private var hasHeld = false
    @State private var showComparison = false
    @AppStorage("ride.deviceGrams") private var deviceGrams = UIDevice.current.userInterfaceIdiom == .pad ? 500 : 200

    // Remembered per ride: ×1,000 suits a starship and makes walking unusable.
    @AppStorage private var scaleChoice: ScaleChoice
    private var scale: ControlScale { ControlScale(ride: ride, choice: scaleChoice) }

    init(ride: Ride, direct: Bool) {
        self.ride = ride
        self.direct = direct
        _scaleChoice = AppStorage(wrappedValue: .auto, "controller.scale." + ride.id)
    }

    private var targets: Bool { challenge && ride.lane > 0 && !ride.mirrorsDevice }

    var body: some View {
        ZStack {
            RideViewport(ride: ride, motion: motion, mode: mode, sensitivity: sensitivity,
                         challenge: targets, pedal: pedal, active: !options && !paused && !showComparison && phase == .active,
                         power: power, brake: brake, reduceMotion: reduceMotion,
                         reset: reset, center: center, scale: scale, display: $display).ignoresSafeArea()
            HUDScrim()
            GeometryReader { geo in
                let compact = geo.size.height < 480
                let wide = geo.size.width > 530 || (compact && geo.size.width >= 500)
                let pad = geo.size.width > 720 && !compact
                let pedalWidth: CGFloat = wide ? (pad ? 152 : min(99, geo.size.width * 0.153)) : .infinity
                let header = wide ? AnyLayout(HStackLayout(spacing: 8)) : AnyLayout(VStackLayout(spacing: 6))
                VStack(spacing: 6) {
                    header {
                        HStack(spacing: 6) {
                            HUDIconButton(icon: "chevron.backward", label: direct ? L("Back to search") : L("Back to rides")) { dismiss() }
                            RideSpeed(ride: ride, text: display.text)
                            ScaleChip(scale: scale) { options = true }
                            HUDIconButton(icon: paused ? "play.fill" : "pause.fill", label: paused ? L("Resume") : L("Pause")) {
                                paused.toggle()
                                center += 1
                            }
                        }
                        HStack(spacing: 6) {
                            AccelerationHUD(state: display.vector, scaled: ride.scaled, gate: targets ? display.gate : nil)
                            HUDIconButton(icon: "info.circle", label: comparisonLabel) { showComparison = true }
                                .accessibilityIdentifier("ride.comparison")
                                .accessibilityHint(L("Review motion, the last hold and mass comparison"))
                        }
                    }
                    .frame(maxWidth: wide ? 980 : 480)
                    if !wide { RideGuide(text: guidance) }
                    Spacer(minLength: 0)
                    if !wide { steering }
                    HStack(alignment: .center, spacing: 6) {
                        Pedal(label: L("Brake"), id: "ride.brake", braking: true, level: $braking, compact: compact)
                            .frame(maxWidth: pedalWidth)
                            .disabled(paused)
                        if wide {
                            VStack(spacing: 4) {
                                HStack(spacing: 4) {
                                    steering
                                    actions
                                }
                                RideGuide(text: guidance)
                            }
                            .frame(maxWidth: .infinity)
                        } else {
                            actions
                        }
                        Pedal(label: LS(ride.action), id: "ride.power", braking: false, level: $throttle,
                              highlight: ride.action == "Pulse" && !hasHeld && !paused && !power && !brake, compact: compact)
                            .frame(maxWidth: pedalWidth)
                            .disabled(paused)
                    }
                    .frame(maxWidth: wide ? .infinity : 490)
                }
                .padding(.horizontal, compact ? 8 : 12).padding(.vertical, compact ? 2 : 6)
                .frame(width: geo.size.width, height: geo.size.height)
            }
        }
        .preferredColorScheme(.dark).foregroundStyle(.white)
        .statusBarHidden()
        .onChange(of: (phase == .active && (options || (!paused && !showComparison))) && mode != .touch, initial: true) { _, active in
            motion.setControllerActive(active, id: motionClient)
        }
        .onDisappear { motion.setControllerActive(false, id: motionClient) }
        .sheet(isPresented: $options, onDismiss: { center += 1 }) {
            ControlOptions(mode: $mode, sensitivity: $sensitivity, challenge: $challenge, feedback: $feedback,
                           choice: $scaleChoice, scale: scale, unit: ride.scaled ? "u" : "m", subject: LSInSentence(ride.rawValue),
                           vertical: ride.verticalRange > 0, action: LS(ride.action), hasGates: ride.lane > 0 && !ride.mirrorsDevice)
        }
        .sensoryFeedback(.success, trigger: display.vector.stops) { old, new in feedback && new > old }
        .sensoryFeedback(.impact(weight: .light), trigger: display.vector.gauge.hits) { old, new in feedback && new > old }
        .sheet(isPresented: $showComparison, onDismiss: { center += 1 }) { comparisonSheet }
        .sensoryFeedback(.success, trigger: display.vector.rings) { old, new in feedback && new > old }
        .onChange(of: brake || options || paused || showComparison) { _, interrupt in if interrupt { cruise = false } }
        .onChange(of: power || brake) { _, held in if held { hasHeld = true } }
        .onChange(of: phase) { _, state in if state != .active { paused = true } }
    }

    private var device: String { UIDevice.current.userInterfaceIdiom == .pad ? "iPad" : "iPhone" }

    private var guidance: String {
        if paused { return L("Paused") }
        let touch = !display.live || mode == .touch
        let steer = touch ? L("Drag") : mode == .wheel ? L("Turn") : L("Aim")
        if cruise && throttle == 0 && !brake {
            return targets ? L("Cruise on · \(steer) through gold rings · Brake to exit") : L("Cruise on · Brake to exit")
        }
        if power || brake {
            let action = brake ? L("Brake") : LS(ride.action)
            let strength = Int((pedal * 100).rounded())
            let hint = touch ? L("Slide ↑ stronger · ↓ softer") : brake ? L("Pull toward you") : L("Push away")
            let goal = targets ? L("\(steer) through gold rings") : ride.mirrorsDevice && !touch ? L("Stop your hand to stop") : L("Release to coast")
            return "\(action) · \(strength)% · \(hint)\n" + goal
        }
        if ride.mirrorsDevice && !touch {
            let gain = scale.push == 1 ? "1:1" : ControlScale.label(scale.push)
            return L("Hold Move and push the \(device) away · \(gain)\nStop your hand and it stops")
        }
        if touch {
            let source = mode == .touch ? L("Drag to steer") : L("Motion unavailable · Drag to steer")
            return L("Hold \(LS(ride.action)) to speed up · Hold Brake to slow\n\(source)")
        }
        return L("Hold \(LS(ride.action)) + push away · Hold Brake + pull back\n\(steer) to steer · Tap the gauge for controls")
    }

    private var steering: some View {
        ControllerStrip(gauge: display.vector.gauge, live: display.live, mode: mode, challenge: targets,
                        pushG: display.vector.pushG) { options = true }
    }

    private var actions: some View {
        HStack(spacing: 2) {
            HUDIconButton(icon: "scope", label: L("Center")) { center += 1 }
            if !ride.mirrorsDevice {
                Button { cruise.toggle() } label: {
                    VStack(spacing: 2) {
                        Image(systemName: "speedometer").font(.system(size: 16, weight: .bold))
                        Text(L("Cruise")).font(.system(size: 10, weight: .semibold))
                    }
                    .foregroundStyle(cruise ? Color.mint : .white)
                    .frame(width: 53, height: 44)
                    .hudGlass(radius: 16, accent: cruise ? .mint : nil)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(L("Cruise"))
                .accessibilityIdentifier("ride.cruise")
                .accessibilityHint(L("Keep moving at 65 percent pedal. Brake to stop cruising."))
                .accessibilityValue(cruise ? L("On") : L("Off"))
                .disabled(paused)
            }
            HUDIconButton(icon: "arrow.counterclockwise", label: L("Reset")) {
                reset += 1
                center += 1
                hasHeld = false
                cruise = false
            }
        }
    }

    private var comparisonLabel: String {
        let last = display.button.map { " · " + $0 + " · " + display.change } ?? ""
        return L("Motion & mass, \(LS(ride.rawValue)) · \(ride.massLabel)\(last)")
    }

    private var comparisonSheet: some View {
        NavigationStack {
            List {
                Section(L("How to move")) {
                    if mode == .touch || !display.live {
                        Text(L("Drag the scene to steer. Hold a pedal and slide up or down to change its strength."))
                    } else {
                        Text(L("Start still. Hold \(LS(ride.action)) and gently push the \(device) away. Hold Brake and pull it toward you. Release to coast. Tilt or drag to steer."))
                        if ride.mirrorsDevice {
                            Text(L("The virtual phone follows your estimated movement. Keep your hand still to stop."))
                        } else {
                            Text(L("Holding alone gives a steady response. A quicker movement increases the effect."))
                        }
                    }
                }
                Section(L("Controller snapshot")) {
                    LabeledContent(L("Steering"), value: display.vector.gauge.touch ? L("Touch") : display.vector.gauge.degrees.map { String(format: "%+.1f°", $0) } ?? L("Touch"))
                    if let g = display.vector.device {
                        LabeledContent(L("Device X / Y / Z"), value: String(format: "%+.2f / %+.2f / %+.2f g", g.x, g.y, g.z))
                    } else {
                        Text(mode == .touch ? L("Motion controls off") : L("Motion unavailable"))
                    }
                    if !display.force.isEmpty { LabeledContent(L("Estimated force"), value: display.force) }
                    if !ride.mirrorsDevice { Text(L("Tap the speedometer for Cruise at 65% pedal. Brake to exit Cruise.")) }
                }
                Section(L("Input scale")) {
                    LabeledContent(L("Push"), value: ControlScale.label(scale.push))
                    LabeledContent(L("Drag"), value: ControlScale.label(scale.touch))
                    Text(L("Your push is measured in m/s² and multiplied by the scale. A 0.5 m/s push of the \(device) adds \(String(format: "%.3g", 0.5 * scale.push)) \(ride.scaled ? "u" : "m")/s to the \(LSInSentence(ride.rawValue)). Change the scale from the controller panel."))
                }
                Section(L("Acceleration challenge")) {
                    if targets { Text(L("Steer through gold rings for 50 points each. Align the white dot with the mint zone to earn 25 points.")) }
                    Text(L("Reach 30% of top speed, then hold Brake to stop for 100 points. Reset clears the score."))
                    Text(L("The colored arrow shows simulated acceleration. Cyan points up as you speed up. Orange points down as you slow. The white arrow shows device acceleration in g when available."))
                }
                Section(L("Last hold")) {
                    LabeledContent(L("Control"), value: display.button ?? "—")
                    LabeledContent(L("Speed change · travel"), value: display.change)
                    LabeledContent(L("Device peak · travel"), value: display.phone)
                    LabeledContent(L("Motion gain"), value: display.bonus.isEmpty ? "—" : display.bonus)
                    Text(L("Motion gain compares speed and distance with the same hold without movement. Negative distance means less travel under braking. Device estimates use motion perpendicular to the screen and can drift. Use short strokes."))
                    if ride.scaled {
                        Text(L("u represents a simulated distance unit. Speeds and distances are scaled for the scene."))
                    }
                }
                Section(L("Mass comparison")) {
                    Stepper(L("\(device) reference · \(deviceGrams) g"), value: $deviceGrams, in: 50...2000, step: 1)
                    LabeledContent(LS(ride.rawValue), value: ride.massLabel)
                    if let mass = ride.referenceMass, mass > 0 {
                        LabeledContent(L("Object ÷ device"), value: String(format: "%.3g×", mass * 1000 / Double(deviceGrams)))
                    }
                    Text(L("Set the reference to your device’s weight including its case. Object masses are approximate. Mass sets how quickly the object answers and the force shown for it. It does not shrink your push."))
                }
            }
            .navigationTitle(L("Motion & mass"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button(L("Done")) { showComparison = false } }
        }
    }

}

private struct RideSpeed: View {
    let ride: Ride
    let text: String

    var body: some View {
        VStack(spacing: 1) {
            Text(LS(ride.rawValue).uppercased()).tracking(ScreenText.spacing(1.2))
                .font(.system(size: 10, weight: .bold)).foregroundStyle(.cyan)
            Text(text.isEmpty ? ride.readout(speed: 0, distance: 0) : text)
                .font(.system(size: 16, weight: .heavy, design: .rounded).monospacedDigit())
                .accessibilityIdentifier("ride.speed")
        }
        .lineLimit(1).minimumScaleFactor(0.58)
        .padding(.horizontal, 6).frame(maxWidth: .infinity, minHeight: 44)
        .hudGlass(radius: 15)
    }
}

struct RideGuide: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.system(size: 12, weight: .semibold)).multilineTextAlignment(.center)
            .lineLimit(2).minimumScaleFactor(0.72)
            .padding(.horizontal, 12).padding(.vertical, 5)
            .hudGlass(radius: 13)
            .accessibilityIdentifier("ride.guide")
            .allowsHitTesting(false)
    }
}

struct PulseCue: View {
    let reduceMotion: Bool
    @State private var glow = false

    var body: some View {
        RoundedRectangle(cornerRadius: 22).stroke(.cyan, lineWidth: 3)
            .scaleEffect(glow ? 1.08 : 1)
            .opacity(glow ? 0.08 : 1)
            .shadow(color: .cyan, radius: 6)
            .task(id: reduceMotion) {
                glow = false
                guard !reduceMotion else { return }
                for _ in 0..<4 {
                    withAnimation(.easeOut(duration: 0.7)) { glow = true }
                    try? await Task.sleep(for: .milliseconds(750))
                    guard !Task.isCancelled else { return }
                    withAnimation(.easeIn(duration: 0.35)) { glow = false }
                    try? await Task.sleep(for: .milliseconds(400))
                    guard !Task.isCancelled else { return }
                }
            }
            .accessibilityHidden(true)
    }
}

private struct RideDisplay: Equatable {
    var vector = AccelerationState()
    var text = ""
    var live = false
    var button: String?
    var change = "—"
    var phone = "—"
    var bonus = ""
    var force = ""
    var gate: String?

    init() {}

    init(text: String, live: Bool, ride: Ride, stroke: RideStroke) {
        self.text = text
        self.live = live
        guard let braking = stroke.braking else { return }
        button = braking ? L("Brake") : LS(ride.action)
        let unit = ride.scaled ? "u" : "m"
        change = String(format: "%+.2f %@/s · %.2f %@", stroke.speedChange, unit, stroke.travel, unit)
        if let peak = stroke.peak {
            phone = LF("%.2f m/s · %.1f cm", peak, stroke.phoneDistance * 100)
            bonus = String(format: "%+.2f %@/s · %+.2f %@", stroke.extraSpeed, unit, stroke.extraDistance, unit)
        }
    }
}

private struct RideViewport: UIViewRepresentable {
    let ride: Ride
    let motion: MotionSensorManager
    let mode: SteeringMode
    let sensitivity: Double
    let challenge: Bool
    let pedal: Float
    let active: Bool
    let power: Bool
    let brake: Bool
    let reduceMotion: Bool
    let reset: Int
    let center: Int
    let scale: ControlScale
    @Binding var display: RideDisplay

    func makeUIView(context: Context) -> Stage { Stage(input: self) }
    func updateUIView(_ view: Stage, context: Context) { view.update(self) }
    static func dismantleUIView(_ view: Stage, coordinator: Void) { view.stop() }

    final class Stage: SCNView {
        private var input: RideViewport
        private var vector = AccelerationState()
        private let fx: AccelerationFX
        private var physics = RidePhysics()
        private var gates: RideGates
        private var stroke = RideStroke()
        private var controller = RideController()
        private var link: CADisplayLink?
        private var lastFrame: Double?
        private var lastHUD = 0.0
        private var touch: SIMD2<Float>?
        /// Where the ride was when the finger landed, and how far the finger has moved in points.
        private var grab = SIMD2<Float>.zero
        private var slide = SIMD2<Float>.zero
        private var orientation = UIInterfaceOrientation.unknown
        private let course: RideCourse
        private var fov: CGFloat = 65

        init(input: RideViewport) {
            self.input = input
            gates = RideGates(input.ride)
            course = RideCourse(input.ride)
            course.placeGate(gates, physics: physics, enabled: input.challenge)
            fx = AccelerationFX(camera: course.camera)
            super.init(frame: .zero, options: nil)
            backgroundColor = .systemTeal
            scene = course.scene
            pointOfView = course.camera
            antialiasingMode = .multisampling2X
            addGestureRecognizer(UIPanGestureRecognizer(target: self, action: #selector(drag(_:))))
            // Compile materials before the first frame, so the first hold is not swallowed by a stall.
            prepare([course.scene], completionHandler: nil)
        }

        required init?(coder: NSCoder) { nil }

        override func layoutSubviews() {
            super.layoutSubviews()
            course.fit(bounds.size)
            fx.fit(bounds.size, fov: fov)
        }

        func update(_ next: RideViewport) {
            if next.center != input.center || next.mode != input.mode || next.active != input.active {
                controller = RideController()
                touch = nil
            }
            if next.reset != input.reset {
                vector = AccelerationState()
                fx.update(vector, aspect: 1, dt: 0, reduce: true)
                physics = RidePhysics()
                gates = RideGates(next.ride)
                stroke = RideStroke()
                course.apply(physics, reduce: next.reduceMotion)
                DispatchQueue.main.async { [weak self] in self?.input.display = RideDisplay() }
            }
            if next.challenge != input.challenge || next.reset != input.reset {
                course.placeGate(gates, physics: physics, enabled: next.challenge)
            }
            if next.reduceMotion != input.reduceMotion {
                course.apply(physics, reduce: next.reduceMotion)
                fx.update(vector, aspect: Float(bounds.width / max(1, bounds.height)), dt: 0, reduce: next.reduceMotion)
            }
            input = next
            if !next.active { stop() }
            else if link == nil {
                let timer = CADisplayLink(target: self, selector: #selector(tick(_:)))
                timer.preferredFrameRateRange = CAFrameRateRange(minimum: 24, maximum: 60, preferred: 60)
                timer.add(to: .main, forMode: .common)
                link = timer
            }
        }

        func stop() {
            link?.invalidate()
            link = nil
            stroke.end()
            lastFrame = nil
            touch = nil
        }

        @objc private func drag(_ gesture: UIPanGestureRecognizer) {
            if gesture.state == .began { grab = [physics.lateral, physics.altitude] }
            if (gesture.state == .changed || gesture.state == .began) && input.active {
                let delta = gesture.translation(in: self)
                slide = [Float(delta.x), -Float(delta.y)]
                touch = [Float(delta.x / max(40, bounds.width * 0.25)),
                         -Float(delta.y / max(40, bounds.height * 0.18))]
            } else { touch = nil }
        }

        /// A drag places the ride: finger travel in metres times the touch scale.
        /// Steering then closes the gap, so grip and speed still limit how fast it gets there.
        private func follow(_ finger: SIMD2<Float>) -> SIMD2<Float> {
            let ride = input.ride
            let pad = traitCollection.userInterfaceIdiom == .pad
            func seek(_ origin: Float, _ points: Float, _ now: Float, _ range: Float) -> Float {
                guard range > 0 else { return 0 }
                let goal = min(range, max(-range, origin + input.scale.travel(points: points, pad: pad)))
                return min(1, max(-1, (goal - now) / max(0.01, range * 0.12)))
            }
            return [seek(grab.x, finger.x, physics.lateral, ride.lane),
                    seek(grab.y, finger.y, physics.altitude, ride.verticalRange)]
        }

        @objc private func tick(_ timer: CADisplayLink) {
            let dt = Float(timer.timestamp - (lastFrame ?? timer.timestamp))
            lastFrame = timer.timestamp
            let screen = window?.windowScene?.interfaceOrientation ?? .portrait
            if orientation != screen { orientation = screen; controller = RideController(); touch = nil }
            let data = input.motion.lastDeviceMotion
            let live = input.mode != .touch && (data.map { abs(ProcessInfo.processInfo.systemUptime - $0.timestamp) < 0.3 } ?? false)
            let q = live ? data?.attitude.quaternion : nil
            let rotation = q.map { simd_quatf(ix: Float($0.x), iy: Float($0.y), iz: Float($0.z), r: Float($0.w)) }
            let spin = live ? data.map { SIMD3<Float>(Float($0.rotationRate.x), Float($0.rotationRate.y), Float($0.rotationRate.z)) } : nil
            let axes = controller.steer(rotation, screen: screen, mode: input.mode, sensitivity: input.sensitivity, dt: dt, rate: spin)
            let steering = touch ?? axes
            let command = touch == nil ? axes : follow(slide)
            let sample = live ? data.map { ($0.timestamp, $0.userAcceleration.z) } : nil
            let initial = physics
            let before = physics.speed
            stroke.advance(input.ride, physics: &physics, dt: dt, steer: command.x,
                           climb: command.y, power: input.power, brake: input.brake, sample: sample,
                           pedal: input.pedal, scale: input.scale)
            if input.ride.mirrorsDevice { course.attitude = live ? controller.attitude : nil }
            vector.gauge.degrees = controller.steeringDegrees
            vector.gauge.update(steering, touch: touch != nil, moving: physics.speed > 0.03 * input.ride.topSpeed,
                                enabled: input.challenge, dt: dt)
            let a = data?.userAcceleration
            let measured = live ? a.map { SolarPilot.screenAcceleration([Float($0.x), Float($0.y), Float($0.z)], orientation: screen) } : nil
            if physics.distance > initial.distance {
                if gates.cross(from: initial, to: physics), input.challenge {
                    vector.rings += 1
                    vector.ringReward = 1.2
                }
                course.placeGate(gates, physics: physics, enabled: input.challenge)
            }
            let wasMoving = vector.rate != 0 || vector.device != nil || vector.rewardTime > 0 || vector.ringReward > 0
            vector.update(old: before, speed: physics.speed, limit: input.ride.topSpeed, dt: min(0.06, dt),
                          power: input.power, brake: input.brake, measured: measured)
            if wasMoving || live || before != physics.speed || physics.speed > 0 {
                fx.update(vector, aspect: Float(bounds.width / max(1,bounds.height)), dt: dt, reduce: input.reduceMotion)
            }
            if physics.speed > 0 || physics.turn != initial.turn || physics.distance != initial.distance || input.power
                || physics.drive != 0 || input.ride.mirrorsDevice {
                course.apply(physics, reduce: input.reduceMotion)
                if course.fieldOfView != fov {
                    fov = course.fieldOfView
                    fx.fit(bounds.size, fov: fov)
                }
            }
            if timer.timestamp - lastHUD > (live || touch != nil ? 0.05 : 0.1) {
                lastHUD = timer.timestamp
                let text = input.ride.readout(speed: physics.speed, distance: physics.distance)
                var value = RideDisplay(text: text, live: live, ride: input.ride, stroke: stroke)
                value.vector = vector
                if input.challenge {
                    let offset = gates.target - SIMD2(physics.lateral, physics.altitude)
                    let direction = simd_length(offset) <= gates.radius ? "◎" :
                        abs(offset.y) > abs(offset.x) ? (offset.y > 0 ? "↑" : "↓") : (offset.x > 0 ? "→" : "←")
                    value.gate = direction + String(format: " %.0f ", gates.distance - physics.distance) + (input.ride.scaled ? "u" : "m")
                }
                // Newtons need metres. Scaled rides move in scene units, so they show no force.
                if !input.ride.scaled,
                   let force = ControlScale.force(mass: input.ride.referenceMass, acceleration: physics.drive), force > 0 {
                    value.force = ControlScale.label(newtons: force)
                }
                if value != input.display { input.display = value }
            }
        }
    }
}
