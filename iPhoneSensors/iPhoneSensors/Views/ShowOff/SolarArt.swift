import SceneKit
import UIKit

enum SolarArt {
    static func scene() -> SCNScene {
        let scene = SCNScene()
        let root = scene.rootNode
        scene.background.contents = UIColor(red: 0.011, green: 0.023, blue: 0.064, alpha: 1)
        var seed: UInt64 = 3941
        func random() -> Float {
            seed = seed &* 6364136223846793005 &+ 1
            return Float(seed >> 40) / 16777216
        }
        for layer in 0..<3 {
            var vertices = [SCNVector3]()
            for _ in 0..<(1800 - layer * 700) {
                let a = random() * 2 * .pi
                let y = random() * 2 - 1
                let r = sqrt(1 - y*y)
                vertices.append(SCNVector3(300*r*cos(a), 300*y, 300*r*sin(a)))
            }
            let element = SCNGeometryElement(indices: vertices.indices.map { UInt32($0) }, primitiveType: .point)
            element.pointSize = 1
            element.minimumPointScreenSpaceRadius = CGFloat(layer + 1) * 0.48
            element.maximumPointScreenSpaceRadius = element.minimumPointScreenSpaceRadius
            let stars = SCNGeometry(sources: [SCNGeometrySource(vertices: vertices)], elements: [element])
            part(root, stars, .zero, [0x8395b8,0xffebcf,0xb1dcff][layer], glow: true)
        }
        for body in SolarBody.system {
            let sphere = SCNSphere(radius: CGFloat(body.radius))
            sphere.segmentCount = 64
            let planet = part(root, sphere, body.position, body.colors[0], glow: body.name == "Sun")
            let material = sphere.firstMaterial
            Task { @MainActor [weak material] in
                let map = await textures.value[body.id]
                material?.diffuse.contents = map
            }
            sphere.firstMaterial?.specular.contents = UIColor.black
            if body.name == "Saturn" {
                for (inner, outer, tone) in [(1.27,1.54,0x8e785d), (1.55,1.91,0xe7cda4), (1.98,2.21,0xbfa885)] {
                    let ring = SCNTube(innerRadius: CGFloat(body.radius) * inner, outerRadius: CGFloat(body.radius) * outer, height: 0.02)
                    ring.radialSegmentCount = 100
                    part(planet, ring, .zero, UInt32(tone)).eulerAngles = SCNVector3(0.34, 0, -0.35)
                }
            }
        }
        for (type, intensity, position) in [(SCNLight.LightType.ambient, 360, SIMD3<Float>.zero),
                                             (.omni, 1600, SolarBody.system[0].position),
                                             (.directional, 520, .zero)] {
            let lamp = SCNNode()
            let light = SCNLight()
            light.type = type
            light.intensity = CGFloat(intensity)
            light.color = type == .ambient ? color(0x9abbee) : color(0xfff3d8)
            lamp.light = light
            lamp.simdPosition = position
            lamp.simdEulerAngles = [-0.45, -0.7, 0]
            root.addChildNode(lamp)
        }
        return scene
    }

    private static let textures = Task.detached(priority: .userInitiated) {
        Dictionary(uniqueKeysWithValues: SolarBody.system.map { ($0.id, texture($0)) })
    }

