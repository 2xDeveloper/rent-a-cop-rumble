import SceneKit
import UIKit

// Scooter (stand-up two-wheeler with a SECURITY flag) and golf cart (roof on posts, windshield, seats, rear bench,
// steering wheel, steering front wheels, flashing amber/blue light bar while moving).
// Local space: forward is -z, up is +y, origin on the floor under the middle of the vehicle.
// Patrol car: View/VehCarNode.swift (PatrolCarRig) + VehMarks.

final class VehicleNode: SCNNode {
    let vehId: VehID
    let kind: VehKind
    private var spinNodes: [SCNNode] = []
    private var steerNodes: [SCNNode] = []
    private var steeringWheel: SCNNode?
    private var lampAmber: SCNNode?
    private var lampBlue: SCNNode?
    private var flag: SCNNode?
    private var spin: Float = 0
    private var wheelR: Float = 0.14
    private var lastAmber = false
    private var lastBlue = false
    private var car: PatrolCarRig?          // patrol car (View/VehCarNode.swift)
    /// Set by the renderer every frame: the local player sits in this car with the seat (first-person) view.
    var seatedView = false

    init(_ v: VehSnap, quality: GraphicsQuality) {
        vehId = v.id
        kind = v.kind
        super.init()
        if v.kind == .patrolCar { name = "patrolCar"; car = PatrolCarRig(self, quality: quality); return }
        name = v.kind == .cart ? "cart" : "scooter"
        if v.kind == .cart { buildCart() } else { buildScooter() }
    }

    required init?(coder: NSCoder) { nil }

    override func removeFromParentNode() {
        car?.detach()
        super.removeFromParentNode()
    }

    // MARK: materials

    private var white: SCNMaterial { MatLib.color(0xF4F4F0, rough: 0.3, metal: 0.05) }
    private var navy: SCNMaterial { MatLib.color(0x1D2A44, rough: 0.4) }
    private var yellow: SCNMaterial { MatLib.color(0xF2C230, rough: 0.4) }
    private var rubber: SCNMaterial { MatLib.color(0x141416, rough: 0.8) }
    private var darkPlastic: SCNMaterial { MatLib.color(0x26262A, rough: 0.5) }
    private var chrome: SCNMaterial { MatLib.color(0xD8D8DC, rough: 0.15, metal: 1) }
    private var seatBlue: SCNMaterial { MatLib.color(0x24407A, rough: 0.8) }

    /// A wheel: container (steer, y) → spin node (x) → tire + hub.
    private func makeWheel(r: Float, w: Float, at p: V3, steer: Bool) -> SCNNode {
        let holder = SCNNode()
        holder.simdPosition = p
        let spinNode = SCNNode()
        holder.addChildNode(spinNode)
        let tire = SceneGeo.cyl(spinNode, r, w, rubber)
        tire.eulerAngles.z = .pi / 2
        let hub = SceneGeo.cyl(spinNode, r * 0.55, w + 0.012, chrome)
        hub.eulerAngles.z = .pi / 2
        let bolt = SceneGeo.box(spinNode, w + 0.02, r * 0.3, r * 0.12, darkPlastic)
        bolt.simdPosition = .zero
        spinNodes.append(spinNode)
        if steer { steerNodes.append(holder) }
        return holder
    }

    // MARK: scooter

