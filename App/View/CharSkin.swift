import SceneKit
import UIKit
import simd

// Merges the 11 body-part geometries of a humanoid into ONE skinned mesh (SCNSkinner on the existing joint nodes):
// every plain PBR material collapses into a few shared buckets (colors baked as vertex colors), special materials
// (back-text quad) keep their own element. A character costs ~2 draw elements for the body instead of ~25.

enum CharSkin {
    struct PartIn {
        let geo: SCNGeometry
        let bone: Int
        let off: V3
    }

    struct Built {
        let geo: SCNGeometry
        let weights: SCNGeometrySource
        let indices: SCNGeometrySource
    }

    /// Bone order: 0 hips, 1 torso, 2 head, 3/4 upper arm L/R, 5/6 forearm L/R, 7/8 thigh L/R, 9/10 shin L/R.
    static let boneCount = 11

    /// Rest position of every bone in rig space (all rest rotations are identity).
    static func restOffsets(shoulderX: Float, hipX: Float) -> [V3] {
        let hips = V3(0, CD.hipsY, 0)
        let torso = hips + V3(0, CD.torsoY, 0)
        let head = torso + V3(0, CD.neckY, 0)
        var out: [V3] = [hips, torso, head]
        var upper: [V3] = [], fore: [V3] = [], thigh: [V3] = [], shin: [V3] = []
        for s in 0..<2 {
            let side: Float = s == 0 ? -1 : 1
            let u = torso + V3(side * shoulderX, CD.shoulderY, 0)
            upper.append(u)
            fore.append(u + V3(0, -CD.upperArm, 0))
            let t = hips + V3(side * hipX, 0, 0)
            thigh.append(t)
            shin.append(t + V3(0, -CD.thigh, 0))
        }
        out += upper; out += fore; out += thigh; out += shin
        return out
    }

    private static let lock = NSLock()
    private static var bucketMats: [String: SCNMaterial] = [:]

    private static func bucketMaterial(_ key: String, rough: Float, metal: Float) -> SCNMaterial {
        lock.lock(); defer { lock.unlock() }
        if let m = bucketMats[key] { return m }
        let m = SCNMaterial()
        m.lightingModel = .physicallyBased
        m.diffuse.contents = UIColor.white
        m.roughness.contents = NSNumber(value: rough)
        m.metalness.contents = NSNumber(value: metal)
        bucketMats[key] = m
        return m
    }

    private static func classify(_ m: SCNMaterial) -> (String, SCNMaterial, (Float, Float, Float)?) {
        var emissionOff = m.emission.contents == nil
        if let e = PKMerge.rgb(m.emission.contents) { emissionOff = e.0 + e.1 + e.2 < 0.01 }
        if m.lightingModel == .physicallyBased, m.transparency >= 0.999, emissionOff, m.normal.contents == nil, let c = PKMerge.rgb(m.diffuse.contents) {
            let r = PKMerge.num(m.roughness.contents, 0.6), mt = PKMerge.num(m.metalness.contents, 0)
            let g = PKMerge.vertexColorGamma
            let col = (pow(c.0, g), pow(c.1, g), pow(c.2, g))
            if mt >= 0.5 { return ("cs_metal", bucketMaterial("cs_metal", rough: 0.3, metal: 1), col) }
            if r < 0.25 { return ("cs_gloss", bucketMaterial("cs_gloss", rough: 0.12, metal: 0.25), col) }
            if r < 0.65 { return ("cs_skin", bucketMaterial("cs_skin", rough: 0.5, metal: 0), col) }
            return ("cs_cloth", bucketMaterial("cs_cloth", rough: 0.86, metal: 0), col)
        }
        return ("mat_\(ObjectIdentifier(m).hashValue)", m, nil)
    }

