import SceneKit
import UIKit
import simd

// A character: stylized human (or raccoon) built from Look + Archetype, procedural walk/run/sit/fight/emote
// animation with wobbly Gang-Beasts secondary motion, and a client-side verlet RAGDOLL for .down driven by the
// authoritative snapshot root + knockdown impulses. Name tag billboard for guards.
// The renderer only uses this public API.
// Animation targets live in CharAnim.swift (extension).

enum CharMarker { case none, suspect, kid, partner }

/// Spring channel indices.
enum Ch {
    static let lean = 0, roll = 1, yaw = 2, drop = 3
    static let tLean = 4, tRoll = 5, tYaw = 6
    static let hPitch = 7, hYaw = 8, hRoll = 9
    static let aL = 10          // pitch, outward, twist, elbow
    static let aR = 14
    static let lL = 18          // hip pitch, outward, knee
    static let lR = 21
    static let sway = 24, fwd = 25
    static let n = 26
}

enum CharProp: Int { case none = 0, taser, phone, spray, food, cuffs }

final class CharacterNode: SCNNode {
    let charId: CharID
    let arch: Archetype
    let look: Look
    let nameText: String?
    let slotColor: UInt32?
    let quality: GraphicsQuality
    let isRaccoon: Bool
    let character: GuardCharacter?      // playable guard model (TINY TERRY / LUKE WARM / DEPUTY DEB / SGT. NACHO); nil = NPC / bot look

    let rig = SCNNode()
    let hips = SCNNode(), torso = SCNNode(), head = SCNNode(), face = SCNNode()
    let armU = [SCNNode(), SCNNode()], armF = [SCNNode(), SCNNode()]
    let legT = [SCNNode(), SCNNode()], legS = [SCNNode(), SCNNode()]
    var costumeHead: SCNNode?
    var skinNode: SCNNode?
    var board: SCNNode?
    var propR: SCNNode?, propL: SCNNode?, propT: SCNNode?
    var curProp: CharProp = .none
    var assets: CharAssets?
    var rBody = SCNNode(), rHead = SCNNode(), rTail = SCNNode()
    let rLeg = [SCNNode(), SCNNode(), SCNNode(), SCNNode()]
    var rs: Float = 1
    var hs: Float = 1
    var tag: SCNNode?
    var tagY: Float = 2.1
    var markerNode: SCNNode?
    var ringNode: SCNNode?
    var marker: CharMarker = .none
    let shadow = SCNNode()
    var faceGeo: SCNGeometry?

    // animation state
    let sp = CharSprings(Ch.n)
    var phase: Float = 0
    var seed: Float = 0
    var needsSnap = true
    var lastPose: Pose = .stand
    var lastAct: Act = .none
    var prevVel = V3(0, 0, 0)
    var accel = V3(0, 0, 0)
    var spinAngle: Float = 0
    var faceExpr = 0
    var faceGaze = 0
    var gazeUntil: Float = 0
    var lastFaceKey = -1
    var kMulArms: Float = 1
    var stiffMode = false
    var jitter: Float = 0
    var lodFar = false
    var accumDt: Float = 0
    var fpHidden = false
    var vehIdCache: VehID = 0
    var vehKindCache: VehKind?
    var firstFrame = true
    /// The skinned model + mocap body (CharMeshNode.swift); nil = the procedural body below.
    var mesh: CharMeshState?

    // ragdoll
    var ragdoll: CharRagdoll?
    var inRagdoll = false
    var pendingKick = V3(0, 0, 0)
    var pendingKickT: Double = -10
    var lastTime: Double = 0
    var blendFrom: [simd_float4x4] = []
    var blendT: Float = 99
    var blendDur: Float = 0.35
    var lastRootPos = V3(0, 0, 0)

    static weak var camNode: SCNNode?

