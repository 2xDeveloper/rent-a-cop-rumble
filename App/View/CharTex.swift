import SceneKit
import UIKit
import simd

// Procedural textures for characters: face decals (expressions x eye styles x gaze), name tags, back text,
// markers, blob shadow. Everything is cached and shared.

enum CharTex {
    private static let lock = NSLock()
    private static var mats: [String: SCNMaterial] = [:]

    private static func render(_ w: Int, _ h: Int, _ draw: (CGContext) -> Void) -> UIImage {
        let f = UIGraphicsImageRendererFormat()
        f.scale = 1
        f.opaque = false
        let r = UIGraphicsImageRenderer(size: CGSize(width: w, height: h), format: f)
        return r.image { ctx in draw(ctx.cgContext) }
    }

    private static func texMat(_ key: String, constant: Bool = false, make: () -> UIImage) -> SCNMaterial {
        lock.lock()
        if let m = mats[key] { lock.unlock(); return m }
        lock.unlock()
        let img = make()
        let m = SCNMaterial()
        m.lightingModel = constant ? .constant : .lambert
        m.diffuse.contents = img
        m.diffuse.mipFilter = .linear
        m.isDoubleSided = false
        m.blendMode = .alpha
        m.writesToDepthBuffer = false
        lock.lock()
        mats[key] = m
        lock.unlock()
        return m
    }

    // MARK: face

    static let faceW = 160, faceH = 144

    /// expr: 0 neutral 1 talk 2 O 3 grin 4 sad 5 angry 6 dazed 7 closed 8 strain 9 yell. eyes: EyeStyle. gaze: 0 center 1 L 2 R 3 up 4 down.
    static func faceMaterial(expr: Int, eyes: Int, gaze: Int, raccoon: Bool) -> SCNMaterial {
        let key = "f\(expr)_\(eyes)_\(gaze)_\(raccoon ? 1 : 0)"
        return texMat(key) { raccoon ? drawRaccoon(expr: expr, gaze: gaze) : drawFace(expr: expr, eyes: eyes, gaze: gaze) }
    }

    private static let ink = UIColor(red: 0.10, green: 0.06, blue: 0.06, alpha: 1)

