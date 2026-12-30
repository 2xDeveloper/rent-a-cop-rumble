import SceneKit
import UIKit

// Props for the SUPERMARKET map: models for its FixtureKinds / DecorKinds and map-wide extras (hanging signs, industrial
// ceiling, vestibules, exterior). Fixtures live in PropsSuperFixtures, the ceiling/signs/front in PropsSuperExtras.

enum PropsSupermarket {
    static func fixture(_ f: Fixture, w: Float, d: Float, accent: UInt32, store: StoreKind, storeVariant: UInt8, seed: UInt32) -> SCNNode? {
        switch f.kind {
        case .aisleShelf, .endcap, .produceTable, .freezerCase, .fridgeWall, .deliCase, .bakeryCase, .checkoutLane, .pharmacyCounter, .wineRack, .wallShelf, .shelf:
            return PSFix.build(f, w: w, d: d, accent: accent, store: store, storeVariant: storeVariant, seed: seed)
        default: return nil
        }
    }

    static func decor(_ d: Decor) -> SCNNode? {
        var r = PKRand(d.seed &+ 5)
        let n = SCNNode()
        switch d.kind {
        case .cartRow: cartRow(n, len: d.size.y, &r)
        case .pallet: pallet(n, &r)
        case .sampleStand: sampleStand(n, &r)
        case .vending where d.label == "CLAW MACHINE": claw(n, &r)
        case .vending where d.label == "GUMBALLS": gumballs(n, &r)
        default: return nil
        }
        return n
    }

    static func extras(mall: Mall, quality: GraphicsQuality) -> SCNNode? { PSExtras.build(mall: mall, quality: quality) }

    // MARK: decor models

    static func cartRow(_ n: SCNNode, len: Float, _ r: inout PKRand) {
        let metal = PK.m(0xC9CDD2, 0.3, 0.7), rim = PK.m(0x8E949C, 0.35, 0.7), plastic = PK.m(0x1E5AA8, 0.5)
        let count = max(2, Int(len / 0.34))
        let step = (len - 0.9) / Float(count)
        for sx: Float in [-0.24, 0.24] {
            n.pkBox(0.03, 0.03, len - 0.2, rim, sx, 0.16, 0)
            n.pkBox(0.03, 0.03, len - 0.2, rim, sx, 0.34, 0)
        }
        for z: Float in [-len / 2 + 0.2, len / 2 - 0.2] {
            for sx: Float in [-0.24, 0.24] { n.pkCyl(0.05, 0.04, PK.g(.blackMetal), sx, 0.0, z, rz: .pi / 2, seg: 8) }
        }
        for i in 0..<count {
            let z = -len / 2 + 0.55 + step * Float(i)
            n.pkBox(0.56, 0.3, 0.62, metal, 0, 0.42 + Float(i) * 0.012, z)
            n.pkBox(0.58, 0.03, 0.64, rim, 0, 0.72 + Float(i) * 0.012, z)
            n.pkBox(0.5, 0.03, 0.03, plastic, 0, 0.98 + Float(i) * 0.02, z + 0.3)
        }
        n.pkBox(0.6, 0.05, 0.04, plastic, 0, 1.0 + Float(count) * 0.02, len / 2 - 0.12)
        n.pkBox(0.04, 0.5, 0.04, rim, -0.28, 0.62, len / 2 - 0.12)
        n.pkBox(0.04, 0.5, 0.04, rim, 0.28, 0.62, len / 2 - 0.12)
    }

    static func pallet(_ n: SCNNode, _ r: inout PKRand) {
        let wood = PK.g(.woodLight)
        for z: Float in [-0.42, 0, 0.42] { n.pkBox(1.2, 0.04, 0.12, wood, 0, 0.1, z) }
        n.pkBox(1.2, 0.04, 1.0, wood, 0, 0.14, 0)
        for x: Float in [-0.5, 0, 0.5] { n.pkBox(0.12, 0.1, 1.0, wood, x, 0, 0) }
        let kind = r.i(4)
        let pal: [UInt32]
        switch kind {
        case 0: pal = [0xD32F2F, 0x1565C0, 0x2E7D32, 0xF57F17]
        case 1: pal = [0xFFFFFF, 0x90CAF9, 0xFFF59D]
        case 2: pal = [0x64B5F6, 0x42A5F5, 0x90CAF9]
        default: pal = [0xC62828, 0x5D4037, 0xF9A825, 0x2E7D32]
        }
        let tiers = 4
        for t in 0..<tiers {
            let col = r.pick(pal)
            for (x, z) in [(Float(-0.29), Float(-0.24)), (0.29, -0.24), (-0.29, 0.24), (0.29, 0.24)] {
                if t == tiers - 1 && r.f() < 0.3 { continue }
                n.pkBox(0.54, 0.3, 0.46, PK.m(t % 2 == 0 ? col : r.pick(pal), 0.5), x, 0.18 + Float(t) * 0.31, z)
            }
            n.pkBox(0.8, 0.12, 0.012, PK.m(0xFFFFFF, 0.6), 0, 0.27 + Float(t) * 0.31, -0.5)
        }
        n.pkBox(1.1, 0.025, 0.9, PK.g(.glass), 0, 1.42, 0)
        n.pkPlane(0.7, 0.3, PK.sign(["ROLLBACK", "$4.99", "BULK DEAL", "2 FOR $9"][kind], bg: 0xFFD400, w: 256, h: 110), 0, 1.58, -0.45)
    }

