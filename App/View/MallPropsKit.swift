import SceneKit
import UIKit

// Mall props kit: cached primitive geometry, material shortcuts, seeded random, text/screen textures.

struct PKRand {
    var s: UInt32
    init(_ seed: UInt32) { s = seed &* 2654435761 &+ 0x9E3779B9; if s == 0 { s = 1 } }
    mutating func u() -> UInt32 { s ^= s << 13; s ^= s >> 17; s ^= s << 5; return s }
    mutating func f() -> Float { Float(u() & 0xFFFFFF) / Float(0x1000000) }
    mutating func range(_ a: Float, _ b: Float) -> Float { a + (b - a) * f() }
    mutating func i(_ n: Int) -> Int { n <= 1 ? 0 : Int(u() % UInt32(n)) }
    mutating func pick<T>(_ a: [T]) -> T { a[i(a.count)] }
}

enum PK {
    static var low = false
    static var geo: [String: SCNGeometry] = [:]
    static var texCache: [String: SCNMaterial] = [:]
    static let shirt: [UInt32] = [0xD64545, 0x3D7BD9, 0xF2C230, 0x44B070, 0xF4F4F4, 0x232833, 0xE97FB0, 0x8E5BD0, 0xF28A30, 0x6B7A8F]
    static let product: [UInt32] = [0xE53935, 0x1E88E5, 0xFDD835, 0x43A047, 0xFB8C00, 0x8E24AA, 0xF5F5F5, 0x00ACC1, 0xEC407A, 0x37474F]
    static let candy: [UInt32] = [0xFF4D6D, 0xFFD23F, 0x3BCEAC, 0x7B6CF6, 0xFF8C42, 0x5BC0EB, 0xFFFFFF, 0x9BE564]

    static func m(_ hex: UInt32, _ rough: CGFloat = 0.65, _ metal: CGFloat = 0) -> SCNMaterial { MatLib.color(hex, rough: rough, metal: metal) }
    static func g(_ id: MatID) -> SCNMaterial { MatLib.get(id) }
    static func glow(_ hex: UInt32, _ k: CGFloat = 1) -> SCNMaterial { MatLib.emissive(hex, intensity: k) }

    static func key(_ vals: [Float], _ mat: SCNMaterial, _ tag: String) -> String {
        var s = tag
        for v in vals { s += "_\(Int((v * 1000).rounded()))" }
        return s + "_\(ObjectIdentifier(mat).hashValue)"
    }

    // MARK: text / screen textures

    static func textImage(_ text: String, w: Int, h: Int, bg: UInt32, fg: UInt32, border: UInt32? = nil, font: CGFloat = 0) -> UIImage {
        let fmt = UIGraphicsImageRendererFormat()
        fmt.scale = 1
        fmt.opaque = true
        let r = UIGraphicsImageRenderer(size: CGSize(width: w, height: h), format: fmt)
        return r.image { ctx in
            uiColor(bg).setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
            if let b = border {
                uiColor(b).setStroke()
                let lw = CGFloat(max(4, h / 14))
                ctx.cgContext.setLineWidth(lw)
                ctx.cgContext.stroke(CGRect(x: lw / 2, y: lw / 2, width: CGFloat(w) - lw, height: CGFloat(h) - lw))
            }
            let para = NSMutableParagraphStyle()
            para.alignment = .center
            let parts = text.split(separator: "\n")
            let lines = max(1, parts.count)
            var fs = font > 0 ? font : CGFloat(h) / CGFloat(lines) * 0.72
            var attrs: [NSAttributedString.Key: Any] = [:]
            let maxW = CGFloat(w) * 0.92
            while fs > 8 {
                attrs = [.font: UIFont.systemFont(ofSize: fs, weight: .heavy), .foregroundColor: uiColor(fg), .paragraphStyle: para]
                var widest: CGFloat = 0
                for ln in parts { widest = max(widest, (String(ln) as NSString).size(withAttributes: attrs).width) }
                if widest <= maxW { break }
                fs -= 3
            }
            let ns = text as NSString
            let sz = ns.boundingRect(with: CGSize(width: CGFloat(w), height: CGFloat(h)), options: .usesLineFragmentOrigin, attributes: attrs, context: nil)
            ns.draw(in: CGRect(x: 0, y: (CGFloat(h) - sz.height) / 2, width: CGFloat(w), height: sz.height + 4), withAttributes: attrs)
        }
    }

