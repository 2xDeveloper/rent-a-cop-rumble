import SceneKit
import UIKit
import simd

// First-person view-model: your own two arms (uniform sleeves, hands with your skin tone, watch) and the taser in
// the right hand. Attached to the camera; the whole rig is shrunk toward the camera (scale 0.3) so it can never
// clip into walls while still depth-testing correctly against itself; it draws after the world.
// Animations: idle sway, walk/run bob, jab L/R, slap, grab reach + holding, throw, taser draw/aim/fire (recoil),
// tackle dive, cuffing, fixing/scrubbing/mopping, handlebar/steering when riding, wiggle when held.

final class FirstPersonArms: SCNNode {
    private enum Q {
        static let perArm = 8            // pitch, outward, twist, elbow, wrist, ox, oy, oz
        static let rigX = 16, rigY = 17, rigZ = 18, rigRoll = 19, taser = 20, mop = 21, foreRoll = 22
        static let n = 24
    }
    private static let kScale: Float = 0.3
    private let rig = SCNNode()
    private let upper = [SCNNode(), SCNNode()]
    private let fore = [SCNNode(), SCNNode()]
    private let hand = [SCNNode(), SCNNode()]
    private let taserNode = SCNNode()
    private let flash = SCNNode()
    private let dot = SCNNode()
    private let mopNode = SCNNode()
    private let cuffNode = SCNNode()
    private var openGeo: [SCNGeometry] = []
    private var fistGeo: [SCNGeometry] = []
    private var relaxGeo: [SCNGeometry] = []
    private var handMode = [0, 0]
    private let sp = CharSprings(Q.n)
    private let shoulderBase: [V3] = [V3(-0.36, -0.22, -0.19), V3(0.36, -0.22, -0.19)]

    private var phase: Float = 0
    private var cueKind: ActionKind = .cancel
    private var cueT: Float = 99
    private var cueSide = 1
    private var cueHolding = false
    private var lastSeq: UInt32 = 0
    private var absorbT: Float = 0
    private var time: Float = 0
    private var flashT: Float = 99
    private var haveSeq = false
    private var curAct: Act = .none

