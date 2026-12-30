import SceneKit
import UIKit
import simd

// Procedural animation targets for CharacterNode (poses + act layers) and the node writer.
// Conventions: arm pitch > 0 swings the arm forward; "outward" spreads it away from the body (right-arm convention,
// mirrored for the left); leg hip pitch > 0 swings the leg forward; knee > 0 bends the shin backward.

extension CharacterNode {
    // MARK: small helpers

    func setArm(_ side: Int, _ pitch: Float, _ out: Float, _ tw: Float, _ el: Float) {
        let b = side == 0 ? Ch.aL : Ch.aR
        sp.t[b] = pitch; sp.t[b + 1] = out; sp.t[b + 2] = tw; sp.t[b + 3] = el
    }
    func setLegRaw(_ side: Int, hip: Float, out: Float, knee: Float) {
        let b = side == 0 ? Ch.lL : Ch.lR
        sp.t[b] = hip; sp.t[b + 1] = out; sp.t[b + 2] = knee
    }
    /// Two-bone leg solver: foot `f` m in front of the hip, `h` m below it.
    func setLegIK(_ side: Int, f: Float, h: Float, out: Float) {
        let a: Float = CD.thigh, b: Float = CD.shin
        var d = (f * f + h * h).squareRoot()
        d = min(d, CD.reach)
        d = max(d, 0.25)
        let alpha = atan2(f, max(h, 0.05))
        let cosB = clampf((a * a + d * d - b * b) / (2 * a * d), -1, 1)
        let cosG = clampf((a * a + b * b - d * d) / (2 * a * b), -1, 1)
        setLegRaw(side, hip: alpha + acos(cosB), out: out, knee: Float.pi - acos(cosG))
    }
    func sitLegs() {
        sp.t[Ch.drop] = -0.365
        setLegRaw(0, hip: 1.35, out: 0.06, knee: 1.35)
        setLegRaw(1, hip: 1.35, out: 0.06, knee: 1.35)
    }
    func stanceLegs(drop: Float, front: Float, back: Float, out: Float = 0.1) {
        sp.t[Ch.drop] = drop
        setLegIK(0, f: front, h: 0.80 + drop, out: out)
        setLegIK(1, f: back, h: 0.80 + drop, out: out)
    }
    func vehicleKind(_ id: VehID) -> VehKind? {
        if id == vehIdCache, let k = vehKindCache { return k }
        guard let p = parent else { return nil }
        for c in p.childNodes {
            if let v = c as? VehicleNode, v.vehId == id { vehIdCache = id; vehKindCache = v.kind; return v.kind }
        }
        return nil
    }

    // MARK: targets

    func computeTargets(_ s: CharSnap, dt: Float, t: Float) {
        if firstFrame { phase = fmodf(seed, 6.283) }
        kMulArms = 1
        stiffMode = false
        jitter = 0
        spinAngle = 0
        faceExpr = 0
        for i in 0..<10 { sp.t[i] = 0 }
        sp.t[Ch.sway] = 0
        sp.t[Ch.fwd] = 0
        setArm(0, 0.05, 0.10, 0, 0.18)
        setArm(1, 0.05, 0.10, 0, 0.18)
        if s.pose != lastPose { onPoseChange(s) }
        if s.act != lastAct { onActChange(s) }
        switch s.pose {
        case .stand: poseStand(s, dt: dt, t: t)
        case .stagger: poseStagger(s, dt: dt, t: t)
        case .tased: poseTased(s, t: t)
        case .held: poseHeld(s, t: t)
        case .cuffed: poseCuffed(s, dt: dt, t: t)
        case .sit: poseSit(s, t: t)
        case .ride: poseRide(s, t: t)
        case .dive: poseDive(s, t: t)
        case .pinned: posePinned(s, t: t)
        case .pinning: posePinning(s, t: t)
        case .swim: poseSwim(s, t: t)
        case .getUp: poseGetUp(s, t: t)
        case .down, .gone: poseStand(s, dt: dt, t: t)
        // grapples: procedural fallback until the mocap runtime plays the real clips
        case .clinch, .clinched, .crouch: poseStand(s, dt: dt, t: t)
        case .takedown: poseDive(s, t: t)
        case .takenDown, .sideBottom, .mountBottom, .backBottom: posePinned(s, t: t)
        case .sideTop, .mountTop, .backTop: posePinning(s, t: t)
        }
        switch s.pose {
        case .stand, .stagger, .sit, .ride, .swim: applyAct(s, t: t)
        default: break
        }
        if s.flags.contains(.dazed) && s.pose != .tased {
            faceExpr = 6
            sp.t[Ch.hYaw] += 0.3 * sin(t * 3 + seed)
            sp.t[Ch.hRoll] += 0.2 * sin(t * 2.3)
            sp.t[Ch.tRoll] += 0.06 * sin(t * 3.4)
        }
        // arm stiffness for snappy strikes
        let km: Float = kMulArms
        for b in [Ch.aL, Ch.aR] {
            for j in 0..<4 { sp.k[b + j] = 85 * km; sp.z[b + j] = km > 1 ? 0.62 : 0.36 }
        }
    }

