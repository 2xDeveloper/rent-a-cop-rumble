import SceneKit
import simd
#if canImport(UIKit)
import UIKit
typealias PKColor = UIColor
#else
import AppKit
typealias PKColor = NSColor
#endif

// Mesh merger for the props. SceneKit's flattenedClone() drops the transforms of group nodes and gives one draw call
// per distinct material, so a store with 30 shirt colors costs 30 draws. This merger bakes every geometry node into
// per-bucket meshes: all opaque plain PBR materials collapse into a few buckets (by roughness/metalness) and carry
// their color as a VERTEX COLOR; every other material (glass, emissive, textured signs) keeps its own bucket.

enum PKMerge {
    struct Raw {
        let geometry: SCNGeometry           // kept alive so the identifier stays unique
        var pos: [Float] = []               // xyz per vertex
        var nor: [Float] = []
        var uv: [Float] = []                // 2 per vertex (0 when missing)
        var idx: [UInt32] = []              // triangle list
    }

    final class Bucket {
        var material: SCNMaterial
        let colored: Bool
        var pos: [Float] = []
        var nor: [Float] = []
        var col: [Float] = []
        var uv: [Float] = []
        var tris: [UInt32] = []
        init(material: SCNMaterial, colored: Bool) { self.material = material; self.colored = colored }
    }

    static var rawCache: [ObjectIdentifier: Raw] = [:]
    static var bucketMats: [String: SCNMaterial] = [:]
    static func clearCaches() { rawCache.removeAll(); bucketMats.removeAll() }

    // MARK: reading SceneKit's built-in primitive geometry

