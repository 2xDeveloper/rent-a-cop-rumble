import Foundation
import simd

// The SUPERMARKET map ("MALWART SUPERCENTER") as data. One floor, 124 x 70 m, 8 m ceiling. Front (south, z = +35) faces
// the parking lot: two glass vestibules, 12 checkout lanes, security + restrooms, customer service, a snack bar food court.
// West wall: five little walled shops + general-merchandise zones (electronics, toys, clothing, home). Middle: 12 grocery
// aisle runs with a wide "action alley" down the center. Back wall: dairy, frozen, deli, butcher. East: produce, bakery,
// garden center (back door), liquor. Meters, x east, z south, y up.

enum MapSupermarket {
    // MARK: shared numbers (the props file reads these too)

    static let runXs: [Float] = [-31, -26, -21, -16, -11, -6, 6, 11, 16, 21, 26, 31]
    static let segs: [(Float, Float)] = [(-21.5, -5.0), (-1.8, 12.5)]
    static let aisleNames = ["CEREAL & BREAKFAST", "SNACKS & CHIPS", "SODA & WATER", "CLEANING", "PET FOOD", "CANNED GOODS",
                             "PASTA & SAUCE", "BABY", "PAPER GOODS", "HEALTH & BEAUTY", "COFFEE & TEA", "CANDY & PARTY"]
    static let groupNames = ["AISLES 1-2", "AISLES 3-4", "AISLES 5-6", "AISLES 7-8", "AISLES 9-10", "AISLES 11-12"]
    static let groupX: [Float] = [-28.5, -18.5, -8.5, 8.5, 18.5, 28.5]
    static let laneXs: [Float] = (0..<12).map { -17.6 + 3.2 * Float($0) }
    static let laneZ0: Float = 20.4, laneZ1: Float = 25.2
    static let shopNames: Set<String> = ["PILLS & THRILLS PHARMACY", "SEE-MORE OPTICAL", "NAIL IT NAILS", "CREDIT UNIONISH", "SCREEN DOCTOR", "BOOZE CRUISE LIQUOR"]
    static let ownNames: Set<String> = Set(groupNames).union(["DAIRY", "FROZEN FOODS", "DELI", "BUTCHER", "PRODUCE", "BAKERY", "GARDEN CENTER",
        "CHECKOUT", "ELECTRONICS", "TOYS", "CLOTHING", "HOME", "SNACK BAR"]).union(shopNames)

    static let S: V2 = V2(0, 1), N: V2 = V2(0, -1), E: V2 = V2(1, 0), W: V2 = V2(-1, 0)

