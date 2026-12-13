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
        shape?.firstMaterial?.diffuse.contents = color(tint)
        addChildNode(n)
        return n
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

final class RideCourse {
    let scene = SCNScene()
    let camera = SCNNode()
    private let ride: Ride
    private let path = SCNNode()
    private let rig = SCNNode()
    private let canopy = SCNNode()
    private let controls = SCNNode()
    private let needle = SCNNode()
    private var limbs = [SCNNode]()

    init(_ ride: Ride) {
        self.ride = ride
        let sky = color(0xa4dafa)
        scene.background.contents = sky
        scene.fogColor = sky
        scene.fogStartDistance = 26
        scene.fogEndDistance = 94
        let root = scene.rootNode
        for kind in [SCNLight.LightType.directional, .ambient] {
            let lamp = root.part(.zero)
            lamp.light = SCNLight()
            lamp.light?.type = kind
            lamp.light?.intensity = kind == .ambient ? 510 : 850
            lamp.eulerAngles = SCNVector3(-0.9, 0.6, 0)
        }
        root.addChildNode(camera)
        camera.camera = SCNCamera()
        camera.camera?.projectionDirection = .vertical
        camera.camera?.fieldOfView = 65
        camera.camera?.zNear = 0.025
        camera.camera?.zFar = 120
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
        for _ in 0..<10 { path.addChildNode(tile.clone()) }
        camera.addChildNode(rig)
        rig.addChildNode(controls)
        rig.addChildNode(canopy)
        cockpit()
        apply(RidePhysics(), reduce: false)
    }

    func fit(_ size: CGSize) {
        let aspect = Float(size.width / max(1,size.height))
        let baseY: Float = aspect > 1.3 ? -0.12 : -0.21
        // Keep the rider inside the clearance between the lowest camera and the ground.
        let depth: Float = 0.25
        rig.simdScale = V(repeating: min(1.18, aspect * 1.15) * depth)
        rig.simdPosition = [0,baseY,-1] * depth
        canopy.simdScale.y = min(1.42, max(1, 0.65 / max(0.01,aspect)))
    }

