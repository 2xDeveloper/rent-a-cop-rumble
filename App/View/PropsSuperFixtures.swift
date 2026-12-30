import SceneKit
import UIKit

// Supermarket fixture models: grocery gondola runs with products per aisle, endcaps, produce tables, coolers and freezers,
// deli/bakery cases, checkout lanes, pharmacy counter, wine racks, TV wall, garden shelves. Local frame as MallPropsFixtures:
// centered on x/z, floor y = 0, front faces local -z, w = width across the front, d = depth.

enum PSFix {
    static let aisleColors: [UInt32] = [0xF28C28, 0xE53935, 0x1E88E5, 0x43A047, 0x8E24AA, 0xC0392B, 0xD84315, 0x42A5F5, 0x00897B, 0xEC407A, 0x6D4C41, 0xFFB300, 0xD9A066]
    static let pastel: [UInt32] = [0xA7D8F0, 0xF6C1D1, 0xFFF1A8, 0xB9E6C1, 0xD7C4F0, 0xFFFFFF]
    static let levelY: [Float] = [0.16, 0.66, 1.06, 1.46, 1.8]
    static let levelMaxH: [Float] = [0.46, 0.36, 0.36, 0.3, 0.24]

    static func build(_ f: Fixture, w: Float, d: Float, accent: UInt32, store: StoreKind, storeVariant: UInt8, seed: UInt32) -> SCNNode? {
        var r = PKRand(seed &+ 991)
        let v = Int(f.variant)
        let n = SCNNode()
        switch f.kind {
        case .aisleShelf: aisleRun(n, len: w, d: d, aisle: v, &r)
        case .endcap: endcap(n, w: w, d: d, aisle: v, &r)
        case .produceTable:
            if v == 4 { leafyRack(n, w: w, d: d, &r) } else if v == 6 { plantBench(n, w: w, d: d, &r) } else { produceTable(n, w: w, d: d, variant: v, &r) }
        case .freezerCase: v == 0 ? freezerWall(n, w: w, d: d, &r) : chestFreezer(n, w: w, d: d, &r)
        case .fridgeWall: multiDeck(n, w: w, d: d, double: v == 1, &r)
        case .deliCase: deliCase(n, w: w, d: d, meat: v == 1, &r)
        case .bakeryCase: bakeryCase(n, w: w, d: d, island: v == 1, &r)
        case .checkoutLane: checkoutLane(n, w: w, d: d, number: v, &r)
        case .pharmacyCounter: pharmacyCounter(n, w: w, d: d, &r)
        case .wineRack: wineRack(n, w: w, d: d, island: v == 1, &r)
        case .wallShelf where store == .grocery && v == 1: tvWall(n, w: w, d: d, &r)
        case .shelf where store == .grocery && v == 7: gardenShelf(n, w: w, d: d, &r)
        default: return nil
        }
        return n
    }

    // MARK: gondola runs

