import SceneKit
import UIKit

// Props (loot bag, skateboard, ring light, wet floor sign, pretzel, mascot head, phone, fries) and decals
// (graffiti, spills, glass, trash, scorch) from the snapshot. Nodes are pooled per kind; geometry is shared.

final class SceneWorldNodes {
    let node = SCNNode()
    private struct Entry { var node: SCNNode; var kind: Int; var stamp: UInt32 }
    private var props: [PropID: Entry] = [:]
    private var decals: [UInt16: Entry] = [:]
    private var propTemplates: [PropKind: SCNNode] = [:]
    private var propFree: [PropKind: [SCNNode]] = [:]
    private var decalPlanes: [Int: SCNGeometry] = [:]
    private var decalFree: [Int: [SCNNode]] = [:]
    private var stamp: UInt32 = 0
    private var scratch: [UInt16] = []

    init() {
        node.name = "worldNodes"
    }

    func sync(snap: WorldSnapshot, local: LocalView, time: Float) {
        stamp &+= 1
        let lp = local.pos
        // props
        for p in snap.props {
            let far = dist2(p.pos, lp) > 70
            if var e = props[p.id] {
                e.stamp = stamp
                props[p.id] = e
                place(e.node, p, far: far)
            } else if !far {
                let n = acquireProp(p.kind)
                props[p.id] = Entry(node: n, kind: Int(p.kind.rawValue), stamp: stamp)
                place(n, p, far: false)
            }
        }
        scratch.removeAll(keepingCapacity: true)
        for (id, e) in props where e.stamp != stamp { scratch.append(id) }
        for id in scratch {
            if let e = props.removeValue(forKey: id), let k = PropKind(rawValue: UInt8(e.kind)) { releaseProp(e.node, k) }
        }
        // decals
        for d in snap.decals {
            let far = dist2(d.pos, lp) > 80
            if var e = decals[d.id] {
                e.stamp = stamp
                decals[d.id] = e
                placeDecal(e.node, d, far: far)
            } else if !far {
                let (n, key) = acquireDecal(d)
                decals[d.id] = Entry(node: n, kind: key, stamp: stamp)
                placeDecal(n, d, far: false)
            }
        }
        scratch.removeAll(keepingCapacity: true)
        for (id, e) in decals where e.stamp != stamp { scratch.append(id) }
        for id in scratch {
            if let e = decals.removeValue(forKey: id) {
                e.node.isHidden = true
                decalFree[e.kind, default: []].append(e.node)
            }
        }
        _ = time
    }

    // MARK: props

    private func place(_ n: SCNNode, _ p: PropSnap, far: Bool) {
        n.isHidden = far
        if far { return }
        n.simdPosition = p.pos
        n.eulerAngles.y = p.yaw
    }

    private func acquireProp(_ k: PropKind) -> SCNNode {
        if var free = propFree[k], let n = free.popLast() {
            propFree[k] = free
            n.isHidden = false
            return n
        }
        let t: SCNNode
        if let existing = propTemplates[k] { t = existing } else {
            t = buildProp(k)
            propTemplates[k] = t
        }
        let n = t.clone()
        node.addChildNode(n)
        return n
    }

    private func releaseProp(_ n: SCNNode, _ k: PropKind) {
        n.isHidden = true
        propFree[k, default: []].append(n)
    }

