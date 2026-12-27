import SceneKit
import UIKit

private typealias V = SIMD3<Float>
private let dark = 0x172437, silver = 0xbacede, gold = 0xffb323, red = 0xe34238
private let white = 0xfff7df, teal = 0x17c8b6, wood = 0x995132, skin = 0xd48b5f
private let sides: [Float] = [-1, 1]

private func color(_ rgb: Int) -> UIColor {
    UIColor(red: CGFloat(rgb >> 16)/255, green: CGFloat(rgb >> 8 & 255)/255,
            blue: CGFloat(rgb & 255)/255, alpha: 1)
}

private extension SCNNode {
    @discardableResult
    func part(_ p: V, _ shape: SCNGeometry? = nil, _ tint: Int = dark) -> SCNNode {
        let n = SCNNode(geometry: shape)
        n.simdPosition = p
        if let material = shape?.firstMaterial { RideLook.paint(material, tint) }
        addChildNode(n)
        return n
    }

    @discardableResult
    func model(_ kind: SimReadyModel, at point: V, scale: Float = 1, paint: Int? = nil) -> SCNNode? {
        guard let node = kind.node(paint: paint.map(color)) else { return nil }
        addChildNode(node)
        node.simdScale = V(repeating: scale)
        node.simdPosition = point
        return node
    }

    /// Make a subtree self-lit in its own colour so it blooms.
    func glow(_ strength: CGFloat = 1.6) {
        enumerateHierarchy { node, _ in
            guard let material = node.geometry?.firstMaterial else { return }
            material.emission.contents = material.diffuse.contents
            material.emission.intensity = strength
        }
    }

    @discardableResult
    func box(_ p: V, _ size: V, _ tint: Int, _ edge: CGFloat = 0) -> SCNNode {
        part(p, SCNBox(width: CGFloat(size.x), height: CGFloat(size.y), length: CGFloat(size.z), chamferRadius: edge), tint)
    }

    @discardableResult
    func oval(_ p: V, _ radii: V, _ tint: Int) -> SCNNode {
        let ball = SCNSphere(radius: 1)
        ball.segmentCount = 18
        let n = part(p, ball, tint)
        n.simdScale = radii
        return n
    }

    func bar(_ a: V, _ b: V, _ r: CGFloat, _ tint: Int) {
        let tube = SCNCylinder(radius: r, height: CGFloat(simd_distance(a,b)))
        tube.radialSegmentCount = 10
        part((a+b)/2, tube, tint).simdOrientation = simd_quatf(from: [0,1,0], to: simd_normalize(b-a))
    }

    func ring(_ p: V, _ radius: CGFloat, _ thickness: CGFloat, _ tint: Int) {
        part(p, SCNTorus(ringRadius: radius, pipeRadius: thickness), tint).eulerAngles.x = .pi/2
    }
}

/// Shared materials, sky and lens for every ride, so all of them improve together.
enum RideLook {
    static func paint(_ material: SCNMaterial, _ tint: Int) {
        material.lightingModel = .physicallyBased
        material.diffuse.contents = color(tint)
        switch tint {
        case silver: (material.metalness.contents, material.roughness.contents) = (1.0, 0.26)
        case gold: (material.metalness.contents, material.roughness.contents) = (0.9, 0.34)
        case dark: (material.metalness.contents, material.roughness.contents) = (0.25, 0.42)
        default: (material.metalness.contents, material.roughness.contents) = (0.0, 0.74)
        }
    }

    /// Use whole repeats along the moving axis so adjacent tiles meet at the same phase.
    static func texture(_ node: SCNNode, _ kind: SceneSurface, metres: Float, size: SIMD2<Float>) {
        node.surface(kind, tiles: [size.x / metres, max(1,(size.y / metres).rounded())])
    }

    /// A 2:1 sky: zenith to horizon to ground haze, with a low sun and optional clouds.
    static func sky(zenith: Int, horizon: Int, ground: Int, sun: Int?, clouds: Bool) -> UIImage {
        let size = CGSize(width: 1024, height: 512)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            let cg = context.cgContext
            let space = CGColorSpaceCreateDeviceRGB()
            // Most of the view sits within 30° of the horizon, so keep the sky's colour low down.
            let stops = [color(zenith), color(zenith), color(horizon), color(horizon), color(ground)].map(\.cgColor) as CFArray
            if let fade = CGGradient(colorsSpace: space, colors: stops, locations: [0, 0.3, 0.485, 0.5, 0.62]) {
                cg.drawLinearGradient(fade, start: .zero, end: CGPoint(x: 0, y: size.height), options: [.drawsAfterEndLocation])
            }
            func halo(_ centre: CGPoint, _ radius: CGFloat, _ tint: UIColor, squash: CGFloat = 1) {
                guard let glow = CGGradient(colorsSpace: space, colors: [tint.cgColor, tint.withAlphaComponent(0).cgColor] as CFArray,
                                            locations: [0, 1]) else { return }
                cg.saveGState()
                cg.translateBy(x: centre.x, y: centre.y)
                cg.scaleBy(x: 1, y: squash)
                cg.drawRadialGradient(glow, startCenter: .zero, startRadius: 0, endCenter: .zero, endRadius: radius, options: [])
                cg.restoreGState()
            }
            if clouds {
                var seed: UInt64 = 9
                func random() -> CGFloat {
                    seed = seed &* 6364136223846793005 &+ 1442695040888963407
                    return CGFloat(seed >> 40) / 16777216
                }
                for _ in 0..<46 {
                    let centre = CGPoint(x: random() * size.width, y: 150 + random() * 85)
                    let width = 34 + random() * 70
                    for puff in 0..<4 {
                        halo(CGPoint(x: centre.x + CGFloat(puff - 2) * width * 0.34, y: centre.y - random() * 7),
                             width * 0.5, UIColor(white: 1, alpha: 0.42), squash: 0.34)
                    }
                    // The image wraps, so repeat anything that crosses the seam.
                    if centre.x < 110 { halo(CGPoint(x: centre.x + size.width, y: centre.y), width, UIColor(white: 1, alpha: 0.3), squash: 0.3) }
                }
            }
            if let sun {
                for x in [RideLook.sunColumn * size.width, (RideLook.sunColumn - 1) * size.width] {
                    let centre = CGPoint(x: x, y: size.height * (0.5 - CGFloat(RideLook.sunElevation / .pi)))
                    halo(centre, 190, color(sun).withAlphaComponent(0.34))
                    halo(centre, 46, color(sun).withAlphaComponent(0.9))
                    halo(centre, 15, .white)
                }
            }
        }
    }

    /// The sun sits ahead and to the right, low enough to rake across the scene.
    static let sunElevation: Float = 0.36
    static let sunAzimuth: Float = 0.3
    /// Where that direction falls across the width of the sky image.
    static var sunColumn: CGFloat { CGFloat(0.5 + sunAzimuth / (2 * .pi)) }

    static func lens(_ camera: SCNCamera, glow: Bool) {
        camera.wantsHDR = true
        camera.wantsExposureAdaptation = false
        camera.bloomIntensity = glow ? 1.1 : 0.4
        camera.bloomThreshold = glow ? 0.62 : 0.86
        camera.bloomBlurRadius = 14
        camera.vignettingIntensity = 0.42
        camera.vignettingPower = 0.75
        camera.saturation = 1.08
        camera.contrast = 0.06
    }
}

final class RideCourse {
    let scene = SCNScene()
    let camera = SCNNode()
    private let ride: Ride
    private let path = SCNNode()
    private let ring = SCNNode()
    private let stream = SCNNode()
    private var wheels = [(axle: SCNNode, radius: Float)]()
    private var motes: [SCNNode] = []
    private var articulated = [(joint: SCNNode, side: Float)]()
    private var leds = [SCNNode]()
    private var rigHome = V.zero
    private let rig = SCNNode()
    private let canopy = SCNNode()
    private let controls = SCNNode()
    private let needle = SCNNode()
    private var limbs = [SCNNode]()
    /// Device rotation since neutral, shown 1:1 on the virtual phone.
    var attitude: simd_quatf?
    private(set) var fieldOfView: CGFloat = 65

    init(_ ride: Ride) {
        self.ride = ride
        let root = scene.rootNode
        let look = atmosphere
        let image = RideLook.sky(zenith: look.zenith, horizon: look.horizon, ground: look.ground,
                                 sun: look.daylight ? 0xfff0cf : nil, clouds: look.daylight)
        scene.background.contents = image
        scene.lightingEnvironment.contents = image
        scene.lightingEnvironment.intensity = look.daylight ? 1.25 : 1.6
        scene.fogColor = color(look.horizon)
        // Space has nothing to scatter light. Elsewhere the haze hides the far end of the course.
        scene.fogStartDistance = look.murk ? 8 : 35
        scene.fogEndDistance = ride.group == .space ? 0 : look.murk ? 60 : 185
        scene.fogDensityExponent = look.murk ? 1 : 1.5
        let sun = root.part(.zero)
        let light = SCNLight()
        light.type = .directional
        light.intensity = look.daylight ? 1150 : 700
        light.color = color(look.daylight ? 0xfff1d6 : 0xdfe8ff)
        light.castsShadow = look.daylight
        light.shadowMapSize = CGSize(width: 2048, height: 2048)
        light.shadowSampleCount = 8
        light.shadowRadius = 3
        light.shadowColor = UIColor(white: 0, alpha: 0.42)
        light.maximumShadowDistance = 55
        light.shadowCascadeCount = 2
        sun.light = light
        // Light travels from the sun toward the scene.
        sun.eulerAngles = SCNVector3(-RideLook.sunElevation, .pi - RideLook.sunAzimuth, 0)
        let fill = root.part(.zero)
        fill.light = SCNLight()
        fill.light?.type = .ambient
        fill.light?.intensity = look.daylight ? 130 : 260
        root.addChildNode(camera)
        let lens = SCNCamera()
        lens.projectionDirection = .vertical
        lens.fieldOfView = 65
        lens.zNear = 0.025
        lens.zFar = 320
        RideLook.lens(lens, glow: !look.daylight)
        camera.camera = lens
        if ride.group == .space { SolarArt.stars(root, radius: 300) }
        if look.daylight && !ride.airborne && ride != .treadmill { horizon(root) }
        root.addChildNode(path)
        path.eulerAngles.x = atan(ride.grade)
        if ride == .treadmill {
            // Only the belt moves. Keep the surrounding gym fixed in world space.
            root.box([0,-0.26,-4],[14,0.15,20],0x587887)
            root.box([0,1.6,-6],[13,4,0.18],0x466078)
            for i in -2...2 {
                let x = Float(i) * 2.4
                root.box([x,1.85,-5.88],[2.26,2.55,0.07],0x8bd4e9)
                root.box([x,0.92,-5.81],[2.26,0.63,0.08],0x519a87)
            }
            for side in sides {
                root.bar([side*0.65,0,-1.7],[side*0.65,1.02,-1.7],0.054,dark)
                root.bar([side*0.65,1.02,-1.7],[side*0.65,1.02,0],0.054,dark)
            }
        }
        let tile = terrain().flattenedClone()
        let landmarks = (0..<4).map { index in
            let source = scenery(index)
            // SceneKit can drop nested USD transform pivots while flattening. Keep
            // those instances intact and batch only the directly authored shapes.
            let models = source.childNodes.filter { $0.name?.hasPrefix("simready.") == true }
            models.forEach { $0.removeFromParentNode() }
            let result = source.flattenedClone()
            models.forEach { result.addChildNode($0) }
            return result
        }
        for i in 0..<16 {
            let segment = tile.clone()
            segment.addChildNode(landmarks[i % landmarks.count].clone())
            path.addChildNode(segment)
        }
        root.addChildNode(ring)
        makeGate()
        if ride != .treadmill {
            root.addChildNode(stream)
            buildStream()
        }
        camera.addChildNode(rig)
        rig.addChildNode(controls)
        rig.addChildNode(canopy)
        cockpit()
        rig.name = "cockpit"
        rig.enumerateHierarchy { node, _ in node.castsShadow = false }
        fit(CGSize(width: 390, height: 844))
        apply(RidePhysics(), reduce: false)
    }

    func fit(_ size: CGSize) {
        let aspect = Float(size.width / max(1,size.height))
        let baseY: Float = aspect > 1.3 ? -0.11 : -0.158
        // Keep the rider inside the clearance between the lowest camera and the ground.
        let depth: Float = 0.25
        rig.simdScale = V(repeating: min(1.05, aspect * 1.11) * depth)
        rigHome = [0,baseY,-1] * depth
        rig.simdPosition = rigHome
        canopy.simdScale.y = min(1.42, max(1, 0.65 / max(0.01,aspect)))
    }