    private static func item(_ n: SCNNode, _ a: Int, _ x: Float, _ lvl: Int, _ z: Float, _ side: Float, _ maxW: Float, _ r: inout PKRand) -> Float {
        let y = levelY[lvl], mh = levelMaxH[lvl]
        let fz = z + side * 0.26
        func bx(_ w: Float, _ h: Float, _ dp: Float, _ col: UInt32, stripe: Bool = false) -> Float {
            let ww = min(w, maxW), hh = min(h, mh)
            n.pkBox(ww * 0.92, hh, dp, PK.m(col, 0.5), x + ww / 2, y, z)
            if stripe && !PK.low {
                let c2: UInt32 = r.f() < 0.5 ? 0xFFFFFF : 0x1B1B1F
                n.pkBox(ww * 0.7, hh * 0.32, 0.012, PK.m(c2, 0.6), x + ww / 2, y + hh * 0.34, fz)
            }
            return ww
        }
        func cyl(_ rad: Float, _ h: Float, _ col: UInt32) -> Float {
            let hh = min(h, mh)
            n.pkCyl(rad, hh, PK.m(col, 0.35), x + rad, y, z, seg: 8)
            return rad * 2.1
        }
        let bright = PK.product + PK.candy
        switch a {
        case 0: return bx(r.range(0.2, 0.3), r.range(0.28, 0.36), 0.2, r.pick(bright), stripe: true)
        case 1: return bx(r.range(0.32, 0.46), r.range(0.28, 0.4), 0.18, r.pick(bright), stripe: true)
        case 2:
            if lvl < 2 { return bx(0.5, 0.24, 0.4, r.pick([0xD32F2F, 0x1565C0, 0x2E7D32, 0xB0BEC5, 0xF57F17])) }
            return cyl(0.05, 0.3, r.pick([0x3E2723, 0x2E7D32, 0xF57F17, 0x1565C0, 0xD32F2F])) + 0.03
        case 3:
            if r.f() < 0.5 { return bx(r.range(0.18, 0.26), 0.3, 0.16, r.pick([0x1E88E5, 0x43A047, 0xFB8C00, 0xFDD835, 0xFFFFFF])) }
            return cyl(0.05, 0.28, r.pick([0x00ACC1, 0x8BC34A, 0xEC407A, 0xFFFFFF]))
        case 4:
            if lvl < 2 { return bx(r.range(0.42, 0.5), 0.46, 0.2, r.pick([0xC62828, 0x1565C0, 0x2E7D32, 0xF9A825, 0x5D4037]), stripe: true) }
            return bx(r.range(0.4, 0.6), 0.11, 0.3, r.pick([0xEF6C00, 0x6D4C41, 0x00897B, 0xC62828]))
        case 5:
            let w = bx(r.range(0.38, 0.6), 0.12, 0.3, r.pick([0xC62828, 0x2E7D32, 0xF9A825, 0x1565C0, 0xEF6C00, 0x8D6E63]))
            n.pkBox(w * 0.9, 0.012, 0.28, PK.m(0xCFD8DC, 0.3, 0.5), x + w / 2, y + 0.12, z)
            return w
        case 6:
            if r.f() < 0.4 { return cyl(0.05, 0.16, r.pick([0xB71C1C, 0x6D4C41, 0xE65100])) + 0.02 }
            return bx(r.range(0.3, 0.4), 0.3, 0.1, r.pick([0xD32F2F, 0xF9A825, 0xFFFFFF, 0x2E7D32]), stripe: true)
        case 7: return bx(r.range(0.45, 0.55), lvl == 0 ? 0.44 : 0.34, 0.26, r.pick(pastel), stripe: true)
        case 8: return bx(r.range(0.55, 0.65), lvl == 0 ? 0.44 : 0.34, 0.3, r.pick([0xFFFFFF, 0x90CAF9, 0xA5D6A7, 0xFFF59D]), stripe: true)
        case 9: return bx(r.range(0.18, 0.26), r.range(0.16, 0.24), 0.1, r.pick(bright))
        case 10:
            if r.f() < 0.35 { return cyl(0.075, 0.2, r.pick([0x4E342E, 0xB71C1C, 0x1B5E20, 0x37474F])) + 0.03 }
            return bx(r.range(0.2, 0.3), 0.16, 0.12, r.pick([0x6D4C41, 0x2E7D32, 0xC62828, 0xF9A825]))
        case 11:
            if lvl >= 3 && r.f() < 0.3 { n.pkSph(0.1, PK.m(r.pick(PK.candy), 0.3), x + 0.11, y + 0.14, z, seg: 6); return 0.24 }
            return bx(r.range(0.22, 0.3), 0.2, 0.14, r.pick(PK.candy), stripe: true)
        default:
            let w = bx(r.range(0.28, 0.34), 0.14, 0.26, r.pick([0xC49A6C, 0xE3C79A, 0x8D6E63, 0xF5E6C8, 0xD7A86E]))
            return w
        }
    }

    static func aisleRun(_ n: SCNNode, len: Float, d: Float, aisle a: Int, _ r: inout PKRand) {
        let col = aisleColors[min(a, aisleColors.count - 1)]
        let steel = PK.m(0xC9CDD2, 0.45, 0.4), plank = PK.m(0xE8E9EC, 0.5)
        n.pkBox(len, 0.13, d, PK.m(PK.shade(col, 0.7), 0.5), 0, 0, 0)
        n.pkBox(len, 2.1, 0.04, steel, 0, 0, 0)
        for sx: Float in [-1, 1] { n.pkBox(0.06, 2.1, d, steel, sx * (len / 2 - 0.03), 0, 0) }
        var ux = -len / 2 + 2.4
        while ux < len / 2 - 0.5 { n.pkBox(0.035, 2.1, d, steel, ux, 0, 0); ux += 2.4 }
        n.pkBox(len + 0.06, 0.05, d + 0.04, PK.m(col, 0.4), 0, 2.1, 0)
        for lvl in 0..<5 { n.pkBox(len - 0.1, 0.03, d - 0.02, plank, 0, levelY[lvl] - 0.03, 0) }
        let k: Float = PK.low ? 1.7 : 1
        let tagCols: [UInt32] = [0xFFD400, 0xFFD400, 0xE53935]
        for side: Float in [-1, 1] {
            let z = side * (d / 2 - 0.34)
            for lvl in 0..<5 {
                var x = -len / 2 + 0.1
                let end = len / 2 - 0.1
                var sinceTag: Float = 0
                while x < end - 0.08 {
                    let used = item(n, a, x, lvl, z, side, (end - x) * 1.0, &r) * k * (k > 1 ? 1 : 1)
                    x += max(used, 0.06)
                    sinceTag += used
                    if sinceTag > 1.4 {
                        n.pkBox(0.1, 0.055, 0.012, PK.m(r.pick(tagCols), 0.5), x - 0.1, levelY[lvl] - 0.075, side * (d / 2 - 0.02))
                        sinceTag = 0
                    }
                }
                n.pkBox(len - 0.12, 0.04, 0.012, PK.m(0xF4F4F4, 0.5), 0, levelY[lvl] - 0.07, side * (d / 2 - 0.02))
            }
        }
    }

