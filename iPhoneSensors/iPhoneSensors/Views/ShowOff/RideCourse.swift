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

    /// Soft value noise that breaks up large flat surfaces. Tiles seamlessly.
    static let grain: UIImage = {
        let size = 128
        var seed: UInt64 = 77
        func random() -> Float {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            return Float(seed >> 40) / 16777216
        }
        let cells = 16
        let lattice = (0..<cells * cells).map { _ in random() }
        // RGBA, because single-channel sRGB is not a renderable format everywhere.
        var pixels = [UInt8](repeating: 255, count: size * size * 4)
        for y in 0..<size {
            for x in 0..<size {
                var value: Float = 0
                for (octave, weight) in [(1, Float(0.6)), (2, 0.4)] {
                    let fx = Float(x * octave) * Float(cells) / Float(size)
                    let fy = Float(y * octave) * Float(cells) / Float(size)
                    let x0 = Int(fx) % cells, y0 = Int(fy) % cells
                    let x1 = (x0 + 1) % cells, y1 = (y0 + 1) % cells
                    let tx = fx - floor(fx), ty = fy - floor(fy)
                    let sx = tx * tx * (3 - 2 * tx), sy = ty * ty * (3 - 2 * ty)
                    let top = lattice[y0 * cells + x0] * (1 - sx) + lattice[y0 * cells + x1] * sx
                    let bottom = lattice[y1 * cells + x0] * (1 - sx) + lattice[y1 * cells + x1] * sx
                    value += (top * (1 - sy) + bottom * sy) * weight
                }
                let shade = UInt8(min(255, 196 + value * 59))
                for channel in 0..<3 { pixels[(y * size + x) * 4 + channel] = shade }
            }
        }
        guard let provider = CGDataProvider(data: Data(pixels) as CFData),
              let image = CGImage(width: size, height: size, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: size * 4,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                                  provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
        else { return UIImage() }
        return UIImage(cgImage: image)
    }()

    static func texture(_ node: SCNNode, metres: Float, size: SIMD2<Float>, roughness: CGFloat? = nil) {
        guard let material = node.geometry?.firstMaterial else { return }
        material.multiply.contents = grain
        material.multiply.wrapS = .repeat
        material.multiply.wrapT = .repeat
        material.multiply.mipFilter = .linear
        material.multiply.contentsTransform = SCNMatrix4MakeScale(size.x / metres, size.y / metres, 1)
        if let roughness { material.roughness.contents = roughness }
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
        let landmarks = (0..<4).map { scenery($0).flattenedClone() }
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
        controls.eulerAngles.z = -p.turn * (ride.group == .road ? 0.63 : 0.42)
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
                body.isGeodesic = true
                body.segmentCount = 7
                let rock = detail.part([r*cos(a),1.6+r*sin(a),Float(j)-4],body,[0x68628b,0xb48a7c,0x8599ad][j%3])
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
                RideLook.texture(pavement, metres: 2, size: [2.33,12])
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
        let ground = snow ? 0xe9f6ff : water ? 0x168fb9 : 0x67ac75
        if belt {
            tile.box([0,-0.08,0],[1.35,0.16,12],dark)
            for i in -12..<12 { tile.box([0,0,Float(i)*0.5],[1.25,0.01,0.035],silver) }
            return tile
        }
        let floor = tile.box([0,-0.48,0],[140,0.55,12],ground)
        RideLook.texture(floor, metres: water ? 5 : 2.2, size: [140,12], roughness: water ? 0.1 : snow ? 0.5 : 0.9)
        if stairs {
            for i in -15..<15 {
                let step = tile.box([0,-0.14,Float(i)*0.4+0.2],[2.6,0.28,0.44],i.isMultiple(of: 2) ? 0x94adbd : white)
                step.eulerAngles.x = -atan(ride.grade)
            }
        } else {
            let surface = water ? 0x2bbbd7 : snow ? 0xc7e9ff : urban ? 0x425369 : 0xd7ad79
            let track = tile.box([0,-0.12,0],[ride.lane*2+2,0.24,12],surface)
            RideLook.texture(track, metres: water ? 3 : 1.4, size: [ride.lane*2+2,12],
                             roughness: water ? 0.18 : snow ? 0.59 : urban ? 0.62 : 0.88)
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
                if water { tile.box([s*Float(i+3)*1.1,0.002,z],[0.85,0.01,0.065],0x94effb) }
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
                    tile.box([s*x,h/2-0.25,z],[6,h,5.98],i == 0 ? 0x54708b : 0x917485)
                    for j in 0..<Int(h/2) {
                        tile.box([s*(x-3),Float(j*2+1),z],[0.03,1,4.7],j == 1 ? 0xffde95 : 0x92c9e3)
                    }
                }
            } else {
                if water && ride.group == .marine {
                    tile.oval([s*7,0,2],[0.32,0.55,0.32],red)
                    tile.box([s*16,-0.15,0],[15,0.4,12],0x70ae72)
                }
                for i in 0...2 {
                    let x = s * ((water ? 10 : 5) + Float(i*i))
                    let z = Float(i*4-4)*s
                    tile.bar([x,-0.3,z],[x,1.5,z],0.19,wood)
                    let cone = SCNCone(topRadius: 0, bottomRadius: 1.5, height: CGFloat(3+i))
                    cone.radialSegmentCount = 8
                    tile.part([x,2.4,z],cone,snow ? white : i == 0 ? 0x32806b : 0x1a655a)
                }
            }
        }
        return tile
    }

    /// A hand is attached to a grip, never to the camera. Rotate the forearm
    /// about the wrist so the palm remains planted even at full steering lock.
    private static func glove(on mount: SCNNode, at point: V, side s: Float, trim: Int, open: Bool = false) -> SCNNode {
        let hand = mount.part(point)
        hand.name = s < 0 ? "left-hand" : "right-hand"
        let forearm = hand.part(.zero)
        let elbow = V(s*0.19, -0.43, 0.39)
        let sleeve = SCNNode()
        let cuff = elbow * 0.21
        let fabric = 0x213559
        sleeve.bar(cuff, elbow, 0.071, fabric)
        sleeve.oval(elbow, [0.088,0.094,0.09], fabric)
        sleeve.bar(elbow * 0.09, cuff, 0.062, dark)
        sleeve.bar(elbow * 0.18, elbow * 0.21, 0.067, trim)
        sleeve.bar(elbow * 0.24, elbow * 0.28, 0.074, white)
        sleeve.bar(elbow * 0.34, elbow * 0.39, 0.074, trim)
        let watch = sleeve.part(elbow * 0.16 + V(-s*0.026,0.034,0.046))
        watch.eulerAngles.y = -s * 0.42
        watch.box(.zero,[0.066,0.052,0.02],0x071324,0.009)
        watch.box([0,0,0.012],[0.044,0.01,0.002],teal).glow(1)
        forearm.addChildNode(sleeve.flattenedClone())

        let palm = SCNNode()
        palm.oval([0,0,0.024],[0.064,0.065,0.062],dark)
        palm.oval([s*0.014,0.009,0.057],[0.046,0.046,0.031],trim)
        palm.bar([s*0.032,0.019,0.083],[s*0.002,0.001,0.087],0.006,white)
        let thumb = palm.oval([-s*0.051,0.015,0.041],[0.023,0.046,0.026],white)
        thumb.eulerAngles.z = s*0.54
        for finger in 0..<4 {
            let x = s * (Float(finger) - 1.5) * 0.028
            let reach: Float = [0.119,0.132,0.12,0.098][finger]
            let knuckle = V(x,0.043,0.017)
            let joint = open ? V(x*1.14,reach,0.002) : V(x,0.059,-0.026)
            let tip = open ? V(x*1.31,reach+0.048,-0.017) : V(x,0.009,-0.043)
            palm.oval(knuckle,[0.016,0.019,0.026],white)
            palm.bar(knuckle,joint,0.015,white)
            palm.bar(joint,tip,0.014,dark)
            palm.oval(tip,[0.014,0.014,0.014],dark)
        }
        hand.addChildNode(palm.flattenedClone())
        return forearm
    }

    private func grip(_ parent: SCNNode, _ point: V, _ side: Float, _ trim: Int,
                      open: Bool = false, swinging: Bool = false) {
        let joint = Self.glove(on: parent, at: point, side: side, trim: trim, open: open)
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

    private func dial(at p: V, radius r: Float) {
        let face = rig.part(p)
        face.ring(.zero, CGFloat(r), 0.009, silver)
        face.oval([0,0,-0.008],[r,r,0.012],dark)
        for i in -5...5 {
            let a = Float(i)*0.44
            let v = V(sin(a),cos(a),0)*r
            face.bar(v*0.73,v*0.92,0.003,i > 3 ? red : white)
        }
        face.addChildNode(needle)
        needle.bar([0,0,0.01],[0,r*0.72,0.01],0.005,red)
    }

    private func cockpit() {
        if let profile = ride.profile { buildProfile(profile); return }
        switch ride {
        case .horse, .elephant, .piggyback:
            let person = ride == .piggyback
            let big = ride == .elephant
            let coat = person ? skin : big ? 0x788ea1 : wood
            controls.oval([0,-0.14,0],[person ? 0.43 : 0.23,0.24,0.32],person ? 0x17648d : coat)
            controls.oval([0,0.07,-0.16],big ? [0.29,0.24,0.26] : [0.16,0.2,0.18],coat)
            if person {
                controls.oval([0,0.13,-0.13],[0.175,0.165,0.185],0x3c2526)
                controls.oval([0,0.21,-0.16],[0.19,0.13,0.2],red)
                controls.box([0,0.147,0.012],[0.167,0.031,0.036],dark,0.011)
                for side in sides {
                    controls.bar([side*0.17,-0.02,0.2],[side*0.125,-0.34,0.38],0.035,0x09243e)
                }
                controls.box([0,-0.03,0.12],[0.42,0.06,0.09],gold,0.028)
            } else if big {
                controls.bar([0,0.12,-0.38],[0,0.39,-0.63],0.06,coat)
                controls.oval([0,0.39,-0.63],[0.075,0.06,0.07],coat)
            } else {
                for i in 0..<9 {
                    controls.oval([0,Float(i)*0.034-0.07,0.23-Float(i)*0.028],[0.06,0.098,0.065],0x3d2020)
                }
            }
            for s in sides {
                let ear = controls.oval([s*(big ? 0.295 : 0.15),person ? 0.07 : 0.23,-0.16],
                                        big ? [0.19,0.21,0.06] : [0.04,person ? 0.05 : 0.11,0.04],coat)
                ear.eulerAngles.z = -s*0.38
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
                rig.box([s*0.39,-0.08,0],[0.065,0.25,1.1],wood,0.02)
                let pivot = rig.part([s*0.38,0.055,0])
                limbs.append(pivot)
                pivot.bar([-s*0.31,0,0.06],[s*0.59,-0.08,-0.35],0.024,0xf4b75a)
                grip(pivot, [-s*0.24,0,0.04], s, red)
                pivot.box([s*0.6,-0.08,-0.35],[0.23,0.11,0.04],red,0.02)
            }
        case .bicycle, .mountain, .motorcycle, .jetSki, .tuk:
            handlebars()
        case .taxi, .racing, .beetle, .fishing:
            dashboard()
        case .starship: break // Rendered in SolarFlight.
        case .phone:
            controls.simdPosition = [0,-0.03,0.05]
            controls.box(.zero,[0.3,0.62,0.034],dark,0.045)
            let screen = controls.box([0,0,0.018],[0.272,0.59,0.004],0x10324f,0.03)
            screen.glow(0.7)
            for i in 0..<4 {
                controls.box([0,0.17-Float(i)*0.085,0.022],[0.2-Float(i%2)*0.06,0.026,0.002],[teal,white,gold,teal][i],0.012).glow(1.2)
            }
            controls.oval([0,0.27,0.02],[0.04,0.012,0.004],0x05090f)
            for s in sides {
                grip(controls, [s*0.174,-0.14,0.025], s, teal)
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
            rig.oval([0,-0.54,0.015],[water ? 0.46 : 0.35,0.43,0.46],paint)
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
                controls.box([s*0.37,0.24,0],[0.16,0.092,0.03],silver,0.014)
            }
        }
    }

    private func dashboard() {
        let vintage = ride == .beetle
        let race = ride == .racing || ride == .kart
        let boat = ride == .fishing || ride == .speedboat
        let paint = ride.profile?.tint ?? (vintage ? teal : race ? red : boat ? white : gold)
        rig.oval([0,-0.105,-0.55],[1.24,0.26,0.51],paint)
        rig.box([0,-0.36,0],[1.8,0.83,0.11],vintage ? teal : dark,0.04)
        dial(at: [0,0.02,0.084], radius: 0.086)
        speedLights(at: [0,-0.084,0.074])
        rig.box([0,-0.041,0.049],[1.4,0.017,0.039],silver,0.007)
        for side in sides {
            let vent = rig.part([side*0.34,-0.027,0.063])
            vent.ring(.zero,0.065,0.008,silver)
            vent.oval(.zero,[0.061,0.061,0.013],0x070f23)
            for i in -2...2 { vent.box([0,Float(i)*0.019,0.015],[0.092,0.005,0.006],0x507591) }
        }
        controls.simdPosition = [0,-0.09,0.18]
        if race {
            controls.box([0,0,0],[0.48,0.12,0.05],dark,0.02)
            for s in sides {
                controls.box([s*0.22,0,0],[0.06,0.24,0.085],dark,0.026)
                for i in 0...2 {
                    controls.oval([s*0.15,Float(i-1)*0.036,0.03],[0.014,0.014,0.009],[red,gold,teal][i])
                }
                rig.box([s*0.49,0.04,-0.14],[0.22,0.25,0.56],red,0.08)
            }
        } else {
            controls.ring(.zero,0.228,0.026,vintage ? white : boat ? wood : dark)
            for s in sides { controls.bar(.zero,[s*0.22,0,0],0.019,silver) }
            controls.bar(.zero,[0,-0.22,0],0.018,silver)
        }
        controls.oval([0,0,0.035],[0.065,0.056,0.032],paint)
        for side in sides {
            controls.bar([0,0.022,0.067],[side*0.026,-0.009,0.067],0.005,white)
            grip(controls, [side*0.22,0.045,0.019], side, vintage ? 0xd27342 : paint)
        }
        if !boat && !race {
            canopy.box([0,1.32,0],[3,0.98,0.12],paint)
            canopy.bar([0,0.68,-0.05],[0,0.86,0],0.016,dark)
            canopy.box([0,0.68,-0.05],[0.33,0.1,0.05],dark,0.024)
            canopy.box([0,0.68,-0.021],[0.301,0.072,0.01],0x708db5,0.005)
            canopy.box([0,0.662,-0.013],[0.298,0.024,0.01],0x3b4c6a,0.005)
        }
        for s in sides {
            if ride == .fishing {
                rig.bar([s*0.34,0,0],[s*0.56,0.72,-0.48],0.012,wood)
                rig.oval([s*0.39,0.16,-0.08],[0.044,0.044,0.03],silver)
            } else if !race && !boat {
                canopy.bar([s*0.52,0,-0.04],[s*0.4,0.88,0],0.04,paint)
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
            controls.box([0,-0.064,0],[ride == .snowboard ? 0.96 : 0.77,0.046,0.33],
                         ride == .snowboard ? teal : gold,0.022)
            controls.eulerAngles.y = 0.37
            controls.eulerAngles.x = 0.48
            for s in sides {
                controls.oval([s*0.38,-0.047,0],[0.12,0.03,0.164],dark)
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
                boot.box([0,-0.054,-0.33],[0.14,0.038,1.12],red,0.017)
                boot.box([0,-0.03,-0.51],[0.05,0.008,0.62],white)
                boot.oval([0,-0.02,-0.87],[0.07,0.043,0.12],gold)
                n.bar([s*0.16,-0.14,-0.48],[s*0.25,0.15,0.12],0.012,dark)
            }
            if slide {
                let ice = ride == .iceSlide
                let knee = V(s*0.046,-0.235,0.26)
                n.bar([0,-0.68,0.57],knee,0.092,ice ? 0x264574 : 0x193c6c)
                n.oval(knee,[0.095,0.107,0.095],ice ? dark : skin)
                n.bar(knee,[0,0,-0.08],0.069,ice ? 0x30416a : skin)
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
            n.bar([0,-0.63,0.49],[0,0.056,0.055],0.062,dark)
            n.bar([0,-0.11,0.177],[0,-0.14,0.196],0.067,teal)
            boot.box([0,-0.034,-0.026],[0.145,0.04,0.296],0x14274a,0.015)
            boot.box([0,0.070,0.084],[0.141,0.085,0.067],red,0.026)
            boot.box([0,0.034,-0.026],[0.135,0.129,0.29],white,0.042)
            for i in 0...2 {
                boot.box([0,0.099,-Float(i)*0.035],[0.116,0.014,0.018],red)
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
        hull.bar([0,0,-0.37],[0,0,0.49],0.13,silver)
        hull.oval([0,0,-0.37],[0.13,0.13,0.29],silver)
        hull.oval([0,0.084,-0.42],[0.091,0.051,0.092],dark)
        hull.bar([0,-0.081,-0.36],[0,-0.081,0.49],0.079,dark)
        let jets = hull.part(.zero)
        jets.name = "jets"
        for s in sides {
            for z: Float in [-0.36,0.32] {
                let scale: Float = z < 0 ? 0.63 : 1
                let fin = hull.box([s*0.155,0,z],[0.21*scale,0.024,0.25*scale],silver,0.012)
                fin.eulerAngles.y = -s*0.39
                fin.eulerAngles.z = s*0.26
            }
            hull.bar([s*0.055,0,0.47],[s*0.055,0,0.54],0.046,dark)
            let plume = jets.oval([s*0.055,0,0.63],[0.032,0.032,0.14],0x54dbff)
            plume.geometry?.firstMaterial?.lightingModel = .constant
            plume.glow(3)
        }
        return hull
    }

    static func starshipPanel() -> SCNNode {
        let deck = SCNNode()
        let yoke = deck.part([0,-0.026,0.21])
        yoke.name = "yoke"
        for side in sides {
            yoke.bar([0,-0.16,0],[side*0.245,-0.095,0],0.027,0x435072)
            yoke.bar([side*0.245,-0.095,0],[side*0.245,0.044,0],0.03,dark)
            _ = glove(on: yoke, at: [side*0.245,0,0.014], side: side, trim: teal)
        }
        let frame = deck.part(.zero)
        frame.name = "canopy"
        deck.box([0,-0.58,0],[3,1.05,0.15],dark)
        deck.box([0,-0.17,0],[3,0.31,0.16],silver,0.04)
        for s in sides {
            frame.bar([s*0.52,-0.2,0],[s*0.39,0.85,0],0.046,silver)
            let display = deck.part([s*0.21,0,0.1])
            display.eulerAngles.y = -s*0.22
            display.box(.zero,[0.395,0.26,0.035],dark,0.015)
            display.ring([0,0,0.021],0.078,0.006,teal)
            display.ring([0,0,0.021],0.044,0.002,silver)
            display.bar([0,-0.044,0.025],[0,0.044,0.025],0.007,white)
            for i in 0...4 {
                display.box([s*0.14,0.07-Float(i)*0.035,0.021],[0.06,0.009,0.009],i == 0 ? gold : teal)
            }
        }
        frame.box([0,1.45,0],[3,1.18,0.12],dark)
        frame.box([0,0.84,0],[3,0.12,0.15],silver)
        deck.enumerateChildNodes { node,_ in node.geometry?.firstMaterial?.lightingModel = .constant }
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
            ring.part([sin(angle) * distance, Float(height) / 2 - 2.5, -cos(angle) * distance], hill, tone)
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
            root.oval([-7,7,-35],[3,3,3],ride == .sun ? 0x297bde : 0xffc764)
            root.oval([8,2,-29],[1.5,1.5,1.5],0xaf8be1)
            root.ring([8,2,-29],2.2,0.07,white)
        } else if ride.submerged {
            tile.box([0,-1.4,0],[80,0.5,12],0x307c90)
            for s in sides {
                for i in 0..<5 {
                    let x = s * Float(5+i%3)
                    let z = Float(i)*2.4-5
                    tile.oval([x,-1,z],[1.5,0.65,1.2],0x276376)
                    let top = V(x+0.32,Float(i)*0.5,z)
                    tile.bar([x,-1,z],top,0.14,i%2 == 0 ? teal : 0xff7676)
                    tile.bar([x,0,z],top+[s*0.43,0.4,0],0.09,0xffaa61)
                    tile.oval([x*0.75,Float(i)+0.5,z],[0.07,0.07,0.07],0x8de7ee)
                }
            }
        } else if ride.airborne {
            tile.box([0,-10,0],[180,0.2,12],0x519dad)
            for s in sides {
                for i in 0...2 {
                    let x = s * Float(8+i*3)
                    let z = Float(i)*4-4
                    tile.oval([x,-1+s,z],[3.4,1.1,1.8],white)
                    tile.oval([x+1,s,z],[1.7,1,1.3],white)
                    tile.part([x,-7,z],SCNCone(topRadius: 0, bottomRadius: 5, height: 9),0x35856e)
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
            if ride == .drone || ride == .biplane || ride == .seaplane {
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
            controls.oval(.zero,[0.105,0.105,0.105],tint)
            switch ride {
            case .photon:
                for i in -16..<16 {
                    let x = Float(i)*0.029
                    let y = x+0.029
                    controls.bar([x,0.1*sin(x*18),0],[y,0.1*sin(y*18),0],0.011,gold)
                }
            case .water, .oxygen:
                for s in sides {
                    let end = V(s*0.19,ride == .water ? -0.11 : 0,0)
                    controls.bar(.zero,end,0.023,silver)
                    controls.oval(end,[0.074,0.074,0.074],ride == .water ? white : tint)
                    if ride == .oxygen { break }
                }
            case .proton, .neutron:
                if ride == .proton {
                    rig.bar([-0.058,0,0.21],[0.058,0,0.21],0.014,white)
                    rig.bar([0,-0.058,0.21],[0,0.058,0.21],0.014,white)
                }
                for i in 0..<3 {
                    let angle = Float(i)*2.094
                    controls.oval([0.11*cos(angle),0.11*sin(angle),0.04],[0.082,0.082,0.082],[red,teal,gold][i])
                }
            default:
                for i in 0..<(ride == .atom ? 1 : ride == .electron ? 2 : 3) {
                    let orbit = controls.part(.zero)
                    orbit.eulerAngles = SCNVector3(0.96,0,Float(i)*1.08)
                    orbit.ring(.zero,0.32,0.008,tint)
                    orbit.oval([0.32,0,0],[0.03,0.03,0.03],white)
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
        controls.simdScale = V(repeating: 0.79)
        let globe = controls.oval(.zero,[0.38,0.38,0.38],tint)
        globe.glow(0.23)
        if ride == .saturn || ride == .uranus {
            let rings = controls.part(.zero)
            rings.eulerAngles.z = ride == .uranus ? 1.37 : 0.32
            for i in 0...4 {
                rings.part(.zero,SCNTorus(ringRadius: 0.46+CGFloat(i)*0.034, pipeRadius: 0.013),i%2 == 0 ? white : tint)
            }
        }
        if [.jupiter,.saturn,.neptune,.venus,.uranus].contains(ride) {
            if ride == .jupiter {
                controls.oval([0.13,-0.1,0.34],[0.088,0.046,0.032],0xc55932)
            }
            let bands = ride == .uranus ? 0 : ride == .venus ? 1 : 3
            for i in -bands...bands {
                let h = Float(i)*0.084
                let radius = CGFloat(sqrt(0.38*0.38-h*h))
                controls.part([0,h,0],SCNTorus(ringRadius: radius, pipeRadius: i%2 == 0 ? 0.017 : 0.009),
                              i%2 == 0 ? white : ride == .neptune ? 0x194297 : wood)
            }
        } else if ride == .sun {
            for i in 0..<32 {
                let a = Float(i)*0.19635
                let ray = V(cos(a),sin(a),0)
                controls.bar(ray*0.36,ray*(i%2 == 0 ? 0.49 : 0.435),0.014,i%2 == 0 ? red : gold)
            }
            controls.ring(.zero,0.39,0.017,0xff692a)
            controls.glow(0.8)
        } else {
            for i in 0..<21 {
                let a = Float(i)*2.4
                let y = Float(i-10)*0.033
                let r = sqrt(0.38*0.38-y*y)
                let point = V(r*cos(a),y,r*sin(a))
                let patch = controls.oval(point,ride == .earth ? [0.115,0.082,0.012] : [0.049,0.049,0.01],
                                          ride == .earth ? 0x63bc65 : ride == .mars ? wood : 0x657586)
                patch.simdOrientation = simd_quatf(from: [0,0,1], to: simd_normalize(point))
            }
            if ride == .comet {
                for i in -3...3 {
                    controls.bar([0,0.18,0],[Float(i)*0.065,0.64,-0.8],0.02,0x7ce8ff)
                }
            }
        }
    }

    func creature(_ tint: Int) {
        if ride == .cell || ride == .pollen {
            controls.oval(.zero,[0.22,0.14,0.14],tint)
            if ride == .cell { controls.ring(.zero,0.21,0.075,red) }
            else {
                for i in 0..<18 {
                    let a = Float(i)*0.349
                    controls.oval([0.22*cos(a),0.145*sin(a),0],[0.04,0.04,0.04],gold)
                }
            }
            return
        }
        if ride.group == .land {
            let hop = ride == .rabbit || ride == .kangaroo
            for s in sides {
                let paw = rig.part([s*0.24,0,0])
                paw.eulerAngles.z = s*0.16
                limbs.append(paw)
                let fur = ride == .panda ? dark : tint
                let elbow = V(s*0.047,-0.18,0.11)
                paw.bar([0,-0.7,0.34],elbow,hop ? 0.061 : 0.085,fur)
                paw.oval(elbow,[0.086,0.1,0.082],fur)
                let leg = paw.part(elbow)
                articulated.append((leg,s))
                leg.bar(.zero, [0,0,-0.09]-elbow,hop ? 0.056 : 0.076,fur)
                let toes = leg.part(-elbow)
                toes.oval([0,0,-0.076],[0.092,0.065,0.075],fur)
                toes.eulerAngles.x = 0.6
                for j in -1...1 {
                    toes.oval([Float(j)*0.058,0,-0.12],[0.034,0.049,0.084],ride == .deer ? dark : tint)
                    if [.lion,.tiger,.wolf,.cheetah].contains(ride) {
                        toes.oval([Float(j)*0.058,-0.014,-0.211],[0.011,0.018,0.034],white)
                    }
                }
                for j in 0...3 {
                    let t = Float(j)*0.06
                    if ride == .tiger || ride == .cheetah {
                        paw.oval([s*0.038,-t-0.07,0.074+t*0.95],[ride == .tiger ? 0.065 : 0.022,0.018,0.028],dark)
                    }
                }
                if ride == .deer {
                    rig.bar([s*0.65,-0.24,0.22],[s*0.46,0.14,0],0.022,wood)
                    rig.bar([s*0.46,0.14,0],[s*0.33,0.51,0],0.018,wood)
                    rig.bar([s*0.404,0.3,0],[s*0.29,0.4,0],0.014,wood)
                } else if ride == .cat || ride == .lion || ride == .tiger {
                    for j in 0...2 {
                        rig.bar([0,-0.17,0],[s*0.24,Float(j)*0.036-0.12,0],0.004,white)
                    }
                }
            }
            rig.oval([0,-0.42,0.09],[hop ? 0.14 : 0.185,0.31,0.27],tint)
            for s in sides {
                rig.oval([s*0.06,-0.18,0.016],[0.08,0.096,0.11],ride == .panda ? white : 0xe8c6a4)
            }
            rig.oval([0,-0.096,0.064],[0.073,0.049,0.052],hop || ride == .cat ? 0xf596a7 : dark)
            if ride == .lion { rig.ring([0,-0.38,0],0.22,0.08,wood) }
            return
        }
        for s in sides {
            let wing = rig.part([s*0.1,0,0])
            limbs.append(wing)
            if ride.group == .bird {
                if ride == .owl {
                    rig.ring([s*0.185,0.25,0],0.19,0.018,wood)
                }
                if ride == .duck {
                    controls.oval([0,-0.04,0],[0.15,0.04,0.15],gold)
                }
                let tip = wing.part([s*0.22,0.055,0.015])
                articulated.append((tip, s))
                let feathers = tip.part([-s*0.22,-0.055,-0.015])
                for i in 0...6 {
                    let k = Float(i)
                    let spread = i < 3 ? wing : feathers
                    let feather = spread.oval([s*(0.12+k*0.044),k*0.023,-0.16+k*0.052],
                                            [0.09,0.04,0.22-k*0.01],i < 4 ? tint : ride == .parrot ? 0x2468bf : dark)
                    feather.eulerAngles.y = -s*0.53
                }
            } else if ride.group == .tiny {
                rig.bar([s*0.055,-0.1,0],[s*0.23,0.18,0],0.009,dark)
                rig.oval([s*0.23,0.18,0],[0.021,0.021,0.021],tint)
                for j in 0...1 {
                    let y = Float(j)*0.18
                    if ride == .ant {
                        wing.bar([0,-0.21,0],[s*0.23,y,0],0.016,wood)
                        wing.bar([s*0.23,y,0],[s*0.34,y-0.16,0],0.014,dark)
                    } else {
                        wing.oval([s*0.21,y,0],[0.22,ride == .dragonfly ? 0.04 : 0.12,0.028],j == 0 ? tint : white)
                        wing.oval([s*0.26,y,0.035],[0.047,0.034,0.008],ride == .butterfly ? 0xb14399 : gold)
                    }
                }
            } else if ride == .octopus {
                for j in 0...3 {
                    let x = Float(j)*0.098
                    wing.bar([0,-0.25,0],[s*x,0.12-x*0.45,0],0.025,tint)
                    wing.oval([s*x,0.12-x*0.45,0],[0.026,0.035,0.026],0xffb3cb)
                }
            } else {
                let fin = wing.oval([s*0.24,0.03,0],[0.24,ride == .ray ? 0.15 : 0.059,0.12],tint)
                fin.eulerAngles.z = s*(ride == .turtle ? -0.45 : 0.42)
                if ride == .clownfish { wing.oval([s*0.27,0.04,0],[0.045,0.092,0.128],white) }
            }
        }
        let beak = ride.group == .bird || ride == .penguin
        let width: Float = ride == .whale || ride == .ray ? 0.31 : 0.16
        rig.oval([0,-0.32,0.12],[width,0.35,0.20],tint)
        for s in sides {
            let base = V(s*0.18, -0.018,0)
            rig.oval(base,[0.125,0.062,0.123],tint).eulerAngles.z = s*0.52
            if ride.group == .ocean {
                rig.oval([s*0.077,-0.122,0.199],[0.04,0.138,0.03],ride == .clownfish ? white : 0x86c7ce)
            }
        }
        if beak {
            let bill: Float = ride == .hummingbird ? 0.024 : ride == .duck ? 0.14 : 0.078
            let cone = SCNCone(topRadius: 0.009, bottomRadius: CGFloat(bill), height: 0.227)
            let node = controls.part([0,0.026,-0.045],cone,ride == .parrot ? dark : 0xf79a27)
            node.eulerAngles.x = -0.88
        } else if ride == .dolphin {
            controls.oval([0,0.017,-0.135],[0.087,0.094,0.275],tint)
        }
        if ride == .shark {
            for i in -3...3 {
                controls.part([Float(i)*0.038,0,0],SCNCone(topRadius: 0, bottomRadius: 0.019, height: 0.058),white)
            }
        }
    }
}

private extension RideCourse {
    func aircraft(_ tint: Int) {
        if ride == .balloon || ride == .paraglider {
            for s in sides {
                for j in 0...2 {
                    rig.bar([s*0.26,-0.18,0],[s*(0.23+Float(j)*0.14),1.6,0],0.009,j == 0 ? tint : dark)
                }
                rig.bar([s*0.19,-0.05,0],[s*0.34,-0.05,0],0.029,red)
                grip(rig,[s*0.28,-0.037,0.015],s,tint)
            }
            if ride == .balloon {
                for i in 0..<13 {
                    rig.box([0,-0.08-Float(i)*0.047,0],[2,0.045,0.08],i%2 == 0 ? tint : wood)
                }
            }
            return
        }
        if ride == .drone {
            for s in sides {
                controls.bar([0,-0.25,0],[s*0.33,0,0],0.032,dark)
                let rotor = controls.part([s*0.33,0,0])
                limbs.append(rotor)
                rotor.oval(.zero,[0.16,0.023,0.03],tint)
                rotor.oval(.zero,[0.032,0.032,0.04],teal)
            }
            controls.ring([0,0.24,0],0.065,0.006,white)
            return
        }
        rig.box([0,-0.57,0],[3,1.12,0.1],dark,0.04)
        dial(at: [0,0,0.08], radius: 0.093)
        for s in sides {
            if ride == .biplane || ride == .seaplane {
                rig.box([s*0.44,0.03,-0.23],[0.58,0.06,0.32],tint,0.029)
                if ride == .biplane {
                    rig.bar([s*0.4,0,0],[s*0.4,0.65,0],0.017,dark)
                    rig.box([s*0.47,0.65,0],[0.98,0.066,0.27],tint)
                } else { rig.oval([s*0.29,0,-0.4],[0.072,0.15,0.6],silver) }
            } else {
                canopy.bar([s*0.51,0,0],[s*(ride == .heli ? 0.23 : 0.37),1.23,0],0.037,tint)
            }
            rig.box([s*0.219,-0.04,0.06],[0.154,0.135,0.04],tint,0.018)
            for i in 0..<3 {
                rig.box([s*0.22,Float(i)*0.03-0.066,0.086],[0.12-Float(i)*0.025,0.012,0.01],dark)
            }
            if ride == .plane || ride == .seaplane || ride == .biplane {
                controls.bar([0,-0.2,0.16],[s*0.2,-0.034,0.16],0.027,silver)
                grip(controls, [s*0.20,-0.02,0.17], s, tint)
            }
        }
        if ride == .biplane || ride == .seaplane {
            let prop = rig.part([0,0.105,-0.32])
            limbs.append(prop)
            prop.oval(.zero,[0.4,0.024,0.035],wood)
        } else if ride == .heli || ride == .glider {
            controls.bar([0,-0.46,0.2],[0,-0.075,0.2],0.039,silver)
            controls.oval([0,-0.075,0.2],[0.05,0.056,0.05],tint)
            grip(controls,[0,-0.074,0.23],1,tint)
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
            for s in sides { grip(controls, [s*0.18,-0.12,0.21], s, tint) }
            controls.bar([-0.19,-0.18,0.19],[0.19,-0.18,0.19],0.014,dark)
        } else if ride == .speedboat {
            dashboard()
            rig.bar([-0.56,0.28,0],[0.56,0.28,0],0.015,silver)
            for s in sides { rig.bar([s*0.48,0,0],[s*0.42,0.28,0],0.022,tint) }
        } else {
            let bow = V(0,0.16,-0.77)
            for s in sides {
                rig.bar([s*0.48,-0.42,0.32],bow,0.12,tint)
                if ride == .sail {
                    rig.bar([s*0.3,-0.09,0],[0,1.22,-0.7],0.009,wood)
                } else {
                    let paddle = rig.part([s*0.24,0,0])
                    limbs.append(paddle)
                    paddle.bar([-s*0.11,0.11,0],[s*0.21,-0.18,-0.11],0.019,wood)
                    paddle.oval([s*0.21,-0.18,-0.11],[0.064,0.13,0.026],gold)
                    grip(paddle, .zero, s, tint)
                }
            }
            rig.oval([0,-0.30,-0.3],[0.38,0.145,0.67],tint)
            rig.oval([0,-0.18,-0.1],[0.25,0.084,0.53],dark)
            if ride == .sail {
                rig.bar(bow,[0,1.84,-0.77],0.027,wood)
                rig.box([0.33,0.82,-0.8],[0.6,0.93,0.02],white).eulerAngles.z = 0.18
                controls.ring([0,-0.12,0.19],0.19,0.024,wood)
                for s in sides { grip(controls,[s*0.18,-0.06,0.21],s,teal) }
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
        if ride == .tractor { handlebars() }
        else { dashboard() }
        rig.box([0,0.044,-0.27],[1.42,0.14,0.31],tint,0.035)
        for s in sides {
            switch ride {
            case .tractor, .kart:
                rig.oval([s*0.46,0.08,-0.26],[0.125,ride == .tractor ? 0.28 : 0.145,0.158],dark)
                if ride == .tractor && s > 0 { rig.bar([0.23,0,-0.25],[0.23,0.59,-0.25],0.029,dark) }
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
