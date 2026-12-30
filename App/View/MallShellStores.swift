import SceneKit
import UIKit
import simd

// Shell: storefronts (glass windows, door posts, rolled-up grille box, sign band + name sign), the food court sign,
// the west glass curtain wall and the automatic sliding entrance doors.

extension MallShellNode {
    // MARK: sign textures

    private static func lum(_ c: UInt32) -> Float {
        (0.299 * Float((c >> 16) & 255) + 0.587 * Float((c >> 8) & 255) + 0.114 * Float(c & 255)) / 255
    }

    private static func drawSign(_ r: CGRect, _ text: String, _ accent: UInt32) {
        uiColor(0x14161B).setFill()
        UIRectFill(r)
        let inset = r.height * 0.08
        let border = UIBezierPath(roundedRect: r.insetBy(dx: inset, dy: inset), cornerRadius: r.height * 0.2)
        uiColor(accent, alpha: 0.6).setStroke()
        border.lineWidth = max(2, r.height * 0.035)
        border.stroke()
        let col: UInt32 = lum(accent) < 0.3 ? 0xF2F2F2 : accent
        func font(_ s: CGFloat) -> UIFont { UIFont(name: "AvenirNext-Heavy", size: s) ?? UIFont.systemFont(ofSize: s, weight: .heavy) }
        let probe = (text as NSString).size(withAttributes: [.font: font(100), .kern: 4])
        let size = min(100 * (r.width * 0.84) / probe.width, 100 * (r.height * 0.52) / probe.height)
        let sh = NSShadow()
        sh.shadowColor = uiColor(accent, alpha: 0.85)
        sh.shadowBlurRadius = r.height * 0.1
        sh.shadowOffset = .zero
        let attrs: [NSAttributedString.Key: Any] = [.font: font(size), .foregroundColor: uiColor(col), .kern: size * 0.04, .shadow: sh]
        let str = NSAttributedString(string: text, attributes: attrs)
        let sz = str.size()
        str.draw(at: CGPoint(x: r.midX - sz.width / 2, y: r.midY - sz.height / 2))
    }

    private func signMaterial(_ img: UIImage) -> SCNMaterial {
        let m = SCNMaterial()
        m.lightingModel = .constant
        m.diffuse.contents = img
        m.emission.contents = img
        m.emission.intensity = 0.4
        for p in [m.diffuse, m.emission] {
            p.mipFilter = .linear
            p.maxAnisotropy = 8
            p.wrapS = .clamp
            p.wrapT = .clamp
        }
        signMats.append(m)
        return m
    }

    private func bigSign(_ text: String, _ accent: UInt32) -> SCNMaterial {
        let w: CGFloat = 1024, h: CGFloat = 128
        let fmt = UIGraphicsImageRendererFormat()
        fmt.scale = 1
        fmt.opaque = true
        let img = UIGraphicsImageRenderer(size: CGSize(width: w, height: h), format: fmt).image { _ in
            MallShellNode.drawSign(CGRect(x: 0, y: 0, width: w, height: h), text, accent)
        }
        return signMaterial(img)
    }

    // MARK: local store frame helpers (u along the facade, v into the store, y above the store floor)

    private func lw(_ s: Store, _ u: Float, _ v: Float, _ y: Float) -> V3 {
        let w = s.world(u: u, v: v)
        return V3(w.x, s.y + y, w.y)
    }

    private func lbox(_ s: Store, _ m: MSMesh, u: (Float, Float), v: (Float, Float), y: (Float, Float),
                      front: SCNMaterial?, back: SCNMaterial?, side: SCNMaterial?, top: SCNMaterial?, bottom: SCNMaterial?, tile: Float = 2) {
        let p0 = lw(s, u.0, v.0, y.0), p1 = lw(s, u.1, v.1, y.1)
        func idx(_ dx: Float, _ dz: Float) -> Int { dx > 0.5 ? 0 : (dx < -0.5 ? 1 : (dz > 0.5 ? 4 : 5)) }
        let fi = idx(s.facing.x, s.facing.y), bi = idx(-s.facing.x, -s.facing.y)
        var f = [SCNMaterial?](repeating: nil, count: 6)
        for i in [0, 1, 4, 5] { f[i] = side }
        f[fi] = front
        f[bi] = back
        f[2] = top
        f[3] = bottom
        m.box(simd_min(p0, p1), simd_max(p0, p1), f, tile: tile)
    }