    func onPoseChange(_ s: CharSnap) {
        switch s.pose {
        case .stagger:
            sp.v[Ch.hPitch] -= 11
            sp.v[Ch.tLean] -= 4.5
            sp.v[Ch.aL] += 7; sp.v[Ch.aR] += 7
            sp.v[Ch.aL + 1] += 5; sp.v[Ch.aR + 1] += 5
        case .getUp: sp.v[Ch.tLean] += 2
        default: break
        }
        if lastPose == .down { needsSnap = true }
    }

    func onActChange(_ s: CharSnap) {
        switch s.act {
        case .punchL: sp.v[Ch.tYaw] -= 7
        case .punchR: sp.v[Ch.tYaw] += 7
        case .slap: sp.v[Ch.tYaw] += 6
        case .throwing: sp.v[Ch.tLean] += 3
        case .taser: sp.v[Ch.aR] += 5; sp.v[Ch.hPitch] += 2
        default: break
        }
    }

    // MARK: poses

    func poseStand(_ s: CharSnap, dt: Float, t: Float) {
        let spd = s.speed
        let kid = arch == .kid, elder = arch == .elder, walker = arch == .mallWalker
        let hz = (0.55 + 0.28 * spd) * (kid ? 1.25 : 1)
        if spd > 0.12 { phase = fmodf(phase + dt * 2 * Float.pi * hz, 2 * Float.pi) }
        let walk = smooth01((spd - 0.12) / 0.5)
        let stride: Float = elder ? 0.6 : (kid ? 0.8 : 1.0)
        let A = min(spd / (2 * Float.pi * hz) * 1.05, 0.32) * walk * stride
        let ph = phase
        let fL = A * sin(ph), fR = -A * sin(ph)
        let liftAmp = walk * min(0.025 + 0.012 * spd, 0.10)
        let lL = max(0, cos(ph)) * liftAmp, lR = max(0, -cos(ph)) * liftAmp
        let fmax = max(abs(fL), abs(fR))
        let hNeed = max(0.3, CD.reach * CD.reach - fmax * fmax).squareRoot()
        var drop = hNeed - 0.80 - 0.010 * spd * walk
        if elder { drop -= 0.03 }
        let wide: Float = 0.03 + 0.05 * (1 - walk)
        sp.t[Ch.drop] = drop
        setLegIK(0, f: fL, h: 0.80 + drop - lL, out: wide)
        setLegIK(1, f: fR, h: 0.80 + drop - lR, out: wide)
        var armAmp = min(0.16 + 0.085 * spd, 0.85) * walk
        if elder { armAmp *= 0.5 }
        if walker { armAmp *= 1.6 }
        let elb: Float = 0.18 + min(0.2 * spd, 1.3) * walk + (walker ? 0.5 * walk : 0)
        let panic: Float = s.flags.contains(.fleeing) ? 0.25 : 0
        setArm(0, 0.05 - armAmp * sin(ph), 0.10 + 0.05 * walk + panic, 0, elb + panic)
        setArm(1, 0.05 + armAmp * sin(ph), 0.10 + 0.05 * walk + panic, 0, elb + panic)
        sp.t[Ch.tYaw] = 0.13 * sin(ph) * walk
        sp.t[Ch.yaw] = -0.07 * sin(ph) * walk
        sp.t[Ch.tRoll] = 0.04 * cos(ph) * walk
        var lean: Float = min(0.02 + 0.028 * spd, 0.22) * walk
        if elder { lean += 0.18 }
        // acceleration lean + sideways sway
        let f = fwd(s.yaw)
        let af = simd_dot(accel, f)
        let rt = V3(cos(s.yaw), 0, -sin(s.yaw))
        let al = simd_dot(accel, rt)
        lean += clampf(af * 0.012, -0.22, 0.22)
        sp.t[Ch.tRoll] += clampf(-al * 0.01, -0.15, 0.15)
        let idle = 1 - walk
        lean += idle * 0.012 * sin(t * 1.9 + seed)
        sp.t[Ch.tLean] = lean
        sp.t[Ch.sway] = idle * 0.01 * sin(t * 0.55 + seed)
        sp.t[Ch.roll] = idle * 0.02 * sin(t * 0.55 + seed)
        // head: wander when idle, level when running; guards aim with the camera pitch
        let n = sin(t * 0.61 + seed) * sin(t * 0.23 + seed * 1.7)
        sp.t[Ch.hYaw] = 0.55 * n * (1 - 0.7 * walk)
        var hp: Float = -0.55 * lean + 0.06 * sin(t * 0.9 + seed)
        if arch == .officer { hp += clampf(s.pitch, -1, 1) * 0.6 }
        sp.t[Ch.hPitch] = hp
        if s.flags.contains(.fleeing) { faceExpr = 2 }
        // skateboard stance
        if s.flags.contains(.onBoard) {
            sp.t[Ch.yaw] = 1.15
            sp.t[Ch.drop] = -0.07
            setLegIK(0, f: 0, h: 0.73, out: 0.34)
            setLegIK(1, f: 0, h: 0.73, out: 0.34)
            setArm(0, 0.1, 1.1, 0, 0.3)
            setArm(1, 0.1, 1.1, 0, 0.3)
            sp.t[Ch.tLean] = 0.12
            sp.t[Ch.tYaw] = -0.5
            sp.t[Ch.hYaw] = 0.55
            sp.t[Ch.roll] = clampf(-al * 0.02, -0.2, 0.2)
        }
    }

