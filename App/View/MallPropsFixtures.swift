import SceneKit
import UIKit

// Procedural models for every FixtureKind. Local frame: centered on x/z, floor at y = 0, front faces local -z,
// w = width across the front, d = depth.

struct FxCtx {
    var w: Float
    var d: Float
    var h: Float
    var accent: UInt32
    var store: StoreKind
    var variant: UInt8
}

enum ShelfStyle { case boxes, folded, books, tech, toys, bottles, balls, records, cases, mix }

enum PKFix {
    static func build(_ f: Fixture, w: Float, d: Float, accent: UInt32, store: StoreKind, storeVariant: UInt8, seed: UInt32) -> SCNNode {
        if let m = PropsMaps.fixture(f, w: w, d: d, accent: accent, store: store, storeVariant: storeVariant, seed: seed) { return m }
        let n = SCNNode()
        var r = PKRand(seed)
        let c = FxCtx(w: w, d: d, h: max(f.height, 0.05), accent: accent, store: store, variant: storeVariant)
        switch f.kind {
        case .rack: rack(n, c, &r)
        case .shelf: shelfUnit(n, c, style: style(c.store), double: d >= 0.9, &r)
        case .wallShelf: shelfUnit(n, c, style: style(c.store), double: false, &r)
        case .table: genericTable(n, c, &r)
        case .clothesTable: clothesTable(n, c, &r)
        case .phoneTable: phoneTable(n, c, &r)
        case .counter: counter(n, c, register: false, &r)
        case .register: counter(n, c, register: true, &r)
        case .display: displayStand(n, c, &r)
        case .mannequin: mannequin(n, c, &r)
        case .bed: bed(n, c, &r)
        case .sofa: sofa(n, c, &r)
        case .arcade: arcade(n, c, &r)
        case .ticket: ticketBooth(n, c, &r)
        case .concession: concession(n, c, &r)
        case .desk: securityDesk(n, c, &r)
        case .lockers: lockers(n, c, &r)
        case .cellBars: cell(n, c, &r)
        case .chair: chair(n, 0, 0, 0, accent: 0x2A2F3A)
        case .massageChair: massageChair(n, c, &r)
        case .shoeWall: shoeWall(n, c, &r)
        case .glassCase: glassCase(n, c, &r)
        case .bookcase: shelfUnit(n, c, style: .books, double: d >= 0.9, &r)
        case .toyBin: toyBin(n, c, &r)
        case .petTank: petTanks(n, c, &r)
        case .guitarWall: guitarWall(n, c, &r)
        case .perfumeStand: perfumeStand(n, c, &r)
        case .candyBin: candyBins(n, c, &r)
        case .rug: rug(n, c, &r)
        case .screen: tv(n, 0, 0.9, 0, w: min(c.w, 1.4), seed: Int(seed % 7))
        case .plant: plant(n, 0, 0, 0, scale: 1)
        case .cosmeticsCounter: cosmeticsCounter(n, c, &r)
        default: shelfUnit(n, c, style: .mix, double: d >= 0.9, &r)   // other maps build their own via PropsMaps
        }
        return n
    }

    static func style(_ k: StoreKind) -> ShelfStyle {
        switch k {
        case .clothing, .anchor: return .folded
        case .books: return .books
        case .electronics, .phone: return .tech
        case .games: return .cases
        case .toys: return .toys
        case .beauty, .candy: return .bottles
        case .sports: return .balls
        case .music: return .records
        default: return .mix
        }
    }

    // MARK: shelves

