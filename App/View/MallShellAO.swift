import SceneKit
import UIKit
import simd

// Contact AO strips: soft dark bands on the floor along every wall base,
// storefront, column, railing, store fixture and decor footprint, so things sit on the floor instead of floating.
// One shared alpha-blended material (a black alpha-ramp texture: v = across the band, u = how dark), one draw call per
// chunk (keys P<level>_<band>, like the polish). Built once from Mall.solids.

private final class AOBuf {
    var p: [Float] = [], uv: [Float] = [], idx: [UInt32] = []

    /// Quad a b c d (cyclic) facing up, with v per corner (0 = the dark edge) and one u (the darkness column).
    func quad(_ a: V3, _ b: V3, _ c: V3, _ d: V3, _ va: Float, _ vb: Float, _ vc: Float, _ vd: Float, u: Float) {
        let base = UInt32(p.count / 3)
        for (q, v) in [(a, va), (b, vb), (c, vc), (d, vd)] {
            p += [q.x, q.y, q.z]
            uv += [u, v]
        }
        // wind so the face points up (+y)
        if simd_cross(b - a, d - a).y >= 0 { idx += [base, base + 1, base + 2, base, base + 2, base + 3] }
        else { idx += [base, base + 2, base + 1, base, base + 3, base + 2] }
    }

    func geometry(_ mat: SCNMaterial) -> SCNGeometry? {
        if idx.isEmpty { return nil }
        let vc = p.count / 3
        var n = [Float](repeating: 0, count: vc * 3)
        for i in 0..<vc { n[i * 3 + 1] = 1 }
        func src(_ a: [Float], _ sem: SCNGeometrySource.Semantic, _ comps: Int) -> SCNGeometrySource {
            SCNGeometrySource(data: Data(bytes: a, count: a.count * 4), semantic: sem, vectorCount: vc, usesFloatComponents: true,
                              componentsPerVector: comps, bytesPerComponent: 4, dataOffset: 0, dataStride: comps * 4)
        }
        let el = SCNGeometryElement(data: Data(bytes: idx, count: idx.count * 4), primitiveType: .triangles,
                                    primitiveCount: idx.count / 3, bytesPerIndex: 4)
        let g = SCNGeometry(sources: [src(p, .vertex, 3), src(n, .normal, 3), src(uv, .texcoord, 2)], elements: [el])
        g.materials = [mat]
        return g
    }
}

extension MallShellNode {
    /// Peak darkness per texture column (u = (i + 0.5) / 8).
    private static let aoPeaks: [CGFloat] = [0.25, 0.3, 0.35, 0.4, 0.45, 0.5, 0.55, 0.6]
    private static func aoU(_ peak: Float) -> Float {
        var best = 0
        for (i, p) in aoPeaks.enumerated() where abs(Float(p) - peak) < abs(Float(aoPeaks[best]) - peak) { best = i }
        return (Float(best) + 0.5) / Float(aoPeaks.count)
    }

    /// 8 x 64 ramp: black, alpha = peak(column) x (1 - smoothstep(v)) (drawn like CharTex's blob shadow).
    private static func aoRamp() -> UIImage {
        let w = aoPeaks.count, h = 64
        let f = UIGraphicsImageRendererFormat()
        f.scale = 1
        f.opaque = false
        return UIGraphicsImageRenderer(size: CGSize(width: w, height: h), format: f).image { ctx in
            let c = ctx.cgContext
            for y in 0..<h {
                let v = CGFloat(y) / CGFloat(h - 1)
                let k = 1 - v * v * (3 - 2 * v)                   // smooth falloff: broad and soft
                for x in 0..<w {
                    c.setFillColor(UIColor(white: 0, alpha: aoPeaks[x] * k).cgColor)
                    c.fill(CGRect(x: x, y: y, width: 1, height: 1))
                }
            }
        }
    }

