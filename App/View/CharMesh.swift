import SceneKit
import UIKit
import simd

// Tiny procedural mesh builder for characters: "lofts" (a stack of rounded cross-section rings along +y) merged
// into ONE SCNGeometry with one element per material. Capsules, ellipsoids, cones, rounded boxes are all lofts.

struct CMRing {
    var y: Float
    var rx: Float
    var rz: Float
    var cx: Float = 0
    var cz: Float = 0
}

struct CMXf {
    var t: V3 = V3(0, 0, 0)
    var q: simd_quatf = simd_quatf(ix: 0, iy: 0, iz: 0, r: 1)
    var s: V3 = V3(1, 1, 1)

    func apply(_ p: V3) -> V3 { q.act(p * s) + t }

    /// Translation + Euler rotation (applied z, then x, then y) + scale.
    static func make(_ x: Float, _ y: Float, _ z: Float, rx: Float = 0, ry: Float = 0, rz: Float = 0, s: V3 = V3(1, 1, 1)) -> CMXf {
        let qy = simd_quatf(angle: ry, axis: V3(0, 1, 0))
        let qx = simd_quatf(angle: rx, axis: V3(1, 0, 0))
        let qz = simd_quatf(angle: rz, axis: V3(0, 0, 1))
        return CMXf(t: V3(x, y, z), q: qy * qx * qz, s: s)
    }

    /// Places a loft (built along +y, starting at y = 0) so it runs from `a` toward `b`.
    static func along(_ a: V3, _ b: V3) -> CMXf {
        let d = b - a
        let l = simd_length(d)
        if l < 1e-5 { return CMXf(t: a) }
        return CMXf(t: a, q: simd_quatf(from: V3(0, 1, 0), to: d / l), s: V3(1, 1, 1))
    }
}

enum CMShape {
    /// Ellipsoid centered at y = 0.
    static func sphere(rx: Float, ry: Float, rz: Float, n: Int = 6) -> [CMRing] {
        var r: [CMRing] = []
        for k in 0...n {
            let phi = -Float.pi / 2 + Float.pi * Float(k) / Float(n)
            let c = cos(phi)
            r.append(CMRing(y: ry * sin(phi), rx: rx * c, rz: rz * c))
        }
        return r
    }

    /// Vertical capsule: straight part from y0 (bottom) to y1 (top), hemispherical ends.
    static func capsule(y0: Float, y1: Float, rb: Float, rt: Float, sx: Float = 1, sz: Float = 1, n: Int = 3) -> [CMRing] {
        var r: [CMRing] = []
        for k in 0...n {
            let phi = -Float.pi / 2 + (Float.pi / 2) * Float(k) / Float(n)
            let c = cos(phi)
            r.append(CMRing(y: y0 + rb * sin(phi), rx: rb * c * sx, rz: rb * c * sz))
        }
        for k in 0...n {
            let phi = (Float.pi / 2) * Float(k) / Float(n)
            let c = cos(phi)
            r.append(CMRing(y: y1 + rt * sin(phi), rx: rt * c * sx, rz: rt * c * sz))
        }
        return r
    }

    /// Cone / spike from y0 (radius r) to y1 (point).
    static func cone(y0: Float, y1: Float, r: Float) -> [CMRing] {
        [CMRing(y: y0, rx: 0.0005, rz: 0.0005), CMRing(y: y0, rx: r, rz: r), CMRing(y: (y0 + y1) * 0.5, rx: r * 0.5, rz: r * 0.5), CMRing(y: y1, rx: 0.0005, rz: 0.0005)]
    }

    /// Rounded box (use exp 4...6), y from y0 to y1.
    static func box(y0: Float, y1: Float, rx: Float, rz: Float, cx: Float = 0, cz: Float = 0) -> [CMRing] {
        [CMRing(y: y0, rx: 0.001, rz: 0.001, cx: cx, cz: cz), CMRing(y: y0, rx: rx, rz: rz, cx: cx, cz: cz),
         CMRing(y: y1, rx: rx, rz: rz, cx: cx, cz: cz), CMRing(y: y1, rx: 0.001, rz: 0.001, cx: cx, cz: cz)]
    }

