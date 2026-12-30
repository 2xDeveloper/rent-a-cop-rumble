import SceneKit
import UIKit
import simd

// My teammates' flashlights, drawn from the snapshot (the core co-op horror image: their beams
// sweep the dark mall and the lot, so you always see where your friends are and where they look). Per teammate:
// an additive light cone from the chest along their yaw + pitch and a soft pool where its axis meets the floor
// (2 draw calls each, 3 teammates max); tier S also gives the nearest teammate within 15 m a real spot light.
// Plus the shared night geometry / textures (open cones, radial pools). Per frame: no allocation.

enum NightGeo {
    /// An open truncated cone (no caps) centered on the origin, the narrow end (`top`) at +y; v = 0 at the top,
    /// 1 at the bottom (gradient textures fade along the length).
    static func openCone(top: Float, bottom: Float, height: Float, segments: Int = 18) -> SCNGeometry {
        var v: [SCNVector3] = [], n: [SCNVector3] = [], uv: [CGPoint] = [], idx: [UInt16] = []
        let slope = (bottom - top) / height
        for ring in 0...1 {
            let r = ring == 0 ? top : bottom
            let y = ring == 0 ? height / 2 : -height / 2
            for i in 0...segments {
                let a = Float(i) / Float(segments) * 2 * .pi
                v.append(SCNVector3(cos(a) * r, y, sin(a) * r))
                let nn = simd_normalize(V3(cos(a), slope, sin(a)))
                n.append(SCNVector3(nn.x, nn.y, nn.z))
                uv.append(CGPoint(x: Double(i) / Double(segments), y: Double(ring)))
            }
        }
        let w = UInt16(segments + 1)
        for i in 0..<UInt16(segments) { idx += [i, i + w, i + 1, i + 1, i + w, i + w + 1] }
        return SCNGeometry(sources: [SCNGeometrySource(vertices: v), SCNGeometrySource(normals: n), SCNGeometrySource(textureCoordinates: uv)],
                           elements: [SCNGeometryElement(indices: idx, primitiveType: .triangles)])
    }

    /// Along-the-length gradient for light cones (white, `a0` at the top -> 0 at the bottom; premultiplied for .add).
    static func lengthGradient(_ a0: CGFloat, power: CGFloat = 1.6) -> UIImage {
        let h = 64
        let fmt = UIGraphicsImageRendererFormat()
        fmt.scale = 1
        return UIGraphicsImageRenderer(size: CGSize(width: 4, height: h), format: fmt).image { ctx in
            for y in 0..<h {
                let t = CGFloat(y) / CGFloat(h - 1)
                let k = a0 * pow(1 - t, power)
                ctx.cgContext.setFillColor(UIColor(white: k, alpha: 1).cgColor)
                ctx.cgContext.fill(CGRect(x: 0, y: y, width: 4, height: 1))
            }
        }
    }

    /// Radial pool: `core` brightness at the center, `mid` at half radius, 0 at the edge (premultiplied, for .add).
    static func radial(core: CGFloat, mid: CGFloat, size: Int = 128) -> UIImage {
        let fmt = UIGraphicsImageRendererFormat()
        fmt.scale = 1
        return UIGraphicsImageRenderer(size: CGSize(width: size, height: size), format: fmt).image { ctx in
            let c = ctx.cgContext
            c.setFillColor(UIColor.black.cgColor)
            c.fill(CGRect(x: 0, y: 0, width: size, height: size))
            let comps: [CGFloat] = [core, 1, (core + mid) * 0.5, 1, mid, 1, mid * 0.35, 1, 0, 1]
            let locs: [CGFloat] = [0, 0.22, 0.5, 0.75, 1]
            if let g = CGGradient(colorSpace: CGColorSpaceCreateDeviceGray(), colorComponents: comps, locations: locs, count: 5) {
                let ctr = CGPoint(x: CGFloat(size) / 2, y: CGFloat(size) / 2)
                c.drawRadialGradient(g, startCenter: ctr, startRadius: 0, endCenter: ctr, endRadius: CGFloat(size) / 2, options: [])
            }
        }
    }

    /// Additive, depth-tested, never writes depth, both sides; `tint` multiplies the (gray) texture.
    static func additive(_ tex: UIImage, tint: UIColor, soft: Bool) -> SCNMaterial {
        let m = SCNMaterial()
        m.lightingModel = .constant
        m.diffuse.contents = tex
        m.multiply.contents = tint
        m.blendMode = .add
        m.writesToDepthBuffer = false
        m.readsFromDepthBuffer = true
        m.isDoubleSided = true
        if soft {
            // soft edges: the cone wall fades where it turns edge-on to the camera (a volumetric-looking beam)
            m.shaderModifiers = [.fragment: "float ndv = abs(dot(normalize(_surface.normal), normalize(_surface.view)));\n_output.color.rgb *= ndv * sqrt(ndv);"]
        }
        return m
    }
}

final class NightBeams {
    let node = SCNNode()
    private let quality: GraphicsQuality
    private var cones: [SCNNode] = []
    private var pools: [SCNNode] = []
    private var ids = [CharID](repeating: 0, count: 3)
    private var fade = [Float](repeating: 0, count: 3)
    private let spot = SCNNode()
    private var spotK: Float = 0
    private let coneMat: SCNMaterial
    private let poolMat: SCNMaterial
    private var lotK: Float = 1
    private var lastLotK: Float = -1
    private var want = [CharID](repeating: 0, count: 3)
    static let length: Float = 7.5