    static func fillRow(_ n: SCNNode, _ st: ShelfStyle, x0: Float, x1: Float, y: Float, z: Float, depth: Float, accent: UInt32, _ r: inout PKRand) {
        var x = x0 + 0.03
        let end = x1 - 0.03
        let step: Float = PK.low ? 1.7 : 1.0
        while x < end - 0.05 {
            switch st {
            case .folded:
                let w = min(r.range(0.34, 0.5) * step, end - x)
                let layers = Float(2 + r.i(3))
                let col = r.f() < 0.3 ? accent : r.pick(PK.shirt)
                n.pkBox(w * 0.94, layers * 0.065, depth * 0.85, PK.m(col, 0.9), x + w / 2, y, z)
                x += w
            case .boxes:
                let w = min(r.range(0.28, 0.55) * step, end - x)
                let h = r.range(0.2, 0.34)
                let col = r.f() < 0.25 ? accent : r.pick(PK.product)
                n.pkBox(w * 0.92, h, depth * 0.8, PK.m(col, 0.55), x + w / 2, y, z)
                x += w
            case .books:
                let w = min(r.range(0.035, 0.09) * step, end - x)
                let h = r.range(0.2, 0.34)
                let col = r.f() < 0.15 ? accent : r.pick(PK.product + PK.candy)
                n.pkBox(w, h, depth * 0.75, PK.m(col, 0.7), x + w / 2, y, z)
                x += w
            case .tech:
                let w = min(r.range(0.25, 0.42) * step, end - x)
                let h = r.range(0.16, 0.3)
                let cols: [UInt32] = [0xF4F4F4, 0x20242B, accent, 0xB8BCC4]
                n.pkBox(w * 0.92, h, depth * 0.8, PK.m(r.pick(cols), 0.4), x + w / 2, y, z)
                x += w
            case .cases:
                let w = min(r.range(0.12, 0.18) * step, end - x)
                let col = r.f() < 0.2 ? accent : r.pick(PK.product)
                n.pkBox(w * 0.94, 0.26, depth * 0.35, PK.m(col, 0.4), x + w / 2, y, z)
                x += w
            case .toys:
                let w = min(r.range(0.3, 0.5) * step, end - x)
                if r.f() < 0.4 {
                    let col = r.pick(PK.candy)
                    n.pkSph(0.12, PK.m(col, 0.9), x + w / 2, y + 0.12, z)
                    n.pkSph(0.05, PK.m(col, 0.9), x + w / 2 - 0.08, y + 0.25, z)
                    n.pkSph(0.05, PK.m(col, 0.9), x + w / 2 + 0.08, y + 0.25, z)
                } else {
                    let col = r.f() < 0.25 ? accent : r.pick(PK.product)
                    n.pkBox(w * 0.9, r.range(0.22, 0.36), depth * 0.8, PK.m(col, 0.45), x + w / 2, y, z)
                }
                x += w
            case .bottles:
                let w = min(r.range(0.08, 0.14) * step, end - x)
                let h = r.range(0.12, 0.3)
                let col = r.pick(PK.candy)
                n.pkBox(w * 0.9, h, depth * 0.4, PK.m(col, 0.25), x + w / 2, y, z)
                x += w
            case .balls:
                let w = min(0.26 * step, end - x)
                if r.f() < 0.55 {
                    n.pkSph(0.11, PK.m(r.pick([0xF57C00, 0xF5F5F5, 0x2E7D32, 0xE53935, 0x1565C0]), 0.6), x + w / 2, y + 0.11, z)
                } else {
                    n.pkBox(w * 0.9, r.range(0.2, 0.32), depth * 0.7, PK.m(r.f() < 0.3 ? accent : r.pick(PK.product), 0.6), x + w / 2, y, z)
                }
                x += w
            case .records:
                let w = min(r.range(0.03, 0.05) * step, end - x)
                n.pkBox(w, 0.31, 0.31, PK.m(r.pick(PK.product + PK.candy + [0x111111]), 0.8), x + w / 2, y, z)
                x += w
            case .mix:
                let w = min(r.range(0.25, 0.45) * step, end - x)
                if r.f() < 0.3 {
                    n.pkCyl(0.07, 0.26, PK.m(r.pick(PK.candy), 0.3), x + w / 2, y, z, seg: 8)
                } else {
                    let col = r.f() < 0.3 ? accent : r.pick(PK.product)
                    n.pkBox(w * 0.9, r.range(0.18, 0.3), depth * 0.7, PK.m(col, 0.55), x + w / 2, y, z)
                }
                x += w
            }
        }
    }

    static func shelfUnit(_ n: SCNNode, _ c: FxCtx, style st: ShelfStyle, double: Bool, _ r: inout PKRand) {
        let w = c.w, d = c.d, h = max(c.h, 1.2)
        let frame = PK.m(0xD2D4D8, 0.5, 0.3)
        let board = PK.m(0xF1EFEA, 0.6)
        n.pkBox(w, 0.1, d, PK.m(0x2B2B30, 0.6), 0, 0, 0)
        n.pkBox(0.05, h, d, frame, -w / 2 + 0.025, 0, 0)
        n.pkBox(0.05, h, d, frame, w / 2 - 0.025, 0, 0)
        if double { n.pkBox(w - 0.1, h - 0.2, 0.03, PK.m(0xE9E7E2), 0, 0.1, 0) } else { n.pkBox(w - 0.1, h - 0.1, 0.03, PK.m(0xE9E7E2), 0, 0.1, d / 2 - 0.02) }
        n.pkBox(w, 0.2, d + 0.04, PK.m(c.accent, 0.4), 0, h - 0.2, 0, r: 0.02)
        let levels = min(PK.low ? 3 : 5, max(3, Int((h - 0.45) / 0.42)))
        let gap = (h - 0.5) / Float(levels)
        for i in 0..<levels {
            let y = 0.14 + Float(i) * gap
            n.pkBox(w - 0.05, 0.035, d, board, 0, y, 0)
            if double {
                let pd = d * 0.46
                fillRow(n, st, x0: -w / 2 + 0.05, x1: w / 2 - 0.05, y: y + 0.035, z: -d / 4, depth: pd, accent: c.accent, &r)
                fillRow(n, st, x0: -w / 2 + 0.05, x1: w / 2 - 0.05, y: y + 0.035, z: d / 4, depth: pd, accent: c.accent, &r)
            } else {
                fillRow(n, st, x0: -w / 2 + 0.05, x1: w / 2 - 0.05, y: y + 0.035, z: -d * 0.08, depth: d * 0.8, accent: c.accent, &r)
            }
        }
    }