    private func allDark(_ s: Store, _ m: MSMesh, u: (Float, Float), v: (Float, Float), y: (Float, Float), _ mat: SCNMaterial) {
        lbox(s, m, u: u, v: v, y: y, front: mat, back: mat, side: mat, top: mat, bottom: mat, tile: 1)
    }

    // MARK: storefronts

    func buildStorefronts() {
        func isBig(_ s: Store) -> Bool { s.kind == .anchor || s.kind == .cinema || s.kind == .arcade }
        func isStd(_ s: Store) -> Bool { s.kind != .foodCounter && s.kind != .foodCourt && !isBig(s) }
        // one shared atlas for all normal store names
        var entries: [(String, UInt32)] = []
        var seen = Set<String>()
        for s in mall.stores where isStd(s) {
            if seen.insert("\(s.name)|\(s.accent)").inserted { entries.append((s.name, s.accent)) }
        }
        let cw: CGFloat = 640, ch: CGFloat = 80
        let cols = 3
        let rows = max(1, (entries.count + cols - 1) / cols)
        let aw = cw * CGFloat(cols), ah = ch * CGFloat(rows)
        let fmt = UIGraphicsImageRendererFormat()
        fmt.scale = 1
        fmt.opaque = true
        var rects: [String: (Float, Float, Float, Float)] = [:]
        let atlasImg = UIGraphicsImageRenderer(size: CGSize(width: aw, height: ah), format: fmt).image { _ in
            for (i, e) in entries.enumerated() {
                let c = i % cols, r = i / cols
                let rect = CGRect(x: CGFloat(c) * cw, y: CGFloat(r) * ch, width: cw, height: ch)
                MallShellNode.drawSign(rect, e.0, e.1)
                rects["\(e.0)|\(e.1)"] = (Float(rect.minX / aw) + 0.001, Float(rect.minY / ah) + 0.001, Float(rect.maxX / aw) - 0.001, Float(rect.maxY / ah) - 0.001)
            }
        }
        let atlas = signMaterial(atlasImg)
        var bigs: [String: SCNMaterial] = [:]
        for s in mall.stores where isBig(s) && bigs[s.name] == nil { bigs[s.name] = bigSign(s.name, s.accent) }

        let glassM = glass, dk = dark, band = MatLib.get(.plasterDark), kick = MatLib.get(.tileDark)
        for s in mall.stores where s.walled {
            if s.kind == .foodCounter { continue }
            if s.kind == .foodCourt {
                foodCourtSign(s)
                continue
            }
            let W = s.width
            let dw = abs(s.facing.y) > 0.5 ? s.door.w : s.door.d
            let half = dw / 2
            let big = isBig(s)
            let topY: Float = s.level == 2 ? 6.0 : 5.4
            let bandTop: Float = big ? 5.2 : 4.5
            let m = mesh(s.level, s.facadeCenter.x)
            let fnorm = V3(s.facing.x, 0, s.facing.y)
            let glassStore = s.kind != .security && s.kind != .restroom
            if glassStore {
                for side: Float in [-1, 1] {
                    let a = half, b = W / 2
                    guard b - a > 0.6 else { continue }
                    let n = max(1, Int(ceil((b - a) / 3.2)))
                    let pw = (b - a) / Float(n)
                    for i in 0..<n {
                        let u0 = side * (a + pw * Float(i)), u1 = side * (a + pw * Float(i + 1))
                        m.quad(lw(s, u0, 0, 0.35), lw(s, u1, 0, 0.35), lw(s, u1, 0, 3.5), lw(s, u0, 0, 3.5), n: fnorm, glassM)
                    }
                    for i in 0...n {
                        let u = side * (a + pw * Float(i))
                        allDark(s, m, u: (u - 0.05, u + 0.05), v: (-0.09, 0.09), y: (0.3, 3.5), dk)
                    }
                    let ua = min(side * a, side * b), ub = max(side * a, side * b)
                    lbox(s, m, u: (ua, ub), v: (-0.12, 0.12), y: (0, 0.35), front: kick, back: dk, side: dk, top: dk, bottom: nil, tile: 2)
                    allDark(s, m, u: (ua, ub), v: (-0.1, 0.1), y: (3.38, 3.5), dk)
                }
                // door posts + rolled-up security grille box over the opening
                for sd: Float in [-1, 1] { allDark(s, m, u: (sd * half - 0.05, sd * half + 0.05), v: (-0.1, 0.1), y: (0, 3.1), dk) }
                lbox(s, m, u: (-half, half), v: (-0.28, 0.1), y: (3.1, 3.5), front: steel, back: steel, side: steel, top: steel, bottom: steel, tile: 1)
                // sign band + wall above
                lbox(s, m, u: (-W / 2, W / 2), v: (-0.18, 0.15), y: (3.5, bandTop), front: band, back: nil, side: plaster, top: nil, bottom: nil, tile: plasterTile)
                lbox(s, m, u: (-W / 2, W / 2), v: (-0.15, 0.15), y: (bandTop, topY), front: plaster, back: plaster, side: nil, top: nil, bottom: nil, tile: plasterTile)
            } else {
                // wall facade is drawn from the wall solids; add the header over the door gap
                lbox(s, m, u: (-half, half), v: (-0.15, 0.15), y: (3.1, topY), front: plaster, back: plaster, side: nil, top: nil, bottom: nil, tile: plasterTile)
            }
            // name sign
            let pw: Float = big ? (s.kind == .arcade ? 10 : 12) : min(W - 1.0, 6.4)
            let ph = pw / 8
            let cy: Float = big ? 4.35 : 4.0
            let y0 = cy - ph / 2, y1 = cy + ph / 2
            lbox(s, m, u: (-pw / 2 - 0.06, pw / 2 + 0.06), v: (-0.31, -0.15), y: (y0 - 0.06, y1 + 0.06), front: nil, back: dk, side: dk, top: dk, bottom: dk, tile: 1)
            let vq: Float = -0.312
            if big, let mat = bigs[s.name] {
                m.quad(lw(s, pw / 2, vq, y0), lw(s, -pw / 2, vq, y0), lw(s, -pw / 2, vq, y1), lw(s, pw / 2, vq, y1), n: fnorm, mat, uvRect: (0, 0, 1, 1))
            } else if let r = rects["\(s.name)|\(s.accent)"] {
                m.quad(lw(s, pw / 2, vq, y0), lw(s, -pw / 2, vq, y0), lw(s, -pw / 2, vq, y1), lw(s, pw / 2, vq, y1), n: fnorm, atlas, uvRect: r)
            }
        }
    }

