import SceneKit
import UIKit
import simd

// The mesh path of CharacterNode: a skinned model (CharRig) driven by the mocap animator (CharAnimator) from the
// snapshot (CharClipMap), LODs + reduced update rate far away, paired grapples aligned to the partner (top drives,
// bottom follows), a verlet ragdoll mapped onto the skeleton with a get-up clip chosen from the body's facing,
// hand props (pistol / taser model on the right hand, else the built-in props), and the local first-person body (head
// hidden, follows the locally predicted position, combat moves start instantly).

final class CharMeshState {
    let model: CharModel
    let rig: CharRig
    let anim: CharAnimator
    let scale: Float
    let ragScale: Float
    // ragdoll
    var rag: CharRagdoll?
    var inRag = false
    let ragPose = CharPose()
    var ragW: [simd_quatf]
    var ragRest: (up: V3, right: V3, hipRight: V3, headDir: V3) = (V3(0, 1, 0), V3(1, 0, 0), V3(1, 0, 0), V3(0, 1, 0))
    var getUpFront = false
    var lastRagPelvis = V3.zero
    // visual root offset (get-up alignment), decays back to the snapshot root
    var visPos = V3.zero
    var visYaw: Float = 0
    var visHold: Float = 0
    var linger: ClipChoice?
    var lingerAge: Float = 0
    var lastChoice = ClipChoice(base: "idle")
    // update rate
    var frame: Int
    var accDt: Float = 0
    // props
    var weaponNode: SCNNode?
    var weaponKind: WeaponKind = .hands
    var propR: SCNNode?, propL: SCNNode?, propMop: SCNNode?
    var propRName = ""
    // first person (local player)
    var fpBody = false
    var localPos: V3? = nil
    var localYaw: Float = 0
    var localPitch: Float = 0
    var localSpeed: Float = 0
    var localVel = V3.zero
    var localSeq: UInt32 = 0
    var localSteer: Float = 0
    var punchAlt = false
    var fightLeft: Float = 0
    var haveSeq = false
    var predicted: ClipChoice? = nil
    var predictedAge: Float = 0
    var predictedDur: Float = 0
    var predictedAct: Act = .none
    var pairAligned = false

    init(model: CharModel, variant: CharLookVariant, scale: Float, seed: Int) {
        self.model = model
        rig = CharRig(model: model, variant: variant)
        anim = CharAnimator(model: model)
        anim.scale = scale
        if model.kind == 2 { anim.maxRate = 1.6 }
        self.scale = scale
        ragScale = scale * model.height / 1.7
        ragW = [simd_quatf](repeating: simd_quatf(ix: 0, iy: 0, iz: 0, r: 1), count: model.boneCount)
        frame = seed & 3
        let B = CharModel.B.self
        func p(_ k: Int) -> V3 { model.has(k) ? model.restWorldP[model.local[k]] : .zero }
        let up = safeN(p(B.neck) - p(B.hips), V3(0, 1, 0))
        var right = p(B.rArm) - p(B.lArm)
        right = safeN(right - up * simd_dot(right, up), V3(1, 0, 0))
        var hr = p(B.rUpLeg) - p(B.lUpLeg)
        hr = safeN(hr - up * simd_dot(hr, up), right)
        ragRest = (up, right, hr, up)
    }
}

@inline(__always) private func safeN(_ v: V3, _ fb: V3) -> V3 {
    let l = simd_length(v)
    return l > 1e-5 ? v / l : fb
}

/// Rotation taking unit vector a onto unit vector b (shortest arc).
@inline(__always) private func arc(_ a: V3, _ b: V3) -> simd_quatf {
    let d = simd_dot(a, b)
    if d > 0.99999 { return simd_quatf(ix: 0, iy: 0, iz: 0, r: 1) }
    if d < -0.99999 {
        var ax = simd_cross(V3(1, 0, 0), a)
        if simd_length(ax) < 1e-3 { ax = simd_cross(V3(0, 1, 0), a) }
        return simd_quatf(angle: .pi, axis: simd_normalize(ax))
    }
    return simd_quatf(from: a, to: b)
}

/// Rotation whose columns map the rest frame (x0, y0) onto (x1, y1) (both orthonormalized).
private func frameRot(_ x0: V3, _ y0: V3, _ x1: V3, _ y1: V3) -> simd_quatf {
    let z0 = simd_cross(x0, y0), z1 = simd_cross(x1, y1)
    let m0 = simd_float3x3(x0, y0, z0), m1 = simd_float3x3(x1, y1, z1)
    return simd_normalize(simd_quatf(m1 * m0.transpose))
}

/// Characters registered by id (pair alignment looks the partner up). Weak, per process.
final class CharRegistry {
    private final class Box { weak var node: CharacterNode? ; init(_ n: CharacterNode) { node = n } }
    private static var map: [CharID: Box] = [:]
    private static let lock = NSLock()
    static func add(_ n: CharacterNode) {
        guard n.charId != 0 else { return }
        lock.lock(); defer { lock.unlock() }
        if map.count > 300 { map = map.filter { $0.value.node != nil } }
        map[n.charId] = Box(n)
    }
    static func get(_ id: CharID, near: CharacterNode) -> CharacterNode? {
        guard id != 0 else { return nil }
        lock.lock()
        let n = map[id]?.node
        lock.unlock()
        guard let p = n, p !== near, p.parent != nil, p.parent === near.parent else { return nil }
        return p
    }
}

