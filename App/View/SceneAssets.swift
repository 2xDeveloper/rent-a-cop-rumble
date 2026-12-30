import SceneKit
import UIKit

// Procedural images (sprites, decals, labels) and tiny geometry helpers used by the scene/FX/vehicle code.
// Everything is drawn once with CoreGraphics and cached (no bundle resources needed).

enum SceneTex {
    private static var cache: [String: UIImage] = [:]
    private static let lock = NSLock()

    static func cached(_ key: String) -> UIImage? {
        lock.lock(); defer { lock.unlock() }
        return cache[key]
    }
    static func store(_ key: String, _ img: UIImage) {
        lock.lock(); defer { lock.unlock() }
        if cache.count > 400 { cache.removeAll() }
        cache[key] = img
    }

    static func make(_ key: String, _ w: Int, _ h: Int, _ draw: (CGContext, CGFloat, CGFloat) -> Void) -> UIImage {
        if let i = cached(key) { return i }
        let fmt = UIGraphicsImageRendererFormat.default()
        fmt.scale = 1
        fmt.opaque = false
        let img = UIGraphicsImageRenderer(size: CGSize(width: w, height: h), format: fmt).image { c in
            draw(c.cgContext, CGFloat(w), CGFloat(h))
        }
        store(key, img)
        return img
    }

    static func radial(_ ctx: CGContext, _ c: CGPoint, _ r: CGFloat, _ stops: [(CGFloat, UIColor)]) {
        let cs = CGColorSpaceCreateDeviceRGB()
        let cols = stops.map { $0.1.cgColor } as CFArray
        let locs = stops.map { $0.0 }
        guard let g = CGGradient(colorsSpace: cs, colors: cols, locations: locs) else { return }
        ctx.drawRadialGradient(g, startCenter: c, startRadius: 0, endCenter: c, endRadius: r, options: [])
    }

    private static func f(_ r: inout RNG, _ a: Float, _ b: Float) -> CGFloat { CGFloat(r.range(a, b)) }

    // MARK: sprites