    static func sampleStand(_ n: SCNNode, _ r: inout PKRand) {
        let lam = PK.m(0xF2F4F7, 0.4)
        n.pkBox(1.3, 0.85, 0.7, lam, 0, 0.1, 0)
        n.pkBox(1.34, 0.1, 0.74, PK.m(0x1E5AA8, 0.4), 0, 0.1, 0)
        n.pkBox(1.4, 0.04, 0.8, PK.g(.brushedSteel), 0, 0.95, 0)
        for sx: Float in [-0.55, 0.55] { n.pkCyl(0.05, 0.1, PK.g(.blackMetal), sx, 0, 0, seg: 8) }
        for k in 0..<10 {
            n.pkCyl(0.03, 0.04, PK.m(0xFFFFFF, 0.5), -0.5 + Float(k % 5) * 0.12, 0.99, -0.12 + Float(k / 5) * 0.22, seg: 8)
            n.pkSph(0.02, PK.m(r.pick(PK.candy), 0.5), -0.5 + Float(k % 5) * 0.12, 1.04, -0.12 + Float(k / 5) * 0.22, seg: 4)
        }
        n.pkCyl(0.02, 1.2, PK.g(.chrome), 0, 1.0, 0.25, seg: 6)
        n.pkCone(0.0, 0.95, 0.35, PK.m(0xFFD400, 0.5), 0, 2.1, 0.25, seg: 12)
        n.pkPlane(1.2, 0.4, PK.sign("FREE\nSAMPLES", bg: 0xE53935, w: 256, h: 112), 0, 1.5, -0.43)
        n.pkPlane(1.2, 0.4, PK.sign("FREE\nSAMPLES", bg: 0xE53935, w: 256, h: 112), 0, 1.5, 0.43, ry: .pi)
    }

    static func claw(_ n: SCNNode, _ r: inout PKRand) {
        let body = PK.m(0xE91E63, 0.35)
        n.pkBox(0.92, 1.95, 0.8, PK.m(0x6A1B3A, 0.4), 0, 0, 0)
        n.pkBox(0.8, 1.0, 0.04, body, 0, 0.55, -0.41)
        n.pkBox(0.78, 0.8, 0.02, PK.g(.glass), 0, 1.0, -0.415)
        n.pkBox(0.7, 0.5, 0.5, PK.m(0x2B1B22, 0.6), 0, 0.5, -0.1)
        for _ in 0..<(PK.low ? 5 : 11) { n.pkSph(0.08, PK.m(r.pick(PK.candy + PK.product), 0.9), r.range(-0.3, 0.3), 0.6 + r.range(0, 0.15), r.range(-0.2, 0.1), seg: 6) }
        n.pkCyl(0.015, 0.4, PK.g(.chrome), 0.1, 1.45, -0.1, seg: 6)
        n.pkBox(0.14, 0.04, 0.14, PK.g(.chrome), 0.1, 1.43, -0.1)
        n.pkBox(0.8, 0.08, 0.04, PK.glow(0xFF6AD5, 1.4), 0, 1.78, -0.43)
        n.pkBox(0.8, 0.5, 0.45, PK.m(0x6A1B3A, 0.4), 0, 0.0, -0.45)
        n.pkSph(0.05, PK.m(0xFFEB3B, 0.3), -0.2, 0.55, -0.7, seg: 8)
        n.pkPlane(0.7, 0.22, PK.sign("CLAW", bg: 0xFF4081, w: 256, h: 80), 0, 1.7, -0.425)
    }

    static func gumballs(_ n: SCNNode, _ r: inout PKRand) {
        for sx: Float in [-0.24, 0.24] {
            n.pkBox(0.4, 0.75, 0.4, PK.m(0xC62828, 0.4), sx, 0, 0)
            n.pkBox(0.14, 0.12, 0.04, PK.g(.chrome), sx, 0.45, -0.21)
            n.pkSph(0.24, PK.g(.glass), sx, 1.0, 0, seg: 10)
            for _ in 0..<(PK.low ? 6 : 14) {
                n.pkSph(0.045, PK.m(r.pick(PK.candy), 0.3), sx + r.range(-0.15, 0.15), 0.88 + r.range(0, 0.22), r.range(-0.15, 0.15), seg: 5)
            }
            n.pkCyl(0.07, 0.06, PK.m(0xFFD400, 0.4), sx, 1.22, 0, seg: 8)
        }
    }
}