    /// Fill `m` (empty) with this map. Mall.init then adds store walls, fixtures, decor spots, spatial index, nav.
    static func build(_ m: Mall) {
        m.levelCount = 1
        m.fountainRadius = 0
        m.site = Rect(-92, -52, 94, 90)
        m.building = Rect(-62, -35, 62, 35)
        m.slabs[0] = [m.site]
        m.openings[0] = [Rect(-31, 34.7, -25, 35.3), Rect(25, 34.7, 31, 35.3), Rect(48, -35.3, 54, -34.7)]
        m.exits = [
            Exit(name: "WEST ENTRANCE", door: Rect(-31, 34.7, -25, 35.3), inside: V2(-28, 27.5), outside: V2(-28, 44), facing: S),
            Exit(name: "EAST ENTRANCE", door: Rect(25, 34.7, 31, 35.3), inside: V2(28, 27.5), outside: V2(28, 44), facing: S),
            Exit(name: "GARDEN CENTER", door: Rect(48, -35.3, 54, -34.7), inside: V2(51, -31.5), outside: V2(51, -45), facing: N),
        ]
        // outer walls (8 m tall) + glass vestibules
        let H: Float = 8
        m.addWall(level: 0, V2(-62, -35), V2(62, -35), kind: .wall, h: H)
        m.addWall(level: 0, V2(-62, 35), V2(62, 35), kind: .wall, h: H)
        m.addWall(level: 0, V2(-62, -35), V2(-62, 35), kind: .wall, h: H)
        m.addWall(level: 0, V2(62, -35), V2(62, 35), kind: .wall, h: H)
        for (x0, x1) in [(Float(-34), Float(-22)), (22, 34)] {
            m.addWall(level: 0, V2(x0, 30), V2(x1, 30), kind: .glass, thick: 0.15, h: 3.5, gaps: [((x0 + x1) / 2 - 3, (x0 + x1) / 2 + 3)])
            m.addWall(level: 0, V2(x0, 30), V2(x0, 35), kind: .glass, thick: 0.15, h: 3.5)
            m.addWall(level: 0, V2(x1, 30), V2(x1, 35), kind: .glass, thick: 0.15, h: 3.5)
        }
        // MARK: stores
        let sec = m.addStore("SECURITY", .security, level: 0, rect: Rect(-62, 17, -50, 35), facing: N, accent: 0x1D2A44, door: 3)
        m.addStore("RESTROOMS", .restroom, level: 0, rect: Rect(-50, 17, -42, 35), facing: N, accent: 0x5A6B7C, door: 3)
        // west-wall shops (face east into the general-merchandise zones)
        let shops: [(String, StoreKind, UInt32)] = [("PILLS & THRILLS PHARMACY", .pharmacy, 0xD22B2B), ("SEE-MORE OPTICAL", .eyewear, 0x2A7DE1),
                                                   ("NAIL IT NAILS", .beauty, 0xFF4F9A), ("CREDIT UNIONISH", .gifts, 0x1B5E3A),
                                                   ("SCREEN DOCTOR", .phone, 0x00A3E0)]
        for (i, s) in shops.enumerated() {
            let z0 = Float(-35 + 8 * i)
            m.addStore(s.0, s.1, level: 0, rect: Rect(-62, z0, -54, z0 + 8), facing: E, accent: s.2, door: 3)
        }
        m.addStore("BOOZE CRUISE LIQUOR", .liquor, level: 0, rect: Rect(52, 9, 62, 16), facing: W, accent: 0x7A1F3D, door: 3)
        // general merchandise (open floor, facade on the x = -37 corridor)
        m.addStore("ELECTRONICS", .grocery, level: 0, rect: Rect(-54, -35, -37, -21), facing: E, accent: 0x1C4FD8, variant: 1)
        m.addStore("TOYS", .grocery, level: 0, rect: Rect(-54, -21, -37, -7), facing: E, accent: 0xF08A24, variant: 2)
        m.addStore("CLOTHING", .grocery, level: 0, rect: Rect(-54, -7, -37, 6), facing: E, accent: 0x7A1FA2, variant: 3)
        m.addStore("HOME", .grocery, level: 0, rect: Rect(-54, 6, -37, 15), facing: E, accent: 0x2E7D6B, variant: 4)
        // grocery aisle blocks (facade on the south cross alley)
        for (g, name) in groupNames.enumerated() {
            let cx = groupX[g]
            m.addStore(name, .grocery, level: 0, rect: Rect(cx - 5, -25, cx + 5, 15), facing: S, accent: 0x1E5AA8, variant: 0)
        }
        // back wall departments (facade on the north cross alley)
        m.addStore("DAIRY", .dairy, level: 0, rect: Rect(-37, -35, -12, -25), facing: S, accent: 0x3A8DDE)
        m.addStore("FROZEN FOODS", .frozen, level: 0, rect: Rect(-12, -35, 12, -25), facing: S, accent: 0x66C7E8)
        m.addStore("DELI", .deli, level: 0, rect: Rect(12, -35, 24, -25), facing: S, accent: 0xE8A33D)
        m.addStore("BUTCHER", .butcher, level: 0, rect: Rect(24, -35, 35, -25), facing: S, accent: 0xC62828)
        // east strip (facade on the x = 37 corridor)
        m.addStore("GARDEN CENTER", .grocery, level: 0, rect: Rect(37, -35, 62, -25), facing: W, accent: 0x2E8B3A, variant: 5)
        m.addStore("PRODUCE", .produce, level: 0, rect: Rect(37, -25, 62, -5), facing: W, accent: 0x43A047)
        m.addStore("BAKERY", .bakery, level: 0, rect: Rect(37, -5, 62, 9), facing: W, accent: 0xD9A066)
        // front: checkout lanes, food court
        let co = m.addStore("CHECKOUT", .checkout, level: 0, rect: Rect(-20, 17, 20, 27), facing: N, accent: 0x1E5AA8)
        m.addStore("SNACK BAR", .foodCourt, level: 0, rect: Rect(40, 17, 62, 35), facing: N, accent: 0xF2A33A, door: 22)
        m.addStore("SNACK BAR", .grocery, level: 0, rect: Rect(40, 17, 62, 29), facing: N, accent: 0xF2A33A, variant: 7)
        for (i, f) in [("SUBPAR", UInt32(0x1E7A3C)), ("PIZZA PRISON", 0xD7262E), ("BURRITO BUREAU", 0xF57F17)].enumerated() {
            let x0 = Float(42 + 6 * i)
            m.addStore(MapSupermarket.counterDef(m, f.0, f.1, 8 + i), level: 0, rect: Rect(x0, 30, x0 + 6, 35), facing: N)
        }

        // MARK: spawns, vehicles, panels
        let s0 = m.stores[sec]
        for (u, v) in [(Float(-3), Float(4)), (0, 4), (3, 4), (0, 7)] {
            let p = s0.world(u: u, v: v)
            m.guardSpawns.append(Spot(pos: V3(p.x, 0, p.y), yaw: yawOf(s0.facing), level: 0, tag: sec))
        }
        let east: Float = -.pi / 2
        m.vehicleSpawns = [
            (.cart, Spot(pos: V3(-57, 0, 11.4), yaw: east, level: 0)),
            (.scooter, Spot(pos: V3(-60.6, 0, 7.2), yaw: east, level: 0)),
            (.scooter, Spot(pos: V3(-60.6, 0, 8.9), yaw: east, level: 0)),
            (.scooter, Spot(pos: V3(-60.6, 0, 6.0), yaw: east, level: 0)),
        ]
        m.panels = [Spot(pos: V3(45, 0, -34.1), yaw: 0, level: 0), Spot(pos: V3(61.1, 0, -9.5), yaw: -.pi / 2, level: 0),
                    Spot(pos: V3(-61.1, 0, 15.2), yaw: .pi / 2, level: 0)]
        m.infoDesk = Spot(pos: V3(-38.5, 0, 25.0), yaw: 0, level: 0)

        // MARK: decor
        // customer service + kiosks + sample stands
        m.addDecor(.infoDesk, -38.5, 23, level: 0, size: V2(2.6, 2.6), h: 1.1, solid: .desk, round: true, label: "CUSTOMER SERVICE")
        m.addDecor(.kiosk, -30, 21.2, level: 0, size: V2(3.2, 1.8), h: 2.4, solid: .kiosk, label: "DEAD SEA-ISH")
        m.addDecor(.kiosk, 31, 21.2, level: 0, size: V2(3.2, 1.8), h: 2.4, solid: .kiosk, label: "PHONE CASES 4 LESS")
        m.addDecor(.sampleStand, -3.6, -11, level: 0, size: V2(1.7, 1.7), h: 1.4, solid: .kiosk, round: true, label: "FREE SAMPLES")
        m.addDecor(.sampleStand, 3.6, 6, level: 0, size: V2(1.7, 1.7), h: 1.4, solid: .kiosk, round: true, label: "FREE SAMPLES")
        // carts: vestibule rows + lot corrals
        for (x, z) in [(Float(-33.1), Float(32.4)), (-22.9, 32.4), (22.9, 32.4), (33.1, 32.4)] {
            m.addDecor(.cartRow, x, z, level: 0, size: V2(0.8, 4.2), h: 1.0, solid: .fixture)
        }
        for (x, z) in [(Float(-37), Float(50)), (37, 50), (-37, 62), (37, 62)] {
            m.addDecor(.cartRow, x, z, level: 0, size: V2(0.9, 6), h: 1.0, solid: .fixture)
        }
        // pallets in the cross alleys
        for (x, z) in [(Float(-14), Float(-23.6)), (14, -23.6), (-14, 14.9), (14, 14.9), (-3, -23.4), (3.2, -23.4), (-3, 14.8), (3, 14.8)] {
            m.addDecor(.pallet, x, z, level: 0, yaw: x > 0 ? 0.2 : -0.15, size: V2(1.3, 1.1), h: 1.3, solid: .fixture)
        }
        m.addDecor(.pallet, 41.5, 12.5, level: 0, size: V2(1.3, 1.1), h: 1.3, solid: .fixture)
        m.addDecor(.pallet, 44.2, 12.8, level: 0, size: V2(1.3, 1.1), h: 1.3, solid: .fixture)
        // vending machines (soda/snacks) on the restroom wall, claw + gumball machines by the food court
        m.addDecor(.vending, -41.45, 29.5, level: 0, yaw: -.pi / 2, size: V2(1.0, 0.8), h: 2.0, solid: .vending, label: "SODA")
        m.addDecor(.vending, -41.45, 31.0, level: 0, yaw: -.pi / 2, size: V2(1.0, 0.8), h: 2.0, solid: .vending, label: "SNACKS")
        m.addDecor(.vending, 39.45, 20.5, level: 0, yaw: .pi / 2, size: V2(1.0, 0.8), h: 2.0, solid: .vending, label: "CLAW MACHINE")
        m.addDecor(.vending, 39.45, 22.2, level: 0, yaw: .pi / 2, size: V2(1.0, 0.8), h: 2.0, solid: .vending, label: "GUMBALLS")
        m.addDecor(.vending, 39.45, 23.9, level: 0, yaw: .pi / 2, size: V2(1.0, 0.8), h: 2.0, solid: .vending, label: "CLAW MACHINE")
        m.addDecor(.vending, 39.45, 25.6, level: 0, yaw: .pi / 2, size: V2(1.0, 0.8), h: 2.0, solid: .vending, label: "GUMBALLS")
        m.addDecor(.vending, 37.4, 12.6, level: 0, yaw: -.pi / 2, size: V2(1.0, 0.8), h: 2.0, solid: .vending, label: "SODA")
        // benches + planters + trash
        for x: Float in [-12, 12] { m.addDecor(.bench, x, 34.2, level: 0, yaw: 0, size: V2(2.2, 0.7), h: 0.5, solid: .bench) }
        m.addDecor(.bench, -45.8, 15.6, level: 0, yaw: 0, size: V2(2.2, 0.7), h: 0.5, solid: .bench)
        m.addDecor(.planter, -20.8, 32.5, level: 0, size: V2(1.3, 1.3), h: 0.9, solid: .planter, round: true)
        m.addDecor(.planter, 20.8, 32.5, level: 0, size: V2(1.3, 1.3), h: 0.9, solid: .planter, round: true)
        for (x, z) in [(Float(-20.8), Float(27.6)), (20.8, 27.6), (-36, 19), (36, 19), (-12, 31), (12, 31), (-36.4, 33.5), (47, 28), (59, 28.6), (-36, -33.5)] {
            m.addDecor(.trash, x, z, level: 0, size: V2(0.7, 0.7), h: 1.0, solid: .trash, round: true)
        }
        // garden center greenery
        for (x, z) in [(Float(59.5), Float(-32.8)), (40.2, -33.4), (59.5, -26.4)] {
            m.addDecor(.tree, x, z, level: 0, size: V2(1.8, 1.8), h: 0.8, solid: .planter, round: true)
        }
        // food court: 3 x 3 tables with 4 seats each
        for z: Float in [20.2, 23.4, 26.6] {
            for x: Float in [44, 50, 56] {
                m.addDecor(.foodTable, x, z, level: 0, size: V2(1.2, 1.2), h: 0.75, solid: .table, round: true)
                for (dx, dz) in [(Float(0.95), Float(0)), (-0.95, 0), (0, 0.95), (0, -0.95)] {
                    m.seats.append(Spot(pos: V3(x + dx, 0, z + dz), yaw: yawOf(V2(-dx, -dz)), level: 0, tag: m.decor.count - 1))
                }
            }
        }
        // wall spots for graffiti on long walls (shop facades add theirs automatically)
        for (x, z, yaw) in [(Float(-8), Float(34.15), Float.pi), (8, 34.15, Float.pi), (35.8, -34.2, 0), (61.2, -12, -Float.pi / 2)] {
            m.wallSpots.append(Spot(pos: V3(x, 0, z), yaw: yaw, level: 0, tag: co))
        }
        // parking lot
        buildLot(m)
    }

