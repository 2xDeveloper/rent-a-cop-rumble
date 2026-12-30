import SceneKit
import UIKit

// More fixture models (arcade, cinema, security, pets, music, toys).

extension PKFix {
    static let arcadeNames = ["GALAXY\nGUNK", "PIXEL\nPUNCH", "DINO\nDASH", "COP\nRACER", "BOSS\nBEAT", "NINJA\nNOODLE", "TOILET\nTYCOON"]
    static let neon: [UInt32] = [0xFF2D95, 0x3DB8FF, 0x9BE564, 0xFFD23F, 0xB65CFF]

    static func arcade(_ n: SCNNode, _ c: FxCtx, _ r: inout PKRand) {
        let w = c.w, d = c.d
        let col = r.pick(neon)
        let body = PK.m(0x16161C, 0.4)
        n.pkBox(w * 0.96, 0.95, d * 0.9, body, 0, 0, 0.03, r: 0.02)
        for sx: Float in [-1, 1] { n.pkBox(0.03, 1.9, d * 0.9, PK.m(col, 0.35), sx * (w / 2 - 0.015), 0, 0.03, r: 0.01) }
        n.pkBox(w * 0.92, 0.95, d * 0.55, body, 0, 0.95, 0.2)
        n.pkBox(w * 0.96, 0.08, 0.4, PK.m(0x25252C, 0.4), 0, 0.93, -0.28, r: 0.02)
        for i in 0..<4 {
            let x = -0.05 + Float(i) * 0.1
            n.pkCyl(0.028, 0.025, PK.m(neon[i % neon.count], 0.3), x + 0.12, 1.01, -0.3, seg: 8)
        }
        n.pkCyl(0.012, 0.1, PK.g(.chrome), -0.2, 1.01, -0.3, seg: 6)
        n.pkSph(0.035, PK.g(.plasticRed), -0.2, 1.13, -0.3, seg: 8)
        n.pkBox(w * 0.86, 0.66, 0.03, PK.m(0x050508, 0.3), 0, 1.04, -0.08)
        n.pkPlane(w * 0.8, 0.56, PK.screen(0, r.i(6), col), 0, 1.37, -0.1, rx: 0.06)
        n.pkBox(w * 0.96, 0.22, d * 0.62, PK.m(0x101014, 0.4), 0, 1.7, 0.17)
        let nm = r.i(arcadeNames.count)
        n.pkPlane(w * 0.9, 0.2, PK.sign(arcadeNames[nm], bg: 0x180028, fg: neon[nm % neon.count], w: 256, h: 96), 0, 1.81, -0.15)
        n.pkBox(0.28, 0.3, 0.02, PK.m(0x303038, 0.5), 0, 0.3, -0.42)
        n.pkBox(0.03, 0.05, 0.02, PK.glow(0xFFD23F, 1), 0, 0.42, -0.435)
    }

    static func ticketBooth(_ n: SCNNode, _ c: FxCtx, _ r: inout PKRand) {
        let w = c.w, d = c.d
        n.pkBox(w, 1.0, d, PK.m(0x2A2024, 0.4), 0, 0, 0, r: 0.02)
        n.pkBox(w + 0.04, 0.12, d + 0.04, PK.m(c.accent, 0.4), 0, 0.5, 0)
        n.pkBox(w + 0.12, 0.05, d + 0.12, PK.m(0x1A1A1E, 0.2), 0, 1.0, 0)
        n.pkBox(w - 0.1, 1.15, 0.03, PK.g(.glass), 0, 1.05, -d / 2 + 0.06)
        for sx: Float in [-1, 1] { n.pkBox(0.03, 1.15, d - 0.1, PK.g(.glass), sx * (w / 2 - 0.05), 1.05, 0) }
        for sx: Float in [-1, 1] { for sz: Float in [-1, 1] { n.pkBox(0.06, 1.3, 0.06, PK.g(.blackMetal), sx * (w / 2 - 0.04), 1.0, sz * (d / 2 - 0.04)) } }
        n.pkBox(w + 0.3, 0.14, d + 0.3, PK.m(0x1A1A1E, 0.4), 0, 2.3, 0, r: 0.03)
        n.pkPlane(w + 0.2, 0.3, PK.sign("TICKETS", bg: 0xE50914, w: 512, h: 110), 0, 2.12, -d / 2 - 0.16)
        n.pkBox(0.34, 0.24, 0.03, PK.g(.plasticBlack), 0.3, 1.1, 0.1)
        n.pkPlane(0.3, 0.2, PK.screen(3, 2, 0xE50914), 0.3, 1.22, 0.08, ry: .pi)
    }