    static func endcap(_ n: SCNNode, w: Float, d: Float, aisle a: Int, _ r: inout PKRand) {
        let col = aisleColors[min(a, aisleColors.count - 1)]
        n.pkBox(w, 0.14, d, PK.g(.woodLight), 0, 0, 0)
        let pal: [UInt32] = a == 2 ? [0xD32F2F, 0x1565C0, 0x2E7D32] : (a == 8 ? [0xFFFFFF, 0x90CAF9] : PK.product)
        for tier in 0..<3 {
            let cols = tier == 0 ? 4 : (tier == 1 ? 3 : 2)
            let cw = (w - 0.1) / Float(cols)
            for c in 0..<cols {
                let x = -w / 2 + 0.05 + cw * (Float(c) + 0.5)
                n.pkBox(cw * 0.92, 0.3, d - 0.12, PK.m(r.pick(pal), 0.5), x, 0.14 + Float(tier) * 0.31, 0)
                if tier == 0 || r.f() < 0.5 { n.pkBox(cw * 0.6, 0.1, 0.012, PK.m(0xFFFFFF, 0.6), x, 0.2 + Float(tier) * 0.31, -d / 2 + 0.05) }
            }
        }
        let txt = ["ROLLBACK", "2 FOR $5", "BIG SALE", "$1 EACH", "NEW!"][a % 5]
        n.pkBox(0.03, 0.5, 0.03, PK.g(.chrome), 0, 1.15, -d / 2 + 0.1)
        n.pkPlane(1.0, 0.36, PK.sign(txt, bg: a % 2 == 0 ? 0xE53935 : 0xFFD400, w: 256, h: 92), 0, 1.78, -d / 2 + 0.1)
        n.pkBox(1.05, 0.03, 0.03, PK.m(col, 0.4), 0, 1.58, -d / 2 + 0.1)
    }

    // MARK: produce, plants

    static func produceTable(_ n: SCNNode, w: Float, d: Float, variant: Int, _ r: inout PKRand) {
        let wood = PK.g(.woodDark), crateC = PK.m(0xA9794B, 0.8)
        n.pkBox(w, 0.5, d - 0.2, PK.m(0x6B4A2E, 0.8), 0, 0, 0)
        n.pkBox(w + 0.06, 0.06, d, wood, 0, 0.5, 0)
        let sets: [[UInt32]] = [[0xD32F2F, 0x8BC34A, 0xF9A825, 0xC62828], [0x2E7D32, 0xEF6C00, 0xD32F2F, 0xFBC02D, 0x66BB6A],
                                [0xFDD835, 0x3F51B5, 0xE53935, 0xFDD835], [0xFB8C00, 0xFDD835, 0x7CB342, 0xFB8C00]]
        let pal = sets[variant % 4]
        let cnt = max(1, Int(w / 0.82))
        let cw = w / Float(cnt)
        for i in 0..<cnt {
            for row in 0..<2 {
                let x = -w / 2 + cw * (Float(i) + 0.5)
                let z = (Float(row) - 0.5) * (d - 0.2) * 0.5 - 0.0
                let col = r.pick(pal)
                n.pkBox(cw * 0.9, 0.16, 0.64, crateC, x, 0.56, z)
                n.pkSph(0.3, PK.m(col, 0.55), x, 0.72, z, sx: cw * 1.4, sy: 0.5, sz: 1.0, seg: 7)
                if !PK.low {
                    for _ in 0..<3 { n.pkSph(0.065, PK.m(col, 0.4), x + r.range(-0.22, 0.22), 0.9 + r.range(-0.02, 0.03), z + r.range(-0.18, 0.18), seg: 5) }
                }
            }
        }
        n.pkBox(0.03, 0.5, 0.03, PK.g(.chrome), -w / 2 + 0.3, 0.56, 0)
        n.pkBox(0.34, 0.16, 0.02, PK.m(0xFFEB3B, 0.5), -w / 2 + 0.3, 1.05, -0.02)
    }