    func apply(_ p: RidePhysics, reduce: Bool) {
        let speed = p.speed / ride.topSpeed
        let swing = reduce ? 0 : sin(p.cycle)
        let gait = ride.group == .foot || ride.group == .passenger
        let bob = gait ? abs(swing) : sin(p.distance * 0.75)
        camera.simdPosition = [p.lateral,ride.eyeHeight + (reduce ? 0 : bob * speed * 0.045),0]
        let lookDown: Float = ride == .downstairs ? 0.39 : ride == .upstairs ? 0.11 : gait || ride.group == .sport ? 0.26 : 0.13
        camera.eulerAngles.x = atan(ride.grade) - lookDown
        camera.eulerAngles.z = reduce ? 0 : p.turn * speed * 0.075
        let offset = p.distance.truncatingRemainder(dividingBy: 12)
        for (i, node) in path.childNodes.enumerated() { node.position.z = offset - Float(i)*12 }
        controls.eulerAngles.z = -p.turn * 0.48
        needle.eulerAngles.z = 2.2 - 4.4 * speed
        if ride.group == .passenger { controls.eulerAngles.z = swing * speed * 0.065 }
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

    private func terrain() -> SCNNode {
        let tile = SCNNode()
        let snow = [.ski,.snowboard,.iceSlide,.skating].contains(ride)
        let water = ride.group == .marine || ride == .waterSlide
        let urban = ride.group == .road && ride != .mountain && ride != .bicycle
        let stairs = abs(ride.grade) > 0.4
        let belt = ride == .treadmill
        let ground = snow ? 0xe9f6ff : water ? 0x168fb9 : 0x67ac75
        if belt {
            tile.box([0,-0.08,0],[1.35,0.16,12],dark)
            for i in -12..<12 { tile.box([0,0,Float(i)*0.5],[1.25,0.01,0.035],silver) }
            return tile
        }
        tile.box([0,-0.48,0],[140,0.55,12],ground)
        if stairs {
            for i in -15..<15 {
                let step = tile.box([0,-0.14,Float(i)*0.4+0.2],[2.6,0.28,0.44],i.isMultiple(of: 2) ? 0x94adbd : white)
                step.eulerAngles.x = -atan(ride.grade)
            }
        } else {
            let surface = water ? 0x2bbbd7 : snow ? 0xc7e9ff : urban ? 0x425369 : 0xd7ad79
            tile.box([0,-0.12,0],[ride.lane*2+2,0.24,12],surface)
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
        switch ride {
        case .horse, .elephant, .piggyback:
            let person = ride == .piggyback
            let big = ride == .elephant
            let coat = person ? skin : big ? 0x788ea1 : wood
            controls.oval([0,-0.14,0],[person ? 0.43 : 0.23,0.24,0.32],person ? 0x17648d : coat)
            controls.oval([0,0.07,-0.16],big ? [0.29,0.24,0.26] : [0.16,0.2,0.18],coat)
            if person {
                controls.oval([0,0.13,-0.13],[0.175,0.165,0.185],0x3c2526)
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
                rig.bar([s*0.46,-0.53,0.46],[s*0.25,-0.035,0.14],0.048,0x25426a)
                rig.oval([s*0.25,-0.035,0.14],[0.065,0.042,0.09],skin)
            }
        case .rowboat:
            rig.box([0,-0.28,0.09],[0.8,0.27,1.27],wood)
            rig.box([0,-0.07,-0.54],[0.78,0.26,0.06],0xc58145)
            for s in sides {
                rig.box([s*0.39,-0.08,0],[0.065,0.25,1.1],wood,0.02)
                let pivot = rig.part([s*0.38,0.055,0])
                limbs.append(pivot)
                pivot.bar([-s*0.31,0,0.06],[s*0.59,-0.08,-0.35],0.024,0xf4b75a)
                pivot.oval([-s*0.24,0,0.04],[0.05,0.046,0.064],skin)
                pivot.box([s*0.6,-0.08,-0.35],[0.23,0.11,0.04],red,0.02)
            }
        case .bicycle, .mountain, .motorcycle, .jetSki, .tuk:
            handlebars()
        case .taxi, .racing, .beetle, .fishing:
            dashboard()
        case .starship: break // Rendered in SolarFlight.
        default: sport()
        }
    }

    private func handlebars() {
        let cycle = ride == .bicycle || ride == .mountain
        let paint = ride == .jetSki ? gold : ride == .motorcycle ? red : teal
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
            rig.oval([0,-0.43,0.015],[0.4,0.46,0.46],paint)
            rig.oval([0,-0.23,0.43],[0.068,0.064,0.034],silver)
            rig.ring([0,-0.225,0.448],0.043,0.008,dark)
            dial(at: [0,0.045,0.06], radius: 0.085)
        }
        for s in sides {
            let h: Float = ride == .mountain ? 0 : 0.075
            controls.bar([0,0,0],[s*0.34,h,0.085],0.019,silver)
            controls.bar([s*0.28,h,0.08],[s*0.445,h,0.1],0.036,dark)
            controls.bar([s*0.26,h,0.06],[s*0.43,h+0.052,-0.01],0.01,silver)
            if ride == .motorcycle || ride == .tuk {
                controls.bar([s*0.25,h,0],[s*0.37,0.24,0],0.012,dark)
                controls.box([s*0.37,0.24,0],[0.16,0.092,0.03],silver,0.014)
            }
        }
    }

    private func dashboard() {
        let vintage = ride == .beetle
        let race = ride == .racing
        let boat = ride == .fishing
        let paint = vintage ? teal : race ? red : boat ? white : gold
        rig.oval([0,-0.105,-0.55],[1.24,0.26,0.51],paint)
        rig.box([0,-0.36,0],[1.8,0.83,0.11],vintage ? teal : dark,0.04)
        dial(at: [0,0.02,0.084], radius: 0.086)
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
        if !boat && !race {
            canopy.box([0,1.32,0],[3,0.98,0.12],paint)
            canopy.bar([0,0.68,-0.05],[0,0.86,0],0.016,dark)
            canopy.box([0,0.68,-0.05],[0.33,0.1,0.05],silver,0.024)
        }
        for s in sides {
            if boat {
                rig.bar([s*0.34,0,0],[s*0.56,0.72,-0.48],0.012,wood)
                rig.oval([s*0.39,0.16,-0.08],[0.044,0.044,0.03],silver)
            } else if !race {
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
                n.bar([s*0.12,-0.63,0.49],[0,0,0],0.058,running ? red : 0x1d589d)
                n.oval([0,0.016,-0.035],[0.058,crawl ? 0.03 : 0.072,0.08],skin)
                n.oval([-s*0.04,0.035,-0.04],[0.03,0.035,0.049],skin)
                if crawl {
                    for i in 0..<4 {
                        n.oval([Float(i)*0.027-0.04,0.018,-0.11],[0.014,0.017,0.066],skin)
                    }
                }
                continue
            }
            if ride == .ski {
                n.box([0,-0.054,-0.33],[0.14,0.038,1.12],red,0.017)
                n.oval([0,-0.02,-0.87],[0.07,0.043,0.12],gold)
                n.bar([s*0.16,-0.14,-0.48],[s*0.25,0.15,0.12],0.012,dark)
            }
            if slide {
                n.bar([0,-0.68,0.57],[0,0,-0.08],0.072,ride == .iceSlide ? 0x30416a : skin)
                n.oval([0,0.042,-0.11],[0.075,0.14,0.065],ride == .iceSlide ? dark : skin)
                continue
            }
            n.bar([0,-0.63,0.49],[0,0.056,0.055],0.057,dark)
            n.box([0,0.034,-0.026],[0.135,0.129,0.29],white,0.042)
            for i in 0...2 {
                n.box([0,0.099,-Float(i)*0.035],[0.116,0.014,0.018],red)
            }
            if ride == .skating {
                n.eulerAngles.z = s*0.32
                n.box([0,-0.06,0],[0.018,0.074,0.36],silver)
            } else if ride == .inline || ride == .quad {
                n.eulerAngles.y = -s*0.21
                n.eulerAngles.z = s*0.22
                for i in 0...3 {
                    let z = ride == .inline ? Float(i)*0.08-0.12 : (i < 2 ? -0.085 : 0.085)
                    let x: Float = ride == .inline ? 0 : sides[i%2]*0.063
                    n.bar([x-0.018,-0.058,z],[x+0.018,-0.058,z],0.039,ride == .inline ? gold : teal)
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
        }
        return hull
    }

    static func starshipPanel() -> SCNNode {
        let deck = SCNNode()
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