    func apply(_ p: RidePhysics, reduce: Bool) {
        let speed = p.speed / ride.topSpeed
        let swing = reduce ? 0 : sin(p.cycle)
        let gait = ride.group == .foot || ride.group == .passenger
        let bob = gait ? abs(swing) : sin(p.distance * 0.75)
        camera.simdPosition = [p.lateral,ride.eyeHeight + p.altitude + (reduce ? 0 : bob * speed * 0.045),0]
        let lookDown: Float = ride == .downstairs ? 0.39 : ride == .upstairs ? 0.11 : gait || ride.group == .sport ? 0.26 : 0.13
        // Weight shifts back under power and forward under braking.
        let surge = reduce ? 0 : max(-1, min(1, p.drive / max(0.5, RideDynamics(ride).brake))) * 0.035
        let lean = reduce ? 0 : p.turn * (0.28 + 0.72 * speed)
        camera.eulerAngles.x = atan(ride.grade) - lookDown + surge
        // Look into the turn. The dashboard counter-moves slightly as the
        // driver's head shifts. The forward axis of a SceneKit camera is -Z.
        camera.eulerAngles.y = -lean * 0.095
        rig.simdPosition = rigHome + V(-lean * 0.009, surge * 0.08, -surge * 0.24)
        rig.eulerAngles.z = lean * 0.047
        for (i, led) in leds.enumerated() { led.isHidden = Float(i) >= speed * Float(leds.count) }
        for item in articulated {
            let stride = swing * speed * item.side
            item.joint.eulerAngles.x = stride * 0.32 + surge * 1.7
            item.joint.eulerAngles.y = -lean * 0.093
        }
        updateStream(p, reduce: reduce)
        // Two-wheelers, boards and anything that flies or swims bank into a turn.
        // Everything else rolls gently outward on its suspension.
        camera.eulerAngles.z = lean * (leans ? -0.27 : 0.095)
        let wide = reduce ? 65 : ((65 + 9 * CGFloat(speed * speed)) * 4).rounded() / 4
        if wide != fieldOfView {
            fieldOfView = wide
            camera.camera?.fieldOfView = wide
        }
        camera.camera?.motionBlurIntensity = reduce ? 0 : CGFloat(speed) * 0.3
        let offset = p.distance.truncatingRemainder(dividingBy: 12)
        let tiles = path.childNodes
        let head = Int(p.distance / 12) % tiles.count
        for i in tiles.indices {
            tiles[(head + i) % tiles.count].position.z = offset - Float(i) * 12
        }
        if ride == .bicycle || ride == .mountain {
            controls.eulerAngles.y = -p.turn * 0.29
            controls.eulerAngles.z = -p.turn * 0.065
        } else {
            controls.eulerAngles.z = -p.turn * (ride.group == .road ? 0.63 : 0.42)
        }
        for wheel in wheels { wheel.axle.eulerAngles.x = -p.distance / wheel.radius }
        if ride.mirrorsDevice {
            controls.simdOrientation = attitude ?? simd_quatf(angle: -p.turn * 0.48, axis: [0, 0, 1])
        }
        needle.eulerAngles.z = 2.2 - 4.4 * speed
        if ride.group == .passenger { controls.eulerAngles.z = swing * speed * 0.065 }
        if ride.profile != nil {
            animateProfile(p, swing: swing * speed, reduce: reduce)
            return
        }
        for (i,n) in limbs.enumerated() {
            let phase = sides[i] * swing
            if ride == .rowboat {
                n.eulerAngles.y = phase * 0.74
                n.eulerAngles.z = sides[i] * (reduce ? 0 : cos(p.cycle) * 0.17)
            } else {
                n.position.y = max(0,phase) * 0.09 * speed
                n.position.z = phase * 0.14 * speed
            }
        }
    }

    /// Golden hoops are positioned in the same coordinates as the scoring plane.
    /// Keep the centre at eye height, even on an incline.
    func placeGate(_ gates: RideGates, physics: RidePhysics, enabled: Bool) {
        let left = gates.distance - physics.distance
        ring.isHidden = !enabled || left < 0.33
        guard !ring.isHidden else { return }
        let angle = atan(ride.grade)
        ring.eulerAngles.x = angle
        ring.simdPosition = [gates.target.x, ride.eyeHeight + gates.target.y + sin(angle) * left, -cos(angle) * left]
        ring.simdScale = V(repeating: gates.radius)
        ring.opacity = CGFloat(min(1, (left - 0.33) / 0.62))
    }

    private func makeGate() {
        ring.name = "course-ring"
        ring.isHidden = true
        let frame = SCNNode()
        frame.ring(.zero, 1.08, 0.055, 0x603411)
        frame.ring([0,0,0.035], 1, 0.04, 0xffb226)
        for i in 0..<12 {
            let turn = Float(i) * .pi / 6
            let point = V(sin(turn), cos(turn), 0)
            let segment = frame.box(point * 1.09 + [0, 0, 0.065], [0.18,0.095,0.04], white, 0.014)
            segment.eulerAngles.z = -turn
        }
        frame.enumerateChildNodes { node, _ in
            node.castsShadow = false
            if let material = node.geometry?.firstMaterial {
                material.lightingModel = .constant
                if let tube = node.geometry as? SCNTorus, tube.ringRadius == 1 { node.glow(1.2) }
            }
        }
        ring.addChildNode(frame.flattenedClone())
    }

    /// A small, recycled foreground layer reveals parallax close to the eye,
    /// particularly on the slowest rides. It is anchored in course space.
    private func buildStream() {
        let floating = ride.verticalRange > 0
        let water = ride.submerged || ride.group == .marine || ride == .waterSlide
        let palette = water ? [0x65edff, 0xafffea, white] : floating ? [0x8fc9ff, white, 0xffd669] : [gold, white, 0xbef66a]
        for i in 0..<(floating ? 36 : 18) {
            let bead = SCNSphere(radius: 1)
            bead.segmentCount = 6
            let mote = stream.part(.zero, bead, palette[i % 3])
            mote.castsShadow = false
            if floating { mote.glow(0.8) }
            motes.append(mote)
        }
        stream.eulerAngles.x = atan(ride.grade)
    }

    private func updateStream(_ p: RidePhysics, reduce: Bool) {
        stream.isHidden = reduce
        guard !reduce else { return }
        let flying = ride.verticalRange > 0
        let speed = p.speed / ride.topSpeed
        for (i, mote) in motes.enumerated() {
            let a = Float(i) * 2.39996
            let z = (p.distance + Float(i) * 3.763).truncatingRemainder(dividingBy: 18) - 17
            let x = flying ? cos(a) * 3.85 : sides[i % 2] * (ride.lane + 0.41 + 0.25 * cos(a))
            let y = flying ? ride.eyeHeight + sin(a) * 3.32 : 0.1 + abs(sin(a)) * 0.76
            let radius: Float = i.isMultiple(of: 3) ? 0.025 : 0.011
            mote.simdPosition = [x, y, z]
            mote.simdScale = [radius, radius, radius + speed * speed * 0.29]
        }
    }

    /// Longer landmarks break up the repeated 12-unit floor tiles. Geometry
    /// is batched once and then recycled, including the start of the course.
    private func scenery(_ index: Int) -> SCNNode {
        let detail = SCNNode()
        guard ride != .treadmill else { return detail }
        let d = Float(index)
        if ride.group == .micro || ride == .cell {
            let hue = ride == .cell ? 0xff9283 : [0x5757ff, 0x309cf4, 0xcf62fc, 0x26dacc][index]
            for i in 0..<12 {
                let a = Float(i) * .pi / 6 + d
                let half = V(cos(a),sin(a),0)
                let point = V(0,1.6,0) + half * 6.5
                detail.bar(point + [0,0,5.98], point + [0,0,-5.98], 0.015, hue)
                let panel = detail.box(point + [0,0,-d], [0.12,2.72,0.17], hue)
                panel.eulerAngles.z = a
            }
            detail.glow(0.85)
        } else if ride.group == .space {
            for j in 0..<9 {
                let a = d + Float(j)*2.72
                let r = Float(7 + (index + j) % 4)
                let radius = CGFloat(2 + (j * 5 + index) % 9) * 0.075
                let body = SCNSphere(radius: radius)
                body.isGeodesic = false
                body.segmentCount = 7
                let rock = detail.part([r*cos(a),1.6+r*sin(a),Float(j)-4],body,[0x68628b,0xb48a7c,0x8599ad][j%3])
                rock.surface(.rock)
                rock.simdScale = [1.38,0.66,0.87]
                rock.eulerAngles.z = a
            }
        } else if ride.submerged {
            for j in 0..<5 {
                let centre = V(sides[index%2] * (3.5+Float(j)*0.5), 1.5 + sin(Float(j)+d), Float(j)-4)
                let paint = index.isMultiple(of: 2) ? 0xffae46 : 0x57d8b1
                detail.oval(centre,[0.42,0.15,0.11],paint)
                detail.oval(centre + [0.22,0.03,0.078],[0.043,0.043,0.04],dark)
                for side in sides {
                    detail.oval(centre + [-0.38,0.069*side,0],[0.12,0.06,0.036],paint).eulerAngles.z = -side * 0.62
                }
            }
        } else if ride.airborne {
            for side in sides {
                let centre = V(side*(18+d*5.5),4+d*0.9,-3+d)
                detail.oval(centre,[7,1.1,4],0xd6e2f8)
                detail.oval(centre+[side*2,0.8,0],[3,1.7,3],white)
                if index == 1 {
                    let centre = V(side*8,5 + 2*side,0)
                    detail.oval(centre,[1.45,1.77,1.45],side > 0 ? red : gold)
                    detail.oval(centre,[1.52,0.34,1.52],white)
                    detail.box(centre + [0,-2,0],[0.54,0.64,0.54],wood,0.09)
                }
            }
        } else if ride.group == .road && ![.tractor, .mountain, .bicycle].contains(ride) {
            for side in sides {
                let pavement = detail.box([4.76*side,-0.014,0],[2.33,0.18,12],0x848798)
                RideLook.texture(pavement, .concrete, metres: 2, size: [2.33,12])
                // This is a powered moped. The rider's kick scooter has a different frame.
                if index == 0 && side < 0 {
                    detail.model(.scooter, at: [-4.64,0.08,-1], paint: 0xe47046)?.eulerAngles.y = -0.25
                } else if index == 1 && side > 0 {
                    detail.model(.barricade, at: [3.94,0.08,0])?.eulerAngles.y = .pi / 2
                    for end in sides { detail.model(.cone, at: [3.82,0.08,end*1.64], scale: 2.7) }
                } else {
                    detail.model(.post, at: [3.86*side,0.08,1.6])
                }
                let x: Float = side * 4.2
                let z = 3 - d * 2
                detail.bar([x,0,z],[x,4.6,z],0.055,dark)
                detail.bar([x,4.6,z],[x-side*1.25,4.9,z],0.05,dark)
                detail.box([x-side*1.25,4.9,z],[0.65,0.12,0.24],white,0.048).glow(0.7)
                let ink = [0x239dce,0xe7614c,0x2cbaa4,0xe3a328][index]
                detail.box([side*5.75,2.96,0],[0.62,0.4,10.8], ink)
                for j in 0..<4 {
                    let panel = Float(j) * 2.6 - 3.9
                    detail.box([side*5.9,1.38,panel],[0.18,2.44,2.46],0x223c55)
                    detail.box([side*5.76,2.56,panel],[0.18,0.08,2.36],white).glow(0.4)
                }
                if index == 2 {
                    detail.box([x,2.7,z],[1.22,0.72,0.08],ink,0.04)
                    for s in sides {
                        detail.bar([x,2.95,z+0.06],[x+s*0.3,2.66,z+0.06],0.045,white)
                    }
                }
            }
        } else {
            let snowy = [Ride.ski,.iceSlide,.skating,.snowboard].contains(ride)
            let sailing = ride.group == .marine || ride == .waterSlide
            for s in sides {
                let x = s * (ride.lane + 1.14 + d * 0.19)
                if !sailing {
                    for i in 0..<7 {
                        let z = Float(i) * 1.63 - 5.1
                        let radii = V(0.39,0.12+abs(sin(z+d))*0.32,0.65)
                        detail.oval([x,0,z],radii,snowy ? white : [0x417464,0x73aa62,0xaac65b][i%3])
                        if !snowy {
                            detail.oval([x,radii.y,z],[0.09,0.082,0.10], i.isMultiple(of: 2) ? gold : 0xed7764)
                        }
                    }
                }
                if index.isMultiple(of: 2) {
                    let h: Float = sailing ? 1.76 : 2.45
                    let ink = s < 0 ? 0xfd7148 : 0x22abb2
                    detail.bar([x,0,0],[x,h,0],0.024,silver)
                    detail.box([x+s*0.22,h-0.34,0],[0.44,0.69,0.035],ink)
                    detail.box([x+s*0.22,h-0.22,0.021],[0.42,0.08,0.022],white)
                }
            }
        }
        return detail
    }