    func poseStagger(_ s: CharSnap, dt: Float, t: Float) {
        poseStand(s, dt: dt, t: t)
        let k = 1 - smooth01(s.poseT / 0.5)
        sp.t[Ch.tLean] = -0.4 * k
        sp.t[Ch.tRoll] = 0.16 * sin(t * 9) * k
        sp.t[Ch.hPitch] = -0.35 * k
        setArm(0, 0.7 + 0.5 * sin(t * 14), 0.95, 0, 0.6)
        setArm(1, 0.7 - 0.5 * sin(t * 14), 0.95, 0, 0.6)
        stanceLegs(drop: -0.07, front: 0.22, back: -0.17, out: 0.14)
        faceExpr = 2
        if s.act == .spin {
            let u = saturate(s.actT / 0.8)
            spinAngle = (1 - (1 - u) * (1 - u)) * 2 * Float.pi
        }
    }

    func poseTased(_ s: CharSnap, t: Float) {
        stiffMode = true
        jitter = 1
        sp.t[Ch.tLean] = 0.02
        sp.t[Ch.hPitch] = -0.2
        setArm(0, 0.7, 0.55, 0, 1.0)
        setArm(1, 0.7, 0.55, 0, 1.0)
        sp.t[Ch.drop] = -0.01
        setLegIK(0, f: 0.02, h: 0.79, out: 0.22)
        setLegIK(1, f: -0.02, h: 0.79, out: 0.22)
        faceExpr = 8
    }

    func poseHeld(_ s: CharSnap, t: Float) {
        let w: Float = s.act == .wiggle ? 2.2 : 1.0
        sp.t[Ch.tLean] = -0.15
        sp.t[Ch.hPitch] = -0.3 + 0.2 * sin(t * 3 * w)
        sp.t[Ch.hRoll] = 0.3 * sin(t * 2.2 * w)
        setArm(0, 2.3 + 0.35 * sin(t * 8 * w), 0.35 + 0.3 * sin(t * 6 * w), 0, 0.4)
        setArm(1, 2.3 - 0.35 * sin(t * 8 * w), 0.35 - 0.3 * sin(t * 6 * w), 0, 0.4)
        sp.t[Ch.drop] = 0
        setLegRaw(0, hip: 0.15 + 0.35 * sin(t * 7 * w), out: 0.15, knee: 0.4 + 0.3 * sin(t * 7 * w + 1))
        setLegRaw(1, hip: 0.15 - 0.35 * sin(t * 7 * w), out: 0.15, knee: 0.4 - 0.3 * sin(t * 7 * w + 1))
        faceExpr = 9
    }

    func poseCuffed(_ s: CharSnap, dt: Float, t: Float) {
        let moving = s.speed > 0.3
        if moving { phase = fmodf(phase + dt * 2 * Float.pi * 1.3, 2 * Float.pi) }
        let hop = moving ? abs(sin(phase)) : 0
        let drop: Float = -0.07 + 0.11 * hop
        sp.t[Ch.drop] = drop
        setLegIK(0, f: 0.02, h: 0.80 + drop, out: -0.01)
        setLegIK(1, f: -0.02, h: 0.80 + drop, out: -0.01)
        setArm(0, -0.9, -0.2, 0, 0.2)
        setArm(1, -0.9, -0.2, 0, 0.2)
        sp.t[Ch.tLean] = 0.14
        sp.t[Ch.hPitch] = 0.1
        sp.t[Ch.hYaw] = 0.3 * sin(t * 0.9 + seed)
        faceExpr = s.flags.contains(.subdued) ? 4 : 5
    }