    private func foodCourtSign(_ s: Store) {
        let mat = bigSign("FOOD COURT", s.accent)
        let m = mesh(s.level, s.facadeCenter.x)
        let dk = dark
        let fnorm = V3(s.facing.x, 0, s.facing.y)
        let pw: Float = 12, ph: Float = 1.5
        let y0: Float = 3.55, y1 = y0 + ph
        lbox(s, m, u: (-pw / 2 - 0.08, pw / 2 + 0.08), v: (0.3, 0.5), y: (y0 - 0.08, y1 + 0.08), front: nil, back: dk, side: dk, top: dk, bottom: dk, tile: 1)
        m.quad(lw(s, pw / 2, 0.299, y0), lw(s, -pw / 2, 0.299, y0), lw(s, -pw / 2, 0.299, y1), lw(s, pw / 2, 0.299, y1), n: fnorm, mat, uvRect: (0, 0, 1, 1))
        for u: Float in [-4.5, 4.5] { allDark(s, m, u: (u - 0.03, u + 0.03), v: (0.38, 0.42), y: (y1 + 0.08, 5.3), dk) }
    }

    // MARK: west glass curtain wall

    func buildCurtainWall() {
        let g = glass, dk = dark, spandrel = MatLib.get(.plasterDark)
        let kick = marbleM
        let x: Float = -64
        for lv in 0..<3 {
            let fy = Mall.floorY[lv]
            let m = mesh(lv, x)
            let gLo = lv == 0 ? Float(0.3) : fy + 0.3
            let gHi = fy + 5.3
            let door = lv == 0 ? mall.exits.first(where: { $0.facing.x < -0.5 })?.door : nil
            var ranges: [(Float, Float, Float)] = []       // z0, z1, glass bottom
            if let d = door {
                ranges = [(-10, d.minZ, gLo), (d.minZ, d.maxZ, 3.4), (d.maxZ, 10, gLo)]
            } else { ranges = [(-10, 10, gLo)] }
            for (z0, z1, yb) in ranges {
                let n = max(1, Int(ceil((z1 - z0) / 2.5)))
                for i in 0...n {
                    let z = z0 + (z1 - z0) * Float(i) / Float(n)
                    m.solid(V3(x - 0.12, yb, z - 0.05), V3(x + 0.12, gHi, z + 0.05), dk, tile: 1, caps: false)
                    if i < n {
                        let za = z0 + (z1 - z0) * Float(i) / Float(n), zb = z0 + (z1 - z0) * Float(i + 1) / Float(n)
                        m.quad(V3(x, yb, zb), V3(x, yb, za), V3(x, gHi, za), V3(x, gHi, zb), n: V3(1, 0, 0), g)
                    }
                }
                if lv == 0 && yb < 1 { m.solid(V3(x - 0.14, 0, z0), V3(x + 0.14, 0.3, z1), kick, tile: 3) }
                if yb < fy + 3 { m.solid(V3(x - 0.1, fy + 3.45, z0), V3(x + 0.1, fy + 3.55, z1), dk, tile: 1) }
                else { m.solid(V3(x - 0.1, yb - 0.1, z0), V3(x + 0.1, yb, z1), dk, tile: 1) }
            }
            let sTop: Float = lv == 2 ? 18.0 : fy + 6.3
            m.solid(V3(x - 0.16, fy + 5.3, -10), V3(x + 0.16, sTop, 10), spandrel, tile: plasterTile)
        }
    }

