import SceneKit
import simd

// One character instance of a CharModel: the bone node tree (rest pose), up to 3 skinned LOD nodes (built lazily,
// sharing the bones), hand sockets for props, the hidden-head material for the local first-person body.
// The animator (CharAnimator) fills a CharPose; `write` copies it to the bone nodes.

/// A full-body pose on the canonical skeleton: local bone rotations + Hips offset (metres, model space, unscaled).
final class CharPose {
    var q = [simd_quatf](repeating: simd_quatf(ix: 0, iy: 0, iz: 0, r: 1), count: CharModel.B.count)
    var hips = V3.zero
    func copy(from o: CharPose) {
        for i in 0..<q.count { q[i] = o.q[i] }
        hips = o.hips
    }
}

final class CharRig {
    let model: CharModel
    let variant: CharLookVariant
    let root = SCNNode()              // skeleton root (model space; the owner positions / scales it)
    private(set) var bones: [SCNNode] = []
    private var lodNodes: [SCNNode?]
    private var lodMatsSet: [Bool]
    private(set) var lod = -1
    private(set) var headHidden = false
    /// Socket on the right hand for built-in props modeled in forearm space (prop geometry hangs at y = -0.36).
    let handR = SCNNode()
    let handL = SCNNode()
    /// Socket on the right hand for the pistol / taser models (.rcmesh props: origin = palm point, barrel -Z).
    let grip = SCNNode()

    static let hiddenMaterial: SCNMaterial = {
        let m = SCNMaterial()
        m.colorBufferWriteMask = []
        m.writesToDepthBuffer = false
        m.readsFromDepthBuffer = false
        return m
    }()

    init(model: CharModel, variant: CharLookVariant) {
        self.model = model
        self.variant = variant
        lodNodes = [SCNNode?](repeating: nil, count: model.lodCount)
        lodMatsSet = [Bool](repeating: false, count: model.lodCount)
        root.name = "skel"
        for i in 0..<model.boneCount {
            let n = SCNNode()
            n.simdPosition = model.restT[i]
            n.simdOrientation = model.restQ[i]
            let p = model.parent[i]
            if p >= 0 && p < bones.count { bones[p].addChildNode(n) } else { root.addChildNode(n) }
            bones.append(n)
        }
        let s = CharRig.sockets(model)
        if let h = bone(CharModel.B.rHand) {
            handR.simdTransform = s.handR
            grip.simdTransform = s.grip
            h.addChildNode(handR)
            h.addChildNode(grip)
        }
        if let h = bone(CharModel.B.lHand) {
            handL.simdTransform = s.handL
            h.addChildNode(handL)
        }
    }

    func bone(_ canon: Int) -> SCNNode? {
        guard canon >= 0, canon < model.local.count else { return nil }
        let i = model.local[canon]
        return i >= 0 && i < bones.count ? bones[i] : nil
    }

    /// Shows LOD l (0 = closest), building its skinned node on first use.
    func setLOD(_ l: Int) {
        let want = max(0, min(l, model.lodCount - 1))
        if want == lod { return }
        if lodNodes[want] == nil {
            let pt0 = PerfLog.on ? CACurrentMediaTime() : 0
            defer { if PerfLog.on { PerfLog.lodBuild = max(PerfLog.lodBuild, CACurrentMediaTime() - pt0) } }
            let n = SCNNode()
            n.name = "skin\(want)"
            let g = (model.geos[want].copy() as? SCNGeometry) ?? model.geos[want]
            n.geometry = g
            let sk = SCNSkinner(baseGeometry: g, bones: bones, boneInverseBindTransforms: model.invBind,
                                boneWeights: model.skinW[want], boneIndices: model.skinJ[want])
            sk.skeleton = root
            n.skinner = sk
            let h = model.height * 1.6 + 0.6
            n.boundingBox = (min: SCNVector3(-h * 0.6, -0.6, -h * 0.6), max: SCNVector3(h * 0.6, h, h * 0.6))
            n.castsShadow = false
            root.addChildNode(n)
            lodNodes[want] = n
        }
        if !lodMatsSet[want], let n = lodNodes[want] {
            lodMatsSet[want] = true
            applyMaterials(n, lod: want)
        }
        for (i, n) in lodNodes.enumerated() { n?.isHidden = i != want }
        lod = want
    }

