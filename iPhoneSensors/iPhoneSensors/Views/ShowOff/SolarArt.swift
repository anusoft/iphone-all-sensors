import SceneKit
import UIKit

enum SolarArt {
    static func scene() -> SCNScene {
        let scene = SCNScene()
        let root = scene.rootNode
        if let sky = image("MilkyWay") {
            // SceneKit treats a 2:1 background as a panorama, so distant stars have no parallax.
            scene.background.contents = sky
            scene.background.intensity = 0.75
        } else {
            scene.background.contents = color(0x030610)
            stars(root, radius: 300)
        }
        // A cool bounce and a warm highlight for the suit and spacecraft metal.
        scene.lightingEnvironment.contents = RideLook.sky(zenith: 0x0c1228, horizon: 0xe2edff, ground: 0x283858,
                                                           sun: 0xffedd5, clouds: false)
        scene.lightingEnvironment.intensity = 1.55
        dust(root)
        for body in SolarBody.system {
            let planet = globe(body.name, radius: body.radius, inFlight: true)
            planet.simdPosition = body.position
            root.addChildNode(planet)
        }
        for (type, intensity) in [(SCNLight.LightType.ambient, 145), (.omni, 1650)] {
            let lamp = SCNNode()
            let light = SCNLight()
            light.type = type
            light.intensity = CGFloat(intensity)
            light.color = type == .ambient ? color(0xc6dbff) : color(0xfff5e6)
            lamp.light = light
            lamp.simdPosition = SolarBody.system[0].position
            root.addChildNode(lamp)
        }
        return scene
    }

    // Use the best local maps at scene creation, including the first frame of a ride.
    // Solar/Credits.txt records their license and Scripts/SceneTextures/solar.sh rebuilds them.
    private static func image(_ name: String, ext: String = "jpg") -> UIImage? {
        guard let url = SceneAsset.url("Solar/\(name).\(ext)") else { return nil }
        return UIImage(contentsOfFile: url.path)
    }

    private static func map(_ name: String, to property: SCNMaterialProperty) {
        guard let texture = image(name) else { return }
        property.contents = texture
        property.wrapS = .repeat
        property.wrapT = .clamp
        property.mipFilter = .linear
        property.maxAnisotropy = 4
    }

    /// Shared by Solar Flight and the planet rides. The Moon is only in Ride Cockpits.
    static func globe(_ name: String, radius: Float, inFlight: Bool = false) -> SCNNode {
        let body = SolarBody.system.first { $0.name == name }
        let axis = SCNNode()
        axis.name = name
        axis.simdOrientation = simd_quatf(angle: (body?.tilt ?? 6.7) * .pi / 180, axis: [0.8, 0, 0.6])
        let sphere = SCNSphere(radius: CGFloat(radius))
        sphere.segmentCount = inFlight ? 96 : 64
        let surface = part(axis, sphere, .zero, body?.tint ?? 0x9d9da0, glow: name == "Sun")
        surface.name = "surface"
        surface.simdScale.y = body?.polarRatio ?? 1
        guard let material = sphere.firstMaterial else { return axis }
        map(name, to: material.diffuse)
        // In the ride the model faces away from the course's directional light.
        if !inFlight { material.diffuse.intensity = 1.45 }
        if name == "Sun" {
            // Keep surface detail visible under the lens bloom.
            material.diffuse.intensity = 1.65
            let span = CGFloat(radius) * 6
            let plane = SCNPlane(width: span, height: span)
            let corona = part(axis, plane, .zero, 0xffffff, glow: true)
            plane.firstMaterial?.diffuse.contents = halo
            plane.firstMaterial?.blendMode = .add
            plane.firstMaterial?.writesToDepthBuffer = false
            corona.constraints = [SCNBillboardConstraint()]
            corona.renderingOrder = -1
        } else if let tint = air[name] {
            atmosphere(surface, radius: radius, tint: tint)
        }
        switch name {
        case "Earth":
            earth(surface, radius: radius, material: material, inFlight: inFlight)
        case "Jupiter":
            // Start with the Great Red Spot on the visible hemisphere.
            surface.eulerAngles.y = 0.71
        case "Saturn":
            rings(axis, radius: radius, bands: [(1.11, 2.32)], saturn: true, shadow: inFlight ? body?.position : nil)
        case "Uranus":
            // The five prominent narrow rings are widened slightly to stay legible.
            let radii: [Float] = [1.750, 1.786, 1.863, 1.900, 2.006]
            rings(axis, radius: radius, bands: radii.map { ($0 - 0.006, $0 + 0.006) },
                  saturn: false, shadow: inFlight ? body?.position : nil)
        default:
            break
        }
        return axis
    }

