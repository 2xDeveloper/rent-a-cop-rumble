import Foundation
import simd

// Store interiors as DATA: fixture footprints (collision + what the props builder draws), browse spots (nav nodes
// shoppers walk to) and the clerk spot. Pure + deterministic: the sim and every phone's renderer use the same output.
// Rules: keep the first 5 m inside the door clear across the door width, keep a walkable
// aisle (≥1.4 m) to every browse spot, browse spots must not be inside fixtures (0.5 m clearance), in MAYBE'S keep
// |z| < 2.5 clear on L1 (exit path to the east doors), in SECURITY keep the guard spawns (local u ∈ [-4,4], v ∈ [3,8]) clear.
// Local frame: u = along the facade (meters from the facade center), v = meters into the store (see Store.world).

enum FixtureKind: UInt8 {
    case rack = 0, shelf, wallShelf, table, counter, register, display, mannequin, bed, sofa, arcade, ticket
    case concession, desk, lockers, cellBars, chair, massageChair, shoeWall, glassCase, bookcase, toyBin, petTank
    case guitarWall, perfumeStand, candyBin, rug, screen, plant, cosmeticsCounter, phoneTable, clothesTable
    // supermarket
    case aisleShelf, endcap, produceTable, freezerCase, fridgeWall, deliCase, bakeryCase, checkoutLane, pharmacyCounter, wineRack
    // airport
    case gateSeats, checkInDesk, bagScanner, metalDetector, baggageBelt, gateDesk, loungeSofa, magazineRack
}

struct Fixture {
    var rect: Rect          // world footprint
    var height: Float       // 0 = flat (rugs/decals), no collision
    var kind: FixtureKind
    var yaw: Float          // the way the fixture's front faces
    var variant: UInt8 = 0
}

enum StoreLayout {
    static func fixtures(for s: Store) -> [Fixture] {
        if let f = StoreLayoutMaps.fixtures(for: s) { return f }
        var out: [Fixture] = []
        let w = s.width, d = s.depth
        let front = yawOf(s.facing)                 // facing the concourse
        let wAx = V2(-s.facing.y, s.facing.x)  // +u in world (u runs along the facade)
        let faceLeft = yawOf(wAx)                   // fixtures on the u < 0 side wall face the store center
        let faceRight = yawOf(-wAx)
        func add(_ u: Float, _ v: Float, _ su: Float, _ sv: Float, _ h: Float, _ k: FixtureKind, yaw: Float? = nil, variant: UInt8 = 0) {
            out.append(Fixture(rect: s.localRect(u: u, v: v, su: su, sv: sv), height: h, kind: k, yaw: yaw ?? front, variant: variant))
        }
        switch s.kind {
        case .foodCourt, .foodCounter, .restroom:
            return []
        case .security:
            add(-3, 10, 4, 1, 1.0, .desk)
            add(-w / 2 + 0.45, 5.5, 0.6, 5, 2.0, .lockers, yaw: faceLeft)
            add(4, 15.1, 4, 5.2, 2.4, .cellBars)
            return out
        case .cinema:
            add(0, 9, 16, 1.0, 1.1, .concession)
            add(10, 3, 2.4, 1.6, 2.4, .ticket)
            add(-10, 3, 2.4, 1.6, 2.4, .ticket)
            return out
        case .arcade:
            for u in stride(from: Float(-9), through: 9, by: 3) {
                add(u, 6, 1.2, 1.0, 1.9, .arcade)
                add(u, 12, 1.2, 1.0, 1.9, .arcade, yaw: front + .pi)
            }
            add(-w / 2 + 2.2, d - 1.6, 3.2, 0.8, 1.05, .register)
            return out
        case .anchor:
            let k: FixtureKind = s.variant == 2 ? .bed : (s.variant == 0 ? .cosmeticsCounter : .rack)
            for u: Float in [-21, -14, -7, 7, 14, 21] {
                for v: Float in [6, 12, 18] {
                    if k == .bed { add(u, v, 2.0, 2.4, 0.65, .bed) } else { add(u, v, 3.0, 1.2, 1.2, k) }
                }
            }
            add(4.5, 3, 3.0, 0.8, 1.05, .register)
            return out
        default:
            break
        }
        // Generic retail: wall shelves on both sides, a register at the back, a 2 x 2 block of center fixtures.
        let wall: FixtureKind
        let center: FixtureKind
        var centerH: Float = 1.4
        var centerSize = V2(2.2, 1.0)
        switch s.kind {
        case .shoes: wall = .shoeWall; center = .display; centerH = 0.9
        case .books: wall = .bookcase; center = .bookcase; centerH = 1.7
        case .toys: wall = .shelf; center = .toyBin; centerH = 1.0
        case .jewelry: wall = .glassCase; center = .glassCase; centerH = 1.0; centerSize = V2(2.0, 0.8)
        case .beauty: wall = .shelf; center = .perfumeStand; centerH = 1.2
        case .candy: wall = .shelf; center = .candyBin; centerH = 1.0; centerSize = V2(1.6, 1.0)
        case .music: wall = s.variant == 1 ? .guitarWall : .shelf; center = .table; centerH = 1.0
        case .pets: wall = .petTank; center = .shelf
        case .electronics, .phone: wall = .shelf; center = .phoneTable; centerH = 0.95
        case .games: wall = .shelf; center = .shelf
        case .furniture: wall = .shelf; center = .bed; centerH = 0.6; centerSize = V2(2.0, 2.3)
        case .gifts: wall = .shelf; center = s.variant == 1 ? .massageChair : .table; centerH = s.variant == 1 ? 1.1 : 1.0
        default: wall = .wallShelf; center = s.kind == .clothing ? .rack : .clothesTable
        }
        add(-w / 2 + 0.5, d * 0.5 + 1.0, 0.6, d - 4.5, 2.2, wall, yaw: faceLeft)
        add(w / 2 - 0.5, d * 0.5 + 1.0, 0.6, d - 4.5, 2.2, wall, yaw: faceRight)
        // a rug under the middle of the shop floor (flat, no collision)
        add(0, d * 0.54, min(w * 0.55, 7), 5.5, 0, .rug)
        // mannequins in the display windows on both sides of the door
        if s.kind == .clothing && w >= 11 {
            let dw = min(w - 3, 8)
            for side: Float in [-1, 1] { add(side * (dw / 2 + 1.0), 1.4, 0.7, 0.7, 1.8, .mannequin) }
        }
        add(-w / 2 + 2.6, d - 2.2, 3.0, 0.8, 1.05, .register)
        let us: [Float] = w > 10 ? [-w * 0.2, w * 0.2] : [0]
        for u in us {
            for v in [d * 0.42, d * 0.66] { add(u, v, centerSize.x, centerSize.y, centerH, center) }
        }
        return out
    }

