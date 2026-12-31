import SceneKit
import SwiftUI

enum MotionExhibit: String, CaseIterable, Identifiable {
    case phone, livingRoom, cat, rabbit, chair, lamp, mug

    var id: String { rawValue }

    var title: String {
        switch self {
        case .phone: UIDevice.current.model
        case .livingRoom: L("Living Room")
        case .cat: L("Cat")
        case .rabbit: L("Rabbit")
        case .chair: L("Armchair")
        case .lamp: L("Table Lamp")
        case .mug: L("Mug")
        }
    }

    var icon: String {
        switch self {
        case .phone: "iphone"
        case .livingRoom: "sofa"
        case .cat: "cat"
        case .rabbit: "hare"
        case .chair: "chair.lounge"
        case .lamp: "lamp.table"
        case .mug: "mug"
        }
    }

    func makeNode() -> SCNNode {
        switch self {
        case .phone: SCNNode() // The viewer supplies the current device model.
        case .livingRoom: MotionScenery.livingRoom()
        case .cat: MotionScenery.animal(rabbit: false)
        case .rabbit: MotionScenery.animal(rabbit: true)
        case .chair: MotionScenery.chair()
        case .lamp: MotionScenery.lamp()
        case .mug: MotionScenery.mug()
        }
    }
}

struct MotionLibrary: View {
    let selected: MotionExhibit?
    let select: (MotionExhibit) -> Void
    let importFile: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section(L("Explore")) { SolarFlightButton(); row(.livingRoom) }
                Section(L("Animals")) { row(.cat); row(.rabbit) }
                Section(L("Household")) { row(.chair); row(.lamp); row(.mug) }
                Section(L("Models")) {
                    row(.phone)
                    Button(action: importFile) { Label(L("Import USDZ or OBJ"), systemImage: "folder") }
                }
            }
            .navigationTitle(L("3D Library"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(L("Done")) { dismiss() }
                }
            }
        }
    }

    private func row(_ exhibit: MotionExhibit) -> some View {
        Button { select(exhibit) } label: {
            HStack {
                Label(exhibit.title, systemImage: exhibit.icon)
                Spacer()
                if selected == exhibit {
                    Image(systemName: "checkmark").accessibilityHidden(true)
                }
            }
        }
        .accessibilityAddTraits(selected == exhibit ? .isSelected : [])
        .accessibilityIdentifier("motion.exhibit.\(exhibit.rawValue)")
    }
}

enum MotionScenery {
    private static let cream: UInt32 = 0xECDDC5
    private static let walnut: UInt32 = 0x7B523A
    private static let teal: UInt32 = 0x3D7674
    private static let gold: UInt32 = 0xD89655