extension CharacterNode {
    /// Model + look variant + scale for this character, nil = procedural body.
    static func meshFor(snap: CharSnap, look: Look, character: GuardCharacter?) -> CharMeshState? {
        if DevArgs.has("-proceduralchars") { return nil }
        var name: String? = nil
        if let f = CharacterNode.forceModel {
            name = f
        } else if snap.arch == .officer {
            let c = character ?? GuardCharacter(rawValue: UInt8(max(0, Int(snap.slot)) % 4)) ?? .terry
            name = CharModelName.guardModel(c)
        } else {
            name = CharModelName.npcModel(arch: snap.arch, seed: snap.seed)
        }
        guard let n = name, CharClipLib.available else { return nil }
        CharModel.warmUp()
        guard let m = CharModel.named(n) else { return nil }
        var sc: Float = 1
        if snap.arch != .officer && snap.arch != .monster { sc = 1 + (look.heightScale - 1) * 0.75 }
        if snap.arch == .mannequin { sc = 1.02 }
        return CharMeshState(model: m, variant: CharLookVariant.of(snap.arch), scale: sc, seed: Int(snap.id))
    }

    /// Builds the mesh body (called from init instead of buildHuman).
    func buildMesh(_ ms: CharMeshState) {
        CharRegistry.add(self)
        rig.addChildNode(ms.rig.root)
        ms.rig.setLOD(1)
        // a natural first pose (the bind pose never shows, even in a preview scene that never calls apply)
        ms.anim.update(ClipChoice(base: "idle"), speed: 0, vel: .zero, yaw: 0, poseT: 0, actT: 0, dt: 0.016)
        ms.rig.write(ms.anim.out, fingers: !ms.model.lite)
        if arch == .santa, let h = ms.rig.bone(CharModel.B.head) { h.addChildNode(CharMeshProps.santaHat(ms.model)) }
        // the monster's glowing eyes ride its head bone (NightFX drives them: FXNightEyes.swift)
        if arch == .monster, let h = ms.rig.bone(CharModel.B.head) { h.addChildNode(CharMeshProps.monsterEyes(ms.model, quality: quality)) }
        if arch == .foodWorker {
            // food court crew: paper visor + short apron
            if let h = ms.rig.bone(CharModel.B.head) { h.addChildNode(CharMeshProps.visor(ms.model, seed: Int(seed))) }
            if let hp = ms.rig.bone(CharModel.B.hips) { hp.addChildNode(CharMeshProps.apron(ms.model, seed: Int(seed))) }
        }
    }

    // MARK: per frame

