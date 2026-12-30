import SceneKit
import UIKit
import simd

// Tiny mesh builder for the mall shell: quads/boxes with world-meter UVs + tangents, grouped per material so a whole
// chunk of the mall becomes a handful of SCNGeometry draw calls.

final class MSMesh {
    private struct Buf {
        var mat: SCNMaterial
        var p: [Float] = [], n: [Float] = [], uv: [Float] = [], t: [Float] = []
        var idx: [UInt32] = []
    }
    private var bufs: [ObjectIdentifier: Buf] = [:]
    private var order: [ObjectIdentifier] = []
    var isEmpty: Bool { order.isEmpty }

    /// One quad. Corners in cyclic order (either winding); `n` = the visible side's normal.
    /// `tile` = meters per texture repeat (UV = meters / tile). `uvRect` = explicit (u0, v0, u1, v1) in image space
    /// (origin top-left) mapped a = bottom-left, b = bottom-right, c = top-right, d = top-left.
    func quad(_ a: V3, _ b: V3, _ c: V3, _ d: V3, n: V3, _ mat: SCNMaterial, tile: Float = 2,
              uvRect: (Float, Float, Float, Float)? = nil) {
        let id = ObjectIdentifier(mat)
        if bufs[id] == nil { bufs[id] = Buf(mat: mat); order.append(id) }
        guard var buf = bufs[id] else { return }
        let base = UInt32(buf.p.count / 3)
        let g = simd_cross(b - a, d - a)
        let nn = simd_length(n) > 0 ? simd_normalize(n) : (simd_length(g) > 0 ? simd_normalize(g) : V3(0, 1, 0))
        let pts = [a, b, c, d]
        var uvs = [V2](repeating: .zero, count: 4)
        var tan = V3(1, 0, 0)
        var bit = V3(0, 0, 1)
        if let r = uvRect {
            uvs = [V2(r.0, r.3), V2(r.2, r.3), V2(r.2, r.1), V2(r.0, r.1)]
            tan = simd_length(b - a) > 1e-5 ? simd_normalize(b - a) : tan
            bit = simd_length(d - a) > 1e-5 ? simd_normalize(d - a) : bit
        } else {
            let ax = abs(nn.x), ay = abs(nn.y), az = abs(nn.z)
            let inv = 1 / max(tile, 0.01)
            for i in 0..<4 {
                let q = pts[i]
                if ay >= ax && ay >= az { uvs[i] = V2(q.x, q.z) * inv; tan = V3(1, 0, 0); bit = V3(0, 0, 1) }
                else if ax >= az { uvs[i] = V2(q.z, q.y) * inv; tan = V3(0, 0, 1); bit = V3(0, 1, 0) }
                else { uvs[i] = V2(q.x, q.y) * inv; tan = V3(1, 0, 0); bit = V3(0, 1, 0) }
            }
        }
        let w: Float = simd_dot(simd_cross(nn, tan), bit) >= 0 ? 1 : -1
        for i in 0..<4 {
            buf.p += [pts[i].x, pts[i].y, pts[i].z]
            buf.n += [nn.x, nn.y, nn.z]
            buf.uv += [uvs[i].x, uvs[i].y]
            buf.t += [tan.x, tan.y, tan.z, w]
        }
        if simd_dot(g, nn) >= 0 {
            buf.idx += [base, base + 1, base + 2, base, base + 2, base + 3]
        } else {
            buf.idx += [base, base + 2, base + 1, base, base + 3, base + 2]
        }
        bufs[id] = buf
    }

    /// Axis-aligned box. Materials per face: +x, -x, +y, -y, +z, -z (nil = skip the face).
    func box(_ lo: V3, _ hi: V3, _ f: [SCNMaterial?], tile: Float = 2) {
        let (x0, y0, z0) = (lo.x, lo.y, lo.z)
        let (x1, y1, z1) = (hi.x, hi.y, hi.z)
        if let m = f[0] { quad(V3(x1, y0, z1), V3(x1, y0, z0), V3(x1, y1, z0), V3(x1, y1, z1), n: V3(1, 0, 0), m, tile: tile) }
        if let m = f[1] { quad(V3(x0, y0, z0), V3(x0, y0, z1), V3(x0, y1, z1), V3(x0, y1, z0), n: V3(-1, 0, 0), m, tile: tile) }
        if let m = f[2] { quad(V3(x0, y1, z1), V3(x1, y1, z1), V3(x1, y1, z0), V3(x0, y1, z0), n: V3(0, 1, 0), m, tile: tile) }
        if let m = f[3] { quad(V3(x0, y0, z0), V3(x1, y0, z0), V3(x1, y0, z1), V3(x0, y0, z1), n: V3(0, -1, 0), m, tile: tile) }
        if let m = f[4] { quad(V3(x0, y0, z1), V3(x1, y0, z1), V3(x1, y1, z1), V3(x0, y1, z1), n: V3(0, 0, 1), m, tile: tile) }
        if let m = f[5] { quad(V3(x1, y0, z0), V3(x0, y0, z0), V3(x0, y1, z0), V3(x1, y1, z0), n: V3(0, 0, -1), m, tile: tile) }
    }

    /// Box with one material on all sides (optionally no top/bottom).
    func solid(_ lo: V3, _ hi: V3, _ m: SCNMaterial, tile: Float = 2, caps: Bool = true) {
        box(lo, hi, [m, m, caps ? m : nil, caps ? m : nil, m, m], tile: tile)
    }

    /// Adds the geometry to `parent` as one node per material. `noShadow` materials don't cast shadows.
    @discardableResult
    func build(into parent: SCNNode, name: String, category: Int = 1, noShadow: Set<ObjectIdentifier> = []) -> Int {
        var made = 0
        for id in order {
            guard let b = bufs[id], !b.idx.isEmpty else { continue }
            let vc = b.p.count / 3
            func src(_ a: [Float], _ sem: SCNGeometrySource.Semantic, _ comps: Int) -> SCNGeometrySource {
                let data = a.withUnsafeBufferPointer { Data(buffer: $0) }
                return SCNGeometrySource(data: data, semantic: sem, vectorCount: vc, usesFloatComponents: true,
                                         componentsPerVector: comps, bytesPerComponent: 4, dataOffset: 0, dataStride: comps * 4)
            }
            let idxData = b.idx.withUnsafeBufferPointer { Data(buffer: $0) }
            let el = SCNGeometryElement(data: idxData, primitiveType: .triangles, primitiveCount: b.idx.count / 3, bytesPerIndex: 4)
            let geo = SCNGeometry(sources: [src(b.p, .vertex, 3), src(b.n, .normal, 3), src(b.uv, .texcoord, 2), src(b.t, .tangent, 4)], elements: [el])
            geo.materials = [b.mat]
            let node = SCNNode(geometry: geo)
            node.name = name
            node.categoryBitMask = category
            node.castsShadow = !noShadow.contains(id) && b.mat.writesToDepthBuffer
            if !b.mat.writesToDepthBuffer { node.renderingOrder = 50 }
            parent.addChildNode(node)
            made += 1
        }
        return made
    }
}