    private func terrain() -> SCNNode {
        let tile = SCNNode()
        if specialTerrain(tile) { return tile }
        let snow = [.ski,.snowboard,.iceSlide,.skating].contains(ride)
        let water = ride.group == .marine || ride == .waterSlide
        let urban = ride.group == .road && ride != .mountain && ride != .bicycle && ride != .tractor
        let stairs = abs(ride.grade) > 0.4
        let belt = ride == .treadmill
        let ground = snow ? 0xe9f6ff : water ? 0x177793 : 0x799459
        if belt {
            tile.box([0,-0.08,0],[1.35,0.16,12],dark).surface(.rubber, tiles: [2,16])
            for i in -12..<12 { tile.box([0,0,Float(i)*0.5],[1.25,0.01,0.035],silver) }
            return tile
        }
        let floor = tile.box([0,-0.48,0],[140,0.55,12],ground)
        RideLook.texture(floor, water ? .water : snow ? .snow : .grass, metres: water ? 4 : 2, size: [140,12])
        if stairs {
            for i in -15..<15 {
                let step = tile.box([0,-0.14,Float(i)*0.4+0.2],[2.6,0.28,0.44],i.isMultiple(of: 2) ? 0x94adbd : white)
                step.surface(.concrete)
                step.eulerAngles.x = -atan(ride.grade)
            }
        } else {
            let surface = water ? 0x1998ae : snow ? 0xe0f1ff : urban ? 0x545559 : 0xc39c73
            let track = tile.box([0,-0.12,0],[ride.lane*2+2,0.24,12],surface)
            RideLook.texture(track, water ? .water : snow ? .snow : urban ? .asphalt : .soil,
                             metres: water ? 3 : urban ? 2.5 : 1.7, size: [ride.lane*2+2,12])
        }
        for s in sides {
            let edge = ride.lane + 0.68
            if stairs || ride == .waterSlide || ride == .iceSlide {
                tile.box([s*edge,0.42,0],[0.12,stairs ? 0.08 : 0.96,12],stairs ? wood : white)
                for i in -2...1 {
                    tile.box([s*edge,0.22,Float(i)*3],[0.08,0.52,0.08],silver)
                }
            }
            for i in -3..<3 {
                let z = Float(i)*2 + 1
                if urban {
                    tile.box([s*edge,0.002,z],[0.21,0.01,2],ride == .racing && i.isMultiple(of: 2) ? red : white)
                    if s > 0 { tile.box([0,0,z],[0.095,0.012,1],gold) }
                }
            }
            if ride == .waterSlide || ride == .iceSlide {
                for i in -3..<3 {
                    tile.box([s*edge,0.92,Float(i)*2+1],[0.15,0.04,2],i.isMultiple(of: 2) ? teal : gold)
                }
            }
            if urban {
                let x: Float = 9
                for i in 0...1 {
                    let z = Float(i*6-3)
                    let h: Float = i == 0 ? 8 : 14
                    tile.box([s*x,h/2-0.25,z],[6,h,5.98],i == 0 ? 0x748799 : 0xb29b8c).surface(.concrete, tiles: [3,4])
                    for k in -1...1 {
                        tile.box([s*5.97,h/2,z+Float(k)*1.18],[0.08,h,0.075],0x303e4d)
                    }
                    for j in 0..<Int(h/2) {
                        tile.box([s*(x-3),Float(j*2+1),z],[0.03,1,4.7],j == 1 ? 0xffde95 : 0x92c9e3)
                    }
                }
            } else {
                if water && ride.group == .marine {
                    tile.oval([s*7,0,2],[0.32,0.55,0.32],red)
                    tile.box([s*16,-0.15,0],[15,0.4,12],0x84995f).surface(.grass, tiles: [6,4])
                }
                for i in 0...2 {
                    let x = s * ((water ? 10 : 5) + Float(i*i))
                    let z = Float(i*4-4)*s
                    tile.bar([x,-0.3,z],[x,1.5,z],0.19,wood)
                    for level in 0...3 {
                        let f = Float(level)
                        let width = 1.48 - f*0.26
                        let height = Float(3+i)*0.49
                        let crown = SCNCone(topRadius: 0, bottomRadius: CGFloat(width), height: CGFloat(height))
                        crown.radialSegmentCount = 9
                        let foliage = [0x1e4941,0x255841,0x32684a,0x4a7853][level]
                        let branch = tile.part([x,0.88+height*(0.42+f*0.37),z],crown,snow && level > 0 ? white : foliage)
                        branch.eulerAngles.y = f*1.1
                        branch.surface(snow && level > 0 ? .snow : .grass, tiles: [3,1])
                    }
                }
            }
        }
        return tile
    }

    /// A hand is attached to a grip, never to the camera. Rotate the forearm
    /// about the wrist so the palm remains planted even at full steering lock.
    private static func glove(on mount: SCNNode, at point: V, side s: Float, trim: Int,
                              open: Bool = false, vertical: Bool = false) -> SCNNode {
        let hand = mount.part(point)
        hand.name = s < 0 ? "left-hand" : "right-hand"
        let forearm = hand.part(.zero)
        let elbow = V(s*0.19, -0.46, 0.39)
        let sleeve = SCNNode()
        let fabric = 0x253a57
        // Cuff, wrist, forearm flexors and a slightly narrower elbow.
        sleeve.loft([(elbow*0.12,0.047,0.043), (elbow*0.22,0.054,0.05),
                     (elbow*0.29,0.065,0.062), (elbow*0.36,0.062,0.06),
                     (elbow*0.64,0.082,0.078), (elbow*0.81,0.087,0.081),
                     (elbow,0.079,0.08), (elbow*1.29,0.1,0.1)], fabric).surface(.fabric, tiles: [2,3])
        sleeve.loft([(elbow*0.048,0.048,0.044),(elbow*0.11,0.057,0.051),
                     (elbow*0.22,0.06,0.055)],0x101b2a,power:0.78).surface(.leather)
        sleeve.bar(elbow*0.21,elbow*0.232,0.061,trim)
        sleeve.bar(elbow*0.275,elbow*0.29,0.066,white)
        sleeve.loft([(elbow*0.41,0.068,0.066),(elbow*0.474,0.073,0.07)],trim).surface(.fabric)
        if s < 0 {
            let watch = forearm.part(elbow*0.15 + V(0.013,0.035,0.04))
            watch.eulerAngles = SCNVector3(-0.56,0.32,-0.28)
            watch.box(.zero,[0.07,0.059,0.023],silver,0.009)
            watch.box([0,0,0.009],[0.063,0.052,0.016],0x071324,0.007)
            watch.ring([0,0,0.018],0.016,0.003,teal)
            watch.bar([0,0,0.02],[0.01,0.009,0.02],0.002,white)
        }
        forearm.addChildNode(sleeve.flattenedClone())

        let palm = SCNNode()
        palm.loft([([s*0.015,-0.065,0.043],0.041,0.037),([0,-0.023,0.036],0.061,0.041),
                   ([0,0.017,0.038],0.064,0.037),([0,0.042,0.029],0.056,0.027)],0x142338,
                  power:0.73).surface(.leather)
        palm.oval([s*0.008,0.002,0.065],[0.048,0.032,0.016],trim).surface(.leather)
        palm.bar([s*0.027,0.014,0.08],[-s*0.003,-0.007,0.081],0.004,white)
        palm.loft([([-s*0.035,-0.029,0.044],0.025,0.021),([-s*0.063,-0.007,0.042],0.022,0.019),
                   ([-s*(open ? 0.085 : 0.074),0.022,0.031],0.017,0.018),
                   ([-s*(open ? 0.096 : 0.069),0.037,0.009],0.01,0.012)],0xc8d2d3,
                  steps:10).surface(.leather)
        for finger in 0..<4 {
            let x = s * (Float(finger) - 1.5) * 0.029
            let reach: Float = [0.103,0.117,0.108,0.086][finger]
            let knuckle = V(x,0.031,0.034)
            let joint = open ? V(x*1.17,reach,0.013) : V(x,0.056,-0.016)
            let tip = open ? V(x*1.36,reach+0.032,0) : V(x,0.012,-0.047)
            let bend = open ? V(x*1.08,0.063,0.029) : V(x,0.057,0.018)
            palm.loft([(knuckle,0.016,0.019),(bend,0.015,0.017),(joint,0.014,0.015),
                       (tip,0.012,0.012)],0xd3dbdb,power:0.81,steps:10).surface(.leather)
            palm.oval(tip,[0.012,0.014,0.013],dark)
            palm.oval(knuckle + V(0,0,0.021),[0.012,0.015,0.009],0x334054)
        }
        let glove = palm.flattenedClone()
        if vertical { glove.eulerAngles.z = -s*1.38 }
        hand.addChildNode(glove)
        return forearm
    }

    private func grip(_ parent: SCNNode, _ point: V, _ side: Float, _ trim: Int,
                      open: Bool = false, swinging: Bool = false, vertical: Bool = false) {
        let joint = Self.glove(on: parent, at: point, side: side, trim: trim, open: open, vertical: vertical)
        articulated.append((joint, swinging ? side : 0))
    }

    private func speedLights(at point: V) {
        let rail = rig.part(point)
        rail.box(.zero,[0.268,0.037,0.018],0x111d2c,0.007)
        for i in 0..<12 {
            let led = rail.box([Float(i)*0.0215-0.118,0,0.011],[0.015,0.017,0.006],i < 7 ? teal : i < 10 ? gold : red,0.002)
            led.glow(1.5)
            leds.append(led)
        }
    }