    init(snap: CharSnap, look: Look, name: String?, slotColor: UInt32?, quality: GraphicsQuality, character: GuardCharacter? = nil) {
        self.character = character
        charId = snap.id
        arch = snap.arch
        self.look = look
        nameText = name
        self.slotColor = slotColor
        self.quality = quality
        isRaccoon = snap.arch == .raccoon
        super.init()
        self.name = "char\(snap.id)"
        addChildNode(rig)
        seed = hashf(UInt32(snap.id) &* 2654435761 &+ snap.seed, 7) * 100
        rs = snap.arch == .kid ? Tune.kidScale : look.heightScale
        if snap.arch == .raccoon { rs = 1 }
        if !isRaccoon, let ms = CharacterNode.meshFor(snap: snap, look: look, character: character) {
            mesh = ms
            rs = ms.scale
        }
        rig.simdScale = V3(rs, rs, rs)
        if let ms = mesh { buildMesh(ms) } else if isRaccoon { buildRaccoon() } else { buildHuman(slot: snap.slot) }
        buildShadow()
        buildTag()
        configureSprings()
        setShadowCasting(rig, false)   // blob shadow only (perf)
        face.castsShadow = false
        shadow.castsShadow = false
        tag?.castsShadow = false
        simdPosition = snap.pos
        lastRootPos = snap.pos
        eulerAngles.y = snap.yaw
        if snap.pose == .gone { isHidden = true }
    }

    required init?(coder: NSCoder) { nil }

    func setShadowCasting(_ n: SCNNode, _ on: Bool) {
        n.castsShadow = on
        for c in n.childNodes { setShadowCasting(c, on) }
    }

    // MARK: build

    private func buildHuman(slot: Int8) {
        let hex: UInt32 = (arch == .officer && slotColor != nil) ? (slotColor ?? 0) : 0
        let a = CharParts.humanoid(arch: arch, look: look, slotColor: hex)
        assets = a
        hs = a.headScale
        let skinned = a.skin != nil
        rig.addChildNode(hips)
        if !skinned { hips.geometry = a.pelvis }
        hips.simdPosition = V3(0, CD.hipsY, 0)
        hips.addChildNode(torso)
        if !skinned { torso.geometry = a.torso }
        torso.simdPosition = V3(0, CD.torsoY, 0)
        torso.addChildNode(head)
        if !skinned { head.geometry = a.head }
        head.simdPosition = V3(0, CD.neckY, 0)
        do {
            head.addChildNode(face)
            if let g = CharParts.faceCap().copy() as? SCNGeometry {
                faceGeo = g
                g.materials = [CharTex.faceMaterial(expr: 0, eyes: Int(look.eyes), gaze: 0, raccoon: false)]
                face.geometry = g
            }
            face.simdScale = V3(hs, hs, hs)
            face.simdPosition = V3(0, CD.headC * hs, 0)
            face.renderingOrder = 10
        }
        if let ch = a.costumeHead {
            let n = SCNNode(geometry: ch)
            head.addChildNode(n)
            costumeHead = n
        }
        let sx = a.shoulderX
        let hx = a.hipX
        for s in 0..<2 {
            let side: Float = s == 0 ? -1 : 1
            if !skinned { armU[s].geometry = s == 0 ? a.upperL : a.upperR }
            armU[s].simdPosition = V3(side * sx, CD.shoulderY, 0)
            torso.addChildNode(armU[s])
            if !skinned { armF[s].geometry = s == 0 ? a.foreL : a.foreR }
            armF[s].simdPosition = V3(0, -CD.upperArm, 0)
            armU[s].addChildNode(armF[s])
            if !skinned { legT[s].geometry = a.thigh }
            legT[s].simdPosition = V3(side * hx, 0, 0)
            hips.addChildNode(legT[s])
            if !skinned { legS[s].geometry = a.shin }
            legS[s].simdPosition = V3(0, -CD.thigh, 0)
            legT[s].addChildNode(legS[s])
        }
        if let sk = a.skin {
            let bones = [hips, torso, head, armU[0], armU[1], armF[0], armF[1], legT[0], legT[1], legS[0], legS[1]]
            let rest = CharSkin.restOffsets(shoulderX: sx, hipX: hx)
            let n = SCNNode()
            n.name = "skin"
            rig.addChildNode(n)
            CharSkin.attach(sk, to: n, bones: bones, rest: rest, skeleton: rig)
            skinNode = n
        }
    }