    private static func counterDef(_ m: Mall, _ name: String, _ c: UInt32, _ v: Int) -> Mall.SD {
        Mall.SD(name: name, kind: .foodCounter, accent: c, value: 9, variant: UInt8(v), door: 5)
    }

    private static func buildLot(_ m: Mall) {
        var k: UInt32 = 7
        let corrals = [Rect(-37.6, 47, -36.4, 53), Rect(36.4, 47, 37.6, 53), Rect(-37.7, 59, -36.3, 65), Rect(36.3, 59, 37.7, 65)]
        func car(_ x: Float, _ z: Float, _ yaw: Float) {
            k &+= 1
            if hash32(k &* 2654435761) % 100 < 32 { return }
            let r = Rect(center: V2(x, z), size: V2(2.0, 4.6)).inflated(0.4)
            if corrals.contains(where: { $0.intersects(r) }) { return }
            if (abs(x + 28) < 5.5 || abs(x - 28) < 5.5) && z < 70 { return }      // crosswalk lanes in front of the doors
            m.addDecor(.car, x, z, level: 0, yaw: yaw, size: V2(2.0, 4.6), h: 1.5, solid: .car)
        }
        for z: Float in [48.8, 54.2, 66.4, 71.8] {
            let yaw: Float = (z == 48.8 || z == 66.4) ? 0 : .pi
            for x in stride(from: Float(-84), through: 84, by: 3.0) { car(x, z, yaw) }
        }
        for (x, z) in [(Float(-60), Float(60.5)), (-12, 60.5), (12, 60.5), (60, 60.5), (-72, 42), (-45, 42), (45, 42), (72, 42), (-80, -20), (-80, 20), (80, -20), (80, 20)] {
            m.addDecor(.lamp, x, z, level: 0, size: V2(0.4, 0.4), h: 8, solid: .lamp, round: true)
        }
    }