    /// Open tube (bands, headbands).
    static func tube(y0: Float, y1: Float, rx: Float, rz: Float, cx: Float = 0, cz: Float = 0) -> [CMRing] {
        [CMRing(y: y0, rx: rx, rz: rz, cx: cx, cz: cz), CMRing(y: y1, rx: rx, rz: rz, cx: cx, cz: cz)]
    }
}

final class CharMeshBuilder {
    private var pos: [V3] = []
    private var nrm: [V3] = []
    private var uvs: [SIMD2<Float>] = []
    private var idx: [[UInt32]]
    /// Uniform scale applied to everything added (kid heads).
    var globalScale: Float = 1

    init(materials: Int) { idx = Array(repeating: [], count: materials) }

    func loft(_ rings: [CMRing], segs: Int = 10, exp: Float = 2, mat: Int, xf: CMXf = CMXf(), keep: ((V3) -> Bool)? = nil) {
        let n = rings.count
        if n < 2 || mat >= idx.count { return }
        let base = pos.count
        let pw = 2 / max(exp, 0.5)
        var local: [V3] = []
        local.reserveCapacity(n * segs)
        for r in rings {
            for j in 0..<segs {
                let a = Float(j) / Float(segs) * 2 * Float.pi
                let c = cos(a), s = sin(a)
                let x = copysign(pow(abs(c), pw), c) * r.rx + r.cx
                let z = copysign(pow(abs(s), pw), s) * r.rz + r.cz
                local.append(V3(x, r.y, z))
            }
        }
        var world: [V3] = []
        world.reserveCapacity(local.count)
        var centroid = V3(0, 0, 0)
        for l in local {
            let w = xf.apply(l) * globalScale
            world.append(w)
            centroid += w
        }
        centroid /= Float(max(world.count, 1))
        var tris: [UInt32] = []
        var tc: [Bool] = []
        for i in 0..<(n - 1) {
            for j in 0..<segs {
                let j2 = (j + 1) % segs
                let a = UInt32(i * segs + j), b = UInt32((i + 1) * segs + j)
                let c = UInt32((i + 1) * segs + j2), d = UInt32(i * segs + j2)
                var ok1 = true, ok2 = true
                if let k = keep {
                    let c1 = (local[Int(a)] + local[Int(b)] + local[Int(c)]) / 3
                    let c2 = (local[Int(a)] + local[Int(c)] + local[Int(d)]) / 3
                    ok1 = k(c1); ok2 = k(c2)
                }
                tris.append(contentsOf: [a, b, c, a, c, d])
                tc.append(ok1); tc.append(ok2)
            }
        }
        // orientation: triangles must face away from the part centroid
        var sum: Float = 0
        for t in 0..<(tris.count / 3) where tc[t] {
            let a = world[Int(tris[t * 3])], b = world[Int(tris[t * 3 + 1])], c = world[Int(tris[t * 3 + 2])]
            let nn = simd_cross(b - a, c - a)
            sum += simd_dot(nn, (a + b + c) / 3 - centroid)
        }
        let flip = sum < 0
        var acc = [V3](repeating: V3(0, 0, 0), count: world.count)
        var kept: [UInt32] = []
        for t in 0..<(tris.count / 3) where tc[t] {
            var i0 = tris[t * 3], i1 = tris[t * 3 + 1], i2 = tris[t * 3 + 2]
            if flip { swap(&i1, &i2) }
            let nn = simd_cross(world[Int(i1)] - world[Int(i0)], world[Int(i2)] - world[Int(i0)])
            acc[Int(i0)] += nn; acc[Int(i1)] += nn; acc[Int(i2)] += nn
            kept.append(i0 + UInt32(base)); kept.append(i1 + UInt32(base)); kept.append(i2 + UInt32(base))
        }
        for i in 0..<world.count {
            let l = simd_length(acc[i])
            pos.append(world[i])
            nrm.append(l > 1e-9 ? acc[i] / l : V3(0, 1, 0))
            uvs.append(SIMD2<Float>(0, 0))
        }
        idx[mat].append(contentsOf: kept)
    }