    static func popcornMachine(_ n: SCNNode, _ x: Float, _ y: Float, _ r: inout PKRand) {
        n.pkBox(0.9, 0.5, 0.65, PK.m(0xC8102E, 0.35), x, y, 0, r: 0.02)
        n.pkPlane(0.5, 0.3, PK.sign("POP\nCORN", bg: 0xFFD23F, fg: 0xC8102E, w: 128, h: 128), x, y + 0.26, -0.335)
        n.pkBox(0.9, 0.62, 0.65, PK.g(.glass), x, y + 0.5, 0)
        n.pkBox(0.78, 0.02, 0.5, PK.glow(0xFFE9A0, 0.8), x, y + 0.5, 0)
        let cnt = PK.low ? 6 : 16
        for _ in 0..<cnt {
            n.pkSph(0.055, PK.m(r.f() < 0.8 ? 0xFFF4C2 : 0xF2C230, 0.9), x + r.range(-0.33, 0.33), y + 0.56 + r.range(0, 0.18), r.range(-0.2, 0.2), seg: 6)
        }
        n.pkBox(0.96, 0.1, 0.7, PK.m(0xFFD23F, 0.3, 0.4), x, y + 1.12, 0)
        n.pkBox(0.04, 0.14, 0.04, PK.g(.chrome), x, y + 1.22, 0)
    }

    static func concession(_ n: SCNNode, _ c: FxCtx, _ r: inout PKRand) {
        let w = c.w, d = c.d, h = c.h
        n.pkBox(w, h - 0.05, d, PK.m(0x1B1013, 0.4), 0, 0, 0, r: 0.02)
        n.pkBox(w, 0.35, 0.02, PK.glow(0xE50914, 0.9), 0, 0.4, -d / 2 - 0.005)
        n.pkBox(w + 0.1, 0.05, d + 0.12, PK.m(0x2E2E34, 0.2), 0, h - 0.05, 0)
        for sx: Float in [-1, 1] {
            popcornMachine(n, sx * (w / 2 - 1.2), h, &r)
            popcornMachine(n, sx * (w / 2 - 2.5), h, &r)
            // soda fountain
            let sxp = sx * 3.6
            n.pkBox(0.6, 0.45, 0.4, PK.g(.brushedSteel), sxp, h, 0.1)
            for i in 0..<4 { n.pkCyl(0.018, 0.1, PK.m(PK.product[(i * 2) % 10], 0.4), sxp - 0.2 + Float(i) * 0.13, h + 0.2, -0.12, seg: 6) }
            for i in 0..<3 { n.pkCone(0.055, 0.04, 0.14, PK.m(i % 2 == 0 ? 0xE50914 : 0xFFFFFF, 0.5), sxp + 0.35, h, -0.15 + Float(i) * 0.13, seg: 8) }
            // register
            let rx = sx * 2.7
            n.pkBox(0.36, 0.2, 0.3, PK.g(.plasticBlack), rx, h, 0.05, r: 0.02)
            n.pkPlane(0.26, 0.18, PK.screen(3, 3, 0xE50914), rx, h + 0.24, -0.1, rx: 0.3)
            // candy case
            let cx = sx * 1.05
            n.pkBox(2.0, 0.6, 0.6, PK.g(.glass), cx, h, 0)
            n.pkBox(2.0, 0.02, 0.6, PK.glow(0xFFF1D6, 0.6), cx, h + 0.6, 0)
            for row in 0..<2 {
                for i in 0..<(PK.low ? 4 : 9) {
                    let step: Float = PK.low ? 0.5 : 0.22
                    n.pkBox(0.17, 0.12, 0.2, PK.m(r.pick(PK.candy + PK.product), 0.4), cx - 0.9 + Float(i) * step, h + 0.02 + Float(row) * 0.28, r.range(-0.12, 0.12))
                }
            }
        }
    }