    // MARK: store interiors

    private struct Plan {
        var fx: [Fixture] = []
        var browse: [V2] = []
        var clerk: Spot?? = .some(nil)
    }

    private static func box(_ x0: Float, _ z0: Float, _ x1: Float, _ z1: Float, _ h: Float, _ k: FixtureKind, _ yaw: Float, _ v: Int = 0) -> Fixture {
        Fixture(rect: Rect(x0, z0, x1, z1), height: h, kind: k, yaw: yaw, variant: UInt8(v))
    }

    private static func plan(for s: Store) -> Plan? {
        guard ownNames.contains(s.name) else { return nil }
        var p = Plan()
        let yN: Float = 0, yS: Float = .pi, yE: Float = -.pi / 2, yW: Float = .pi / 2
        func clerkAt(_ x: Float, _ z: Float, _ face: V2) -> Spot? { Spot(pos: V3(x, 0, z), yaw: yawOf(face), level: 0, tag: s.index) }
        if let g = groupNames.firstIndex(of: s.name) {
            for i in (2 * g)..<(2 * g + 2) {
                let x = runXs[i]
                for sg in segs { p.fx.append(box(x - 0.7, sg.0, x + 0.7, sg.1, 2.0, .aisleShelf, yW, i)) }
                p.fx.append(box(x - 0.75, -22.4, x + 0.75, -21.5, 1.5, .endcap, yN, i))
                p.fx.append(box(x - 0.75, 12.5, x + 0.75, 13.4, 1.5, .endcap, yS, i))
            }
            let cx = groupX[g]
            for z: Float in [-23.3, -19, -14.5, -10, -3.4, 2.5, 7, 11] { p.browse.append(V2(cx, z)) }
            if g == 3 { for z: Float in [-18, -8.5, -2, 9.5] { p.browse.append(V2(0, z)) } }
            if g == 2 { for z: Float in [-18, -8.5] { p.browse.append(V2(-0.2, z)) } }
            return p
        }
        switch s.name {
        case "DAIRY":
            p.fx = [box(-36.5, -35, -13.5, -33.8, 2.2, .fridgeWall, yS, 0), box(-34, -30.5, -16, -29.2, 2.0, .fridgeWall, yS, 1)]
            p.browse = [V2(-30, -27.4), V2(-22, -27.4), V2(-26, -32.2), V2(-18, -32.2), V2(-32, -32.2)]
        case "FROZEN FOODS":
            p.fx = [box(-11.5, -35, 11.5, -33.8, 2.2, .freezerCase, yS, 0), box(-9, -30.8, -2, -29.4, 1.0, .freezerCase, yS, 1),
                    box(2, -30.8, 9, -29.4, 1.0, .freezerCase, yS, 1)]
            p.browse = [V2(-6, -27.4), V2(6, -27.4), V2(0, -32.2), V2(-7, -32.2), V2(7, -32.2)]
        case "DELI":
            p.fx = [box(13, -31.4, 23, -30.2, 1.15, .deliCase, yS, 0), box(13, -35, 23, -34.4, 2.0, .wallShelf, yS, 0)]
            p.browse = [V2(15, -27.8), V2(18, -27.8), V2(21.5, -27.8)]
            p.clerk = clerkAt(18, -32.6, S)
        case "BUTCHER":
            p.fx = [box(25, -31.4, 34, -30.2, 1.15, .deliCase, yS, 1), box(25, -35, 34, -34.4, 2.0, .wallShelf, yS, 1)]
            p.browse = [V2(27, -27.8), V2(30, -27.8), V2(33, -27.8)]
            p.clerk = clerkAt(29.5, -32.6, S)
        case "GARDEN CENTER":
            p.fx = [box(39, -29.4, 46, -28.2, 0.9, .produceTable, yS, 6), box(53, -29.4, 60.5, -28.2, 0.9, .produceTable, yS, 6),
                    box(39, -27.2, 46, -26, 0.9, .produceTable, yS, 6), box(53, -27.2, 60.5, -26, 0.9, .produceTable, yS, 6),
                    box(38.5, -35, 43.5, -34, 1.8, .shelf, yS, 7), box(56, -35, 61.5, -34, 1.8, .shelf, yS, 7)]
            p.browse = [V2(44, -31.5), V2(57, -31.5), V2(50, -27.4), V2(42.5, -24.6)]
        case "PRODUCE":
            for (ci, x) in [Float(41.5), 46.5, 51.5, 56.5].enumerated() {
                p.fx.append(box(x - 0.8, -23.5, x + 0.8, -16.2, 0.95, .produceTable, yW, ci))
                p.fx.append(box(x - 0.8, -13.8, x + 0.8, -6.5, 0.95, .produceTable, yW, (ci + 2) % 4))
            }
            p.fx.append(box(60.4, -23.5, 62, -16, 1.6, .produceTable, yW, 4))
            for x: Float in [44, 49, 54, 59] { for z: Float in [-20, -15, -10] { p.browse.append(V2(x, z)) } }
        case "BAKERY":
            p.fx = [box(58.2, -3.5, 59.7, 6, 1.1, .bakeryCase, yW, 0), box(43.8, -3.5, 45.2, 6, 1.9, .aisleShelf, yW, 12),
                    box(50, -3.5, 51.4, 6, 1.9, .aisleShelf, yW, 12), box(54.2, -2, 56.2, 4, 1.0, .bakeryCase, yW, 1)]
            p.browse = [V2(41, -2), V2(41, 5.5), V2(47.6, -2), V2(47.6, 3), V2(47.6, 7), V2(52.6, 7.2), V2(52.6, -3.2), V2(57.2, 7.2)]
            p.clerk = clerkAt(60.9, 1.2, W)
        case "CHECKOUT":
            for (i, x) in laneXs.enumerated() { p.fx.append(box(x - 0.65, laneZ0, x + 0.65, laneZ1, 1.0, .checkoutLane, yN, i + 1)) }
            for i in 0..<11 { p.browse.append(V2(laneXs[i] + 1.6, 21.5)) }
        case "SNACK BAR":
            if s.kind == .grocery {
                for z: Float in [21.8, 25.0] { for x: Float in [47, 53, 59] { p.browse.append(V2(x, z)) } }
                p.browse.append(V2(41.8, 18.8)); p.browse.append(V2(60.6, 18.8))
            } else { return nil }
        case "ELECTRONICS":
            p.fx = [box(-51, -35, -38, -34.3, 2.2, .wallShelf, yS, 1), box(-49, -30.6, -46, -29.4, 0.95, .phoneTable, yS), box(-44, -30.6, -41, -29.4, 0.95, .phoneTable, yS),
                    box(-49, -25.6, -46, -24.4, 0.95, .phoneTable, yS), box(-44, -25.6, -41, -24.4, 0.95, .phoneTable, yS)]
            p.browse = [V2(-47, -32.6), V2(-42, -32.6), V2(-45.2, -27.9), V2(-39.8, -27.5), V2(-45, -22.6)]
        case "TOYS":
            for x: Float in [-49.5, -45, -41.5] { for z: Float in [-18.5, -12.5] { p.fx.append(box(x - 1.2, z - 0.6, x + 1.2, z + 0.6, 1.0, .toyBin, yS)) } }
            p.browse = [V2(-47, -15.5), V2(-43, -15.5), V2(-47, -9.5), V2(-43, -9.5), V2(-47, -20), V2(-40, -19.2)]
        case "CLOTHING":
            for x: Float in [-49, -44] { for z: Float in [-4.5, -0.5, 3.5] { p.fx.append(box(x - 1.5, z - 0.6, x + 1.5, z + 0.6, 1.2, .rack, yS)) } }
            p.fx.append(box(-41.2, -5.8, -40.5, -5.1, 1.8, .mannequin, yS)); p.fx.append(box(-41.2, 4.2, -40.5, 4.9, 1.8, .mannequin, yS))
            p.browse = [V2(-46.5, -2.5), V2(-46.5, 1.5), V2(-46.5, -6.2), V2(-46.5, 5.4), V2(-40.4, -2.5), V2(-40.4, 1.5)]
        case "HOME":
            p.fx = [box(-51, 7, -48.8, 9.4, 0.65, .bed, yS), box(-47, 7, -44.8, 9.4, 0.65, .bed, yS), box(-43.5, 12.6, -40.6, 13.8, 0.85, .sofa, yS),
                    box(-49.5, 12.8, -46.5, 14.0, 0.85, .sofa, yS)]
            p.browse = [V2(-47.9, 11), V2(-44, 11), V2(-41.8, 8.4), V2(-45, 14.6)]
        default:
            guard shopNames.contains(s.name) else { return nil }
            let w = s.width, d = s.depth
            let front = yawOf(s.facing)
            let wAx = V2(-s.facing.y, s.facing.x)
            let fl = yawOf(wAx), fr = yawOf(-wAx)
            func add(_ u: Float, _ v: Float, _ su: Float, _ sv: Float, _ h: Float, _ k: FixtureKind, _ yaw: Float, _ vr: Int = 0) {
                p.fx.append(Fixture(rect: s.localRect(u: u, v: v, su: su, sv: sv), height: h, kind: k, yaw: yaw, variant: UInt8(vr)))
            }
            if s.kind == .liquor {
                add(0, d - 0.4, w - 1.2, 0.7, 2.1, .wineRack, front); add(-w / 2 + 0.5, 4.2, 0.7, 4.0, 2.1, .wineRack, fl); add(w / 2 - 0.5, 4.2, 0.7, 4.0, 2.1, .wineRack, fr)
                add(0, 4.6, 2.4, 1.0, 1.2, .wineRack, front, 1)
            } else {
                add(0, d - 0.4, w - 1.2, 0.6, 2.2, .wallShelf, front)
                add(-w / 2 + 0.5, 4.4, 0.6, 4.4, 2.2, .wallShelf, fl)
                add(w / 2 - 0.5, 4.4, 0.6, 4.4, 2.2, .wallShelf, fr)
                add(0, 5.5, 3.0, 0.9, 1.05, s.kind == .pharmacy ? .pharmacyCounter : .register, front)
            }
            p.browse = [s.world(u: -2.1, v: 3.2), s.world(u: 2.1, v: 3.2)]
            let c = s.world(u: 0, v: 6.4)
            p.clerk = Spot(pos: V3(c.x, 0, c.y), yaw: yawOf(s.facing), level: 0, tag: s.index)
        }
        return p
    }

    /// Fixtures for stores of this map's kinds (nil = not mine).
    static func fixtures(for s: Store) -> [Fixture]? { plan(for: s)?.fx }
    static func browseSpots(for s: Store) -> [V2]? { plan(for: s)?.browse }
    /// .some(spot) / .some(nil) = no clerk; nil = not mine.
    static func clerkSpot(for s: Store) -> Spot?? { plan(for: s)?.clerk }
}
