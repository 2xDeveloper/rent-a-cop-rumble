import SceneKit
import UIKit
import simd

// Patrol car look (VehicleNode builds one of these for VehKind.patrolCar): the car model's body + wheels when
// PropModels has them, else a procedural white SECURITY SUV in the same livery; a roof light bar (red / blue
// wig-wag from VehFlags.lights + a strobing omni light), head / brake / reverse lights (+ a headlight spot at night),
// wheels that spin and steer, body roll + pitch from the car's real motion, skid smoke + tire marks (VehMarks), and a
// full procedural interior for first person (dashboard with a live speedometer + the CAD laptop, steering wheel that
// turns with the steering, seats, cage, pillars, headliner, mirror, a box of donuts). From inside the cabin the
// procedural shell is shown instead of the model's body (its back faces would be invisible / see-through).
// Car local space: forward -z, right +x, origin on the ground midway between the axles.

final class PatrolCarRig {
    private let quality: GraphicsQuality
    private let body = SCNNode()            // rolls / pitches on the "suspension"
    private var modelBody: SCNNode?         // the car model (nil = procedural)
    private let shell = SCNNode()           // procedural exterior (always built: fallback + the inside view)
    private let cabin = SCNNode()           // interior (only near the camera)
    private var glassNode: SCNNode?         // procedural windows (hidden with a car model: it has its own)
    private var wheels: [(holder: SCNNode, spin: SCNNode, front: Bool)] = []
    private var steering: SCNNode?          // steering wheel spinner
    private var needle: SCNNode?            // speedometer needle
    private var headOn: [SCNNode] = []
    private var tailOn: [SCNNode] = []
    private var brakeOn: [SCNNode] = []
    private var reverseOn: [SCNNode] = []
    private var barRed: [SCNNode] = []
    private var barBlue: [SCNNode] = []
    private var strobe: SCNNode?            // red / blue omni light at the light bar
    private var beam: SCNNode?              // headlight spot
    private var smoke: [SCNParticleSystem] = []
    private let marks: VehMarks
    private weak var camNode: SCNNode?
    // motion state
    private var spin: Float = 0
    private var lastYaw: Float = 0
    private var lastSpeed: Float = 0
    private var started = false
    private var accF: Float = 0, accL: Float = 0        // smoothed accelerations
    private var pitch: Float = 0, pitchV: Float = 0
    private var roll: Float = 0, rollV: Float = 0
    // cached toggles
    private var shown: (head: Bool, tail: Bool, brake: Bool, rev: Bool, red: Bool, blue: Bool, inside: Bool, cabin: Bool)
        = (false, true, false, false, false, false, false, true)
    private var strobeOn = false, beamOn = false, smokeOn = false

    static let wheelR: Float = 0.38
    static let wheelW: Float = 0.246
    static let hubs: [(V3, Bool)] = [(V3(-0.823, 0.38, -1.387), true), (V3(0.823, 0.38, -1.387), true),
                                     (V3(-0.822, 0.38, 1.387), false), (V3(0.822, 0.38, 1.387), false)]
    static let roofY: Float = 1.86

    init(_ root: SCNNode, quality: GraphicsQuality) {
        self.quality = quality
        marks = VehMarks(quality: quality)
        root.addChildNode(body)
        // exterior: the car model if loaded, the procedural shell is the fallback and the inside view
        PatrolCarRig.buildShell(shell)
        let sh = shell.flattenedClone()
        shell.childNodes.forEach { $0.removeFromParentNode() }
        shell.addChildNode(sh)
        body.addChildNode(shell)
        glassNode = PatrolCarRig.buildGlass(body)
        if let m = PropModels.patrolCarBody() {
            modelBody = m
            body.addChildNode(m)
            shell.isHidden = true
            glassNode?.isHidden = true
        }
        buildLightBar()
        buildLights()
        buildCabin()
        body.addChildNode(cabin)
        buildWheels(root)
        PatrolCarRig.category(root, 3)
        if quality != .high { PatrolCarRig.noShadow(cabin) }
    }

    /// The renderer removed the vehicle: take the world-space tire marks with it.
    func detach() { marks.node.removeFromParentNode() }

    // MARK: - per frame