    // MARK: sliding entrance doors

    func buildDoors() {
        let g = glass, dk = dark
        for e in mall.exits {
            let alongZ = abs(e.facing.x) > 0.5
            let width = alongZ ? e.door.d : e.door.w
            let lwid = width / 2 - 0.03
            let rig = DoorRig()
            rig.center = e.door.center
            rig.axis = alongZ ? V3(0, 0, 1) : V3(1, 0, 0)
            rig.out = V3(e.facing.x, 0, e.facing.y)
            rig.leaf = lwid
            for (i, leaf) in [rig.left, rig.right].enumerated() {
                let m = MSMesh()
                let hw = lwid / 2
                m.solid(V3(-hw, 0, -0.03), V3(-hw + 0.08, 3.0, 0.03), dk, tile: 1)
                m.solid(V3(hw - 0.08, 0, -0.03), V3(hw, 3.0, 0.03), dk, tile: 1)
                m.solid(V3(-hw, 0, -0.03), V3(hw, 0.16, 0.03), dk, tile: 1)
                m.solid(V3(-hw, 2.84, -0.03), V3(hw, 3.0, 0.03), dk, tile: 1)
                m.quad(V3(-hw, 0.16, 0), V3(hw, 0.16, 0), V3(hw, 2.84, 0), V3(-hw, 2.84, 0), n: V3(0, 0, 1), g)
                m.build(into: leaf, name: "door\(i)")
                leaf.eulerAngles.y = alongZ ? .pi / 2 : 0
                node.addChildNode(leaf)
            }
            applyDoor(rig, open: 0)
            doors.append(rig)
        }
    }

    func applyDoor(_ r: DoorRig, open: Float) {
        let slide = r.leaf * 0.97 * open
        let base = V3(r.center.x, 0, r.center.y) + r.out * 0.22
        r.left.simdPosition = base - r.axis * (r.leaf / 2 + 0.015 + slide)
        r.right.simdPosition = base + r.axis * (r.leaf / 2 + 0.015 + slide)
        r.open = open
    }
}
