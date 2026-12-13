import SceneKit
import UIKit

enum SolarArt {
    static func scene() -> SCNScene {
        let scene = SCNScene()
        let root = scene.rootNode
        scene.background.contents = UIColor(red: 0.011, green: 0.023, blue: 0.064, alpha: 1)
        stars(root, radius: 300)
        dust(root)
        for body in SolarBody.system {
            let sphere = SCNSphere(radius: CGFloat(body.radius))
            sphere.segmentCount = 64
            let sun = body.name == "Sun"
            let planet = part(root, sphere, body.position, body.colors[0], glow: sun)
            planet.name = body.name
            let material = sphere.firstMaterial
            Task { @MainActor [weak material] in
                let map = await textures.value[body.id]
                material?.diffuse.contents = map
                if sun { material?.emission.contents = map }
            }
            sphere.firstMaterial?.specular.contents = UIColor.black
            if sun {
                // Bright enough to bloom, with a corona that always faces the camera.
                material?.emission.contents = color(body.colors[1])
                material?.emission.intensity = 2.4
                let plane = SCNPlane(width: CGFloat(body.radius) * 7, height: CGFloat(body.radius) * 7)
                let corona = part(root, plane, body.position, 0xffffff, glow: true)
                plane.firstMaterial?.diffuse.contents = halo
                plane.firstMaterial?.blendMode = .add
                plane.firstMaterial?.writesToDepthBuffer = false
                corona.constraints = [SCNBillboardConstraint()]
                corona.renderingOrder = -1
            } else if let tint = air[body.name] {
                atmosphere(planet, radius: body.radius, tint: tint)
            }
            if body.name == "Saturn" {
                for (inner, outer, tone) in [(1.27,1.54,0x8e785d), (1.55,1.91,0xe7cda4), (1.98,2.21,0xbfa885)] {
                    let ring = SCNTube(innerRadius: CGFloat(body.radius) * inner, outerRadius: CGFloat(body.radius) * outer, height: 0.02)
                    ring.radialSegmentCount = 100
                    part(planet, ring, .zero, UInt32(tone)).eulerAngles = SCNVector3(0.34, 0, -0.35)
                }
            }
        }
        // One light at the Sun, so every planet has a day side and a night side.
        // A little ambient keeps the night side readable.
        for (type, intensity) in [(SCNLight.LightType.ambient, 95), (.omni, 2100)] {
            let lamp = SCNNode()
            let light = SCNLight()
            light.type = type
            light.intensity = CGFloat(intensity)
            light.color = type == .ambient ? color(0x9abbee) : color(0xfff3d8)
            lamp.light = light
            lamp.simdPosition = SolarBody.system[0].position
            root.addChildNode(lamp)
        }
        return scene
    }

    static func lens() -> SCNCamera {
        let camera = SCNCamera()
        camera.fieldOfView = 64
        camera.zNear = 0.025
        camera.zFar = 550
        camera.wantsHDR = true
        camera.wantsExposureAdaptation = false
        camera.bloomIntensity = 0.95
        camera.bloomThreshold = 0.82
        camera.bloomBlurRadius = 16
        camera.vignettingIntensity = 0.45
        camera.vignettingPower = 0.7
        camera.saturation = 1.1
        return camera
    }

    /// Gas colour seen at the limb of each world that has an atmosphere.
    private static let air: [String: UInt32] = ["Venus": 0xffd9a0, "Earth": 0x58a8ff, "Mars": 0xe08a5c, "Jupiter": 0xf0c9a0,
                                                "Saturn": 0xf3dfaa, "Uranus": 0x9ff0f0, "Neptune": 0x5f8cff]

    /// A larger shell drawn from the inside: brightest at the planet's edge, gone at its own.
    private static func atmosphere(_ planet: SCNNode, radius: Float, tint: UInt32) {
        let shell = SCNSphere(radius: CGFloat(radius) * 1.14)
        shell.segmentCount = 48
        let node = part(planet, shell, .zero, tint, glow: true)
        node.castsShadow = false
        guard let material = shell.firstMaterial else { return }
        material.cullMode = .front
        material.blendMode = .add
        material.writesToDepthBuffer = false
        material.shaderModifiers = [.fragment: """
        float facing = abs(dot(normalize(_surface.view), normalize(_surface.normal)));
        float glow = pow(facing, 2.6) * 1.15;
        _output.color = vec4(_output.color.rgb * glow, glow);
        """]
    }

    private static let halo: UIImage = {
        let size = CGSize(width: 256, height: 256)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            let colors = [UIColor(red: 1, green: 0.86, blue: 0.55, alpha: 0.9), UIColor(red: 1, green: 0.62, blue: 0.2, alpha: 0.2),
                          UIColor(red: 1, green: 0.45, blue: 0.1, alpha: 0)].map(\.cgColor) as CFArray
            guard let fade = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0.27, 0.4, 0.86]) else { return }
            context.cgContext.drawRadialGradient(fade, startCenter: CGPoint(x: 128, y: 128), startRadius: 0,
                                                 endCenter: CGPoint(x: 128, y: 128), endRadius: 128, options: [])
        }
    }()

    /// Faint motes through the whole flight volume. Stars never shift, so these are what show speed.
    private static func dust(_ root: SCNNode) {
        var seed: UInt64 = 811
        func random() -> Float {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            return Float(seed >> 40) / 16777216 * 2 - 1
        }
        var vertices = [SCNVector3]()
        while vertices.count < 2600 {
            let point = SIMD3<Float>(random(), random(), random()) * 112
            if simd_length(point) < 112 { vertices.append(SCNVector3(point)) }
        }
        let element = SCNGeometryElement(indices: vertices.indices.map { UInt32($0) }, primitiveType: .point)
        element.pointSize = 0.05
        element.minimumPointScreenSpaceRadius = 0.4
        element.maximumPointScreenSpaceRadius = 2.2
        let motes = SCNGeometry(sources: [SCNGeometrySource(vertices: vertices)], elements: [element])
        part(root, motes, .zero, 0x7f93b8, glow: true).castsShadow = false
    }

    static func stars(_ root: SCNNode, radius: Float) {
        var seed: UInt64 = 3941
        func random() -> Float {
            seed = seed &* 6364136223846793005 &+ 1
            return Float(seed >> 40) / 16777216
        }
        for layer in 0..<3 {
            var vertices = [SCNVector3]()
            for index in 0..<(1800 - layer * 700) {
                var a = random() * 2 * .pi
                var y = random() * 2 - 1
                // Gather a third of the faint stars into a band, like the Milky Way.
                if layer == 0 && index % 3 == 0 { y *= 0.16; a += y * 1.4 }
                let r = sqrt(1 - y*y)
                vertices.append(SCNVector3(radius*r*cos(a), radius*y, radius*r*sin(a)))
            }
            let element = SCNGeometryElement(indices: vertices.indices.map { UInt32($0) }, primitiveType: .point)
            element.pointSize = 1
            element.minimumPointScreenSpaceRadius = CGFloat(layer + 1) * 0.48
            element.maximumPointScreenSpaceRadius = element.minimumPointScreenSpaceRadius
            let stars = SCNGeometry(sources: [SCNGeometrySource(vertices: vertices)], elements: [element])
            let node = part(root, stars, .zero, [0x8395b8,0xffebcf,0xb1dcff][layer], glow: true)
            node.eulerAngles = SCNVector3(0.5, 0, 0.35)
            node.castsShadow = false
        }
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
            plume.firstMaterial?.emission.contents = color(blue)
            plume.firstMaterial?.emission.intensity = 3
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