    private static func drawFace(expr: Int, eyes: Int, gaze: Int) -> UIImage {
        render(faceW, faceH) { g in
            let ex: [CGFloat] = [44.5, 115.5]
            let ey: CGFloat = 58
            var ew: CGFloat = 30, eh: CGFloat = 38
            var pr: CGFloat = 9
            var browY: CGFloat = 31
            var browTilt: CGFloat = 0         // positive: inner end lower (angry)
            var lid: CGFloat = 0              // fraction of the eye covered from the top
            switch eyes {
            case 1: lid = 0.42
            case 2: browTilt = 5; eh = 32
            case 3: ew = 34; eh = 44; pr = 6.5
            default: break
            }
            var mouth = 0                     // 0 smile 1 small open 2 O 3 grin 4 frown 5 flat teeth 6 wavy 7 wide teeth 8 yell
            var closed = false, spiral = false, tears = false
            switch expr {
            case 1: mouth = 1
            case 2: ew = 34; eh = 44; pr = 5.5; browY = 24; mouth = 2
            case 3: eh = 26; browY = 27; mouth = 3
            case 4: browTilt = -6; mouth = 4; tears = true
            case 5: browTilt = 8; eh = 30; lid = max(lid, 0.3); mouth = 5
            case 6: spiral = true; mouth = 6
            case 7: closed = true
            case 8: ew = 33; eh = 44; pr = 5; browY = 23; mouth = 7
            case 9: browTilt = 8; eh = 32; mouth = 8
            default: break
            }
            let gx: [CGFloat] = [0, -6, 6, 0, 0]
            let gy: [CGFloat] = [0, 0, 0, -6, 6]
            let go = min(max(gaze, 0), 4)
            let white = UIColor(white: 0.98, alpha: 1)
            for (i, x) in ex.enumerated() {
                let er = CGRect(x: x - ew / 2, y: ey - eh / 2, width: ew, height: eh)
                if closed || (expr == 3) {
                    g.setStrokeColor(ink.cgColor); g.setLineWidth(4); g.setLineCap(.round)
                    g.move(to: CGPoint(x: x - ew / 2 + 1, y: ey + 3))
                    g.addQuadCurve(to: CGPoint(x: x + ew / 2 - 1, y: ey + 3), control: CGPoint(x: x, y: ey - (closed ? -6 : 14)))
                    g.strokePath()
                } else {
                    g.setFillColor(white.cgColor)
                    g.fillEllipse(in: er)
                    g.saveGState()
                    g.addEllipse(in: er); g.clip()
                    if spiral {
                        g.setStrokeColor(ink.cgColor); g.setLineWidth(2.5)
                        for rr in stride(from: CGFloat(3), through: CGFloat(11), by: 4) {
                            g.strokeEllipse(in: CGRect(x: x - rr, y: ey - rr, width: rr * 2, height: rr * 2))
                        }
                    } else {
                        let px = x + gx[go] * (expr == 2 || expr == 8 ? 0.3 : 1)
                        let py = ey + gy[go] * (expr == 2 || expr == 8 ? 0.3 : 1)
                        g.setFillColor(UIColor(red: 0.12, green: 0.08, blue: 0.07, alpha: 1).cgColor)
                        g.fillEllipse(in: CGRect(x: px - pr, y: py - pr * 1.1, width: pr * 2, height: pr * 2.2))
                        g.setFillColor(UIColor.white.cgColor)
                        g.fillEllipse(in: CGRect(x: px - pr * 0.1, y: py - pr * 0.9, width: pr * 0.7, height: pr * 0.7))
                    }
                    if lid > 0 {
                        g.setFillColor(UIColor(red: 0.45, green: 0.33, blue: 0.28, alpha: 1).cgColor)
                        g.fill(CGRect(x: x - ew, y: ey - eh, width: ew * 2, height: eh / 2 + eh * lid))
                    }
                    g.restoreGState()
                    g.setStrokeColor(ink.cgColor); g.setLineWidth(2.2)
                    g.strokeEllipse(in: er)
                    if lid > 0 {
                        g.setLineWidth(3)
                        g.move(to: CGPoint(x: x - ew / 2, y: ey - eh / 2 + eh * lid))
                        g.addLine(to: CGPoint(x: x + ew / 2, y: ey - eh / 2 + eh * lid))
                        g.strokePath()
                    }
                }
                // brows
                let inner: CGFloat = i == 0 ? 1 : -1       // direction toward the nose
                let by = ey - browY
                g.setStrokeColor(UIColor(red: 0.16, green: 0.10, blue: 0.08, alpha: 0.95).cgColor)
                g.setLineWidth(6.5); g.setLineCap(.round)
                g.move(to: CGPoint(x: x - inner * 16, y: by - browTilt * 0.6 + (browTilt < 0 ? 0 : 0)))
                g.addQuadCurve(to: CGPoint(x: x + inner * 16, y: by + browTilt * 0.7), control: CGPoint(x: x, y: by - 4 + (browTilt > 0 ? 3 : 0)))
                g.strokePath()
                if tears {
                    g.setFillColor(UIColor(red: 0.45, green: 0.75, blue: 1.0, alpha: 0.9).cgColor)
                    g.fillEllipse(in: CGRect(x: x - 3 + inner * -4, y: ey + eh / 2 + 2, width: 6, height: 11))
                }
            }
            // mouth
            let mx: CGFloat = 80, my: CGFloat = 105
            g.setStrokeColor(ink.cgColor); g.setLineCap(.round); g.setLineWidth(3.5)
            let red = UIColor(red: 0.55, green: 0.10, blue: 0.12, alpha: 1)
            switch mouth {
            case 1:
                g.setFillColor(red.cgColor); g.fillEllipse(in: CGRect(x: mx - 11, y: my - 6, width: 22, height: 13))
                g.setFillColor(UIColor(red: 0.9, green: 0.45, blue: 0.5, alpha: 1).cgColor); g.fillEllipse(in: CGRect(x: mx - 6, y: my + 1, width: 12, height: 5))
            case 2:
                g.setFillColor(red.cgColor); g.fillEllipse(in: CGRect(x: mx - 11, y: my - 12, width: 22, height: 30))
                g.setStrokeColor(ink.cgColor); g.setLineWidth(2.5); g.strokeEllipse(in: CGRect(x: mx - 11, y: my - 12, width: 22, height: 30))
            case 3:
                let p = UIBezierPath()
                p.move(to: CGPoint(x: mx - 26, y: my - 8))
                p.addQuadCurve(to: CGPoint(x: mx + 26, y: my - 8), controlPoint: CGPoint(x: mx, y: my + 8))
                p.addQuadCurve(to: CGPoint(x: mx - 26, y: my - 8), controlPoint: CGPoint(x: mx, y: my + 32))
                g.setFillColor(red.cgColor); g.addPath(p.cgPath); g.fillPath()
                g.setFillColor(UIColor.white.cgColor)
                g.fill(CGRect(x: mx - 20, y: my - 6, width: 40, height: 7))
            case 4:
                g.move(to: CGPoint(x: mx - 16, y: my + 8))
                g.addQuadCurve(to: CGPoint(x: mx + 16, y: my + 8), control: CGPoint(x: mx, y: my - 8))
                g.strokePath()
            case 5, 7:
                let w: CGFloat = mouth == 7 ? 54 : 36
                let r = CGRect(x: mx - w / 2, y: my - 7, width: w, height: 16)
                g.setFillColor(UIColor.white.cgColor); g.fill(r)
                g.setLineWidth(2.5); g.stroke(r)
                g.setLineWidth(2)
                var tx = r.minX + 6
                while tx < r.maxX - 3 { g.move(to: CGPoint(x: tx, y: r.minY)); g.addLine(to: CGPoint(x: tx, y: r.maxY)); tx += 7 }
                g.move(to: CGPoint(x: r.minX, y: r.midY)); g.addLine(to: CGPoint(x: r.maxX, y: r.midY))
                g.strokePath()
            case 6:
                g.move(to: CGPoint(x: mx - 18, y: my + 2))
                g.addCurve(to: CGPoint(x: mx + 18, y: my + 2), control1: CGPoint(x: mx - 6, y: my - 8), control2: CGPoint(x: mx + 6, y: my + 12))
                g.strokePath()
            case 8:
                g.setFillColor(red.cgColor); g.fillEllipse(in: CGRect(x: mx - 22, y: my - 10, width: 44, height: 32))
                g.setFillColor(UIColor.white.cgColor); g.fill(CGRect(x: mx - 16, y: my - 8, width: 32, height: 7))
                g.setStrokeColor(ink.cgColor); g.setLineWidth(2.5); g.strokeEllipse(in: CGRect(x: mx - 22, y: my - 10, width: 44, height: 32))
            default:
                g.move(to: CGPoint(x: mx - 17, y: my - 1))
                g.addQuadCurve(to: CGPoint(x: mx + 17, y: my - 1), control: CGPoint(x: mx, y: my + 9))
                g.strokePath()
            }
        }
    }