    // MARK: clothing

    static func rack(_ n: SCNNode, _ c: FxCtx, _ r: inout PKRand) {
        let w = c.w, d = c.d
        let steel = PK.g(.chrome)
        for sx: Float in [-1, 1] {
            n.pkBox(0.04, 1.5, 0.04, steel, sx * (w / 2 - 0.05), 0, 0)
            n.pkBox(0.05, 0.04, d - 0.1, PK.g(.blackMetal), sx * (w / 2 - 0.05), 0, 0)
        }
        n.pkCyl(0.016, w - 0.1, steel, 0, 1.46, 0, rz: .pi / 2, seg: 6)
        n.pkBox(w - 0.1, 0.03, 0.04, PK.g(.blackMetal), 0, 0.12, 0)
        let sp: Float = PK.low ? 0.22 : 0.15
        var x = -w / 2 + 0.2
        var k = 0
        while x < w / 2 - 0.15 {
            let long = r.f() > 0.3
            let col = r.f() < 0.3 ? c.accent : r.pick(PK.shirt)
            let h: Float = long ? 0.72 : 0.5
            let z: Float = (k % 2 == 0) ? -0.12 : 0.12
            n.pkBox(0.07, h, 0.5, PK.m(col, 0.85), x, 1.4 - h, z)
            if !PK.low { n.pkBox(0.09, 0.03, 0.02, steel, x, 1.4, z) }
            x += sp
            k += 1
        }
        n.pkPlane(0.5, 0.2, PK.sign("SALE", bg: 0xE53935, w: 256, h: 100), 0, 1.62, -d / 2 + 0.02)
        n.pkBox(0.03, 0.14, 0.03, steel, 0, 1.46, -d / 2 + 0.02)
    }

    static func clothesTable(_ n: SCNNode, _ c: FxCtx, _ r: inout PKRand) {
        let w = c.w, d = c.d, h = c.h
        let wood = PK.g(.woodLight)
        n.pkBox(w, 0.06, d, wood, 0, h - 0.06, 0, r: 0.02)
        for sx: Float in [-1, 1] { for sz: Float in [-1, 1] { n.pkBox(0.07, h - 0.06, 0.07, PK.g(.woodDark), sx * (w / 2 - 0.1), 0, sz * (d / 2 - 0.1)) } }
        n.pkBox(w - 0.1, 0.05, d - 0.1, PK.m(PK.shade(c.accent, 0.6), 0.8), 0, h * 0.35, 0)
        let cols = max(2, Int(w / 0.5))
        let rows = max(1, Int(d / 0.5))
        for i in 0..<cols {
            for j in 0..<rows {
                let x = -w / 2 + 0.3 + Float(i) * (w - 0.6) / Float(max(1, cols - 1))
                let z = rows == 1 ? 0 : -d / 2 + 0.28 + Float(j) * (d - 0.56) / Float(rows - 1)
                let col = r.f() < 0.3 ? c.accent : r.pick(PK.shirt)
                let layers = Float(2 + r.i(4))
                n.pkBox(0.38, layers * 0.055, 0.3, PK.m(col, 0.9), x, h, z, ry: r.range(-0.1, 0.1))
            }
        }
    }

    static func shoe(_ n: SCNNode, _ x: Float, _ y: Float, _ z: Float, ry: Float, color: UInt32, sole: UInt32 = 0xF4F4F4) {
        n.pkBox(0.1, 0.035, 0.3, PK.m(sole, 0.5), x, y, z, ry: ry, r: 0.012)
        let s = sin(ry), cs = cos(ry)
        n.pkBox(0.09, 0.08, 0.17, PK.m(color, 0.5), x + s * 0.05, y + 0.035, z + cs * 0.05, ry: ry, r: 0.03)
        n.pkBox(0.09, 0.05, 0.11, PK.m(color, 0.5), x - s * 0.08, y + 0.035, z - cs * 0.08, ry: ry, r: 0.02)
    }

    static func displayStand(_ n: SCNNode, _ c: FxCtx, _ r: inout PKRand) {
        let w = c.w, d = c.d, h = c.h
        n.pkBox(w, h * 0.45, d, PK.m(PK.shade(c.accent, 0.5), 0.5), 0, 0, 0, r: 0.02)
        n.pkBox(w * 0.7, h * 0.3, d * 0.6, PK.m(c.accent, 0.4), 0, h * 0.45, 0, r: 0.02)
        n.pkBox(w * 0.4, h * 0.25, d * 0.4, PK.m(0xF4F4F4, 0.4), 0, h * 0.75, 0, r: 0.02)
        let isShoe = c.store == .shoes
        let tiers: [(Float, Float, Float)] = [(w * 0.9, h * 0.45, d * 0.2), (w * 0.62, h * 0.75, d * 0.14), (w * 0.34, h, 0)]
        for t in tiers {
            let cnt = max(2, Int(t.0 / 0.32))
            for i in 0..<cnt {
                let x = -t.0 / 2 + 0.16 + Float(i) * (t.0 - 0.32) / Float(max(1, cnt - 1))
                if isShoe {
                    shoe(n, x, t.1, t.2, ry: r.range(-0.5, 0.5), color: r.f() < 0.4 ? c.accent : r.pick(PK.product))
                } else {
                    n.pkBox(0.22, 0.2, 0.2, PK.m(r.pick(PK.product), 0.5), x, t.1, t.2)
                }
            }
        }
    }

