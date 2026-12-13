import QuartzCore
import SceneKit
import SwiftUI

/// The world is authored in meters. Flight uses a bounded cruise speed and uses
/// the fused attitude as steering input, independent of the sample frequency.
struct MotionFlightCamera {
    let room: Bool
    private(set) var position: SIMD3<Float> = [0.25, 1.48, 3.6]
    private(set) var yaw: Float = 0.30
    private(set) var lookPitch: Float = -0.09
    private(set) var tilt: Float = 0

    var pitch: Float { min(0.91, max(-0.91, lookPitch + tilt)) }

    var orbitPosition: SIMD3<Float> {
        let elevation = 0.17 - pitch
        let radius: Float = 3.25
        return [radius * sin(yaw) * cos(elevation), radius * sin(elevation), radius * cos(yaw) * cos(elevation)]
    }

    mutating func drag(_ delta: SIMD2<Float>) {
        // Swiping right turns the view to the right. Drag stays available while paused.
        yaw -= delta.x * 0.006
        lookPitch = min(0.66, max(-0.66, lookPitch - delta.y * 0.006))
    }

    mutating func advance(seconds: Float, steering: SIMD2<Float>) {
        guard seconds.isFinite, seconds > 0, simd_length_squared(steering).isFinite else { return }
        let dt = min(0.06, seconds)
        let response: Float = min(1, dt * 6)
        let targetTilt = Self.steeringValue(steering.y) * 0.58
        tilt += (targetTilt - tilt) * response
        let turn = Self.steeringValue(steering.x)
        if room {
            yaw += turn * 0.95 * dt
            let speed: Float = 0.48
            let delta = SIMD3<Float>(-sin(yaw) * cos(pitch), sin(pitch) * 0.63, -cos(yaw) * cos(pitch)) * speed * dt
            var candidate = position
            // Resolve independently to let the camera slide along a wall or furniture.
            for axis in [1, 0, 2] {
                candidate[axis] = position[axis] + delta[axis]
                if Self.canOccupy(candidate) { position = candidate }
                else { candidate[axis] = position[axis] }
            }
        } else {
            yaw += (0.23 + turn * 0.65) * dt
        }
        if abs(yaw) > 2 * .pi {
            yaw.formTruncatingRemainder(dividingBy: 2 * .pi)
        }
    }

    static func steering(_ rotation: simd_quatf, orientation: UIInterfaceOrientation = .portrait) -> SIMD2<Float> {
        let angle: Float
        switch orientation {
        case .landscapeLeft: angle = .pi / 2
        case .landscapeRight: angle = -.pi / 2
        case .portraitUpsideDown: angle = .pi
        default: angle = 0
        }
        let axes = simd_quatf(angle: angle, axis: [0, 0, 1])
        let forward = (axes * rotation * axes.inverse).act([0, 0, -1])
        return [atan2(-forward.x, -forward.z), asin(min(1, max(-1, forward.y)))]
    }

    private static func steeringValue(_ angle: Float) -> Float {
        let deadZone: Float = 0.055
        let normalized = min(1, max(0, (abs(angle) - deadZone) / 0.47))
        return angle < 0 ? -normalized : normalized
    }

    private static func canOccupy(_ position: SIMD3<Float>) -> Bool {
        guard abs(position.x) <= 4.72, abs(position.z) <= 5.18, (0.66...3.05).contains(position.y)
        else { return false }

        // Footprints include clearance around furnishings and match MotionScenery's placements.
        let furniture: [(left: Float, right: Float, back: Float, front: Float, height: Float)] = [
            (-3.39, 0.19, -5.05, -3.56, 1.28),    // sofa
            (-2.47, -0.43, -2.56, -1.20, 0.80),  // coffee table
            (2.0, 3.70, -2.30, -0.60, 1.37),     // armchair
            (1.52, 4.0, -5.20, -4.21, 1.83),     // sideboard and lamp
            (-4.73, -3.61, -4.06, -2.94, 1.38), // plants
            (3.29, 4.41, 1.78, 2.90, 1.38),
        ]
        return !furniture.contains {
            position.y < $0.height && ($0.left...$0.right).contains(position.x)
                && ($0.back...$0.front).contains(position.z)
        }
    }
}

struct MotionFlightStage: UIViewRepresentable {
    let asset: SCNNode?
    let room: Bool
    let sample: simd_quatf?
    let flying: Bool
    let center: Int
    let reset: Int

    func makeUIView(context: Context) -> Stage {
        Stage(asset: asset, room: room)
    }