    static func leafyRack(_ n: SCNNode, w: Float, d: Float, _ r: inout PKRand) {
        n.pkBox(w, 1.7, 0.1, PK.m(0x37474F, 0.5), 0, 0, d / 2 - 0.05)
        for t in 0..<4 {
            let y = 0.2 + Float(t) * 0.38
            n.pkBox(w, 0.04, d, PK.g(.brushedSteel), 0, y, 0)
            var x = -w / 2 + 0.2
            while x < w / 2 - 0.2 {
                n.pkSph(0.17, PK.m(r.pick([0x2E7D32, 0x66BB6A, 0x1B5E20, 0x9CCC65, 0x7B1FA2]), 0.7), x, y + 0.2, 0, sx: 1.3, sy: 0.85, sz: 1.2, seg: 6)
                x += 0.4
            }
        }
        n.pkCyl(0.02, w, PK.g(.chrome), 0, 1.7, -d / 2 + 0.1, rz: .pi / 2, seg: 6)
        n.pkBox(w, 0.06, d + 0.04, PK.m(0x2E7D32, 0.4), 0, 1.7, 0)
    }

    static func plantBench(_ n: SCNNode, w: Float, d: Float, _ r: inout PKRand) {
        n.pkBox(w, 0.08, d, PK.g(.woodLight), 0, 0.72, 0)
        for sx: Float in [-1, 1] { n.pkBox(0.08, 0.72, d - 0.1, PK.g(.blackMetal), sx * (w / 2 - 0.2), 0, 0) }
        var x = -w / 2 + 0.3
        while x < w / 2 - 0.2 {
            for row in 0..<2 {
                let z = (Float(row) - 0.5) * 0.5
                n.pkCone(0.15, 0.1, 0.2, PK.m(0xB5651D, 0.8), x, 0.8, z, seg: 8)
                n.pkSph(0.17, PK.m(r.pick([0x388E3C, 0x66BB6A, 0x2E7D32]), 0.7), x, 1.08, z, sy: 0.9, seg: 6)
                if r.f() < 0.65 { n.pkSph(0.06, PK.m(r.pick([0xE53935, 0xFDD835, 0xEC407A, 0xFFFFFF, 0x8E24AA]), 0.4), x + r.range(-0.1, 0.1), 1.2, z + r.range(-0.1, 0.1), seg: 5) }
            }
            x += 0.38
        }
    }

    // MARK: coolers

    static func freezerWall(_ n: SCNNode, w: Float, d: Float, _ r: inout PKRand) {
        n.pkBox(w, 2.2, 0.2, PK.m(0x2A2F36, 0.5, 0.3), 0, 0, d / 2 - 0.1)
        n.pkBox(w, 0.16, d, PK.m(0xE6E9EE, 0.5), 0, 0, 0)
        n.pkBox(w, 0.28, d, PK.m(0xE6E9EE, 0.4), 0, 1.95, 0)
        n.pkBox(w - 0.1, 0.06, 0.03, PK.glow(0xDDF1FF, 1.2), 0, 1.99, -d / 2 + 0.03)
        n.pkBox(w - 0.1, 1.74, 0.02, PK.glow(0xDDF1FF, 0.9), 0, 0.2, d / 2 - 0.22)
        let nd = max(1, Int(w / 0.82))
        let dw = w / Float(nd)
        let pal: [UInt32] = [0xFFFFFF, 0x90CAF9, 0xF48FB1, 0xFFE082, 0xA5D6A7, 0xE53935, 0x1E88E5]
        for i in 0..<nd {
            let x = -w / 2 + dw * (Float(i) + 0.5)
            for s in 0..<4 {
                let y = 0.26 + Float(s) * 0.43
                n.pkBox(dw - 0.06, 0.02, d - 0.35, PK.g(.brushedSteel), x, y - 0.02, 0.08)
                for c in 0..<3 {
                    n.pkBox((dw - 0.12) / 3 * 0.92, r.range(0.22, 0.34), 0.3, PK.m(r.pick(pal), 0.45), x + (Float(c) - 1) * (dw - 0.12) / 3, y, 0.08)
                }
            }
            n.pkBox(0.03, 0.5, 0.035, PK.g(.chrome), x + dw / 2 - 0.08, 0.9, -d / 2 + 0.08)
            n.pkBox(0.04, 1.8, 0.05, PK.g(.blackMetal), x + dw / 2, 0.17, -d / 2 + 0.12)
        }
    }