    /// `seated`: the local player's seat view is in this car (the renderer knows it; the camera-position test alone
    /// missed it while driving, which showed the model's inside instead of the cabin + glass).
    func apply(_ root: SCNNode, _ v: VehSnap, dt: Float, time: Double, seated: Bool = false) {
        root.simdPosition = v.pos
        root.eulerAngles.y = v.yaw
        let t = Float(time.truncatingRemainder(dividingBy: 600))
        let dt = max(dt, 1e-4)
        if !started { started = true; lastYaw = v.yaw; lastSpeed = v.speed }
        // accelerations (forward + lateral) -> body pitch / roll on a springy suspension
        let yawRate = -wrapAngle(v.yaw - lastYaw) / dt          // + = turning right
        let af = clampf((v.speed - lastSpeed) / dt, -20, 20)
        lastYaw = v.yaw; lastSpeed = v.speed
        let k = min(1, dt * 8)
        accF += (af - accF) * k
        accL += (clampf(v.speed * yawRate, -14, 14) - accL) * k
        let wantPitch = clampf(accF * 0.0045, -0.05, 0.035)     // nose dives when braking, squats on gas
        let wantRoll = clampf(accL * 0.0055, -0.065, 0.065)     // leans out of the turn
        pitchV += ((wantPitch - pitch) * 90 - pitchV * 11) * dt
        rollV += ((wantRoll - roll) * 70 - rollV * 9) * dt
        pitch += pitchV * dt; roll += rollV * dt
        if !pitch.isFinite || !roll.isFinite { pitch = 0; roll = 0; pitchV = 0; rollV = 0 }
        body.eulerAngles = SCNVector3(pitch, 0, roll)
        body.simdPosition = V3(0, -abs(roll) * 0.25, 0)
        // wheels: spin + steer
        spin -= v.speed / PatrolCarRig.wheelR * dt
        if abs(spin) > 1000 { spin = spin.truncatingRemainder(dividingBy: 2 * .pi) }
        let ang = VehicleDrive.wheelAngle(steer: v.steer, speed: v.speed)
        for w in wheels {
            w.spin.eulerAngles.x = spin
            if w.front { w.holder.eulerAngles.y = -ang }
        }
        steering?.eulerAngles.y = VehSeats.wheelAngle(steer: v.steer)
        // speedometer: 0...120 mph over 240 degrees
        needle?.eulerAngles.z = 2.09 - saturate(abs(v.speed) * 2.237 / 120) * 4.19
        // lights
        let fl = v.flags
        let night = fl.contains(.headlights)
        set(&shown.head, night, headOn)
        set(&shown.brake, fl.contains(.brake), brakeOn)
        set(&shown.rev, fl.contains(.reverse), reverseOn)
        set(&shown.tail, night || v.driver != 0, tailOn)
        var red = false, blue = false
        if fl.contains(.lights) {
            // wig-wag: double flash left (red), double flash right (blue), ~2.2 cycles/s
            let ph = (t * 2.2).truncatingRemainder(dividingBy: 1)
            red = ph < 0.1 || (ph > 0.17 && ph < 0.27)
            blue = (ph > 0.5 && ph < 0.6) || (ph > 0.67 && ph < 0.77)
        }
        set(&shown.red, red, barRed)
        set(&shown.blue, blue, barBlue)
        // camera: inside the cabin? near enough for the interior + the lights?
        let cam = cameraPos(root)
        let near = cam.map { simd_length($0 - v.pos) } ?? 0
        if let s = strobe, let l = s.light {
            let on = (red || blue) && near < 70
            if on { l.color = red ? PatrolCarRig.strobeRed : PatrolCarRig.strobeBlue }
            if on != strobeOn { s.isHidden = !on; strobeOn = on }
        }
        if let b = beam {
            let on = night && near < 90
            if on != beamOn { b.isHidden = !on; beamOn = on }
        }
        var inside = seated
        if !inside, let c = cam {
            let l = MallCar.toLocal(V2(v.pos.x, v.pos.z), yaw: v.yaw, world: V2(c.x, c.z))
            let y = c.y - v.pos.y
            inside = abs(l.x) < 0.97 && l.y > -0.95 && l.y < 2.35 && y > 0.35 && y < 1.9
        }
        let showCabin = near < 22 || inside
        if showCabin != shown.cabin { cabin.isHidden = !showCabin; shown.cabin = showCabin }
        if inside != shown.inside {
            shown.inside = inside
            if let m = modelBody { m.isHidden = inside; shell.isHidden = !inside; glassNode?.isHidden = !inside }
            // from the seats the roof strobe (no shadows) flooded the cabin red / blue and the auto exposure then
            // darkened the whole road: just a hint of the flashes inside
            strobe?.light?.intensity = inside ? 140 : 1900
        }
        // skid smoke + tire marks (the host says when it slides)
        let sliding = fl.contains(.skid) && abs(v.speed) > 1.5
        if sliding != smokeOn {
            smokeOn = sliding
            for p in smoke { p.birthRate = sliding ? (quality == .low ? 14 : 34) : 0 }
        }
        if marks.node.parent == nil, let p = root.parent { p.addChildNode(marks.node) }
        let rl = PatrolCarRig.hubs[2].0, rr = PatrolCarRig.hubs[3].0
        marks.track(0, at: VehSeats.world(v, V3(rl.x, 0, rl.z)), sliding: sliding, dt: dt)
        marks.track(1, at: VehSeats.world(v, V3(rr.x, 0, rr.z)), sliding: sliding, dt: dt)
        marks.update(dt: dt)
    }

    private func set(_ state: inout Bool, _ on: Bool, _ nodes: [SCNNode]) {
        guard on != state else { return }
        state = on
        for n in nodes { n.isHidden = !on }
    }

    private func cameraPos(_ root: SCNNode) -> V3? {
        if camNode == nil || camNode?.parent == nil {
            var top: SCNNode = root
            while let p = top.parent { top = p }
            camNode = top.childNodes.first { $0.camera != nil }
        }
        return camNode?.simdWorldPosition
    }

    // MARK: - materials

    private static let paint = MatLib.color(0xF3F4F6, rough: 0.26, metal: 0.12)
    private static let trim = MatLib.color(0x141518, rough: 0.55)
    private static let stripe = MatLib.color(0x1E4FD6, rough: 0.32, metal: 0.1)
    private static let chrome = MatLib.color(0xD9DADF, rough: 0.12, metal: 1)
    private static let rubber = MatLib.color(0x111113, rough: 0.85)
    private static let rim = MatLib.color(0x2A2C31, rough: 0.35, metal: 0.7)
    private static let grille = MatLib.color(0x0C0D0F, rough: 0.4, metal: 0.4)
    private static let dash = MatLib.color(0x2B2D32, rough: 0.82)          // light enough to read from the seat
    private static let dashSoft = MatLib.color(0x35373D, rough: 0.92)
    private static let seat = MatLib.color(0x383A40, rough: 0.95)
    private static let liner = MatLib.color(0x8F8D88, rough: 0.96)
    private static let carpet = MatLib.color(0x222326, rough: 1)
    private static let plasticGrey = MatLib.color(0x3A3C41, rough: 0.6)
    private static let mirror = MatLib.color(0xA9B4BE, rough: 0.04, metal: 1)
    private static let strobeRed = UIColor(red: 1, green: 0.1, blue: 0.08, alpha: 1)
    private static let strobeBlue = UIColor(red: 0.12, green: 0.35, blue: 1, alpha: 1)
    /// Lamp overlays sit a hair outside the body (further out on the car model, whose fascia is a bit proud).
    private var lampOut: Float { modelBody != nil ? 0.035 : 0 }