    /// Mesh-mode apply (after the common culling in apply()). Returns after positioning + animating.
    func applyMesh(_ s: CharSnap, _ ms: CharMeshState, dist: Float, dt dtc: Float, t: Float) {
        // the monster (kind 2) switches LODs + update rate at twice the distance (LOD0 < 18 m, LOD1 < 44 m):
        // its coarse LOD2 would show from 22 m = exactly the "glimpse under a lamp" range
        let farD = ms.model.kind == 2 ? dist * 0.5 : dist
        let lodD = ms.fpBody ? 0 : farD
        ms.rig.setLOD(lodD < CharTune.lod1Dist ? 0 : (lodD < CharTune.lod2Dist ? 1 : 2))
        ms.anim.fingers = !ms.model.lite && lodD < CharTune.fingerDist
        ms.accDt += dtc
        ms.frame &+= 1
        let wantRag = s.pose == .down
        if !wantRag && !ms.inRag && !ms.fpBody && !firstFrame {
            let every = farD > CharTune.quarterRateDist ? 4 : (farD > CharTune.halfRateDist ? 2 : 1)
            if ms.frame % every != 0 {
                placeRoot(s, ms, dt: dtc)
                return
            }
        }
        let dt = min(ms.accDt, 0.12)
        ms.accDt = 0
        if wantRag && !ms.inRag { startMeshRagdoll(s, ms) }
        if !wantRag && ms.inRag { endMeshRagdoll(s, ms) }
        if ms.inRag {
            stepMeshRagdoll(s, ms, dt: dt)
            updateMeshProps(s, ms)
            return
        }
        // ---- the clip choice (+ node-level overrides)
        var c = CharClipMap.choose(s)
        if s.pose == .ride, let k = vehicleKind(s.veh) {
            switch k {
            case .scooter: c = ClipChoice(base: "idle_alert", fade: 0.3)
            case .cart: if s.act != .drive { c = ClipChoice(base: "sit", fade: 0.3) }
            default: break
            }
        }
        if s.pose == .getUp && ms.getUpFront {
            c = ClipChoice(base: "getup_front", loop: false, from: 40 / 30, to: 182 / 30, rate: 2.4, clock: .pose, fade: 0.3, stripYaw: true)
        }
        // a get-up keeps playing to its end once the sim says "standing" (until the character moves or acts)
        if let lc = ms.linger {
            ms.lingerAge += dt
            if s.pose == .stand && s.act == .none && s.speed < 0.7 && !ms.anim.baseDone && ms.lingerAge < 2.5 { c = lc } else { ms.linger = nil }
        } else if (ms.lastChoice.base == "getup_back" || ms.lastChoice.base == "getup_front") && ms.lastChoice.clock == .pose
                    && s.pose == .stand && s.act == .none && s.speed < 0.7 && !ms.anim.baseDone {
            var lc = ms.lastChoice
            lc.from = ms.anim.baseClipTime
            lc.clock = .own
            lc.fade = 0.05
            ms.linger = lc
            ms.lingerAge = 0
            c = lc
        }
        // local player: combat moves start at the press (no host round trip)
        var actT = s.actT
        if ms.fpBody, let pc = ms.predicted {
            ms.predictedAge += dt
            if ms.predictedAge < ms.predictedDur && (s.pose == .stand) && (s.act == .none || s.act == ms.predictedAct) {
                c.upper = pc.upper; c.upperFrom = pc.upperFrom; c.upperRate = pc.upperRate; c.upperClock = .act; c.upperLoop = false
                c.fade = pc.fade
                actT = ms.predictedAge
            } else { ms.predicted = nil }
        }
        // fight stance: after a strike (or while the local player keeps punching) the fists stay up for a few seconds
        switch s.act {
        case .jab, .cross, .hook, .uppercut, .bodyShot, .knee, .punchL, .punchR, .block, .brawl: ms.fightLeft = 3.5
        default: ms.fightLeft = max(0, ms.fightLeft - dt)
        }
        if ms.predicted != nil { ms.fightLeft = 3.5 }
        if ms.fightLeft > 0 && c.upper == nil && c.loco != nil && s.pose == .stand && s.weapon == .hands && s.act == .none
            && arch != .monster {
            c.upper = "fight_idle"
            c.upperLoop = true
            c.upperClock = .own
            c.fade = 0.25
        }
        ms.lastChoice = c
        // ---- root: snapshot (or the local prediction), get-up offset, pair alignment
        placeRoot(s, ms, dt: dt)
        var sync: Float? = nil
        ms.pairAligned = false
        if c.pair == .bottom {
            let pid = s.partner != 0 ? s.partner : s.heldBy
            if let pn = CharRegistry.get(pid, near: self), let pm = pn.mesh, !pm.inRag, let tc = pm.anim.pairClip,
               let pair = tc.pair, pair.partner == c.base || (tc.id == "ground_pound" && c.base == "mount_bottom") {
                let myClip = CharClipLib.clip(c.base)
                let tYaw = pn.eulerAngles.y
                let rq = simd_quatf(angle: tYaw, axis: V3(0, 1, 0))
                let pq = simd_quatf(angle: pair.yaw, axis: V3(0, 1, 0))
                var off = pair.offset - tc.center * pm.model.hipHeight + pq.act((myClip?.center ?? .zero) * ms.model.hipHeight)
                let topT = pm.anim.pairTime
                if pair.applyRoot, let mc = myClip {
                    let rt = tc.rootAt(topT), rb = mc.rootAt(topT)
                    off += pq.act(V3(rb.x, 0, rb.z) * ms.model.hipHeight) - V3(rt.x, 0, rt.z) * pm.model.hipHeight
                }
                simdPosition = pn.simdPosition + rq.act(off * pm.scale)
                eulerAngles.y = tYaw + pair.yaw
                sync = topT
                if let mc = myClip, !mc.loop { sync = min(topT, mc.playLength) }
                ms.pairAligned = true
            }
        }
        // ---- aim pitch: guards look up / down with the spine (weapon drawn = full, else a little)
        if arch == .officer && (s.pose == .stand || s.pose == .clinch) {
            let p = ms.fpBody ? ms.localPitch : s.pitch
            ms.anim.aimPitch = p
            let want: Float = s.weapon != .hands || s.act == .taser || s.act == .shoot ? 1 : 0.45
            ms.anim.aimWeight += (want - ms.anim.aimWeight) * min(1, dt * 6)
        } else {
            ms.anim.aimWeight += (0 - ms.anim.aimWeight) * min(1, dt * 6)
        }
        ms.anim.recoil = s.act == .shoot ? max(0, 1 - s.actT / 0.18) : 0
        let spd = ms.fpBody ? ms.localSpeed : s.speed
        let vel = ms.fpBody ? ms.localVel : s.vel
        let yaw = ms.fpBody ? ms.localYaw : s.yaw
        ms.anim.update(c, speed: spd, vel: vel, yaw: yaw, poseT: s.poseT, actT: actT, dt: dt, sync: sync)
        ms.rig.write(ms.anim.out, fingers: ms.anim.fingers)
        if s.pose == .ride { applyWheelGrip(s, ms, steer: ms.fpBody ? ms.localSteer : 0) }
        // footfalls -> audio hook (render thread; close characters only)
        if ms.anim.steps != 0 && dist < 14, let h = CharSteps.handler {
            if ms.anim.steps & 1 != 0, let f = ms.rig.bone(CharModel.B.lFoot) { h(f.simdWorldPosition, true, charId, arch) }
            if ms.anim.steps & 2 != 0, let f = ms.rig.bone(CharModel.B.rFoot) { h(f.simdWorldPosition, false, charId, arch) }
        }
        updateMeshProps(s, ms)
    }