    private func buildRaccoon() {
        let a = CharParts.raccoonAssets()
        rig.addChildNode(rBody)
        rBody.geometry = a.body
        rBody.simdPosition = V3(0, 0.2, 0)
        rBody.addChildNode(rHead)
        rHead.geometry = a.head
        rHead.simdPosition = V3(0, 0.05, -0.22)
        rHead.addChildNode(face)
        if let g = CharParts.faceCap().copy() as? SCNGeometry {
            faceGeo = g
            g.materials = [CharTex.faceMaterial(expr: 0, eyes: 0, gaze: 0, raccoon: true)]
            face.geometry = g
        }
        face.simdScale = V3(0.6, 0.57, 0.6)
        face.simdPosition = V3(0, 0, 0)
        face.renderingOrder = 10
        rBody.addChildNode(rTail)
        rTail.geometry = a.tail
        rTail.simdPosition = V3(0, 0.03, 0.15)
        let pos: [V3] = [V3(-0.07, -0.05, -0.12), V3(0.07, -0.05, -0.12), V3(-0.07, -0.05, 0.12), V3(0.07, -0.05, 0.12)]
        for i in 0..<4 {
            rLeg[i].geometry = a.leg
            rLeg[i].simdPosition = pos[i]
            rBody.addChildNode(rLeg[i])
        }
    }

    private func buildShadow() {
        if let g = CharParts.blobGeometry().copy() as? SCNGeometry {
            g.materials = [CharTex.blob(ring: false)]
            shadow.geometry = g
        }
        shadow.eulerAngles.x = -.pi / 2
        let r: Float = isRaccoon ? 0.7 : 1.0 * max(rs, 0.7) * (mesh.map { max(1, $0.model.height / 1.75) } ?? 1)
        shadow.simdScale = V3(r, r, r)
        shadow.simdPosition = V3(0, 0.03, 0)
        shadow.renderingOrder = -5
        addChildNode(shadow)
    }

    private func buildTag() {
        guard let n = nameText, !n.isEmpty else { return }
        let t = SCNNode()
        if let g = CharParts.tagGeometry().copy() as? SCNGeometry {
            g.materials = [CharTex.nameTag(name: n, color: slotColor ?? 0xFFFFFF)]
            t.geometry = g
        }
        let bc = SCNBillboardConstraint()
        bc.freeAxes = .all
        t.constraints = [bc]
        t.renderingOrder = 20
        var top: Float = 1.82
        if look.hat == HatStyle.campaign.rawValue { top += 0.15 }
        if let ms = mesh { top = ms.model.height + 0.02 }
        tagY = top * rs + 0.26
        t.simdPosition = V3(0, tagY, 0)
        addChildNode(t)
        tag = t
    }

    private func configureSprings() {
        for i in 0..<Ch.n { sp.k[i] = 110; sp.z[i] = 0.5 }
        for i in [Ch.lean, Ch.roll, Ch.yaw] { sp.k[i] = 90; sp.z[i] = 0.55 }
        sp.k[Ch.drop] = 160; sp.z[Ch.drop] = 0.6
        for i in [Ch.tLean, Ch.tRoll, Ch.tYaw] { sp.k[i] = 70; sp.z[i] = 0.32 }
        for i in [Ch.hPitch, Ch.hYaw, Ch.hRoll] { sp.k[i] = 62; sp.z[i] = 0.26 }
        for b in [Ch.aL, Ch.aR] {
            for j in 0..<4 { sp.k[b + j] = 85; sp.z[b + j] = 0.36 }
            sp.z[b + 3] = 0.3
        }
        for b in [Ch.lL, Ch.lR] { for j in 0..<3 { sp.k[b + j] = 240; sp.z[b + j] = 0.72 } }
        sp.k[Ch.sway] = 120; sp.z[Ch.sway] = 0.6
        sp.k[Ch.fwd] = 120; sp.z[Ch.fwd] = 0.6
    }

    // MARK: public API

    /// Called every frame with the interpolated snapshot of this character.
    func apply(_ s: CharSnap, dt: Float, time: Double) {
        if CharPerf.on {
            let t0 = CACurrentMediaTime()
            applyBody(s, dt: dt, time: time)
            CharPerf.add(CACurrentMediaTime() - t0, time: time, isMesh: mesh != nil)
            return
        }
        applyBody(s, dt: dt, time: time)
    }