    /// Window glass, seen from the seats (the car model has its own windows from outside): an unlit tint with a faint
    /// sky-colored sheen, so the lot reads clearly through it (dark PBR glass turned the outside black from the
    /// driver's seat; the rear windows stay darker: privacy tint).
    private static func glass(_ opacity: CGFloat) -> SCNMaterial {
        let m = SCNMaterial()
        m.lightingModel = .constant
        m.diffuse.contents = uiColor(opacity > 0.5 ? 0x0C1218 : 0x9DB2C4)
        m.transparency = opacity > 0.5 ? 0.45 : 0.07
        m.blendMode = .alpha
        m.isDoubleSided = true
        m.writesToDepthBuffer = false
        return m
    }

    private static func unlit(_ img: UIImage, emissive: CGFloat = 0) -> SCNMaterial {
        let m = SceneGeo.textured(img, double: false)
        if emissive > 0 { m.emission.contents = img; m.emission.intensity = emissive }
        m.transparencyMode = .aOne
        return m
    }

    // MARK: - textures

    private static var sideDecal: UIImage {
        SceneTex.make("pc_side", 512, 96) { c, w, h in
            let font = UIFont.systemFont(ofSize: 74, weight: .black)
            let ital = font.fontDescriptor.withSymbolicTraits(.traitItalic).map { UIFont(descriptor: $0, size: 74) } ?? font
            let a: [NSAttributedString.Key: Any] = [.font: ital, .foregroundColor: uiColor(0x1E4FD6)]
            let s = "SECURITY" as NSString
            let sz = s.size(withAttributes: a)
            s.draw(at: CGPoint(x: (w - sz.width) / 2, y: (h - sz.height) / 2), withAttributes: a)
        }
    }
    private static var plate: UIImage {
        SceneTex.text("pc_plate", 128, 64, bg: 0xF4F4F0, fg: 0x1D2A44, border: 0x1D2A44, "RNT COP", size: 26)
    }
    private static var gauge: UIImage {
        SceneTex.make("pc_gauge", 128, 128) { c, w, h in
            c.setFillColor(UIColor(white: 0.04, alpha: 1).cgColor)
            c.fillEllipse(in: CGRect(x: 2, y: 2, width: w - 4, height: h - 4))
            c.setStrokeColor(UIColor(red: 0.95, green: 0.97, blue: 1, alpha: 1).cgColor)
            for i in 0...12 {
                let a = CGFloat(-210 + 240 * Double(i) / 12) * .pi / 180
                let r0: CGFloat = i % 2 == 0 ? 0.34 : 0.39
                c.setLineWidth(i % 2 == 0 ? 3 : 2)
                c.move(to: CGPoint(x: w / 2 + cos(a) * w * r0, y: h / 2 + sin(a) * h * r0))
                c.addLine(to: CGPoint(x: w / 2 + cos(a) * w * 0.45, y: h / 2 + sin(a) * h * 0.45))
                c.strokePath()
            }
            let a: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: 15, weight: .heavy),
                                                    .foregroundColor: UIColor(red: 0.4, green: 0.85, blue: 1, alpha: 1)]
            ("MPH" as NSString).draw(at: CGPoint(x: w / 2 - 15, y: h * 0.66), withAttributes: a)
        }
    }
    private static var cad: UIImage {
        SceneTex.make("pc_cad", 256, 160) { c, w, h in
            c.setFillColor(UIColor(red: 0.02, green: 0.06, blue: 0.05, alpha: 1).cgColor)
            c.fill(CGRect(x: 0, y: 0, width: w, height: h))
            c.setFillColor(UIColor(red: 0.1, green: 0.55, blue: 0.3, alpha: 1).cgColor)
            c.fill(CGRect(x: 0, y: 0, width: w, height: 26))
            let head: [NSAttributedString.Key: Any] = [.font: UIFont.monospacedSystemFont(ofSize: 16, weight: .bold),
                                                       .foregroundColor: UIColor.black]
            ("RENT-A-COP CAD v0.9" as NSString).draw(at: CGPoint(x: 8, y: 4), withAttributes: head)
            let body: [NSAttributedString.Key: Any] = [.font: UIFont.monospacedSystemFont(ofSize: 15, weight: .semibold),
                                                       .foregroundColor: UIColor(red: 0.35, green: 1, blue: 0.55, alpha: 1)]
            let lines = ["> UNIT 7: ON PATROL", "> CALLS: TOO MANY", "> WARRANTS: NONE", "> COFFEE: LOW", "> AUTHORITY: ALSO LOW"]
            for (i, l) in lines.enumerated() { (l as NSString).draw(at: CGPoint(x: 8, y: 34 + CGFloat(i) * 24), withAttributes: body) }
        }
    }
    private static var donutBox: UIImage {
        SceneTex.make("pc_donut", 128, 128) { c, w, h in
            c.setFillColor(uiColor(0xF7A8C8).cgColor); c.fill(CGRect(x: 0, y: 0, width: w, height: h))
            c.setFillColor(uiColor(0xFFFFFF).cgColor); c.fill(CGRect(x: 0, y: h * 0.38, width: w, height: h * 0.24))
            let a: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: 22, weight: .black), .foregroundColor: uiColor(0xD8347A)]
            ("DONUTS" as NSString).draw(at: CGPoint(x: 18, y: h * 0.39), withAttributes: a)
        }
    }
    private static var smokeImg: UIImage {
        SceneTex.make("pc_smoke", 64, 64) { c, w, h in
            SceneTex.radial(c, CGPoint(x: w / 2, y: h / 2), w / 2, [(0, UIColor(white: 1, alpha: 0.9)), (0.5, UIColor(white: 1, alpha: 0.35)),
                                                                     (1, UIColor(white: 1, alpha: 0))])
        }
    }

    // MARK: - geometry helpers

    /// A box from `a` to `b` (its length axis), w x h across.
    @discardableResult
    private static func beam(_ p: SCNNode, _ a: V3, _ b: V3, _ w: Float, _ h: Float, _ m: SCNMaterial) -> SCNNode {
        let d = b - a
        let l = simd_length(d)
        let n = SceneGeo.box(p, w, h, max(0.001, l), m, (a + b) * 0.5)
        if l > 1e-4 { n.simdOrientation = simd_quatf(from: V3(0, 0, 1), to: d / l) }
        return n
    }

    private static func category(_ n: SCNNode, _ mask: Int) {
        n.categoryBitMask = mask
        for c in n.childNodes { category(c, mask) }
    }
    private static func noShadow(_ n: SCNNode) {
        n.castsShadow = false
        for c in n.childNodes { noShadow(c) }
    }

    // MARK: - procedural exterior (white SUV, blue stripe, SECURITY doors, push bar)

    private static func buildShell(_ s: SCNNode) {
        // The cabin is hollow (side panels, floor, tailgate) so the first-person view from inside sees the interior:
        // a box spanning the cabin would show its top face as a white floor at the belt line.
        SceneGeo.box(s, 1.98, 0.5, 1.56, paint, V3(0, 0.86, -1.69), chamfer: 0.12)            // front: fenders + hood
        for sx: Float in [-1, 1] {
            SceneGeo.box(s, 0.1, 0.42, 3.4, paint, V3(sx * 0.94, 0.91, 0.75), chamfer: 0.04)   // doors above the arches
            SceneGeo.box(s, 0.1, 0.4, 1.9, paint, V3(sx * 0.93, 0.53, 0.0), chamfer: 0.03)     // doors between the arches
            SceneGeo.box(s, 0.12, 0.12, 1.9, trim, V3(sx * 0.9, 0.33, 0.0), chamfer: 0.03)    // sills
            SceneGeo.box(s, 0.1, 0.4, 0.62, paint, V3(sx * 0.93, 0.53, 2.15), chamfer: 0.03)   // behind the rear arch
        }
        SceneGeo.box(s, 1.86, 0.1, 3.3, trim, V3(0, 0.36, 0.7))                               // floor pan
        SceneGeo.box(s, 1.96, 0.36, 0.66, paint, V3(0, 0.55, -2.15), chamfer: 0.1)            // front corner block
        SceneGeo.box(s, 1.96, 0.36, 0.62, paint, V3(0, 0.55, 2.16), chamfer: 0.1)             // rear block (cargo floor)
        SceneGeo.box(s, 1.98, 0.44, 0.08, paint, V3(0, 0.93, 2.42), chamfer: 0.03)            // tailgate
        SceneGeo.box(s, 2.0, 0.2, 0.3, trim, V3(0, 0.46, -2.42), chamfer: 0.05)               // bumpers
        SceneGeo.box(s, 2.0, 0.22, 0.3, trim, V3(0, 0.47, 2.4), chamfer: 0.05)
        // dark wheel wells (no see-through under the arches; low enough to stay under the seats)
        for (h, _) in hubs { SceneGeo.box(s, 0.4, 0.4, 0.9, grille, V3(h.x * 0.75, 0.48, h.z)) }
        // hood bulge + grille
        SceneGeo.box(s, 1.7, 0.06, 1.42, paint, V3(0, 1.12, -1.68), chamfer: 0.03)
        SceneGeo.box(s, 1.1, 0.22, 0.05, grille, V3(0, 0.86, -2.475), chamfer: 0.02)
        for x: Float in [-0.3, 0, 0.3] { SceneGeo.box(s, 0.05, 0.22, 0.06, chrome, V3(x, 0.86, -2.48)) }
        // stripe + SECURITY + plates
        for sx: Float in [-1, 1] {
            SceneGeo.box(s, 0.012, 0.06, 4.5, stripe, V3(sx * 0.995, 0.98, 0))
            let dec = SceneGeo.plane(s, 1.55, 0.29, unlit(sideDecal), V3(sx * 0.997, 0.76, 0.05))
            dec.eulerAngles.y = sx > 0 ? .pi / 2 : -.pi / 2
        }
        SceneGeo.box(s, 1.99, 0.06, 0.012, stripe, V3(0, 0.98, 2.462))
        let pf = SceneGeo.plane(s, 0.34, 0.17, unlit(plate), V3(0, 0.5, -2.58))
        pf.eulerAngles.y = .pi
        SceneGeo.plane(s, 0.34, 0.17, unlit(plate), V3(0, 0.78, 2.468))
        // push bar
        for x: Float in [-0.32, 0.32] { SceneGeo.box(s, 0.07, 0.62, 0.07, trim, V3(x, 0.72, -2.64)) }
        SceneGeo.box(s, 0.86, 0.07, 0.07, trim, V3(0, 1.0, -2.64))
        SceneGeo.box(s, 0.86, 0.07, 0.07, trim, V3(0, 0.62, -2.66))
        // mirrors
        for sx: Float in [-1, 1] {
            SceneGeo.box(s, 0.2, 0.15, 0.1, trim, V3(sx * 1.08, 1.2, -0.72), chamfer: 0.03)
            SceneGeo.box(s, 0.12, 0.04, 0.05, trim, V3(sx * 0.99, 1.16, -0.72))
        }
        // greenhouse frame: pillars + roof + roof rails (glass is separate, transparent)
        for sx: Float in [-1, 1] {
            beam(s, V3(sx * 0.9, 1.12, -0.95), V3(sx * 0.84, 1.8, -0.24), 0.08, 0.07, trim)    // A
            beam(s, V3(sx * 0.92, 1.12, 0.62), V3(sx * 0.86, 1.8, 0.62), 0.1, 0.12, trim)       // B
            beam(s, V3(sx * 0.92, 1.12, 1.62), V3(sx * 0.86, 1.8, 1.6), 0.08, 0.12, trim)       // C
            beam(s, V3(sx * 0.93, 1.12, 2.4), V3(sx * 0.86, 1.8, 2.3), 0.1, 0.12, paint)        // D
            beam(s, V3(sx * 0.93, 1.14, -0.9), V3(sx * 0.93, 1.14, 2.38), 0.05, 0.05, trim)     // belt line
            SceneGeo.box(s, 0.04, 0.04, 2.3, trim, V3(sx * 0.62, roofY + 0.06, 1.05))          // roof rails
        }
        SceneGeo.box(s, 1.78, 0.07, 2.62, paint, V3(0, roofY - 0.025, 1.04), chamfer: 0.04)    // roof
        SceneGeo.box(s, 1.7, 0.05, 0.1, trim, V3(0, 1.78, -0.25))                              // windshield header
        SceneGeo.box(s, 1.7, 0.08, 0.08, trim, V3(0, 1.14, -0.93))                             // cowl
    }

    /// A flat quad through 4 corners (a b c d in order), for glass that follows the pillars.
    @discardableResult
    private static func quad(_ p: SCNNode, _ a: V3, _ b: V3, _ c: V3, _ d: V3, _ m: SCNMaterial) -> SCNNode {
        var n = simd_cross(b - a, c - a)
        n = simd_length(n) > 1e-6 ? simd_normalize(n) : V3(0, 1, 0)
        let vs = [a, b, c, d].map { SCNVector3($0.x, $0.y, $0.z) }
        let ns = [SCNVector3](repeating: SCNVector3(n.x, n.y, n.z), count: 4)
        let el = SCNGeometryElement(indices: [UInt16(0), 1, 2, 0, 2, 3], primitiveType: .triangles)
        let g = SCNGeometry(sources: [SCNGeometrySource(vertices: vs), SCNGeometrySource(normals: ns)], elements: [el])
        g.firstMaterial = m
        let node = SCNNode(geometry: g)
        p.addChildNode(node)
        return node
    }

    private static func buildGlass(_ p: SCNNode) -> SCNNode {
        let g = SCNNode()
        let front = glass(0.16), side = glass(0.3), dark = glass(0.62)
        // windshield (between the A-pillars), side windows (front ones follow the A-pillar), rear hatch glass
        quad(g, V3(-0.86, 1.15, -0.93), V3(0.86, 1.15, -0.93), V3(0.8, 1.78, -0.26), V3(-0.8, 1.78, -0.26), front)
        for sx: Float in [-1, 1] {
            let x = sx * 0.905
            quad(g, V3(x, 1.15, -0.88), V3(x, 1.15, 0.57), V3(x, 1.76, 0.57), V3(x, 1.76, -0.27), side)
            quad(g, V3(x, 1.15, 0.68), V3(x, 1.15, 1.56), V3(x, 1.76, 1.56), V3(x, 1.76, 0.68), dark)
            quad(g, V3(x, 1.15, 1.68), V3(x, 1.15, 2.33), V3(x, 1.74, 2.3), V3(x, 1.74, 1.68), dark)
        }
        quad(g, V3(-0.8, 1.15, 2.44), V3(0.8, 1.15, 2.44), V3(0.78, 1.76, 2.35), V3(-0.78, 1.76, 2.35), dark)
        g.renderingOrder = 10
        for c in g.childNodes { c.renderingOrder = 10; c.castsShadow = false }
        p.addChildNode(g)
        return g
    }

    // MARK: - light bar + lights

    private func buildLightBar() {
        let bar = SCNNode()
        let y = (modelBody != nil ? 1.9 : PatrolCarRig.roofY) + 0.07
        let z: Float = 0.3
        SceneGeo.box(bar, 1.34, 0.05, 0.3, PatrolCarRig.trim, V3(0, y - 0.04, z), chamfer: 0.02)
        for sx: Float in [-1, 1] { SceneGeo.box(bar, 0.05, 0.08, 0.06, PatrolCarRig.trim, V3(sx * 0.5, y - 0.09, z)) }
        SceneGeo.box(bar, 0.6, 0.08, 0.26, MatLib.color(0x4A0909, rough: 0.12), V3(-0.33, y + 0.02, z), chamfer: 0.03)
        SceneGeo.box(bar, 0.6, 0.08, 0.26, MatLib.color(0x0A1648, rough: 0.12), V3(0.33, y + 0.02, z), chamfer: 0.03)
        SceneGeo.box(bar, 0.06, 0.07, 0.24, MatLib.color(0xE8E8E8, rough: 0.2), V3(0, y + 0.02, z))
        let flat = bar.flattenedClone()
        body.addChildNode(flat)
        // flash overlays (toggled)
        let red = MatLib.emissive(0xFF1E1E, intensity: 6), blue = MatLib.emissive(0x2A63FF, intensity: 7)
        for x: Float in [-0.48, -0.18] {
            let n = SceneGeo.box(body, 0.28, 0.09, 0.27, red, V3(x, y + 0.02, z), chamfer: 0.03)
            n.isHidden = true; n.castsShadow = false
            barRed.append(n)
        }
        for x: Float in [0.18, 0.48] {
            let n = SceneGeo.box(body, 0.28, 0.09, 0.27, blue, V3(x, y + 0.02, z), chamfer: 0.03)
            n.isHidden = true; n.castsShadow = false
            barBlue.append(n)
        }
        if quality != .low {
            let s = SCNNode()
            let l = SCNLight()
            l.type = .omni
            l.intensity = 1900
            l.attenuationStartDistance = 1
            l.attenuationEndDistance = 17
            l.castsShadow = false
            s.light = l
            s.simdPosition = V3(0, y + 0.3, z)
            s.isHidden = true
            body.addChildNode(s)
            strobe = s
        }
    }

    private func buildLights() {
        let dimHead = MatLib.color(0xE4E8EC, rough: 0.06, metal: 0.4)
        let dimTail = MatLib.color(0x6A0C0C, rough: 0.15)
        let s = SCNNode()
        for sx: Float in [-1, 1] {
            SceneGeo.box(s, 0.42, 0.13, 0.06, dimHead, V3(sx * 0.7, 0.98, -2.455), chamfer: 0.02)
            SceneGeo.box(s, 0.16, 0.34, 0.06, dimTail, V3(sx * 0.86, 1.06, 2.455), chamfer: 0.02)
            SceneGeo.box(s, 0.1, 0.06, 0.05, MatLib.color(0xD0D0D0, rough: 0.1), V3(sx * 0.86, 0.84, 2.46))
        }
        if modelBody == nil { body.addChildNode(s.flattenedClone()) }     // the model's texture has its own lamps
        let head = MatLib.emissive(0xFFF4DA, intensity: 3.2), tail = MatLib.emissive(0xFF1414, intensity: 1.4)
        let brake = MatLib.emissive(0xFF2222, intensity: 4), rev = MatLib.emissive(0xFFFFFF, intensity: 2.6)
        let o = lampOut
        for sx: Float in [-1, 1] {
            headOn.append(SceneGeo.box(body, 0.4, 0.12, 0.05, head, V3(sx * 0.7, 0.98, -2.47 - o), chamfer: 0.02))
            tailOn.append(SceneGeo.box(body, 0.15, 0.32, 0.05, tail, V3(sx * 0.86, 1.06, 2.47 + o), chamfer: 0.02))
            brakeOn.append(SceneGeo.box(body, 0.16, 0.33, 0.05, brake, V3(sx * 0.86, 1.06, 2.475 + o), chamfer: 0.02))
            reverseOn.append(SceneGeo.box(body, 0.1, 0.06, 0.05, rev, V3(sx * 0.86, 0.84, 2.47 + o)))
        }
        brakeOn.append(SceneGeo.box(body, 0.5, 0.04, 0.04, brake, V3(0, PatrolCarRig.roofY - 0.08, 2.4)))   // 3rd brake light
        for n in headOn + brakeOn + reverseOn { n.isHidden = true; n.castsShadow = false }
        for n in tailOn { n.castsShadow = false }
        if quality != .low {
            let b = SCNNode()
            let l = SCNLight()
            l.type = .spot
            l.intensity = 2600
            l.color = uiColor(0xFFF2DC)
            l.spotInnerAngle = 24
            l.spotOuterAngle = 62
            l.attenuationStartDistance = 3
            l.attenuationEndDistance = 42
            l.castsShadow = false
            b.light = l
            b.simdPosition = V3(0, 0.95, -2.5)
            b.eulerAngles.x = -0.13
            b.isHidden = true
            body.addChildNode(b)
            beam = b
        }
    }

    // MARK: - interior

    private func buildCabin() {
        let s = SCNNode()
        let P = PatrolCarRig.self
        // floor, door cards, headliner
        SceneGeo.box(s, 1.76, 0.04, 3.1, P.carpet, V3(0, 0.44, 0.65))
        for sx: Float in [-1, 1] {
            SceneGeo.box(s, 0.06, 0.66, 3.1, P.dash, V3(sx * 0.9, 0.79, 0.68))
            SceneGeo.box(s, 0.1, 0.05, 0.75, P.dashSoft, V3(sx * 0.85, 0.93, -0.05))           // arm rests
            SceneGeo.box(s, 0.1, 0.05, 0.6, P.dashSoft, V3(sx * 0.85, 0.93, 1.1))
            SceneGeo.box(s, 0.03, 0.08, 0.14, P.plasticGrey, V3(sx * 0.87, 1.02, -0.32))       // door handles
            // inner pillar trims (lighter, like the headliner)
            P.beam(s, V3(sx * 0.86, 1.15, -0.9), V3(sx * 0.8, 1.77, -0.26), 0.07, 0.07, P.liner)
            P.beam(s, V3(sx * 0.88, 1.15, 0.62), V3(sx * 0.83, 1.77, 0.62), 0.09, 0.13, P.liner)
            // sun visors
            let v = SceneGeo.box(s, 0.36, 0.02, 0.16, P.liner, V3(sx * 0.42, 1.75, -0.18), chamfer: 0.008)
            v.eulerAngles.x = 0.12
        }
        SceneGeo.box(s, 1.72, 0.03, 2.7, P.liner, V3(0, 1.79, 1.03))
        SceneGeo.box(s, 0.5, 0.04, 0.2, P.plasticGrey, V3(0, 1.765, -0.12))                      // overhead console
        // dashboard: lower dash, top pad, instrument hood, center stack, glovebox
        SceneGeo.box(s, 1.74, 0.36, 0.42, P.dash, V3(0, 0.9, -0.74), chamfer: 0.04)
        let pad = SceneGeo.box(s, 1.74, 0.07, 0.5, P.dashSoft, V3(0, 1.1, -0.72), chamfer: 0.03)
        pad.eulerAngles.x = 0.1
        SceneGeo.box(s, 0.46, 0.1, 0.18, P.dashSoft, V3(-0.38, 1.13, -0.53), chamfer: 0.03)     // gauge hood
        SceneGeo.box(s, 0.32, 0.4, 0.26, P.dash, V3(0, 0.82, -0.55), chamfer: 0.03)            // center stack
        SceneGeo.box(s, 0.2, 0.08, 0.02, P.plasticGrey, V3(0, 0.93, -0.418))                     // AC vents
        for x: Float in [-0.68, 0.68] { SceneGeo.box(s, 0.12, 0.06, 0.02, P.plasticGrey, V3(x, 1.02, -0.5)) }
        SceneGeo.box(s, 0.5, 0.16, 0.03, P.plasticGrey, V3(0.42, 0.88, -0.52), chamfer: 0.01)   // glovebox
        // radio (blue display) + the CAD laptop on its mount
        SceneGeo.box(s, 0.22, 0.05, 0.015, MatLib.emissive(0x2E7BFF, intensity: 1.2), V3(0, 1.0, -0.415))
        P.beam(s, V3(0.05, 0.92, -0.42), V3(0.1, 1.08, -0.3), 0.03, 0.03, P.plasticGrey)
        let lap = SCNNode()
        lap.simdPosition = V3(0.12, 1.1, -0.28)
        lap.eulerAngles.y = -0.55
        SceneGeo.box(lap, 0.34, 0.025, 0.24, P.dash, V3(0, 0, 0), chamfer: 0.01)
        let lid = SCNNode()
        lid.simdPosition = V3(0, 0.0, -0.11)
        lid.eulerAngles.x = 1.25
        SceneGeo.box(lid, 0.34, 0.012, 0.23, P.dash, V3(0, 0, -0.115))
        let screen = SceneGeo.plane(lid, 0.3, 0.19, P.unlit(P.cad, emissive: 0.8), V3(0, 0.008, -0.115))
        screen.eulerAngles.x = -.pi / 2
        lap.addChildNode(lid)
        s.addChildNode(lap)
        // a box of donuts on the passenger side of the dash + coffee in the cup holder (it's a mall cop car)
        let dn = SceneGeo.box(s, 0.32, 0.07, 0.3, P.unlit(P.donutBox), V3(0.5, 1.17, -0.78))
        dn.eulerAngles.y = 0.15
        SceneGeo.cyl(s, 0.04, 0.12, MatLib.color(0xF4F1EA, rough: 0.7), V3(0.04, 0.78, 0.0))
        SceneGeo.cyl(s, 0.042, 0.02, MatLib.color(0x2A2A2A, rough: 0.5), V3(0.04, 0.85, 0.0))
        // center console, shifter
        SceneGeo.box(s, 0.26, 0.24, 0.72, P.dash, V3(0, 0.6, 0.08), chamfer: 0.03)
        SceneGeo.cyl(s, 0.018, 0.12, P.plasticGrey, V3(0, 0.78, -0.18))
        SceneGeo.sphere(s, 0.03, P.trim, V3(0, 0.84, -0.18))
        // seats: front buckets + rear bench
        for (i, h) in [MallCar.seatHips[0], MallCar.seatHips[1]].enumerated() {
            _ = i
            SceneGeo.box(s, 0.5, 0.13, 0.52, P.seat, V3(h.x, h.y - 0.17, h.z - 0.06), chamfer: 0.05)
            let back = SceneGeo.box(s, 0.5, 0.68, 0.13, P.seat, V3(h.x, h.y + 0.2, h.z + 0.27), chamfer: 0.05)
            back.eulerAngles.x = 0.2
            SceneGeo.box(s, 0.26, 0.17, 0.1, P.seat, V3(h.x, h.y + 0.62, h.z + 0.38), chamfer: 0.04)
            SceneGeo.box(s, 0.5, 0.2, 0.4, P.carpet, V3(h.x, h.y - 0.33, h.z - 0.04))
        }
        let r = MallCar.seatHips[2]
        SceneGeo.box(s, 1.56, 0.13, 0.5, P.seat, V3(0, r.y - 0.17, r.z - 0.04), chamfer: 0.05)
        let rb = SceneGeo.box(s, 1.56, 0.66, 0.13, P.seat, V3(0, r.y + 0.2, r.z + 0.3), chamfer: 0.05)
        rb.eulerAngles.x = 0.18
        // the cage between the front and the back (you ride in the back like a suspect)
        let cage = SCNNode()
        SceneGeo.box(cage, 1.7, 0.05, 0.04, P.trim, V3(0, 1.72, 0.66))
        SceneGeo.box(cage, 1.7, 0.05, 0.04, P.trim, V3(0, 1.12, 0.66))
        for i in 0..<9 {
            let x = -0.8 + Float(i) * 0.2
            SceneGeo.box(cage, 0.012, 0.6, 0.012, P.chrome, V3(x, 1.42, 0.66))
        }
        for i in 0..<4 {
            SceneGeo.box(cage, 1.66, 0.012, 0.012, P.chrome, V3(0, 1.22 + Float(i) * 0.14, 0.66))
        }
        SceneGeo.box(cage, 1.7, 0.42, 0.03, P.dash, V3(0, 0.9, 0.7))            // lower partition
        s.addChildNode(cage)
        // rear-view mirror
        SceneGeo.box(s, 0.025, 0.08, 0.025, P.plasticGrey, V3(0, 1.73, -0.3))
        SceneGeo.box(s, 0.26, 0.07, 0.03, P.trim, V3(0, 1.67, -0.3), chamfer: 0.015)
        let mr = SceneGeo.box(s, 0.24, 0.055, 0.005, P.mirror, V3(0, 1.67, -0.284))
        mr.eulerAngles.y = .pi
        let flat = s.flattenedClone()
        cabin.addChildNode(flat)

        // gauges (live needle) under the hood, facing the driver
        let g = SCNNode()
        g.simdPosition = V3(-0.38, 1.07, -0.44)
        g.eulerAngles.x = -0.25
        SceneGeo.plane(g, 0.16, 0.16, P.unlit(P.gauge, emissive: 0.6), V3(-0.09, 0, 0))
        SceneGeo.plane(g, 0.11, 0.11, P.unlit(P.gauge, emissive: 0.6), V3(0.1, 0, 0))
        let nd = SCNNode()
        nd.simdPosition = V3(-0.09, 0, 0.004)
        let bar = SceneGeo.box(nd, 0.006, 0.062, 0.002, MatLib.emissive(0xFF3B2E, intensity: 1.5), V3(0, 0.031, 0))
        bar.castsShadow = false
        g.addChildNode(nd)
        needle = nd
        cabin.addChildNode(g)

        // steering column + wheel (tilt -> spinner)
        let c = VehSeats.wheelCenter
        PatrolCarRig.beam(cabin, c + V3(0, -0.08, -0.32), c + V3(0, -0.01, -0.03), 0.07, 0.07, P.dash)
        let tilt = SCNNode()
        tilt.simdPosition = c
        tilt.eulerAngles.x = MallCar.wheelTilt
        let sp = SCNNode()
        tilt.addChildNode(sp)
        SceneGeo.torus(sp, MallCar.wheelRadius, 0.021, P.dashSoft)
        SceneGeo.cyl(sp, 0.07, 0.05, P.dash, V3(0, 0.0, 0))                                  // hub (airbag)
        SceneGeo.box(sp, 0.38, 0.016, 0.04, P.dash, V3(0, 0, 0.0))                          // 9-3 spokes
        SceneGeo.box(sp, 0.04, 0.016, 0.18, P.dash, V3(0, 0, 0.09))                          // lower spoke
        SceneGeo.box(sp, 0.05, 0.018, 0.012, P.stripe, V3(0, 0.003, -MallCar.wheelRadius))   // top-center mark
        cabin.addChildNode(tilt)
        steering = sp
    }

    // MARK: - wheels (+ skid smoke)

    private func buildWheels(_ root: SCNNode) {
        let hasWheelModel = PropModels.patrolCarWheel() != nil
        for (i, (hub, front)) in PatrolCarRig.hubs.enumerated() {
            let holder = SCNNode()
            holder.simdPosition = hub
            let spinN = SCNNode()
            holder.addChildNode(spinN)
            if hasWheelModel, let w = PropModels.patrolCarWheel() {
                if hub.x > 0 { w.eulerAngles.y = .pi }
                spinN.addChildNode(w)
            } else {
                let t = SCNNode()
                let tire = SceneGeo.cyl(t, PatrolCarRig.wheelR, PatrolCarRig.wheelW, PatrolCarRig.rubber)
                tire.eulerAngles.z = .pi / 2
                let rimN = SceneGeo.cyl(t, PatrolCarRig.wheelR * 0.62, PatrolCarRig.wheelW + 0.01, PatrolCarRig.rim)
                rimN.eulerAngles.z = .pi / 2
                let cap = SceneGeo.cyl(t, PatrolCarRig.wheelR * 0.2, PatrolCarRig.wheelW + 0.03, PatrolCarRig.chrome)
                cap.eulerAngles.z = .pi / 2
                for k in 0..<5 {
                    let sp = SceneGeo.box(t, PatrolCarRig.wheelW + 0.02, 0.05, PatrolCarRig.wheelR * 1.15, PatrolCarRig.grille)
                    sp.eulerAngles.x = Float(k) * 2 * .pi / 5
                }
                spinN.addChildNode(t.flattenedClone())
            }
            root.addChildNode(holder)
            wheels.append((holder, spinN, front))
            if !front {
                let ps = PatrolCarRig.smokeSystem(quality)
                let e = SCNNode()
                e.simdPosition = V3(0, -0.25, 0.1)
                e.addParticleSystem(ps)
                holder.addChildNode(e)
                smoke.append(ps)
            }
            _ = i
        }
    }

    private static func smokeSystem(_ q: GraphicsQuality) -> SCNParticleSystem {
        let p = SCNParticleSystem()
        p.birthRate = 0
        p.particleImage = smokeImg
        p.particleLifeSpan = q == .low ? 0.9 : 1.4
        p.particleLifeSpanVariation = 0.4
        p.particleSize = 0.32
        p.particleSizeVariation = 0.12
        p.particleColor = UIColor(white: 0.86, alpha: 0.5)
        p.particleColorVariation = SCNVector4(0, 0, 0.05, 0.1)
        p.emitterShape = SCNSphere(radius: 0.14)
        p.birthLocation = .volume
        p.emittingDirection = SCNVector3(0, 1, 0.4)
        p.spreadingAngle = 55
        p.particleVelocity = 1.1
        p.particleVelocityVariation = 0.7
        p.acceleration = SCNVector3(0, 0.5, 0)
        p.dampingFactor = 1.2
        p.blendMode = .alpha
        p.sortingMode = .none
        p.isLightingEnabled = false
        p.isAffectedByGravity = false
        let grow = CAKeyframeAnimation()
        grow.values = [0.3, 1.1, 1.9]
        grow.keyTimes = [0, 0.4, 1]
        let fade = CAKeyframeAnimation()
        fade.values = [0.55, 0.35, 0]
        fade.keyTimes = [0, 0.5, 1]
        p.propertyControllers = [.size: SCNParticlePropertyController(animation: grow),
                                 .opacity: SCNParticlePropertyController(animation: fade)]
        return p
    }
}