    private func placeRoot(_ s: CharSnap, _ ms: CharMeshState, dt: Float) {
        var p = s.pos, y = s.yaw
        if ms.fpBody, let lp = ms.localPos { p = lp; y = ms.localYaw }
        if ms.visHold > 0 && ms.linger == nil && s.pose != .getUp { ms.visHold -= dt }
        if ms.visHold <= 0 {
            let k = exp(-dt * 3.5)
            ms.visPos *= k
            ms.visYaw *= k
        }
        if ms.fpBody { ms.visPos = .zero; ms.visYaw = 0 }
        simdPosition = p + ms.visPos
        eulerAngles.y = y + ms.visYaw
    }

    /// The local first-person player: the body follows the locally predicted position / look (the snapshot lags),
    /// and a combat move press starts its upper-body clip at once. Called by SceneCameraRig every frame.
    func driveLocal(_ l: LocalView, dt: Float) {
        guard let ms = mesh else { return }
        let control = l.pose == .stand && l.firstPerson && l.veh == 0
        if control {
            if let old = ms.localPos, dt > 0 { ms.localVel = ms.localVel + ((l.pos - old) / max(dt, 0.001) - ms.localVel) * min(1, dt * 12) }
            ms.localPos = l.pos
            ms.localYaw = l.yaw
            ms.localSpeed = l.speed
            simdPosition = l.pos
            eulerAngles.y = l.yaw
        } else {
            ms.localPos = nil
            ms.localVel = .zero
        }
        ms.localPitch = l.pitch
        ms.localSteer = l.steer
        if !ms.haveSeq { ms.localSeq = l.armsCueSeq; ms.haveSeq = true }
        if l.armsCueSeq != ms.localSeq {
            ms.localSeq = l.armsCueSeq
            var m: MoveKind = .none
            switch l.armsCue {
            case .move: m = l.moveCue
            case .punch: ms.punchAlt.toggle(); m = ms.punchAlt ? .cross : .hook      // plain PUNCH alternates fists
            case .slap: m = .slap
            default: break
            }
            if control, let p = CharacterNode.predictedStrike(m) {
                ms.predicted = p.choice
                ms.predictedAge = 0
                ms.predictedDur = p.dur
                ms.predictedAct = p.act
            }
        }
    }

    private static func predictedStrike(_ m: MoveKind) -> (choice: ClipChoice, dur: Float, act: Act)? {
        let clip: String
        switch m {
        case .jab: clip = "jab"
        case .cross: clip = "cross"
        case .hook: clip = "hook_l"
        case .uppercut: clip = "uppercut"
        case .body: clip = "body_shot"
        case .slap: clip = "slap"
        default: return nil
        }
        let info = Moves.info(m)
        let (from, rate) = CharClipMap.strikeTiming(clip, move: m)
        let c = ClipChoice(base: "idle", upper: clip, upperFrom: from, upperRate: rate, upperClock: .act, upperLoop: false, fade: 0.06)
        return (c, max(info.total, 0.25) + 0.05, info.act)
    }

    /// Eye point for the head camera (world), nil without a mesh body.
    func fpEye() -> V3? {
        guard let ms = mesh, !ms.inRag, let h = ms.rig.bone(CharModel.B.head) else { return nil }
        let hi = ms.model.local[CharModel.B.head]
        // eyes: ~9 cm above the head joint and 9 cm in front of it (rest pose, model space), carried by the head bone
        let off = ms.model.restWorldQ[hi].inverse.act(V3(0, 0.085, -0.095))
        let m = h.simdWorldTransform
        let p = m * SIMD4<Float>(off.x, off.y, off.z, 1)
        return V3(p.x, p.y, p.z)
    }

    var meshHeadPosition: V3? {
        guard let ms = mesh else { return nil }
        if ms.inRag, let r = ms.rag { return r.headPos }
        guard let h = ms.rig.bone(CharModel.B.head) else { return nil }
        let hi = ms.model.local[CharModel.B.head]
        let off = ms.model.restWorldQ[hi].inverse.act(V3(0, 0.1, 0))
        let p = h.simdWorldTransform * SIMD4<Float>(off.x, off.y, off.z, 1)
        return V3(p.x, p.y, p.z)
    }

    var meshPelvisPosition: V3? {
        guard let ms = mesh else { return nil }
        if ms.inRag, let r = ms.rag { return r.pelvisPos }
        return ms.rig.bones.first?.simdWorldPosition
    }

    // MARK: ragdoll on the skeleton

    private func boneWorld(_ ms: CharMeshState, _ k: Int) -> V3 {
        guard let n = ms.rig.bone(k) else { return simdPosition }
        return n.simdWorldPosition
    }