    static func chestFreezer(_ n: SCNNode, w: Float, d: Float, _ r: inout PKRand) {
        n.pkBox(w, 0.8, d, PK.m(0xEEF1F4, 0.4), 0, 0, 0)
        n.pkBox(w - 0.1, 0.04, d - 0.1, PK.glow(0xBFE0FF, 0.5), 0, 0.78, 0)
        let pal: [UInt32] = [0xFFFFFF, 0x90CAF9, 0xF48FB1, 0xFFE082, 0xA5D6A7, 0xE53935, 0x1E88E5, 0xFF8A65]
        var x = -w / 2 + 0.2
        while x < w / 2 - 0.25 {
            for z: Float in [-0.32, 0.32] { n.pkBox(0.34, 0.14, 0.5, PK.m(r.pick(pal), 0.45), x, 0.8, z) }
            x += 0.42
        }
        n.pkBox(w + 0.04, 0.05, d + 0.04, PK.g(.brushedSteel), 0, 0.77, 0)
        n.pkBox(w - 0.08, 0.04, d - 0.08, PK.g(.glass), 0, 0.97, 0)
        n.pkBox(w + 0.04, 0.1, 0.04, PK.m(0x1565C0, 0.4), 0, 0.8, -d / 2)
        n.pkBox(w + 0.04, 0.1, 0.04, PK.m(0x1565C0, 0.4), 0, 0.8, d / 2)
    }

    static func multiDeck(_ n: SCNNode, w: Float, d: Float, double: Bool, _ r: inout PKRand) {
        let steel = PK.g(.brushedSteel)
        if double { n.pkBox(w, 1.9, 0.08, PK.m(0xDDE6EE, 0.5), 0, 0.1, 0) } else { n.pkBox(w, 2.2, 0.1, PK.m(0xDDE6EE, 0.5), 0, 0, d / 2 - 0.05) }
        n.pkBox(w, 0.16, d, PK.m(0xC9D3DC, 0.5), 0, 0, 0)
        n.pkBox(w, 0.24, d + 0.02, PK.m(0xF2F6FA, 0.4), 0, double ? 1.95 : 1.96, 0)
        let sides: [Float] = double ? [-1, 1] : [-1]
        for s in sides {
            let zc = s * (double ? d / 2 - 0.3 : 0)
            n.pkBox(w - 0.1, 0.05, 0.03, PK.glow(0xEAF7FF, 1.3), 0, 1.9, s * (d / 2 - 0.03))
            for t in 0..<4 {
                let y = 0.26 + Float(t) * 0.44
                n.pkBox(w - 0.06, 0.02, double ? d / 2 - 0.1 : d - 0.2, steel, 0, y - 0.02, double ? zc * 0.8 : 0.05)
                var x = -w / 2 + 0.1
                while x < w / 2 - 0.2 {
                    let kind = r.i(4)
                    let zz = double ? zc * 0.9 : 0.1
                    if kind == 0 {
                        n.pkBox(0.17, 0.26, 0.15, PK.m(0xFAFAFA, 0.4), x, y, zz)
                        n.pkBox(0.1, 0.05, 0.1, PK.m(r.pick([0x1E88E5, 0xD32F2F, 0x43A047, 0xFDD835]), 0.4), x, y + 0.26, zz)
                        x += 0.2
                    } else if kind == 1 {
                        n.pkBox(0.3, 0.12, 0.22, PK.m(r.pick(PK.candy), 0.5), x, y, zz)
                        x += 0.32
                    } else if kind == 2 {
                        n.pkBox(0.34, 0.1, 0.24, PK.m(r.pick([0xF5E6C8, 0xE8D3A8, 0xFFFFFF]), 0.5), x, y, zz)
                        x += 0.36
                    } else {
                        n.pkBox(0.22, 0.3, 0.15, PK.m(r.pick([0xFAFAFA, 0xFFF59D, 0xFFE0B2]), 0.45), x, y, zz)
                        x += 0.24
                    }
                }
            }
        }
    }

    // MARK: service cases