    static let aoMaterial: SCNMaterial = {
        let m = SCNMaterial()
        m.lightingModel = .constant
        m.diffuse.contents = aoRamp()
        m.diffuse.wrapS = .clamp
        m.diffuse.wrapT = .clamp
        m.diffuse.mipFilter = .linear
        m.diffuse.minificationFilter = .linear
        m.diffuse.magnificationFilter = .linear
        m.blendMode = .alpha
        m.writesToDepthBuffer = false
        m.readsFromDepthBuffer = true
        m.name = "contactAO"
        return m
    }()

    func buildContactAO() {
        guard !DevArgs.has("-noao") else { return }
        var chunks: [String: AOBuf] = [:]
        func chunk(_ lv: Int, _ x: Float) -> AOBuf {
            let band = x < -32 ? 0 : (x < 0 ? 1 : (x < 32 ? 2 : 3))
            let k = "P\(lv)_\(band)"
            if let c = chunks[k] { return c }
            let c = AOBuf()
            chunks[k] = c
            return c
        }
        let lift: Float = 0.012
        var groundY: Float? = nil          // the parked cars stand on the asphalt (y -0.03), not on the L1 floor
        func fy(_ lv: Int) -> Float { (groundY ?? Mall.floorY[lv]) + lift }
        /// Is this floor point a real, flat floor of `lv` (not the void, not outside an upper slab, not an escalator)?
        func floorOK(_ lv: Int, _ p: V2) -> Bool {
            if !mall.hasFloor(lv, p) { return false }
            if lv > 0 && mall.overVoid(p) { return false }
            if mall.escalatorAt(p) != nil { return false }
            return true
        }
        /// Band along the edge a -> b of a footprint, growing outward along `out` by `w` (dark at the edge).
        func band(_ lv: Int, _ a: V2, _ b: V2, out: V2, w: Float, peak: Float) {
            let mid = (a + b) * 0.5 + out * (w * 0.5)
            guard floorOK(lv, mid), floorOK(lv, a + out * 0.08 + (b - a) * 0.02), floorOK(lv, b + out * 0.08 - (b - a) * 0.02) else { return }
            let y = fy(lv)
            let u = MallShellNode.aoU(peak)
            let A = V3(a.x, y, a.y), B = V3(b.x, y, b.y)
            let C = V3(b.x + out.x * w, y, b.y + out.y * w), D = V3(a.x + out.x * w, y, a.y + out.y * w)
            chunk(lv, mid.x).quad(A, B, C, D, 0, 0, 1, 1, u: u)
        }
        /// Corner patch at p (outer corner of a footprint), between the two outward directions.
        func corner(_ lv: Int, _ p: V2, _ o1: V2, _ o2: V2, w: Float, peak: Float) {
            let mid = p + (o1 + o2) * (w * 0.5)
            guard floorOK(lv, mid) else { return }
            let y = fy(lv)
            let u = MallShellNode.aoU(peak)
            let A = V3(p.x, y, p.y)
            let B = V3(p.x + o1.x * w, y, p.y + o1.y * w)
            let C = V3(p.x + (o1.x + o2.x) * w, y, p.y + (o1.y + o2.y) * w)
            let D = V3(p.x + o2.x * w, y, p.y + o2.y * w)
            chunk(lv, mid.x).quad(A, B, C, D, 0, 1, 1.25, 1, u: u)
        }
        /// Skirt around an axis-aligned footprint (+ optional dark footprint fill).
        func skirt(_ lv: Int, _ r: Rect, w: Float, peak: Float, corners: Bool, fill: Float? = nil) {
            let p00 = V2(r.minX, r.minZ), p10 = V2(r.maxX, r.minZ), p11 = V2(r.maxX, r.maxZ), p01 = V2(r.minX, r.maxZ)
            band(lv, p00, p10, out: V2(0, -1), w: w, peak: peak)
            band(lv, p11, p01, out: V2(0, 1), w: w, peak: peak)
            band(lv, p01, p00, out: V2(-1, 0), w: w, peak: peak)
            band(lv, p10, p11, out: V2(1, 0), w: w, peak: peak)
            if corners {
                corner(lv, p00, V2(-1, 0), V2(0, -1), w: w, peak: peak)
                corner(lv, p10, V2(0, -1), V2(1, 0), w: w, peak: peak)
                corner(lv, p11, V2(1, 0), V2(0, 1), w: w, peak: peak)
                corner(lv, p01, V2(0, 1), V2(-1, 0), w: w, peak: peak)
            }
            if let f = fill, r.w > 0.05, r.d > 0.05, floorOK(lv, r.center) {
                let y = fy(lv)
                let u = MallShellNode.aoU(f)
                chunk(lv, r.center.x).quad(V3(r.minX, y, r.minZ), V3(r.maxX, y, r.minZ), V3(r.maxX, y, r.maxZ), V3(r.minX, y, r.maxZ),
                                           0, 0, 0, 0, u: u)
            }
        }
        /// Ring around a round footprint (radius r), dark at the rim.
        func ring(_ lv: Int, _ c: V2, r: Float, w: Float, peak: Float) {
            guard floorOK(lv, c + V2(r + w * 0.5, 0)) || floorOK(lv, c - V2(r + w * 0.5, 0)) else { return }
            let y = fy(lv)
            let u = MallShellNode.aoU(peak)
            let n = max(10, min(32, Int(r * 10)))
            let buf = chunk(lv, c.x)
            for i in 0..<n {
                let a0 = Float(i) / Float(n) * 2 * .pi, a1 = Float(i + 1) / Float(n) * 2 * .pi
                let d0 = V2(cos(a0), sin(a0)), d1 = V2(cos(a1), sin(a1))
                let p0 = c + d0 * r, p1 = c + d1 * r, q1 = c + d1 * (r + w), q0 = c + d0 * (r + w)
                buf.quad(V3(p0.x, y, p0.y), V3(p1.x, y, p1.y), V3(q1.x, y, q1.y), V3(q0.x, y, q0.y), 0, 0, 1, 1, u: u)
            }
        }

        for s in mall.solids {
            let lv = s.level
            guard lv >= 0, lv < 3, abs(s.y0 - Mall.floorY[lv]) < 0.05 else { continue }
            let r = s.rect
            switch s.kind {
            case .wall, .glass:
                skirt(lv, r, w: 0.75, peak: 0.45, corners: false)
            case .column:
                skirt(lv, r, w: 0.6, peak: 0.45, corners: true)
            case .railing:
                skirt(lv, r, w: 0.4, peak: 0.35, corners: false)
            case .fixture, .counter, .cell:
                if s.y1 - s.y0 > 0.2 { skirt(lv, r, w: 0.45, peak: 0.45, corners: true, fill: 0.45) }
            case .kiosk, .vending, .bench, .desk:
                if s.round { ring(lv, r.center, r: s.radius, w: 0.45, peak: 0.45) } else { skirt(lv, r, w: 0.45, peak: 0.45, corners: true) }
            case .planter, .trash, .table, .carousel, .fountain:
                if s.round { ring(lv, r.center, r: s.radius, w: 0.45, peak: 0.45) } else { skirt(lv, r, w: 0.45, peak: 0.45, corners: true) }
            case .play:
                skirt(lv, r, w: 0.4, peak: 0.35, corners: true)
            default:
                break
            }
        }
        // parked cars: a dark footprint + a soft skirt on the asphalt (they sit on the lot instead of hovering)
        groundY = -0.03
        for s in mall.solids where s.kind == .car && s.level == 0 {
            skirt(0, s.rect.inflated(-0.12), w: 0.5, peak: 0.5, corners: true, fill: 0.55)
        }

        let mat = MallShellNode.aoMaterial
        for (k, c) in chunks.sorted(by: { $0.key < $1.key }) {
            guard let g = c.geometry(mat) else { continue }
            let n = SCNNode(geometry: g)
            n.name = k
            n.categoryBitMask = 1
            n.castsShadow = false
            n.renderingOrder = 5
            node.addChildNode(n)
        }
    }
}