    // Stylized, deterministic equirectangular maps with seams at a full longitude.
    private static func texture(_ planet: SolarBody) -> UIImage {
        let width = 768
        let height = 384
        var pixels = [UInt32](repeating: 0, count: width * height)
        let palette = planet.colors
        let earth = planet.name == "Earth"
        let bands = ["Jupiter", "Saturn", "Uranus", "Neptune"].contains(planet.name)
        for y in 0..<384 {
            let lat = (Double(y) - 192) * .pi / 384
            for x in 0..<768 {
                let lon = Double(x) * .pi / 384
                let ripple = sin(7*lon + 12*lat) * 0.24 + cos(13*lon - 21*lat) * 0.16
                let noise = sin(3*lon + sin(6*lat)) + cos(5*lon + 7*lat) + ripple
                var tone = palette[noise > 0.75 ? 2 : noise > 0 ? 1 : 0]
                if earth {
                    if abs(lat) > 1.3 + 0.08 * ripple { tone = 0xffffff }
                    else if noise > 0.52 { tone = noise > 1.5 ? 0xaeb473 : palette[2] }
                    if sin(28*lat + 2*noise) + ripple > 1.11 { tone = 0xe0eaf5 }
                } else if bands {
                    let v = sin(27 * lat + ripple) + 0.52 * sin(55 * lat + ripple)
                    tone = palette[v > 0.5 ? 1 : v < -0.6 ? 0 : 2]
                }
                pixels[y * width + x] = (tone << 8 | 0xff).bigEndian
            }
        }
        let bytes = pixels.withUnsafeBytes { Data($0) }
        guard let provider = CGDataProvider(data: bytes as CFData),
              let image = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
                                  bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                                  provider: provider, decode: nil, shouldInterpolate: true,
                                  intent: .defaultIntent) else { return UIImage() }
        return UIImage(cgImage: image)
    }

    static func explorer() -> SCNNode {
        let suit = SCNNode()
        let white: UInt32 = 0xe6eef9
        let navy: UInt32 = 0x202d48
        let orange: UInt32 = 0xff7838
        let blue: UInt32 = 0x5ee6ff
        func shell(_ parent: SCNNode, _ size: SIMD3<Float>, _ pos: SIMD3<Float>, _ shade: UInt32) -> SCNNode {
            let shape = SCNBox(width: CGFloat(size.x), height: CGFloat(size.y), length: CGFloat(size.z),
                               chamferRadius: CGFloat(min(size.x, size.y, size.z)) * 0.26)
            return part(parent, shape, pos, shade)
        }
        func oval(_ parent: SCNNode, _ radii: SIMD3<Float>, _ pos: SIMD3<Float>, _ shade: UInt32) {
            let sphere = SCNSphere(radius: 1)
            sphere.segmentCount = 28
            part(parent, sphere, pos, shade).simdScale = radii
        }
        _ = shell(suit, [0.255,0.30,0.18], [0,0,0], white)
        _ = shell(suit, [0.27,0.05,0.19], [0,-0.11,0], navy)
        _ = shell(suit, [0.16,0.10,0.055], [0,0.032,-0.09], navy)
        _ = shell(suit, [0.11,0.025,0.012], [0,0.04,-0.12], blue)
        _ = shell(suit, [0.245,0.29,0.13], [0,0.025,0.13], navy)
        _ = shell(suit, [0.20,0.22,0.06], [0,0.04,0.19], white)
        _ = shell(suit, [0.15,0.045,0.015], [0,0.07,0.226], orange)
        for i in 0..<3 {
            _ = shell(suit, [0.11,0.009,0.016], [0,0.015 - Float(i)*0.022,0.22], navy)
        }
        oval(suit, [0.137,0.139,0.137], [0,0.253,0], white)
        oval(suit, [0.129,0.106,0.099], [0,0.25,-0.062], navy)
        oval(suit, [0.12,0.096,0.095], [0,0.25,-0.074], 0xe89630)
        oval(suit, [0.056,0.012,0.012], [-0.025,0.302,-0.149], 0xffedc5)
        part(suit, SCNCylinder(radius: 0.115, height: 0.04), [0,0.14,0], navy)
        let jets = SCNNode()
        jets.name = "jets"
        suit.addChildNode(jets)
        for side: Float in [-1, 1] {
            oval(suit, [0.028,0.066,0.061], [side*0.129,0.248,0], orange)
            let arm = SCNNode()
            arm.name = "arm"
            arm.simdPosition = [side*0.149,0.08,0]
            arm.simdEulerAngles = [0.35,0,side*0.53]
            suit.addChildNode(arm)
            oval(arm, [0.06,0.115,0.066], [0,-0.04,0], white)
            oval(arm, [0.055,0.036,0.051], [0,-0.13,0], navy)
            oval(arm, [0.051,0.078,0.055], [0,-0.19,-0.02], white)
            oval(arm, [0.05,0.023,0.05], [0,-0.239,-0.03], orange)
            oval(arm, [0.048,0.054,0.056], [0,-0.28,-0.048], navy)
            let leg = SCNNode()
            leg.simdPosition = [side*0.067,-0.11,0]
            leg.simdEulerAngles = [-0.2+side*0.13,0,side*0.17]
            suit.addChildNode(leg)
            oval(leg, [0.065,0.114,0.073], [0,-0.09,0], white)
            oval(leg, [0.058,0.044,0.063], [0,-0.18,0], navy)
            oval(leg, [0.06,0.10,0.063], [0,-0.254,0.024], white)
            _ = shell(leg, [0.109,0.093,0.155], [0,-0.34,0.014], navy)
            part(suit, SCNCylinder(radius: 0.021, height: 0.245), [side*0.117,0.023,0.15], orange)
            let plume = SCNCone(topRadius: 0.028, bottomRadius: 0.001, height: 0.21)
            part(jets, plume, [side*0.099,-0.11,0.28], blue, glow: true).eulerAngles.x = -.pi/2
        }
        return suit
    }

    private static func color(_ hex: UInt32) -> UIColor {
        UIColor(red: CGFloat(hex >> 16) / 255, green: CGFloat((hex >> 8) & 255) / 255,
                blue: CGFloat(hex & 255) / 255, alpha: 1)
    }

    @discardableResult
    private static func part(_ parent: SCNNode, _ geometry: SCNGeometry, _ position: SIMD3<Float>,
                             _ shade: UInt32, glow: Bool = false) -> SCNNode {
        let material = SCNMaterial()
        material.diffuse.contents = color(shade)
        material.lightingModel = glow ? .constant : .lambert
        geometry.materials = [material]
        let node = SCNNode(geometry: geometry)
        node.simdPosition = position
        parent.addChildNode(node)
        return node
    }
}