    private static func indices(_ el: SCNGeometryElement) -> [UInt32] {
        let bpi = el.bytesPerIndex
        guard el.primitiveType == .triangles, bpi == 1 || bpi == 2 || bpi == 4 else { return [] }
        let count = el.primitiveCount * 3
        var ids = [UInt32](repeating: 0, count: count)
        el.data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
            for i in 0..<count {
                let p = i * bpi
                if p + bpi > raw.count { break }
                switch bpi {
                case 1: ids[i] = UInt32(raw.loadUnaligned(fromByteOffset: p, as: UInt8.self))
                case 2: ids[i] = UInt32(raw.loadUnaligned(fromByteOffset: p, as: UInt16.self))
                default: ids[i] = raw.loadUnaligned(fromByteOffset: p, as: UInt32.self)
                }
            }
        }
        return ids
    }

    static func merge(_ parts: [PartIn]) -> Built? {
        var pos: [Float] = [], nor: [Float] = [], col: [Float] = [], uv: [Float] = []
        var bone: [UInt16] = []
        var order: [String] = []
        var tris: [String: [UInt32]] = [:]
        var mats: [String: SCNMaterial] = [:]
        for part in parts {
            let g = part.geo
            guard let vs = g.sources(for: .vertex).first else { continue }
            let vc = vs.vectorCount
            let p = PKMerge.floats(vs, comps: 3)
            var n = [Float](repeating: 0, count: vc * 3)
            if let ns = g.sources(for: .normal).first, ns.vectorCount == vc { n = PKMerge.floats(ns, comps: 3) }
            var t = [Float](repeating: 0, count: vc * 2)
            if let ts = g.sources(for: .texcoord).first, ts.vectorCount == vc { t = PKMerge.floats(ts, comps: 2) }
            for (ei, el) in g.elements.enumerated() {
                let m = ei < g.materials.count ? g.materials[ei] : (g.materials.first ?? SCNMaterial())
                let (key, bm, vcol) = classify(m)
                if tris[key] == nil { tris[key] = []; order.append(key); mats[key] = bm }
                var remap = [Int32](repeating: -1, count: vc)
                var out: [UInt32] = []
                for ix in indices(el) {
                    let i = Int(ix)
                    if i >= vc { continue }
                    if remap[i] < 0 {
                        remap[i] = Int32(pos.count / 3)
                        pos.append(contentsOf: [p[i * 3] + part.off.x, p[i * 3 + 1] + part.off.y, p[i * 3 + 2] + part.off.z])
                        nor.append(contentsOf: [n[i * 3], n[i * 3 + 1], n[i * 3 + 2]])
                        uv.append(contentsOf: vcol == nil ? [t[i * 2], t[i * 2 + 1]] : [0, 0])
                        if let c = vcol { col.append(contentsOf: [c.0, c.1, c.2, 1]) } else { col.append(contentsOf: [1, 1, 1, 1]) }
                        bone.append(UInt16(part.bone))
                    }
                    out.append(UInt32(remap[i]))
                }
                tris[key]?.append(contentsOf: out)
            }
        }
        let vc = pos.count / 3
        if vc == 0 { return nil }
        let sources: [SCNGeometrySource] = [
            SCNGeometrySource(data: Data(bytes: pos, count: pos.count * 4), semantic: .vertex, vectorCount: vc, usesFloatComponents: true,
                              componentsPerVector: 3, bytesPerComponent: 4, dataOffset: 0, dataStride: 12),
            SCNGeometrySource(data: Data(bytes: nor, count: nor.count * 4), semantic: .normal, vectorCount: vc, usesFloatComponents: true,
                              componentsPerVector: 3, bytesPerComponent: 4, dataOffset: 0, dataStride: 12),
            SCNGeometrySource(data: Data(bytes: col, count: col.count * 4), semantic: .color, vectorCount: vc, usesFloatComponents: true,
                              componentsPerVector: 4, bytesPerComponent: 4, dataOffset: 0, dataStride: 16),
            SCNGeometrySource(data: Data(bytes: uv, count: uv.count * 4), semantic: .texcoord, vectorCount: vc, usesFloatComponents: true,
                              componentsPerVector: 2, bytesPerComponent: 4, dataOffset: 0, dataStride: 8)]
        var els: [SCNGeometryElement] = []
        var used: [SCNMaterial] = []
        for key in order {
            guard let ix = tris[key], !ix.isEmpty, let m = mats[key] else { continue }
            els.append(SCNGeometryElement(data: Data(bytes: ix, count: ix.count * 4), primitiveType: .triangles, primitiveCount: ix.count / 3, bytesPerIndex: 4))
            used.append(m)
        }
        if els.isEmpty { return nil }
        let geo = SCNGeometry(sources: sources, elements: els)
        geo.materials = used
        let w = [Float](repeating: 1, count: vc)
        let ws = SCNGeometrySource(data: Data(bytes: w, count: vc * 4), semantic: .boneWeights, vectorCount: vc, usesFloatComponents: true,
                                   componentsPerVector: 1, bytesPerComponent: 4, dataOffset: 0, dataStride: 4)
        let bs = SCNGeometrySource(data: Data(bytes: bone, count: vc * 2), semantic: .boneIndices, vectorCount: vc, usesFloatComponents: false,
                                   componentsPerVector: 1, bytesPerComponent: 2, dataOffset: 0, dataStride: 2)
        return Built(geo: geo, weights: ws, indices: bs)
    }

    /// Attaches a skinned copy of `built` to `node`, driven by `bones` (order = CharSkin bone order), skeleton = `skeleton`.
    static func attach(_ built: Built, to node: SCNNode, bones: [SCNNode], rest: [V3], skeleton: SCNNode) {
        guard bones.count == rest.count, bones.count == boneCount else { return }
        let g = (built.geo.copy() as? SCNGeometry) ?? built.geo
        node.geometry = g
        var inv: [NSValue] = []
        for r in rest { inv.append(NSValue(scnMatrix4: SCNMatrix4MakeTranslation(-r.x, -r.y, -r.z))) }
        let sk = SCNSkinner(baseGeometry: g, bones: bones, boneInverseBindTransforms: inv, boneWeights: built.weights, boneIndices: built.indices)
        sk.skeleton = skeleton
        node.skinner = sk
        // generous culling box (skinning moves vertices away from the bind pose)
        node.boundingBox = (min: SCNVector3(-1.3, -0.5, -1.3), max: SCNVector3(1.3, 2.4, 1.3))
    }
}