    func poseSit(_ s: CharSnap, t: Float) {
        sitLegs()
        sp.t[Ch.tLean] = 0.05 + 0.01 * sin(t * 1.7 + seed)
        sp.t[Ch.fwd] = 0.04
        setArm(0, 0.7, 0.1, 0, 1.25)
        setArm(1, 0.7, 0.1, 0, 1.25)
        let n = sin(t * 0.5 + seed) * sin(t * 0.21 + seed * 1.3)
        sp.t[Ch.hYaw] = 0.5 * n
    }

    func poseRide(_ s: CharSnap, t: Float) {
        let kind = vehicleKind(s.veh)
        if kind == .cart {
            sitLegs()
            sp.t[Ch.tLean] = 0.05
            if s.act == .drive { setArm(0, 1.25, 0.15, 0, 0.8); setArm(1, 1.25, 0.15, 0, 0.8) }
            else { setArm(0, 0.8, 0.25, 0, 1.2); setArm(1, 0.8, 0.25, 0, 1.2) }
        } else {
            stanceLegs(drop: -0.07, front: 0.17, back: -0.17, out: 0.06)
            sp.t[Ch.tLean] = 0.16 + clampf(s.speed * 0.012, 0, 0.1)
            setArm(0, 1.1, 0.18, 0, 0.55)
            setArm(1, 1.1, 0.18, 0, 0.55)
            sp.t[Ch.hPitch] = -0.12
            if abs(s.speed) > 4 { faceExpr = 3 }
        }
    }

    func poseDive(_ s: CharSnap, t: Float) {
        sp.t[Ch.lean] = 1.42
        sp.t[Ch.drop] = -0.25
        setArm(0, 3.0, 0.15, 0, 0.12)
        setArm(1, 3.0, 0.15, 0, 0.12)
        sp.t[Ch.hPitch] = 1.15
        setLegRaw(0, hip: -0.2, out: 0.12, knee: 0.15)
        setLegRaw(1, hip: -0.1, out: 0.12, knee: 0.6)
        faceExpr = 9
    }

    func posePinned(_ s: CharSnap, t: Float) {
        sp.t[Ch.lean] = 1.5
        sp.t[Ch.drop] = -0.745
        sp.t[Ch.hYaw] = 0.9
        sp.t[Ch.hPitch] = 0.25
        setArm(1, -1.3, 0.2, 0, 2.1)
        var tap: Float = 0
        if s.poseT > 0.6 { tap = 0.5 * sin(t * 12) }
        setArm(0, 0.3, 1.0, 0, 0.4 + tap)
        setLegRaw(0, hip: 0.1 + 0.1 * sin(t * 9), out: 0.15, knee: 0.2)
        setLegRaw(1, hip: 0.3, out: 0.12, knee: 0.6 + 0.2 * sin(t * 9 + 1))
        faceExpr = 8
    }

    func posePinning(_ s: CharSnap, t: Float) {
        stanceLegs(drop: -0.40, front: 0.22, back: -0.18, out: 0.1)
        sp.t[Ch.tLean] = 0.75
        sp.t[Ch.hPitch] = -0.4
        setArm(0, 1.2, -0.15, 0, 0.5)
        setArm(1, 1.25, -0.1, 0, 0.45)
        faceExpr = 5
    }

    func poseSwim(_ s: CharSnap, t: Float) {
        sp.t[Ch.drop] = -0.5
        sp.t[Ch.tLean] = 0.25
        sp.t[Ch.tRoll] = 0.12 * sin(t * 4)
        setArm(0, 1.7 + 1.3 * sin(t * 7), 0.5, 0, 0.5)
        setArm(1, 1.7 - 1.3 * sin(t * 7), 0.5, 0, 0.5)
        setLegRaw(0, hip: 0.5 + 0.5 * sin(t * 9), out: 0.15, knee: 0.6)
        setLegRaw(1, hip: 0.5 - 0.5 * sin(t * 9), out: 0.15, knee: 0.6)
        sp.t[Ch.hPitch] = 0.25
        faceExpr = 2
    }

    func poseGetUp(_ s: CharSnap, t: Float) {
        let u = saturate(s.poseT / max(Tune.getUpTime, 0.2))
        let k = (1 - u) * (1 - u)
        let drop = -0.45 * k
        sp.t[Ch.drop] = drop
        setLegIK(0, f: 0.28 * k, h: 0.80 + drop, out: 0.1)
        setLegIK(1, f: -0.1 * k, h: 0.80 + drop, out: 0.1)
        sp.t[Ch.tLean] = 0.9 * k
        setArm(0, 1.2 * k + 0.05, 0.4, 0, 0.6)
        setArm(1, 1.2 * k + 0.05, 0.4, 0, 0.6)
        sp.t[Ch.hPitch] = 0.2
        faceExpr = 5
    }