    init(look: Look, quality: GraphicsQuality) {
        super.init()
        name = "fpArms"
        let skin = Look.skins[Int(look.skin) % Look.skins.count]
        let sleeve = Look.uniformShirt
        addChildNode(rig)
        rig.simdScale = V3(FirstPersonArms.kScale, FirstPersonArms.kScale, FirstPersonArms.kScale)
        let mSleeve = FirstPersonArms.mat(sleeve, 0.85)
        let mSkin = FirstPersonArms.mat(skin, 0.55)
        let mBlack = FirstPersonArms.mat(0x141416, 0.4)
        let mSilver = FirstPersonArms.mat(0xC8C8CC, 0.3, 1)
        let mYellow = FirstPersonArms.mat(0xF2C230, 0.4)
        let mTrim = FirstPersonArms.mat(0x2A3A5C, 0.8)
        for a in 0..<2 {
            // no upper arm: it is always below / behind the camera in a real FPS viewmodel
            // forearm: skin, uniform sleeve rolled up to mid-forearm, watch on the left wrist
            let fb = CharMeshBuilder(materials: 5)
            fb.loft(CMShape.capsule(y0: -CD.foreArm, y1: 0.02, rb: 0.04, rt: 0.052, n: 4), segs: 14, mat: 0)
            fb.loft(CMShape.capsule(y0: -0.105, y1: 0.02, rb: 0.056, rt: 0.06, n: 4), segs: 14, mat: 1)
            fb.loft(CMShape.tube(y0: -0.135, y1: -0.095, rx: 0.063, rz: 0.063), segs: 14, mat: 4)
            if a == 0 {
                fb.loft(CMShape.tube(y0: -0.255, y1: -0.215, rx: 0.047, rz: 0.047), segs: 14, mat: 3)
                fb.loft(CMShape.box(y0: -0.012, y1: 0.012, rx: 0.026, rz: 0.026), segs: 12, exp: 2.5, mat: 2, xf: CMXf.make(0, -0.235, 0.05, rx: Float.pi / 2, ry: 0))
            }
            fore[a].geometry = fb.build([mSkin, mSleeve, mSilver, mBlack, mTrim])
            openGeo.append(FirstPersonArms.handGeo(side: a, fist: false, mat: mSkin))
            fistGeo.append(FirstPersonArms.handGeo(side: a, fist: true, mat: mSkin))
            relaxGeo.append(FirstPersonArms.relaxedHand(side: a, mat: mSkin))
            hand[a].geometry = relaxGeo[a]
            handMode[a] = 1
            upper[a].simdPosition = shoulderBase[a]
            fore[a].simdPosition = V3(0, -CD.upperArm, 0)
            hand[a].simdPosition = V3(0, -CD.foreArm, 0)
            rig.addChildNode(upper[a])
            upper[a].addChildNode(fore[a])
            fore[a].addChildNode(hand[a])
        }
        // taser (right hand)
        let tb = CharMeshBuilder(materials: 4)
        tb.loft(CMShape.box(y0: -0.29, y1: -0.04, rx: 0.036, rz: 0.04, cz: -0.032), segs: 10, exp: 4, mat: 0)
        tb.loft(CMShape.box(y0: -0.36, y1: -0.29, rx: 0.032, rz: 0.036, cz: -0.032), segs: 10, exp: 4, mat: 1)
        tb.loft(CMShape.box(y0: -0.145, y1: -0.125, rx: 0.038, rz: 0.042, cz: -0.032), segs: 10, exp: 4, mat: 1)
        tb.loft(CMShape.box(y0: -0.225, y1: -0.205, rx: 0.038, rz: 0.042, cz: -0.032), segs: 10, exp: 4, mat: 1)
        tb.loft(CMShape.box(y0: -0.16, y1: -0.04, rx: 0.026, rz: 0.03, cz: 0.012), segs: 8, exp: 4, mat: 1)
        for sx in [Float(-1), Float(1)] {
            tb.loft(CMShape.capsule(y0: -0.385, y1: -0.355, rb: 0.007, rt: 0.007, n: 2), segs: 6, mat: 2, xf: CMXf.make(sx * 0.014, 0, -0.032))
        }
        tb.loft(CMShape.box(y0: -0.3, y1: -0.04, rx: 0.037, rz: 0.012, cz: -0.066), segs: 8, exp: 4, mat: 3)
        taserNode.geometry = tb.build([mYellow, mBlack, mSilver, FirstPersonArms.mat(0xE8A010, 0.4)])
        taserNode.simdPosition = V3(0, -0.02, 0)
        hand[1].addChildNode(taserNode)
        // muzzle flash + laser dot
        let fm = SCNMaterial()
        fm.lightingModel = .constant
        fm.diffuse.contents = uiColor(0xFFF2B0)
        fm.emission.contents = uiColor(0xFFF2B0)
        fm.blendMode = .add
        fm.isDoubleSided = true
        fm.writesToDepthBuffer = false
        let fp = SCNPlane(width: 0.22, height: 0.22)
        fp.firstMaterial = fm
        flash.geometry = fp
        flash.simdPosition = V3(0, -0.42, -0.032)
        flash.eulerAngles = SCNVector3(0, 0, 0)
        flash.simdScale = V3(0.001, 0.001, 0.001)
        let bc = SCNBillboardConstraint()
        flash.constraints = [bc]
        taserNode.addChildNode(flash)
        let ds = SCNSphere(radius: 0.012)
        let dm = SCNMaterial()
        dm.lightingModel = .constant
        dm.diffuse.contents = uiColor(0xFF2020)
        dm.emission.contents = uiColor(0xFF4040)
        dm.readsFromDepthBuffer = false
        dm.writesToDepthBuffer = false
        ds.firstMaterial = dm
        dot.geometry = ds
        dot.simdPosition = V3(0, 0, -2.2)
        dot.isHidden = true
        dot.renderingOrder = 2000
        addChildNode(dot)
        // mop (camera space, drawn when mopping)
        let mb = CharMeshBuilder(materials: 3)
        let a0 = V3(0.10, -0.38, -0.42), c0 = V3(0.0, -1.5, -1.32)
        mb.loft(CMShape.capsule(y0: 0, y1: simd_length(c0 - a0), rb: 0.014, rt: 0.014, n: 2), segs: 8, mat: 0, xf: CMXf.along(a0, c0))
        mb.loft(CMShape.box(y0: -0.04, y1: 0.04, rx: 0.16, rz: 0.08), segs: 10, exp: 3, mat: 1, xf: CMXf.make(0, -1.52, -1.35))
        mb.loft(CMShape.box(y0: 0.0, y1: 0.06, rx: 0.17, rz: 0.09), segs: 10, exp: 3, mat: 2, xf: CMXf.make(0, -1.56, -1.35, rx: Float.pi))
        mopNode.geometry = mb.build([FirstPersonArms.mat(0xB5936A, 0.6), FirstPersonArms.mat(0xE8E4D6, 0.95), FirstPersonArms.mat(0x2F7DE1, 0.5)])
        mopNode.isHidden = true
        rig.addChildNode(mopNode)
        // cuffs (left hand)
        let cb = CharMeshBuilder(materials: 1)
        for sx in [Float(-1), Float(1)] {
            cb.loft(CMShape.box(y0: -0.012, y1: 0.012, rx: 0.04, rz: 0.04), segs: 14, exp: 2, mat: 0, xf: CMXf.make(sx * 0.07, -0.15, 0, rz: Float.pi / 2))
        }
        cb.loft(CMShape.capsule(y0: -0.04, y1: 0.04, rb: 0.006, rt: 0.006, n: 2), segs: 6, mat: 0, xf: CMXf.make(0, -0.15, 0, rz: Float.pi / 2))
        cuffNode.geometry = cb.build([mSilver])
        cuffNode.isHidden = true
        hand[0].addChildNode(cuffNode)
        // a soft light that only touches the arms (bit 8), so they are never dark in a dim corner
        let armLight = SCNNode()
        let al = SCNLight()
        al.type = .directional
        al.intensity = 520
        al.color = uiColor(0xFFF6EA)
        al.categoryBitMask = 1 << 8
        armLight.light = al
        armLight.eulerAngles = SCNVector3(-0.7, 0.35, 0)
        addChildNode(armLight)
        finalize(rig)
        configureSprings()
        for a in 0..<2 { restTargets(a) }
        sp.t[Q.taser] = 1
        sp.snap()
    }