    static func lum(_ hex: UInt32) -> Float {
        (0.299 * Float((hex >> 16) & 255) + 0.587 * Float((hex >> 8) & 255) + 0.114 * Float(hex & 255)) / 255
    }

    /// Glowing sign material with text on a colored background (cached).
    static func sign(_ text: String, bg: UInt32, fg: UInt32? = nil, w: Int = 512, h: Int = 128, border: Bool = false, glow k: CGFloat = 0.85) -> SCNMaterial {
        let f = fg ?? (lum(bg) > 0.6 ? 0x151515 : 0xFFFFFF)
        let key = "sg|\(text)|\(bg)|\(f)|\(w)x\(h)|\(border)|\(k)"
        if let m = texCache[key] { return m }
        let img = textImage(text, w: low ? w / 2 : w, h: low ? h / 2 : h, bg: bg, fg: f, border: border ? f : nil)
        let m = SCNMaterial()
        m.lightingModel = .constant
        m.diffuse.contents = img
        m.emission.contents = img
        m.emission.intensity = k
        texCache[key] = m
        return m
    }

    /// Emissive "screen" with a generated pattern: 0 game (pixel blocks), 1 video (gradient), 2 cctv (gray noise), 3 map/UI, 4 chart
    static func screen(_ kind: Int, _ variant: Int, _ tint: UInt32) -> SCNMaterial {
        let key = "sc|\(kind)|\(variant)|\(tint)"
        if let m = texCache[key] { return m }
        var rnd = PKRand(UInt32(kind * 977 + variant * 131) &+ tint)
        let w = 96, h = 96
        let fmt = UIGraphicsImageRendererFormat()
        fmt.scale = 1
        fmt.opaque = true
        let img = UIGraphicsImageRenderer(size: CGSize(width: w, height: h), format: fmt).image { ctx in
            let c = ctx.cgContext
            switch kind {
            case 0:
                uiColor(0x080818).setFill(); c.fill(CGRect(x: 0, y: 0, width: w, height: h))
                for _ in 0..<26 {
                    uiColor(rnd.pick(PK.candy)).setFill()
                    c.fill(CGRect(x: Int(rnd.f() * 84), y: Int(rnd.f() * 84), width: 6 + rnd.i(8), height: 6 + rnd.i(6)))
                }
                uiColor(tint).setFill(); c.fill(CGRect(x: 0, y: h - 10, width: w, height: 10))
            case 1:
                let cols = [uiColor(tint).cgColor, uiColor(rnd.pick(PK.product)).cgColor]
                if let gr = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: cols as CFArray, locations: [0, 1]) {
                    c.drawLinearGradient(gr, start: .zero, end: CGPoint(x: w, y: h), options: [])
                }
                uiColor(0xFFFFFF, alpha: 0.85).setFill()
                c.fillEllipse(in: CGRect(x: 20 + rnd.i(30), y: 20 + rnd.i(30), width: 28, height: 28))
            case 2:
                uiColor(0x203024).setFill(); c.fill(CGRect(x: 0, y: 0, width: w, height: h))
                for _ in 0..<40 {
                    let v = CGFloat(0.15 + rnd.f() * 0.5)
                    UIColor(red: v * 0.7, green: v, blue: v * 0.7, alpha: 1).setFill()
                    c.fill(CGRect(x: Int(rnd.f() * 90), y: Int(rnd.f() * 90), width: 8 + rnd.i(30), height: 6 + rnd.i(20)))
                }
                uiColor(0xE53935).setFill(); c.fillEllipse(in: CGRect(x: 6, y: 6, width: 7, height: 7))
            case 3:
                uiColor(0x0F2A4A).setFill(); c.fill(CGRect(x: 0, y: 0, width: w, height: h))
                for _ in 0..<12 {
                    uiColor(rnd.pick(PK.candy)).setFill()
                    c.fill(CGRect(x: Int(rnd.f() * 70), y: Int(rnd.f() * 78), width: 14 + rnd.i(18), height: 10 + rnd.i(10)))
                }
            default:
                uiColor(0x101820).setFill(); c.fill(CGRect(x: 0, y: 0, width: w, height: h))
                for i in 0..<8 {
                    uiColor(i % 2 == 0 ? 0x3DDC84 : 0xFF5252).setFill()
                    let bh = 10 + rnd.i(60)
                    c.fill(CGRect(x: 6 + i * 11, y: h - 6 - bh, width: 8, height: bh))
                }
            }
        }
        let m = SCNMaterial()
        m.lightingModel = .constant
        m.diffuse.contents = img
        m.emission.contents = img
        m.emission.intensity = 0.8
        texCache[key] = m
        return m
    }

    /// Candy-stripe texture for canopies / awnings.
    static func stripes(_ a: UInt32, _ b: UInt32, n: Int = 12) -> SCNMaterial {
        let key = "st|\(a)|\(b)|\(n)"
        if let m = texCache[key] { return m }
        let fmt = UIGraphicsImageRendererFormat()
        fmt.scale = 1
        fmt.opaque = true
        let w = 192, h = 16
        let img = UIGraphicsImageRenderer(size: CGSize(width: w, height: h), format: fmt).image { ctx in
            let sw = CGFloat(w) / CGFloat(n)
            for i in 0..<n {
                uiColor(i % 2 == 0 ? a : b).setFill()
                ctx.cgContext.fill(CGRect(x: CGFloat(i) * sw, y: 0, width: sw + 1, height: CGFloat(h)))
            }
        }
        let m = SCNMaterial()
        m.lightingModel = .physicallyBased
        m.diffuse.contents = img
        m.roughness.contents = 0.7
        m.isDoubleSided = true
        texCache[key] = m
        return m
    }
}