    // MARK: act layers

    func applyAct(_ s: CharSnap, t: Float) {
        let a = s.actT
        let sitting = s.pose == .sit || (s.pose == .ride && vehicleKind(s.veh) == .cart)
        // holding someone: both arms forward
        if s.hold != 0 {
            let p = 1.2 + s.pitch * 0.5
            setArm(0, p, -0.2, 0, 0.9)
            setArm(1, p, -0.2, 0, 0.9)
            sp.t[Ch.tLean] -= 0.1
            faceExpr = 5
        }
        var act = s.act
        if act == .none && s.flags.contains(.filming) { act = .phone }
        switch act {
        case .none: break
        case .punchL, .punchR:
            let side = act == .punchL ? 0 : 1
            let e = punchEnv(a)
            let gp: Float = 1.1, ge: Float = 2.0
            setArm(1 - side, gp, 0.25, 0, ge)
            let pitch: Float = e >= 0 ? lerpf(gp, 1.5 + s.pitch * 0.6, e) : gp + e * 0.5
            let el: Float = e >= 0 ? lerpf(ge, 0.15, e) : ge - e * 0.5
            setArm(side, pitch, e >= 0 ? lerpf(0.25, -0.1, e) : 0.25, 0, el)
            sp.t[Ch.tYaw] = (side == 0 ? -0.5 : 0.5) * max(e, 0)
            sp.t[Ch.tLean] = 0.18 * max(e, 0)
            if !sitting { stanceLegs(drop: -0.05, front: 0.15, back: -0.15, out: 0.14) }
            kMulArms = 4
            faceExpr = 5
        case .slap:
            let w = a < 0.14 ? a / 0.14 : 1
            var out: Float = 1.2
            if a >= 0.14 { out = lerpf(1.2, -1.1, saturate((a - 0.14) / 0.16)) }
            if a > 0.3 { out = lerpf(-1.1, 0.1, saturate((a - 0.3) / 0.2)) }
            setArm(1, 1.15 + 0.1 * w, out, 0, a < 0.14 ? 1.0 : 0.4)
            setArm(0, 0.35, 0.3, 0, 0.8)
            sp.t[Ch.tYaw] = lerpf(-0.3, 0.6, saturate(a / 0.3))
            kMulArms = 4
            faceExpr = 5
        case .grab:
            if s.hold == 0 { setArm(0, 1.45 + s.pitch * 0.6, 0.25, 0, 0.3); setArm(1, 1.45 + s.pitch * 0.6, 0.25, 0, 0.3); kMulArms = 3 }
            sp.t[Ch.tLean] += 0.08
            faceExpr = 5
        case .throwing:
            let u = saturate(a / 0.3)
            let p: Float = a < 0.12 ? 2.6 : lerpf(2.6, 0.8, saturate((a - 0.12) / 0.16))
            setArm(0, p, -0.1, 0, a < 0.12 ? 0.8 : 0.2)
            setArm(1, p, 0.1, 0, a < 0.12 ? 0.8 : 0.2)
            sp.t[Ch.tLean] = lerpf(-0.25, 0.5, u)
            kMulArms = 4
            faceExpr = 9
        case .taser:
            let recoil = 0.4 * max(0, 1 - a / 0.12)
            setArm(1, 1.5 + s.pitch + recoil, -0.05, 0, 0.12)
            setArm(0, 1.35 + s.pitch, -0.5, 0, 1.0)
            sp.t[Ch.tYaw] = 0.15
            sp.t[Ch.hPitch] = clampf(s.pitch, -1, 1) * 0.5
            if !sitting { stanceLegs(drop: -0.04, front: 0.14, back: -0.14, out: 0.1) }
            kMulArms = 3
            faceExpr = 5
        case .cuff:
            setArm(0, 0.95 + 0.08 * sin(t * 18), -0.3, 0, 0.9)
            setArm(1, 0.95 - 0.08 * sin(t * 18), -0.3, 0, 0.9)
            sp.t[Ch.tLean] = 0.28
            sp.t[Ch.hPitch] = -0.3
            if !sitting { stanceLegs(drop: -0.14, front: 0.14, back: -0.14, out: 0.12) }
            faceExpr = 5
        case .fix:
            setArm(1, 1.9 + 0.12 * sin(t * 13), 0.1, 0, 1.3)
            setArm(0, 1.5, -0.2, 0, 1.1)
            sp.t[Ch.tLean] = 0.1
            sp.t[Ch.hPitch] = 0.3
            faceExpr = 8
        case .scrub:
            setArm(0, 1.0 + 0.4 * sin(t * 15), -0.1, 0, 1.0)
            setArm(1, 1.0 - 0.4 * sin(t * 15), -0.1, 0, 1.0)
            sp.t[Ch.tLean] = 0.25
            sp.t[Ch.tYaw] = 0.15 * sin(t * 15)
            if !sitting { stanceLegs(drop: -0.12, front: 0.14, back: -0.14, out: 0.12) }
            faceExpr = 5
        case .mop:
            setArm(0, 0.9, 0.0, 0, 0.7)
            setArm(1, 0.9, 0.0, 0, 0.7)
            sp.t[Ch.tYaw] = 0.3 * sin(t * 3.4)
            sp.t[Ch.tLean] = 0.12
            if !sitting { stanceLegs(drop: -0.04, front: 0.1, back: -0.1, out: 0.1) }
        case .phone:
            setArm(1, 1.5 + s.pitch * 0.3, 0.05, 0, 0.7)
            sp.t[Ch.hRoll] = 0.12
            sp.t[Ch.hPitch] = 0.05
            faceExpr = 3
        case .cheer:
            setArm(0, 2.9 + 0.25 * sin(t * 9), 0.45, 0, 0.25)
            setArm(1, 2.9 - 0.25 * sin(t * 9), 0.45, 0, 0.25)
            sp.t[Ch.hPitch] = 0.2
            if !sitting { sp.t[Ch.drop] += 0.04 * abs(sin(t * 9)) }
            faceExpr = 3
        case .laugh:
            setArm(0, 0.95, -0.15, 0, 1.7)
            setArm(1, 0.95, -0.15, 0, 1.7)
            sp.t[Ch.tLean] = -0.08 + 0.16 * sin(t * 13)
            sp.t[Ch.hPitch] = 0.35
            faceExpr = 3
        case .point:
            setArm(1, 1.5 + s.pitch * 0.6, 0.05, 0, 0.05)
            sp.t[Ch.hPitch] = 0.1
            faceExpr = 3
        case .cry:
            setArm(0, 1.9, -0.1, 0, 2.2)
            setArm(1, 1.9, -0.1, 0, 2.2)
            sp.t[Ch.hPitch] = -0.3
            sp.t[Ch.tRoll] = 0.05 * sin(t * 22)
            sp.t[Ch.tLean] = 0.12
            faceExpr = 4
        case .scream:
            setArm(0, 2.5 + 0.3 * sin(t * 14), 0.7, 0, 0.6)
            setArm(1, 2.5 - 0.3 * sin(t * 14), 0.7, 0, 0.6)
            sp.t[Ch.hPitch] = 0.3
            sp.t[Ch.tLean] = -0.2
            faceExpr = 2
        case .spray:
            setArm(1, 1.75 + 0.05 * sin(t * 30), 0.0, 0, 0.35)
            sp.t[Ch.tLean] = 0.08
            sp.t[Ch.hPitch] = 0.15
            faceExpr = 5
        case .smash:
            let u = fmodf(t * 2.2 + seed, 1)
            let p: Float
            if u < 0.55 { p = lerpf(0.8, 3.0, u / 0.55) }
            else if u < 0.7 { p = lerpf(3.0, 0.5, (u - 0.55) / 0.15) }
            else { p = lerpf(0.5, 0.8, (u - 0.7) / 0.3) }
            setArm(0, p, 0.1, 0, 0.4)
            setArm(1, p, -0.1, 0, 0.4)
            sp.t[Ch.tLean] = 0.4 * (1 - (p - 0.5) / 2.5)
            if !sitting { stanceLegs(drop: -0.08, front: 0.15, back: -0.15, out: 0.16) }
            kMulArms = 3
            faceExpr = 9
        case .eat:
            setArm(1, 1.2, 0.1, 0, 2.3)
            sp.t[Ch.hPitch] = 0.05 + 0.05 * sin(t * 14)
            faceExpr = sin(t * 12 + seed) > 0 ? 1 : 0
        case .carry:
            setArm(0, 1.1, -0.1, 0, 1.6)
            setArm(1, 1.1, -0.1, 0, 1.6)
            sp.t[Ch.tLean] = -0.05
        case .brawl:
            setArm(0, 1.1, 0.25, 0, 2.0)
            setArm(1, 1.1, 0.25, 0, 2.0)
            sp.t[Ch.yaw] = 0.12 * sin(t * 3 + seed)
            if !sitting { stanceLegs(drop: -0.06 + 0.02 * sin(t * 8 + seed), front: 0.15, back: -0.15, out: 0.14) }
            faceExpr = 5
        case .yell:
            setArm(1, 1.2 + 0.25 * sin(t * 9), 0.5, 0, 0.6)
            setArm(0, 0.15, 0.5, 0, 0.3)
            sp.t[Ch.tLean] = 0.2
            sp.t[Ch.hPitch] = 0.1
            faceExpr = 9
        case .dance:
            let ph = t * 5 + seed
            sp.t[Ch.drop] = -0.04 + 0.03 * sin(ph * 2)
            sp.t[Ch.yaw] = 0.35 * sin(ph)
            sp.t[Ch.tRoll] = 0.12 * sin(ph + 1)
            setArm(0, 2.4 - 0.5 * sin(ph), 0.5, 0, 1.0)
            setArm(1, 2.4 + 0.5 * sin(ph), 0.5, 0, 1.0)
            if !sitting {
                setLegIK(0, f: 0.15 * sin(ph), h: 0.76 - max(0, cos(ph)) * 0.05, out: 0.12)
                setLegIK(1, f: -0.15 * sin(ph), h: 0.76 - max(0, -cos(ph)) * 0.05, out: 0.12)
            }
            faceExpr = 3
        case .wave:
            setArm(1, 2.9, 0.35, 0, 0.8 + 0.5 * sin(t * 9))
            faceExpr = 3
        case .handsUp:
            setArm(0, 2.9, 0.35, 0, 0.3)
            setArm(1, 2.9, 0.35, 0, 0.3)
            faceExpr = 2
        case .drive: break
        case .skate: break
        case .flex:
            setArm(0, 0.0, 1.45, -1.5, 2.2)
            setArm(1, 0.0, 1.45, -1.5, 2.2)
            sp.t[Ch.tLean] = -0.05
            if !sitting { stanceLegs(drop: -0.04, front: 0.0, back: 0.0, out: 0.2) }
            faceExpr = 5
        case .suplex:
            if a < 0.3 {
                setArm(0, 2.9, -0.15, 0, 0.4); setArm(1, 2.9, -0.15, 0, 0.4)
                sp.t[Ch.tLean] = -0.4
            } else {
                setArm(0, 1.0, -0.15, 0, 0.4); setArm(1, 1.0, -0.15, 0, 0.4)
                sp.t[Ch.tLean] = 0.7
            }
            kMulArms = 3
            faceExpr = 9
        case .spin:
            setArm(0, 0.2, 1.4, 0, 0.3)
            setArm(1, 0.2, 1.4, 0, 0.3)
        case .talk:
            setArm(1, 0.9 + 0.4 * sin(t * 3.1 + seed), 0.2, 0, 1.3 + 0.3 * sin(t * 4.3))
            setArm(0, 0.5 + 0.3 * sin(t * 2.3 + seed + 1), 0.15, 0, 1.1)
            sp.t[Ch.hPitch] = 0.06 * sin(t * 4)
            faceExpr = sin(t * 13 + seed) > 0 ? 1 : 0
        case .browse:
            let c = sin(t * 0.8 + seed)
            setArm(1, 0.9, 0.2 + 0.4 * max(0, c), 0, 0.6)
            sp.t[Ch.hYaw] = 0.7 * sin(t * 0.5 + seed)
            sp.t[Ch.tLean] = 0.08
        case .sleep:
            setArm(0, 0.9, -0.3, 0, 2.0)
            setArm(1, 0.9, -0.3, 0, 2.0)
            sp.t[Ch.hPitch] = -0.5
            sp.t[Ch.tLean] = 0.25
            faceExpr = 7
        case .wiggle:
            setArm(0, 2.0 + 0.8 * sin(t * 16), 0.7 * sin(t * 11), 0, 0.5)
            setArm(1, 2.0 - 0.8 * sin(t * 16), 0.7 * sin(t * 11 + 1), 0, 0.5)
            faceExpr = 9
        default: break      // acts: mocap runtime
        }
    }