    // SceneKit passes surface positions and normals in view space.
    private static let sunlight: String = {
        let p = SolarBody.system[0].position
        return """
        float3 sourcePoint = (scn_frame.viewTransform * float4(\(p.x), \(p.y), \(p.z), 1.0)).xyz;
        float3 toSun = normalize(sourcePoint - _surface.position);
        """
    }()

    private static func earth(_ surface: SCNNode, radius: Float, material: SCNMaterial, inFlight: Bool) {
        material.lightingModel = .blinn
        material.shininess = 0.42
        map("Oceans", to: material.specular)
        material.specular.intensity = 0.38
        map("Terrain", to: material.normal)
        if inFlight {
            map("Lights", to: material.emission)
            material.emission.intensity = 1.6
            material.shaderModifiers = [.surface: sunlight + """

            float twilight = smoothstep(-0.16, 0.05, dot(_surface.geometryNormal, toSun));
            _surface.emission.rgb *= 1.0 - twilight;
            """]
        }

        guard let mask = image("Clouds") else { return }
        let shape = SCNSphere(radius: CGFloat(radius) * 1.006)
        shape.segmentCount = (surface.geometry as? SCNSphere)?.segmentCount ?? 64
        let cloud = part(surface, shape, .zero, 0xffffff)
        cloud.name = "clouds"
        cloud.renderingOrder = 1
        guard let layer = shape.firstMaterial else { return }
        layer.diffuse.contents = mask
        layer.diffuse.mipFilter = .linear
        layer.diffuse.wrapS = .repeat
        layer.transparency = 0.94
        layer.writesToDepthBuffer = false
        layer.shaderModifiers = [.surface: """
        #pragma transparent
        #pragma body
        float cloudCover = smoothstep(0.004, 0.8, _surface.diffuse.r);
        _surface.diffuse = float4(0.9, 0.96, 1.0, 1.0) * cloudCover;
        """]
    }

