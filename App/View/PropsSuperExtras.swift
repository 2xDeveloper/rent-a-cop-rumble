import SceneKit
import UIKit

// Map-wide geometry for MALWART SUPERCENTER: the industrial ceiling (trusses, purlins, ducts, long light rows), hanging
// department + aisle signs, the glass vestibules, the big logo signs, the exterior band, bollards, exit signs.
// Everything is flattened per group.

enum PSExtras {
    static let blue: UInt32 = 0x0A58B5
    static let yellow: UInt32 = 0xFFD400

    static func build(mall: Mall, quality: GraphicsQuality) -> SCNNode {
        let root = SCNNode()
        let ceil = SCNNode()
        buildCeiling(ceil, mall)
        let c = ceil.pkFlattened(); c.name = "super_ceiling"; root.addChildNode(c)
        let signs = SCNNode()
        buildSigns(signs)
        let s = signs.pkFlattened(); s.name = "super_signs"; root.addChildNode(s)
        let front = SCNNode()
        buildFront(front)
        let f = front.pkFlattened(); f.name = "super_front"; root.addChildNode(f)
        return root
    }

    // MARK: ceiling

    private static func beam(_ n: SCNNode, _ x: Float, _ y0: Float, _ z0: Float, _ y1: Float, _ z1: Float, _ t: Float, _ m: SCNMaterial) {
        let dz = z1 - z0, dy = y1 - y0
        let L = (dz * dz + dy * dy).squareRoot()
        let phi = atan2(dy, dz)
        n.pkBox(t, t, L, m, x, (y0 + y1) / 2 - t / 2, (z0 + z1) / 2, rx: -phi)
    }

    private static func buildCeiling(_ n: SCNNode, _ mall: Mall) {
        let steel = PK.m(0x6E757F, 0.5, 0.5), thin = PK.m(0x59606A, 0.55, 0.5)
        let b = mall.building
        let zA = b.minZ + 0.4, zB = b.maxZ - 0.4
        let panels = 23
        let pw = (zB - zA) / Float(panels)
        for tx in stride(from: Float(-55), through: 55, by: 10) {
            n.pkBox(0.16, 0.16, zB - zA, steel, tx, 7.6, (zA + zB) / 2)
            n.pkBox(0.16, 0.16, zB - zA, steel, tx, 6.5, (zA + zB) / 2)
            for k in 0..<panels {
                let z0 = zA + Float(k) * pw, z1 = z0 + pw
                n.pkBox(0.07, 1.0, 0.07, thin, tx, 6.6, z0)
                if k % 2 == 0 { beam(n, tx, 6.6, z0, 7.6, z1, 0.07, thin) } else { beam(n, tx, 7.6, z0, 6.6, z1, 0.07, thin) }
            }
        }
        for z in stride(from: Float(-30), through: 30, by: 10) { n.pkBox(b.w, 0.12, 0.16, steel, 0, 7.76, z) }
        // ducts + sprinkler pipes
        let duct = PK.m(0xCDD2D8, 0.55, 0.15), red = PK.m(0xC62828, 0.5, 0.2)
        for z: Float in [-12, 8] { n.pkCyl(0.5, b.w - 1, duct, 0, 6.0 - (b.w - 1) / 2, z, rz: .pi / 2, seg: 12) }
        for z: Float in [-5, 15, -27] { n.pkCyl(0.045, b.w - 1, red, 0, 7.15 - (b.w - 1) / 2, z, rz: .pi / 2, seg: 6) }
        // long light rows (skipping the lowered store ceilings)
        let housing = PK.m(0xDDE1E6, 0.5), tube = PK.glow(0xF6FAFF, 1.15)
        let covered = mall.stores.filter { $0.walled && $0.kind != .foodCounter && $0.kind != .foodCourt }.map { $0.rect }
        let step: Float = PK.low ? 8 : 6
        var x: Float = b.minX + 3
        while x < b.maxX - 1 {
            var z: Float = b.minZ + 3.5
            while z < b.maxZ - 1 {
                if !covered.contains(where: { $0.contains(V2(x, z)) }) {
                    n.pkBox(0.34, 0.07, 1.6, housing, x, 6.36, z)
                    n.pkBox(0.22, 0.025, 1.5, tube, x, 6.335, z)
                }
                z += step
            }
            x += step
        }
    }

