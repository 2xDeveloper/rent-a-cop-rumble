import SceneKit
import UIKit
import simd

// Shell: escalators (scrolling tread belts, glass balustrades, truss), the barrel-vault skylight + dome, the fountain.

extension MallShellNode {
    /// Quad whose visible side is the one nearest `hint`.
    func quadH(_ m: MSMesh, _ a: V3, _ b: V3, _ c: V3, _ d: V3, hint: V3, _ mat: SCNMaterial, tile: Float = 2) {
        var n = simd_cross(b - a, d - a)
        if simd_length(n) < 1e-7 { n = simd_cross(c - a, d - a) }
        if simd_length(n) < 1e-7 { return }
        n = simd_normalize(n)
        if simd_dot(n, hint) < 0 { n = -n }
        m.quad(a, b, c, d, n: n, mat, tile: tile)
    }

    // MARK: escalators

    func buildEscalators() {
        let tread = MatProc.treadTexture()
        let dk = dark, st = steel, g = glass
        let rubber = MatLib.get(.rubber)
        for e in mall.escalators {
            let L = e.length, land = e.landing
            let ts: [Float] = [0, land, max(land + 0.1, L - land), L]
            let zc = e.bottom.y
            let m = mesh(e.lower, (e.bottom.x + e.top.x) * 0.5)
            func P(_ t: Float, _ z: Float, _ dy: Float = 0) -> V3 {
                let p = e.point(along: t)
                return V3(p.x, p.y + dy, z)
            }
            // belt ribbon with its own material so only this lane scrolls
            let bm = SCNMaterial()
            bm.lightingModel = .physicallyBased
            bm.diffuse.contents = tread
            bm.diffuse.wrapS = .repeat
            bm.diffuse.wrapT = .repeat
            bm.diffuse.mipFilter = .linear
            bm.diffuse.maxAnisotropy = 8
            bm.roughness.contents = 0.5
            bm.metalness.contents = 0.35
            if e.id < belts.count { belts[e.id] = bm; beltDir[e.id] = e.moveSign }
            var cum: Float = 0
            for k in 0..<3 {
                let a = P(ts[k], zc - 0.55, 0.03), b = P(ts[k + 1], zc - 0.55, 0.03)
                let c = P(ts[k + 1], zc + 0.55, 0.03), d = P(ts[k], zc + 0.55, 0.03)
                let len = simd_length(b - a)
                if len < 0.01 { continue }
                let u0 = cum / 0.4, u1 = (cum + len) / 0.4
                var n = simd_cross(b - a, d - a)
                n = simd_length(n) > 0 ? simd_normalize(n) : V3(0, 1, 0)
                if n.y < 0 { n = -n }
                m.quad(a, b, c, d, n: n, bm, uvRect: (u0, 0, u1, 1))
                cum += len
            }
            // comb plates at both ends
            for (t0, t1) in [(Float(0), Float(0.32)), (L - 0.32, L)] {
                quadH(m, P(t0, zc - 0.58, 0.045), P(t1, zc - 0.58, 0.045), P(t1, zc + 0.58, 0.045), P(t0, zc + 0.58, 0.045), hint: V3(0, 1, 0), st, tile: 0.5)
            }
            guard e.up else { continue }
            // --- once per escalator pair (the up lane id is even): balustrades, decks, truss
            let lower0 = e.lower == 0
            func yLow(_ t: Float) -> Float { lower0 ? e.y0 : e.point(along: t).y - 0.7 }
            let pm = mesh(e.lower, (e.bottom.x + e.top.x) * 0.5)
            for z in [Float(-1.5), 0, 1.5] {
                for k in 0..<3 {
                    let t0 = ts[k], t1 = ts[k + 1]
                    if t1 - t0 < 0.01 { continue }
                    // deck top
                    quadH(pm, P(t0, z - 0.1, 0.22), P(t1, z - 0.1, 0.22), P(t1, z + 0.1, 0.22), P(t0, z + 0.1, 0.22), hint: V3(0, 1, 0), dk, tile: 1)
                    for sgn: Float in [-1, 1] {
                        let zz = z + sgn * 0.1
                        let skirt = (z == 0 || sgn * z > 0) ? st : dk
                        let a = V3(P(t0, zz).x, yLow(t0), zz), b = V3(P(t1, zz).x, yLow(t1), zz)
                        let c = P(t1, zz, 0.22), d = P(t0, zz, 0.22)
                        if c.y - b.y > 0.02 || d.y - a.y > 0.02 { quadH(pm, a, b, c, d, hint: V3(0, 0, sgn), skirt, tile: 1.5) }
                        // glass balustrade panel
                        if sgn > 0 {
                            quadH(pm, P(t0, z, 0.26), P(t1, z, 0.26), P(t1, z, 1.0), P(t0, z, 1.0), hint: V3(0, 0, 1), g)
                            // handrail
                            quadH(pm, P(t0, z - 0.05, 1.08), P(t1, z - 0.05, 1.08), P(t1, z + 0.05, 1.08), P(t0, z + 0.05, 1.08), hint: V3(0, 1, 0), rubber, tile: 1)
                            quadH(pm, P(t0, z - 0.05, 1.0), P(t1, z - 0.05, 1.0), P(t1, z - 0.05, 1.08), P(t0, z - 0.05, 1.08), hint: V3(0, 0, -1), rubber, tile: 1)
                            quadH(pm, P(t0, z + 0.05, 1.0), P(t1, z + 0.05, 1.0), P(t1, z + 0.05, 1.08), P(t0, z + 0.05, 1.08), hint: V3(0, 0, 1), rubber, tile: 1)
                        }
                    }
                }
            }
            // truss closure: underside + end caps (floating pairs) or a solid base up to the floor (L1 pairs)
            let ax = V3(e.dirX, 0, 0)
            if !lower0 {
                for k in 0..<3 {
                    let t0 = ts[k], t1 = ts[k + 1]
                    if t1 - t0 < 0.01 { continue }
                    quadH(pm, P(t0, -1.6, -0.7), P(t1, -1.6, -0.7), P(t1, 1.6, -0.7), P(t0, 1.6, -0.7), hint: V3(0, -1, 0), st, tile: 1.5)
                }
                quadH(pm, P(0, -1.6, -0.7), P(0, 1.6, -0.7), P(0, 1.6, 0.22), P(0, -1.6, 0.22), hint: -ax, st, tile: 1.5)
            }
            quadH(pm, P(L, -1.6, lower0 ? -(e.y1 - e.y0) : -0.7), P(L, 1.6, lower0 ? -(e.y1 - e.y0) : -0.7), P(L, 1.6, 0.22), P(L, -1.6, 0.22), hint: ax, st, tile: 1.5)
        }
    }