    // Single printed face under the mechanical needle. Keep the scale in phase
    // with apply(_:reduce:) and use fractions of top speed on every ride.
    private static let dialFace: UIImage = {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: CGSize(width: 256, height: 256), format: format).image { renderer in
            let c = renderer.cgContext
            c.setFillColor(color(0x091422).cgColor)
            c.fillEllipse(in: CGRect(x: 0, y: 0, width: 256, height: 256))
            c.translateBy(x: 128, y: 128)
            for i in -25...25 {
                let a = CGFloat(i)*0.088, major = i % 5 == 0
                let ink = color(i >= 15 ? 0xff6b4d : 0xcaf1fa)
                c.saveGState()
                c.rotate(by: a)
                c.setStrokeColor(ink.cgColor)
                c.setLineWidth(major ? 5 : 2)
                c.move(to: CGPoint(x: 0, y: -118))
                c.addLine(to: CGPoint(x: 0, y: major ? -97 : -108))
                c.strokePath()
                c.restoreGState()
                guard major, i % 10 != 0 else { continue }
                let label = String((i+25)*2) as NSString
                let style: [NSAttributedString.Key:Any] = [
                    .font: UIFont.monospacedDigitSystemFont(ofSize: 19, weight: .semibold),
                    .foregroundColor: ink
                ]
                let size = label.size(withAttributes: style)
                label.draw(at: CGPoint(x: sin(a)*76-size.width/2, y: -cos(a)*76-size.height/2), withAttributes: style)
            }
            let text = "% MAX" as NSString
            text.draw(at: CGPoint(x: -30, y: 60), withAttributes: [
                .font: UIFont.boldSystemFont(ofSize: 18), .foregroundColor: color(teal)
            ])
        }
    }()

    private func dial(at p: V, radius r: Float) {
        let face = rig.part(p)
        face.simdScale = V(repeating:r)
        face.loft([([0,0,-0.49],1.11,1.11),([0,0,-0.08],1.12,1.12),([0,0,0],1.04,1.04)],
                  0x1f2c38,steps:40).surface(.rubber)
        face.ring(.zero,1,0.05,silver)
        let print = SCNPlane(width: 2, height: 2)
        let ink = SCNMaterial()
        ink.diffuse.contents = Self.dialFace
        ink.lightingModel = .constant
        print.materials = [ink]
        let plate = SCNNode(geometry:print)
        plate.position.z = 0.01
        face.addChildNode(plate)
        face.addChildNode(needle)
        needle.loft([([0,-0.21,0.07],0.047,0.025),([0,0,0.07],0.042,0.022),
                     ([0,0.84,0.07],0.013,0.012)],red,steps:8).glow(0.6)
        face.oval([0,0,0.09],[0.111,0.111,0.05],silver)
    }

    private func cockpit() {
        if let profile = ride.profile { buildProfile(profile); return }
        switch ride {
        case .horse, .elephant, .piggyback:
            let person = ride == .piggyback
            let big = ride == .elephant
            let coat = person ? skin : big ? 0x788ea1 : wood
            let shoulders: Float = person ? 0.429 : big ? 0.349 : 0.229
            controls.loft([([0,0.011,-0.101],shoulders*0.61,0.138),([0,-0.114,0.052],shoulders,0.214),
                           ([0,-0.311,0.197],shoulders*1.081,0.224),
                           ([0,-0.791,0.362],shoulders*1.244,0.248)],person ? 0x17648d : coat)
                .surface(big ? .leather : person ? .fabric : .fur,tiles:[3,3])
            let head = controls.oval([0,0.07,-0.16],big ? [0.29,0.24,0.26] : [0.16,0.2,0.18],coat)
            if !person { head.surface(big ? .leather : .fur) }
            if person {
                controls.oval([0,0.13,-0.13],[0.175,0.165,0.185],0x3c2526)
                controls.oval([0,0.21,-0.16],[0.19,0.13,0.2],red)
                controls.box([0,0.147,0.012],[0.167,0.031,0.036],dark,0.011)
                for side in sides {
                    controls.bar([side*0.17,-0.02,0.2],[side*0.125,-0.34,0.38],0.035,0x09243e)
                }
                controls.box([0,-0.03,0.12],[0.42,0.06,0.09],gold,0.028)
            } else if big {
                controls.loft([([0,0.092,-0.371],0.089,0.077),([0,0.226,-0.585],0.06,0.055),
                               ([0,0.325,-0.66],0.044,0.051),([0,0.418,-0.629],0.039,0.035)],
                              coat).surface(.leather)
            } else {
                controls.loft([([0,0.224,-0.144],0.036,0.077),([0,0.111,0.009],0.064,0.082),
                               ([0,-0.104,0.213],0.071,0.089),([0,-0.381,0.387],0.118,0.096),
                               ([0,-0.8,0.492],0.153,0.119)],0x43251e).surface(.fabric,tiles:[2,5])
            }
            for s in sides {
                if person {
                    controls.oval([s*0.154,0.07,-0.16],[0.04,0.05,0.04],coat)
                } else if big {
                    controls.loft([([s*0.214,0.085,-0.173],0.129,0.069),([s*0.362,0.041,-0.136],0.216,0.051),
                                   ([s*0.467,0.012,-0.077],0.17,0.03),([s*0.491,-0.03,-0.08],0.076,0.012)],
                                  coat,axis:[0,1,0]).surface(.leather)
                } else {
                    controls.loft([([s*0.094,0.159,-0.143],0.031,0.039),([s*0.139,0.257,-0.156],0.047,0.042),
                                   ([s*0.169,0.369,-0.187],0.009,0.009)],coat).surface(.fabric)
                    controls.oval([s*0.139,0.251,-0.127],[0.021,0.068,0.012],0x5e332d).eulerAngles.z = -s*0.32
                }
                if !person { controls.bar([s*0.16,0.08,-0.21],[s*0.29,-0.12,0.3],0.014,gold) }
                grip(controls, [s*0.25,-0.035,0.18], s, person ? teal : gold)
                if !person {
                    controls.bar([s*0.195,0.013,-0.18],[s*0.26,-0.04,0.17],0.018,0x542a27)
                    controls.ring([s*0.256,-0.035,0.19],0.037,0.009,gold)
                }
            }
        case .rowboat:
            rig.box([0,-0.41,0.09],[0.8,0.09,1.27],wood)
            for i in -3...3 {
                rig.box([Float(i)*0.107,-0.36,-0.03],[0.101,0.026,1.04],0xba7447,0.007)
            }
            rig.box([0,-0.07,-0.54],[0.78,0.26,0.06],0xc58145)
            for s in sides {
                rig.loft([([s*0.339,-0.12,-0.56],0.039,0.194),([s*0.395,-0.124,-0.07],0.04,0.185),
                          ([s*0.371,-0.127,0.611],0.047,0.171)],wood,power:0.51)
                rig.ring([s*0.383,0.056,0],0.042,0.008,silver)
                let pivot = rig.part([s*0.38,0.055,0])
                limbs.append(pivot)
                pivot.bar([-s*0.31,0,0.06],[s*0.59,-0.08,-0.35],0.024,wood)
                grip(pivot, [-s*0.24,0,0.04], s, red)
                pivot.loft([([s*0.445,-0.061,-0.254],0.027,0.023),([s*0.546,-0.078,-0.321],0.066,0.019),
                            ([s*0.74,-0.096,-0.413],0.062,0.011)],red,axis:[0,1,0],power:0.73).surface(.wood)
            }
        case .bicycle, .mountain, .motorcycle, .jetSki, .tuk:
            handlebars()
        case .taxi, .racing, .beetle, .fishing:
            dashboard()
        case .starship: break // Rendered in SolarFlight.
        case .phone:
            controls.simdPosition = [0,-0.03,0.05]
            let body = UIBezierPath(roundedRect:CGRect(x:-0.15,y:-0.31,width:0.3,height:0.62),cornerRadius:0.045)
            let rim = SCNShape(path:body,extrusionDepth:0.034)
            rim.chamferRadius = 0.003
            controls.part(.zero,rim,0x647689).surface(.metal)
            let glass = SCNPlane(width:0.286,height:0.605)
            glass.cornerRadius = 0.04
            controls.part([0,0,0.02],glass,0x0c2036).glow(0.4)
            for i in 0..<4 {
                let ring = controls.part([0,-0.016,0.022])
                ring.eulerAngles.z = Float(i)*0.39
                ring.simdScale.y = 0.53
                ring.ring(.zero,0.119,0.004,[teal,0x359fea,0x5497da,white][i])
                ring.glow(0.98)
            }
            controls.box([0,0.271,0.022],[0.082,0.023,0.007],0x030608,0.004)
            controls.oval([0.026,0.271,0.025],[0.007,0.007,0.003],0x233440)
            controls.box([0,-0.283,0.022],[0.097,0.005,0.003],white,0.001)
            controls.box([0.15,0.101,0],[0.009,0.074,0.018],silver,0.004)
            for s in sides {
                grip(controls,[s*0.174,-0.14,0.025],s,teal,vertical:true)
            }
        default: sport()
        }
    }

    private func handlebars() {
        let cycle = ride == .bicycle || ride == .mountain
        let paint = ride.profile?.tint ?? (ride == .jetSki ? gold : ride == .motorcycle ? red : teal)
        if ride == .tuk {
            for s in sides {
                canopy.bar([s*0.49,-0.3,0],[s*0.43,0.88,0],0.035,silver)
                canopy.box([0,0.8+s*0.046,0],[1.1,0.046,0.26],s > 0 ? red : gold)
                canopy.box([s*0.36,0.69,0],[0.12,0.1,0.06],teal,0.025)
            }
            canopy.box([0,1.18,0],[2.6,0.66,0.22],0x16396f)
            canopy.box([0,0.8,0],[1.1,0.046,0.26],0x193998)
            rig.box([0,-0.14,0],[1,0.22,0.14],0x1855a6)
        }
        if cycle, let frame = controls.model(.bicycle, at: [0,0.02,0.075], scale: 1.3, paint: paint) {
            // Undo the parked bike's steering angle, bringing the grips level.
            frame.eulerAngles.y = 0.19
            frame.eulerAngles.z = 0.09
            for side in sides {
                grip(controls, [side*0.335,0.02,0.095], side, paint)
            }
            if ride == .mountain {
                dial(at: [0,0.075,0.15], radius: 0.061)
            } else {
                controls.oval([0.205,0.062,0.076],[0.04,0.032,0.04],gold).surface(.metal)
                controls.bar([0.185,0.052,0.076],[0.15,0.05,0.114],0.007,dark)
            }
            return
        }
        if cycle {
            rig.bar([0,-0.65,0.48],[0,0,0],0.036,paint)
            for s in sides {
                rig.bar([s*0.048,-0.33,-0.34],[s*0.048,0,-0.015],0.021,ride == .mountain ? gold : silver)
            }
            if ride == .bicycle {
                for i in 0...5 {
                    rig.box([0,0.024*Float(i)-0.058,-0.34],[0.55,0.018,0.13],0xe3a955)
                }
                rig.ring([0.2,0.065,0.02],0.032,0.011,gold)
            } else {
                rig.box([0,0,-0.05],[0.15,0.13,0.07],dark,0.025)
                rig.box([0,0.02,0],[0.11,0.07,0.01],teal)
            }
        } else {
            // Keep the tank below the whole dial, even when the rider leans.
            let water = ride == .jetSki
            rig.oval([0,-0.54,0.015],[water ? 0.46 : 0.35,0.43,0.46],paint).surface(.hull)
            rig.oval([0,-0.33,0.43],[0.068,0.064,0.034],silver)
            rig.ring([0,-0.325,0.448],0.043,0.008,dark)
            for side in sides {
                let cowl = rig.oval([side * 0.185,-0.35,0.34],[0.038,0.226,0.037],dark)
                cowl.eulerAngles.z = side * 0.32
                if water {
                    rig.bar([side*0.14,-0.16,-0.03],[side*0.66,0,-0.025],0.055,silver)
                }
            }
            dial(at: [0,0.066,0.09], radius: 0.085)
            speedLights(at: [0,-0.063,0.1])
        }
        for s in sides {
            let h: Float = ride == .mountain ? 0 : 0.075
            controls.bar([0,0,0],[s*0.34,h,0.085],0.019,silver)
            controls.bar([s*0.28,h,0.08],[s*0.445,h,0.1],0.036,dark)
            controls.bar([s*0.23,h-0.005,0.065],[s*0.255,h,0.069],0.032,paint)
            grip(controls, [s*0.34,h,0.106], s, paint)
            controls.bar([s*0.26,h,0.06],[s*0.43,h+0.052,-0.01],0.01,silver)
            if ride == .motorcycle || ride == .tuk {
                controls.bar([s*0.25,h,0],[s*0.37,0.24,0],0.012,dark)
                if let mirror = controls.model(.mirror, at: [s*0.37,0.24,0], scale: 0.52, paint: paint) {
                    mirror.eulerAngles.y = -s * 0.26
                } else {
                    controls.box([s*0.37,0.24,0],[0.16,0.092,0.03],silver,0.014)
                }
            }
        }
    }

    private func dashboard() {
        let vintage = ride == .beetle
        let race = ride == .racing || ride == .kart
        let boat = ride == .fishing || ride == .speedboat
        let paint = ride.profile?.tint ?? (vintage ? teal : race ? red : boat ? white : gold)
        let utility = [Ride.tractor,.bus,.semi,.ambulance,.pickup,.suv].contains(ride)
        let open = race || ride == .tractor
        // Close the footwell even on a very tall screen.
        rig.box([0,-0.78,-0.08],[1.85,0.97,0.31],0x162034,0.018).surface(.rubber, tiles: [4,3])
        if boat {
            rig.oval([0,-0.105,-0.55],[1.24,0.26,0.51],paint).surface(.hull)
            rig.box([0,-0.36,0],[1.8,0.83,0.11],wood,0.04).surface(.wood, tiles: [3,1])
            rig.box([0,-0.041,0.049],[1.4,0.017,0.039],silver,0.007)
        } else if open {
            let width: Float = ride == .tractor ? 0.32 : 0.26
            rig.loft([([0,0,-1.16],width*0.47,0.06),([0,0.03,-0.43],width,0.13),
                      ([0,-0.06,0.055],0.39,0.19)],paint,power:0.54).surface(.hull)
            for s in sides {
                let scale: Float = ride == .tractor ? 0.87 : 0.56
                let axle = rig.part([s*0.485,0.012,-0.41])
                if axle.model(.tire, at: .zero, scale: scale) != nil {
                    axle.model(.rim, at: .zero, scale: scale)?.eulerAngles.y = s > 0 ? 0 : .pi
                    wheels.append((axle, scale*0.345))
                } else {
                    axle.oval(.zero,[0.1,0.21,0.21],dark).surface(.rubber)
                }
                rig.bar([s*width,-0.09,-0.25],axle.simdPosition,0.026,silver)
                rig.bar([s*width,0.053,-0.63],axle.simdPosition,0.017,dark)
            }
        } else {
            if rig.model(.hood, at: [0,0.015,-0.95], paint: paint) == nil {
                rig.loft([([0,0,-1.55],0.68,0.046),([0,0.026,-0.88],0.84,0.071),
                          ([0,-0.02,-0.19],0.92,0.094)],paint,power:0.57).surface(.hull)
            }
            rig.box([0,-0.345,-0.135],[2.45,0.78,0.16],dark,0.04).surface(.leather, tiles: [5,2])
            if rig.model(.console, at: [0.31,-0.105,-0.168], scale: 1.15, paint: paint) == nil {
                rig.box([0,0.003,-0.016],[1.51,0.155,0.093],dark,0.028).surface(.leather, tiles: [5,1])
                rig.box([0,-0.042,0.036],[1.46,0.016,0.012],silver)
                for side in sides {
                    let vent = rig.part([side*0.33,0.006,0.037])
                    vent.ring(.zero,0.053,0.006,silver)
                    vent.oval(.zero,[0.053,0.053,0.009],0x060b15)
                    for i in -2...2 { vent.box([0,Float(i)*0.014,0.011],[0.08,0.004,0.005],0x45546a) }
                }
            }
            for side in sides {
                rig.model(.wiper, at: [side*0.27,0.124,-0.28], scale: 1.2)?.eulerAngles.z = side * 0.05
                canopy.bar([side*0.565,0,-0.04],[side*0.45,0.88,0],0.04,paint)
            }
            canopy.box([0,1.32,0],[3,0.98,0.12],vintage ? teal : dark).surface(.fabric, tiles: [4,1])
            canopy.bar([0,0.68,-0.05],[0,0.86,0],0.016,dark)
            if canopy.model(.rearview, at: [0,0.68,-0.05], scale: 1.72) == nil {
                canopy.box([0,0.68,-0.05],[0.33,0.092,0.041],dark,0.018)
                canopy.box([0,0.68,-0.026],[0.304,0.067,0.01],0xa7cdec,0.005).surface(.metal)
            }
        }
        if boat || rig.model(.cluster, at: [0,0.082,0.08], paint: paint) == nil {
            rig.box([0,0.069,0.079],[0.367,0.18,0.069],dark,0.031).surface(.carbon, tiles: [2,1])
        }
        dial(at: [0,0.092,0.14], radius: 0.066)
        speedLights(at: [0,0.184,0.134])

        // Only the steering wheel and hands rotate. The instrument cluster stays fixed.
        controls.simdPosition = [0,race ? -0.155 : -0.207,0.235]
        let wheel: SimReadyModel = race ? .yoke : utility ? .utility : vintage ? .sport : .touring
        let scale: Float = race ? 1.31 : utility ? 1.36 : 1.09
        if boat || controls.model(wheel, at: .zero, scale: scale, paint: paint) == nil {
            if race {
                controls.box(.zero,[0.47,0.099,0.065],dark,0.02).surface(.carbon, tiles: [3,1])
                for side in sides {
                    controls.box([side*0.215,0,0],[0.061,0.225,0.075],dark,0.028).surface(.rubber)
                    for j in -1...1 {
                        controls.oval([side*0.154,Float(j)*0.032,0.034],[0.013,0.013,0.01],[red,gold,teal][j+1])
                    }
                }
            } else {
                controls.ring(.zero,0.228,0.026,boat ? wood : dark)
                for i in 0..<(boat ? 6 : 3) {
                    let a = Float(i) * .pi / (boat ? 3 : 1.5)
                    controls.bar(.zero,[0.226*sin(a),-0.226*cos(a),0],0.014,silver)
                }
            }
            controls.oval([0,0,0.035],[0.065,0.056,0.032],paint).surface(.metal)
        }
        for side in sides {
            grip(controls, [side*0.22,0.045,0.019], side, vintage ? 0xd27342 : paint, vertical: true)
            if ride == .fishing {
                rig.bar([side*0.34,0,0],[side*0.56,0.72,-0.48],0.012,wood)
                rig.oval([side*0.39,0.16,-0.08],[0.044,0.044,0.03],silver)
            }
        }
        if ride == .taxi {
            rig.box([0.315,0.113,0],[0.226,0.125,0.08],dark,0.013)
            for i in 0...7 {
                rig.box([0.23+Float(i)*0.024,0.115,0.043],[0.016,0.04,0.01],i < 5 ? red : gold)
            }
        }
    }

    private func sport() {
        let slide = ride == .waterSlide || ride == .iceSlide
        let board = ride == .snowboard || ride == .skateboard
        let hands = ride.group == .foot
        if board {
            let extent: Float = ride == .snowboard ? 0.59 : 0.48
            controls.loft([([-extent,0.003,0],0.07,0.011),([-extent*0.88,-0.037,0],0.158,0.018),
                           ([-0.25,-0.063,0],0.169,0.021),([0,-0.064,0],0.147,0.022),
                           ([0.25,-0.063,0],0.169,0.021),([extent*0.88,-0.037,0],0.158,0.018),
                           ([extent,0.003,0],0.07,0.011)],ride == .snowboard ? teal : 0x343f47,
                          axis:[0,0,1],power:0.5).surface(ride == .snowboard ? .carbon : .rubber,tiles:[1,3])
            controls.eulerAngles.y = 0.37
            controls.eulerAngles.x = 0.48
            for s in sides {
                controls.box([s*0.294,-0.041,0],[0.022,0.012,0.307],ride == .snowboard ? white : gold,0.004)
                if ride == .skateboard {
                    controls.bar([s*0.327,-0.086,-0.135],[s*0.327,-0.086,0.135],0.018,silver)
                    for edge in sides {
                        controls.bar([s*0.327,-0.09,edge*0.095],[s*0.327,-0.09,edge*0.15],0.049,0xd8d6be)
                    }
                }
            }
        }
        if ride == .treadmill {
            rig.box([0,0,-0.13],[0.81,0.18,0.14],dark,0.04)
            dial(at: [0,0,-0.04], radius: 0.072)
            for s in sides {
                rig.bar([s*0.34,0,-0.1],[s*0.44,-0.18,0.32],0.034,silver)
                rig.box([s*0.21,0,-0.05],[0.115,0.062,0.02],s > 0 ? teal : red,0.01)
            }
        }
        for s in sides {
            let n = (board ? controls : rig).part([s*(hands ? 0.31 : 0.19),0,0])
            if !slide && !board { limbs.append(n) }
            if hands {
                let crawl = ride == .crawl
                let running = ride == .run || ride == .treadmill
                grip(n, [0,0,0], s, running ? red : 0x2c8bcb, open: crawl, swinging: true)
                if crawl { n.eulerAngles.x = -1.15 }
                continue
            }
            // Angle the toe up toward the sight line so equipment is visible
            // above the ankle, independent of the lower leg's stride.
            let boot = n.part(.zero)
            boot.eulerAngles.x = board ? 0.27 : ride == .ski ? 0.59 : 0.87
            if ride == .ski {
                boot.loft([([0,0.069,-0.974],0.03,0.009),([0,-0.019,-0.873],0.076,0.016),
                           ([0,-0.054,-0.719],0.072,0.019),([0,-0.054,-0.03],0.061,0.019),
                           ([0,-0.047,0.238],0.068,0.018)],red,power:0.52).surface(.carbon,tiles:[1,4])
                boot.box([0,-0.032,-0.48],[0.046,0.008,0.503],white)
                n.bar([s*0.16,-0.14,-0.48],[s*0.25,0.15,0.12],0.012,dark)
            }
            if slide {
                let ice = ride == .iceSlide
                let knee = V(s*0.046,-0.235,0.26)
                n.loft([([0,-0.68,0.57],0.132,0.123),(knee,0.095,0.094)],0x223b63).surface(.fabric)
                n.oval(knee,[0.095,0.107,0.095],ice ? dark : skin)
                n.loft([(knee,0.078,0.071),([s*0.032,-0.16,0.129],0.086,0.08),
                        ([0,-0.037,0.011],0.056,0.052),([0,0,-0.081],0.061,0.059)],ice ? 0x30416a : skin)
                n.oval([0,0.042,-0.11],[0.075,0.14,0.065],ice ? dark : skin)
                if ice {
                    n.box([0,0.032,-0.036],[0.14,0.062,0.025],red,0.01)
                    n.box([0,0.125,-0.11],[0.131,0.025,0.113],teal,0.009)
                } else {
                    for toe in 0..<5 {
                        let x = s * (Float(toe) * 0.025 - 0.049)
                        n.oval([x,0.147-Float(toe)*0.008,-0.096],[0.016,0.041,0.042],skin)
                    }
                }
                continue
            }
            n.loft([([0,-0.72,0.561],0.094,0.091),([0,-0.389,0.351],0.087,0.083),
                    ([0,-0.119,0.176],0.054,0.054),([0,0.049,0.061],0.062,0.059)],0x22354a).surface(.fabric)
            n.bar([0,-0.11,0.177],[0,-0.14,0.196],0.058,teal)
            boot.box([0,-0.034,-0.026],[0.143,0.04,0.296],0x14274a,0.015).surface(.rubber)
            boot.loft([([0,0.008,-0.183],0.044,0.027),([0,0.019,-0.146],0.071,0.039),
                       ([0,0.031,-0.078],0.067,0.055),([0,0.048,0.016],0.068,0.079),
                       ([0,0.042,0.101],0.063,0.074)],white,power:0.62).surface(.leather)
            boot.box([0,0.077,0.084],[0.141,0.086,0.067],red,0.025).surface(.rubber)
            for i in 0...2 {
                let z = -Float(i)*0.038
                boot.box([0,0.125+z*0.48,z],[0.113,0.016,0.019],red,0.006).eulerAngles.x = -0.43
            }
            if ride == .skating {
                n.eulerAngles.z = s*0.32
                boot.box([0,-0.06,0],[0.018,0.074,0.36],silver)
            } else if ride == .inline || ride == .quad {
                boot.eulerAngles.y = -s*0.31
                boot.eulerAngles.z = s*0.3
                for i in 0...3 {
                    let z = ride == .inline ? Float(i)*0.08-0.12 : (i < 2 ? -0.085 : 0.085)
                    let x: Float = ride == .inline ? 0 : sides[i%2]*0.063
                    boot.bar([x-0.018,-0.058,z],[x+0.018,-0.058,z],0.039,ride == .inline ? gold : teal)
                }
            }
        }
    }

    static func starshipExterior() -> SCNNode {
        let hull = SCNNode()
        // An ogive nose blends into a constant-diameter tank and engine skirt.
        hull.loft([([0,0,-0.674],0.011,0.011),([0,0,-0.65],0.035,0.035),
                   ([0,0,-0.57],0.078,0.078),([0,0,-0.47],0.102,0.102),
                   ([0,0,-0.36],0.111,0.111),([0,0,-0.23],0.113,0.113),
                   ([0,0,0.455],0.113,0.113),([0,0,0.468],0.111,0.111)],silver,steps:40)
            .surface(.metal,tiles:[2,5])
        hull.loft([([0,-0.008,-0.664],0.012,0.013),([0,-0.043,-0.568],0.061,0.044),
                   ([0,-0.061,-0.39],0.096,0.056),([0,-0.063,0.467],0.097,0.057)],0x1a2231)
            .surface(.hull,tiles:[2,5])
        for i in 0..<6 { hull.ring([0,0,Float(i)*0.141-0.248],0.112,0.002,0x728699) }
        hull.ring([0,0,0.467],0.107,0.007,silver)
        hull.oval([0,0.092,-0.433],[0.084,0.021,0.062],0x142335)
        for s in sides {
            let fin = hull.part([s*0.094,0,0])
            fin.eulerAngles.z = s*0.31
            fin.loft([(.init(0,0,0.084),0.15,0.023),([s*0.057,0,0.134],0.191,0.019),
                      ([s*0.148,0,0.302],0.113,0.012),([s*0.169,0,0.357],0.071,0.008)],
                     silver,axis:[0,0,1],power:0.56).surface(.hull)
            fin.loft([([0,0,-0.404],0.127,0.015),([s*0.059,0,-0.367],0.099,0.014),
                      ([s*0.101,0,-0.324],0.061,0.008)],silver,axis:[0,0,1],power:0.59).surface(.hull)
            fin.bar([s*0.015,0,0.012],[s*0.015,0,0.376],0.018,0x627586)
            fin.bar([s*0.007,0,-0.421],[s*0.007,0,-0.267],0.012,0x627586)
        }
        let jets = hull.part(.zero)
        jets.name = "jets"
        for i in 0..<6 {
            let outer = i % 2 == 0
            let angle = Float(i)*Float.pi/3
            let p = V(sin(angle),cos(angle),0) * (outer ? 0.072 : 0.033)
            let r: Float = outer ? 0.035 : 0.019
            let nozzle = hull.part(p)
            nozzle.loft([([0,0,0.46],r*0.66,r*0.66),([0,0,0.487],r*0.55,r*0.55),
                         ([0,0,0.539],r,r)],0x506579).surface(.metal)
            nozzle.ring([0,0,0.538],CGFloat(r),0.0027,silver)
            nozzle.oval([0,0,0.541],[r*0.91,r*0.91,0.003],0x080f1e)
            let plume = jets.part(p)
            plume.loft([([0,0,0.54],r*0.87,r*0.87),([0,0,0.578],r,r),
                        ([0,0,outer ? 0.83 : 0.745],0.002,0.002)],0x54dbff).glow(2.8)
            plume.oval([0,0,0.585],[r*0.71,r*0.71,0.079],white).glow(3.5)
        }
        return hull
    }

    static func starshipPanel() -> SCNNode {
        let deck = SCNNode()
        let yoke = deck.part([0,-0.026,0.21])
        yoke.name = "yoke"
        let frame = deck.part(.zero)
        frame.name = "canopy"
        deck.box([0,-0.58,0],[3,1.08,0.19],0x1b273e,0.04).surface(.carbon,tiles:[5,2])
        deck.box([0,-0.124,0.046],[1.51,0.19,0.133],0x495b73,0.032).surface(.hull)
        yoke.box([0,-0.16,0],[0.158,0.084,0.067],0x273b55,0.025).surface(.carbon)
        yoke.box([0,-0.143,0.036],[0.076,0.008,0.006],teal,0.003).glow(1.1)
        for s in sides {
            yoke.loft([([0,-0.16,0],0.029,0.03),([s*0.156,-0.137,0],0.021,0.023),
                       ([s*0.228,-0.084,0],0.032,0.031)],0x7d91a5,axis:[0,0,1],power:0.62).surface(.metal)
            yoke.loft([([s*0.227,-0.107,0],0.031,0.031),([s*0.237,-0.054,0],0.034,0.032),
                       ([s*0.245,0.032,0],0.027,0.027),([s*0.241,0.082,-0.018],0.035,0.033)],
                      0x111f2d,power:0.73).surface(.leather)
            yoke.oval([s*0.238,0.081,-0.007],[0.017,0.014,0.027],s < 0 ? gold : red)
            _ = glove(on:yoke,at:[s*0.245,0,0.014],side:s,trim:teal,vertical:true)
            frame.loft([([s*0.55,-0.18,0],0.079,0.067),([s*0.489,0.18,-0.017],0.039,0.048),
                        ([s*0.427,0.64,-0.023],0.037,0.055),([s*0.36,0.85,0],0.071,0.075)],
                       0x556c82,power:0.58).surface(.hull)
            frame.bar([s*0.507,0.044,0.04],[s*0.421,0.699,0.034],0.009,silver)
            let display = deck.part([s*0.208,0,0.127])
            display.eulerAngles.y = -s*0.19
            display.box(.zero,[0.398,0.265,0.047],0x091422,0.023).surface(.rubber)
            display.box([0,0,0.022],[0.362,0.23,0.018],0x071e34,0.008).glow(0.45)
            let scope = display.part([-s*0.035,0,0.035])
            scope.ring(.zero,0.083,0.003,teal)
            scope.ring(.zero,0.053,0.0017,0x67bddd)
            if s < 0 {
                scope.bar([-0.072,0,0],[0.072,0,0],0.002,white)
                scope.bar([0,-0.063,0],[0,0.063,0],0.002,white)
                scope.ring(.zero,0.017,0.003,gold)
            } else {
                let orbit = scope.part(.zero)
                orbit.eulerAngles.z = 0.56
                orbit.simdScale.y = 0.48
                orbit.ring(.zero,0.077,0.002,white)
                scope.oval(.zero,[0.022,0.022,0.008],teal)
                scope.oval([0.064,0.042,0],[0.009,0.009,0.009],gold)
            }
            scope.glow(1.15)
            for i in 0...4 {
                let y = 0.068-Float(i)*0.034
                display.box([s*0.119,y,0.034],[0.064,0.009,0.004],i == 0 ? gold : 0x49b1ca).glow(0.82)
            }
            let switches = deck.part([s*0.32,-0.205,0.111])
            switches.eulerAngles.x = -0.26
            switches.box(.zero,[0.28,0.097,0.039],dark,0.018)
            for i in -2...2 {
                let x = Float(i)*0.046
                switches.box([x,0,0.023],[0.034,0.048,0.023],0x667b94,0.006)
                switches.box([x,0.012,0.035],[0.019,0.005,0.003],i == 2 ? gold : teal).glow(1.2)
            }
        }
        frame.box([0,1.45,0],[3,1.18,0.12],dark)
        frame.box([0,0.84,0],[3,0.12,0.15],0x506179,0.028).surface(.hull)
        frame.box([0,0.795,0.076],[0.562,0.009,0.007],0x82d4ec).glow(0.8)
        return deck
    }
}