    required init?(coder: NSCoder) { nil }

    private func finalize(_ n: SCNNode) {
        n.categoryBitMask = 1 | (1 << 8)
        if let g = n.geometry {
            n.castsShadow = false
            n.renderingOrder = 1000
            _ = g
        }
        for c in n.childNodes { finalize(c) }
    }

    private static func mat(_ hex: UInt32, _ rough: CGFloat = 0.6, _ metal: CGFloat = 0) -> SCNMaterial {
        let m = SCNMaterial()
        m.lightingModel = .physicallyBased
        m.diffuse.contents = uiColor(hex)
        m.roughness.contents = rough
        m.metalness.contents = metal
        return m
    }

    private static func handGeo(side: Int, fist: Bool, mat: SCNMaterial) -> SCNGeometry {
        let b = CharMeshBuilder(materials: 1)
        let inward: Float = side == 0 ? 1 : -1
        b.loft(CMShape.sphere(rx: 0.052, ry: fist ? 0.05 : 0.06, rz: 0.034, n: 5), segs: 12, mat: 0, xf: CMXf.make(0, -0.065, 0))
        if fist {
            for i in 0..<4 {
                let x = (Float(i) - 1.5) * 0.026
                b.loft(CMShape.sphere(rx: 0.014, ry: 0.016, rz: 0.015, n: 3), segs: 8, mat: 0, xf: CMXf.make(x, -0.115, -0.026))
                b.loft(CMShape.capsule(y0: 0, y1: 0.028, rb: 0.0125, rt: 0.0125, n: 2), segs: 8, mat: 0, xf: CMXf.along(V3(x, -0.115, -0.028), V3(x, -0.085, -0.052)))
            }
            b.loft(CMShape.capsule(y0: 0, y1: 0.07, rb: 0.016, rt: 0.014, n: 2), segs: 8, mat: 0, xf: CMXf.along(V3(inward * 0.05, -0.04, -0.03), V3(inward * 0.005, -0.1, -0.052)))
        } else {
            for i in 0..<4 {
                let x = (Float(i) - 1.5) * 0.026
                let len: Float = i == 1 ? 0.075 : (i == 3 ? 0.055 : 0.068)
                b.loft(CMShape.capsule(y0: 0, y1: len, rb: 0.0115, rt: 0.0115, n: 2), segs: 8, mat: 0, xf: CMXf.along(V3(x, -0.115, -0.005), V3(x, -0.115 - len * 0.92, -0.005 - len * 0.4)))
            }
            b.loft(CMShape.capsule(y0: 0, y1: 0.06, rb: 0.016, rt: 0.014, n: 2), segs: 8, mat: 0, xf: CMXf.along(V3(inward * 0.05, -0.04, -0.012), V3(inward * 0.075, -0.09, -0.04)))
        }
        return b.build([mat])
    }