    static func shoeWall(_ n: SCNNode, _ c: FxCtx, _ r: inout PKRand) {
        let w = c.w, d = c.d, h = max(c.h, 2.0)
        n.pkBox(w, h, 0.05, PK.m(0x15151A, 0.5), 0, 0, d / 2 - 0.03)
        n.pkBox(w, 0.22, d + 0.02, PK.m(c.accent, 0.4), 0, h - 0.22, 0, r: 0.02)
        let levels = PK.low ? 3 : 5
        let gap = (h - 0.4) / Float(levels)
        for i in 0..<levels {
            let y = 0.12 + Float(i) * gap
            n.pkBox(w, 0.03, d, PK.m(0xE8E8EA, 0.4), 0, y, 0)
            if i == 0 {
                var x = -w / 2 + 0.2
                while x < w / 2 - 0.2 {
                    n.pkBox(0.34, 0.2, 0.22, PK.m(r.f() < 0.5 ? 0xFF7A1A : r.pick(PK.product), 0.7), x, y + 0.03, 0)
                    x += 0.38
                }
            } else {
                var x = -w / 2 + 0.25
                let sp: Float = PK.low ? 0.7 : 0.36
                while x < w / 2 - 0.2 {
                    shoe(n, x, y + 0.03, -0.05, ry: r.range(-0.35, 0.35), color: r.f() < 0.35 ? c.accent : r.pick(PK.product + [0xFFFFFF, 0x222222]))
                    x += sp
                }
            }
        }
    }

    static func mannequin(_ n: SCNNode, _ c: FxCtx, _ r: inout PKRand) {
        let shirtC: UInt32 = r.f() < 0.4 ? c.accent : r.pick(PK.shirt)
        let pantsC: UInt32 = r.pick([0x2B3A55, 0x20242B, 0xC8B79A, 0x5A4632])
        let body = PK.m(0xE8E4DC, 0.45)
        n.pkCyl(0.24, 0.03, PK.g(.blackMetal), 0, 0, 0)
        n.pkCyl(0.025, 0.85, PK.g(.chrome), 0.08, 0.03, 0, seg: 6)
        n.pkBox(0.14, 0.82, 0.14, PK.m(pantsC, 0.8), -0.07, 0.08, 0, r: 0.04)
        n.pkBox(0.14, 0.82, 0.14, PK.m(pantsC, 0.8), 0.09, 0.08, 0, r: 0.04)
        n.pkBox(0.34, 0.2, 0.2, PK.m(pantsC, 0.8), 0.01, 0.82, 0, r: 0.05)
        n.pkBox(0.36, 0.52, 0.21, PK.m(shirtC, 0.8), 0.01, 1.0, 0, r: 0.07)
        n.pkBox(0.09, 0.5, 0.09, PK.m(shirtC, 0.8), -0.24, 1.0, 0, rz: 0.12, r: 0.03)
        n.pkBox(0.09, 0.5, 0.09, PK.m(shirtC, 0.8), 0.26, 1.0, 0, rz: -0.12, r: 0.03)
        n.pkSph(0.045, body, -0.27, 0.97, 0)
        n.pkSph(0.045, body, 0.29, 0.97, 0)
        n.pkCyl(0.045, 0.1, body, 0.01, 1.5, 0, seg: 8)
        n.pkSph(0.1, body, 0.01, 1.68, 0, sy: 1.2)
    }

    // MARK: tables / counters

    static func genericTable(_ n: SCNNode, _ c: FxCtx, _ r: inout PKRand) {
        let w = c.w, d = c.d, h = c.h
        n.pkBox(w, 0.06, d, PK.m(PK.shade(c.accent, 0.55), 0.5), 0, h - 0.06, 0, r: 0.02)
        for sx: Float in [-1, 1] { for sz: Float in [-1, 1] { n.pkBox(0.07, h - 0.06, 0.07, PK.g(.brushedSteel), sx * (w / 2 - 0.1), 0, sz * (d / 2 - 0.1)) } }
        let st = style(c.store)
        for i in 0..<5 {
            let x = -w / 2 + 0.3 + Float(i) * (w - 0.6) / 4
            if c.store == .music {
                n.pkBox(0.3, 0.02, 0.3, PK.m(0x111111, 0.3), x, h, 0)
                n.pkBox(0.3, 0.32, 0.02, PK.m(r.pick(PK.product), 0.6), x, h, 0.18, rx: -0.2)
            } else if r.f() < 0.35 {
                n.pkCyl(0.08, 0.28, PK.m(r.pick(PK.candy), 0.3), x, h, 0, seg: 8)
                n.pkSph(0.1, PK.m(r.pick(PK.candy), 0.3), x, h + 0.38, 0, seg: 8)
            } else {
                n.pkBox(0.3, r.range(0.15, 0.35), 0.3, PK.m(r.f() < 0.3 ? c.accent : r.pick(PK.product), 0.5), x, h, r.range(-0.1, 0.1))
            }
        }
        _ = st
    }