private extension RideCourse {
    struct Atmosphere {
        let zenith: Int, horizon: Int, ground: Int
        var daylight = true
        var murk = false
    }

    var atmosphere: Atmosphere {
        if ride.group == .space { return .init(zenith: 0x01030c, horizon: 0x060d2a, ground: 0x01030c, daylight: false) }
        if ride.group == .micro { return .init(zenith: 0x0a0624, horizon: 0x2a1560, ground: 0x0a0624, daylight: false) }
        if ride == .cell { return .init(zenith: 0x2a0714, horizon: 0x6b1630, ground: 0x2a0714, daylight: false, murk: true) }
        if ride.submerged { return .init(zenith: 0x2f9ec4, horizon: 0x0e5878, ground: 0x06293f, daylight: false, murk: true) }
        if [.ski,.snowboard,.iceSlide,.skating].contains(ride) { return .init(zenith: 0x3d86d8, horizon: 0xdcecf8, ground: 0xc4d8ea) }
        return ride.airborne ? .init(zenith: 0x2a74d0, horizon: 0xbfe0f7, ground: 0x7fb1c9)
                             : .init(zenith: 0x347fd4, horizon: 0xcfe6f6, ground: 0x8fb39a)
    }

    var leans: Bool {
        ride.airborne || ride.submerged
            || [.bicycle,.mountain,.motorcycle,.scooter,.jetSki,.ski,.snowboard,.skateboard,.inline,.quad,.skating,.speedboat].contains(ride)
    }