    /// A loose, slightly curled hand (idle pose).
    private static func relaxedHand(side: Int, mat: SCNMaterial) -> SCNGeometry {
        let b = CharMeshBuilder(materials: 1)
        let inward: Float = side == 0 ? 1 : -1
        b.loft(CMShape.sphere(rx: 0.052, ry: 0.058, rz: 0.034, n: 5), segs: 12, mat: 0, xf: CMXf.make(0, -0.065, 0))
        for i in 0..<4 {
            let x = (Float(i) - 1.5) * 0.026
            let len: Float = i == 1 ? 1.08 : (i == 3 ? 0.84 : 1)
            let a0 = V3(x, -0.118, -0.008)
            let a1 = a0 + V3(0, -0.04, -0.036) * len
            let a2 = a1 + V3(0, -0.006, -0.036) * len
            b.loft(CMShape.capsule(y0: 0, y1: simd_length(a1 - a0), rb: 0.0118, rt: 0.0118, n: 2), segs: 8, mat: 0, xf: CMXf.along(a0, a1))
            b.loft(CMShape.capsule(y0: 0, y1: simd_length(a2 - a1), rb: 0.0112, rt: 0.0108, n: 2), segs: 8, mat: 0, xf: CMXf.along(a1, a2))
        }
        b.loft(CMShape.capsule(y0: 0, y1: 0.06, rb: 0.016, rt: 0.014, n: 2), segs: 8, mat: 0,
               xf: CMXf.along(V3(inward * 0.05, -0.04, -0.016), V3(inward * 0.062, -0.09, -0.046)))
        return b.build([mat])
    }

    private func configureSprings() {
        for i in 0..<Q.n { sp.k[i] = 90; sp.z[i] = 0.45 }
        for a in 0..<2 {
            let b = a * Q.perArm
            for j in 0..<5 { sp.k[b + j] = 110; sp.z[b + j] = 0.42 }
            for j in 5..<8 { sp.k[b + j] = 150; sp.z[b + j] = 0.5 }
        }
        sp.k[Q.rigX] = 80; sp.k[Q.rigY] = 80; sp.k[Q.rigZ] = 120; sp.k[Q.rigRoll] = 70
        sp.k[Q.taser] = 160; sp.z[Q.taser] = 0.6
        sp.k[Q.mop] = 100
    }

    // MARK: public

