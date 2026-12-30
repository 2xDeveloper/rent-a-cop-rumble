import SceneKit
import UIKit

// Per-store dressing that isn't a fixture: back-wall signs, TV walls, fitting rooms, cinema posters + menus, CCTV wall,
// arcade neon, anchor department signs, food court counter kitchens + menu boards. The frame node sits at the facade
// center on the floor; local x = u along the facade, local z = v into the store, local -z = toward the concourse.

enum PKStore {
    static let foodMenus: [[String]] = [
        ["PANDA EXCESS", "ORANGE CHICKEN   $11\nCHOW MEIN   $9\nEGG ROLL   $3"],
        ["SBARROW", "PIZZA SLICE   $5\nBREADSTICKS   $4\nEXTRA CHEESE   $1"],
        ["ORANGE JULIAN", "ORANGE SMOOTHIE   $6\nORANGE JUICE   $5\nAN ORANGE   $1"],
        ["UNCLE DAN'S PRETZELS", "SALTY   $4\nCINNAMON   $5\nDIPPING SAUCE   $1"],
        ["CINNAMONSTER", "THE CLASSIC   $7\nDOUBLE ROLL   $9\nEXTRA FROSTING   $2"],
        ["DOG ON A STICK", "CORN DOG   $5\nTWO CORN DOGS   $9\nLEMONADE   $4"],
        ["SAMURAI SAL'S", "TERIYAKI BOWL   $10\nSUSHI-ISH   $12\nMISO   $3"],
        ["TACO BELLE", "CRUNCHY TACO   $3\nBURRITO   $7\nREGRET SUPREME   $8"],
        ["SUBPAR", "FOOTLONG   $6\nHALF-LONG   $4\nSHORT   $2"],
        ["PIZZA PRISON", "SLICE   $3\nWHOLE PIE   $14\nTHE HOLE PIE   $15"],
        ["BURRITO BUREAU", "BURRITO   $6\nBIGGER BURRITO   $9\nFORMS   $0"],
    ]
    static let posters = ["SPACE COPS 4", "THE MALL", "TOASTER 2", "FAST &\nFURIOUSLY SLOW", "A QUIET\nPLACE TO PARK", "SHARK STORM 12", "DAD HARD", "MALL COP 3:\nMALL-ER"]
    static let posterBG: [UInt32] = [0x14204A, 0x3A1230, 0x4A2A10, 0x10321F, 0x2A2A3A, 0x0E3A4A, 0x4A1018, 0x2A1A50]

    static func extras(_ s: Store, _ f: SCNNode, quality: GraphicsQuality) {
        if !s.walled { return }          // open supermarket/airport areas have no back wall to dress
        var r = PKRand(UInt32(s.index) &* 7717 &+ 5)
        switch s.kind {
        case .foodCourt, .restroom: return
        case .foodCounter: foodCounter(s, f, &r)
        case .security: security(s, f, &r)
        case .cinema: cinema(s, f, &r)
        case .arcade: arcade(s, f, &r)
        case .anchor: anchor(s, f, &r)
        default: retail(s, f, &r)
        }
    }

    static func backSign(_ s: Store, _ f: SCNNode, y: Float = 3.5, width: Float? = nil) {
        let w = width ?? min(s.width * 0.55, 7.2)
        let sg = PK.sign(s.name, bg: s.accent, w: 768, h: 96)
        f.pkPlane(w, w / 8, sg, 0, y, s.depth - 0.25)
        f.pkBox(w + 0.4, 0.05, 0.04, PK.glow(s.accent, 0.9), 0, y - w / 16 - 0.12, s.depth - 0.22)
    }