    /// Flat textured quad facing cross(right, up). `c` center, `right`/`up` are HALF extents.
    func quad(center c: V3, right: V3, up: V3, mat: Int, xf: CMXf = CMXf()) {
        if mat >= idx.count { return }
        let base = UInt32(pos.count)
        let p0 = c - right - up, p1 = c + right - up, p2 = c + right + up, p3 = c - right + up
        let n = simd_normalize(xf.q.act(simd_cross(right, up)))
        for (p, uv) in [(p0, SIMD2<Float>(0, 1)), (p1, SIMD2<Float>(1, 1)), (p2, SIMD2<Float>(1, 0)), (p3, SIMD2<Float>(0, 0))] {
            pos.append(xf.apply(p) * globalScale)
            nrm.append(n)
            uvs.append(uv)
        }
        idx[mat].append(contentsOf: [base, base + 1, base + 2, base, base + 2, base + 3])
    }

    func build(_ mats: [SCNMaterial]) -> SCNGeometry {
        var sources: [SCNGeometrySource] = []
        sources.append(SCNGeometrySource(vertices: pos.map { SCNVector3($0.x, $0.y, $0.z) }))
        sources.append(SCNGeometrySource(normals: nrm.map { SCNVector3($0.x, $0.y, $0.z) }))
        sources.append(SCNGeometrySource(textureCoordinates: uvs.map { CGPoint(x: CGFloat($0.x), y: CGFloat($0.y)) }))
        var els: [SCNGeometryElement] = []
        var used: [SCNMaterial] = []
        for (m, ix) in idx.enumerated() where !ix.isEmpty {
            els.append(SCNGeometryElement(indices: ix, primitiveType: .triangles))
            used.append(m < mats.count ? mats[m] : MatLib.color(0xFF00FF))
        }
        if els.isEmpty {
            els.append(SCNGeometryElement(indices: [UInt32(0), 0, 0], primitiveType: .triangles))
            used.append(MatLib.color(0xFF00FF))
            if pos.isEmpty {
                sources = [SCNGeometrySource(vertices: [SCNVector3(0, 0, 0)]), SCNGeometrySource(normals: [SCNVector3(0, 1, 0)])]
            }
        }
        let g = SCNGeometry(sources: sources, elements: els)
        g.materials = used
        return g
    }
}

/// Simple quaternion helpers for joint rotations.
@inline(__always) func cqx(_ a: Float) -> simd_quatf { simd_quatf(angle: a, axis: V3(1, 0, 0)) }
@inline(__always) func cqy(_ a: Float) -> simd_quatf { simd_quatf(angle: a, axis: V3(0, 1, 0)) }
@inline(__always) func cqz(_ a: Float) -> simd_quatf { simd_quatf(angle: a, axis: V3(0, 0, 1)) }

/// Shoulder rotation: pitch (forward +), outward (right-arm convention), twist about the arm. `side` 0 = left, 1 = right.
/// Outward turns into a frontal abduction for hanging arms and a horizontal sweep for arms held forward.
@inline(__always) func charArmQuat(pitch: Float, outward: Float, twist: Float, side: Int) -> simd_quatf {
    let f = abs(sin(pitch))
    var abd = outward * (1 - f)
    var swing = -outward * f
    var tw = twist
    if side == 0 { abd = -abd; swing = -swing; tw = -tw }
    return cqy(swing) * cqz(abd) * cqx(pitch) * cqy(tw)
}

/// Spring bank for secondary motion: values chase targets with per-channel stiffness and damping ratio.
final class CharSprings {
    var p: [Float]
    var v: [Float]
    var t: [Float]
    var k: [Float]
    var z: [Float]
    let n: Int
    init(_ n: Int) {
        self.n = n
        p = Array(repeating: 0, count: n)
        v = Array(repeating: 0, count: n)
        t = Array(repeating: 0, count: n)
        k = Array(repeating: 100, count: n)
        z = Array(repeating: 0.5, count: n)
    }
    func step(_ dt: Float, kMul: Float = 1) {
        let d = min(dt, 0.04)
        for i in 0..<n {
            let kk = k[i] * kMul
            let c = 2 * z[i] * kk.squareRoot()
            let a = kk * (t[i] - p[i]) - c * v[i]
            v[i] += a * d
            p[i] += v[i] * d
        }
    }
    func snap() { for i in 0..<n { p[i] = t[i]; v[i] = 0 } }
}