    // MARK: signs

    private static func hang(_ n: SCNNode, _ text: String, _ bg: UInt32, _ x: Float, _ z: Float, y: Float = 5.4, w: Float, h: Float,
                             yaw: Float, double: Bool = true, tw: Int = 512, th: Int = 128) {
        let mat = PK.sign(text, bg: bg, w: tw, h: th, border: true, glow: 0.7)
        let f = fwd2(yaw)
        let ax = V2(cos(yaw), -sin(yaw))
        n.pkBox(w + 0.1, h + 0.1, 0.07, PK.m(0x23272E, 0.5), x, y - h / 2 - 0.05, z, ry: yaw)
        n.pkPlane(w, h, mat, x + f.x * 0.04, y, z + f.y * 0.04, ry: yaw)
        if double { n.pkPlane(w, h, mat, x - f.x * 0.04, y, z - f.y * 0.04, ry: yaw + .pi) }
        let top = y + h / 2 + 0.05
        for sx: Float in [-0.38, 0.38] {
            n.pkBox(0.025, 6.55 - top, 0.025, PK.m(0x30343C, 0.5, 0.6), x + ax.x * w * sx, top, z + ax.y * w * sx)
        }
    }

    private static func buildSigns(_ n: SCNNode) {
        let S: Float = .pi, Wd: Float = .pi / 2, Ed: Float = -.pi / 2
        // aisle signs (above each run: both cross alleys + the middle gap)
        for i in 0..<12 {
            let x = MapSupermarket.runXs[i]
            let col = PSFix.aisleColors[i]
            let txt = "AISLE \(i + 1)\n\(MapSupermarket.aisleNames[i])"
            hang(n, txt, col, x, -22.6, y: 5.35, w: 2.5, h: 0.78, yaw: 0, double: false, tw: 512, th: 160)
            hang(n, txt, col, x, 13.9, y: 5.35, w: 2.5, h: 0.78, yaw: S, double: false, tw: 512, th: 160)
            hang(n, txt, col, x, -3.4, y: 5.1, w: 2.5, h: 0.78, yaw: 0, double: true, tw: 512, th: 160)
        }
        hang(n, "ACTION ALLEY", 0x222831, 0, -22.4, y: 5.5, w: 4.8, h: 0.9, yaw: 0, double: false)
        hang(n, "ACTION ALLEY", 0x222831, 0, 13.8, y: 5.5, w: 4.8, h: 0.9, yaw: S, double: false)
        // departments
        hang(n, "DAIRY", 0x1E88E5, -24.5, -25.6, w: 6, h: 1.3, yaw: S, tw: 512, th: 110)
        hang(n, "FROZEN FOODS", 0x00ACC1, 0, -25.6, w: 7, h: 1.3, yaw: S, tw: 640, th: 110)
        hang(n, "DELI", 0xEF6C00, 18, -25.6, w: 4.8, h: 1.3, yaw: S, tw: 384, th: 110)
        hang(n, "MEATS", 0xC62828, 29.5, -25.6, w: 4.8, h: 1.3, yaw: S, tw: 384, th: 110)
        hang(n, "PRODUCE", 0x43A047, 38.2, -15, w: 6, h: 1.3, yaw: Wd, tw: 512, th: 110)
        hang(n, "BAKERY", 0xC77D3A, 38.2, 2, w: 6, h: 1.3, yaw: Wd, tw: 512, th: 110)
        hang(n, "GARDEN CENTER", 0x2E8B3A, 38.2, -30, w: 7, h: 1.3, yaw: Wd, tw: 640, th: 110)
        hang(n, "ELECTRONICS", 0x1C4FD8, -36.8, -28, w: 6.5, h: 1.3, yaw: Ed, tw: 640, th: 110)
        hang(n, "TOYS", 0xF08A24, -36.8, -14, w: 4.5, h: 1.3, yaw: Ed, tw: 384, th: 110)
        hang(n, "CLOTHING", 0x7A1FA2, -36.8, -0.5, w: 5.5, h: 1.3, yaw: Ed, tw: 512, th: 110)
        hang(n, "HOME", 0x2E7D6B, -36.8, 10.5, w: 4.2, h: 1.3, yaw: Ed, tw: 384, th: 110)
        hang(n, "CHECKOUT", blue, 0, 18.4, y: 5.8, w: 10, h: 1.5, yaw: 0, tw: 768, th: 110)
        hang(n, "THANK YOU. COME BACK. PLEASE.", 0x222831, 0, 28.2, y: 5.2, w: 11, h: 1.0, yaw: S, double: false, tw: 1024, th: 100)
        hang(n, "CUSTOMER SERVICE", 0x1E5FBF, -38.5, 23, y: 4.9, w: 5.6, h: 1.0, yaw: 0, tw: 640, th: 100)
        hang(n, "RESTROOMS", 0x5A6B7C, -46, 17.6, y: 4.7, w: 3.6, h: 0.9, yaw: 0, double: false, tw: 384, th: 96)
    }