    /// Distant hills give the eye a fixed reference, so speed reads as speed.
    func horizon(_ root: SCNNode) {
        let snow = [.ski,.snowboard,.iceSlide,.skating].contains(ride)
        let ring = root.part(.zero)
        ring.eulerAngles.x = atan(ride.grade)
        for i in 0..<26 {
            let angle = Float(i) * 0.2417 + 0.13
            let distance: Float = 125 + Float(i * 7 % 5) * 9
            let height = CGFloat(12 + i * 11 % 17)
            let hill = SCNCone(topRadius: 0, bottomRadius: height * 1.9, height: height)
            hill.radialSegmentCount = 7
            let tone = snow ? [0xdfeaf5, 0xc5d6e8][i % 2] : [0x5f8a76, 0x6f957f, 0x587f7c][i % 3]
            ring.part([sin(angle) * distance, Float(height) / 2 - 2.5, -cos(angle) * distance], hill, tone).surface(snow ? .snow : .rock, tiles: [4,2])
        }
        ring.enumerateChildNodes { node, _ in node.castsShadow = false }
    }

    // The same 12-unit section is recycled along the course. Keep scenery clear
    // of the steering corridor even at the maximum lateral offset.
    func specialTerrain(_ tile: SCNNode) -> Bool {
        if ride.group == .micro || ride == .cell {
            let plasma = ride == .cell
            // Leave gold to the scored hoop when the player's emitter is yellow.
            let tint = plasma ? 0xff3850 : ride == .photon ? 0x658ae8 : ride.profile?.tint ?? teal
            for j in 0..<3 {
                let z = Float(j)*4-4
                tile.ring([0,1.6,z],5.6,plasma ? 1.4 : 0.045,tint)
                for k in 0..<7 {
                    let angle = Float(k)*0.898 + Float(j)
                    let center = V(4.3*cos(angle),1.6+4.3*sin(angle),z)
                    tile.oval(center,plasma ? [0.56,0.3,0.44] : [0.11,0.11,0.11],k%2 == 0 ? tint : white)
                    if !plasma { tile.bar(center,center+[0,0,1.4],0.014,tint) }
                }
            }
            tile.glow(plasma ? 0.5 : 1.8)
        } else if ride.group == .space {
            for i in 0..<54 {
                let angle = Float(i)*2.4
                let r = Float(5 + i%12)
                let size: Float = i%7 == 0 ? 0.09 : 0.034
                tile.box([r*cos(angle),r*sin(angle),Float(i%11)-5],V(repeating:size),i%3 == 0 ? 0x9bcfff : white)
            }
            tile.glow(2)
            let root = scene.rootNode
            let near = SolarArt.globe(ride == .earth ? "Mars" : "Earth", radius: 3.15)
            near.simdPosition = [-7,7,-35]
            root.addChildNode(near)
            let far = SolarArt.globe(ride == .saturn ? "Jupiter" : "Saturn", radius: 1.6)
            far.simdPosition = [8,2,-29]
            root.addChildNode(far)
        } else if ride.submerged {
            tile.box([0,-1.4,0],[80,0.5,12],0x477979).surface(.sand, tiles: [32,5])
            for s in sides {
                for i in 0..<5 {
                    let x = s * Float(5+i%3)
                    let z = Float(i)*2.4-5
                    tile.oval([x,-1,z],[1.5,0.65,1.2],0x276376).surface(.rock)
                    let top = V(x+0.32,Float(i)*0.5,z)
                    tile.bar([x,-1,z],top,0.14,i%2 == 0 ? teal : 0xff7676)
                    tile.bar([x,0,z],top+[s*0.43,0.4,0],0.09,0xffaa61)
                    tile.oval([x*0.75,Float(i)+0.5,z],[0.07,0.07,0.07],0x8de7ee)
                }
            }
        } else if ride.airborne {
            tile.box([0,-10,0],[180,0.2,12],0x307896).surface(.water, tiles: [36,3])
            for s in sides {
                for i in 0...2 {
                    let x = s * Float(8+i*3)
                    let z = Float(i)*4-4
                    tile.oval([x,-1+s,z],[3.4,1.1,1.8],white)
                    tile.oval([x+1,s,z],[1.7,1,1.3],white)
                    tile.part([x,-7,z],SCNCone(topRadius: 0, bottomRadius: 5, height: 9),0x35856e).surface(.rock, tiles: [4,2])
                }
            }
        } else { return false }
        return true
    }

    func animateProfile(_ p: RidePhysics, swing: Float, reduce: Bool) {
        let speed = p.speed / ride.topSpeed
        if ride.group == .micro || ride.group == .space {
            controls.eulerAngles.y = reduce ? 0 : p.distance * 0.15
        } else if ride == .rabbit || ride == .kangaroo {
            camera.position.y += abs(swing)*0.28
        } else if ride.airborne {
            camera.position.y += reduce ? 0 : sin(p.distance*0.3)*speed*0.6
        } else if ride.submerged {
            camera.position.y += swing*0.18
        }
        for (i, limb) in limbs.enumerated() {
            let sign = sides[i%2]
            if ride == .drone {
                limb.eulerAngles.y = reduce ? 0 : sign*p.distance*1.23
            } else if ride == .biplane || ride == .seaplane {
                limb.eulerAngles.z = reduce ? 0 : p.distance*0.9
            } else if ride.airborne || ride.group == .ocean {
                limb.eulerAngles.z = sign*swing*0.55
            } else if ride == .kayak || ride == .canoe {
                limb.eulerAngles.x = sign*swing*0.8
            } else {
                limb.position.y = sign*swing*0.09
                limb.eulerAngles.x = sign*swing*0.35
            }
        }
    }

    func buildProfile(_ profile: Ride.Profile) {
        let tint = profile.tint
        switch profile.group {
        case .micro, .space: sphereView(tint)
        case .tiny, .bird, .ocean, .land: creature(tint)
        case .air: aircraft(tint)
        case .foot, .marine: expedition(tint)
        case .road: driver(tint)
        default: assertionFailure("Unsupported cockpit group")
        }
    }
}

private extension RideCourse {
    func sphereView(_ tint: Int) {
        // The physical control pods sit below a luminous model of the object.
        // Keep this separate from the object's own spin.
        let pods = rig.part([0,-0.135,0.06])
        for side in sides {
            let pod = pods.part([side*0.34,0,0])
            pod.eulerAngles.z = -side * 0.34
            pod.box(.zero,[0.247,0.20,0.25],0x142140,0.046)
            pod.box([0,0.1,0.024],[0.185,0.024,0.18],0x445474,0.01)
            for i in 0..<3 {
                pod.box([0,-0.06+Float(i)*0.042,0.13],[0.14,0.012,0.012],i == 0 ? white : tint).glow(1.6)
            }
            pod.bar([0,0.05,0.032],[0,0.206,0.076],0.025,silver)
            grip(pod, [0,0.169,0.068], side, tint)
        }
        if ride.group == .micro {
            speedLights(at: [0,-0.188,0.16])
            switch ride {
            case .photon:
                // Two perpendicular components of the same travelling wave.
                for i in 0..<2 {
                    let wave = controls.part(.zero)
                    wave.eulerAngles.x = Float(i) * .pi/2
                    let points = (-32...32).map { j -> (V,Float,Float) in
                        let x = Float(j)*0.014
                        return ([x,0.109*sin(x*19),0],0.008,0.008)
                    }
                    wave.loft(points,i == 0 ? tint : teal,axis:[0,0,1],steps:8)
                }
                controls.oval(.zero,[0.046,0.046,0.046],white)
            case .water:
                // H–O–H with a 104.5° bond angle.
                let halfAngle: Float = 52.25 * .pi/180
                controls.oval(.zero,[0.125,0.125,0.125],red)
                for s in sides {
                    let end = V(s*sin(halfAngle),-cos(halfAngle),0)*0.224
                    controls.bar(.zero,end,0.026,silver)
                    controls.oval(end,[0.074,0.074,0.074],white)
                }
            case .oxygen:
                for s in sides {
                    controls.oval([s*0.134,0,0],[0.111,0.111,0.111],tint)
                    controls.bar([-0.134,s*0.034,0],[0.134,s*0.034,0],0.016,silver)
                }
            case .proton, .neutron:
                if ride == .proton {
                    rig.bar([-0.048,0,0.21],[0.048,0,0.21],0.009,white)
                    rig.bar([0,-0.048,0.21],[0,0.048,0.21],0.009,white)
                }
                for i in 0..<3 {
                    let angle = Float(i)*2.094
                    controls.oval([0.094*cos(angle),0.094*sin(angle),0.04],[0.097,0.097,0.097],[red,teal,gold][i])
                }
            default:
                controls.oval(.zero,[0.076,0.076,0.076],ride == .atom ? red : tint)
                if ride == .electron { rig.bar([-0.038,0,0.1],[0.038,0,0.1],0.009,white) }
                // The diffuse shell suggests the probability distribution around the nucleus.
                let cloud = controls.oval(.zero,[0.27,0.27,0.27],tint)
                cloud.opacity = 0.16
                cloud.geometry?.firstMaterial?.writesToDepthBuffer = false
                if ride == .atom {
                    let orbit = controls.part(.zero)
                    orbit.eulerAngles = SCNVector3(0.78,0,0.58)
                    orbit.ring(.zero,0.249,0.003,tint)
                    orbit.oval([0.249,0,0],[0.027,0.027,0.027],white)
                }
            }
            controls.glow(0.7)
            for i in 0...2 {
                let disc = rig.part([0,-0.15-Float(i)*0.024,0],SCNTorus(ringRadius: 0.16+CGFloat(i)*0.03, pipeRadius: 0.006),tint)
                disc.glow(1)
            }
            return
        }
        controls.position.y = -0.133
        controls.simdScale = V(repeating: ride == .saturn || ride == .uranus ? 0.57 : 0.79)
        guard ride == .comet else {
            controls.addChildNode(SolarArt.globe(ride.rawValue, radius: 0.38))
            return
        }
        controls.loft([([-0.29,0.06,0],0.073,0.075),([-0.19,0.041,0],0.157,0.158),
                       ([-0.078,0.018,0],0.12,0.132),([0.014,-0.033,0],0.17,0.15),
                       ([0.147,-0.043,0],0.193,0.184),([0.27,0.012,0],0.098,0.13)],
                      0x8e9fac,axis:[0,1,0],power:0.84,steps:11).surface(.rock)
        for i in 0...2 {
            let x = Float(i-1)*0.1
            let tail = controls.loft([([x,0.056,-0.03],0.061,0.069),([x*1.15,0.245,-0.159],0.117,0.1),
                                      ([x*1.94,0.45,-0.39],0.084,0.072),([x*2.4,0.71,-0.77],0.009,0.011)],
                                     i == 0 ? 0xffc995 : tint)
            tail.glow(0.85)
            tail.opacity = 0.17
            tail.geometry?.firstMaterial?.blendMode = .add
            tail.geometry?.firstMaterial?.writesToDepthBuffer = false
        }
    }

    func creature(_ tint: Int) {
        if ride == .cell {
            // The membrane folds inward on both sides. The centre stays closed.
            let disc = controls.loft([([0,0,-0.025],0.041,0.041),([0,0,-0.056],0.132,0.132),
                                      ([0,0,-0.067],0.186,0.186),([0,0,-0.05],0.227,0.227),
                                      ([0,0,0],0.249,0.249),([0,0,0.05],0.227,0.227),
                                      ([0,0,0.067],0.186,0.186),([0,0,0.056],0.132,0.132),
                                      ([0,0,0.025],0.041,0.041)],tint,steps:48)
            disc.eulerAngles = SCNVector3(-0.58,0.24,0.44)
            disc.geometry?.firstMaterial?.roughness.contents = 0.39
            return
        }
        if ride == .pollen {
            let grain = SCNNode()
            grain.oval(.zero,[0.196,0.196,0.196],tint).surface(.rock)
            for i in 0..<38 {
                let h = (Float(i)+0.5)/19 - 1
                let r = sqrt(1-h*h), a = Float(i)*2.39996
                let v = V(r*cos(a),h,r*sin(a))
                let spine = SCNCone(topRadius: 0.006, bottomRadius: 0.032, height: 0.074)
                spine.radialSegmentCount = 7
                grain.part(v*0.218,spine,0xf4b645).simdOrientation = simd_quatf(from:[0,1,0],to:v)
            }
            controls.addChildNode(grain.flattenedClone())
            return
        }
        if ride.group == .land {
            paws(tint)
        } else if ride.group == .tiny {
            insect(tint)
        } else if ride.group == .bird {
            feathers(tint)
        } else {
            flippers(tint)
        }
    }