    /// A flat, two-sided mesh. Across each strip the texture's horizontal axis
    /// measures radius, keeping the Cassini Division concentric at every angle.
    private static func rings(_ axis: SCNNode, radius: Float, bands: [(Float, Float)], saturn: Bool, shadow: SIMD3<Float>?) {
        var positions = [SCNVector3]()
        var normals = [SCNVector3]()
        var uv = [CGPoint]()
        var indices = [UInt16]()
        let segments = 160
        for (inner, outer) in bands {
            for i in 0...segments {
                let a = 2 * Float.pi * Float(i) / Float(segments)
                let index = UInt16(positions.count)
                for (u, r) in [inner, outer].enumerated() {
                    positions.append(SCNVector3(radius * r * cos(a), 0, radius * r * sin(a)))
                    normals.append(SCNVector3(0, 1, 0))
                    uv.append(CGPoint(x: CGFloat(u), y: 0.5))
                }
                if i != segments { indices += [index, index + 2, index + 1, index + 1, index + 2, index + 3] }
            }
        }
        let mesh = SCNGeometry(sources: [SCNGeometrySource(vertices: positions), SCNGeometrySource(normals: normals),
                                         SCNGeometrySource(textureCoordinates: uv)],
                               elements: [SCNGeometryElement(indices: indices, primitiveType: .triangles)])
        let ring = part(axis, mesh, .zero, saturn ? 0xd3b996 : 0xa5b5bc, glow: true)
        ring.name = "rings"
        guard let material = mesh.firstMaterial else { return }
        material.isDoubleSided = true
        material.writesToDepthBuffer = false
        material.transparency = saturn ? 0.98 : 0.36
        if saturn, let profile = image("Rings", ext: "png") {
            material.diffuse.contents = profile
            material.diffuse.intensity = 2.2
            material.diffuse.mipFilter = .linear
        }
        if let center = shadow {
            // Analytic planet shadow, without a shadow map for the entire flight volume.
            material.shaderModifiers = [.surface: sunlight + """

            float3 centerPoint = (scn_frame.viewTransform * float4(\(center.x), \(center.y), \(center.z), 1.0)).xyz;
            float3 offset = (centerPoint - _surface.position) / \(radius);
            float distanceToRay = length(offset - toSun * max(0.0, dot(offset, toSun)));
            _surface.diffuse.rgb *= mix(0.12, 1.0, smoothstep(0.88, 1.04, distanceToRay));
            """]
        }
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

    static let atmosphereScale: Float = 1.026

    /// Soft limb on the near face. The thin shell fades into the sky and the
    /// interior of the globe, with extra scattering on the illuminated side.
    private static func atmosphere(_ planet: SCNNode, radius: Float, tint: UInt32) {
        let shell = SCNSphere(radius: CGFloat(radius * atmosphereScale))
        shell.segmentCount = (planet.geometry as? SCNSphere)?.segmentCount ?? 64
        let node = part(planet, shell, .zero, tint)
        node.castsShadow = false
        node.renderingOrder = 2
        guard let material = shell.firstMaterial else { return }
        material.blendMode = .add
        material.writesToDepthBuffer = false
        material.shaderModifiers = [.fragment: """
        #pragma transparent
        #pragma body
        float facing = abs(dot(normalize(_surface.view), normalize(_surface.normal)));
        float edge = smoothstep(0.0, 0.22, facing) * (1.0 - smoothstep(0.22, 0.5, facing));
        _output.color.rgb *= edge;
        _output.color.a = edge;
        """]
    }

    private static let halo: UIImage = {
        let size = CGSize(width: 256, height: 256)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            let colors = [
                UIColor(red: 1, green: 0.86, blue: 0.55, alpha: 0.9),
                UIColor(red: 1, green: 0.68, blue: 0.21, alpha: 0.27),
                UIColor(red: 0.85, green: 0.38, blue: 0.06, alpha: 0.12),
                UIColor(red: 0.44, green: 0.16, blue: 0.01, alpha: 0.03),
                UIColor.clear
            ].map(\.cgColor) as CFArray
            guard let fade = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors,
                                        locations: [0.31, 0.35, 0.41, 0.55, 0.85]) else { return }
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

    static func explorer() -> SCNNode {
        typealias V = SIMD3<Float>
        let suit = SCNNode()
        let torso = SCNNode()
        let jets = SCNNode()
        jets.name = "jets"
        suit.addChildNode(jets)

        // Share the finishes, then batch the rigid pieces on each side of a joint.
        func finish(_ shade: UInt32, _ kind: SceneSurface? = nil) -> SCNMaterial {
            let material = SCNMaterial()
            material.lightingModel = .physicallyBased
            material.diffuse.contents = color(shade)
            if let kind { SceneSurface.apply(material, kind, tiles: kind == .fabric ? [4, 3] : [1, 1]) }
            return material
        }
        let textile = finish(0xfffdf3, .fabric)
        let armor = finish(0xf7f6ee, .hull)
        armor.metalness.contents = 0.15
        let seal = finish(0x1a263a, .rubber)
        let alloy = finish(0xabb5c3, .metal)
        let strap = finish(0xfe5727, .fabric)
        let visor = finish(0xffae42)
        visor.metalness.contents = 0.88
        visor.roughness.contents = 0.12
        let lamp = finish(0xb8ecff)
        lamp.emission.contents = color(0x6adaff)
        lamp.emission.intensity = 1.8

        @discardableResult
        func attach(_ parent: SCNNode, _ geometry: SCNGeometry, _ pos: V, _ finish: SCNMaterial) -> SCNNode {
            geometry.materials = [finish]
            let node = SCNNode(geometry: geometry)
            node.simdPosition = pos
            parent.addChildNode(node)
            return node
        }
        func panel(_ parent: SCNNode, _ pos: V, _ size: V, _ finish: SCNMaterial) {
            let box = SCNBox(width: CGFloat(size.x), height: CGFloat(size.y), length: CGFloat(size.z),
                             chamferRadius: CGFloat(min(size.x, size.y, size.z)) * 0.24)
            box.chamferSegmentCount = 3
            attach(parent, box, pos, finish)
        }
        func pad(_ parent: SCNNode, _ pos: V, _ radii: V, _ finish: SCNMaterial) {
            let sphere = SCNSphere(radius: 1)
            sphere.segmentCount = radii.x > 0.1 ? 32 : 16
            attach(parent, sphere, pos, finish).simdScale = radii
        }
        func band(_ parent: SCNNode, _ pos: V, _ radius: CGFloat, _ height: CGFloat, _ finish: SCNMaterial) {
            let cylinder = SCNCylinder(radius: radius, height: height)
            cylinder.radialSegmentCount = 20
            attach(parent, cylinder, pos, finish)
        }

        // Hard upper torso, front control module, locking collar and gold visor.
        panel(torso, [0, 0.006, 0], [0.227, 0.262, 0.174], armor)
        pad(torso, [0, -0.114, 0], [0.12, 0.094, 0.092], textile)
        panel(torso, [0, -0.092, 0], [0.24, 0.041, 0.194], seal)
        panel(torso, [0, -0.092, -0.098], [0.06, 0.036, 0.016], alloy)
        panel(torso, [0, 0.025, -0.093], [0.153, 0.1, 0.063], alloy)
        panel(torso, [0, 0.026, -0.125], [0.131, 0.078, 0.014], seal)
        panel(torso, [0, 0.044, -0.133], [0.098, 0.017, 0.004], lamp)
        for i in -1...1 {
            panel(torso, [Float(i)*0.036, 0.008, -0.134], [0.022, 0.015, 0.009], i == 1 ? strap : armor)
        }
        band(torso, [0, 0.134, 0], 0.106, 0.038, seal)
        band(torso, [0, 0.15, 0], 0.109, 0.012, alloy)
        pad(torso, [0, 0.236, 0], [0.109, 0.11, 0.11], armor)
        pad(torso, [0, 0.23, -0.051], [0.109, 0.09, 0.093], seal)
        pad(torso, [0, 0.232, -0.072], [0.1, 0.081, 0.092], visor)
        panel(torso, [0, 0.312, -0.075], [0.148, 0.029, 0.046], armor)

        // Life-support pack. Vents and paired thrusters face the chase camera.
        panel(torso, [0, 0.016, 0.117], [0.224, 0.316, 0.113], seal)
        panel(torso, [0, 0.023, 0.168], [0.193, 0.282, 0.074], armor)
        panel(torso, [0, 0.105, 0.208], [0.16, 0.033, 0.009], strap)
        panel(torso, [0, 0.012, 0.206], [0.123, 0.096, 0.01], seal)
        for i in 0..<5 {
            panel(torso, [0, 0.047 - Float(i)*0.017, 0.212], [0.11, 0.006, 0.006], alloy)
        }
        panel(torso, [0, -0.069, 0.208], [0.071, 0.01, 0.008], lamp)
        for side: Float in [-1, 1] {
            // Canted hose loops connect the fittings on either side of the waist.
            let fitting = SCNTorus(ringRadius: 0.053, pipeRadius: 0.009)
            fitting.ringSegmentCount = 24
            fitting.pipeSegmentCount = 8
            let hose = attach(torso, fitting, [side*0.095, -0.045, -0.022], seal)
            hose.simdScale.z = 1.85
            hose.eulerAngles.x = 0.43
            panel(torso, [side*0.095, -0.011, -0.092], [0.032, 0.032, 0.038], alloy)
            panel(torso, [side*0.106, 0.24, -0.015], [0.042, 0.089, 0.094], alloy)
            panel(torso, [side*0.108, 0.253, -0.063], [0.03, 0.026, 0.012], lamp)
            let tank = SCNCapsule(capRadius: 0.026, height: 0.25)
            tank.radialSegmentCount = 16
            attach(torso, tank, [side*0.117, 0.034, 0.132], alloy)
            for y: Float in [-0.038, 0.105] { band(torso, [side*0.117, y, 0.132], 0.027, 0.021, strap) }
            let nozzle = SCNCone(topRadius: 0.021, bottomRadius: 0.036, height: 0.064)
            let nozzlePosition = V(side*0.106, -0.103, 0.182)
            attach(torso, nozzle, nozzlePosition, alloy).eulerAngles.x = -.pi/2
            let throat = SCNCylinder(radius: 0.029, height: 0.003)
            attach(torso, throat, nozzlePosition + V(0, 0, 0.032), seal).eulerAngles.x = -.pi/2
            let plume = SCNCone(topRadius: 0.026, bottomRadius: 0.001, height: 0.21)
            part(jets, plume, nozzlePosition + V(0, 0, 0.138), 0x70cfff, glow: true).eulerAngles.x = -.pi/2
            plume.firstMaterial?.emission.contents = color(0xbdeaff)
            plume.firstMaterial?.emission.intensity = 2
            plume.firstMaterial?.blendMode = .add
            plume.firstMaterial?.writesToDepthBuffer = false

            let sleeve = SCNNode()
            pad(sleeve, [0, -0.042, 0], [0.054, 0.102, 0.059], textile)
            band(sleeve, [0, -0.058, 0], 0.06, 0.021, strap)
            for i in 0...2 {
                band(sleeve, [0, -0.107 - Float(i)*0.013, 0], 0.046, 0.011, seal)
            }
            let forearm = SCNNode()
            pad(forearm, [0, -0.052, 0], [0.046, 0.078, 0.05], textile)
            band(forearm, [0, -0.104, 0], 0.041, 0.023, alloy)
            band(forearm, [0, -0.122, 0], 0.038, 0.015, seal)
            pad(forearm, [0, -0.154, 0], [0.035, 0.041, 0.04], textile)
            pad(forearm, [-side*0.025, -0.161, -0.029], [0.014, 0.027, 0.015], seal)
            for i in 0..<4 {
                pad(forearm, [0, -0.19, Float(i)*0.018 - 0.027], [0.022, 0.026, 0.01], seal)
            }
            // Flatten individual rigid segments before attaching their pivots.
            // Nested, geometry-free pivots can disappear in a flattened clone.
            let arm = sleeve.flattenedClone()
            let elbow = forearm.flattenedClone()
            elbow.simdPosition = [0, -0.129, 0]
            elbow.eulerAngles.x = 0.39
            arm.addChildNode(elbow)
            arm.name = "arm"
            arm.simdPosition = [side*0.14, 0.083, 0]
            arm.simdEulerAngles = [0.35, 0, side*0.53]
            suit.addChildNode(arm)

            let leg = SCNNode()
            pad(leg, [0, -0.086, 0], [0.059, 0.115, 0.071], textile)
            panel(leg, [side*0.042, -0.084, 0], [0.045, 0.078, 0.092], armor)
            let shin = SCNNode()
            band(shin, .zero, 0.053, 0.08, seal)
            pad(shin, [0, -0.004, -0.047], [0.052, 0.053, 0.035], armor)
            pad(shin, [0, -0.089, 0], [0.054, 0.097, 0.059], textile)
            band(shin, [0, -0.139, 0], 0.051, 0.022, strap)
            panel(shin, [0, -0.187, -0.022], [0.103, 0.095, 0.163], armor)
            panel(shin, [0, -0.225, -0.025], [0.109, 0.034, 0.177], seal)
            for i in -2...2 {
                panel(shin, [0, -0.245, -0.025 + Float(i)*0.032], [0.095, 0.007, 0.014], seal)
            }
            let thigh = leg.flattenedClone()
            thigh.simdPosition = [side*0.062, -0.12, 0]
            thigh.simdEulerAngles = [0.22 + side*0.24, 0, side*0.16]
            suit.addChildNode(thigh)
            let knee = shin.flattenedClone()
            knee.simdPosition = [0, -0.178, 0]
            knee.eulerAngles.x = -0.7
            thigh.addChildNode(knee)
        }
        suit.addChildNode(torso.flattenedClone())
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