    // MARK: skylight (barrel vault over the atrium strip + dome over the center)

    func buildSkylight() {
        let m = meshNamed("sky")
        let g = glass
        let rib = (MatLib.color(0x1E2328, rough: 0.4, metal: 0.8).copy() as? SCNMaterial) ?? dark
        rib.isDoubleSided = true
        let hw: Float = 4, rise: Float = 3.2
        let R = (hw * hw + rise * rise) / (2 * rise)
        let cy = 18 + rise - R
        let th0 = asin(hw / R)
        let N = 10
        func th(_ i: Int) -> Float { -th0 + 2 * th0 * Float(i) / Float(N) }
        func az(_ i: Int) -> Float { R * sin(th(i)) }
        func ay(_ i: Int) -> Float { cy + R * cos(th(i)) }
        func an(_ i: Int) -> V3 { V3(0, cos(th(i)), sin(th(i))) }
        for (xa, xb) in [(Float(-44), Float(-4)), (Float(4), Float(44))] {
            for i in 0..<N {
                let nm = simd_normalize(an(i) + an(i + 1))
                m.quad(V3(xa, ay(i), az(i)), V3(xb, ay(i), az(i)), V3(xb, ay(i + 1), az(i + 1)), V3(xa, ay(i + 1), az(i + 1)), n: nm, g)
            }
            var x = xa
            while x <= xb + 0.01 {
                for i in 0..<N {
                    let o0 = an(i) * 0.05, o1 = an(i + 1) * 0.05
                    m.quad(V3(x - 0.07, ay(i), az(i)) + o0, V3(x + 0.07, ay(i), az(i)) + o0,
                           V3(x + 0.07, ay(i + 1), az(i + 1)) + o1, V3(x - 0.07, ay(i + 1), az(i + 1)) + o1, n: an(i), rib, tile: 1)
                }
                x += 4
            }
            for i in stride(from: 0, through: N, by: 2) {
                let o = an(i) * 0.05
                m.quad(V3(xa, ay(i), az(i) - 0.06) + o, V3(xb, ay(i), az(i) - 0.06) + o, V3(xb, ay(i), az(i) + 0.06) + o, V3(xa, ay(i), az(i) + 0.06) + o, n: V3(0, 1, 0), rib, tile: 1)
            }
        }
        // gable glass at both vault ends
        for (x, nx) in [(Float(-44), Float(-1)), (Float(44), Float(1))] {
            for i in 0..<N {
                m.quad(V3(x, 18, az(i)), V3(x, 18, az(i + 1)), V3(x, ay(i + 1), az(i + 1)), V3(x, ay(i), az(i)), n: V3(nx, 0, 0), g)
            }
        }
        // dome
        let seg = 20, rings = 6
        let rx: Float = 4.0, ry: Float = 4.8
        func PP(_ i: Int, _ phi: Float, _ s: Float = 1) -> V3 {
            let t = 2 * Float.pi * Float(i) / Float(seg)
            return V3(rx * s * cos(phi) * cos(t), 18 + ry * s * sin(phi), rx * s * cos(phi) * sin(t))
        }
        func phi(_ j: Int) -> Float { (Float.pi / 2) * Float(j) / Float(rings) }
        func dn(_ p: V3) -> V3 { simd_normalize(V3(p.x / (rx * rx), (p.y - 18) / (ry * ry), p.z / (rx * rx))) }
        for j in 0..<rings {
            for i in 0..<seg {
                let a = PP(i, phi(j)), b = PP(i + 1, phi(j)), c = PP(i + 1, phi(j + 1)), d = PP(i, phi(j + 1))
                m.quad(a, b, c, d, n: dn((a + b + c + d) * 0.25), g)
                // meridian rib
                let da = PP(i, phi(j), 1.012), dc = PP(i, phi(j + 1), 1.012)
                let side = simd_normalize(simd_cross(dc - da, V3(0, 1, 0)))
                let w = side * 0.05
                m.quad(da - w, da + w, dc + w, dc - w, n: dn(da), rib, tile: 1)
            }
        }
        for j in 1..<rings {
            for i in 0..<seg {
                let lo = phi(j) - 0.02, hi = phi(j) + 0.02
                m.quad(PP(i, lo, 1.012), PP(i + 1, lo, 1.012), PP(i + 1, hi, 1.012), PP(i, hi, 1.012), n: dn(PP(i, phi(j))), rib, tile: 1)
            }
        }
        m.solid(V3(-0.22, 22.5, -0.22), V3(0.22, 22.95, 0.22), dark, tile: 1)
    }