    private func applyBody(_ s: CharSnap, dt: Float, time: Double) {
        let dtc = clampf(dt, 0.0005, 0.05)
        lastTime = time
        let t = Float(time.truncatingRemainder(dividingBy: 4096))
        // distance LOD
        var dist: Float = 0
        if let cp = cameraPos() { dist = simd_length(cp - s.pos) }
        if s.pose == .gone || dist > 70 {
            if !isHidden { isHidden = true }
            simdPosition = s.pos
            lastRootPos = s.pos
            return
        }
        if isHidden { isHidden = false }
        if let ms = mesh {
            applyMesh(s, ms, dist: dist, dt: dtc, t: t)
            updateDecor(s, dist: dist, t: t, dt: dtc)
            firstFrame = false
            lastPose = s.pose
            lastAct = s.act
            return
        }
        let far = dist > 35
        if far != lodFar { lodFar = far; face.isHidden = far; if !isRaccoon { costumeHead?.isHidden = false } }
        // far characters animate at a reduced rate
        accumDt += dtc
        if dist > 45 && !inRagdoll && s.pose != .down && !firstFrame {
            if accumDt < 0.05 { simdPosition = s.pos; eulerAngles.y = s.yaw; return }
        }
        let adt = accumDt
        accumDt = 0

        let wantRag = s.pose == .down && !isRaccoon
        if wantRag && !inRagdoll { startRagdoll(s) }
        if !wantRag && inRagdoll { endRagdoll() }

        if isRaccoon {
            simdPosition = s.pos
            eulerAngles.y = s.yaw
            animateRaccoon(s, dt: adt, t: t)
            updateDecor(s, dist: dist, t: t, dt: adt)
            firstFrame = false
            return
        }

        if inRagdoll {
            stepRagdoll(s, dt: adt, t: t)
            updateDecor(s, dist: dist, t: t, dt: adt)
            firstFrame = false
            lastPose = s.pose
            lastAct = s.act
            return
        }

        simdPosition = s.pos
        eulerAngles.y = s.yaw
        // low-passed acceleration for lean / wobble
        if !firstFrame {
            let a = (s.vel - prevVel) / max(adt, 0.001)
            accel = accel + (a - accel) * min(1, adt * 8)
        }
        prevVel = s.vel
        computeTargets(s, dt: adt, t: t)
        if needsSnap || firstFrame { sp.snap(); needsSnap = false }
        sp.step(adt, kMul: stiffMode ? 2.5 : 1)
        writeNodes(s, t: t)
        if blendT < blendDur { applyBlend(dt: adt) }
        updateDecor(s, dist: dist, t: t, dt: adt)
        lastPose = s.pose
        lastAct = s.act
        firstFrame = false
    }

    /// Knockdown / yeet / run-over impulse (m/s) from a GameEvent: kick the ragdoll.
    func kick(_ impulse: V3) {
        let spd = simd_length(impulse)
        if mesh != nil { kickMesh(impulse); return }
        if inRagdoll, let r = ragdoll {
            r.kick(impulse)
        } else {
            pendingKick = impulse
            pendingKickT = lastTime
            // snap the head back and lurch the body even before the ragdoll starts
            let f = min(spd * 0.9, 12)
            sp.v[Ch.hPitch] -= f
            sp.v[Ch.tLean] -= f * 0.3
            for b in [Ch.aL, Ch.aR] { sp.v[b] += f * 0.6 }
        }
    }

    /// Hide the body for the local first-person player (shown again while ragdolling).
    func setFirstPersonHidden(_ hidden: Bool) {
        if hidden == fpHidden { return }
        fpHidden = hidden
        if let ms = mesh, CharHeadCam.enabled {
            // true first person: the body stays visible (own arms + legs from the mocap), only the head is hidden
            ms.fpBody = hidden
            ms.rig.setHeadHidden(hidden)
            rig.isHidden = false
        } else {
            rig.isHidden = hidden
        }
        tag?.isHidden = hidden
        shadow.isHidden = hidden
        markerNode?.isHidden = hidden || marker == .none
        ringNode?.isHidden = hidden || marker != .suspect
    }