    static func securityDesk(_ n: SCNNode, _ c: FxCtx, _ r: inout PKRand) {
        let w = c.w, d = c.d, h = c.h
        n.pkBox(w, h - 0.05, d, PK.m(0x3B4A63, 0.5), 0, 0, 0, r: 0.02)
        n.pkBox(w + 0.06, 0.05, d + 0.1, PK.g(.woodLight), 0, h - 0.05, 0, r: 0.01)
        n.pkBox(w * 0.5, 0.08, 0.02, PK.glow(0x3DB8FF, 0.8), 0, 0.5, -d / 2 - 0.005)
        for sx: Float in [-1, 1] {
            let x = sx * 0.9
            n.pkBox(0.05, 0.2, 0.05, PK.g(.blackMetal), x, h, 0.1)
            n.pkBox(0.5, 0.32, 0.03, PK.g(.plasticBlack), x, h + 0.18, 0.1, r: 0.01)
            n.pkPlane(0.46, 0.28, PK.screen(2, sx > 0 ? 1 : 2, 0x2A6A3A), x, h + 0.34, 0.115, ry: .pi)
        }
        n.pkBox(0.4, 0.02, 0.14, PK.g(.plasticBlack), 0, h, 0.0)
        n.pkCyl(0.04, 0.09, PK.m(0xF4F4F4, 0.4), -1.4, h, -0.1, seg: 10)
        n.pkCyl(0.036, 0.005, PK.m(0x2A1A10, 0.4), -1.4, h + 0.088, -0.1, seg: 10)
        n.pkBox(0.3, 0.07, 0.22, PK.m(0xF48FB1, 0.6), 1.4, h, -0.1)
        for i in 0..<4 {
            let t = n.pkTorus(0.035, 0.014, PK.m(i % 2 == 0 ? 0xE8B87A : 0xF8D7E8, 0.6), 1.33 + Float(i % 2) * 0.1, h + 0.085, -0.15 + Float(i / 2) * 0.1)
            t.eulerAngles.x = .pi / 2
        }
        n.pkBox(0.06, 0.16, 0.04, PK.g(.plasticBlack), -0.6, h, -0.15)
        n.pkBox(0.3, 0.1, 0.02, PK.m(0xF2C230, 0.4), 0, h, -d / 2 + 0.05)
        officeChair(n, 0, d / 2 + 0.7, ry: 0)
    }

    static func lockers(_ n: SCNNode, _ c: FxCtx, _ r: inout PKRand) {
        let w = c.w, d = c.d, h = max(c.h, 1.9)
        let steel = PK.m(0x5E7691, 0.4, 0.4)
        n.pkBox(w, h, d, PK.m(0x2D3A4A, 0.5), 0, 0, 0)
        let cnt = max(2, Int(w / 0.45))
        let dw = w / Float(cnt)
        for i in 0..<cnt {
            let x = -w / 2 + dw * (Float(i) + 0.5)
            n.pkBox(dw - 0.03, h - 0.12, 0.03, steel, x, 0.06, -d / 2 - 0.012)
            n.pkBox(0.03, 0.14, 0.03, PK.g(.chrome), x + dw * 0.3, 1.0, -d / 2 - 0.04)
            if !PK.low { for k in 0..<3 { n.pkBox(dw * 0.5, 0.02, 0.01, PK.g(.plasticBlack), x, h - 0.4 + Float(k) * 0.06, -d / 2 - 0.03) } }
        }
    }