    static func phoneTable(_ n: SCNNode, _ c: FxCtx, _ r: inout PKRand) {
        let w = c.w, d = c.d, h = c.h
        n.pkBox(w, 0.05, d, PK.m(0xF2F2F4, 0.3), 0, h - 0.05, 0, r: 0.02)
        n.pkBox(w - 0.1, h - 0.05, d - 0.1, PK.m(0x2A2D33, 0.5), 0, 0, 0)
        n.pkBox(w + 0.02, 0.02, d + 0.02, PK.m(c.accent, 0.4), 0, h - 0.07, 0)
        let cnt = max(3, Int(w / 0.45))
        for i in 0..<cnt {
            let x = -w / 2 + 0.3 + Float(i) * (w - 0.6) / Float(max(1, cnt - 1))
            let z: Float = (i % 2 == 0) ? -0.15 : 0.15
            let v = i + Int(c.accent % 5)
            if i % 3 == 0 {
                laptop(n, x, h, z, variant: v)
            } else {
                let g = n.pkGroup(x, h, z)
                g.pkBox(0.09, 0.16, 0.012, PK.m(0x15151A, 0.3), 0, 0, 0, r: 0.004)
                g.pkPlane(0.08, 0.14, PK.screen(1 + v % 4, v, c.accent), 0, 0.085, -0.008)
                g.eulerAngles = SCNVector3(0.25, 0, 0)
                n.pkBox(0.1, 0.02, 0.1, PK.g(.brushedSteel), x, h, z + 0.02)
            }
        }
    }

    static func laptop(_ n: SCNNode, _ x: Float, _ y: Float, _ z: Float, variant: Int) {
        n.pkBox(0.34, 0.015, 0.24, PK.g(.brushedSteel), x, y, z)
        let g = n.pkGroup(x, y + 0.01, z + 0.11)
        g.pkBox(0.34, 0.22, 0.01, PK.g(.aluminum), 0, 0, 0)
        g.pkPlane(0.31, 0.19, PK.screen(1 + variant % 4, variant, 0x3060C0), 0, 0.11, -0.008)
        g.eulerAngles = SCNVector3(0.3, 0, 0)
    }

    static func tv(_ n: SCNNode, _ x: Float, _ y: Float, _ z: Float, w: Float, seed: Int) {
        let h = w * 0.58
        n.pkBox(w, h, 0.05, PK.g(.plasticBlack), x, y, z, r: 0.01)
        n.pkPlane(w - 0.06, h - 0.06, PK.screen(1 + seed % 4, seed, 0xE53935), x, y + h / 2, z - 0.027)
    }

    static func counter(_ n: SCNNode, _ c: FxCtx, register: Bool, _ r: inout PKRand) {
        let w = c.w, d = c.d, h = c.h
        n.pkBox(w, h - 0.05, d, PK.m(PK.shade(c.accent, 0.8), 0.45), 0, 0, 0, r: 0.02)
        n.pkBox(w + 0.06, 0.05, d + 0.08, PK.g(.tileWhite), 0, h - 0.05, 0, r: 0.01)
        n.pkBox(w, 0.1, 0.02, PK.glow(c.accent, 0.9), 0, 0.12, -d / 2 - 0.005)
        guard register else { return }
        let rx: Float = -w / 2 + 0.55
        n.pkBox(0.36, 0.2, 0.3, PK.g(.plasticBlack), rx, h, 0.05, r: 0.02)
        let g = n.pkGroup(rx, h + 0.12, -0.05)
        g.pkBox(0.3, 0.22, 0.02, PK.g(.plasticBlack), 0, 0, 0.02)
        g.pkPlane(0.27, 0.18, PK.screen(3, 1, c.accent), 0, 0.11, 0.0)
        g.eulerAngles = SCNVector3(-0.3, 0, 0)
        n.pkBox(0.1, 0.03, 0.14, PK.m(0x2A2D33), rx + 0.4, h, -0.05)
        n.pkBox(0.4, 0.04, 0.2, PK.m(r.pick(PK.shirt), 0.6), w / 2 - 0.5, h, 0)
        n.pkBox(0.3, 0.08, 0.22, PK.m(0xF4F4F4, 0.8), w / 2 - 0.5, h + 0.04, 0)
        n.pkCyl(0.06, 0.1, PK.m(c.accent, 0.4), 0.2, h, 0.1, seg: 8)
    }