    func setMarker(_ m: CharMarker) {
        if m == marker { return }
        marker = m
        if m == .none {
            markerNode?.isHidden = true
            ringNode?.isHidden = true
            return
        }
        if markerNode == nil {
            let n = SCNNode()
            if let g = CharParts.markerGeometry().copy() as? SCNGeometry { n.geometry = g }
            let bc = SCNBillboardConstraint(); bc.freeAxes = .all
            n.constraints = [bc]
            n.renderingOrder = 30
            n.castsShadow = false
            addChildNode(n)
            markerNode = n
        }
        let col: UInt32 = slotColor ?? 0xFFC53D
        let kind = m == .suspect ? 0 : (m == .kid ? 1 : 2)
        markerNode?.geometry?.materials = [CharTex.marker(kind: kind, color: col)]
        markerNode?.isHidden = fpHidden
        if m == .suspect {
            if ringNode == nil {
                let r = SCNNode()
                if let g = CharParts.blobGeometry().copy() as? SCNGeometry { g.materials = [CharTex.blob(ring: true)]; r.geometry = g }
                r.eulerAngles.x = -.pi / 2
                r.simdPosition = V3(0, 0.035, 0)
                r.simdScale = V3(1.6, 1.6, 1.6)
                r.renderingOrder = -4
                r.castsShadow = false
                addChildNode(r)
                ringNode = r
            }
            ringNode?.isHidden = fpHidden
        } else {
            ringNode?.isHidden = true
        }
    }

    /// World positions for the ragdoll camera.
    var headPosition: V3 {
        if mesh != nil, let p = meshHeadPosition { return p }
        if inRagdoll, let r = ragdoll { return r.headPos }
        if isRaccoon { return simdPosition + V3(0, 0.3, 0) }
        let m = head.simdWorldTransform
        let p = m * SIMD4<Float>(0, CD.headC * hs, 0, 1)
        return V3(p.x, p.y, p.z)
    }
    var pelvisPosition: V3 {
        if mesh != nil, let p = meshPelvisPosition { return p }
        if inRagdoll, let r = ragdoll { return r.pelvisPos }
        if isRaccoon { return simdPosition + V3(0, 0.2, 0) }
        return hips.simdWorldPosition
    }

    // MARK: per-frame decor (face, props, tag, marker, shadow, flags)

    func cameraPos() -> V3? {
        if CharacterNode.camNode == nil || CharacterNode.camNode?.parent == nil {
            var top: SCNNode = self
            while let up = top.parent { top = up }
            CharacterNode.camNode = top.childNodes.first(where: { $0.camera != nil })
        }
        return CharacterNode.camNode?.simdWorldPosition
    }

    func updateDecor(_ s: CharSnap, dist: Float, t: Float, dt: Float) {
        // face
        if !lodFar && faceGeo != nil { updateFace(s, t: t) }
        // props / flags (the mesh body places its own props in applyMesh)
        if !isRaccoon && mesh == nil { updateProps(s) }
        let ragdoll = activeRagdoll
        let inRagdoll = ragdoll != nil
        // costume head
        if let ch = costumeHead { ch.isHidden = !s.flags.contains(.costume) }
        // skateboard
        if s.flags.contains(.onBoard) && s.pose != .down && !isRaccoon {
            if board == nil {
                let b = SCNNode(geometry: CharParts.skateboard())
                b.castsShadow = false
                rig.addChildNode(b)
                board = b
            }
            board?.isHidden = false
        } else { board?.isHidden = true }
        // name tag: scale with distance, ragdoll follows the head
        if let tg = tag {
            let k = clampf(dist / 9, 1, 3.2)
            tg.simdScale = V3(k, k, k)
            if inRagdoll, let r = ragdoll {
                tg.simdPosition = r.headPos - simdPosition + V3(0, 0.45 * k * 0.5 + 0.2, 0)
            } else {
                tg.simdPosition = V3(0, tagY + (k - 1) * 0.08, 0)
            }
        }
        if let mk = markerNode, marker != .none {
            let bob = sin(t * 3.2 + seed) * 0.05
            let base: Float = (tag != nil ? tagY + 0.28 * clampf(dist / 9, 1, 3.2) : tagY + 0.12)
            var p = V3(0, base + bob + (marker == .suspect ? 0.1 : 0), 0)
            if inRagdoll, let r = ragdoll { p = r.headPos - simdPosition + V3(0, 0.75, 0) }
            mk.simdPosition = p
            let k = clampf(dist / 12, 1, 2.6)
            mk.simdScale = V3(k, k, k)
        }
        // shadow on the floor under the pelvis
        if inRagdoll, let r = ragdoll {
            let p = r.pelvisPos
            var fy: Float = 0
            if CharRagdoll.floorOverride != nil { fy = CharRagdoll.floorOverride ?? 0 }
            else if let g = Mall.shared.groundBelow(V2(p.x, p.z), y: p.y, tolerance: 0.5) { fy = g.y }
            let h = max(0, p.y - fy)
            let sc = max(0.5, 1.2 - h * 0.15)
            shadow.simdPosition = V3(p.x - simdPosition.x, fy - simdPosition.y + 0.03, p.z - simdPosition.z)
            shadow.simdScale = V3(sc, sc, sc)
        } else {
            shadow.simdPosition = V3(0, 0.03, 0)
            let r: Float = isRaccoon ? 0.7 : max(rs, 0.7) * (mesh.map { max(1, $0.model.height / 1.75) } ?? 1)
            shadow.simdScale = V3(r, r, r)
        }
        if let rn = ringNode, marker == .suspect {
            let pulse = 1.6 + 0.12 * sin(t * 4)
            rn.simdScale = V3(pulse, pulse, pulse)
        }
    }

