import SceneKit
import UIKit
import simd

// Mall-only polish: cheap detail that kills the "flat white box" look. All of it is vertex-colored geometry in
// two shared PBR materials per chunk (matte + metal), so it costs ~10 draw calls in total:
//  - per-store interior wall paint (pastel from the store accent, darker wainscot, chair rail, crown, baseboard)
//  - light-fixture bezels around every concourse ceiling panel

private final class PolishBuf {
    var p: [Float] = [], n: [Float] = [], col: [Float] = []
    var idx: [UInt32] = []

    static func lin(_ hex: UInt32, _ k: Float = 1) -> (Float, Float, Float) {
        let g = PKMerge.vertexColorGamma
        let r = Float((hex >> 16) & 255) / 255, gg = Float((hex >> 8) & 255) / 255, b = Float(hex & 255) / 255
        return (pow(r, g) * k, pow(gg, g) * k, pow(b, g) * k)
    }

    /// Quad a,b,c,d (cyclic); `n` is the visible side; colors: a,b use `lo`, c,d use `hi` (a vertical shade).
    func quad(_ a: V3, _ b: V3, _ c: V3, _ d: V3, n: V3, lo: (Float, Float, Float), hi: (Float, Float, Float)) {
        let base = UInt32(p.count / 3)
        let pts = [a, b, c, d]
        let cols = [lo, lo, hi, hi]
        let nn = simd_normalize(n)
        for i in 0..<4 {
            p += [pts[i].x, pts[i].y, pts[i].z]
            self.n += [nn.x, nn.y, nn.z]
            col += [cols[i].0, cols[i].1, cols[i].2, 1]
        }
        let g = simd_cross(b - a, d - a)
        if simd_dot(g, nn) >= 0 { idx += [base, base + 1, base + 2, base, base + 2, base + 3] }
        else { idx += [base, base + 2, base + 1, base, base + 3, base + 2] }
    }

    /// Box with all faces except +y (ceiling side) when `noTop`.
    func box(_ lo: V3, _ hi: V3, _ col: (Float, Float, Float), noTop: Bool = false) {
        let (x0, y0, z0, x1, y1, z1) = (lo.x, lo.y, lo.z, hi.x, hi.y, hi.z)
        quad(V3(x1, y0, z1), V3(x1, y0, z0), V3(x1, y1, z0), V3(x1, y1, z1), n: V3(1, 0, 0), lo: col, hi: col)
        quad(V3(x0, y0, z0), V3(x0, y0, z1), V3(x0, y1, z1), V3(x0, y1, z0), n: V3(-1, 0, 0), lo: col, hi: col)
        if !noTop { quad(V3(x0, y1, z1), V3(x1, y1, z1), V3(x1, y1, z0), V3(x0, y1, z0), n: V3(0, 1, 0), lo: col, hi: col) }
        quad(V3(x0, y0, z0), V3(x1, y0, z0), V3(x1, y0, z1), V3(x0, y0, z1), n: V3(0, -1, 0), lo: col, hi: col)
        quad(V3(x0, y0, z1), V3(x1, y0, z1), V3(x1, y1, z1), V3(x0, y1, z1), n: V3(0, 0, 1), lo: col, hi: col)
        quad(V3(x1, y0, z0), V3(x0, y0, z0), V3(x0, y1, z0), V3(x1, y1, z0), n: V3(0, 0, -1), lo: col, hi: col)
    }

    func geometry(_ mat: SCNMaterial) -> SCNGeometry? {
        if idx.isEmpty { return nil }
        let vc = p.count / 3
        func src(_ a: [Float], _ sem: SCNGeometrySource.Semantic, _ comps: Int) -> SCNGeometrySource {
            SCNGeometrySource(data: Data(bytes: a, count: a.count * 4), semantic: sem, vectorCount: vc, usesFloatComponents: true,
                              componentsPerVector: comps, bytesPerComponent: 4, dataOffset: 0, dataStride: comps * 4)
        }
        let el = SCNGeometryElement(data: Data(bytes: idx, count: idx.count * 4), primitiveType: .triangles,
                                    primitiveCount: idx.count / 3, bytesPerIndex: 4)
        let g = SCNGeometry(sources: [src(p, .vertex, 3), src(n, .normal, 3), src(col, .color, 4)], elements: [el])
        g.materials = [mat]
        return g
    }
}