    static func cosmeticsCounter(_ n: SCNNode, _ c: FxCtx, _ r: inout PKRand) {
        let w = c.w, d = c.d, h = c.h
        n.pkBox(w, 0.8, d, PK.m(0xF6E9EE, 0.25), 0, 0, 0, r: 0.03)
        n.pkBox(w + 0.04, 0.04, d + 0.04, PK.m(0xC9A24B, 0.25, 1), 0, 0.8, 0)
        n.pkBox(w - 0.1, 0.38, d - 0.1, PK.g(.glass), 0, 0.84, 0)
        n.pkBox(w - 0.2, 0.01, d - 0.2, PK.glow(0xFFF3E0, 0.7), 0, 0.84, 0)
        n.pkBox(w, 0.9, 0.04, PK.g(.mirror), 0, 0.95, d / 2 - 0.04)
        n.pkBox(w, 0.04, 0.05, PK.glow(0xFFF3E0, 1), 0, 1.85, d / 2 - 0.05)
        let cnt = max(4, Int(w / 0.22))
        for i in 0..<cnt {
            let x = -w / 2 + 0.2 + Float(i) * (w - 0.4) / Float(cnt - 1)
            let z = r.range(-d / 4, d / 4)
            let col = r.pick(PK.candy + [c.accent])
            switch r.i(3) {
            case 0:
                n.pkCyl(0.014, 0.1, PK.m(0x111111, 0.3), x, 0.86, z, seg: 6)
                n.pkCyl(0.012, 0.04, PK.m(col, 0.3), x, 0.96, z, seg: 6)
            case 1: n.pkBox(0.07, 0.14, 0.05, PK.m(col, 0.2), x, 0.86, z, r: 0.01)
            default: n.pkCyl(0.05, 0.03, PK.m(col, 0.5), x, 0.86, z)
            }
        }
        _ = h
    }

    static func perfumeStand(_ n: SCNNode, _ c: FxCtx, _ r: inout PKRand) {
        let w = c.w, d = c.d, h = c.h
        n.pkBox(w, 0.5, d, PK.m(PK.shade(c.accent, 0.5), 0.35), 0, 0, 0, r: 0.02)
        n.pkBox(w * 0.9, 0.04, d * 0.9, PK.g(.glass), 0, 0.5, 0)
        n.pkBox(w * 0.7, 0.04, d * 0.6, PK.m(c.accent, 0.3), 0, 0.82, 0)
        n.pkBox(w * 0.4, 0.04, d * 0.4, PK.g(.glass), 0, 1.1, 0)
        let tiers: [(Float, Float, Float)] = [(w * 0.85, 0.54, d * 0.28), (w * 0.62, 0.86, d * 0.16), (w * 0.36, 1.14, 0)]
        for t in tiers {
            let cnt = max(2, Int(t.0 / 0.2))
            for i in 0..<cnt {
                let x = -t.0 / 2 + 0.1 + Float(i) * (t.0 - 0.2) / Float(max(1, cnt - 1))
                let col = r.pick(PK.candy + [c.accent])
                let ht = r.range(0.1, 0.2)
                if r.f() < 0.5 {
                    n.pkBox(0.09, ht, 0.07, PK.m(col, 0.15), x, t.1, t.2, r: 0.01)
                } else {
                    n.pkCyl(0.04, ht, PK.m(col, 0.15), x, t.1, t.2, seg: 8)
                }
                n.pkBox(0.04, 0.04, 0.04, PK.g(.gold), x, t.1 + ht, t.2)
            }
        }
        _ = h
    }

    static func candyBins(_ n: SCNNode, _ c: FxCtx, _ r: inout PKRand) {
        let w = c.w, d = c.d, h = c.h
        n.pkBox(w, 0.7, d, PK.m(PK.shade(c.accent, 0.8), 0.4), 0, 0, 0, r: 0.03)
        n.pkBox(w + 0.04, 0.04, d + 0.04, PK.g(.tileWhite), 0, 0.7, 0)
        let cnt = max(2, Int(w / 0.5))
        for i in 0..<cnt {
            let x = -w / 2 + 0.3 + Float(i) * (w - 0.6) / Float(max(1, cnt - 1))
            let col = r.pick(PK.candy)
            n.pkCyl(0.18, 0.4, PK.m(col, 0.3), x, 0.74, 0)
            n.pkCyl(0.2, 0.46, PK.g(.glass), x, 0.74, 0)
            n.pkCone(0.02, 0.2, 0.1, PK.m(r.pick(PK.candy), 0.3), x, 1.2, 0, seg: 10)
        }
        let s = n.pkCyl(0.32, 0.05, PK.stripes(c.accent, 0xFFFFFF, n: 8), 0, 1.35, 0, rx: .pi / 2)
        s.position.z = Float(-d / 2 - 0.02)
        n.pkCyl(0.02, 0.65, PK.g(.chrome), 0, 0.75, -d / 2 + 0.05, seg: 6)
        _ = h
    }