    // MARK: fountain

    func buildFountain() {
        let c = mall.fountainCenter, R = mall.fountainRadius
        let m = mesh(0, c.x)
        let stone = MatLib.get(.stone), st = MatLib.tile(.stone)
        let bowl = MatLib.tint(.tileWhite, 0x86B8D2), bt = MatLib.tile(.tileWhite)
        let N = 32
        let ri = R - 0.38
        func p(_ r: Float, _ t: Float, _ y: Float) -> V3 { V3(c.x + r * cos(t), y, c.y + r * sin(t)) }
        for i in 0..<N {
            let t0 = 2 * Float.pi * Float(i) / Float(N), t1 = 2 * Float.pi * Float(i + 1) / Float(N)
            let tm = (t0 + t1) * 0.5
            let rad = V3(cos(tm), 0, sin(tm))
            m.quad(p(R, t0, 0), p(R, t1, 0), p(R, t1, 0.66), p(R, t0, 0.66), n: rad, stone, tile: st)
            m.quad(p(ri, t1, 0.15), p(ri, t0, 0.15), p(ri, t0, 0.66), p(ri, t1, 0.66), n: -rad, stone, tile: st)
            m.quad(p(ri, t0, 0.66), p(R, t0, 0.66), p(R, t1, 0.66), p(ri, t1, 0.66), n: V3(0, 1, 0), stone, tile: st)
            m.quad(V3(c.x, 0.15, c.y), p(ri, t0, 0.15), p(ri, t1, 0.15), V3(c.x, 0.15, c.y), n: V3(0, 1, 0), bowl, tile: bt)
        }
        let stoneM = stone
        func cyl(_ r: CGFloat, _ h: CGFloat, _ y: Float) {
            let g = SCNCylinder(radius: r, height: h)
            g.radialSegmentCount = 24
            g.firstMaterial = stoneM
            let n = SCNNode(geometry: g)
            n.simdPosition = V3(c.x, y, c.y)
            node.addChildNode(n)
        }
        cyl(0.55, 0.95, 0.15 + 0.475)
        cyl(1.35, 0.14, 1.1)
        let cone = SCNCone(topRadius: 1.35, bottomRadius: 0.55, height: 0.3)
        cone.firstMaterial = stoneM
        let cn = SCNNode(geometry: cone)
        cn.simdPosition = V3(c.x, 0.93, c.y)
        node.addChildNode(cn)
        // water surface
        let wg = SCNCylinder(radius: CGFloat(ri), height: 0.02)
        wg.radialSegmentCount = 48
        let wm = MatLib.get(.water)
        wg.firstMaterial = wm
        waterMat = wm
        let wn = SCNNode(geometry: wg)
        wn.simdPosition = V3(c.x, 0.45, c.y)
        wn.castsShadow = false
        wn.renderingOrder = 60
        node.addChildNode(wn)
        // jets
        let jm = SCNMaterial()
        jm.lightingModel = .constant
        jm.diffuse.contents = UIColor(red: 0.78, green: 0.92, blue: 1, alpha: 0.5)
        jm.emission.contents = UIColor(red: 0.55, green: 0.75, blue: 0.95, alpha: 1)
        jm.emission.intensity = 0.35
        jm.writesToDepthBuffer = false
        func jet(_ h: CGFloat, _ pos: V3, lean: Float, toward: V2) {
            let cg = SCNCone(topRadius: 0.025, bottomRadius: 0.08, height: h)
            cg.radialSegmentCount = 8
            cg.firstMaterial = jm
            let n = SCNNode(geometry: cg)
            n.pivot = SCNMatrix4MakeTranslation(0, -Float(h) / 2, 0)
            n.simdPosition = pos
            if lean != 0 {
                let d = V3(toward.x, 0, toward.y)
                let axis = simd_normalize(simd_cross(V3(0, 1, 0), d))
                n.simdOrientation = simd_quatf(angle: lean, axis: axis)
            }
            n.castsShadow = false
            n.renderingOrder = 61
            node.addChildNode(n)
            jets.append(n)
        }
        jet(3.4, V3(c.x, 1.2, c.y), lean: 0, toward: .zero)
        for i in 0..<8 {
            let t = 2 * Float.pi * Float(i) / 8
            let d = V2(cos(t), sin(t))
            jet(1.7, V3(c.x + d.x * 1.1, 1.2, c.y + d.y * 1.1), lean: 0.42, toward: -d)
        }
        for i in 0..<6 {
            let t = 2 * Float.pi * (Float(i) + 0.5) / 6
            let d = V2(cos(t), sin(t))
            jet(0.9, V3(c.x + d.x * 2.3, 0.45, c.y + d.y * 2.3), lean: 0.5, toward: -d)
        }
    }
}