    func update(local: LocalView, dt: Float, time t: Double) {
        let d = clampf(dt, 0.0005, 0.05)
        time = Float(t.truncatingRemainder(dividingBy: 4096))
        cueT += d
        absorbT -= d
        // my skinned body is visible in first person (mocap arms): this viewmodel is only the fallback
        if CharHeadCam.bodyActive { isHidden = true; lastSeq = local.armsCueSeq; haveSeq = true; return }
        if !haveSeq { lastSeq = local.armsCueSeq; haveSeq = true }
        if local.armsCueSeq != lastSeq {
            lastSeq = local.armsCueSeq
            if absorbT > 0 { absorbT = 0 } else { play(local.armsCue, holding: local.holding != 0) }
        }
        computeTargets(local, d)
        var km: Float = 1
        if cueT < cueDuration(cueKind) && (cueKind == .punch || cueKind == .slap || cueKind == .taser || cueKind == .grab || cueKind == .suplex) { km = 3.2 }
        sp.step(d, kMul: km)
        write(local)
    }

    /// A button was pressed: play its arm animation at once (no waiting for the host).
    func cue(_ k: ActionKind) {
        absorbT = 0.35
        play(k, holding: nil)
    }

    // MARK: cues

    private func play(_ k: ActionKind, holding: Bool?) {
        if k == .cancel { return }
        cueKind = k
        cueT = 0
        if k == .punch { cueSide = 1 - cueSide }
        if let h = holding { cueHolding = h }
        if k == .taser { flashT = 0 }
        if holding == nil { cueHolding = curHolding }
    }
    private var curHolding = false

    private func cueDuration(_ k: ActionKind) -> Float {
        switch k {
        case .punch: return 0.34
        case .slap: return 0.5
        case .grab: return cueHolding ? 0.5 : 0.42
        case .tackle: return 0.6
        case .taser: return 0.38
        case .suplex: return 0.75
        case .context: return 0.45
        case .wiggle: return 0.25
        case .jump: return 0.28
        case .horn: return 0.22
        case .emote: return 1.0
        default: return 0
        }
    }

    private func punchEnv(_ t: Float) -> Float {
        if t < 0.06 { return -0.35 * (t / 0.06) }
        if t < 0.14 { return lerpf(-0.35, 1, (t - 0.06) / 0.08) }
        if t < 0.34 { return lerpf(1, 0, (t - 0.14) / 0.20) }
        return 0
    }

    // MARK: targets

    private func arm(_ a: Int, _ p: Float, _ o: Float, _ tw: Float, _ el: Float, _ wr: Float = 0) {
        let b = a * Q.perArm
        sp.t[b] = p; sp.t[b + 1] = o; sp.t[b + 2] = tw; sp.t[b + 3] = el; sp.t[b + 4] = wr
    }
    private func off(_ a: Int, _ x: Float, _ y: Float, _ z: Float) {
        let b = a * Q.perArm
        sp.t[b + 5] = x; sp.t[b + 6] = y; sp.t[b + 7] = z
    }
    private func restTargets(_ a: Int) {
        if a == 0 { arm(0, 0.74, -0.30, 0.1, 1.30, -0.30) } else { arm(1, 0.8, -0.38, -0.1, 1.22, -0.5) }
        off(a, 0, 0, 0)
        sp.t[Q.foreRoll + a] = a == 0 ? -2.7 : 0
    }