// MARK: - primitive helpers (y = bottom of the shape unless noted; models face local -z)

private func cg(_ v: Float) -> CGFloat { CGFloat(v) }

extension SCNNode {
    @discardableResult
    func pkBox(_ w: Float, _ h: Float, _ d: Float, _ mat: SCNMaterial, _ x: Float, _ y: Float, _ z: Float,
               ry: Float = 0, rx: Float = 0, rz: Float = 0, r: Float = 0) -> SCNNode {
        let k = PK.key([w, h, d, r], mat, "b")
        let geo: SCNGeometry
        if let c = PK.geo[k] { geo = c } else {
            let b = SCNBox(width: cg(w), height: cg(h), length: cg(d), chamferRadius: 0)
            _ = r
            b.firstMaterial = mat
            PK.geo[k] = b
            geo = b
        }
        let n = SCNNode(geometry: geo)
        n.simdPosition = V3(x, y + h / 2, z)
        if ry != 0 || rx != 0 || rz != 0 { n.eulerAngles = SCNVector3(rx, ry, rz) }
        addChildNode(n)
        return n
    }

    @discardableResult
    func pkCyl(_ rad: Float, _ h: Float, _ mat: SCNMaterial, _ x: Float, _ y: Float, _ z: Float,
               rx: Float = 0, ry: Float = 0, rz: Float = 0, seg: Int = 0) -> SCNNode {
        let sg = seg > 0 ? seg : (PK.low ? 8 : 14)
        let k = PK.key([rad, h, Float(sg)], mat, "c")
        let geo: SCNGeometry
        if let c = PK.geo[k] { geo = c } else {
            let c = SCNCylinder(radius: cg(rad), height: cg(h))
            c.radialSegmentCount = sg
            c.firstMaterial = mat
            PK.geo[k] = c
            geo = c
        }
        let n = SCNNode(geometry: geo)
        n.simdPosition = V3(x, y + h / 2, z)
        if rx != 0 || ry != 0 || rz != 0 { n.eulerAngles = SCNVector3(rx, ry, rz) }
        addChildNode(n)
        return n
    }

    /// Sphere / ellipsoid; y = center.
    @discardableResult
    func pkSph(_ rad: Float, _ mat: SCNMaterial, _ x: Float, _ y: Float, _ z: Float,
               sx: Float = 1, sy: Float = 1, sz: Float = 1, seg: Int = 0) -> SCNNode {
        let sg = seg > 0 ? seg : (PK.low ? 6 : 10)
        let k = PK.key([rad, Float(sg)], mat, "s")
        let geo: SCNGeometry
        if let c = PK.geo[k] { geo = c } else {
            let s = SCNSphere(radius: cg(rad))
            s.segmentCount = sg
            s.firstMaterial = mat
            PK.geo[k] = s
            geo = s
        }
        let n = SCNNode(geometry: geo)
        n.simdPosition = V3(x, y, z)
        if sx != 1 || sy != 1 || sz != 1 { n.scale = SCNVector3(sx, sy, sz) }
        addChildNode(n)
        return n
    }