extension MallShellNode {
    private static let paintPalette: [(upper: UInt32, lower: UInt32)] = [
        (0xE3C2BB, 0xA87A74),   // 0 red / rose
        (0xE8D5A8, 0xB09A68),   // 1 butter / orange
        (0xC6D9BC, 0x80A079),   // 2 green
        (0xB8D6DB, 0x739FA9),   // 3 teal
        (0xBCC6E2, 0x7682B0),   // 4 blue
        (0xDDBFD6, 0x9C7896),   // 5 purple / pink
        (0xE2DCCE, 0x9C9482),   // 6 neutral
    ]

    private func paintIndex(_ accent: UInt32) -> Int {
        let r = Float((accent >> 16) & 255) / 255, g = Float((accent >> 8) & 255) / 255, b = Float(accent & 255) / 255
        let mx = max(r, max(g, b)), mn = min(r, min(g, b))
        if mx < 0.001 || (mx - mn) / mx < 0.2 { return 6 }
        var h: Float
        let d = mx - mn
        if mx == r { h = (g - b) / d } else if mx == g { h = 2 + (b - r) / d } else { h = 4 + (r - g) / d }
        h *= 60
        if h < 0 { h += 360 }
        switch h {
        case ..<18, 330...: return 0
        case ..<70: return 1
        case ..<160: return 2
        case ..<205: return 3
        case ..<262: return 4
        default: return 5
        }
    }