    static func retail(_ s: Store, _ f: SCNNode, _ r: inout PKRand) {
        let d = s.depth
        backSign(s, f)
        switch s.kind {
        case .electronics, .phone, .games:
            for row in 0..<2 {
                for col in 0..<3 {
                    PKFix.tv(f, (Float(col) - 1) * 1.6, 1.0 + Float(row) * 0.9, d - 0.3, w: 1.5, seed: s.index + row * 3 + col)
                }
            }
        case .clothing:
            for i in 0..<3 {
                let x: Float = 2.2 + Float(i) * 1.05
                f.pkBox(0.95, 2.2, 0.08, PK.m(PK.shade(s.accent, 0.8), 0.6), x, 0, d - 0.3)
                f.pkBox(0.05, 0.14, 0.03, PK.g(.chrome), x + 0.35, 1.0, d - 0.36)
            }
            f.pkBox(3.2, 0.15, 0.2, PK.m(0x2A2A30, 0.5), 3.25, 2.2, d - 0.3)
            f.pkPlane(1.6, 0.2, PK.sign("FITTING ROOMS", bg: 0x2A2A30, w: 256, h: 40), 3.25, 2.5, d - 0.42)
        case .beauty:
            f.pkBox(6.0, 1.3, 0.04, PK.g(.mirror), 0, 0.9, d - 0.2)
            f.pkBox(6.0, 0.04, 0.05, PK.glow(0xFFF3E0, 1), 0, 2.2, d - 0.22)
        case .jewelry:
            f.pkBox(5.0, 0.04, 0.05, PK.glow(0xFFE9B0, 1), 0, 2.4, d - 0.22)
        default: break
        }
    }

    static func anchor(_ s: Store, _ f: SCNNode, _ r: inout PKRand) {
        let d = s.depth
        backSign(s, f, y: 4.2, width: 12)
        let names: [[String]] = [["COSMETICS", "SHOES", "FRAGRANCE"], ["WOMEN", "MEN", "KIDS"], ["HOME", "BEDDING", "BATH"]]
        let lv = Int(s.variant) % 3
        for i in 0..<3 {
            let x = Float(i - 1) * 14
            let sg = PK.sign(names[lv][i], bg: PK.shade(s.accent, 0.9), w: 384, h: 96)
            f.pkPlane(3.2, 0.8, sg, x, 4.4, 12)
            f.pkPlane(3.2, 0.8, sg, x, 4.4, 12.04, ry: .pi)
            for sx: Float in [-1, 1] { f.pkCyl(0.012, 1.6, PK.g(.chrome), x + sx * 1.4, 4.8, 12, seg: 5) }
        }
        _ = d
    }

    static func cinema(_ s: Store, _ f: SCNNode, _ r: inout PKRand) {
        let d = s.depth
        let backZ = d - 0.25
        for i in 0..<8 {
            let x = (Float(i) - 3.5) * 5.6
            f.pkBox(1.7, 2.4, 0.08, PK.g(.blackMetal), x, 1.3, backZ + 0.1)
            f.pkPlane(1.5, 2.2, PK.sign(posters[i], bg: posterBG[i], fg: 0xFFE9A8, w: 192, h: 288), x, 2.4, backZ - 0.0)
            f.pkBox(1.5, 0.04, 0.05, PK.glow(0xFFF3E0, 0.9), x, 3.52, backZ - 0.05)
        }
        for sx: Float in [-1, 1] {
            let x = sx * 25
            f.pkBox(2.6, 3.0, 0.1, PK.m(0x1A1015, 0.5), x, 0, backZ + 0.05)
            f.pkBox(2.8, 0.1, 0.12, PK.glow(0xE50914, 0.9), x, 3.0, backZ)
            f.pkPlane(2.2, 0.35, PK.sign(sx < 0 ? "THEATERS 1-6" : "THEATERS 7-12", bg: 0x120006, fg: 0xFF4D4D, w: 256, h: 40), x, 3.4, backZ - 0.06)
        }
        f.pkPlane(7, 0.8, PK.sign("NOW SHOWING", bg: 0x120006, fg: 0xFF3D3D, w: 512, h: 64), 0, 4.7, backZ - 0.02)
        let menus = ["POPCORN\nSMALL 7   MEDIUM 9   LARGE 12", "SODA\nBIG   BIGGER   BIGGEST", "NACHOS - HOT DOGS\nCANDY - REGRET", "COMBO #1   $19\nPOPCORN + SODA + SHAME"]
        for i in 0..<4 {
            let x = (Float(i) - 1.5) * 3.8
            f.pkPlane(3.6, 0.95, PK.sign(menus[i], bg: 0x15100C, fg: 0xFFC24A, w: 512, h: 140, border: true), x, 3.4, 9.3)
            f.pkBox(0.03, 2.6, 0.03, PK.g(.chrome), x - 1.6, 3.9, 9.3)
            f.pkBox(0.03, 2.6, 0.03, PK.g(.chrome), x + 1.6, 3.9, 9.3)
        }
        f.pkBox(15.0, 0.05, 0.05, PK.glow(0xE50914, 1), 0, 2.85, 9.25)
    }