    /// The ragdoll currently driving the body (procedural or mesh), nil while animated.
    var activeRagdoll: CharRagdoll? {
        if let ms = mesh { return ms.inRag ? ms.rag : nil }
        return inRagdoll ? ragdoll : nil
    }

    private func updateFace(_ s: CharSnap, t: Float) {
        // blink
        var expr = faceExpr
        let bp = fmodf(t + seed, 3.6)
        if bp < 0.12 && expr != 2 && expr != 8 && expr != 6 { expr = 7 }
        if t > gazeUntil {
            let r = hashf(UInt32(truncatingIfNeeded: Int(t * 10)) &+ UInt32(charId), 3)
            gazeUntil = t + 0.7 + r * 2.0
            let pick = Int(r * 61) % 7
            faceGaze = [0, 0, 1, 2, 3, 4, 0][pick]
        }
        var gz = faceGaze
        if abs(sp.p[Ch.hYaw]) > 0.28 { gz = sp.p[Ch.hYaw] > 0 ? 2 : 1 }
        if expr == 2 || expr == 8 || expr == 6 { gz = 0 }
        let key = expr * 100 + gz
        if key == lastFaceKey { return }
        lastFaceKey = key
        faceGeo?.materials = [CharTex.faceMaterial(expr: expr, eyes: Int(look.eyes), gaze: gz, raccoon: isRaccoon)]
    }

    private func updateProps(_ s: CharSnap) {
        var want: CharProp = .none
        switch s.act {
        case .taser: want = .taser
        case .phone: want = .phone
        case .spray: want = .spray
        case .eat: want = .food
        case .cuff: want = .cuffs
        default: break
        }
        if want == .none && s.flags.contains(.filming) { want = .phone }
        if s.pose == .down || s.pose == .gone { want = .none }
        if want != curProp {
            curProp = want
            if want == .none { propR?.isHidden = true } else {
                if propR == nil { let n = SCNNode(); n.castsShadow = false; armF[1].addChildNode(n); propR = n }
                var pn = "cuffs"
                switch want {
                case .taser: pn = "taser"
                case .phone: pn = "phone"
                case .spray: pn = "spray"
                case .food: pn = "food"
                default: break
                }
                propR?.geometry = CharParts.prop(pn)
                propR?.isHidden = false
            }
        }
        // shopping bag in the left hand
        let bag = s.flags.contains(.loot) && s.pose != .down
        if bag {
            if propL == nil { let n = SCNNode(geometry: CharParts.prop("bag")); n.castsShadow = false; armF[0].addChildNode(n); propL = n }
            propL?.isHidden = false
        } else { propL?.isHidden = true }
        // mop
        let mop = s.act == .mop && s.pose != .down
        if mop {
            if propT == nil { let n = SCNNode(geometry: CharParts.mop()); n.castsShadow = false; torso.addChildNode(n); propT = n }
            propT?.isHidden = false
        } else { propT?.isHidden = true }
    }

    // MARK: ragdoll integration

    func wp(_ n: SCNNode, _ local: V3) -> V3 {
        let m = n.simdWorldTransform
        let r = m * SIMD4<Float>(local.x, local.y, local.z, 1)
        return V3(r.x, r.y, r.z)
    }