    // MARK: front: vestibules, logos, exterior band, bollards, exit signs

    private static func buildFront(_ n: SCNNode) {
        let alum = PK.g(.blackMetal), glass = PK.g(.glass)
        let bluem = PK.m(blue, 0.4), yel = PK.m(yellow, 0.4)
        // vestibules (x0..x0+12, z 30..35)
        for x0: Float in [-34, 22] {
            let xc = x0 + 6
            for xs: Float in [x0, x0 + 12] {
                n.pkBox(0.03, 3.4, 5.0, glass, xs, 0.1, 32.5)
                n.pkBox(0.08, 3.5, 0.08, alum, xs, 0, 30.0); n.pkBox(0.08, 3.5, 0.08, alum, xs, 0, 35.0)
                for k in 1..<3 { n.pkBox(0.07, 3.5, 0.07, alum, xs, 0, 30.0 + Float(k) * 1.67) }
                n.pkBox(0.1, 0.1, 5.0, alum, xs, 3.4, 32.5)
            }
            for (a, b) in [(x0, xc - 3), (xc + 3, x0 + 12)] {
                n.pkBox(b - a, 3.4, 0.03, glass, (a + b) / 2, 0.1, 30)
                n.pkBox(b - a, 0.1, 0.1, alum, (a + b) / 2, 3.4, 30)
                n.pkBox(b - a, 0.12, 0.08, alum, (a + b) / 2, 0.0, 30)
            }
            for xp in [xc - 3, xc + 3] { n.pkBox(0.14, 3.6, 0.14, alum, xp, 0, 30) }
            n.pkBox(6.2, 0.45, 0.04, PK.g(.glass), xc, 3.0, 30)
            n.pkBox(12.4, 0.2, 5.4, PK.m(0x8A8F99, 0.6), xc, 3.5, 32.5)
            n.pkBox(12.4, 0.12, 0.12, bluem, xc, 3.4, 30)
            // light panels in the vestibule roof
            for lx in [xc - 3.5, xc + 3.5] { n.pkBox(1.6, 0.03, 0.5, PK.glow(0xF6FAFF, 1.1), lx, 3.47, 32.5) }
            // sign above the roof facing the store, and one outside above the doors
            let w = PK.sign("WELCOME TO MALWART", bg: blue, fg: yellow, w: 768, h: 96, border: true, glow: 0.8)
            n.pkPlane(6, 0.75, w, xc, 4.45, 29.95)
            n.pkBox(6.1, 0.85, 0.06, PK.m(0x23272E, 0.5), xc, 4.0, 30.02)
            let ent = PK.sign("ENTRANCE", bg: blue, fg: 0xFFFFFF, w: 768, h: 128, border: true, glow: 0.9)
            n.pkPlane(8, 1.3, ent, xc, 5.5, 35.28, ry: .pi)
            n.pkBox(8.2, 1.4, 0.08, PK.m(0x23272E, 0.5), xc, 4.8, 35.22)
            // exit sign inside
            n.pkBox(0.7, 0.28, 0.1, PK.glow(0x44FF88, 1.4), xc, 3.55 + 0.35, 34.75)
        }
        // logos
        let logo = PK.sign("MALWART SUPERCENTER", bg: blue, fg: yellow, w: 1024, h: 170, border: true, glow: 0.9)
        n.pkPlane(24, 4.0, logo, 0, 5.3, 35.28, ry: .pi)
        n.pkBox(24.3, 4.3, 0.08, PK.m(0x23272E, 0.5), 0, 3.15, 35.22)
        n.pkPlane(22, 3.6, logo, 0, 5.3, 34.72, ry: 0)
        let tag = PK.sign("EVERYDAY LOW PRICES. EVERYDAY LOW STANDARDS.", bg: 0x222831, fg: yellow, w: 1024, h: 80, border: false, glow: 0.7)
        n.pkPlane(15, 1.0, tag, 0, 3.55, 34.72, ry: 0)
        let gc = PK.sign("GARDEN CENTER", bg: 0x2E8B3A, fg: 0xFFFFFF, w: 768, h: 110, border: true, glow: 0.8)
        n.pkPlane(9, 1.3, gc, 51, 5.6, -35.28, ry: 0)
        n.pkBox(9.2, 1.4, 0.08, PK.m(0x23272E, 0.5), 51, 4.9, -35.22)
        n.pkBox(0.7, 0.28, 0.1, PK.glow(0x44FF88, 1.4), 51, 3.7, -34.75)
        // exterior band
        n.pkBox(124.8, 0.6, 0.1, bluem, 0, 6.6, 35.2)
        n.pkBox(124.8, 0.12, 0.1, yel, 0, 6.45, 35.2)
        n.pkBox(124.8, 0.6, 0.1, bluem, 0, 6.6, -35.2)
        n.pkBox(0.1, 0.6, 70.4, bluem, -62.2, 6.6, 0)
        n.pkBox(0.1, 0.6, 70.4, bluem, 62.2, 6.6, 0)
        // interior accent band along the outer walls
        n.pkBox(123.6, 0.3, 0.05, bluem, 0, 6.2, -34.78)
        n.pkBox(0.05, 0.3, 69.6, bluem, -61.78, 6.2, 0)
        n.pkBox(0.05, 0.3, 69.6, bluem, 61.78, 6.2, 0)
        n.pkBox(123.6, 0.3, 0.05, bluem, 0, 6.2, 34.78)
        // bollards on the front sidewalk
        for x0: Float in [-34, 22] {
            var x = x0 + 0.5
            while x < x0 + 12.1 { n.pkCyl(0.1, 1.0, PK.m(yellow, 0.5), x, 0, 36.4, seg: 8); x += 2.2 }
        }
        // shopping-cart return shelters in the lot
        for (x, z) in [(Float(-37), Float(50)), (37, 50), (-37, 62), (37, 62)] {
            n.pkBox(0.05, 2.2, 0.05, alum, x - 0.6, 0, z - 3); n.pkBox(0.05, 2.2, 0.05, alum, x + 0.6, 0, z - 3)
            n.pkBox(0.05, 2.2, 0.05, alum, x - 0.6, 0, z + 3); n.pkBox(0.05, 2.2, 0.05, alum, x + 0.6, 0, z + 3)
            n.pkBox(1.5, 0.08, 6.6, bluem, x, 2.2, z)
            n.pkPlane(1.6, 0.4, PK.sign("CART RETURN", bg: blue, w: 256, h: 64), x, 2.55, z - 3.35, ry: .pi)
        }
    }
}