    private func buildScooter() {
        wheelR = 0.14
        let s = SCNNode()
        SceneGeo.box(s, 0.3, 0.06, 0.82, navy, V3(0, 0.2, 0.04), chamfer: 0.02)
        SceneGeo.box(s, 0.07, 0.066, 0.74, yellow, V3(0, 0.2, 0.04))
        SceneGeo.box(s, 0.22, 0.012, 0.7, rubber, V3(0, 0.234, 0.04))
        // rear fender + brake
        SceneGeo.box(s, 0.12, 0.02, 0.26, navy, V3(0, 0.33, 0.5), chamfer: 0.008)
        SceneGeo.box(s, 0.05, 0.06, 0.04, darkPlastic, V3(0.0, 0.17, 0.46))
        // front fork + stem
        SceneGeo.box(s, 0.05, 0.3, 0.05, chrome, V3(0.07, 0.26, -0.52))
        SceneGeo.box(s, 0.05, 0.3, 0.05, chrome, V3(-0.07, 0.26, -0.52))
        let stem = SceneGeo.cyl(s, 0.024, 0.95, chrome, V3(0, 0.66, -0.47))
        stem.eulerAngles.x = 0.1
        let bar = SceneGeo.cyl(s, 0.02, 0.56, chrome, V3(0, 1.12, -0.42))
        bar.eulerAngles.z = .pi / 2
        for sx: Float in [-1, 1] {
            let grip = SceneGeo.cyl(s, 0.027, 0.11, rubber, V3(sx * 0.3, 1.12, -0.42))
            grip.eulerAngles.z = .pi / 2
            SceneGeo.box(s, 0.02, 0.02, 0.1, yellow, V3(sx * 0.22, 1.1, -0.47))
        }
        // headlight
        SceneGeo.box(s, 0.09, 0.06, 0.04, darkPlastic, V3(0, 0.98, -0.52))
        SceneGeo.box(s, 0.07, 0.04, 0.02, MatLib.emissive(0xFFF4D0, intensity: 2), V3(0, 0.98, -0.545))
        // tail light
        SceneGeo.box(s, 0.05, 0.025, 0.02, MatLib.emissive(0xFF2020, intensity: 2), V3(0, 0.36, 0.63))
        // flag pole at the back
        let pole = SceneGeo.cyl(s, 0.008, 1.5, darkPlastic, V3(0.1, 0.95, 0.5))
        pole.eulerAngles.x = -0.05
        SceneGeo.sphere(s, 0.015, yellow, V3(0.1, 1.7, 0.49))
        let flat = s.flattenedClone()
        addChildNode(flat)
        let front = makeWheel(r: wheelR, w: 0.05, at: V3(0, wheelR, -0.52), steer: false)
        let rear = makeWheel(r: wheelR, w: 0.05, at: V3(0, wheelR, 0.52), steer: false)
        addChildNode(front)
        addChildNode(rear)
        // waving SECURITY banner on the pole
        let pivot = SCNNode()
        pivot.simdPosition = V3(0.1, 1.5, 0.5)
        let banner = SceneGeo.plane(pivot, 0.4, 0.2, SceneGeo.textured(SceneTex.securityFlag))
        banner.simdPosition = V3(0.2, 0, 0)
        addChildNode(pivot)
        flag = pivot
    }

    // MARK: cart