    func punchEnv(_ t: Float) -> Float {
        if t < 0.06 { return -0.35 * (t / 0.06) }
        if t < 0.14 { return lerpf(-0.35, 1, (t - 0.06) / 0.08) }
        if t < 0.32 { return lerpf(1, 0, (t - 0.14) / 0.18) }
        return 0
    }

    // MARK: node writer

    func writeNodes(_ s: CharSnap, t: Float) {
        let p = sp.p
        let j = jitter
        var j1: Float = 0, j2: Float = 0, j3: Float = 0
        if j > 0 {
            j1 = sin(t * 71) * j
            j2 = sin(t * 57 + 1.3) * j
            j3 = cos(t * 83) * j
        }
        hips.simdOrientation = cqy(p[Ch.yaw] + spinAngle) * cqx(-p[Ch.lean]) * cqz(-p[Ch.roll])
        hips.simdPosition = V3(p[Ch.sway] + 0.012 * j1, CD.hipsY + p[Ch.drop], p[Ch.fwd] + 0.01 * j2)
        torso.simdOrientation = cqy(p[Ch.tYaw] + 0.07 * j2) * cqx(-p[Ch.tLean]) * cqz(-p[Ch.tRoll] + 0.06 * j1)
        let walking: Float = s.pose == .stand ? smooth01((s.speed - 0.12) / 0.5) : 1
        let b = 0.013 * sin(t * 1.9 + seed) * (1 - walking)
        torso.simdScale = V3(1, 1 + b, 1 + b * 0.6)
        head.simdOrientation = cqy(p[Ch.hYaw]) * cqx(p[Ch.hPitch] + 0.1 * j3) * cqz(p[Ch.hRoll])
        for side in 0..<2 {
            let ba = side == 0 ? Ch.aL : Ch.aR
            armU[side].simdOrientation = charArmQuat(pitch: p[ba] + 0.12 * j2, outward: p[ba + 1], twist: p[ba + 2], side: side)
            armF[side].simdOrientation = cqx(p[ba + 3] - 0.15 * j1)
            let bl = side == 0 ? Ch.lL : Ch.lR
            let ab = side == 0 ? -p[bl + 1] : p[bl + 1]
            legT[side].simdOrientation = cqz(ab) * cqx(p[bl])
            legS[side].simdOrientation = cqx(-p[bl + 2])
        }
        // mop swings with the torso twist
        if let m = propT, !m.isHidden { m.simdOrientation = cqy(-p[Ch.tYaw] * 0.5) }
    }