    @discardableResult
    func pkCone(_ rTop: Float, _ rBot: Float, _ h: Float, _ mat: SCNMaterial, _ x: Float, _ y: Float, _ z: Float, seg: Int = 0) -> SCNNode {
        let sg = seg > 0 ? seg : (PK.low ? 8 : 16)
        let k = PK.key([rTop, rBot, h, Float(sg)], mat, "n")
        let geo: SCNGeometry
        if let c = PK.geo[k] { geo = c } else {
            let c = SCNCone(topRadius: cg(rTop), bottomRadius: cg(rBot), height: cg(h))
            c.radialSegmentCount = sg
            c.firstMaterial = mat
            PK.geo[k] = c
            geo = c
        }
        let n = SCNNode(geometry: geo)
        n.simdPosition = V3(x, y + h / 2, z)
        addChildNode(n)
        return n
    }

    @discardableResult
    func pkTorus(_ ring: Float, _ pipe: Float, _ mat: SCNMaterial, _ x: Float, _ y: Float, _ z: Float, rx: Float = 0, rz: Float = 0) -> SCNNode {
        let k = PK.key([ring, pipe], mat, "t")
        let geo: SCNGeometry
        if let c = PK.geo[k] { geo = c } else {
            let t = SCNTorus(ringRadius: cg(ring), pipeRadius: cg(pipe))
            t.ringSegmentCount = PK.low ? 8 : 16
            t.pipeSegmentCount = PK.low ? 4 : 6
            t.firstMaterial = mat
            PK.geo[k] = t
            geo = t
        }
        let n = SCNNode(geometry: geo)
        n.simdPosition = V3(x, y, z)
        if rx != 0 || rz != 0 { n.eulerAngles = SCNVector3(rx, 0, rz) }
        addChildNode(n)
        return n
    }

    /// Vertical plane that faces local -z (the front of models); y = center. ry rotates it further.
    @discardableResult
    func pkPlane(_ w: Float, _ h: Float, _ mat: SCNMaterial, _ x: Float, _ y: Float, _ z: Float, ry: Float = 0, rx: Float = 0) -> SCNNode {
        let k = PK.key([w, h], mat, "p")
        let geo: SCNGeometry
        if let c = PK.geo[k] { geo = c } else {
            let p = SCNPlane(width: cg(w), height: cg(h))
            p.firstMaterial = mat
            PK.geo[k] = p
            geo = p
        }
        let n = SCNNode(geometry: geo)
        n.simdPosition = V3(x, y, z)
        n.eulerAngles = SCNVector3(rx, ry + Float.pi, 0)   // SCNPlane faces +z; +pi makes it face -z
        addChildNode(n)
        return n
    }

    /// Flat horizontal plane facing up (rug / mat) at height y.
    @discardableResult
    func pkFloorPlane(_ w: Float, _ d: Float, _ mat: SCNMaterial, _ x: Float, _ y: Float, _ z: Float) -> SCNNode {
        let k = PK.key([w, d], mat, "f")
        let geo: SCNGeometry
        if let c = PK.geo[k] { geo = c } else {
            let p = SCNPlane(width: cg(w), height: cg(d))
            p.firstMaterial = mat
            PK.geo[k] = p
            geo = p
        }
        let n = SCNNode(geometry: geo)
        n.simdPosition = V3(x, y, z)
        n.eulerAngles = SCNVector3(-Float.pi / 2, 0, 0)
        addChildNode(n)
        return n
    }

    /// Bakes every geometry node below this one (any nesting) into a few merged meshes (see PKMerge).
    func pkFlattened() -> SCNNode { PKMerge.flatten(self) }

    @discardableResult
    func pkGroup(_ x: Float, _ y: Float, _ z: Float, ry: Float = 0) -> SCNNode {
        let n = SCNNode()
        n.simdPosition = V3(x, y, z)
        n.eulerAngles.y = ry
        addChildNode(n)
        return n
    }
}

extension PK {
    static func shade(_ hex: UInt32, _ k: Float) -> UInt32 {
        func ch(_ s: UInt32) -> UInt32 { UInt32(min(255, max(0, Float((hex >> s) & 255) * k))) }
        return (ch(16) << 16) | (ch(8) << 8) | ch(0)
    }
}