    private func computeTargets(_ l: LocalView, _ dt: Float) {
        let t = time
        curAct = l.act
        curHolding = l.holding != 0
        restTargets(0); restTargets(1)
        sp.t[Q.rigX] = 0; sp.t[Q.rigY] = 0; sp.t[Q.rigZ] = 0; sp.t[Q.rigRoll] = 0
        sp.t[Q.mop] = 0
        var taserOn: Float = 1
        var useFist = [false, false]
        var aim = false
        let moving = smooth01((l.speed - 0.15) / 0.6)
        let spd = l.speed
        if spd > 0.1 { phase = fmodf(phase + dt * 2 * Float.pi * (0.55 + 0.28 * spd), 2 * Float.pi) }
        // idle sway + walk bob (applied first, everything else layers on top)
        let sway = (1 - moving)
        sp.t[Q.rigY] += 0.006 * sin(t * 1.7) * sway + 0.012 * abs(sin(phase)) * moving * min(spd / 4, 1.4)
        sp.t[Q.rigX] += 0.004 * sin(t * 1.1) * sway + 0.008 * cos(phase) * moving
        let swingAmp = min(0.05 + 0.04 * spd, 0.35) * moving
        sp.t[0] += -swingAmp * sin(phase); sp.t[Q.perArm] += swingAmp * sin(phase)
        if spd > 4.5 {
            sp.t[3] += 0.25; sp.t[Q.perArm + 3] += 0.25
        }
        sp.t[Q.rigRoll] += 0.01 * sin(phase) * moving
        // persistent states
        if l.pose == .held {
            let w = time * 16
            arm(0, 2.2 + 0.5 * sin(w), 0.4 + 0.4 * sin(w * 0.7), 0, 0.6)
            arm(1, 2.2 - 0.5 * sin(w), 0.4 - 0.4 * sin(w * 0.7), 0, 0.6)
            sp.t[Q.rigRoll] = 0.04 * sin(w * 0.8)
            taserOn = 0
            useFist = [true, true]
        } else if l.veh != 0 {
            arm(0, 1.0, 0.18, 0, 0.62, -0.2)
            arm(1, 1.0, 0.18, 0, 0.62, -0.2)
            off(0, 0, 0.0, 0); off(1, 0, 0.0, 0)
            sp.t[Q.rigX] += 0.006 * sin(t * 6) * min(abs(l.speed) / 6, 1)
            useFist = [true, true]
            taserOn = 0
        } else if l.holding != 0 && cueT >= cueDuration(cueKind) {
            let w = 0.012 * sin(t * 13)
            arm(0, 1.25 + w, -0.28, 0.1, 0.85, -0.1)
            arm(1, 1.25 - w, -0.28, -0.1, 0.85, -0.1)
            useFist = [true, true]
            taserOn = 0
        } else {
            switch l.act {
            case .taser:
                aim = true
                arm(1, 1.4, -0.06, 0, 0.12, -0.05)
                arm(0, 1.36, -0.36, 0.2, 0.2, 0.0)
            case .fix:
                arm(1, 1.35 + 0.06 * sin(t * 13), -0.2, -0.3 * sin(t * 13), 0.7, 0.2 * sin(t * 26))
                arm(0, 1.3, -0.25, 0.3, 0.8, 0)
                taserOn = 0
            case .scrub:
                let s = sin(t * 15)
                arm(0, 1.05 + 0.2 * s, -0.25, 0, 1.0, 0.2 * s)
                arm(1, 1.05 - 0.2 * s, -0.25, 0, 1.0, -0.2 * s)
                sp.t[Q.rigY] -= 0.01
                taserOn = 0
                useFist = [true, true]
            case .mop:
                sp.t[Q.mop] = 1
                let s = sin(t * 3.2)
                arm(0, 0.85, -0.3, 0.2, 0.95, 0)
                arm(1, 0.78, -0.1, -0.2, 0.95, 0)
                off(0, 0.06 * s, 0, 0); off(1, 0.06 * s, 0, 0)
                taserOn = 0
                useFist = [true, true]
            case .cuff:
                let s = sin(t * 17)
                arm(0, 1.1, -0.35, 0.3, 0.9, 0.1 * s)
                arm(1, 1.1, -0.35, -0.3, 0.9, -0.1 * s)
                taserOn = 0
                useFist = [true, true]
            case .throwing, .grab:
                taserOn = 0
            default: break
            }
        }
        // cue overrides
        let dur = cueDuration(cueKind)
        if cueT < dur {
            let c = cueT
            switch cueKind {
            case .punch:
                let e = punchEnv(c)
                let side = cueSide
                let guardP: Float = 1.0, guardE: Float = 1.9
                arm(1 - side, guardP, -0.15, 0, guardE, 0.2)
                // strike
                let p: Float = e >= 0 ? lerpf(guardP, 1.5, e) : guardP + e * 0.5
                let el: Float = e >= 0 ? lerpf(guardE, 0.2, e) : guardE - e * 0.5
                arm(side, p, e >= 0 ? lerpf(-0.1, -0.12, e) : -0.1, 0, el, 0)
                sp.t[side * Q.perArm + 7] = -0.05 * max(e, 0)
                sp.t[Q.rigZ] = -0.03 * max(e, 0)
                sp.t[Q.rigRoll] = (side == 0 ? 0.03 : -0.03) * max(e, 0)
                useFist = [true, true]
                if side == 1 { taserOn = 0 }
            case .slap:
                var o: Float = 1.0
                if c >= 0.14 { o = lerpf(1.0, -1.2, saturate((c - 0.14) / 0.16)) }
                if c > 0.3 { o = lerpf(-1.2, -0.1, saturate((c - 0.3) / 0.2)) }
                arm(1, 1.25, o, 0, c < 0.14 ? 1.0 : 0.45, 0)
                arm(0, 0.8, -0.15, 0, 1.2, 0)
                sp.t[Q.rigRoll] = 0.04 * (o > 0 ? -1 : 1) * min(abs(o), 1) * 0.5
                taserOn = 0
            case .grab:
                if cueHolding {
                    // throw: arms up and back, then whip forward
                    var p: Float = 1.25
                    if c < 0.14 { p = lerpf(1.25, 2.5, c / 0.14) } else if c < 0.26 { p = lerpf(2.5, 0.9, (c - 0.14) / 0.12) } else { p = lerpf(0.9, 1.1, saturate((c - 0.26) / 0.24)) }
                    arm(0, p, -0.2, 0, 0.5, 0)
                    arm(1, p, -0.2, 0, 0.5, 0)
                    sp.t[Q.rigZ] = c > 0.14 && c < 0.3 ? -0.04 : 0
                    useFist = [c < 0.26, c < 0.26]
                } else {
                    let r = smooth01(c / 0.18)
                    arm(0, lerpf(0.7, 1.45, r), lerpf(-0.08, 0.28, r), 0, lerpf(1.2, 0.3, r), 0)
                    arm(1, lerpf(0.7, 1.45, r), lerpf(-0.05, 0.28, r), 0, lerpf(1.1, 0.3, r), 0)
                    useFist = [c > 0.26, c > 0.26]
                    sp.t[Q.rigZ] = -0.02 * r
                }
                taserOn = 0
            case .tackle:
                let r = smooth01(c / 0.2)
                arm(0, 1.5, lerpf(0, 0.7, r), 0, 0.2, 0)
                arm(1, 1.5, lerpf(0, 0.7, r), 0, 0.2, 0)
                sp.t[Q.rigZ] = -0.05 * r
                sp.t[Q.rigY] = -0.04 * r
                taserOn = 0
            case .taser:
                aim = true
                let rec = max(0, 1 - c / 0.14)
                arm(1, 1.4 + 0.42 * rec, -0.06, 0, 0.12 + 0.3 * rec, -0.2 * rec)
                arm(0, 1.36, -0.36, 0.2, 0.2, 0)
                sp.t[Q.rigZ] = 0.05 * rec
                sp.t[Q.rigY] = 0.012 * rec
                sp.t[1 * Q.perArm + 7] = 0.05 * rec
            case .suplex:
                var p: Float
                if c < 0.3 { p = lerpf(1.2, 2.7, c / 0.3) } else { p = lerpf(2.7, 0.7, saturate((c - 0.3) / 0.2)) }
                if c > 0.5 { p = lerpf(0.7, 1.1, saturate((c - 0.5) / 0.25)) }
                arm(0, p, -0.15, 0, 0.5, 0)
                arm(1, p, -0.15, 0, 0.5, 0)
                useFist = [true, true]
                taserOn = 0
            case .context:
                let r = sin(min(c / 0.45, 1) * Float.pi)
                arm(1, 1.0 + 0.4 * r, -0.12, 0, 1.0 - 0.5 * r, 0)
                sp.t[1 * Q.perArm + 7] = -0.05 * r
                taserOn = 0
            case .wiggle:
                let w = c * 60
                arm(0, 1.8 + 0.4 * sin(w), 0.3 * sin(w * 0.8), 0, 0.6, 0)
                arm(1, 1.8 - 0.4 * sin(w), -0.3 * sin(w * 0.8), 0, 0.6, 0)
                useFist = [true, true]
                taserOn = 0
            case .jump:
                let r = sin(min(c / 0.28, 1) * Float.pi)
                sp.t[0] += 0.25 * r; sp.t[Q.perArm] += 0.25 * r
                sp.t[Q.rigY] += 0.02 * r
            case .horn:
                let r = sin(min(c / 0.22, 1) * Float.pi)
                arm(0, 1.0 + 0.2 * r, 0.15, 0, 0.62 - 0.2 * r, -0.2)
            case .emote:
                arm(1, 1.9, -0.05, 0, 0.9 + 0.5 * sin(c * 14), 0)
                taserOn = 0
            default: break
            }
        }
        // forearm roll (back of the left hand toward you) only while that arm is idle
        let leftFree = (l.act == .none || l.act == .taser) && l.holding == 0 && l.pose != .held && l.veh == 0 && cueT >= dur && l.act != .taser
        if !leftFree { sp.t[Q.foreRoll] = 0 }
        sp.t[Q.foreRoll + 1] = 0
        if taserOn > 0.5 { useFist[1] = true }
        sp.t[Q.taser] = taserOn
        let idleHands = cueT >= cueDuration(cueKind)
        for a in 0..<2 {
            let mode = useFist[a] ? 2 : (idleHands ? 1 : 0)
            if handMode[a] != mode {
                handMode[a] = mode
                hand[a].geometry = mode == 2 ? fistGeo[a] : (mode == 1 ? relaxGeo[a] : openGeo[a])
            }
        }
        if flashT < 0.09 { flashT += dt }
        dot.isHidden = !(aim && sp.p[Q.taser] > 0.5)
        mopNode.isHidden = sp.p[Q.mop] < 0.05
        cuffNode.isHidden = l.act != .cuff
    }