    static func deliCase(_ n: SCNNode, w: Float, d: Float, meat: Bool, _ r: inout PKRand) {
        n.pkBox(w, 0.9, d, PK.m(meat ? 0xE9ECEF : 0xEFE6D2, 0.4), 0, 0, 0)
        n.pkBox(w, 0.1, d + 0.06, PK.g(.brushedSteel), 0, 0.9, 0)
        n.pkBox(w, 0.06, 0.04, PK.glow(meat ? 0xFF8A80 : 0xFFE0A0, 0.9), 0, 0.2, -d / 2 - 0.01)
        let pal: [UInt32] = meat ? [0xB71C1C, 0xD32F2F, 0xEF9A9A, 0x8D6E63, 0xF48FB1] : [0xE57373, 0xFFD54F, 0xA1887F, 0xFFF59D, 0xEF9A9A, 0xFF8A65]
        var x = -w / 2 + 0.3
        while x < w / 2 - 0.3 {
            n.pkBox(0.42, 0.04, 0.46, PK.g(.brushedSteel), x, 1.0, -0.12)
            for k in 0..<3 { n.pkBox(0.12, 0.1, 0.34, PK.m(r.pick(pal), 0.4), x - 0.13 + Float(k) * 0.13, 1.04, -0.12) }
            n.pkBox(0.1, 0.07, 0.01, PK.m(0xFFFFFF, 0.5), x, 1.0, -d / 2 + 0.09)
            x += 0.5
        }
        n.pkBox(w, 0.38, 0.02, PK.g(.glass), 0, 1.04, -d / 2 + 0.08)
        n.pkBox(w, 0.02, d - 0.2, PK.g(.glass), 0, 1.44, -0.05)
        for sx: Float in [-1, 1] { n.pkBox(0.03, 0.42, d - 0.2, PK.g(.chrome), sx * (w / 2 - 0.05), 1.02, -0.05) }
        n.pkBox(w, 0.04, 0.5, PK.g(.brushedSteel), 0, 1.0, d / 2 - 0.25)
        n.pkBox(0.45, 0.35, 0.4, PK.m(0x1A1A1A, 0.5), w / 2 - 1.0, 1.04, d / 2 - 0.3)
    }

    static func bakeryCase(_ n: SCNNode, w: Float, d: Float, island: Bool, _ r: inout PKRand) {
        let wood = PK.m(0xC49A6C, 0.6)
        n.pkBox(w, island ? 0.78 : 0.95, d, wood, 0, 0, 0)
        n.pkBox(w + 0.06, 0.05, d + 0.06, PK.g(.woodDark), 0, island ? 0.78 : 0.95, 0)
        n.pkBox(w, 0.08, 0.03, PK.glow(0xFFD9A0, 0.9), 0, 0.15, -d / 2 - 0.01)
        let top: Float = island ? 0.83 : 1.0
        var x = -w / 2 + 0.3
        while x < w / 2 - 0.25 {
            let t = r.i(4)
            let z = r.range(-d / 2 + 0.4, d / 2 - 0.4)
            if t == 0 {
                n.pkCyl(0.17, 0.12, PK.m(0xF8BBD0, 0.5), x, top, z, seg: 10)
                n.pkSph(0.05, PK.m(0xD32F2F, 0.4), x, top + 0.14, z, seg: 5)
            } else if t == 1 {
                for k in 0..<3 { n.pkCyl(0.06, 0.04, PK.m(r.pick([0xF48FB1, 0x6D4C41, 0xFFF59D, 0xFFFFFF]), 0.5), x + Float(k - 1) * 0.12, top, z, seg: 8) }
            } else if t == 2 {
                for k in 0..<3 { n.pkBox(0.34, 0.07, 0.07, PK.m(0xD7A86E, 0.6), x, top + Float(k) * 0.07, z - 0.08 + Float(k) * 0.08) }
            } else {
                n.pkSph(0.1, PK.m(0xE3A857, 0.5), x, top + 0.06, z, sx: 1.3, sy: 0.6, seg: 6)
                n.pkSph(0.1, PK.m(0xE3A857, 0.5), x + 0.18, top + 0.06, z + 0.05, sx: 1.3, sy: 0.6, seg: 6)
            }
            x += 0.5
        }
        n.pkBox(w, 0.36, 0.02, PK.g(.glass), 0, top, -d / 2 + 0.06)
        n.pkBox(w, 0.02, d - 0.12, PK.g(.glass), 0, top + 0.36, 0)
        if island { n.pkBox(w, 0.36, 0.02, PK.g(.glass), 0, top, d / 2 - 0.06) }
    }