    private func startMeshRagdoll(_ s: CharSnap, _ ms: CharMeshState) {
        let B = CharModel.B.self
        let rd = ms.rag ?? CharRagdoll()
        ms.rag = rd
        var pts = [V3](repeating: .zero, count: CharRagdoll.count)
        pts[CharRagdoll.iHead] = meshHeadPosition ?? (boneWorld(ms, B.head) + V3(0, 0.1, 0))
        pts[CharRagdoll.iChest] = boneWorld(ms, B.neck)
        pts[CharRagdoll.iPelvis] = boneWorld(ms, B.hips)
        pts[CharRagdoll.iShL] = boneWorld(ms, B.lArm)
        pts[CharRagdoll.iShR] = boneWorld(ms, B.rArm)
        pts[CharRagdoll.iElL] = boneWorld(ms, B.lFore)
        pts[CharRagdoll.iElR] = boneWorld(ms, B.rFore)
        pts[CharRagdoll.iHandL] = boneWorld(ms, B.lHand)
        pts[CharRagdoll.iHandR] = boneWorld(ms, B.rHand)
        pts[CharRagdoll.iHipL] = boneWorld(ms, B.lUpLeg)
        pts[CharRagdoll.iHipR] = boneWorld(ms, B.rUpLeg)
        pts[CharRagdoll.iKneeL] = boneWorld(ms, B.lLeg)
        pts[CharRagdoll.iKneeR] = boneWorld(ms, B.rLeg)
        pts[CharRagdoll.iFootL] = boneWorld(ms, B.lFoot)
        pts[CharRagdoll.iFootR] = boneWorld(ms, B.rFoot)
        var v = s.vel
        if lastTime - pendingKickT < 0.8 { v = v + pendingKick; pendingKick = V3(0, 0, 0) }
        rd.start(positions: pts, vel: v, scale: ms.ragScale)
        // keep the animated local rotations of the bones the ragdoll does not drive (hands, feet, fingers)
        ms.ragPose.copy(from: ms.anim.out)
        simdPosition = s.pos
        eulerAngles.y = 0
        ms.visPos = .zero; ms.visYaw = 0; ms.visHold = 0
        ms.linger = nil
        ms.inRag = true
        ms.weaponKind = .hands
        ms.weaponNode?.removeFromParentNode(); ms.weaponNode = nil
        for n in [ms.propR, ms.propL, ms.propMop] { n?.isHidden = true }
        ms.propRName = ""
    }

    private func stepMeshRagdoll(_ s: CharSnap, _ ms: CharMeshState, dt: Float) {
        guard let r = ms.rag else { return }
        simdPosition = s.pos
        eulerAngles.y = 0
        r.step(dt: dt, pelvisTarget: s.pos)
        ragdollToPose(ms, r)
        ms.rig.write(ms.ragPose, fingers: ms.anim.fingers)
        ms.lastRagPelvis = r.pelvisPos
    }

    /// Bone rotations from the 15 particles: torso + hips frames from the shoulder / hip lines, limbs swung from
    /// their rest direction onto the particle segments, everything else keeps its last animated local rotation.
    private func ragdollToPose(_ ms: CharMeshState, _ r: CharRagdoll) {
        let m = ms.model
        let B = CharModel.B.self
        let P = r.pos
        let rest = ms.ragRest
        let up = safeN(P[CharRagdoll.iChest] - P[CharRagdoll.iPelvis], V3(0, 1, 0))
        var right = P[CharRagdoll.iShR] - P[CharRagdoll.iShL]
        right = safeN(right - up * simd_dot(right, up), V3(1, 0, 0))
        var hr = P[CharRagdoll.iHipR] - P[CharRagdoll.iHipL]
        hr = safeN(hr - up * simd_dot(hr, up), right)
        let rTorso = frameRot(rest.right, rest.up, right, up)
        let rHips = frameRot(rest.hipRight, rest.up, hr, up)
        // head swing
        var rHead = rTorso
        if m.has(B.head) && m.has(B.neck) {
            let d0 = safeN(m.restWorldP[m.local[B.head]] - m.restWorldP[m.local[B.neck]], V3(0, 1, 0))
            let d1 = safeN(P[CharRagdoll.iHead] - P[CharRagdoll.iChest], up)
            rHead = arc(rTorso.act(d0), d1) * rTorso
        }
        func limb(_ k: Int, _ child: Int, _ a: Int, _ b: Int, _ par: simd_quatf) -> simd_quatf {
            guard m.has(k), m.has(child) else { return par }
            let d0 = safeN(m.restWorldP[m.local[child]] - m.restWorldP[m.local[k]], V3(0, -1, 0))
            let d1 = safeN(P[b] - P[a], par.act(d0))
            return simd_normalize(arc(par.act(d0), d1) * par)
        }
        let rUAL = limb(B.lArm, B.lFore, CharRagdoll.iShL, CharRagdoll.iElL, rTorso)
        let rFAL = limb(B.lFore, B.lHand, CharRagdoll.iElL, CharRagdoll.iHandL, rUAL)
        let rUAR = limb(B.rArm, B.rFore, CharRagdoll.iShR, CharRagdoll.iElR, rTorso)
        let rFAR = limb(B.rFore, B.rHand, CharRagdoll.iElR, CharRagdoll.iHandR, rUAR)
        let rTL = limb(B.lUpLeg, B.lLeg, CharRagdoll.iHipL, CharRagdoll.iKneeL, rHips)
        let rSL = limb(B.lLeg, B.lFoot, CharRagdoll.iKneeL, CharRagdoll.iFootL, rTL)
        let rTR = limb(B.rUpLeg, B.rLeg, CharRagdoll.iHipR, CharRagdoll.iKneeR, rHips)
        let rSR = limb(B.rLeg, B.rFoot, CharRagdoll.iKneeR, CharRagdoll.iFootR, rTR)
        // world rotations per bone (model space == world: the node has yaw 0 during the ragdoll)
        for i in 0..<m.boneCount {
            let k = m.canon[i]
            var drive: simd_quatf? = nil
            switch k {
            case B.hips: drive = rHips
            case B.spine: drive = simd_slerp(rHips, rTorso, 0.4)
            case B.spine1: drive = simd_slerp(rHips, rTorso, 0.75)
            case B.spine2, B.lShoulder, B.rShoulder: drive = rTorso
            case B.neck: drive = simd_slerp(rTorso, rHead, 0.5)
            case B.head: drive = rHead
            case B.lArm: drive = rUAL
            case B.lFore: drive = rFAL
            case B.rArm: drive = rUAR
            case B.rFore: drive = rFAR
            case B.lUpLeg: drive = rTL
            case B.lLeg: drive = rSL
            case B.rUpLeg: drive = rTR
            case B.rLeg: drive = rSR
            default: break
            }
            let pi = m.parent[i]
            if let d = drive {
                ms.ragW[i] = simd_normalize(d * m.restWorldQ[i])
            } else if pi >= 0 && pi < i {
                ms.ragW[i] = simd_normalize(ms.ragW[pi] * ms.ragPose.q[k])
            } else { ms.ragW[i] = ms.ragPose.q[k] }
            if k >= 0 && k < B.count {
                if pi >= 0 && pi < i { ms.ragPose.q[k] = simd_normalize(ms.ragW[pi].inverse * ms.ragW[i]) } else { ms.ragPose.q[k] = ms.ragW[i] }
            }
        }
        // hips position (model space, unscaled) from the pelvis particle
        let sc = max(ms.scale, 0.01)
        ms.ragPose.hips = (P[CharRagdoll.iPelvis] - simdPosition) / sc - m.restT[0]
    }