    private func buildCart() {
        wheelR = 0.26
        let s = SCNNode()
        // chassis + body
        SceneGeo.box(s, 1.1, 0.1, 2.3, darkPlastic, V3(0, 0.3, 0.05))
        SceneGeo.box(s, 1.24, 0.34, 1.0, white, V3(0, 0.58, 0.72), chamfer: 0.06)   // rear body block
        SceneGeo.box(s, 1.2, 0.3, 0.8, white, V3(0, 0.56, -0.85), chamfer: 0.08)    // nose
        SceneGeo.box(s, 1.1, 0.04, 1.0, darkPlastic, V3(0, 0.42, -0.05))            // floor
        SceneGeo.box(s, 1.16, 0.2, 0.5, white, V3(0, 0.82, -0.98), chamfer: 0.07)   // cowl
        SceneGeo.box(s, 1.0, 0.1, 0.06, navy, V3(0, 0.62, -1.26), chamfer: 0.02)    // bumper stripe
        SceneGeo.box(s, 1.26, 0.07, 0.16, navy, V3(0, 0.38, -1.3), chamfer: 0.02)   // bumper
        SceneGeo.box(s, 1.26, 0.07, 0.16, navy, V3(0, 0.38, 1.3), chamfer: 0.02)
        // side stripes
        for sx: Float in [-1, 1] {
            SceneGeo.box(s, 0.02, 0.06, 2.0, yellow, V3(sx * 0.62, 0.62, 0.0))
        }
        // seats (front bench faces forward, rear bench faces backward)
        SceneGeo.box(s, 1.0, 0.14, 0.46, seatBlue, V3(0, 0.62, 0.1), chamfer: 0.04)
        SceneGeo.box(s, 1.0, 0.5, 0.1, seatBlue, V3(0, 0.96, 0.36), chamfer: 0.04)
        SceneGeo.box(s, 1.0, 0.14, 0.46, seatBlue, V3(0, 0.62, 1.0), chamfer: 0.04)
        SceneGeo.box(s, 1.0, 0.5, 0.1, seatBlue, V3(0, 0.96, 0.76), chamfer: 0.04)
        // roof on posts
        SceneGeo.box(s, 1.3, 0.07, 1.95, white, V3(0, 1.98, 0.28), chamfer: 0.03)
        SceneGeo.box(s, 1.3, 0.02, 0.06, navy, V3(0, 1.94, -0.68))
        for px: Float in [-0.6, 0.6] {
            let fp = SceneGeo.cyl(s, 0.025, 1.2, chrome, V3(px, 1.35, -0.68))
            fp.eulerAngles.x = -0.12
            SceneGeo.cyl(s, 0.025, 1.4, chrome, V3(px, 1.28, 1.22))
        }
        // steering column + dash
        SceneGeo.box(s, 0.34, 0.1, 0.2, darkPlastic, V3(-0.3, 0.95, -0.55), chamfer: 0.03)
        let col = SceneGeo.cyl(s, 0.025, 0.4, darkPlastic, V3(-0.3, 1.02, -0.42))
        col.eulerAngles.x = 1.0
        // side labels
        let lab = SceneGeo.textured(SceneTex.cartSide, double: false)
        for sx: Float in [-1, 1] {
            let p = SceneGeo.plane(s, 0.95, 0.2, lab, V3(sx * 0.628, 0.62, 0.72))
            p.eulerAngles.y = sx > 0 ? .pi / 2 : -.pi / 2
        }
        // headlights + tail lights
        for sx: Float in [-1, 1] {
            SceneGeo.box(s, 0.18, 0.09, 0.03, MatLib.emissive(0xFFF4D0, intensity: 2.2), V3(sx * 0.4, 0.62, -1.265))
            SceneGeo.box(s, 0.12, 0.08, 0.03, MatLib.emissive(0xFF2020, intensity: 2), V3(sx * 0.5, 0.7, 1.245))
        }
        // light bar housing + dim lamps
        SceneGeo.box(s, 0.7, 0.05, 0.14, darkPlastic, V3(0, 2.05, -0.6))
        SceneGeo.box(s, 0.28, 0.07, 0.12, MatLib.color(0x6A4208), V3(-0.17, 2.1, -0.6))
        SceneGeo.box(s, 0.28, 0.07, 0.12, MatLib.color(0x0C1A44), V3(0.17, 2.1, -0.6))
        let flat = s.flattenedClone()
        addChildNode(flat)
        // glowing lamps (toggled)
        let amber = SceneGeo.box(self, 0.3, 0.09, 0.14, MatLib.emissive(0xFFA000, intensity: 3), V3(-0.17, 2.11, -0.6))
        let blue = SceneGeo.box(self, 0.3, 0.09, 0.14, MatLib.emissive(0x2A6CFF, intensity: 3.5), V3(0.17, 2.11, -0.6))
        amber.isHidden = true
        blue.isHidden = true
        lampAmber = amber
        lampBlue = blue
        // windshield
        let ws = SCNNode()
        ws.simdPosition = V3(0, 1.45, -0.74)
        ws.eulerAngles.x = 0.22
        let glass = SCNMaterial()
        glass.lightingModel = .physicallyBased
        glass.diffuse.contents = uiColor(0xBFD8E8)
        glass.roughness.contents = 0.05
        glass.transparency = 0.28
        glass.blendMode = .alpha
        glass.isDoubleSided = true
        glass.writesToDepthBuffer = false
        SceneGeo.plane(ws, 1.18, 0.62, glass)
        SceneGeo.box(ws, 1.2, 0.025, 0.02, chrome, V3(0, 0.31, 0))
        SceneGeo.box(ws, 1.2, 0.025, 0.02, chrome, V3(0, -0.31, 0))
        addChildNode(ws)
        // steering wheel: tilt holder -> spinner (rim + spokes)
        let tilt = SCNNode()
        tilt.simdPosition = V3(-0.3, 1.17, -0.3)
        tilt.eulerAngles.x = 1.0
        let spinner = SCNNode()
        tilt.addChildNode(spinner)
        SceneGeo.torus(spinner, 0.16, 0.018, darkPlastic)
        SceneGeo.box(spinner, 0.3, 0.016, 0.03, darkPlastic)
        SceneGeo.box(spinner, 0.03, 0.016, 0.16, darkPlastic, V3(0, 0, 0.08))
        SceneGeo.cyl(spinner, 0.04, 0.03, yellow)
        addChildNode(tilt)
        steeringWheel = spinner
        // wheels (front steer)
        for sx: Float in [-1, 1] {
            addChildNode(makeWheel(r: wheelR, w: 0.17, at: V3(sx * 0.62, wheelR, -0.8), steer: true))
            addChildNode(makeWheel(r: wheelR, w: 0.17, at: V3(sx * 0.62, wheelR, 0.82), steer: false))
        }
    }

    // MARK: per frame

    func apply(_ v: VehSnap, dt: Float, time: Double) {
        if let c = car { c.apply(self, v, dt: dt, time: time, seated: seatedView); return }
        simdPosition = v.pos
        eulerAngles.y = v.yaw
        let t = Float(time.truncatingRemainder(dividingBy: 600))
        spin -= v.speed / wheelR * dt
        if spin > 1000 || spin < -1000 { spin = spin.truncatingRemainder(dividingBy: 2 * .pi) }
        for n in spinNodes { n.eulerAngles.x = spin }
        let st = clampf(v.steer, -1, 1)
        for n in steerNodes { n.eulerAngles.y = -st * 0.5 }
        steeringWheel?.eulerAngles.y = -st * 1.6
        let moving = abs(v.speed) > 0.4
        let ph = Int(t * 4.5) % 2 == 0
        let a = moving && ph, b = moving && !ph
        if a != lastAmber { lampAmber?.isHidden = !a; lastAmber = a }
        if b != lastBlue { lampBlue?.isHidden = !b; lastBlue = b }
        if let f = flag {
            let k = min(1, abs(v.speed) / 6)
            f.eulerAngles.y = sin(t * 7) * (0.12 + 0.3 * k) - k * 1.1
        }
    }
}