    private func startRagdoll(_ s: CharSnap) {
        let rd = ragdoll ?? CharRagdoll()
        ragdoll = rd
        let hsd = hs
        var pts = [V3](repeating: V3(0, 0, 0), count: CharRagdoll.count)
        pts[CharRagdoll.iHead] = wp(head, V3(0, CD.headC * hsd, 0))
        pts[CharRagdoll.iChest] = head.simdWorldPosition
        pts[CharRagdoll.iPelvis] = hips.simdWorldPosition
        pts[CharRagdoll.iShL] = armU[0].simdWorldPosition
        pts[CharRagdoll.iShR] = armU[1].simdWorldPosition
        pts[CharRagdoll.iElL] = armF[0].simdWorldPosition
        pts[CharRagdoll.iElR] = armF[1].simdWorldPosition
        pts[CharRagdoll.iHandL] = wp(armF[0], V3(0, -0.34, 0))
        pts[CharRagdoll.iHandR] = wp(armF[1], V3(0, -0.34, 0))
        pts[CharRagdoll.iHipL] = legT[0].simdWorldPosition
        pts[CharRagdoll.iHipR] = legT[1].simdWorldPosition
        pts[CharRagdoll.iKneeL] = legS[0].simdWorldPosition
        pts[CharRagdoll.iKneeR] = legS[1].simdWorldPosition
        pts[CharRagdoll.iFootL] = wp(legS[0], V3(0, -0.34, 0))
        pts[CharRagdoll.iFootR] = wp(legS[1], V3(0, -0.34, 0))
        var v = s.vel
        if lastTime - pendingKickT < 0.8 { v = v + pendingKick; pendingKick = V3(0, 0, 0) }
        rd.start(positions: pts, vel: v, scale: rs)
        simdPosition = s.pos
        eulerAngles.y = 0
        inRagdoll = true
        blendT = 99
        jitter = 0
        for n in [propR, propL, propT] { n?.isHidden = true }
        curProp = .none
    }

    private func endRagdoll() {
        inRagdoll = false
        // remember where the bones were; blend into the standing animation
        blendFrom = boneNodes().map { $0.simdWorldTransform }
        blendT = 0
        needsSnap = true
        eulerAngles.y = 0
    }

    func boneNodes() -> [SCNNode] {
        [hips, torso, head, armU[0], armU[1], armF[0], armF[1], legT[0], legT[1], legS[0], legS[1]]
    }

    private func applyBlend(dt: Float) {
        blendT += dt
        if blendFrom.count != 11 { blendT = 99; return }
        let nodes = boneNodes()
        let w = 1 - smooth01(blendT / blendDur)
        var targets: [simd_float4x4] = []
        for n in nodes { targets.append(n.simdWorldTransform) }
        for i in 0..<nodes.count {
            let a = blendFrom[i], b = targets[i]
            let pa = V3(a.columns.3.x, a.columns.3.y, a.columns.3.z)
            let pb = V3(b.columns.3.x, b.columns.3.y, b.columns.3.z)
            let qa = simd_quatf(simd_float3x3(columns: (simd_normalize(V3(a.columns.0.x, a.columns.0.y, a.columns.0.z)),
                                                         simd_normalize(V3(a.columns.1.x, a.columns.1.y, a.columns.1.z)),
                                                         simd_normalize(V3(a.columns.2.x, a.columns.2.y, a.columns.2.z)))))
            let qb = simd_quatf(simd_float3x3(columns: (simd_normalize(V3(b.columns.0.x, b.columns.0.y, b.columns.0.z)),
                                                         simd_normalize(V3(b.columns.1.x, b.columns.1.y, b.columns.1.z)),
                                                         simd_normalize(V3(b.columns.2.x, b.columns.2.y, b.columns.2.z)))))
            let q = simd_slerp(qb, qa, w)
            let p = pb + (pa - pb) * w
            let m3 = simd_float3x3(q)
            var m = simd_float4x4(1)
            m.columns.0 = SIMD4<Float>(m3.columns.0 * rs, 0)
            m.columns.1 = SIMD4<Float>(m3.columns.1 * rs, 0)
            m.columns.2 = SIMD4<Float>(m3.columns.2 * rs, 0)
            m.columns.3 = SIMD4<Float>(p.x, p.y, p.z, 1)
            nodes[i].simdWorldTransform = m
        }
    }