    static func floats(_ s: SCNGeometrySource, comps: Int) -> [Float] {
        let n = s.vectorCount
        var out = [Float](repeating: 0, count: n * comps)
        let stride = s.dataStride, off = s.dataOffset
        let bpc = s.bytesPerComponent
        let have = min(comps, s.componentsPerVector)
        s.data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
            for i in 0..<n {
                let base = off + i * stride
                for c in 0..<have {
                    let p = base + c * bpc
                    if p + bpc > raw.count { continue }
                    if bpc == 4 { out[i * comps + c] = raw.loadUnaligned(fromByteOffset: p, as: Float.self) }
                    else if bpc == 8 { out[i * comps + c] = Float(raw.loadUnaligned(fromByteOffset: p, as: Double.self)) }
                }
            }
        }
        return out
    }

    static func raw(for g: SCNGeometry) -> Raw? {
        let id = ObjectIdentifier(g)
        if let r = rawCache[id] { return r }
        if let gen = generated(for: g) { rawCache[id] = gen; return gen }
        guard let vs = g.sources(for: .vertex).first else { return nil }
        var r = Raw(geometry: g)
        r.pos = floats(vs, comps: 3)
        let vc = vs.vectorCount
        if let ns = g.sources(for: .normal).first, ns.vectorCount == vc { r.nor = floats(ns, comps: 3) } else { r.nor = [Float](repeating: 0, count: vc * 3) }
        // SceneKit's procedural primitives expose a unit-size mesh; map it onto the real bounding box.
        var rmin = [Float](repeating: .greatestFiniteMagnitude, count: 3), rmax = [Float](repeating: -.greatestFiniteMagnitude, count: 3)
        for i in 0..<vc { for k in 0..<3 { rmin[k] = min(rmin[k], r.pos[i * 3 + k]); rmax[k] = max(rmax[k], r.pos[i * 3 + k]) } }
        let bb = g.boundingBox
        let tmin: [Float] = [Float(bb.min.x), Float(bb.min.y), Float(bb.min.z)]
        let tmax: [Float] = [Float(bb.max.x), Float(bb.max.y), Float(bb.max.z)]
        var sc: [Float] = [1, 1, 1]
        for k in 0..<3 {
            let re = rmax[k] - rmin[k], te = tmax[k] - tmin[k]
            if re > 1e-6 && te > 1e-6 { sc[k] = te / re }
        }
        for i in 0..<vc {
            for k in 0..<3 {
                let re = rmax[k] - rmin[k], te = tmax[k] - tmin[k]
                if re > 1e-6 && te > 1e-6 { r.pos[i * 3 + k] = tmin[k] + (r.pos[i * 3 + k] - rmin[k]) * sc[k] }
            }
            var nx = r.nor[i * 3] / sc[0], ny = r.nor[i * 3 + 1] / sc[1], nz = r.nor[i * 3 + 2] / sc[2]
            let l = (nx * nx + ny * ny + nz * nz).squareRoot()
            if l > 1e-6 { nx /= l; ny /= l; nz /= l }
            r.nor[i * 3] = nx; r.nor[i * 3 + 1] = ny; r.nor[i * 3 + 2] = nz
        }
        if let ts = g.sources(for: .texcoord).first, ts.vectorCount == vc { r.uv = floats(ts, comps: 2) } else { r.uv = [Float](repeating: 0, count: vc * 2) }
        for el in g.elements {
            let bpi = el.bytesPerIndex
            guard bpi == 1 || bpi == 2 || bpi == 4 else { continue }
            let count: Int
            switch el.primitiveType {
            case .triangles: count = el.primitiveCount * 3
            case .triangleStrip: count = el.primitiveCount + 2
            default: continue
            }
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
            if el.primitiveType == .triangles {
                r.idx.append(contentsOf: ids)
            } else if count >= 3 {
                for i in 0..<(count - 2) {
                    if i % 2 == 0 { r.idx.append(contentsOf: [ids[i], ids[i + 1], ids[i + 2]]) } else { r.idx.append(contentsOf: [ids[i + 1], ids[i], ids[i + 2]]) }
                }
            }
        }
        if r.idx.isEmpty { return nil }
        rawCache[id] = r
        return r
    }

    // MARK: bucket choice

    static func rgb(_ c: Any?) -> (Float, Float, Float)? {
        guard let col = c as? PKColor else { return nil }
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        #if canImport(UIKit)
        guard col.getRed(&r, green: &g, blue: &b, alpha: &a) else { return nil }
        #else
        guard let c2 = col.usingColorSpace(.sRGB) else { return nil }
        c2.getRed(&r, green: &g, blue: &b, alpha: &a)
        #endif
        return (Float(r), Float(g), Float(b))
    }

    static func num(_ c: Any?, _ dflt: Float) -> Float {
        if let n = c as? NSNumber { return n.floatValue }
        return dflt
    }

    /// Linear-space conversion applied to vertex colors (set by a test so they match material colors).
    static var vertexColorGamma: Float = 2.2

    static func quantR(_ r: Float) -> Float { r < 0.2 ? 0.15 : (r < 0.45 ? 0.35 : (r < 0.7 ? 0.6 : 0.9)) }
    static func quantM(_ m: Float) -> Float { m < 0.25 ? 0 : (m < 0.65 ? 0.5 : 1.0) }

    static func pbrMaterial(_ r: Float, _ m: Float) -> SCNMaterial {
        let key = "pbr_\(r)_\(m)"
        if let x = bucketMats[key] { return x }
        let mat = SCNMaterial()
        mat.lightingModel = .physicallyBased
        mat.diffuse.contents = PKColor.white
        mat.roughness.contents = NSNumber(value: r)
        mat.metalness.contents = NSNumber(value: m)
        bucketMats[key] = mat
        return mat
    }

    /// Returns the bucket key, material and the vertex color (nil = keep the material as is).
    static func classify(_ m: SCNMaterial) -> (String, SCNMaterial, (Float, Float, Float)?) {
        var emissionOff = m.emission.contents == nil
        if let e = rgb(m.emission.contents) { emissionOff = e.0 + e.1 + e.2 < 0.01 }
        if m.lightingModel == .physicallyBased, m.transparency >= 0.999, emissionOff, let c = rgb(m.diffuse.contents) {
            let r = quantR(num(m.roughness.contents, 0.6)), mt = quantM(num(m.metalness.contents, 0))
            let g = vertexColorGamma
            let col = (pow(c.0, g), pow(c.1, g), pow(c.2, g))
            return ("pbr_\(r)_\(mt)", pbrMaterial(r, mt), col)
        }
        return ("mat_\(ObjectIdentifier(m).hashValue)", m, nil)
    }

    // MARK: flatten

    /// Merges every geometry node under `root` (any nesting) into per-bucket meshes. Result is relative to root's space.
    static func flatten(_ root: SCNNode) -> SCNNode {
        var buckets: [String: Bucket] = [:]
        var order: [String] = []
        func visit(_ n: SCNNode, _ parentM: simd_float4x4, _ isRoot: Bool = false) {
            let M = isRoot ? parentM : parentM * n.simdTransform
            if let g = n.geometry, let r = raw(for: g), let mat = g.firstMaterial {
                let (key, bm, vcol) = classify(mat)
                let b: Bucket
                if let e = buckets[key] { b = e } else {
                    b = Bucket(material: bm, colored: vcol != nil)
                    buckets[key] = b
                    order.append(key)
                }
                var remap = [Int32](repeating: -1, count: r.pos.count / 3)
                for ix in r.idx {
                    let i = Int(ix)
                    if remap[i] < 0 {
                        remap[i] = Int32(b.pos.count / 3)
                        let p = simd_float4(r.pos[i * 3], r.pos[i * 3 + 1], r.pos[i * 3 + 2], 1)
                        let q = M * p
                        let nn = simd_float4(r.nor[i * 3], r.nor[i * 3 + 1], r.nor[i * 3 + 2], 0)
                        var w = M * nn
                        let l = simd_length(simd_float3(w.x, w.y, w.z))
                        if l > 1e-6 { w = w / l }
                        b.pos.append(contentsOf: [q.x, q.y, q.z])
                        b.nor.append(contentsOf: [w.x, w.y, w.z])
                        if let c = vcol { b.col.append(contentsOf: [c.0, c.1, c.2, 1]) }
                        b.uv.append(contentsOf: [r.uv[i * 2], r.uv[i * 2 + 1]])
                    }
                    b.tris.append(UInt32(remap[i]))
                }
            }
            for c in n.childNodes { visit(c, M) }
        }
        visit(root, matrix_identity_float4x4, true)
        let out = SCNNode()
        var geoms: [SCNGeometry] = []
        for key in order {
            guard let b = buckets[key], !b.pos.isEmpty else { continue }
            let vc = b.pos.count / 3
            var sources: [SCNGeometrySource] = [
                SCNGeometrySource(data: Data(bytes: b.pos, count: b.pos.count * 4), semantic: .vertex, vectorCount: vc, usesFloatComponents: true,
                                  componentsPerVector: 3, bytesPerComponent: 4, dataOffset: 0, dataStride: 12),
                SCNGeometrySource(data: Data(bytes: b.nor, count: b.nor.count * 4), semantic: .normal, vectorCount: vc, usesFloatComponents: true,
                                  componentsPerVector: 3, bytesPerComponent: 4, dataOffset: 0, dataStride: 12),
            ]
            if b.colored {
                sources.append(SCNGeometrySource(data: Data(bytes: b.col, count: b.col.count * 4), semantic: .color, vectorCount: vc, usesFloatComponents: true,
                                                 componentsPerVector: 4, bytesPerComponent: 4, dataOffset: 0, dataStride: 16))
            } else {
                sources.append(SCNGeometrySource(data: Data(bytes: b.uv, count: b.uv.count * 4), semantic: .texcoord, vectorCount: vc, usesFloatComponents: true,
                                                 componentsPerVector: 2, bytesPerComponent: 4, dataOffset: 0, dataStride: 8))
            }
            let el = SCNGeometryElement(data: Data(bytes: b.tris, count: b.tris.count * 4), primitiveType: .triangles,
                                        primitiveCount: b.tris.count / 3, bytesPerIndex: 4)
            let g = SCNGeometry(sources: sources, elements: [el])
            g.materials = [b.material]
            geoms.append(g)
        }
        for g in geoms { out.addChildNode(SCNNode(geometry: g)) }
        return out
    }
}