    static var glow: UIImage {
        make("glow", 64, 64) { c, w, h in
            radial(c, CGPoint(x: w / 2, y: h / 2), w / 2, [(0, UIColor(white: 1, alpha: 1)), (0.3, UIColor(white: 1, alpha: 0.55)), (1, UIColor(white: 1, alpha: 0))])
        }
    }
    static var puff: UIImage {
        make("puff", 64, 64) { c, w, h in
            radial(c, CGPoint(x: w / 2, y: h / 2), w / 2, [(0, UIColor(white: 1, alpha: 0.9)), (0.55, UIColor(white: 1, alpha: 0.5)), (1, UIColor(white: 1, alpha: 0))])
        }
    }
    static var shard: UIImage {
        make("shard", 32, 32) { c, w, h in
            c.setFillColor(UIColor(red: 0.85, green: 0.95, blue: 1, alpha: 0.95).cgColor)
            c.move(to: CGPoint(x: w * 0.1, y: h * 0.9)); c.addLine(to: CGPoint(x: w * 0.55, y: h * 0.05)); c.addLine(to: CGPoint(x: w * 0.9, y: h * 0.75)); c.closePath()
            c.fillPath()
            c.setStrokeColor(UIColor.white.cgColor); c.setLineWidth(2)
            c.move(to: CGPoint(x: w * 0.1, y: h * 0.9)); c.addLine(to: CGPoint(x: w * 0.55, y: h * 0.05)); c.strokePath()
        }
    }
    /// Comic hit starburst (yellow with a white core and a dark outline).
    static var burst: UIImage {
        make("burst", 128, 128) { c, w, h in
            var r = RNG(seed: 77)
            func star(_ outer: CGFloat, _ inner: CGFloat, _ jitter: Bool) -> CGPath {
                let p = CGMutablePath()
                let n = 12
                for i in 0..<(n * 2) {
                    let a = CGFloat(i) * .pi / CGFloat(n) - .pi / 2
                    var rad = i % 2 == 0 ? outer : inner
                    if jitter && i % 2 == 0 { rad *= CGFloat(0.85 + 0.3 * r.float()) }
                    let pt = CGPoint(x: w / 2 + cos(a) * rad, y: h / 2 + sin(a) * rad)
                    if i == 0 { p.move(to: pt) } else { p.addLine(to: pt) }
                }
                p.closeSubpath()
                return p
            }
            let outer = star(w * 0.47, w * 0.27, true)
            c.addPath(outer); c.setFillColor(UIColor(red: 1, green: 0.8, blue: 0.1, alpha: 1).cgColor); c.fillPath()
            c.addPath(outer); c.setStrokeColor(UIColor(red: 0.2, green: 0.07, blue: 0, alpha: 1).cgColor); c.setLineWidth(5); c.setLineJoin(.round); c.strokePath()
            let core = star(w * 0.28, w * 0.17, false)
            c.addPath(core); c.setFillColor(UIColor(white: 1, alpha: 0.95).cgColor); c.fillPath()
        }
    }
    static var ring: UIImage {
        make("ring", 128, 128) { c, w, h in
            radial(c, CGPoint(x: w / 2, y: h / 2), w / 2, [(0, UIColor(white: 1, alpha: 0)), (0.6, UIColor(white: 1, alpha: 0)), (0.84, UIColor(white: 1, alpha: 0.9)), (1, UIColor(white: 1, alpha: 0))])
        }
    }
    static var star5: UIImage {
        make("star5", 64, 64) { c, w, h in
            let p = CGMutablePath()
            for i in 0..<10 {
                let a = CGFloat(i) * .pi / 5 - .pi / 2
                let rad = i % 2 == 0 ? w * 0.46 : w * 0.2
                let pt = CGPoint(x: w / 2 + cos(a) * rad, y: h / 2 + sin(a) * rad)
                if i == 0 { p.move(to: pt) } else { p.addLine(to: pt) }
            }
            p.closeSubpath()
            c.addPath(p); c.setFillColor(UIColor(red: 1, green: 0.88, blue: 0.2, alpha: 1).cgColor); c.fillPath()
            c.addPath(p); c.setStrokeColor(UIColor(red: 1, green: 0.98, blue: 0.7, alpha: 1).cgColor); c.setLineWidth(3); c.setLineJoin(.round); c.strokePath()
        }
    }
    /// Flow chevron for the GPS path (plane +y = direction of travel).
    static var chevron: UIImage {
        make("chevron", 128, 128) { c, w, h in
            let pts: [(CGFloat, CGFloat)] = [(0.5, 0.1), (0.95, 0.56), (0.95, 0.8), (0.5, 0.34), (0.05, 0.8), (0.05, 0.56)]
            let p = CGMutablePath()
            for (i, q) in pts.enumerated() {
                let pt = CGPoint(x: q.0 * w, y: q.1 * h)
                if i == 0 { p.move(to: pt) } else { p.addLine(to: pt) }
            }
            p.closeSubpath()
            c.setShadow(offset: .zero, blur: 14, color: UIColor.white.cgColor)
            c.addPath(p); c.setFillColor(UIColor.white.cgColor); c.fillPath()
            c.addPath(p); c.fillPath()
        }
    }
    /// Vertical beam fade: opaque at the bottom of the image, clear at the top.
    static var beam: UIImage {
        make("beam", 8, 128) { c, w, h in
            let cs = CGColorSpaceCreateDeviceRGB()
            let cols = [UIColor(white: 1, alpha: 0).cgColor, UIColor(white: 1, alpha: 0.35).cgColor, UIColor(white: 1, alpha: 0.9).cgColor] as CFArray
            if let g = CGGradient(colorsSpace: cs, colors: cols, locations: [0, 0.5, 1]) {
                c.drawLinearGradient(g, start: .zero, end: CGPoint(x: 0, y: h), options: [])
            }
        }
    }

    // MARK: labels