    static func livingRoom() -> SCNNode {
        let room = SCNNode()
        box(room, [10, 0.16, 11], at: [0, -0.08, 0], color: walnut, bevel: 0)
        for index in 0..<20 {
            box(room, [0.494, 0.012, 10.98], at: [-4.75 + Float(index) * 0.5, 0, 0],
                color: [0xAD805D, 0xB08663, 0xB8916D, 0xBF9A73][(index * 3 + index / 5) % 4], bevel: 0)
        }
        box(room, [10, 3.4, 0.12], at: [0, 1.7, -5.5], color: 0xC6D3CB)
        box(room, [10, 3.4, 0.12], at: [0, 1.7, 5.5], color: cream)
        for side: Float in [-1, 1] {
            box(room, [0.12, 3.4, 11], at: [5 * side, 1.7, 0], color: cream)
            box(room, [0.14, 0.13, 11], at: [4.94 * side, 0.065, 0], color: 0xF4E9D9)
        }
        box(room, [10, 0.1, 11], at: [0, 3.4, 0], color: 0xF4E9D9)
        box(room, [10, 0.13, 0.14], at: [0, 0.065, -5.43], color: 0xF4E9D9)

        // A framed window with a layered skyline, mountain silhouette and sun.
        box(room, [3.2, 1.95, 0.08], at: [-2.5, 2.05, -5.4], color: walnut)
        box(room, [3.04, 1.79, 0.04], at: [-2.5, 2.05, -5.33], color: 0x89C9CF, bevel: 0, lit: false)
        ellipsoid(room, [0.24, 0.24, 0.018], at: [-3.34, 2.59, -5.28], color: 0xFFE8B3, lit: false)
        for (offset, color) in [(-0.71 as Float, 0x5D9897 as UInt32), (0.66, 0x70AAA5)] {
            let slope = SCNPyramid(width: 1.4, height: 0.76, length: 0.025)
            add(room, slope, at: [-2.5 + offset, 1.16, -5.28], color: color, lit: false)
        }
        box(room, [0.055, 1.8, 0.055], at: [-2.5, 2.05, -5.25], color: cream)
        box(room, [3.05, 0.055, 0.05], at: [-2.5, 2.05, -5.25], color: cream)
        box(room, [3.25, 0.09, 0.25], at: [-2.5, 1.11, -5.26], color: cream)

        // Lounge, two-tone rug and coffee table.
        box(room, [4.15, 0.025, 3.55], at: [-1.45, 0.019, -1.8], color: 0xC69A77, bevel: 0.01)
        box(room, [3.83, 0.027, 3.23], at: [-1.45, 0.022, -1.8], color: 0xDBB898, bevel: 0.01)
        for index in 0..<8 {
            box(room, [0.04, 0.028, 3.2], at: [-3.17 + Float(index) * 0.49, 0.024, -1.8], color: 0xCEAA8B, bevel: 0)
        }
        box(room, [3.2, 0.38, 0.99], at: [-1.6, 0.32, -4.25], color: teal, bevel: 0.095)
        box(room, [3.2, 0.9, 0.24], at: [-1.6, 0.69, -4.67], color: teal, bevel: 0.11)
        for x: Float in [-3.08, -0.12] {
            box(room, [0.27, 0.57, 1.0], at: [x, 0.57, -4.25], color: teal, bevel: 0.1)
        }
        for index in 0..<3 {
            let x = -2.57 + Float(index) * 0.97
            box(room, [0.91, 0.19, 0.79], at: [x, 0.53, -4.16], color: 0x5D9491, bevel: 0.075)
        }
        for (x, color) in [(-2.73 as Float, gold), (-0.58, cream)] {
            let pillow = box(room, [0.47, 0.43, 0.16], at: [x, 0.81, -4.48], color: color, bevel: 0.07)
            pillow.eulerAngles.z = 0.18 * (x < -1 ? 1 : -1)
        }

        let coffee = SCNNode()
        place(coffee, in: room, at: [-1.45, 0, -1.88])
        box(coffee, [1.65, 0.095, 0.93], at: [0, 0.52, 0], color: walnut, bevel: 0.055)
        feet(coffee, width: 1.36, depth: 0.69, height: 0.49)
        let cup = mug()
        cup.simdScale = .init(repeating: 0.57)
        place(cup, in: coffee, at: [0.43, 0.57, -0.13])
        box(coffee, [0.42, 0.055, 0.31], at: [-0.26, 0.60, 0.05], color: 0x486475)
        box(coffee, [0.38, 0.033, 0.28], at: [-0.22, 0.64, 0.06], color: 0xC48B66)

        let seat = chair()
        seat.simdScale = .init(repeating: 1.15)
        seat.eulerAngles.y = -0.46
        place(seat, in: room, at: [2.85, 0, -1.45])
        box(room, [2.1, 0.81, 0.54], at: [2.76, 0.48, -4.72], color: walnut)
        for index in 0..<3 {
            box(room, [0.62, 0.65, 0.05], at: [2.1 + Float(index) * 0.66, 0.49, -4.42], color: 0xA57757)
            box(room, [0.17, 0.035, 0.06], at: [2.1 + Float(index) * 0.66, 0.68, -4.38], color: gold)
        }
        place(lamp(), in: room, at: [3.41, 0.9, -4.68])
        place(plant(), in: room, at: [-4.17, 0, -3.50])
        place(plant(), in: room, at: [3.85, 0, 2.34])

        // Artwork and a rear door provide a stable landmark when turning around.
        box(room, [1.65, 1.26, 0.07], at: [2.62, 2.24, -5.39], color: walnut)
        box(room, [1.52, 1.13, 0.04], at: [2.62, 2.24, -5.34], color: cream)
        ellipsoid(room, [0.40, 0.37, 0.015], at: [2.42, 2.39, -5.30], color: gold)
        ellipsoid(room, [0.29, 0.28, 0.016], at: [2.87, 2.08, -5.29], color: teal)
        box(room, [1.29, 2.51, 0.17], at: [-2.6, 1.24, 5.36], color: walnut)
        box(room, [1.14, 2.36, 0.09], at: [-2.6, 1.18, 5.24], color: 0xA67655)
        ellipsoid(room, [0.055, 0.055, 0.055], at: [-2.20, 1.04, 5.16], color: gold)
        return room
    }