    func updateUIView(_ stage: Stage, context: Context) {
        stage.update(sample: sample, flying: flying, center: center, reset: reset)
    }

    static func dismantleUIView(_ stage: Stage, coordinator: Void) { stage.stop() }

    final class Stage: SCNView {
        private var flight: MotionFlightCamera
        private let flightNode = SCNNode()
        private var pose = MotionPose()
        private var steering: SIMD2<Float> = .zero
        private var centerRevision = -1
        private var reset = -1
        private var displayLink: CADisplayLink?
        private var lastFrame: CFTimeInterval?

        init(asset: SCNNode?, room: Bool) {
            self.flight = MotionFlightCamera(room: room)
            super.init(frame: .zero, options: nil)
            let world = SCNScene()
            scene = world
            backgroundColor = UIColor(red: 0.045, green: 0.072, blue: 0.094, alpha: 1)
            antialiasingMode = .multisampling2X
            let camera = SCNCamera()
            camera.zNear = 0.08
            camera.zFar = 22
            camera.fieldOfView = room ? 68 : 48
            flightNode.camera = camera
            world.rootNode.addChildNode(flightNode)
            pointOfView = flightNode
            if let asset {
                world.rootNode.addChildNode(asset.clone())
            } else {
                let phone = SCNNode(geometry: SCNBox(width: 0.85, height: 1.78, length: 0.09, chamferRadius: 0.045))
                phone.geometry?.firstMaterial?.diffuse.contents = UIColor(red: 0.07, green: 0.47, blue: 0.56, alpha: 1)
                world.rootNode.addChildNode(phone)
            }

            let ambient = SCNNode()
            ambient.light = SCNLight()
            ambient.light?.type = .ambient
            ambient.light?.color = UIColor(red: 0.72, green: 0.80, blue: 0.87, alpha: 1)
            ambient.light?.intensity = room ? 430 : 530
            world.rootNode.addChildNode(ambient)
            let key = SCNNode()
            key.light = SCNLight()
            key.light?.type = .directional
            key.light?.color = UIColor(red: 1, green: 0.91, blue: 0.77, alpha: 1)
            key.light?.intensity = 820
            key.eulerAngles = SCNVector3(-0.95, -0.65, 0)
            world.rootNode.addChildNode(key)
            let fill = SCNNode()
            fill.light = SCNLight()
            fill.light?.type = .directional
            fill.light?.intensity = 330
            fill.eulerAngles = SCNVector3(-0.24, 2.35, 0)
            world.rootNode.addChildNode(fill)

            let drag = UIPanGestureRecognizer(target: self, action: #selector(pan))
            drag.maximumNumberOfTouches = 1
            addGestureRecognizer(drag)
            render()
        }

        required init?(coder: NSCoder) { nil }

        func update(sample: simd_quatf?, flying: Bool, center: Int, reset: Int) {
            if reset != self.reset {
                self.reset = reset
                flight = MotionFlightCamera(room: flight.room)
                render()
            }
            if center != centerRevision {
                centerRevision = center
                pose = MotionPose()
            }
            if let sample {
                steering = MotionFlightCamera.steering(pose.rotation(sample),
                                                       orientation: window?.windowScene?.interfaceOrientation ?? .portrait)
            } else {
                pose = MotionPose()
                steering = .zero
            }
            if flying && displayLink == nil {
                let link = CADisplayLink(target: self, selector: #selector(advanceFrame(_:)))
                link.preferredFrameRateRange = CAFrameRateRange(minimum: 24, maximum: 30, preferred: 30)
                displayLink = link
                link.add(to: .main, forMode: .common)
            } else if !flying {
                stop()
            }
        }

        func stop() {
            displayLink?.invalidate()
            displayLink = nil
            lastFrame = nil
        }

        @objc private func advanceFrame(_ link: CADisplayLink) {
            let dt = link.timestamp - (lastFrame ?? link.timestamp)
            lastFrame = link.timestamp
            flight.advance(seconds: Float(dt), steering: steering)
            render()
        }

        @objc private func pan(_ gesture: UIPanGestureRecognizer) {
            let delta = gesture.translation(in: self)
            gesture.setTranslation(.zero, in: self)
            flight.drag(SIMD2(Float(delta.x), Float(delta.y)))
            render()
        }

        private func render() {
            if flight.room {
                flightNode.simdPosition = flight.position
                flightNode.simdEulerAngles = [flight.pitch, flight.yaw, 0]
            } else {
                flightNode.simdPosition = flight.orbitPosition
                flightNode.look(at: SCNVector3Zero)
            }
        }
    }
}