    /// Outlined cartoon text for floating popups (cached by text + color).
    static func label(_ text: String, fill: UInt32) -> UIImage {
        let key = "lbl|\(fill)|\(text)"
        if let i = cached(key) { return i }
        let font = UIFont.systemFont(ofSize: 56, weight: .black)
        let rounded = font.fontDescriptor.withDesign(.rounded).map { UIFont(descriptor: $0, size: 56) } ?? font
        let fillAttrs: [NSAttributedString.Key: Any] = [.font: rounded, .foregroundColor: uiColor(fill)]
        let strokeAttrs: [NSAttributedString.Key: Any] = [.font: rounded, .foregroundColor: UIColor(red: 0.07, green: 0.05, blue: 0.1, alpha: 1), .strokeColor: UIColor(red: 0.07, green: 0.05, blue: 0.1, alpha: 1), .strokeWidth: 16]
        let ns = text as NSString
        let sz = ns.size(withAttributes: fillAttrs)
        let pad: CGFloat = 14
        let size = CGSize(width: ceil(sz.width) + pad * 2, height: ceil(sz.height) + pad * 2)
        let fmt = UIGraphicsImageRendererFormat.default()
        fmt.scale = 1
        fmt.opaque = false
        let img = UIGraphicsImageRenderer(size: size, format: fmt).image { _ in
            ns.draw(at: CGPoint(x: pad, y: pad), withAttributes: strokeAttrs)
            ns.draw(at: CGPoint(x: pad, y: pad), withAttributes: fillAttrs)
        }
        store(key, img)
        return img
    }