    // MARK: raccoon

    func animateRaccoon(_ s: CharSnap, dt: Float, t: Float) {
        let spd = s.speed
        let hz = 1.5 + 1.0 * spd
        if spd > 0.15 { phase = fmodf(phase + dt * 2 * Float.pi * hz, 2 * Float.pi) }
        let walk = smooth01((spd - 0.1) / 0.4)
        let amp = 0.75 * walk
        var l0 = amp * sin(phase), l1 = -amp * sin(phase), l2 = -amp * sin(phase), l3 = amp * sin(phase)
        var bodyPitch: Float = 0.04 * sin(phase * 2) * walk
        var bodyRoll: Float = 0
        var bodyY: Float = 0.2 + 0.012 * sin(phase * 2) * walk
        var headPitch: Float = 0.1 * sin(t * 3 + seed)
        var headYaw: Float = 0.5 * sin(t * 0.7 + seed) * (1 - walk)
        var tailLift: Float = 0.15 + 0.35 * walk
        var expr = 0
        switch s.pose {
        case .down, .pinned:
            bodyRoll = 1.5; bodyY = 0.11; headPitch = 0; headYaw = 0
            l0 = 0.9; l1 = 0.7; l2 = -0.4; l3 = -0.6
            tailLift = -0.2
            if simd_length(s.vel) > 3 { bodyPitch = t * 9; bodyY = 0.3 }
            expr = 7
        case .held:
            bodyPitch = 1.2; bodyY = 0.2
            l0 = 0.9 * sin(t * 14); l1 = -0.9 * sin(t * 14); l2 = 0.9 * sin(t * 13 + 1); l3 = -0.9 * sin(t * 13 + 1)
            tailLift = -0.6
            expr = 2
        case .tased:
            l0 = 0.6; l1 = 0.6; l2 = -0.4; l3 = -0.4
            bodyRoll = 0.2 * sin(t * 70)
            expr = 8
        default:
            if s.act == .eat {
                bodyPitch = 0.95; bodyY = 0.13
                l0 = 1.7 + 0.1 * sin(t * 9); l1 = 1.7 - 0.1 * sin(t * 9); l2 = 0.6; l3 = 0.6
                headPitch = -0.5 + 0.1 * sin(t * 14)
                expr = sin(t * 12) > 0 ? 1 : 0
            } else if s.flags.contains(.fleeing) {
                bodyPitch += 0.05
                expr = 0
            }
        }
        rBody.simdPosition = V3(0, bodyY, 0)
        rBody.simdOrientation = cqz(bodyRoll) * cqx(bodyPitch)
        rHead.simdOrientation = cqy(headYaw) * cqx(headPitch)
        rTail.simdOrientation = cqy(0.35 * sin(t * 2.3 + seed) + 0.4 * sin(phase) * walk) * cqx(-tailLift)
        rLeg[0].simdOrientation = cqx(l0)
        rLeg[1].simdOrientation = cqx(l1)
        rLeg[2].simdOrientation = cqx(l2)
        rLeg[3].simdOrientation = cqx(l3)
        faceExpr = expr
    }
}