    func buildPolish() {
        guard mall.kind == .mall, !DevArgs.has("-nopolish") else { return }
        var chunks: [String: (matte: PolishBuf, metal: PolishBuf)] = [:]
        func chunk(_ lv: Int, _ x: Float) -> (matte: PolishBuf, metal: PolishBuf) {
            let band = x < -32 ? 0 : (x < 0 ? 1 : (x < 32 ? 2 : 3))
            let k = "P\(lv)_\(band)"
            if let c = chunks[k] { return c }
            let c = (matte: PolishBuf(), metal: PolishBuf())
            chunks[k] = c
            return c
        }
        let trim = PolishBuf.lin(0xE9E5DC)
        let baseC = PolishBuf.lin(0x2B2B30)
        for s in mall.stores where s.walled && s.kind != .foodCounter && s.kind != .foodCourt {
            let big = s.kind == .anchor || s.kind == .cinema || s.kind == .arcade
            let top = s.y + (big ? 5.12 : 4.42)
            let pal = MallShellNode.paintPalette[paintIndex(s.accent)]
            let r = s.rect
            let ins: Float = 0.15, e: Float = 0.008
            let y0 = s.y, yw = s.y + 1.05
            struct Side { let fixed: Float; let a0: Float; let a1: Float; let n: V3; let alongX: Bool }
            var sides: [Side] = []
            if !(s.facing.y < -0.5) { sides.append(Side(fixed: r.minZ + ins, a0: r.minX + ins, a1: r.maxX - ins, n: V3(0, 0, 1), alongX: true)) }
            if !(s.facing.y > 0.5) { sides.append(Side(fixed: r.maxZ - ins, a0: r.minX + ins, a1: r.maxX - ins, n: V3(0, 0, -1), alongX: true)) }
            if !(s.facing.x < -0.5) { sides.append(Side(fixed: r.minX + ins, a0: r.minZ + ins, a1: r.maxZ - ins, n: V3(1, 0, 0), alongX: false)) }
            if !(s.facing.x > 0.5) { sides.append(Side(fixed: r.maxX - ins, a0: r.minZ + ins, a1: r.maxZ - ins, n: V3(-1, 0, 0), alongX: false)) }
            for sd in sides {
                let f = sd.fixed + (sd.n.x + sd.n.z) * e
                func pt(_ a: Float, _ y: Float) -> V3 { sd.alongX ? V3(a, y, f) : V3(f, y, a) }
                let cx = sd.alongX ? (sd.a0 + sd.a1) * 0.5 : f
                let b = chunk(s.level, cx).matte
                // wainscot (darker toward the floor) + upper paint (slightly darker at the ceiling, soft occlusion)
                b.quad(pt(sd.a0, y0), pt(sd.a1, y0), pt(sd.a1, yw), pt(sd.a0, yw), n: sd.n,
                       lo: PolishBuf.lin(pal.lower, 0.7), hi: PolishBuf.lin(pal.lower))
                b.quad(pt(sd.a0, yw), pt(sd.a1, yw), pt(sd.a1, top), pt(sd.a0, top), n: sd.n,
                       lo: PolishBuf.lin(pal.upper), hi: PolishBuf.lin(pal.upper, 0.78))
                func strip(_ ya: Float, _ yb: Float, _ depth: Float, _ col: (Float, Float, Float)) {
                    let o = depth * (sd.n.x + sd.n.z)
                    let lo3 = sd.alongX ? V3(sd.a0, ya, min(sd.fixed, sd.fixed + o)) : V3(min(sd.fixed, sd.fixed + o), ya, sd.a0)
                    let hi3 = sd.alongX ? V3(sd.a1, yb, max(sd.fixed, sd.fixed + o)) : V3(max(sd.fixed, sd.fixed + o), yb, sd.a1)
                    b.box(lo3, hi3, col)
                }
                strip(y0, y0 + 0.13, 0.03, baseC)
                strip(yw - 0.025, yw + 0.025, 0.025, trim)
                strip(top - 0.09, top, 0.05, trim)
            }
        }
        // ceiling light bezels on the concourses
        let bez = PolishBuf.lin(0x9A9CA3)
        func frames(_ lv: Int, _ r: Rect, y: Float, spacing: Float = 4.0, pw: Float = 2.2, pd: Float = 0.9) {
            guard r.w > 2.5, r.d > 2.5 else { return }
            let nx = max(1, Int(r.w / spacing)), nz = max(1, Int(r.d / spacing))
            let w: Float = 0.09, dep: Float = 0.07
            for i in 0..<nx {
                for j in 0..<nz {
                    let cx = r.minX + r.w * (Float(i) + 0.5) / Float(nx)
                    let cz = r.minZ + r.d * (Float(j) + 0.5) / Float(nz)
                    let m = chunk(lv, cx).metal
                    let hx = pw / 2 + w, hz = pd / 2 + w
                    m.box(V3(cx - hx, y - dep, cz - hz), V3(cx + hx, y + 0.02, cz - pd / 2), bez, noTop: true)
                    m.box(V3(cx - hx, y - dep, cz + pd / 2), V3(cx + hx, y + 0.02, cz + hz), bez, noTop: true)
                    m.box(V3(cx - hx, y - dep, cz - pd / 2), V3(cx - pw / 2, y + 0.02, cz + pd / 2), bez, noTop: true)
                    m.box(V3(cx + pw / 2, y - dep, cz - pd / 2), V3(cx + hx, y + 0.02, cz + pd / 2), bez, noTop: true)
                }
            }
        }
        for lv in 0..<3 {
            let cy: Float = lv == 2 ? 18.0 : Mall.floorY[lv + 1] - 0.6
            for r in walkRects(lv == 2 ? 2 : 1) { frames(lv, r, y: cy - 0.02) }
        }
        for r in [Rect(-4, -28, 4, -10), Rect(-4, 10, 4, 28)] { frames(0, r, y: 4.48, pd: 0.8) }

        let matteMat = PKMerge.pbrMaterial(0.82, 0)
        let metalMat = PKMerge.pbrMaterial(0.38, 0.8)
        for (k, c) in chunks.sorted(by: { $0.key < $1.key }) {
            for (buf, mat) in [(c.matte, matteMat), (c.metal, metalMat)] {
                guard let g = buf.geometry(mat) else { continue }
                let n = SCNNode(geometry: g)
                n.name = k
                n.categoryBitMask = 1
                n.castsShadow = false
                node.addChildNode(n)
            }
        }
    }
}