    private func write(_ l: LocalView) {
        for a in 0..<2 {
            let b = a * Q.perArm
            upper[a].simdOrientation = charArmQuat(pitch: sp.p[b], outward: sp.p[b + 1], twist: sp.p[b + 2], side: a)
            upper[a].simdPosition = shoulderBase[a] + V3(sp.p[b + 5], sp.p[b + 6], sp.p[b + 7])
            fore[a].simdOrientation = cqx(sp.p[b + 3]) * cqy(sp.p[Q.foreRoll + a])
            hand[a].simdOrientation = cqx(sp.p[b + 4])
        }
        let k = FirstPersonArms.kScale
        rig.simdPosition = V3(sp.p[Q.rigX], sp.p[Q.rigY], sp.p[Q.rigZ]) * k
        rig.simdOrientation = cqz(sp.p[Q.rigRoll])
        let ts = max(sp.p[Q.taser], 0.001)
        taserNode.simdScale = V3(ts, ts, ts) * 0.85
        taserNode.isHidden = ts < 0.05
        // muzzle flash
        let f: Float = flashT < 0.09 ? 1 - flashT / 0.09 : 0
        let fs = max(0.001, f * 1.6)
        flash.simdScale = V3(fs, fs, fs)
        // mop sweeps in front of you
        mopNode.simdOrientation = cqy(0.22 * sin(time * 3.2)) * cqz(0.0)
    }
}