    init(quality: GraphicsQuality) {
        self.quality = quality
        let warm = uiColor(0xFFF1DC)
        coneMat = NightGeo.additive(NightGeo.lengthGradient(0.34, power: 1.3), tint: warm, soft: true)
        poolMat = NightGeo.additive(NightGeo.radial(core: 0.7, mid: 0.3), tint: warm, soft: false)
        node.name = "teamBeams"
        let cone = NightGeo.openCone(top: 0.04, bottom: 1.8, height: NightBeams.length)
        cone.firstMaterial = coneMat
        let pool = SCNPlane(width: 2.4, height: 2.4)
        pool.firstMaterial = poolMat
        for _ in 0..<3 {
            let c = SCNNode(geometry: cone)
            c.castsShadow = false
            c.renderingOrder = 22
            c.isHidden = true
            node.addChildNode(c)
            cones.append(c)
            let p = SCNNode(geometry: pool)
            p.castsShadow = false
            p.renderingOrder = 21
            p.eulerAngles.x = -.pi / 2
            p.isHidden = true
            node.addChildNode(p)
            pools.append(p)
        }
        if quality == .high {
            let l = SCNLight()
            l.type = .spot
            l.spotInnerAngle = 14
            l.spotOuterAngle = 40
            l.attenuationStartDistance = 0.5
            l.attenuationEndDistance = 22
            l.attenuationFalloffExponent = 1.8
            l.color = UIColor(red: 1, green: 0.95, blue: 0.86, alpha: 1)
            l.intensity = 0
            spot.light = l
            spot.isHidden = true
            node.addChildNode(spot)
        }
    }

    /// Is it dark where this teammate stands (their flashlight is on)?
    private static func dark(_ c: CharSnap, _ f: NightFrame, lights: UInt8) -> Bool {
        if f.afterHours { return true }
        let lv = Int(min(2, c.level))
        return lights & (UInt8(1) << UInt8(lv)) != 0
    }

    func update(_ f: NightFrame, snap: WorldSnapshot, local: LocalView, mall: Mall, dt: Float) {
        // up to 3 teammates (guards that aren't me) whose light is on; each keeps its slot while it stays on
        for k in 0..<3 { want[k] = 0 }
        var n = 0
        for c in snap.chars where c.arch == .officer && c.slot >= 0 && c.id != local.charId && Int(c.slot) != local.slot {
            if n >= 3 { break }
            if c.pose != .stand && c.pose != .crouch && c.pose != .clinch { continue }
            if !NightBeams.dark(c, f, lights: snap.team.lights) { continue }
            want[n] = c.id
            n += 1
        }
        for k in 0..<3 where ids[k] != 0 && !want.contains(ids[k]) { ids[k] = 0; fade[k] = 0 }
        for k in 0..<3 where want[k] != 0 && !ids.contains(want[k]) {
            if let free = ids.firstIndex(of: 0) { ids[free] = want[k]; fade[free] = 0 }
        }
        lotK = approach(lotK, f.outside ? 1.5 : 1, dt)
        if abs(lotK - lastLotK) > 0.01 { lastLotK = lotK; coneMat.diffuse.intensity = CGFloat(lotK) }
        var nearest: Float = 15
        var nearPos = V3.zero
        var nearDir = V3(0, 0, -1)
        var haveNear = false
        for k in 0..<3 {
            let cone = cones[k], pool = pools[k]
            guard ids[k] != 0, let t = snap.char(ids[k]) else { cone.isHidden = true; pool.isHidden = true; continue }
            fade[k] = approach(fade[k], 1, dt * 3)
            // chest / right shoulder, along their look (a flashlight is held a little below the gaze)
            let eye = t.pos + V3(0, 1.42, 0) + v3(right2(t.yaw) * 0.16, 0)
            let dir = lookDir(yaw: t.yaw, pitch: t.pitch - 0.2)
            cone.isHidden = false
            cone.simdPosition = eye + dir * (NightBeams.length * 0.5)
            cone.simdOrientation = simd_quatf(from: V3(0, 1, 0), to: -dir)     // narrow end at the hand
            cone.opacity = CGFloat(fade[k] * (f.cut ? 0.1 : 1))
            pool.isHidden = true
            if dir.y < -0.06 {
                let hit = (eye.y - t.pos.y) / -dir.y
                if hit < 12 {
                    pool.isHidden = false
                    pool.simdPosition = eye + dir * hit + V3(0, 0.012, 0)
                    pool.opacity = CGFloat(fade[k] * (1 - hit / 12) * (f.cut ? 0.1 : 1))
                }
            }
            let d = simd_length(t.pos - f.cam)
            if d < nearest { nearest = d; nearPos = eye; nearDir = dir; haveNear = true }
        }
        // tier S: the nearest teammate's beam really lights the world
        if let l = spot.light {
            spotK = approach(spotK, haveNear ? 1 : 0, dt * 3)
            spot.isHidden = spotK < 0.01
            if haveNear {
                spot.simdPosition = nearPos
                spot.simdOrientation = simd_quatf(from: V3(0, 0, -1), to: nearDir)
            }
            l.intensity = CGFloat(900 * spotK * (f.cut ? 0.1 : 1))
        }
    }
}