    private func buildProp(_ k: PropKind) -> SCNNode {
        let s = SCNNode()
        let dark = MatLib.color(0x1A1A1C, rough: 0.5)
        switch k {
        case .lootBag:
            let m = MatLib.color(0xCDB98C, rough: 0.9)
            let body = SceneGeo.sphere(s, 0.2, m, V3(0, 0.22, 0))
            body.simdScale = V3(1, 1.1, 0.8)
            let neck = SCNNode(geometry: SCNCone(topRadius: 0.025, bottomRadius: 0.09, height: 0.14))
            neck.geometry?.firstMaterial = m
            neck.simdPosition = V3(0, 0.46, 0)
            s.addChildNode(neck)
            SceneGeo.sphere(s, 0.045, m, V3(0, 0.55, 0))
            SceneGeo.plane(s, 0.17, 0.17, SceneGeo.textured(SceneTex.dollar), V3(0, 0.24, 0.165))
        case .skateboard:
            let deck = SceneGeo.box(s, 0.21, 0.018, 0.78, MatLib.color(0xE23B6A, rough: 0.4), V3(0, 0.07, 0), chamfer: 0.008)
            _ = deck
            SceneGeo.box(s, 0.195, 0.004, 0.77, dark, V3(0, 0.082, 0))
            let wm = MatLib.color(0xF2F2F2, rough: 0.4)
            for sx: Float in [-1, 1] {
                for sz: Float in [-1, 1] {
                    let w = SceneGeo.cyl(s, 0.028, 0.035, wm, V3(sx * 0.1, 0.03, sz * 0.25))
                    w.eulerAngles.z = .pi / 2
                }
            }
            SceneGeo.box(s, 0.16, 0.014, 0.03, MatLib.color(0x9AA0A6, rough: 0.3, metal: 1), V3(0, 0.055, -0.25))
            SceneGeo.box(s, 0.16, 0.014, 0.03, MatLib.color(0x9AA0A6, rough: 0.3, metal: 1), V3(0, 0.055, 0.25))
        case .ringLight:
            let steel = MatLib.color(0x22222A, rough: 0.4, metal: 0.6)
            for i in 0..<3 {
                let a = Float(i) * 2 * .pi / 3
                let leg = SceneGeo.cyl(s, 0.016, 1.0, steel, V3(sin(a) * 0.17, 0.48, cos(a) * 0.17))
                leg.eulerAngles = SCNVector3(Float(-cos(a)) * 0.2, 0, Float(sin(a)) * 0.2)
            }
            SceneGeo.cyl(s, 0.012, 1.5, steel, V3(0, 0.8, 0))
            let ring = SceneGeo.torus(s, 0.22, 0.022, MatLib.emissive(0xFFFFFF, intensity: 3.2), V3(0, 1.55, 0))
            ring.eulerAngles.x = .pi / 2
            SceneGeo.box(s, 0.07, 0.14, 0.016, dark, V3(0, 1.55, 0.0))
        case .wetSign:
            let yel = MatLib.color(0xF2C230, rough: 0.45)
            let art = SceneGeo.textured(SceneTex.wetSignArt, double: false)
            for side in 0..<2 {
                let sg: Float = side == 0 ? 1 : -1
                let panel = SCNNode()
                panel.simdPosition = V3(0, 0.29, sg * 0.1)
                panel.eulerAngles.x = -sg * 0.28
                SceneGeo.box(panel, 0.3, 0.58, 0.014, yel, .zero, chamfer: 0.004)
                let pic = SceneGeo.plane(panel, 0.24, 0.3, art, V3(0, 0.02, sg * 0.009))
                if side == 1 { pic.eulerAngles.y = .pi }
                s.addChildNode(panel)
            }
        case .pretzel:
            let brown = MatLib.color(0x9A5A2A, rough: 0.6)
            let t = SceneGeo.torus(s, 0.085, 0.024, brown, V3(0, 0.05, 0))
            t.simdScale = V3(1.25, 1, 1)
            let l1 = SceneGeo.cyl(s, 0.022, 0.2, brown, V3(0.0, 0.06, 0.03))
            l1.eulerAngles = SCNVector3(0, 0, 1.0 + .pi / 2)
            let l2 = SceneGeo.cyl(s, 0.022, 0.2, brown, V3(0.0, 0.065, 0.03))
            l2.eulerAngles = SCNVector3(0, 0, -(1.0 + .pi / 2))
            let salt = MatLib.color(0xFFFFFF, rough: 0.3)
            for i in 0..<9 {
                let a = Float(i) * 0.7
                SceneGeo.box(s, 0.012, 0.01, 0.012, salt, V3(cos(a) * 0.1, 0.078, sin(a) * 0.075))
            }
            SceneGeo.box(s, 0.34, 0.006, 0.28, MatLib.color(0xF2F2F2, rough: 0.7), V3(0, 0.003, 0))
        case .mascotHead:
            let head = SCNNode()
            let bun = SceneGeo.sphere(head, 0.34, MatLib.color(0xE0B070, rough: 0.7), V3(0, 0, -0.06))
            bun.simdScale = V3(0.98, 1.2, 0.8)
            let sausage = SceneGeo.sphere(head, 0.3, MatLib.color(0xC03A2A, rough: 0.45), V3(0, 0.02, 0.05))
            sausage.simdScale = V3(0.82, 1.25, 0.8)
            let white = MatLib.color(0xFFFFFF, rough: 0.3)
            for sx: Float in [-1, 1] {
                let eye = SceneGeo.sphere(head, 0.085, white, V3(sx * 0.12, 0.2, 0.25))
                eye.simdScale = V3(1, 1.15, 0.6)
                SceneGeo.sphere(head, 0.035, dark, V3(sx * 0.12, 0.2, 0.295))
            }
            let mustard = MatLib.color(0xF2C230, rough: 0.4)
            for i in 0..<5 {
                let z = SceneGeo.box(head, 0.1, 0.022, 0.02, mustard, V3(-0.2 + Float(i) * 0.1, 0.02 + (i % 2 == 0 ? 0.03 : -0.03), 0.27))
                z.eulerAngles.z = i % 2 == 0 ? 0.5 : -0.5
            }
            for i in 0..<4 {
                let a = -0.5 + Float(i) * 0.33
                let seg = SceneGeo.box(head, 0.09, 0.02, 0.02, dark, V3(sin(a) * 0.16, -0.16 + (1 - cos(a)) * 0.12, 0.26))
                seg.eulerAngles.z = -a * 0.8
            }
            head.simdPosition = V3(0, 0.36, 0)
            head.eulerAngles.z = .pi / 2
            s.addChildNode(head)
        case .phone:
            SceneGeo.box(s, 0.075, 0.008, 0.155, dark, V3(0, 0.004, 0), chamfer: 0.003)
            SceneGeo.plane(s, 0.068, 0.145, MatLib.emissive(0x7FB8FF, intensity: 1.3), V3(0, 0.0085, 0)).eulerAngles.x = -.pi / 2
        case .fries:
            let carton = SceneGeo.box(s, 0.1, 0.13, 0.07, MatLib.color(0xD32F2F, rough: 0.6), V3(0, 0.065, 0), chamfer: 0.006)
            _ = carton
            SceneGeo.box(s, 0.101, 0.05, 0.071, MatLib.color(0xF2C230, rough: 0.6), V3(0, 0.07, 0))
            let gold = MatLib.color(0xF0C040, rough: 0.6)
            for i in 0..<10 {
                let x = -0.04 + Float(i % 5) * 0.02, z = -0.02 + Float(i / 5) * 0.04
                let f = SceneGeo.box(s, 0.016, 0.1 + 0.02 * Float(i % 3), 0.016, gold, V3(x, 0.16, z))
                f.eulerAngles = SCNVector3(Float(i % 3 - 1) * 0.18, 0, Float(i % 4 - 2) * 0.12)
            }
        default:
            SceneWorldItems.buildProp(k, into: s)      // props (View/SceneWorldItems.swift)
        }
        return s.flattenedClone()
    }