    static func browseSpots(for s: Store) -> [V2] {
        if let b = StoreLayoutMaps.browseSpots(for: s) { return b }
        let w = s.width, d = s.depth
        switch s.kind {
        case .foodCourt, .foodCounter:
            return []
        case .restroom:
            return [s.world(u: 0, v: 9)]
        case .security:
            return [s.world(u: 0, v: 6), s.world(u: -3, v: 8.8)]
        case .cinema:
            return [s.world(u: 0, v: 7.6), s.world(u: 10, v: 5.2), s.world(u: -10, v: 5.2), s.world(u: 16, v: 7), s.world(u: -16, v: 7)]
        case .arcade:
            return stride(from: Float(-9), through: 9, by: 6).flatMap { [s.world(u: $0, v: 4.8), s.world(u: $0, v: 13.2)] }
        case .anchor:
            var out: [V2] = []
            for u: Float in [-21, -7, 7, 21] { for v: Float in [4.2, 10, 16] { out.append(s.world(u: u, v: v)) } }
            return out
        default:
            break
        }
        let us: [Float] = w > 10 ? [-w * 0.2, w * 0.2] : [0]
        var out: [V2] = []
        let off: Float = s.kind == .furniture ? 2.1 : 1.3
        for u in us { out.append(s.world(u: u, v: d * 0.42 - off)) }
        out.append(s.world(u: -w / 2 + 1.6, v: d * 0.55))
        out.append(s.world(u: w / 2 - 1.6, v: d * 0.55))
        return out
    }

    /// Where the store's clerk stands (behind the register), facing the concourse.
    static func clerkSpot(for s: Store) -> Spot? {
        if let c = StoreLayoutMaps.clerkSpot(for: s) { return c }   // Spot?? : .some(nil) = 'no clerk here'
        switch s.kind {
        case .foodCourt, .restroom, .security: return nil
        case .foodCounter: return Spot(pos: v3(s.doorIn, s.y), yaw: yawOf(s.facing), level: s.level, tag: s.index)
        case .cinema: return Spot(pos: v3(s.world(u: 0, v: 10.2), s.y), yaw: yawOf(s.facing), level: s.level, tag: s.index)
        case .anchor: return Spot(pos: v3(s.world(u: 4.5, v: 4.1), s.y), yaw: yawOf(s.facing), level: s.level, tag: s.index)
        case .arcade: return Spot(pos: v3(s.world(u: -s.width / 2 + 2.2, v: s.depth - 0.7), s.y), yaw: yawOf(s.facing), level: s.level, tag: s.index)
        default: return Spot(pos: v3(s.world(u: -s.width / 2 + 2.6, v: s.depth - 1.15), s.y), yaw: yawOf(s.facing), level: s.level, tag: s.index)
        }
    }
}