    static func checkoutLane(_ n: SCNNode, w: Float, d: Float, number: Int, _ r: inout PKRand) {
        let lam = PK.m(0xDCE1E6, 0.45), blue = PK.m(0x1E5AA8, 0.4)
        let z0 = -d / 2
        // conveyor + body
        n.pkBox(0.62, 0.84, 3.5, lam, -0.18, 0, z0 + 0.7 + 1.75)
        n.pkBox(0.5, 0.03, 3.4, PK.m(0x1B1C1F, 0.9), -0.18, 0.85, z0 + 0.7 + 1.75)
        for sx: Float in [-1, 1] { n.pkBox(0.04, 0.1, 3.5, PK.g(.brushedSteel), -0.18 + sx * 0.28, 0.84, z0 + 0.7 + 1.75) }
        n.pkBox(0.64, 0.1, 3.52, blue, -0.18, 0.1, z0 + 0.7 + 1.75)
        // cashier pod
        n.pkBox(0.5, 0.96, 1.2, lam, 0.32, 0, z0 + 3.0)
        n.pkBox(0.52, 0.05, 1.22, PK.g(.tileDark), 0.32, 0.96, z0 + 3.0)
        n.pkBox(0.2, 0.012, 0.3, PK.glow(0x44FF88, 0.9), 0.32, 1.02, z0 + 2.75)
        n.pkBox(0.3, 0.22, 0.04, PK.g(.plasticBlack), 0.34, 1.12, z0 + 3.35, rx: -0.25)
        n.pkPlane(0.26, 0.18, PK.screen(3, number, 0x1E5AA8), 0.34, 1.25, z0 + 3.31, rx: 0.0)
        // card reader on a stalk
        n.pkBox(0.03, 0.25, 0.03, PK.g(.blackMetal), 0.1, 1.0, z0 + 2.2)
        n.pkBox(0.14, 0.04, 0.1, PK.g(.plasticBlack), 0.1, 1.25, z0 + 2.2, rx: -0.4)
        n.pkBox(0.1, 0.012, 0.06, PK.glow(0x66E0FF, 0.9), 0.1, 1.275, z0 + 2.2, rx: -0.4)
        // bagging carousel
        n.pkCyl(0.03, 0.6, PK.g(.chrome), -0.15, 0.85, z0 + 4.15, seg: 6)
        n.pkTorus(0.2, 0.012, PK.g(.chrome), -0.15, 1.3, z0 + 4.15)
        for k in 0..<4 { n.pkBox(0.12, 0.2, 0.04, PK.m(k % 2 == 0 ? 0xFFFFFF : 0xE8E8E8, 0.6), -0.15 + cos(Float(k) * 1.57) * 0.2, 1.1, z0 + 4.15 + sin(Float(k) * 1.57) * 0.2) }
        // candy + gum rack at the customer end
        n.pkBox(0.55, 1.05, 0.22, PK.m(0x2A2F3A, 0.5), 0.3, 0, z0 + 0.15)
        for row in 0..<4 {
            for c in 0..<3 { n.pkBox(0.14, 0.16, 0.12, PK.m(r.pick(PK.candy + PK.product), 0.4), 0.14 + Float(c) * 0.17, 0.22 + Float(row) * 0.2, z0 + 0.0) }
        }
        n.pkBox(0.5, 0.04, 0.5, PK.m(0x1E5AA8, 0.4), 0.3, 1.05, z0 + 0.2)
        // lane light pole with the lane number
        n.pkBox(0.05, 3.1, 0.05, PK.g(.blackMetal), 0.5, 0, d / 2 - 0.1)
        let num = PK.sign("\(number)", bg: 0x1E7A3C, fg: 0xFFFFFF, w: 96, h: 96, border: true, glow: 1.1)
        n.pkBox(0.6, 0.6, 0.08, PK.g(.plasticBlack), 0.5, 2.9, d / 2 - 0.1)
        n.pkPlane(0.52, 0.52, num, 0.5, 3.2, d / 2 - 0.15)
        n.pkPlane(0.52, 0.52, num, 0.5, 3.2, d / 2 - 0.05, ry: .pi)
        n.pkBox(0.12, 0.12, 0.12, PK.glow(0x44FF88, 1.5), 0.5, 3.52, d / 2 - 0.1)
    }