    static func glassCase(_ n: SCNNode, _ c: FxCtx, _ r: inout PKRand) {
        let w = c.w, d = c.d
        let tall = c.h > 1.5
        n.pkBox(w, 0.8, d, PK.m(0x1B1B20, 0.3), 0, 0, 0, r: 0.02)
        n.pkBox(w, 0.4, d - 0.04, PK.m(0x5A0F1F, 0.9), 0, 0.8, 0)
        n.pkBox(w, 0.01, d - 0.1, PK.glow(0xFFF1D6, 0.8), 0, 1.19, 0)
        n.pkBox(w + 0.02, 0.4, d, PK.g(.glass), 0, 0.8, 0)
        n.pkBox(w + 0.04, 0.04, d + 0.04, PK.m(c.accent, 0.3, 0.6), 0, 1.2, 0)
        let cnt = max(3, Int(w / (PK.low ? 0.7 : 0.32)))
        for i in 0..<cnt {
            let x = -w / 2 + 0.2 + Float(i) * (w - 0.4) / Float(max(1, cnt - 1))
            let z = r.range(-d / 4, d / 4)
            switch r.i(3) {
            case 0: n.pkTorus(0.03, 0.007, PK.g(.gold), x, 0.86, z, rx: 1.2)
            case 1: n.pkSph(0.02, PK.m(r.pick([0x3DDCFF, 0xFF4D6D, 0x9BE564]), 0.1, 0.4), x, 0.84, z, seg: 6)
            default:
                n.pkCyl(0.04, 0.1, PK.m(0x2A1A30, 0.9), x, 0.8, z, seg: 8)
                n.pkTorus(0.035, 0.006, PK.g(.chrome), x, 0.92, z, rx: 0.4)
            }
        }
        if tall {
            n.pkBox(w, 0.04, d, PK.m(0x2A2A30), 0, 1.5, 0)
            n.pkBox(w, 0.6, 0.03, PK.m(0x3B1020, 0.8), 0, 1.54, d / 2 - 0.02)
            n.pkBox(w, 0.1, d + 0.02, PK.m(c.accent, 0.3, 0.5), 0, 2.1, 0)
            let n2 = max(2, Int(w / (PK.low ? 1.2 : 0.6)))
            for i in 0..<n2 {
                let x = -w / 2 + 0.3 + Float(i) * (w - 0.6) / Float(max(1, n2 - 1))
                n.pkCyl(0.05, 0.25, PK.m(0x1A1A1A, 0.7), x, 1.54, 0, seg: 8)
                n.pkTorus(0.07, 0.008, PK.g(.gold), x, 1.7, 0, rx: .pi / 2)
                n.pkSph(0.025, PK.m(0x3DDCFF, 0.1, 0.4), x, 1.62, -0.06, seg: 6)
            }
        }
    }

    // MARK: sleeping / sitting

    static func bed(_ n: SCNNode, _ c: FxCtx, _ r: inout PKRand) {
        let w = c.w, d = c.d
        n.pkBox(w, 0.28, d, PK.g(.woodDark), 0, 0.08, 0, r: 0.02)
        n.pkBox(w - 0.08, 0.26, d - 0.08, PK.g(.mattress), 0, 0.34, 0, r: 0.06)
        n.pkBox(w, 1.0, 0.1, PK.m(PK.shade(c.accent, 0.7), 0.6), 0, 0.0, d / 2 - 0.05, r: 0.03)
        for sx: Float in [-1, 1] {
            n.pkBox(0.8 * (w - 0.3) / 1.6, 0.15, 0.4, PK.m(0xFFFFFF, 0.9), sx * w * 0.24, 0.6, d / 2 - 0.4, r: 0.06)
        }
        let blanket = r.f() < 0.5 ? c.accent : r.pick(PK.shirt)
        n.pkBox(w - 0.02, 0.07, d * 0.58, PK.m(blanket, 0.9), 0, 0.58, -d * 0.17, r: 0.03)
        n.pkBox(w - 0.0, 0.075, 0.2, PK.m(0xF4F4F4, 0.9), 0, 0.58, d * 0.12 - 0.1, r: 0.03)
        n.pkPlane(0.5, 0.26, PK.sign("MATTRESS\nFIRMLY", bg: 0xFFFFFF, fg: 0xC8102E, w: 256, h: 128, border: true), 0, 0.42, -d / 2 - 0.012)
    }

    static func sofa(_ n: SCNNode, _ c: FxCtx, _ r: inout PKRand) {
        let w = c.w, d = c.d
        let col = PK.m(c.accent, 0.9)
        n.pkBox(w, 0.35, d, col, 0, 0.08, 0, r: 0.05)
        n.pkBox(w, 0.5, 0.25, col, 0, 0.4, d / 2 - 0.12, r: 0.06)
        for sx: Float in [-1, 1] { n.pkBox(0.22, 0.28, d, col, sx * (w / 2 - 0.11), 0.4, 0, r: 0.06) }
        let cush = max(2, Int(w / 0.7))
        for i in 0..<cush {
            let x = -w / 2 + 0.22 + (Float(i) + 0.5) * (w - 0.44) / Float(cush)
            n.pkBox((w - 0.44) / Float(cush) - 0.03, 0.14, d - 0.35, PK.m(PK.shade(c.accent, 1.15), 0.9), x, 0.43, -0.1, r: 0.05)
        }
        n.pkBox(0.35, 0.35, 0.1, PK.m(r.pick(PK.shirt), 0.9), -w / 4, 0.55, d / 4, rx: -0.3, r: 0.04)
        for sx: Float in [-1, 1] { for sz: Float in [-1, 1] { n.pkBox(0.05, 0.08, 0.05, PK.g(.woodDark), sx * (w / 2 - 0.1), 0, sz * (d / 2 - 0.1)) } }
    }