    static func arcade(_ s: Store, _ f: SCNNode, _ r: inout PKRand) {
        let w = s.width, d = s.depth
        backSign(s, f, y: 4.6, width: 9)
        let cols: [UInt32] = [0xFF2D95, 0x3DB8FF, 0xFF2D95, 0xB65CFF]
        for i in 0..<4 {
            f.pkBox(w - 4, 0.06, 0.04, PK.glow(cols[i], 1.0), 0, 1.4 + Float(i) * 0.75, d - 0.22)
        }
        for sx: Float in [-1, 1] {
            for i in 0..<2 { f.pkBox(0.04, 0.06, d - 6, PK.glow(cols[i * 2 + 1], 1.0), sx * (w / 2 - 0.2), 2.0 + Float(i) * 1.0, d / 2 + 1) }
        }
        let ctx = FxCtx(w: 3.0, d: 0.5, h: 2.2, accent: s.accent, store: .toys, variant: 0)
        let g = f.pkGroup(-w / 2 + 2.2, 0, d - 0.45)
        PKFix.shelfUnit(g, ctx, style: .toys, double: false, &r)
        f.pkPlane(2.4, 0.4, PK.sign("PRIZES", bg: 0xFFD23F, w: 256, h: 50), -w / 2 + 2.2, 2.6, d - 0.3)
    }

    static func security(_ s: Store, _ f: SCNNode, _ r: inout PKRand) {
        let d = s.depth
        let bz = d - 0.25
        for row in 0..<3 {
            for col in 0..<4 {
                let x = -5.0 + Float(col) * 1.8
                let y = 0.8 + Float(row) * 1.0
                f.pkBox(1.65, 0.95, 0.06, PK.g(.plasticBlack), x, y, bz + 0.05, r: 0.01)
                f.pkPlane(1.55, 0.85, PK.screen(2, row * 4 + col, 0x2A6A3A), x, y + 0.475, bz + 0.0)
            }
        }
        f.pkPlane(3.4, 0.42, PK.sign("CAMERAS", bg: 0x7A0A0A, w: 384, h: 50), -3.2, 4.0, bz - 0.02)
        f.pkBox(0.3, 0.3, 0.3, PK.g(.plasticBlack), 0, 4.0, bz - 0.1)
        f.pkSph(0.05, PK.glow(0xFF2A2A, 1.4), 0, 3.95, bz - 0.28, seg: 6)
        f.pkPlane(0.8, 1.1, PK.sign("WANTED\nTHE RACCOON\n$5 REWARD", bg: 0xE8D9B0, fg: 0x3A2A10, w: 256, h: 352), -5.88, 1.6, 14, ry: -.pi / 2)
        f.pkBox(0.7, 0.9, 0.5, PK.g(.brushedSteel), -5.5, 0, 12.5)
        f.pkBox(0.4, 0.3, 0.3, PK.g(.plasticBlack), -5.5, 0.9, 12.5)
        f.pkCyl(0.07, 0.18, PK.g(.glass), -5.5, 1.2, 12.5, seg: 8)
        f.pkPlane(3.0, 0.4, PK.sign("SECURITY OFFICE", bg: 0x1D2A44, w: 384, h: 50), -3, 4.5, bz - 0.02)
    }