    private func endMeshRagdoll(_ s: CharSnap, _ ms: CharMeshState) {
        ms.inRag = false
        guard let r = ms.rag else { return }
        let m = ms.model
        let P = r.pos
        // facing: the back points down = lying on the back
        let up = safeN(P[CharRagdoll.iChest] - P[CharRagdoll.iPelvis], V3(0, 1, 0))
        var right = P[CharRagdoll.iShR] - P[CharRagdoll.iShL]
        right = safeN(right - up * simd_dot(right, up), V3(1, 0, 0))
        let back = simd_cross(right, up)
        ms.getUpFront = back.y > 0.15
        // align the get-up clip's first frame to the body on the floor: head direction + pelvis position
        let clipId = ms.getUpFront ? "getup_front" : "getup_back"
        let from: Float = ms.getUpFront ? 40 : 88
        var yaw = s.yaw
        var root = V3(P[CharRagdoll.iPelvis].x, s.pos.y, P[CharRagdoll.iPelvis].z)
        if let c = CharClipLib.clip(clipId), s.pose == .getUp || s.pose == .stand {
            let fk = m.fk(clip: c, frame: Int(from))
            let hiH = m.local[CharModel.B.head], hiP = 0
            if hiH >= 0 {
                // the get-up strips the clip's root heading: undo it on the reference frame too
                let dy = c.rootAt(from / 30).w
                let q = simd_quatf(angle: -dy, axis: V3(0, 1, 0))
                let cd = q.act(fk.p[hiH] - fk.p[hiP])
                let hd = P[CharRagdoll.iHead] - P[CharRagdoll.iPelvis]
                if simd_length(V2(cd.x, cd.z)) > 0.1 && simd_length(V2(hd.x, hd.z)) > 0.1 {
                    yaw = atan2(hd.x, hd.z) - atan2(cd.x, cd.z)
                    let hipsClip = q.act(fk.p[hiP]) * ms.scale
                    let rq = simd_quatf(angle: yaw, axis: V3(0, 1, 0))
                    let h = rq.act(V3(hipsClip.x, 0, hipsClip.z))
                    root = V3(P[CharRagdoll.iPelvis].x - h.x, s.pos.y, P[CharRagdoll.iPelvis].z - h.z)
                }
            }
        }
        // re-express the ragdoll pose in the new root frame and fade from it
        let rq = simd_quatf(angle: yaw, axis: V3(0, 1, 0))
        ms.ragPose.q[0] = simd_normalize(rq.inverse * ms.ragPose.q[0])
        let pelvis = P[CharRagdoll.iPelvis]
        ms.ragPose.hips = rq.inverse.act(pelvis - root) / max(ms.scale, 0.01) - m.restT[0]
        ms.anim.fadeFromPose(ms.ragPose, dur: s.pose == .getUp ? 0.3 : 0.45)
        ms.visPos = root - s.pos
        ms.visPos.y = 0
        ms.visYaw = wrapAngle(yaw - s.yaw)
        ms.visHold = 1.2
        simdPosition = root
        eulerAngles.y = yaw
    }