    private func stepRagdoll(_ s: CharSnap, dt: Float, t: Float) {
        guard let r = ragdoll else { return }
        simdPosition = s.pos
        eulerAngles.y = 0
        // the snapshot's pos for a ragdoll is the pelvis (+ height above the floor)
        r.step(dt: dt, pelvisTarget: s.pos + V3(0, 0, 0))
        let P = r.pos
        let up0 = simd_normalize(P[CharRagdoll.iChest] - P[CharRagdoll.iPelvis])
        var right = P[CharRagdoll.iShR] - P[CharRagdoll.iShL]
        right = safeNormalize(right - up0 * simd_dot(right, up0), fallback: V3(1, 0, 0))
        let back = simd_cross(right, up0)
        // hips
        var rh = P[CharRagdoll.iHipR] - P[CharRagdoll.iHipL]
        rh = safeNormalize(rh - up0 * simd_dot(rh, up0), fallback: right)
        setWorld(hips, P[CharRagdoll.iPelvis], rh, up0, simd_cross(rh, up0))
        setWorld(torso, P[CharRagdoll.iPelvis] + up0 * (CD.torsoY * rs), right, up0, back)
        let hu = safeNormalize(P[CharRagdoll.iHead] - P[CharRagdoll.iChest], fallback: up0)
        let hr = safeNormalize(right - hu * simd_dot(right, hu), fallback: right)
        setWorld(head, P[CharRagdoll.iChest], hr, hu, simd_cross(hr, hu))
        let fwdHint = -back
        boneFrame(armU[0], P[CharRagdoll.iShL], P[CharRagdoll.iElL], fwdHint)
        boneFrame(armU[1], P[CharRagdoll.iShR], P[CharRagdoll.iElR], fwdHint)
        boneFrame(armF[0], P[CharRagdoll.iElL], P[CharRagdoll.iHandL], fwdHint)
        boneFrame(armF[1], P[CharRagdoll.iElR], P[CharRagdoll.iHandR], fwdHint)
        boneFrame(legT[0], P[CharRagdoll.iHipL], P[CharRagdoll.iKneeL], fwdHint)
        boneFrame(legT[1], P[CharRagdoll.iHipR], P[CharRagdoll.iKneeR], fwdHint)
        boneFrame(legS[0], P[CharRagdoll.iKneeL], P[CharRagdoll.iFootL], fwdHint)
        boneFrame(legS[1], P[CharRagdoll.iKneeR], P[CharRagdoll.iFootR], fwdHint)
        // dizzy / flying face
        faceExpr = s.flags.contains(.dazed) ? 6 : (simd_length(s.vel) > 3 ? 2 : (s.flags.contains(.subdued) ? 8 : 7))
        board?.isHidden = true
    }

    func safeNormalize(_ v: V3, fallback: V3) -> V3 {
        let l = simd_length(v)
        return l > 1e-5 ? v / l : fallback
    }

    private func setWorld(_ n: SCNNode, _ p: V3, _ x: V3, _ y: V3, _ z: V3) {
        var m = simd_float4x4(1)
        m.columns.0 = SIMD4<Float>(x * rs, 0)
        m.columns.1 = SIMD4<Float>(y * rs, 0)
        m.columns.2 = SIMD4<Float>(z * rs, 0)
        m.columns.3 = SIMD4<Float>(p.x, p.y, p.z, 1)
        n.simdWorldTransform = m
    }

    /// Orients a bone that hangs along local -y from `a` toward `b`, keeping its local -z (forward) near `hint`.
    private func boneFrame(_ n: SCNNode, _ a: V3, _ b: V3, _ hint: V3) {
        let d = safeNormalize(b - a, fallback: V3(0, -1, 0))
        let y = -d
        var f = hint - d * simd_dot(d, hint)
        if simd_length(f) < 1e-4 { f = V3(0, 0, -1) - d * d.z }
        f = safeNormalize(f, fallback: V3(0, 0, -1))
        let z = -f
        let x = simd_cross(y, z)
        setWorld(n, a, x, y, z)
    }
}