    private static func drawRaccoon(expr: Int, gaze: Int) -> UIImage {
        render(faceW, faceH) { g in
            g.setFillColor(UIColor(red: 0.12, green: 0.12, blue: 0.14, alpha: 1).cgColor)
            g.fillEllipse(in: CGRect(x: 16, y: 38, width: 56, height: 40))
            g.fillEllipse(in: CGRect(x: 88, y: 38, width: 56, height: 40))
            g.fill(CGRect(x: 60, y: 48, width: 40, height: 18))
            let gx: CGFloat = [0, -3, 3, 0, 0][min(max(gaze, 0), 4)]
            for x in [CGFloat(44.5), CGFloat(115.5)] {
                if expr == 7 {
                    g.setStrokeColor(UIColor.white.cgColor); g.setLineWidth(3)
                    g.move(to: CGPoint(x: x - 9, y: 58)); g.addLine(to: CGPoint(x: x + 9, y: 58)); g.strokePath()
                } else {
                    g.setFillColor(UIColor.white.cgColor)
                    g.fillEllipse(in: CGRect(x: x - 10, y: 49, width: 20, height: 20))
                    g.setFillColor(UIColor.black.cgColor)
                    g.fillEllipse(in: CGRect(x: x - 5 + gx, y: 52, width: 10, height: 14))
                }
            }
            if expr == 2 || expr == 9 || expr == 1 {
                g.setFillColor(UIColor(red: 0.5, green: 0.1, blue: 0.12, alpha: 1).cgColor)
                g.fillEllipse(in: CGRect(x: 68, y: 100, width: 24, height: 20))
            }
        }
    }

    // MARK: back text, name tags, markers

