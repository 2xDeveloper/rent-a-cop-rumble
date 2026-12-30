import SceneKit
import simd

// Own mesh generators for the round primitives so merged props honor the segment counts we ask for (SceneKit's
// primitive sources always expose its default, much denser tessellation). Winding is CCW seen from outside.

extension PKMerge {
    static func generated(for g: SCNGeometry) -> Raw? {
        if let b = g as? SCNBox { return box(g, Float(b.width), Float(b.height), Float(b.length)) }
        if let c = g as? SCNCylinder { return cylinder(g, Float(c.radius), Float(c.height), max(3, c.radialSegmentCount)) }
        if let s = g as? SCNSphere { return sphere(g, Float(s.radius), max(4, s.segmentCount)) }
        if let c = g as? SCNCone { return cone(g, Float(c.topRadius), Float(c.bottomRadius), Float(c.height), max(3, c.radialSegmentCount)) }
        if let t = g as? SCNTorus { return torus(g, Float(t.ringRadius), Float(t.pipeRadius), max(4, t.ringSegmentCount), max(3, t.pipeSegmentCount)) }
        return nil
    }

    private static func vtx(_ r: inout Raw, _ p: V3, _ n: V3, _ u: Float, _ v: Float) {
        r.pos.append(contentsOf: [p.x, p.y, p.z])
        r.nor.append(contentsOf: [n.x, n.y, n.z])
        r.uv.append(contentsOf: [u, v])
    }

    private static func tri(_ r: inout Raw, _ a: Int, _ b: Int, _ c: Int) {
        r.idx.append(contentsOf: [UInt32(a), UInt32(b), UInt32(c)])
    }

    /// Plain 24-vertex box (chamfers are ignored on purpose: they multiply the triangle count).
    static func box(_ g: SCNGeometry, _ w: Float, _ h: Float, _ l: Float) -> Raw {
        var r = Raw(geometry: g)
        let hx = w / 2, hy = h / 2, hz = l / 2
        // (normal, u, v, half along normal, half along u, half along v)
        let faces: [(V3, V3, V3, Float, Float, Float)] = [
            (V3(1, 0, 0), V3(0, 0, -1), V3(0, 1, 0), hx, hz, hy),
            (V3(-1, 0, 0), V3(0, 0, 1), V3(0, 1, 0), hx, hz, hy),
            (V3(0, 1, 0), V3(1, 0, 0), V3(0, 0, -1), hy, hx, hz),
            (V3(0, -1, 0), V3(1, 0, 0), V3(0, 0, 1), hy, hx, hz),
            (V3(0, 0, 1), V3(1, 0, 0), V3(0, 1, 0), hz, hx, hy),
            (V3(0, 0, -1), V3(-1, 0, 0), V3(0, 1, 0), hz, hx, hy),
        ]
        for f in faces {
            let base = r.pos.count / 3
            let c = f.0 * f.3
            vtx(&r, c - f.1 * f.4 - f.2 * f.5, f.0, 0, 0)
            vtx(&r, c + f.1 * f.4 - f.2 * f.5, f.0, 1, 0)
            vtx(&r, c + f.1 * f.4 + f.2 * f.5, f.0, 1, 1)
            vtx(&r, c - f.1 * f.4 + f.2 * f.5, f.0, 0, 1)
            tri(&r, base, base + 1, base + 2)
            tri(&r, base, base + 2, base + 3)
        }
        return r
    }

    static func cone(_ g: SCNGeometry, _ rt: Float, _ rb: Float, _ h: Float, _ seg: Int) -> Raw {
        var r = Raw(geometry: g)
        let slope = h > 1e-6 ? (rb - rt) / h : 0
        for i in 0...seg {
            let a = Float(i) / Float(seg) * 2 * .pi
            let c = cos(a), s = sin(a)
            let nrm = simd_normalize(V3(c, slope, s))
            vtx(&r, V3(rb * c, -h / 2, rb * s), nrm, Float(i) / Float(seg), 0)
            vtx(&r, V3(rt * c, h / 2, rt * s), nrm, Float(i) / Float(seg), 1)
        }
        for i in 0..<seg {
            let b0 = i * 2, t0 = i * 2 + 1, b1 = (i + 1) * 2, t1 = (i + 1) * 2 + 1
            tri(&r, b0, t1, b1)
            tri(&r, b0, t0, t1)
        }
        for (y, rad, up) in [(h / 2, rt, true), (-h / 2, rb, false)] where rad > 1e-5 {
            let c0 = r.pos.count / 3
            vtx(&r, V3(0, y, 0), V3(0, up ? 1 : -1, 0), 0.5, 0.5)
            for i in 0...seg {
                let a = Float(i) / Float(seg) * 2 * .pi
                vtx(&r, V3(rad * cos(a), y, rad * sin(a)), V3(0, up ? 1 : -1, 0), 0.5 + 0.5 * cos(a), 0.5 + 0.5 * sin(a))
            }
            for i in 0..<seg {
                if up { tri(&r, c0, c0 + i + 2, c0 + i + 1) } else { tri(&r, c0, c0 + i + 1, c0 + i + 2) }
            }
        }
        return r
    }

    static func cylinder(_ g: SCNGeometry, _ rad: Float, _ h: Float, _ seg: Int) -> Raw { cone(g, rad, rad, h, seg) }

    static func sphere(_ g: SCNGeometry, _ rad: Float, _ seg: Int) -> Raw {
        var r = Raw(geometry: g)
        let lat = max(3, seg / 2)
        for j in 0...lat {
            let th = Float(j) / Float(lat) * .pi
            for i in 0...seg {
                let ph = Float(i) / Float(seg) * 2 * .pi
                let n = V3(sin(th) * cos(ph), cos(th), sin(th) * sin(ph))
                vtx(&r, n * rad, n, Float(i) / Float(seg), Float(j) / Float(lat))
            }
        }
        let row = seg + 1
        for j in 0..<lat {
            for i in 0..<seg {
                let a = j * row + i, b = (j + 1) * row + i, c = (j + 1) * row + i + 1, d = j * row + i + 1
                tri(&r, a, d, b)
                tri(&r, d, c, b)
            }
        }
        return r
    }

    static func torus(_ g: SCNGeometry, _ ring: Float, _ pipe: Float, _ rs: Int, _ ps: Int) -> Raw {
        var r = Raw(geometry: g)
        for i in 0...rs {
            let u = Float(i) / Float(rs) * 2 * .pi
            for j in 0...ps {
                let v = Float(j) / Float(ps) * 2 * .pi
                let n = V3(cos(v) * cos(u), sin(v), cos(v) * sin(u))
                let p = V3((ring + pipe * cos(v)) * cos(u), pipe * sin(v), (ring + pipe * cos(v)) * sin(u))
                vtx(&r, p, n, Float(i) / Float(rs), Float(j) / Float(ps))
            }
        }
        let row = ps + 1
        for i in 0..<rs {
            for j in 0..<ps {
                let p00 = i * row + j, p01 = i * row + j + 1, p10 = (i + 1) * row + j, p11 = (i + 1) * row + j + 1
                tri(&r, p00, p01, p10)
                tri(&r, p01, p11, p10)
            }
        }
        return r
    }
}