    static func chair() -> SCNNode {
        let node = SCNNode()
        feet(node, width: 0.77, depth: 0.68, height: 0.23)
        box(node, [0.94, 0.25, 0.85], at: [0, 0.35, 0], color: 0xA95647, bevel: 0.10)
        box(node, [0.87, 0.67, 0.19], at: [0, 0.66, -0.37], color: 0xAD5A48, bevel: 0.09)
        box(node, [0.73, 0.16, 0.70], at: [0, 0.52, 0.08], color: 0xCB7862, bevel: 0.075)
        for x: Float in [-0.43, 0.43] {
            box(node, [0.16, 0.33, 0.82], at: [x, 0.53, 0.03], color: 0xAD5A48, bevel: 0.073)
        }
        return node
    }

    static func lamp() -> SCNNode {
        let node = SCNNode()
        cylinder(node, top: 0.18, bottom: 0.2, height: 0.055, at: [0, 0.031, 0], color: walnut)
        cylinder(node, top: 0.022, bottom: 0.025, height: 0.55, at: [0, 0.31, 0], color: gold)
        cylinder(node, top: 0.16, bottom: 0.29, height: 0.32, at: [0, 0.64, 0], color: 0xFFCF87, lit: false)
        return node
    }

    static func mug() -> SCNNode {
        let node = SCNNode()
        let sides = SCNTube(innerRadius: 0.121, outerRadius: 0.142, height: 0.27)
        sides.radialSegmentCount = 40
        add(node, sides, at: [0, 0.145, 0], color: teal)
        cylinder(node, top: 0.142, bottom: 0.132, height: 0.03, at: [0, 0.015, 0], color: teal)
        let lip = SCNTorus(ringRadius: 0.132, pipeRadius: 0.0105)
        add(node, lip, at: [0, 0.281, 0], color: 0x689893)
        let handle = SCNTorus(ringRadius: 0.084, pipeRadius: 0.018)
        handle.ringSegmentCount = 28
        add(node, handle, at: [0.173, 0.15, 0], color: teal).eulerAngles.x = .pi / 2
        return node
    }

    static func animal(rabbit: Bool) -> SCNNode {
        let node = SCNNode()
        let fur: UInt32 = rabbit ? 0xADB1BD : 0xCD874C
        let light: UInt32 = rabbit ? 0xE6E3DC : 0xF2C590
        ellipsoid(node, [0.42, 0.46, 0.36], at: [0, 0.46, -0.12], color: fur)
        ellipsoid(node, [0.29, 0.33, 0.24], at: [0, 0.49, 0.105], color: light)
        ellipsoid(node, [0.35, 0.30, 0.31], at: [0, 0.96, 0.105], color: fur)
        for side: Float in [-1, 1] {
            let ear = ellipsoid(node, [rabbit ? 0.103 : 0.136, rabbit ? 0.33 : 0.16, 0.081],
                                at: [0.195 * side, rabbit ? 1.44 : 1.23, 0.10], color: fur)
            ear.eulerAngles.z = -0.18 * side
            let inner = ellipsoid(node, [rabbit ? 0.057 : 0.082, rabbit ? 0.25 : 0.11, 0.024],
                                  at: [0.195 * side, rabbit ? 1.45 : 1.24, 0.173], color: 0xD9938C)
            inner.eulerAngles.z = -0.18 * side
            ellipsoid(node, [0.056, 0.067, 0.03], at: [side * 0.14, 1, 0.377], color: 0x332C39)
            ellipsoid(node, [0.018, 0.018, 0.012], at: [side * 0.14 - 0.012, 1.02, 0.402], color: 0xFFFFEE)
            ellipsoid(node, [0.095, 0.072, 0.08], at: [side * 0.064, 0.88, 0.387], color: light)
            ellipsoid(node, [0.147, 0.102, 0.20], at: [0.225 * side, 0.10, 0.19], color: fur)
            if !rabbit {
                for index in 0..<3 {
                    let whisker = box(node, [0.19, 0.011, 0.012],
                                      at: [0.22 * side, 0.85 + Float(index) * 0.034, 0.439], color: 0x714F40)
                    whisker.eulerAngles.z = Float(index - 1) * side * 0.15
                }
            }
        }
        ellipsoid(node, [0.047, 0.031, 0.025], at: [0, 0.915, 0.456], color: 0xAC6D75)
        if rabbit {
            ellipsoid(node, [0.15, 0.16, 0.14], at: [0, 0.29, -0.47], color: light)
        } else {
            let tail = SCNTorus(ringRadius: 0.26, pipeRadius: 0.068)
            tail.ringSegmentCount = 36
            add(node, tail, at: [0.38, 0.25, -0.35], color: fur).eulerAngles.x = .pi / 2
        }
        return node
    }