    private func applyMaterials(_ n: SCNNode, lod l: Int) {
        guard let g = n.geometry else { return }
        let mats = model.materials(lod: l, variant: variant)
        let slots = l < model.subMat.count ? model.subMat[l] : []
        var out: [SCNMaterial] = []
        for (ei, _) in g.elements.enumerated() {
            let slot = ei < slots.count ? slots[ei] : 0
            if slot == 1 && headHidden { out.append(CharRig.hiddenMaterial) } else { out.append(mats[min(slot, mats.count - 1)]) }
        }
        g.materials = out
    }

    /// First person: hide the head + hair submesh (the camera sits inside the head).
    func setHeadHidden(_ h: Bool) {
        if h == headHidden { return }
        headHidden = h
        for (i, n) in lodNodes.enumerated() where lodMatsSet[i] {
            if let n = n { applyMaterials(n, lod: i) }
        }
    }

    /// Copies a pose to the bone nodes (fingers optional: far characters skip them).
    func write(_ p: CharPose, fingers: Bool) {
        let m = model
        for i in 0..<m.boneCount {
            let k = m.canon[i]
            if k < 0 || k >= CharModel.B.count { continue }
            if !fingers && CharModel.B.isFinger(k) { continue }
            bones[i].simdOrientation = p.q[k]
        }
        if !bones.isEmpty { bones[0].simdPosition = m.restT[0] + p.hips }
    }

    // MARK: sockets (computed once per model)

    private struct Sockets { var handR: simd_float4x4; var handL: simd_float4x4; var grip: simd_float4x4 }
    private static var socketCache: [String: Sockets] = [:]
    private static let socketLock = NSLock()

    private static func sockets(_ m: CharModel) -> Sockets {
        socketLock.lock()
        if let s = socketCache[m.name] { socketLock.unlock(); return s }
        socketLock.unlock()
        let B = CharModel.B.self
        // built-in prop frame in the rest pose: +Y back up the fingers, +Z toward the back, origin at the palm
        func restSocket(_ hand: Int, _ mid: Int, _ fore: Int) -> simd_float4x4 {
            guard m.has(hand) else { return matrix_identity_float4x4 }
            let hi = m.local[hand]
            let hp = m.restWorldP[hi], hq = m.restWorldQ[hi]
            var f: V3
            if m.has(mid) { f = m.restWorldP[m.local[mid]] - hp } else if m.has(fore) { f = hp - m.restWorldP[m.local[fore]] } else { f = V3(0, -1, 0) }
            f = simd_normalize(f)
            let palm = hp + f * (m.has(mid) ? 0.045 : 0.07)
            let y = -f
            var z = V3(0, 0, 1) - y * simd_dot(V3(0, 0, 1), y)
            if simd_length(z) < 1e-3 { z = V3(1, 0, 0) }
            z = simd_normalize(z)
            let x = simd_cross(y, z)
            let world = simd_quatf(simd_float3x3(x, y, z))
            let lq = hq.inverse * world
            let off = lq.act(V3(0, 0.36, 0))       // built-in props sit 0.36 below their forearm origin
            var t = simd_float4x4(lq)
            let lp = hq.inverse.act(palm - hp) + off
            t.columns.3 = SIMD4<Float>(lp.x, lp.y, lp.z, 1)
            return t
        }
        let handR = restSocket(B.rHand, B.rMiddle1, B.rFore)
        let handL = restSocket(B.lHand, B.lMiddle1, B.lFore)
        // real weapons: barrel along model -Z, top +Y in the two-handed aim pose (clip pistol_idle)
        var grip = matrix_identity_float4x4
        if m.has(B.rHand), let c = CharClipLib.clip("pistol_idle") {
            let w = m.fk(clip: c, frame: 0)
            let hi = m.local[B.rHand]
            let hp = w.p[hi], hq = w.q[hi]
            var f = V3(0, 0, -1)
            if m.has(B.rMiddle1) { f = simd_normalize(w.p[m.local[B.rMiddle1]] - hp) }
            let palm = hp + f * 0.04 + V3(0, -0.012, 0)
            let lq = hq.inverse
            grip = simd_float4x4(lq)
            let lp = hq.inverse.act(palm - hp)
            grip.columns.3 = SIMD4<Float>(lp.x, lp.y, lp.z, 1)
        }
        let s = Sockets(handR: handR, handL: handL, grip: grip)
        socketLock.lock(); socketCache[m.name] = s; socketLock.unlock()
        return s
    }
}