    static func cell(_ n: SCNNode, _ c: FxCtx, _ r: inout PKRand) {
        let w = c.w, d = c.d, h = c.h
        let bar = PK.m(0x30343C, 0.35, 0.7)
        let sp: Float = PK.low ? 0.2 : 0.11
        var x = -w / 2 + 0.05
        while x <= w / 2 {
            n.pkCyl(0.016, h, bar, x, 0, -d / 2, seg: 6)
            x += sp
        }
        var z = -d / 2 + 0.05
        while z <= d / 2 {
            for sx: Float in [-1, 1] { n.pkCyl(0.016, h, bar, sx * w / 2, 0, z, seg: 6) }
            z += sp
        }
        for y: Float in [0.0, 1.0, h - 0.05] {
            n.pkBox(w, 0.05, 0.05, bar, 0, y, -d / 2)
            for sx: Float in [-1, 1] { n.pkBox(0.05, 0.05, d, bar, sx * w / 2, y, 0) }
        }
        n.pkBox(0.06, h, 0.07, bar, 0.5, 0, -d / 2)
        n.pkBox(0.06, h, 0.07, bar, -0.5, 0, -d / 2)
        n.pkBox(0.12, 0.2, 0.08, PK.m(0xF2C230, 0.4), 0.58, 1.0, -d / 2 - 0.04)
        n.pkPlane(1.5, 0.3, PK.sign("DRUNK TANK", bg: 0xF2C230, w: 512, h: 100), 0, 2.15, -d / 2 - 0.05)
        n.pkBox(w - 0.5, 0.4, 0.5, PK.g(.stone), 0, 0, d / 2 - 0.3)
        n.pkBox(w - 0.55, 0.06, 0.45, PK.m(0x6B8F71, 0.9), 0, 0.4, d / 2 - 0.3)
        n.pkBox(0.4, 0.35, 0.3, PK.g(.plasticWhite), -w / 2 + 0.4, 0, -d / 2 + 0.5)
        n.pkCyl(0.14, 0.04, PK.g(.plasticWhite), -w / 2 + 0.4, 0.35, -d / 2 + 0.5, seg: 10)
    }

    static func toyBin(_ n: SCNNode, _ c: FxCtx, _ r: inout PKRand) {
        let w = c.w, d = c.d, h = c.h
        let crate = PK.m(c.accent, 0.5)
        n.pkBox(w, 0.08, d, PK.g(.woodDark), 0, 0, 0)
        n.pkBox(w, h * 0.7, 0.06, crate, 0, 0.05, -d / 2 + 0.03, r: 0.015)
        n.pkBox(w, h * 0.7, 0.06, crate, 0, 0.05, d / 2 - 0.03, r: 0.015)
        for sx: Float in [-1, 1] { n.pkBox(0.06, h * 0.7, d, crate, sx * (w / 2 - 0.03), 0.05, 0, r: 0.015) }
        n.pkBox(w - 0.1, 0.4, d - 0.1, PK.m(0x222222, 0.9), 0, 0.05, 0)
        let cnt = PK.low ? 8 : 20
        for _ in 0..<cnt {
            let col = r.pick(PK.candy + PK.product)
            let rad = r.range(0.12, 0.19)
            let x = r.range(-w / 2 + 0.25, w / 2 - 0.25), z = r.range(-d / 2 + 0.25, d / 2 - 0.25)
            let y = 0.45 + r.range(0, 0.18)
            n.pkSph(rad, PK.m(col, 0.9), x, y, z, seg: 8)
            n.pkSph(rad * 0.4, PK.m(col, 0.9), x - rad * 0.6, y + rad * 0.9, z, seg: 6)
            n.pkSph(rad * 0.4, PK.m(col, 0.9), x + rad * 0.6, y + rad * 0.9, z, seg: 6)
        }
        for _ in 0..<4 {
            n.pkBox(0.14, 0.14, 0.14, PK.m(r.pick(PK.product), 0.4), r.range(-w / 2 + 0.3, w / 2 - 0.3), 0.55, r.range(-d / 2 + 0.2, d / 2 - 0.2), ry: r.range(0, 1.5))
        }
    }