    func paws(_ tint: Int) {
        let hop = ride == .rabbit || ride == .kangaroo
        let cat = [.cat,.tiger,.cheetah,.lion].contains(ride)
        let fur = ride == .panda ? 0x263444 : tint
        let width: Float = hop ? 0.13 : 0.18
        rig.loft([([0,-0.075,-0.11],0.094,0.074),([0,-0.16,0.026],0.131,0.109),
                  ([0,-0.29,0.113],width,0.163),([0,-0.6,0.225],width*1.36,0.207),
                  ([0,-1.04,0.23],width*2.1,0.241)],tint).surface(.fur,tiles:[4,4])
        for s in sides {
            rig.oval([s*0.055,-0.142,0.025],[0.077,0.064,0.079],ride == .panda ? white : 0xe8c6a4)
            let paw = rig.part([s*0.244,0,0])
            paw.eulerAngles.z = s*0.16
            limbs.append(paw)
            let elbow = V(s*0.047,-0.18,0.11)
            let radius: Float = hop || ride == .deer ? 0.057 : 0.075
            paw.loft([([0,-0.95,0.39],radius*1.45,radius*1.4),([0,-0.43,0.26],radius*1.21,radius*1.25),
                      (elbow,radius,radius),(elbow + V(0,0.048,-0.023),radius*0.82,radius*0.83)],fur)
                .surface(.fur,tiles:[2,3])
            let leg = paw.part(elbow)
            articulated.append((leg,s))
            leg.loft([([0,-0.041,0.02],radius*0.92,radius*0.94),([0,0,0],radius,radius),
                      ([0,0.119,-0.109],radius*0.76,radius*0.71),([0,0,-0.09]-elbow,radius*0.83,radius*0.81)],
                     fur).surface(.fur)
            let toes = leg.part(-elbow)
            toes.eulerAngles.x = 0.6
            if ride == .deer {
                for edge in sides {
                    toes.loft([([edge*0.021,0,-0.064],0.021,0.044),([edge*0.031,0,-0.119],0.03,0.053),
                               ([edge*0.026,-0.012,-0.18],0.021,0.026)],0x443327,power:0.7)
                }
                let fork = V(s*0.441,0.148,0)
                rig.loft([([s*0.624,-0.22,0.22],0.034,0.032),(fork,0.023,0.021),
                          ([s*0.358,0.33,0.014],0.014,0.013),([s*0.351,0.489,0],0.004,0.004)],wood)
                rig.loft([(fork,0.016,0.016),([s*0.327,0.229,0],0.01,0.01),
                          ([s*0.293,0.308,0],0.003,0.003)],wood)
                continue
            }
            toes.oval([0,0,-0.076],[0.091,0.065,0.075],fur).surface(.fur)
            for j in 0..<4 {
                let x = Float(j)*0.043-0.0645
                let z = -0.147+abs(x)*0.35
                toes.oval([x,0,z],[0.025,0.048,0.064],fur).surface(.fur)
                if [.dog,.wolf,.cheetah].contains(ride) {
                    toes.loft([([x,-0.005,z-0.049],0.009,0.016),([x,-0.016,z-0.087],0.003,0.005)],0xdfcda8,steps:8)
                }
            }
            if ride == .tiger || ride == .cheetah {
                for j in 0...3 {
                    let t = Float(j)*0.065
                    paw.oval([s*0.032,-0.22-t,0.214+t*0.58],[ride == .tiger ? 0.064 : 0.022,0.015,0.026],
                             0x3a261d).eulerAngles.z = s*0.28
                }
            }
            if cat {
                for j in 0...2 {
                    rig.bar([s*0.048,-0.141,0.088],[s*0.205,Float(j)*0.036-0.132,0.087],0.002,white)
                }
            }
        }
        rig.oval([0,-0.084,0.051],[cat ? 0.049 : 0.065,0.036,0.044],hop || ride == .cat ? 0xb87069 : dark)
            .surface(.leather)
        if ride == .lion {
            for i in -3...3 {
                let x = Float(i)*0.063
                rig.oval([x,-0.455-abs(x)*0.74,0.263],[0.07,0.162,0.088],0x995330).surface(.fur)
            }
        }
    }

    func insect(_ tint: Int) {
        let bee = ride == .bee, butterfly = ride == .butterfly, ant = ride == .ant
        let r: Float = ride == .dragonfly ? 0.062 : 0.104
        rig.loft([([0,-0.011,-0.056],0.054,0.048),([0,-0.115,0.017],r,r),([0,-0.202,0.056],r*0.61,r*0.66),
                  ([0,-0.342,0.147],r*1.18,r*1.14),([0,-0.55,0.24],r*0.78,r*0.83),
                  ([0,-0.72,0.289],r*0.38,r*0.41)],butterfly ? 0x3b213c : tint)
        if bee {
            for i in 0..<4 {
                let u = Float(i)
                rig.oval([0,-0.247-u*0.078,0.135+u*0.036],[0.109,0.024,0.106],0x281d19).eulerAngles.x = -0.37
            }
        }
        for s in sides {
            let end = V(s*(ant ? 0.216 : 0.148),0.157,0)
            rig.loft([([s*0.034,-0.071,0],0.008,0.008),([s*0.088,0.093,0],0.006,0.006),
                      (end,0.004,0.004)],dark,steps:8)
            rig.oval(end,[0.012,0.021,0.013],dark)
            let wing = rig.part([s*0.074,-0.096,0])
            limbs.append(wing)
            if ant {
                for i in -1...1 {
                    let h = Float(i)*0.157
                    let knee = V(s*(0.264-abs(h)*0.41),h+0.095,0.016)
                    wing.bar([0,h*0.62-0.075,0],knee,0.013,0x572b1e)
                    wing.loft([(knee,0.016,0.016),([s*0.331,h-0.043,-0.021],0.011,0.012),
                               ([s*0.375,h-0.057,-0.049],0.004,0.005)],dark,steps:8)
                }
                continue
            }
            for j in 0...1 {
                let lift: Float = j == 0 ? -0.074 : 0.197
                let length: Float = 0.363 + Float(j)*0.062
                let radius: Float = butterfly ? 0.136 : bee ? 0.082 : 0.044
                let upper = j == 1
                let membrane = wing.loft([(.zero,0.023,0.012),([s*length*0.56,lift*0.74,0],radius,0.018),
                                          ([s*length*0.83,lift,0],radius*0.9,0.013),
                                          ([s*length,lift*(upper ? 1.31 : 0.55),0],radius*0.31,0.006)],
                                         butterfly ? (upper ? 0x773ca2 : tint) : 0xb6e6ec,axis:[0,1,0],power:0.93)
                if !butterfly { membrane.opacity = 0.66 }
                for n in -1...1 {
                    let y = lift+Float(n)*radius*0.49
                    wing.bar([0,0,0.019],[s*length*0.829,y,0.019],0.0024,butterfly ? 0x281638 : 0x699298)
                }
                if butterfly {
                    wing.oval([s*length*0.746,lift,0.02],[0.052,0.062,0.007],0x180d2c)
                    wing.oval([s*length*0.745,lift,0.028],[0.036,0.04,0.005],0x6db4dc)
                    wing.oval([s*length*0.746,lift+0.014,0.032],[0.021,0.026,0.005],0x221634)
                }
            }
        }
    }

    func feathers(_ tint: Int) {
        let duck = ride == .duck, tiny = ride == .hummingbird
        let throat = ride == .eagle ? white : tint
        rig.loft([([0,0.009,-0.094],0.071,0.076),([0,-0.112,0.026],0.142,0.114),
                  ([0,-0.32,0.104],0.182,0.178),([0,-0.774,0.275],0.339,0.255)],throat)
            .surface(.fabric,tiles:[4,4])
        let bill: Float = tiny ? 0.014 : duck ? 0.12 : 0.055
        controls.loft([([0,-0.062,0.012],bill,duck ? 0.038 : bill*0.71),
                       ([0,0.018,-0.11],bill*0.9,duck ? 0.03 : bill*0.65),
                       ([0,tiny ? 0.193 : 0.054,-0.264],bill*(duck ? 0.79 : 0.31),0.014),
                       ([0,tiny ? 0.218 : 0.041,-0.299],bill*(duck ? 0.57 : 0.07),0.006)],
                      ride == .parrot || tiny ? dark : 0xdf8f16)
        for s in sides {
            let wing = rig.part([s*0.08,-0.078,0])
            limbs.append(wing)
            wing.loft([(.zero,0.13,0.069),([s*0.161,0.093,-0.058],0.176,0.059),
                       ([s*0.273,0.117,-0.036],0.111,0.049)],tint,axis:[0,0,1]).surface(.fabric)
            let tip = wing.part([s*0.22,0.093,-0.035])
            articulated.append((tip,s))
            for i in 0..<8 {
                let t = Float(i)/7
                let y = t*0.22-0.057
                let end = V(s*(0.168+0.096*sin(t*2.56)),y,0.16-t*0.372)
                let ink = ride == .parrot ? (i < 3 ? gold : 0x165193) : i < 3 ? tint : ride == .owl ? wood : 0x362e2b
                tip.loft([([0,0,0.07-t*0.14],0.039,0.022),(end*0.64,0.051,0.024),
                          (end*0.93,0.023,0.011),(end,0.005,0.003)],ink,axis:[0,0,1],steps:10)
                    .surface(.fabric)
            }
        }
    }

    func flippers(_ tint: Int) {
        let ray = ride == .ray, broad = ray || ride == .whale
        let width: Float = broad ? 0.292 : ride == .turtle ? 0.196 : 0.128
        rig.loft([([0,0.017,-0.184],width*0.57,0.06),([0,-0.067,-0.045],width,0.097),
                  ([0,-0.269,0.056],width*1.16,0.178),([0,-0.6,0.186],width*1.5,0.2),
                  ([0,-1.05,0.31],width*1.73,0.257)],tint)
        if ride == .dolphin || ride == .penguin {
            controls.loft([([0,-0.042,-0.023],0.082,0.048),([0,0.044,-0.225],0.058,0.036),
                           ([0,0.061,-0.378],ride == .dolphin ? 0.038 : 0.008,0.018)],ride == .penguin ? gold : tint)
        } else if ride == .turtle {
            rig.oval([0,-0.541,0.169],[0.284,0.372,0.218],0x4a733f).surface(.rock)
        }
        for s in sides {
            let fin = rig.part([s*width*0.71,-0.13,0])
            limbs.append(fin)
            if ride == .octopus {
                for j in 0...3 {
                    let d = Float(j)
                    let p = V(s*(0.045+d*0.095),0.26-d*0.075,-0.036)
                    let elbow = V(p.x*0.86,p.y*0.74-0.078,0.058)
                    fin.loft([([0,-0.23,0],0.059,0.05),(elbow,0.033,0.031),
                              (p,0.017,0.015),(p+V(-s*0.04,0.016,-0.016),0.004,0.005)],tint,steps:12)
                    for n in 0...2 {
                        let disk = elbow + (p-elbow)*Float(n)*0.31
                        fin.oval(disk+V(0,0,0.022),[0.014,0.016,0.013],0xfbb8bc)
                    }
                }
                continue
            }
            let y: Float = ride == .turtle || ride == .penguin ? -0.122 : 0.189
            let depth: Float = ray ? 0.154 : ride == .clownfish ? 0.078 : 0.052
            fin.loft([(.zero,0.163,depth),([s*0.13,y*0.44,-0.008],0.163,depth*0.91),
                      ([s*0.296,y*0.9,0.038],0.103,depth*0.52),([s*0.39,y,0.115],0.018,0.013)],
                     tint,axis:[0,0,1])
            if ride == .clownfish {
                rig.oval([0,-0.197,0.024],[0.159,0.041,0.162],white)
                fin.oval([s*0.222,0.129,0],[0.035,0.064,0.149],white).eulerAngles.z = s*0.38
            } else if ray {
                rig.loft([([s*0.139,-0.132,-0.052],0.063,0.053),([s*0.18,0.045,-0.177],0.044,0.043),
                          ([s*0.114,0.104,-0.224],0.017,0.018)],tint)
            } else if ride == .shark || ride == .whale {
                for i in 0..<3 {
                    let x = s*(width*0.56+Float(i)*0.021)
                    rig.bar([x,-0.287,0.179],[x*0.84,-0.141,0.042],0.005,0x344d5b)
                }
            }
        }
    }
}