    func kickMesh(_ impulse: V3) {
        guard let ms = mesh else { return }
        if ms.inRag, let r = ms.rag { r.kick(impulse) } else {
            pendingKick = impulse
            pendingKickT = lastTime
        }
    }

    // MARK: props

    private func updateMeshProps(_ s: CharSnap, _ ms: CharMeshState) {
        let active = !ms.inRag && s.pose != .down && s.pose != .gone
        // weapon in the right hand
        var wk: WeaponKind = active ? s.weapon : .hands
        if active && wk == .hands && (s.act == .taser) { wk = .taser }
        if s.pose.isGround || s.pose == .takedown || s.pose == .takenDown || s.pose == .held || s.pose == .tased { wk = .hands }
        if wk != ms.weaponKind {
            ms.weaponKind = wk
            ms.weaponNode?.removeFromParentNode()
            ms.weaponNode = nil
            if wk != .hands {
                if let real = wk == .pistol ? PropModels.pistol() : PropModels.taser() {
                    // pistol / taser model: origin = palm point, barrel -Z (the grip socket's frame)
                    real.castsShadow = false
                    ms.rig.grip.addChildNode(real)
                    ms.weaponNode = real
                } else {
                    let n = SCNNode(geometry: CharParts.prop("taser"))
                    n.castsShadow = false
                    ms.rig.handR.addChildNode(n)
                    ms.weaponNode = n
                }
            }
        }
        // built-in hand props
        var want = ""
        if active {
            switch s.act {
            case .phone, .radioCall: want = "phone"
            case .spray: want = "spray"
            case .eat: want = "food"
            case .cuff: want = "cuffs"
            default: break
            }
            if want.isEmpty && s.flags.contains(.filming) { want = "phone" }
            if wk != .hands { want = "" }
        }
        if want != ms.propRName {
            ms.propRName = want
            if want.isEmpty { ms.propR?.isHidden = true } else {
                if ms.propR == nil { let n = SCNNode(); n.castsShadow = false; ms.rig.handR.addChildNode(n); ms.propR = n }
                ms.propR?.geometry = CharParts.prop(want)
                ms.propR?.isHidden = false
            }
        }
        let bag = active && s.flags.contains(.loot)
        if bag && ms.propL == nil {
            let n = SCNNode(geometry: CharParts.prop("bag")); n.castsShadow = false
            ms.rig.handL.addChildNode(n); ms.propL = n
        }
        ms.propL?.isHidden = !bag
        let mop = active && s.act == .mop
        if mop && ms.propMop == nil, let sp = ms.rig.bone(CharModel.B.spine2) {
            let n = SCNNode(geometry: CharParts.mop()); n.castsShadow = false
            let si = ms.model.local[CharModel.B.spine2]
            let rq = ms.model.restWorldQ[si].inverse
            n.simdOrientation = rq
            n.simdPosition = rq.act(V3(0, 1.0, 0) - ms.model.restWorldP[si])
            sp.addChildNode(n); ms.propMop = n
        }
        ms.propMop?.isHidden = !mop
    }
}

/// Extra procedural pieces for archetypes that reuse a model (Santa's hat + beard, food crew visor + apron).
enum CharMeshProps {
    private static let crewColors: [UInt32] = [0xC8201E, 0xE07A12, 0x1F6FB8, 0x2E8B3E]

    /// A node at a bone whose frame is the model frame at rest (y up, -z forward), so offsets read as body offsets.
    private static func restFrame(_ m: CharModel, _ k: Int) -> SCNNode {
        let n = SCNNode()
        let i = m.local[k]
        n.simdOrientation = i >= 0 ? m.restWorldQ[i].inverse : simd_quatf(ix: 0, iy: 0, iz: 0, r: 1)
        n.castsShadow = false
        return n
    }

    static func visor(_ m: CharModel, seed: Int) -> SCNNode {
        let n = restFrame(m, CharModel.B.head)
        let col = MatLib.color(crewColors[abs(seed) % crewColors.count], rough: 0.7)
        let band = SCNTube(innerRadius: 0.1, outerRadius: 0.108, height: 0.055)
        band.firstMaterial = col
        let b = SCNNode(geometry: band)
        b.simdPosition = V3(0, 0.135, 0.005)
        b.eulerAngles.x = -0.12
        b.castsShadow = false
        n.addChildNode(b)
        let brim = SCNBox(width: 0.17, height: 0.008, length: 0.085, chamferRadius: 0.004)
        brim.firstMaterial = col
        let br = SCNNode(geometry: brim)
        br.simdPosition = V3(0, 0.122, -0.135)
        br.eulerAngles.x = 0.22
        br.castsShadow = false
        n.addChildNode(br)
        return n
    }

    static func apron(_ m: CharModel, seed: Int) -> SCNNode {
        let n = restFrame(m, CharModel.B.hips)
        let cloth = (MatLib.color(crewColors[abs(seed) % crewColors.count], rough: 0.85).copy() as? SCNMaterial) ?? SCNMaterial()
        cloth.isDoubleSided = true
        // a short bistro apron: waist to mid-thigh, a front panel curved around the belly (hips-relative, -z = front)
        let h: Float = m.hipHeight * 0.42
        let a = SCNNode(geometry: panel(radius: 0.17, depth: 0.15, arc: 1.25, top: 0.07, height: h, material: cloth))
        a.castsShadow = false
        n.addChildNode(a)
        return n
    }

