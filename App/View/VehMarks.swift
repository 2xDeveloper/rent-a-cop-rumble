import SceneKit
import UIKit
import simd

// Tire marks: black rubber streaks laid behind the patrol car's rear wheels while VehFlags.skid is set (handbrake
// drifts, hard cornering). One world-space mesh (ring buffer of quads, rebuilt at most ~8x/s), so a long drift costs
// one draw call. The host also drops a few DecalKind.tireMark burnout smudges (SceneWorld renders those).

final class VehMarks {
    let node = SCNNode()
    private let cap: Int
    private var quads: [V3] = []            // 4 corners per quad, ring buffer
    private var head = 0                    // next quad slot to write (ring)
    private var count = 0
    private var last: [V3?] = [nil, nil]    // last point per tracked wheel
    private var dirty = false
    private var rebuildT: Float = 0
    private let mat: SCNMaterial
    static let width: Float = 0.22
    static let step: Float = 0.32           // meters between quad ends

    init(quality: GraphicsQuality) {
        cap = quality == .low ? 120 : 320
        quads = [V3](repeating: .zero, count: cap * 4)
        let m = SCNMaterial()
        m.lightingModel = .constant
        m.diffuse.contents = UIColor(white: 0.03, alpha: 0.62)
        m.blendMode = .alpha
        m.writesToDepthBuffer = false
        m.isDoubleSided = true
        mat = m
        node.name = "tireMarks"
        node.categoryBitMask = 3
        node.castsShadow = false
        node.renderingOrder = 5
    }

    /// Wheel `i` (0 rear left, 1 rear right) is at `p` (ground point). Lays rubber while `sliding`.
    func track(_ i: Int, at p: V3, sliding: Bool, dt: Float) {
        guard i >= 0, i < last.count, p.x.isFinite, p.z.isFinite else { return }
        guard sliding else { last[i] = nil; return }
        guard let a = last[i] else { last[i] = p; return }
        let d = V2(p.x - a.x, p.z - a.z)
        let l = simd_length(d)
        if l < VehMarks.step { return }
        if l > 4 { last[i] = p; return }          // teleport / snapshot jump: start a new streak
        let side = V2(-d.y, d.x) / l * (VehMarks.width * 0.5)
        let y = p.y + 0.014
        let k = head * 4
        quads[k] = V3(a.x - side.x, y, a.z - side.y)
        quads[k + 1] = V3(a.x + side.x, y, a.z + side.y)
        quads[k + 2] = V3(p.x + side.x, y, p.z + side.y)
        quads[k + 3] = V3(p.x - side.x, y, p.z - side.y)
        head = (head + 1) % cap
        count = min(cap, count + 1)
        last[i] = p
        dirty = true
    }

    /// Rebuilds the mesh when new marks were laid (throttled).
    func update(dt: Float) {
        rebuildT -= dt
        guard dirty, rebuildT <= 0 else { return }
        dirty = false
        rebuildT = 0.12
        let n = count
        guard n > 0 else { node.geometry = nil; return }
        var verts = [SCNVector3]()
        verts.reserveCapacity(n * 4)
        var idx = [UInt16]()
        idx.reserveCapacity(n * 6)
        for q in 0..<n {
            let k = q * 4
            for j in 0..<4 { let v = quads[k + j]; verts.append(SCNVector3(v.x, v.y, v.z)) }
            let b = UInt16(q * 4)
            idx += [b, b + 1, b + 2, b, b + 2, b + 3]
        }
        let src = SCNGeometrySource(vertices: verts)
        let el = SCNGeometryElement(indices: idx, primitiveType: .triangles)
        let g = SCNGeometry(sources: [src], elements: [el])
        g.firstMaterial = mat
        node.geometry = g
    }
}