    static func pharmacyCounter(_ n: SCNNode, w: Float, d: Float, _ r: inout PKRand) {
        n.pkBox(w, 1.0, d, PK.m(0xF3F3F6, 0.4), 0, 0, 0)
        n.pkBox(w + 0.08, 0.05, d + 0.1, PK.g(.marble), 0, 1.0, 0)
        n.pkBox(w, 0.1, 0.03, PK.glow(0xE53935, 0.9), 0, 0.14, -d / 2 - 0.01)
        n.pkBox(w, 0.9, 0.02, PK.g(.glass), 0, 1.05, d / 2 - 0.1)
        n.pkBox(0.45, 0.35, 0.3, PK.g(.plasticBlack), -0.5, 1.05, 0.0)
        for k in 0..<4 { n.pkCyl(0.04, 0.1, PK.m(0xFF8F00, 0.4), 0.2 + Float(k) * 0.12, 1.05, 0.05, seg: 6) }
        n.pkPlane(1.2, 0.3, PK.sign("PHARMACY", bg: 0xD22B2B, w: 384, h: 96), 0, 2.45, 0.2)
        n.pkBox(0.04, 1.3, 0.04, PK.g(.chrome), -w / 2 + 0.1, 1.05, d / 2 - 0.1)
    }

    static func wineRack(_ n: SCNNode, w: Float, d: Float, island: Bool, _ r: inout PKRand) {
        if island {
            n.pkBox(w, 0.9, d, PK.g(.woodDark), 0, 0, 0)
            var x = -w / 2 + 0.15
            while x < w / 2 - 0.1 { n.pkCyl(0.04, 0.28, PK.m(r.pick([0x1B5E20, 0x4E342E, 0x7B1FA2, 0xB71C1C]), 0.3), x, 0.9, 0, seg: 6); x += 0.12 }
            return
        }
        n.pkBox(w, 2.1, d, PK.g(.woodDark), 0, 0, 0)
        for row in 0..<7 {
            let y = 0.2 + Float(row) * 0.27
            var x = -w / 2 + 0.12
            while x < w / 2 - 0.1 {
                n.pkCyl(0.038, 0.28, PK.m(r.pick([0x1B5E20, 0x33691E, 0x4E342E, 0x7B1FA2, 0xB71C1C, 0xF9A825]), 0.3), x, y, -d / 2 + 0.05, rx: .pi / 2, seg: 6)
                x += 0.11 + (r.f() < 0.1 ? 0.05 : 0)
            }
        }
        n.pkBox(w, 0.04, d + 0.04, PK.g(.brushedSteel), 0, 2.1, 0)
        n.pkBox(w - 0.1, 0.04, 0.02, PK.glow(0xFFD9A0, 1.0), 0, 2.0, -d / 2 - 0.01)
    }

    // MARK: general merchandise bits

    static func tvWall(_ n: SCNNode, w: Float, d: Float, _ r: inout PKRand) {
        n.pkBox(w, 2.3, 0.1, PK.m(0x14171C, 0.5), 0, 0, d / 2 - 0.05)
        n.pkBox(w, 0.5, d, PK.m(0x2B2F38, 0.5), 0, 0, 0)
        var i = 0
        var x = -w / 2 + 0.85
        while x < w / 2 - 0.7 {
            PKFix.tv(n, x, 0.62, d / 2 - 0.12, w: 1.5, seed: i)
            PKFix.tv(n, x, 1.55, d / 2 - 0.12, w: 1.5, seed: i + 3)
            x += 1.65
            i += 1
        }
        n.pkBox(w, 0.06, 0.04, PK.glow(0x6EA8FF, 1.0), 0, 2.25, -d / 2 + 0.05)
    }

    static func gardenShelf(_ n: SCNNode, w: Float, d: Float, _ r: inout PKRand) {
        n.pkBox(w, 0.06, d, PK.g(.blackMetal), 0, 0, 0)
        n.pkBox(w, 1.8, 0.06, PK.m(0x4A4F57, 0.5), 0, 0, d / 2 - 0.03)
        for t in 0..<4 {
            let y = 0.05 + Float(t) * 0.45
            n.pkBox(w, 0.04, d, PK.g(.blackMetal), 0, y, 0)
            var x = -w / 2 + 0.3
            while x < w / 2 - 0.3 {
                if r.f() < 0.5 {
                    n.pkBox(0.5, 0.32, 0.22, PK.m(r.pick([0x5D4037, 0xFFFFFF, 0x2E7D32, 0xF9A825]), 0.8), x, y + 0.04, 0.0)
                    x += 0.55
                } else {
                    n.pkCone(0.15, 0.1, 0.22, PK.m(0xB5651D, 0.8), x, y + 0.04, 0, seg: 8)
                    n.pkSph(0.13, PK.m(r.pick([0x388E3C, 0x66BB6A]), 0.7), x, y + 0.36, 0, seg: 6)
                    x += 0.38
                }
            }
        }
    }
}