    static func text(_ key: String, _ w: Int, _ h: Int, bg: UInt32, fg: UInt32, border: UInt32?, _ s: String, size: CGFloat) -> UIImage {
        make(key, w, h) { c, W, H in
            c.setFillColor(uiColor(bg).cgColor); c.fill(CGRect(x: 0, y: 0, width: W, height: H))
            if let b = border {
                c.setStrokeColor(uiColor(b).cgColor); c.setLineWidth(H * 0.1)
                c.stroke(CGRect(x: H * 0.05, y: H * 0.05, width: W - H * 0.1, height: H * 0.9))
            }
            let font = UIFont.systemFont(ofSize: size, weight: .black)
            let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: uiColor(fg)]
            let ns = s as NSString
            let sz = ns.size(withAttributes: attrs)
            ns.draw(at: CGPoint(x: (W - sz.width) / 2, y: (H - sz.height) / 2), withAttributes: attrs)
        }
    }

    // MARK: decals

    static let tagPalette: [UInt32] = [0xFF2D8A, 0x2DE1FF, 0xB6FF2D, 0xFFB62D, 0xA855FF, 0xFF4A2D, 0xF2F2F2, 0x2DFF9A]
    static let graffitiVariants = 8

    static func graffiti(_ v: Int) -> UIImage {
        let vv = ((v % graffitiVariants) + graffitiVariants) % graffitiVariants
        return make("gf\(vv)", 256, 192) { c, w, h in
            var r = RNG(seed: UInt64(vv * 7919 + 13))
            let main = uiColor(tagPalette[vv % tagPalette.count])
            let edge = uiColor(tagPalette[(vv + 3) % tagPalette.count])
            c.setLineCap(.round); c.setLineJoin(.round)
            let path = CGMutablePath()
            let n = 4 + r.int(3)
            var px = w * 0.12, py = h * 0.5 + f(&r, -20, 20)
            path.move(to: CGPoint(x: px, y: py))
            for i in 0..<n {
                let nx = w * 0.12 + w * 0.76 * CGFloat(i + 1) / CGFloat(n)
                let ny = h * (0.3 + 0.4 * CGFloat(r.float()))
                let c1 = CGPoint(x: px + (nx - px) * 0.3, y: py + f(&r, -60, 60))
                let c2 = CGPoint(x: px + (nx - px) * 0.7, y: ny + f(&r, -60, 60))
                path.addCurve(to: CGPoint(x: nx, y: ny), control1: c1, control2: c2)
                px = nx; py = ny
            }
            c.addPath(path); c.setStrokeColor(UIColor.black.withAlphaComponent(0.9).cgColor); c.setLineWidth(30); c.strokePath()
            c.addPath(path); c.setStrokeColor(edge.cgColor); c.setLineWidth(23); c.strokePath()
            c.saveGState()
            c.setShadow(offset: .zero, blur: 7, color: main.cgColor)
            c.addPath(path); c.setStrokeColor(main.cgColor); c.setLineWidth(13); c.strokePath()
            c.restoreGState()
            c.addPath(path); c.setStrokeColor(UIColor(white: 1, alpha: 0.55).cgColor); c.setLineWidth(3); c.strokePath()
            // underline swoosh + crown / star
            let u = CGMutablePath()
            u.move(to: CGPoint(x: w * 0.1, y: h * 0.86)); u.addQuadCurve(to: CGPoint(x: w * 0.9, y: h * 0.82), control: CGPoint(x: w * 0.5, y: h * 0.96))
            c.addPath(u); c.setStrokeColor(edge.cgColor); c.setLineWidth(7); c.strokePath()
            let cx = w * (0.25 + 0.5 * CGFloat(r.float())), cy = h * 0.14
            c.setFillColor(main.cgColor)
            c.move(to: CGPoint(x: cx - 22, y: cy + 14)); c.addLine(to: CGPoint(x: cx - 20, y: cy - 10)); c.addLine(to: CGPoint(x: cx - 8, y: cy + 3))
            c.addLine(to: CGPoint(x: cx, y: cy - 14)); c.addLine(to: CGPoint(x: cx + 8, y: cy + 3)); c.addLine(to: CGPoint(x: cx + 20, y: cy - 10)); c.addLine(to: CGPoint(x: cx + 22, y: cy + 14)); c.closePath()
            c.fillPath()
            // drips
            c.setStrokeColor(main.cgColor)
            for _ in 0..<(3 + r.int(3)) {
                let x = w * (0.15 + 0.7 * CGFloat(r.float())), y0 = h * 0.58, len = f(&r, 14, 52)
                c.setLineWidth(4)
                c.move(to: CGPoint(x: x, y: y0)); c.addLine(to: CGPoint(x: x, y: y0 + len)); c.strokePath()
                c.setFillColor(main.cgColor)
                c.fillEllipse(in: CGRect(x: x - 4, y: y0 + len - 3, width: 8, height: 10))
            }
        }
    }

    static let spillColors: [UInt32] = [0xBFE3F2, 0x6B3E1E, 0xF4F4F0, 0xF2A21E]
    static func spill(_ v: Int) -> UIImage {
        let vv = ((v % 4) + 4) % 4
        return make("spill\(vv)", 256, 256) { c, w, h in
            var r = RNG(seed: UInt64(vv * 4421 + 5))
            let n = 14
            var pts: [CGPoint] = []
            for i in 0..<n {
                let a = CGFloat(i) / CGFloat(n) * 2 * .pi
                let rad = w * 0.5 * (0.62 + 0.36 * CGFloat(r.float()))
                pts.append(CGPoint(x: w / 2 + cos(a) * rad, y: h / 2 + sin(a) * rad))
            }
            let p = CGMutablePath()
            for i in 0..<n {
                let a = pts[i], b = pts[(i + 1) % n]
                let mid = CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2)
                if i == 0 { p.move(to: mid) } else { p.addQuadCurve(to: mid, control: a) }
            }
            p.addQuadCurve(to: CGPoint(x: (pts[0].x + pts[n - 1].x) / 2, y: (pts[0].y + pts[n - 1].y) / 2), control: pts[n - 1])
            p.closeSubpath()
            let base = uiColor(spillColors[vv])
            c.addPath(p); c.setFillColor(base.withAlphaComponent(vv == 0 ? 0.55 : 0.82).cgColor); c.fillPath()
            c.addPath(p); c.setStrokeColor(UIColor(white: 1, alpha: 0.5).cgColor); c.setLineWidth(3); c.strokePath()
            c.setStrokeColor(UIColor(white: 1, alpha: 0.7).cgColor); c.setLineWidth(6); c.setLineCap(.round)
            c.addArc(center: CGPoint(x: w * 0.5, y: h * 0.5), radius: w * 0.26, startAngle: -2.6, endAngle: -1.6, clockwise: false); c.strokePath()
        }
    }

    static func glassShards(_ v: Int) -> UIImage {
        let vv = ((v % 3) + 3) % 3
        return make("glass\(vv)", 256, 256) { c, w, h in
            var r = RNG(seed: UInt64(vv * 313 + 9))
            for _ in 0..<34 {
                let a = f(&r, 0, 6.28), d = w * 0.44 * CGFloat(sqrt(r.float()))
                let cx = w / 2 + cos(a) * d, cy = h / 2 + sin(a) * d
                let s = f(&r, 7, 26), rot = f(&r, 0, 6.28)
                c.saveGState()
                c.translateBy(x: cx, y: cy); c.rotate(by: rot)
                c.move(to: CGPoint(x: -s * 0.5, y: s * 0.4)); c.addLine(to: CGPoint(x: s * 0.1, y: -s * 0.6)); c.addLine(to: CGPoint(x: s * 0.6, y: s * 0.3)); c.closePath()
                c.setFillColor(UIColor(red: 0.8, green: 0.93, blue: 1, alpha: 0.55).cgColor); c.fillPath()
                c.move(to: CGPoint(x: -s * 0.5, y: s * 0.4)); c.addLine(to: CGPoint(x: s * 0.1, y: -s * 0.6)); c.addLine(to: CGPoint(x: s * 0.6, y: s * 0.3)); c.closePath()
                c.setStrokeColor(UIColor(white: 1, alpha: 0.95).cgColor); c.setLineWidth(1.5); c.strokePath()
                c.restoreGState()
            }
        }
    }

    static func trash(_ v: Int) -> UIImage {
        let vv = ((v % 3) + 3) % 3
        return make("trash\(vv)", 256, 256) { c, w, h in
            var r = RNG(seed: UInt64(vv * 977 + 3))
            let cols: [UInt32] = [0xF2F0E6, 0xD83A3A, 0xF2C230, 0x9AA0A6, 0xE8E0C8, 0x3A7AD8]
            for i in 0..<14 {
                let a = f(&r, 0, 6.28), d = w * 0.4 * CGFloat(sqrt(r.float()))
                c.saveGState()
                c.translateBy(x: w / 2 + cos(a) * d, y: h / 2 + sin(a) * d); c.rotate(by: f(&r, 0, 6.28))
                let col = uiColor(cols[r.int(cols.count)])
                c.setFillColor(col.cgColor)
                switch i % 4 {
                case 0: c.fill(CGRect(x: -14, y: -9, width: 28, height: 18))
                case 1:
                    c.move(to: CGPoint(x: -9, y: -12)); c.addLine(to: CGPoint(x: 9, y: -12)); c.addLine(to: CGPoint(x: 6, y: 12)); c.addLine(to: CGPoint(x: -6, y: 12)); c.closePath(); c.fillPath()
                    c.setFillColor(UIColor.white.cgColor); c.fill(CGRect(x: -8, y: -3, width: 16, height: 5))
                case 2: c.fillEllipse(in: CGRect(x: -9, y: -9, width: 18, height: 18)); c.setStrokeColor(UIColor(white: 0, alpha: 0.35).cgColor); c.setLineWidth(1.5); c.strokeEllipse(in: CGRect(x: -9, y: -9, width: 18, height: 18))
                default: c.fill(CGRect(x: -7, y: -12, width: 14, height: 24))
                }
                c.restoreGState()
            }
        }
    }

    static func scorch(_ v: Int) -> UIImage {
        make("scorch\(v % 2)", 128, 128) { c, w, h in
            radial(c, CGPoint(x: w / 2, y: h / 2), w / 2, [(0, UIColor(red: 0.02, green: 0.02, blue: 0.02, alpha: 0.9)), (0.45, UIColor(red: 0.06, green: 0.05, blue: 0.04, alpha: 0.65)), (1, UIColor(white: 0, alpha: 0))])
        }
    }

    // MARK: small props art

    static var wetSignArt: UIImage {
        make("wetsign", 128, 160) { c, w, h in
            c.setFillColor(uiColor(0xF2C230).cgColor); c.fill(CGRect(x: 0, y: 0, width: w, height: h))
            c.setStrokeColor(UIColor.black.cgColor); c.setFillColor(UIColor.black.cgColor); c.setLineWidth(9); c.setLineCap(.round)
            c.fillEllipse(in: CGRect(x: 40, y: 22, width: 22, height: 22))
            c.move(to: CGPoint(x: 52, y: 48)); c.addLine(to: CGPoint(x: 70, y: 84)); c.strokePath()
            c.move(to: CGPoint(x: 60, y: 60)); c.addLine(to: CGPoint(x: 92, y: 52)); c.strokePath()
            c.move(to: CGPoint(x: 70, y: 84)); c.addLine(to: CGPoint(x: 52, y: 112)); c.strokePath()
            c.move(to: CGPoint(x: 70, y: 84)); c.addLine(to: CGPoint(x: 94, y: 100)); c.strokePath()
            c.setLineWidth(6)
            c.move(to: CGPoint(x: 20, y: 132)); c.addQuadCurve(to: CGPoint(x: 108, y: 132), control: CGPoint(x: 64, y: 118)); c.strokePath()
        }
    }
    static var dollar: UIImage {
        make("dollar", 64, 64) { c, w, h in
            c.setFillColor(uiColor(0x2E9E4E).cgColor); c.fillEllipse(in: CGRect(x: 4, y: 4, width: w - 8, height: h - 8))
            let attrs: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: 44, weight: .black), .foregroundColor: UIColor.white]
            let s = "$" as NSString
            let sz = s.size(withAttributes: attrs)
            s.draw(at: CGPoint(x: (w - sz.width) / 2, y: (h - sz.height) / 2), withAttributes: attrs)
        }
    }
    static var securityFlag: UIImage { text("secflag", 192, 96, bg: 0x1D2A44, fg: 0xF2C230, border: 0xF2C230, "SECURITY", size: 28) }
    static var cartSide: UIImage { text("cartside", 256, 56, bg: 0xF4F4F0, fg: 0x1D2A44, border: nil, "RENT-A-COP SECURITY", size: 27) }
}