    static func backText(_ text: String) -> SCNMaterial {
        texMat("b_" + text, constant: false) {
            render(256, 64) { g in
                let p = NSMutableParagraphStyle(); p.alignment = .center
                let attrs: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: 40, weight: .black), .foregroundColor: UIColor(white: 0.95, alpha: 1), .kern: 3, .paragraphStyle: p]
                (text as NSString).draw(in: CGRect(x: 0, y: 8, width: 256, height: 52), withAttributes: attrs)
            }
        }
    }

    static func nameTag(name: String, color: UInt32) -> SCNMaterial {
        texMat("n_\(color)_" + name, constant: true) {
            render(320, 80) { g in
                let r = CGRect(x: 4, y: 8, width: 312, height: 64)
                let path = UIBezierPath(roundedRect: r, cornerRadius: 30)
                g.setFillColor(UIColor(white: 0.04, alpha: 0.82).cgColor)
                g.addPath(path.cgPath); g.fillPath()
                g.setStrokeColor(uiColor(color).cgColor); g.setLineWidth(3)
                g.addPath(path.cgPath); g.strokePath()
                // badge icon: a little gold shield with a star
                let bx: CGFloat = 38, by: CGFloat = 40
                let shield = UIBezierPath()
                shield.move(to: CGPoint(x: bx - 15, y: by - 16))
                shield.addLine(to: CGPoint(x: bx + 15, y: by - 16))
                shield.addLine(to: CGPoint(x: bx + 15, y: by + 3))
                shield.addQuadCurve(to: CGPoint(x: bx, y: by + 19), controlPoint: CGPoint(x: bx + 15, y: by + 14))
                shield.addQuadCurve(to: CGPoint(x: bx - 15, y: by + 3), controlPoint: CGPoint(x: bx - 15, y: by + 14))
                shield.close()
                g.setFillColor(UIColor(red: 1, green: 0.8, blue: 0.2, alpha: 1).cgColor)
                g.addPath(shield.cgPath); g.fillPath()
                g.setFillColor(UIColor(red: 0.45, green: 0.3, blue: 0.0, alpha: 1).cgColor)
                g.fillEllipse(in: CGRect(x: bx - 5, y: by - 7, width: 10, height: 10))
                let p = NSMutableParagraphStyle(); p.alignment = .center
                let attrs: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: 38, weight: .heavy), .foregroundColor: uiColor(color), .paragraphStyle: p]
                (name as NSString).draw(in: CGRect(x: 62, y: 17, width: 248, height: 48), withAttributes: attrs)
            }
        }
    }

    /// 0 suspect "!", 1 kid "?", 2 partner chevron (colored).
    static func marker(kind: Int, color: UInt32) -> SCNMaterial {
        texMat("m\(kind)_\(color)", constant: true) {
            render(128, 128) { g in
                let p = NSMutableParagraphStyle(); p.alignment = .center
                if kind == 2 {
                    let t = UIBezierPath()
                    t.move(to: CGPoint(x: 22, y: 34)); t.addLine(to: CGPoint(x: 106, y: 34)); t.addLine(to: CGPoint(x: 64, y: 100)); t.close()
                    g.setFillColor(uiColor(color).cgColor); g.addPath(t.cgPath); g.fillPath()
                    g.setStrokeColor(UIColor(white: 0, alpha: 0.7).cgColor); g.setLineWidth(5); g.setLineJoin(.round)
                    g.addPath(t.cgPath); g.strokePath()
                } else {
                    let fill = kind == 0 ? UIColor(red: 0.95, green: 0.12, blue: 0.14, alpha: 1) : UIColor(red: 0.2, green: 0.5, blue: 1.0, alpha: 1)
                    if kind == 0 {
                        let d = UIBezierPath()
                        d.move(to: CGPoint(x: 64, y: 4)); d.addLine(to: CGPoint(x: 124, y: 64)); d.addLine(to: CGPoint(x: 64, y: 124)); d.addLine(to: CGPoint(x: 4, y: 64)); d.close()
                        g.setFillColor(fill.cgColor); g.addPath(d.cgPath); g.fillPath()
                        g.setStrokeColor(UIColor.white.cgColor); g.setLineWidth(6); g.setLineJoin(.round)
                        g.addPath(d.cgPath); g.strokePath()
                    } else {
                        g.setFillColor(fill.cgColor); g.fillEllipse(in: CGRect(x: 6, y: 6, width: 116, height: 116))
                        g.setStrokeColor(UIColor.white.cgColor); g.setLineWidth(6); g.strokeEllipse(in: CGRect(x: 6, y: 6, width: 116, height: 116))
                    }
                    let attrs: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: 84, weight: .black), .foregroundColor: UIColor.white, .paragraphStyle: p]
                    ((kind == 0 ? "!" : "?") as NSString).draw(in: CGRect(x: 0, y: 14, width: 128, height: 100), withAttributes: attrs)
                }
            }
        }
    }

    /// Soft dark blob under a character (also a red ring variant for suspects).
    static func blob(ring: Bool) -> SCNMaterial {
        texMat(ring ? "ring" : "blob", constant: true) {
            render(128, 128) { g in
                let cs = CGColorSpaceCreateDeviceRGB()
                let col: [CGFloat] = ring ? [1, 0.1, 0.1, 0, 1, 0.1, 0.1, 0.55, 1, 0.1, 0.1, 0] : [0, 0, 0, 0.5, 0, 0, 0, 0.3, 0, 0, 0, 0]
                let locs: [CGFloat] = ring ? [0.55, 0.82, 1.0] : [0, 0.55, 1.0]
                if let grad = CGGradient(colorSpace: cs, colorComponents: col, locations: locs, count: 3) {
                    g.drawRadialGradient(grad, startCenter: CGPoint(x: 64, y: 64), startRadius: 0, endCenter: CGPoint(x: 64, y: 64), endRadius: 63, options: [])
                }
            }
        }
    }
}