private extension RideCourse {
    func aircraft(_ tint: Int) {
        if ride == .balloon || ride == .paraglider {
            for s in sides {
                let anchor = V(s*0.284,0.084,0)
                for j in 0...2 {
                    rig.bar(anchor,[s*(0.23+Float(j)*0.14),1.6,0],0.006,j == 0 ? tint : dark)
                }
                rig.ring(anchor,0.029,0.006,silver)
                for edge in sides {
                    rig.bar(anchor,[s*0.281+edge*0.071,-0.05,0],0.009,dark)
                }
                rig.bar([s*0.202,-0.05,0],[s*0.36,-0.05,0],0.023,red)
                grip(rig,[s*0.28,-0.037,0.015],s,tint)
            }
            if ride == .balloon {
                rig.box([0,-0.625,-0.062],[2.4,1.04,0.115],0xc1814a,0.033).surface(.fabric,tiles:[4,2])
                rig.box([0,-0.124,-0.017],[2.4,0.084,0.15],0x63341f,0.04).surface(.leather)
                for i in -2...2 {
                    rig.box([Float(i)*0.23,-0.55,0.018],[0.038,0.88,0.05],wood,0.011)
                }
            }
            return
        }
        if ride == .drone {
            controls.loft([([0,-0.138,-0.23],0.074,0.035),([0,-0.204,-0.083],0.152,0.103),
                           ([0,-0.314,0.169],0.127,0.106),([0,-0.48,0.32],0.086,0.071)],
                          tint,power:0.62).surface(.carbon)
            for s in sides {
                controls.loft([([s*0.04,-0.222,0],0.066,0.045),([s*0.163,-0.129,-0.045],0.053,0.028),
                               ([s*0.346,-0.034,-0.142],0.043,0.024)],dark,axis:[0,0,1],power:0.69)
                    .surface(.carbon)
                let motor = controls.part([s*0.346,-0.017,-0.142])
                motor.bar([0,-0.047,0],[0,0.029,0],0.043,silver)
                motor.bar([0,-0.016,0],[0,0.011,0],0.046,s < 0 ? red : teal)
                let rotor = motor.part([0,0.043,0])
                limbs.append(rotor)
                rotor.oval(.zero,[0.027,0.024,0.027],dark)
                for edge in sides {
                    rotor.loft([(.zero,0.011,0.009),([edge*0.076,0,0.012],0.029,0.007),
                                ([edge*0.174,0,-0.012],0.012,0.004)],tint,axis:[0,0,1])
                }
            }
            controls.ring([0,0.24,0],0.065,0.004,white)
            return
        }
        let propeller = ride == .biplane || ride == .seaplane
        let yoke = propeller || ride == .plane
        rig.box([0,-0.568,0],[3,1.12,0.1],0x263440,0.04).surface(.carbon,tiles:[5,2])
        rig.box([0,-0.023,-0.006],[1.21,0.076,0.174],ride == .biplane ? wood : dark,0.034)
        dial(at: [0,0,0.098], radius: 0.093)
        speedLights(at:[0,-0.128,0.103])
        for s in sides {
            if propeller {
                for y: Float in (ride == .biplane ? [0.016,0.657] : [0.016]) {
                    rig.loft([([0,y,-0.258],0.196,0.042),([s*0.434,y+0.024,-0.256],0.184,0.035),
                              ([s*0.9,y+0.047,-0.231],0.125,0.021)],tint,axis:[0,0,1]).surface(.hull)
                }
                if ride == .biplane {
                    rig.bar([s*0.4,0.019,-0.15],[s*0.4,0.673,-0.15],0.015,dark)
                    rig.bar([s*0.123,0.022,-0.143],[s*0.43,0.673,-0.149],0.003,silver)
                } else {
                    rig.loft([([s*0.33,0.083,-0.91],0.016,0.031),([s*0.329,-0.008,-0.66],0.071,0.081),
                              ([s*0.329,-0.062,-0.153],0.079,0.092)],silver)
                }
            } else {
                let end = V(s*(ride == .heli ? 0.23 : 0.37),1.23,0)
                canopy.loft([([s*0.512,-0.061,0],0.065,0.081),([s*0.47,0.191,0],0.034,0.041),
                             (end,0.038,0.055)],tint,power:0.55).surface(.hull)
                canopy.bar([s*0.452,0.112,0.037],end,0.009,dark)
            }
            let console = rig.part([s*0.294,-0.122,0.105])
            console.eulerAngles.y = -s*0.144
            console.box(.zero,[0.25,0.208,0.076],0x0d1721,0.024).surface(.rubber)
            for i in -1...1 {
                let x = Float(i)*0.069
                console.box([x,0.04,0.038],[0.044,0.053,0.018],0x516275,0.007)
                console.box([x,0.048,0.049],[0.026,0.007,0.005],i == 1 ? tint : teal).glow(0.9)
                console.ring([x,-0.039,0.042],0.019,0.004,silver)
                console.bar([x,-0.039,0.042],[x,-0.024,0.074],0.008,silver)
            }
            if yoke {
                controls.loft([([0,-0.239,0.174],0.026,0.029),([s*0.158,-0.133,0.181],0.024,0.026),
                               ([s*0.212,-0.074,0.184],0.027,0.029)],silver,axis:[0,0,1],power:0.71)
                controls.loft([([s*0.21,-0.094,0.184],0.031,0.032),([s*0.215,0.016,0.186],0.027,0.028),
                               ([s*0.211,0.062,0.177],0.036,0.039)],0x233344,power:0.73).surface(.leather)
                controls.oval([s*0.213,0.065,0.206],[0.017,0.018,0.017],red)
                grip(controls,[s*0.215,-0.014,0.197],s,tint,vertical:true)
            }
        }
        if yoke {
            controls.box([0,-0.229,0.173],[0.152,0.083,0.068],dark,0.026).surface(.carbon)
            controls.bar([0,-0.228,0.15],[0,-0.407,0.06],0.049,silver)
        }
        if propeller {
            let prop = rig.part([0,0.111,-0.466])
            limbs.append(prop)
            prop.oval(.zero,[0.048,0.048,0.078],silver)
            for s in sides {
                prop.loft([(.zero,0.016,0.019),([s*0.188,0.011,0],0.026,0.015),
                           ([s*0.412,-0.006,-0.014],0.013,0.009)],wood,axis:[0,1,0])
            }
        } else if ride == .heli || ride == .glider {
            controls.bar([0,-0.46,0.2],[0,-0.075,0.2],0.033,silver)
            controls.loft([([0,-0.189,0.2],0.043,0.042),([0,-0.074,0.2],0.034,0.044),
                           ([0,0.003,0.181],0.047,0.049)],dark,power:0.74).surface(.leather)
            controls.oval([0,0.005,0.222],[0.017,0.016,0.013],red)
            grip(controls,[0,-0.074,0.221],1,tint,vertical:true)
        }
    }

    func expedition(_ tint: Int) {
        if ride.group == .foot {
            for s in sides {
                let arm = rig.part([s*0.32,0,0])
                limbs.append(arm)
                grip(arm, .zero, s, tint, open: true, swinging: true)
                if ride == .skydive { rig.bar([s*0.27,-0.04,0],[s*0.47,1.58,0],0.012,dark) }
            }
            if ride == .dive {
                rig.ring([0,0.27,0],0.606,0.089,dark)
                rig.oval([0,-0.24,0],[0.126,0.11,0.14],dark)
                dial(at: [0,-0.195,0.13], radius: 0.069)
            }
        } else if ride == .sub {
            rig.ring([0,0.24,0],0.59,0.145,dark)
            rig.ring([0,0.24,0],0.48,0.026,tint)
            rig.box([0,-0.43,0],[2,0.62,0.09],tint)
            dial(at: [0,-0.123,0.09], radius: 0.1)
            controls.ring([0,-0.18,0.19],0.19,0.023,red)
            for i in 0..<16 {
                let a = Float(i)*Float.pi/8
                rig.oval([0.536*cos(a),0.24+0.536*sin(a),0.144],[0.015,0.015,0.012],silver)
            }
            for s in sides { grip(controls,[s*0.18,-0.12,0.21],s,tint,vertical:true) }
            controls.bar([-0.19,-0.18,0.19],[0.19,-0.18,0.19],0.014,dark)
            controls.oval([0,-0.18,0.19],[0.04,0.04,0.038],silver)
        } else if ride == .speedboat {
            dashboard()
            rig.bar([-0.56,0.28,0],[0.56,0.28,0],0.015,silver)
            for s in sides { rig.bar([s*0.48,0,0],[s*0.42,0.28,0],0.022,tint) }
        } else {
            let bow = V(0,0.16,-0.77)
            for s in sides {
                let rail = rig.loft([(bow,0.022,0.051),([s*0.21,0.025,-0.471],0.054,0.092),
                                     ([s*0.339,-0.128,-0.138],0.075,0.12),
                                     ([s*0.462,-0.385,0.362],0.084,0.153)],tint,power:0.72)
                rail.surface(ride == .canoe ? .wood : .hull,tiles:[1,3])
                rig.bar([s*0.195,0.089,-0.472],bow,0.013,ride == .canoe ? wood : silver)
                if ride == .sail {
                    rig.bar([s*0.3,-0.09,0],[0,1.22,-0.7],0.009,wood)
                } else {
                    let paddle = rig.part([s*0.24,0,0])
                    limbs.append(paddle)
                    paddle.bar([-s*0.11,0.11,0],[s*0.21,-0.18,-0.11],0.019,wood)
                    paddle.loft([([s*0.175,-0.15,-0.091],0.024,0.02),([s*0.217,-0.207,-0.124],0.058,0.018),
                                 ([s*0.31,-0.306,-0.169],0.062,0.018),([s*0.335,-0.337,-0.188],0.049,0.013)],
                                ride == .canoe ? wood : gold,power:0.64).surface(ride == .canoe ? .wood : .carbon)
                    grip(paddle,.zero,s,tint)
                }
            }
            rig.loft([(bow,0.024,0.043),([0,-0.012,-0.461],0.217,0.085),([0,-0.243,0],0.368,0.134),
                      ([0,-0.652,0.418],0.544,0.2)],tint).surface(ride == .canoe ? .wood : .hull)
            rig.oval([0,-0.219,0.021],[0.244,0.088,0.388],dark)
            if ride == .sail {
                rig.bar(bow,[0,1.84,-0.77],0.027,wood)
                rig.loft([([0.324,0.283,-0.788],0.307,0.022),([0.281,0.471,-0.889],0.264,0.048),
                          ([0.141,1.136,-0.87],0.125,0.03),([0.032,1.709,-0.782],0.017,0.009)],
                         white,power:0.63).surface(.fabric,tiles:[2,3])
                controls.ring([0,-0.12,0.19],0.19,0.024,wood)
                for i in 0..<6 {
                    let a = Float(i)*Float.pi/3
                    controls.bar([0,-0.12,0.19],[0.209*cos(a),-0.12+0.209*sin(a),0.19],0.011,wood)
                }
                controls.oval([0,-0.12,0.19],[0.041,0.041,0.035],gold)
                for s in sides { grip(controls,[s*0.18,-0.06,0.21],s,teal,vertical:true) }
            }
        }
    }

    func driver(_ tint: Int) {
        if ride == .scooter {
            controls.bar([0,-0.7,0.42],[0,0,0],0.032,tint)
            controls.bar([-0.39,0,0],[0.39,0,0],0.021,silver)
            for s in sides {
                controls.bar([s*0.23,0,0],[s*0.42,0,0],0.038,dark)
                grip(controls,[s*0.32,0,0.019],s,tint)
            }
            return
        }
        dashboard()
        for s in sides {
            switch ride {
            case .tractor:
                if s > 0 { rig.bar([0.23,0,-0.25],[0.23,0.59,-0.25],0.029,dark) }
            case .bus, .semi:
                rig.box([s*0.398,0.31,0],[0.125,0.28,0.03],tint,0.015)
                rig.box([s*0.398,0.31,0.025],[0.103,0.25,0.016],silver)
                if ride == .bus { rig.bar([s*0.31,0,0],[s*0.31,0.84,0],0.018,gold) }
            case .ambulance:
                rig.box([s*0.26,0.092,0],[0.21,0.085,0.08],s > 0 ? red : 0x427bee,0.015)
            case .pickup, .suv:
                if ride == .pickup {
                    rig.bar([s*0.32,0.13,-0.25],[s*0.32,0.29,-0.56],0.019,silver)
                }
                rig.box([s*0.28,0.056,0],[0.188,0.104,0.06],tint,0.022)
                for j in 0...3 { rig.box([s*0.28,0.028+Float(j)*0.018,0.039],[0.149,0.009,0.026],dark) }
            default: break
            }
        }
    }
}

private extension SCNNode {
    @discardableResult
    func surface(_ kind: SceneSurface, tiles: SIMD2<Float> = [1,1]) -> SCNNode {
        if let material = geometry?.firstMaterial { SceneSurface.apply(material, kind, tiles: tiles) }
        return self
    }

    /// Sweep elliptical sections along the part. Each section gives a centre and two
    /// radii. A power below one squares off the shoulders of panels and control grips.
    @discardableResult
    func loft(_ sections: [(centre: V, width: Float, depth: Float)], _ tint: Int,
              axis: V = [1,0,0], power: Float = 1, steps: Int = 16) -> SCNNode {
        guard let first = sections.first, let last = sections.last, steps >= 3,
              simd_distance_squared(first.centre, last.centre) > 1e-12 else { return part(.zero) }
        let span = simd_normalize(last.centre - first.centre)
        let fallback = abs(span.y) < 0.99 ? V(0,1,0) : V(0,0,1)
        let up = simd_normalize(simd_cross(span, abs(simd_dot(axis, span)) < 0.999 ? axis : fallback))
        let across = simd_cross(up, span)
        func profile(_ value: Float) -> Float {
            abs(value) < 0.00001 ? 0 : copysignf(powf(abs(value), power), value)
        }
        let circle = (0...steps).map { i -> SIMD2<Float> in
            let a = 2 * Float.pi * Float(i % steps) / Float(steps)
            return [profile(cos(a)), profile(sin(a))]
        }
        let stride = steps + 1
        var positions = [V](), normals = [SCNVector3](), uv = [CGPoint](), indices = [Int32]()
        let rows = [(first.centre, Float.zero, Float.zero)] + sections +
            [(last.centre, Float.zero, Float.zero)]
        var distances = [Float.zero]
        for i in 1..<rows.count {
            let (a,x,y) = rows[i-1], (b,w,d) = rows[i]
            let delta = simd_length(V(simd_distance(a,b),w-x,d-y))
            distances.append(distances[i-1] + delta)
        }
        guard let length = distances.last, length > 0 else { return part(.zero) }
        for (i, (centre,w,d)) in rows.enumerated() {
            for (j, p) in circle.enumerated() {
                positions.append(centre + across * (p.x * w) + up * (p.y * d))
                uv.append(CGPoint(x: CGFloat(j) / CGFloat(steps), y: CGFloat(distances[i] / length)))
            }
        }
        for i in rows.indices {
            for j in 0...steps {
                let k = i * stride + j
                if i == 0 || i == rows.count - 1 {
                    normals.append(SCNVector3(i == 0 ? -span : span))
                } else {
                    let row = i * stride
                    let around = positions[row + (j+1)%steps] - positions[row + (j+steps-1)%steps]
                    let along = positions[k+stride] - positions[k-stride]
                    normals.append(SCNVector3(simd_normalize(simd_cross(around, along))))
                }
                guard i+1 < rows.count, j < steps else { continue }
                let a = Int32(k), b = Int32(k+stride)
                if i > 0 { indices.append(contentsOf: [a,a+1,b]) }
                if i+2 < rows.count { indices.append(contentsOf: [b,a+1,b+1]) }
            }
        }
        let sources: [SCNGeometrySource] = [
            .init(vertices: positions.map { SCNVector3($0) }), .init(normals: normals), .init(textureCoordinates: uv)
        ]
        let mesh = SCNGeometry(sources: sources, elements: [.init(indices: indices, primitiveType: .triangles)])
        mesh.materials = [SCNMaterial()]
        return part(.zero, mesh, tint)
    }
}