    // MARK: decals

    private func decalKey(_ d: DecalSnap) -> Int {
        switch d.kind {
        case .graffiti: return Int(d.seed) % SceneTex.graffitiVariants
        case .spill: return 100 + Int(d.seed) % 4
        case .glass: return 200 + Int(d.seed) % 3
        case .trash: return 300 + Int(d.seed) % 3
        case .scorch: return 400 + Int(d.seed) % 2
        default: return SceneWorldItems.decalKey(d)     // decals (View/SceneWorldItems.swift)
        }
    }

    private func acquireDecal(_ d: DecalSnap) -> (SCNNode, Int) {
        let key = decalKey(d)
        if var free = decalFree[key], let n = free.popLast() {
            decalFree[key] = free
            n.isHidden = false
            return (n, key)
        }
        let g: SCNGeometry
        if let e = decalPlanes[key] { g = e } else {
            let plane = SCNPlane(width: 1, height: 1)
            let m = SCNMaterial()
            let v = key % 100
            switch d.kind {
            case .graffiti:
                m.lightingModel = .constant
                m.diffuse.contents = SceneTex.graffiti(v)
            case .spill:
                m.lightingModel = .physicallyBased
                m.diffuse.contents = SceneTex.spill(v)
                m.roughness.contents = 0.04
                m.metalness.contents = 0.0
                m.emission.contents = UIColor(white: 0.05, alpha: 1)
            case .glass:
                m.lightingModel = .constant
                m.diffuse.contents = SceneTex.glassShards(v)
                m.emission.contents = SceneTex.glassShards(v)
                m.emission.intensity = 0.4
            case .trash:
                m.lightingModel = .lambert
                m.diffuse.contents = SceneTex.trash(v)
            case .scorch:
                m.lightingModel = .constant
                m.diffuse.contents = SceneTex.scorch(v)
            default:
                SceneWorldItems.decalMaterial(d.kind, variant: v, m)
            }
            m.isDoubleSided = true
            m.writesToDepthBuffer = false
            m.blendMode = .alpha
            plane.firstMaterial = m
            decalPlanes[key] = plane
            g = plane
        }
        let n = SCNNode(geometry: g)
        n.renderingOrder = 5
        n.castsShadow = false
        node.addChildNode(n)
        return (n, key)
    }

    private func placeDecal(_ n: SCNNode, _ d: DecalSnap, far: Bool) {
        n.isHidden = far
        if far { return }
        var nrm = d.normal
        let l = simd_length(nrm)
        nrm = l < 0.001 ? V3(0, 1, 0) : nrm / l
        let floorLike = nrm.y > 0.7
        let off: Float = floorLike ? 0.02 : 0.018
        n.simdPosition = d.pos + nrm * off
        var q = simd_quatf(from: V3(0, 0, 1), to: nrm)
        let h = hashf(UInt32(d.id), 17)
        if floorLike {
            q = q * simd_quatf(angle: h * 6.2832, axis: V3(0, 0, 1))
        } else if d.kind == .graffiti {
            q = q * simd_quatf(angle: (h - 0.5) * 0.18, axis: V3(0, 0, 1))
        }
        n.simdOrientation = q
        let a = saturate(d.amount)
        switch d.kind {
        case .graffiti:
            let s = d.size * (0.3 + 0.7 * smooth01(a))
            n.simdScale = V3(s, s * 0.75, 1)
            n.opacity = CGFloat(min(1, 0.25 + a * 1.6))
        case .spill:
            n.simdScale = V3(d.size, d.size, 1)
            n.opacity = CGFloat(min(1, a * 1.6))
        default:
            n.simdScale = V3(d.size, d.size, 1)
            n.opacity = CGFloat(min(1, a * 1.5))
        }
    }
}