    private static func plant() -> SCNNode {
        let node = SCNNode()
        cylinder(node, top: 0.27, bottom: 0.19, height: 0.38, at: [0, 0.19, 0], color: 0xB37661)
        cylinder(node, top: 0.25, bottom: 0.25, height: 0.02, at: [0, 0.37, 0], color: walnut)
        for index in 0..<8 {
            let azimuth = Float(index) * 2.4
            let spread: Float = index.isMultiple(of: 2) ? 0.23 : 0.15
            let leaf = ellipsoid(node, [0.102, 0.36, 0.028],
                                 at: [cos(azimuth) * spread, 0.65 + Float(index % 3) * 0.17, sin(azimuth) * spread],
                                 color: index.isMultiple(of: 2) ? 0x63986C : 0x467C5E)
            leaf.eulerAngles = SCNVector3(0.23, -azimuth, -0.40)
        }
        return node
    }

    private static func feet(_ root: SCNNode, width: Float, depth: Float, height: Float) {
        for x in [-width / 2, width / 2] {
            for z in [-depth / 2, depth / 2] {
                cylinder(root, top: 0.048, bottom: 0.034, height: CGFloat(height), at: [x, height / 2, z], color: walnut)
            }
        }
    }

    private static func place(_ node: SCNNode, in parent: SCNNode, at position: SIMD3<Float>) {
        node.simdPosition = position
        parent.addChildNode(node)
    }

    @discardableResult
    private static func add(_ root: SCNNode, _ geometry: SCNGeometry, at position: SIMD3<Float>,
                            color: UInt32, lit: Bool = true) -> SCNNode {
        let material = SCNMaterial()
        material.diffuse.contents = UIColor(red: CGFloat((color >> 16) & 255) / 255,
                                            green: CGFloat((color >> 8) & 255) / 255,
                                            blue: CGFloat(color & 255) / 255, alpha: 1)
        material.lightingModel = lit ? .lambert : .constant
        geometry.materials = [material]
        let node = SCNNode(geometry: geometry)
        place(node, in: root, at: position)
        return node
    }

    @discardableResult
    private static func box(_ root: SCNNode, _ size: SIMD3<Float>, at position: SIMD3<Float>,
                            color: UInt32, bevel: CGFloat = 0.025, lit: Bool = true) -> SCNNode {
        let shape = SCNBox(width: CGFloat(size.x), height: CGFloat(size.y), length: CGFloat(size.z),
                           chamferRadius: min(bevel, CGFloat(min(size.x, size.y, size.z)) / 2))
        return add(root, shape, at: position, color: color, lit: lit)
    }

    @discardableResult
    private static func ellipsoid(_ root: SCNNode, _ radii: SIMD3<Float>, at position: SIMD3<Float>,
                                  color: UInt32, lit: Bool = true) -> SCNNode {
        let sphere = SCNSphere(radius: 1)
        sphere.segmentCount = 20
        let node = add(root, sphere, at: position, color: color, lit: lit)
        node.simdScale = radii
        return node
    }

    private static func cylinder(_ root: SCNNode, top: CGFloat, bottom: CGFloat, height: CGFloat,
                                 at position: SIMD3<Float>, color: UInt32, lit: Bool = true) {
        let cone = SCNCone(topRadius: top, bottomRadius: bottom, height: height)
        cone.radialSegmentCount = 24
        add(root, cone, at: position, color: color, lit: lit)
    }
}