    static func chair(_ n: SCNNode, _ x: Float, _ y: Float, _ z: Float, accent: UInt32, ry: Float = 0) {
        let g = n.pkGroup(x, y, z, ry: ry)
        let mat = PK.m(accent, 0.55)
        g.pkBox(0.45, 0.06, 0.45, mat, 0, 0.42, 0, r: 0.02)
        g.pkBox(0.45, 0.5, 0.05, mat, 0, 0.45, 0.2, r: 0.02)
        for sx: Float in [-1, 1] { for sz: Float in [-1, 1] { g.pkBox(0.04, 0.42, 0.04, PK.g(.brushedSteel), sx * 0.19, 0, sz * 0.19) } }
    }

    static func officeChair(_ n: SCNNode, _ x: Float, _ z: Float, ry: Float) {
        let g = n.pkGroup(x, 0, z, ry: ry)
        let leather = PK.g(.plasticBlack)
        g.pkBox(0.52, 0.09, 0.5, leather, 0, 0.46, 0, r: 0.03)
        g.pkBox(0.5, 0.6, 0.08, leather, 0, 0.5, 0.26, rx: 0.12, r: 0.03)
        g.pkCyl(0.025, 0.4, PK.g(.chrome), 0, 0.08, 0, seg: 6)
        g.pkBox(0.55, 0.04, 0.06, PK.g(.blackMetal), 0, 0.04, 0, ry: 0.0)
        g.pkBox(0.06, 0.04, 0.55, PK.g(.blackMetal), 0, 0.04, 0)
        for sx: Float in [-1, 1] { g.pkBox(0.05, 0.05, 0.3, leather, sx * 0.27, 0.6, 0.0) }
    }

    static func massageChair(_ n: SCNNode, _ c: FxCtx, _ r: inout PKRand) {
        let w = max(c.w, 0.9), d = max(c.d, 1.0)
        let lea = PK.m(0x2A1E18, 0.5)
        n.pkBox(w, 0.45, d, lea, 0, 0.1, 0, r: 0.08)
        n.pkBox(w * 0.7, 0.14, d * 0.45, PK.m(0x3B2A22, 0.5), 0, 0.5, -d * 0.1, r: 0.05)
        n.pkBox(w * 0.75, 0.9, 0.3, lea, 0, 0.45, d / 2 - 0.15, rx: -0.15, r: 0.08)
        for sx: Float in [-1, 1] { n.pkBox(0.16, 0.3, d * 0.8, lea, sx * (w / 2 - 0.08), 0.5, 0, r: 0.06) }
        n.pkBox(w * 0.6, 0.1, 0.32, lea, 0, 0.1, -d / 2 - 0.1, rx: 0.3, r: 0.04)
        n.pkBox(0.03, 0.6, 0.02, PK.glow(0x3DB8FF, 0.9), -0.12, 0.7, d / 2 - 0.32)
        n.pkBox(0.03, 0.6, 0.02, PK.glow(0x3DB8FF, 0.9), 0.12, 0.7, d / 2 - 0.32)
    }

    static func plant(_ n: SCNNode, _ x: Float, _ y: Float, _ z: Float, scale s: Float) {
        n.pkCone(0.2 * s, 0.14 * s, 0.35 * s, PK.m(0xB5651D, 0.7), x, y, z, seg: 10)
        let g1 = PK.m(0x3E8E3A, 0.7), g2 = PK.m(0x56A04A, 0.7)
        n.pkSph(0.22 * s, g1, x, y + 0.5 * s, z, sy: 1.2, seg: 8)
        n.pkSph(0.17 * s, g2, x + 0.1 * s, y + 0.72 * s, z + 0.05 * s, sy: 1.1, seg: 8)
        n.pkSph(0.16 * s, g2, x - 0.12 * s, y + 0.62 * s, z - 0.05 * s, seg: 8)
    }

    static func rug(_ n: SCNNode, _ c: FxCtx, _ r: inout PKRand) {
        n.pkFloorPlane(c.w, c.d, PK.m(PK.shade(c.accent, 0.55), 0.95), 0, 0.012, 0)
        n.pkFloorPlane(c.w - 0.5, c.d - 0.5, PK.m(PK.shade(c.accent, 0.9), 0.95), 0, 0.014, 0)
        n.pkFloorPlane(c.w - 1.2, c.d - 1.2, PK.m(0xF2EBDD, 0.95), 0, 0.016, 0)
    }
}