/// Tiny geometry helpers (nodes with a material; used by vehicles and props).
enum SceneGeo {
    @discardableResult
    static func box(_ parent: SCNNode, _ w: Float, _ h: Float, _ l: Float, _ m: SCNMaterial, _ p: V3 = .zero, chamfer: Float = 0) -> SCNNode {
        let g = SCNBox(width: CGFloat(w), height: CGFloat(h), length: CGFloat(l), chamferRadius: CGFloat(chamfer))
        g.firstMaterial = m
        let n = SCNNode(geometry: g)
        n.simdPosition = p
        parent.addChildNode(n)
        return n
    }
    @discardableResult
    static func cyl(_ parent: SCNNode, _ r: Float, _ h: Float, _ m: SCNMaterial, _ p: V3 = .zero) -> SCNNode {
        let g = SCNCylinder(radius: CGFloat(r), height: CGFloat(h))
        g.radialSegmentCount = 14
        g.firstMaterial = m
        let n = SCNNode(geometry: g)
        n.simdPosition = p
        parent.addChildNode(n)
        return n
    }
    @discardableResult
    static func sphere(_ parent: SCNNode, _ r: Float, _ m: SCNMaterial, _ p: V3 = .zero) -> SCNNode {
        let g = SCNSphere(radius: CGFloat(r))
        g.segmentCount = 14
        g.firstMaterial = m
        let n = SCNNode(geometry: g)
        n.simdPosition = p
        parent.addChildNode(n)
        return n
    }
    @discardableResult
    static func torus(_ parent: SCNNode, _ ring: Float, _ pipe: Float, _ m: SCNMaterial, _ p: V3 = .zero) -> SCNNode {
        let g = SCNTorus(ringRadius: CGFloat(ring), pipeRadius: CGFloat(pipe))
        g.ringSegmentCount = 20
        g.pipeSegmentCount = 8
        g.firstMaterial = m
        let n = SCNNode(geometry: g)
        n.simdPosition = p
        parent.addChildNode(n)
        return n
    }
    @discardableResult
    static func plane(_ parent: SCNNode, _ w: Float, _ h: Float, _ m: SCNMaterial, _ p: V3 = .zero) -> SCNNode {
        let g = SCNPlane(width: CGFloat(w), height: CGFloat(h))
        g.firstMaterial = m
        let n = SCNNode(geometry: g)
        n.simdPosition = p
        parent.addChildNode(n)
        return n
    }
    /// An unlit textured material (labels, signs, sprites).
    static func textured(_ img: UIImage, double: Bool = true) -> SCNMaterial {
        let m = SCNMaterial()
        m.lightingModel = .constant
        m.diffuse.contents = img
        m.isDoubleSided = double
        return m
    }
}