    /// A curved cloth panel: an elliptic arc (half-width `radius`, forward `depth`) of `arc` radians each side of -z,
    /// from y = top down to top - height, flaring 12 % at the hem.
    private static func panel(radius: Float, depth: Float, arc: Float, top: Float, height: Float, material: SCNMaterial) -> SCNGeometry {
        let seg = 12
        var v: [SCNVector3] = [], nr: [SCNVector3] = [], uv: [CGPoint] = [], idx: [UInt16] = []
        for row in 0...1 {
            let flare: Float = row == 0 ? 1 : 1.12
            let y = top - Float(row) * height
            for i in 0...seg {
                let a = -arc + 2 * arc * Float(i) / Float(seg)
                let x = sin(a) * radius * flare, z = -cos(a) * depth * flare
                v.append(SCNVector3(x, y, z))
                let nn = simd_normalize(V3(sin(a) / radius, 0, -cos(a) / depth))
                nr.append(SCNVector3(nn.x, nn.y, nn.z))
                uv.append(CGPoint(x: Double(i) / Double(seg), y: Double(row)))
            }
        }
        let w = UInt16(seg + 1)
        for i in 0..<UInt16(seg) { idx += [i, i + w, i + 1, i + 1, i + w, i + w + 1] }
        let g = SCNGeometry(sources: [SCNGeometrySource(vertices: v), SCNGeometrySource(normals: nr), SCNGeometrySource(textureCoordinates: uv)],
                            elements: [SCNGeometryElement(indices: idx, primitiveType: .triangles)])
        g.firstMaterial = material
        return g
    }

    static func santaHat(_ m: CharModel) -> SCNNode {
        let n = SCNNode()
        let hi = m.local[CharModel.B.head]
        let rq = hi >= 0 ? m.restWorldQ[hi].inverse : simd_quatf(ix: 0, iy: 0, iz: 0, r: 1)
        n.simdOrientation = rq          // node frame = model frame at rest (y up, -z forward)
        let red = MatLib.color(0xB0141A, rough: 0.8)
        let white = MatLib.color(0xF2F0EA, rough: 0.95)
        let cone = SCNCone(topRadius: 0.012, bottomRadius: 0.105, height: 0.24)
        cone.firstMaterial = red
        let c = SCNNode(geometry: cone)
        c.simdPosition = V3(0, 0.25, 0.02)
        c.eulerAngles.x = 0.35
        n.addChildNode(c)
        let rim = SCNTorus(ringRadius: 0.1, pipeRadius: 0.028)
        rim.firstMaterial = white
        let rn = SCNNode(geometry: rim)
        rn.simdPosition = V3(0, 0.15, 0.0)
        n.addChildNode(rn)
        let ball = SCNSphere(radius: 0.035)
        ball.firstMaterial = white
        let b = SCNNode(geometry: ball)
        b.simdPosition = V3(0, 0.34, 0.1)
        n.addChildNode(b)
        let beard = SCNSphere(radius: 0.1)
        beard.firstMaterial = white
        let bd = SCNNode(geometry: beard)
        bd.simdScale = V3(0.95, 1.15, 0.6)
        bd.simdPosition = V3(0, -0.01, -0.075)
        n.addChildNode(bd)
        n.castsShadow = false
        for ch in n.childNodes { ch.castsShadow = false }
        return n
    }
}

/// `-charperf`: CPU time of the character updates (CharacterNode.apply, every character) + frame rate, written every
/// 5 s to <app tmp>/rac-charperf.txt (simctl get_app_container ... data). Render thread only.
enum CharPerf {
    static let on = DevArgs.has("-charperf")
    private static var frameT: Double = -1
    private static var winStart: Double = -1
    private static var frames = 0
    private static var calls = 0
    private static var mesh = 0
    private static var cpu: Double = 0
    private static var worst: Double = 0
    private static var cur: Double = 0
    private static var lines: [String] = []

    static func add(_ sec: Double, time: Double, isMesh: Bool) {
        if time != frameT {
            if frameT >= 0 { frames += 1; worst = max(worst, cur) }
            frameT = time
            cur = 0
        }
        calls += 1
        if isMesh { mesh += 1 }
        cpu += sec
        cur += sec
        if winStart < 0 { winStart = time }
        if time - winStart >= 5 && frames > 0 {
            let f = Double(frames)
            let l = String(format: "t=%.0f fps=%.1f chars/frame=%.1f mesh/frame=%.1f apply ms/frame avg=%.2f worst=%.2f",
                           time, f / (time - winStart), Double(calls) / f, Double(mesh) / f, cpu / f * 1000, worst * 1000)
            lines.append(l)
            let url = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("rac-charperf.txt")
            try? lines.joined(separator: "\n").write(to: url, atomically: true, encoding: .utf8)
            winStart = time; frames = 0; calls = 0; mesh = 0; cpu = 0; worst = 0
        }
    }
}