    static func petTanks(_ n: SCNNode, _ c: FxCtx, _ r: inout PKRand) {
        let w = c.w, d = c.d
        n.pkBox(w, 0.5, d, PK.m(0x1D2A38, 0.5), 0, 0, 0)
        n.pkBox(w, 2.2, 0.05, PK.m(0x14202C, 0.6), 0, 0, d / 2 - 0.03)
        n.pkBox(w, 0.12, d + 0.02, PK.m(c.accent, 0.4), 0, 2.1, 0)
        let rows = PK.low ? 2 : 3
        let cnt = max(1, Int(w / 1.05))
        let seg = w / Float(cnt)
        for row in 0..<rows {
            let y = 0.52 + Float(row) * 0.52
            n.pkBox(w, 0.03, d, PK.m(0x2A3A4C, 0.5), 0, y - 0.02, 0)
            for i in 0..<cnt {
                let x = -w / 2 + seg * (Float(i) + 0.5)
                n.pkBox(seg - 0.04, 0.46, d - 0.08, PK.g(.glass), x, y, -0.01)
                n.pkPlane(seg - 0.08, 0.42, PK.glow(0x2AA8D8, 0.5), x, y + 0.23, d / 2 - 0.08)
                n.pkBox(seg - 0.08, 0.05, d - 0.12, PK.m(0xD9C28F, 0.9), x, y, -0.01)
                n.pkBox(seg - 0.06, 0.02, 0.1, PK.glow(0xFFFFFF, 0.8), x, y + 0.46, -d / 2 + 0.1)
                if !PK.low {
                    n.pkBox(0.03, r.range(0.15, 0.28), 0.03, PK.m(0x2E9E4E, 0.8), x + r.range(-0.3, 0.3), y + 0.05, d / 2 - 0.15)
                    n.pkSph(0.06, PK.g(.stone), x + r.range(-0.3, 0.3), y + 0.08, 0.03, sy: 0.7, seg: 6)
                }
                for _ in 0..<(PK.low ? 1 : 3) {
                    let fx = x + r.range(-seg / 2 + 0.12, seg / 2 - 0.12)
                    let fy = y + r.range(0.12, 0.38)
                    let fz = r.range(-0.1, 0.1)
                    let fc: UInt32 = r.pick([0xFF7A1A, 0xFFD23F, 0x3DB8FF, 0xFF4D6D])
                    n.pkSph(0.035, PK.m(fc, 0.3), fx, fy, fz, sx: 1.7, seg: 6)
                    n.pkSph(0.02, PK.m(fc, 0.3), fx + 0.07, fy, fz, sy: 1.5, seg: 5)
                }
            }
        }
    }

    static func guitarWall(_ n: SCNNode, _ c: FxCtx, _ r: inout PKRand) {
        let w = c.w, d = c.d
        n.pkBox(w, 2.2, 0.05, PK.m(PK.shade(c.accent, 0.35), 0.8), 0, 0, d / 2 - 0.03)
        n.pkBox(w, 0.12, d, PK.m(c.accent, 0.4), 0, 2.08, 0)
        let cols: [UInt32] = [0xD2691E, 0xC62828, 0x111111, 0x1565C0, 0xE8D3A2, 0xF2C230]
        let step: Float = PK.low ? 0.9 : 0.5
        var x = -w / 2 + 0.3
        var row = 0
        while x < w / 2 - 0.2 {
            let col = PK.m(r.pick(cols), 0.3)
            let y: Float = (row % 2 == 0) ? 0.12 : 0.95
            let z = d / 2 - 0.1
            let wood = PK.m(0x5A3A1E, 0.6)
            n.pkSph(0.17, col, x, y + 0.18, z, sx: 1, sy: 1.05, sz: 0.2, seg: 10)
            n.pkSph(0.13, col, x, y + 0.42, z, sx: 1, sy: 0.9, sz: 0.2, seg: 10)
            n.pkCyl(0.055, 0.01, PK.m(0x0A0A0A, 0.5), x, y + 0.22, z - 0.04, rx: .pi / 2, seg: 10)
            n.pkBox(0.05, 0.5, 0.04, wood, x, y + 0.5, z)
            n.pkBox(0.07, 0.14, 0.03, PK.m(0x1A1A1A, 0.5), x, y + 0.98, z)
            x += step
            row += 1
        }
    }
}