    static func foodCounter(_ s: Store, _ f: SCNNode, _ r: inout PKRand) {
        let col = s.accent
        let i = Int(s.variant) % foodMenus.count
        let steel = PK.g(.brushedSteel)
        f.pkBox(5.7, 0.95, 0.6, PK.m(col, 0.4), 0, 0, -0.1, r: 0.03)
        f.pkBox(5.8, 0.06, 0.8, steel, 0, 0.95, -0.1)
        f.pkBox(5.7, 0.1, 0.02, PK.glow(col, 0.9), 0, 0.15, -0.42)
        f.pkBox(0.36, 0.2, 0.3, PK.g(.plasticBlack), 1.9, 1.01, 0.0, r: 0.02)
        f.pkPlane(0.26, 0.18, PK.screen(3, i, col), 1.9, 1.27, -0.12, rx: 0.3)
        f.pkCyl(0.07, 0.16, PK.g(.glass), 2.6, 1.01, -0.2, seg: 10)
        f.pkBox(0.1, 0.1, 0.1, PK.m(0xF4F4F4, 0.5), 1.2, 1.01, -0.1)
        f.pkBox(1.8, 0.5, 0.5, PK.g(.glass), -1.8, 1.01, -0.05)
        for k in 0..<6 {
            let x = -2.5 + Float(k % 3) * 0.55
            let z: Float = k < 3 ? -0.15 : 0.1
            f.pkCyl(0.12, 0.06, PK.m(PK.shade(col, 1.2), 0.5), x, 1.02, z, seg: 10)
            f.pkSph(0.09, PK.m(r.pick([0xE8A33D, 0xC97B3A, 0xF2D08A]), 0.6), x, 1.12, z, sy: 0.6, seg: 8)
        }
        // kitchen
        f.pkBox(5.6, 0.9, 0.7, steel, 0, 0, 4.4)
        f.pkBox(5.7, 0.05, 0.8, PK.g(.aluminum), 0, 0.9, 4.4)
        for k in 0..<2 {
            let x = -2.3 + Float(k) * 0.65
            f.pkBox(0.55, 0.22, 0.5, PK.g(.blackMetal), x, 0.95, 4.35)
            f.pkBox(0.4, 0.04, 0.4, PK.glow(0xFF6A2A, 0.7), x, 1.17, 4.35)
            f.pkBox(0.03, 0.3, 0.03, PK.g(.chrome), x - 0.2, 1.2, 4.1)
        }
        f.pkBox(1.0, 0.1, 0.55, PK.g(.blackMetal), 0.2, 0.95, 4.35)
        for k in 0..<3 { f.pkCyl(0.12, 0.2, steel, 0.6 + Float(k) * 0.36, 0.95, 4.35, seg: 10) }
        f.pkBox(0.9, 1.9, 0.7, PK.g(.aluminum), 2.35, 0, 4.4)
        f.pkBox(0.04, 0.5, 0.04, PK.g(.blackMetal), 1.95, 0.7, 4.0)
        f.pkBox(0.9, 0.05, 0.4, steel, -2.35, 1.5, 4.55)
        f.pkBox(0.9, 0.05, 0.4, steel, -2.35, 1.9, 4.55)
        for k in 0..<5 {
            f.pkBox(0.12, 0.2, 0.12, PK.m(r.pick(PK.product), 0.4), -2.7 + Float(k) * 0.17, 1.55, 4.55)
            f.pkBox(0.12, 0.2, 0.12, PK.m(r.pick(PK.product), 0.4), -2.7 + Float(k) * 0.17, 1.95, 4.55)
        }
        f.pkPlane(3.6, 0.9, PK.sign(foodMenus[i][0], bg: col, w: 512, h: 128), 0, 3.75, 4.8)
        f.pkPlane(3.6, 1.35, PK.sign(foodMenus[i][1], bg: 0x15110E, fg: 0xFFE9A8, w: 512, h: 192, border: true), 0, 2.55, 4.8)
        f.pkBox(3.8, 0.05, 0.05, PK.glow(col, 1.0), 0, 4.25, 4.78)
        f.pkBox(0.05, 2.2, 0.05, PK.g(.blackMetal), -1.9, 1.7, 4.78)
        f.pkBox(0.05, 2.2, 0.05, PK.g(.blackMetal), 1.9, 1.7, 4.78)
    }
}
