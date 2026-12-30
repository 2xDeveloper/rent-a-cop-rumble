import Foundation
import simd

// The AIRPORT map ("DELAYED INTERNATIONAL") as data: slabs, stores/areas, outer walls + exits, escalators, decor,
// spawns, panels, wall spots... plus the store-interior layouts for this map's StoreKinds.
//
// Two levels. x east, z south. Building x in [-72, 72], z in [-57, 13].
//  L1 (y 0)  arrivals: baggage claim (4 carousels, z -53..-25), rental counters, info desk, curb doors on the south
//            wall (z 13), SECURITY office (SW), restrooms (SE). Atrium (void) x -24..24, z -5..5 with 2 escalator pairs.
//  L2 (y 6)  departures: landside check-in hall (z -15..13), TSA checkpoint (x -12..12, z -27..-9) through the
//            divider wall z = -15, airside: shop row z -27..-15 (lounge, duty free, news, cafe | food court, tech),
//            concourse walkway z -41..-27, 8 gates z -57..-41 along the glass north wall with jet bridges + planes.

enum MapAirport {
    // MARK: layout constants (shared with PropsAir* / MallShell airport code)
    static let B = Rect(-72, -57, 72, 13)
    static let ceilingY2: Float = 15            // L2 ceiling (absolute y)
    static let gateCount = 8
    static func gateCenterX(_ i: Int) -> Float { -63 + 18 * Float(i) }
    static let gateFaceZ: Float = -41           // gate areas face the walkway here
    static let columnXs: [Float] = [-64, -32, 0, 32, 64]
    static let columnZ: Float = -34
    static let curbExitXs: [Float] = [-40, -13, 13, 40]
    static let planeGates: [Int] = [0, 2, 4, 6]
    static let bridgeDX: Float = 7              // jet bridge x offset from the gate center
    static let planeDX: Float = bridgeDX - 3.5  // fuselage x offset from the gate center
    static let canopyColumnXs: [Float] = [-56, -26, 0, 26, 56]
    static let carRentalRect = Rect(22, -17, 58, -9)
    static let belts: [Float] = [-48, -16, 16, 48]
    static let beltZ: Float = -39

    /// Fill `m` (empty) with this map. Mall.init then adds store walls, fixtures, decor spots, spatial index, nav.
    static func build(_ m: Mall) {
        m.levelCount = 2
        m.site = Rect(-130, -140, 130, 58)
        m.building = B
        m.fountainRadius = 0
        m.slabs[0] = [m.site]
        m.slabs[1] = [Rect(-72, -57, 72, -5), Rect(-72, 5, 72, 13), Rect(-72, -5, -24, 5), Rect(24, -5, 72, 5)]
        m.slabs[2] = []
        m.voids = [Rect(-24, -5, 24, 5)]

        // exits (curb doors on the south wall of L1)
        m.openings[0] = curbExitXs.map { Rect($0 - 3, 12.5, $0 + 3, 13.5) }
        let exitNames = ["ARRIVALS DOOR 1", "ARRIVALS DOOR 2", "ARRIVALS DOOR 3", "ARRIVALS DOOR 4"]
        m.exits = curbExitXs.enumerated().map { (i, x) in
            Exit(name: exitNames[i], door: Rect(x - 3, 12.7, x + 3, 13.3), inside: V2(x, 9), outside: V2(x, 29), facing: V2(0, 1))
        }

        // outer walls
        m.addWall(level: 0, V2(-72, -57), V2(72, -57), kind: .wall)
        m.addWall(level: 0, V2(-72, -57), V2(-72, -5), kind: .wall)
        m.addWall(level: 0, V2(72, -57), V2(72, -5), kind: .wall)
        m.addWall(level: 0, V2(-60, 13), V2(60, 13), kind: .glass, thick: 0.2)
        m.addWall(level: 1, V2(-72, -57), V2(72, -57), kind: .glass, thick: 0.2, h: 9)
        m.addWall(level: 1, V2(-72, 13), V2(72, 13), kind: .glass, thick: 0.2, h: 9)
        m.addWall(level: 1, V2(-72, -57), V2(-72, 13), kind: .wall, h: 9)
        m.addWall(level: 1, V2(72, -57), V2(72, 13), kind: .wall, h: 9)
        // security checkpoint: glass screens close the sides of the divider gap (lanes stay open)
        m.addWall(level: 1, V2(-12, -15), V2(-9.5, -15), kind: .glass, thick: 0.2, h: 2.4)
        m.addWall(level: 1, V2(9.5, -15), V2(12, -15), kind: .glass, thick: 0.2, h: 2.4)

        // L1 stores
        let sec = m.addStore("SECURITY", .security, level: 0, rect: Rect(-72, -5, -60, 13), facing: V2(0, -1), accent: 0x1D2A44, door: 3)
        m.addStore("RESTROOMS", .restroom, level: 0, rect: Rect(60, -5, 72, 13), facing: V2(0, -1), accent: 0x5A6B7C, door: 3)
        m.addStore("BAGGAGE CLAIM", .baggage, level: 0, rect: Rect(-68, -53, 68, -25), facing: V2(0, 1), accent: 0xF2C230)
        m.addStore("ROLL-A-CAR RENTALS", .checkIn, level: 0, rect: carRentalRect, facing: V2(0, 1), accent: 0xE8A317, variant: 9)

        // L2 gates
        for i in 0..<gateCount {
            let x0 = -72 + 18 * Float(i)
            m.addStore("GATE A\(i + 1)", .gate, level: 1, rect: Rect(x0, -57, x0 + 18, -41), facing: V2(0, 1), accent: 0xF2C230, variant: UInt8(i + 1))
        }
        // L2 shop row (back walls = the divider between landside and airside)
        m.addStore("SKY CLUB-ISH", .lounge, level: 1, rect: Rect(-72, -27, -48, -15), facing: V2(0, -1), accent: 0x3B2A6B, door: 4)
        m.addStore("DUTY FREE-ISH", .dutyFree, level: 1, rect: Rect(-48, -27, -36, -15), facing: V2(0, -1), accent: 0xC8A24B)
        m.addStore("NEWS & WOES", .newsstand, level: 1, rect: Rect(-36, -27, -24, -15), facing: V2(0, -1), accent: 0xE53935)
        m.addStore("BEAN THERE DONE THAT", .cafe, level: 1, rect: Rect(-24, -27, -12, -15), facing: V2(0, -1), accent: 0x2E7D32)
        m.addStore("SECURITY CHECKPOINT", .securityCheck, level: 1, rect: Rect(-12, -27, 12, -9), facing: V2(0, -1), accent: 0x1E5FBF)
        m.addStore("FOOD COURT", .foodCourt, level: 1, rect: Rect(12, -20, 60, -15), facing: V2(0, -1), accent: 0xF2A33A)
        let foods: [(String, UInt32)] = [("PANDA EXCESS", 0xD7262E), ("SBARROW", 0x1E7A3C), ("ORANGE JULIAN", 0xF57F17),
                                         ("UNCLE DAN'S PRETZELS", 0x1F4E9C), ("CINNAMONSTER", 0x6D3B1F),
                                         ("DOG ON A STICK", 0xF2D021), ("SAMURAI SAL'S", 0xB71C1C), ("TACO BELLE", 0x6A1B9A)]
        for (i, f) in foods.enumerated() {
            let x0 = Float(12 + 6 * i)
            m.addStore(f.0, .foodCounter, level: 1, rect: Rect(x0, -20, x0 + 6, -15), facing: V2(0, -1), accent: f.1, door: 5, variant: UInt8(i), value: 9)
        }
        m.addStore("CHARGE-A-HOLIC", .electronics, level: 1, rect: Rect(60, -27, 72, -15), facing: V2(0, -1), accent: 0x00A3E0)
        // L2 check-in hall (airline counters)
        let airlines: [(String, UInt32, Rect, V2)] = [
            ("SOUTHWORST AIRLINES", 0x1F4E9C, Rect(-70, -13, -46, -5), V2(0, 1)),
            ("SPIRITLESS AIR", 0xF2C230, Rect(-46, -13, -26, -5), V2(0, 1)),
            ("JETBLEW", 0x1E88E5, Rect(26, -13, 46, -5), V2(0, 1)),
            ("UNTIED AIRLINES", 0x3A4A9A, Rect(46, -13, 70, -5), V2(0, 1)),
            ("FRONTIER-ISH", 0x2E9E4E, Rect(-70, 4, -46, 13), V2(0, -1)),
            ("DELTA FORCE AIR", 0xC8102E, Rect(46, 4, 70, 13), V2(0, -1)),
        ]
        for (i, a) in airlines.enumerated() {
            m.addStore(a.0, .checkIn, level: 1, rect: a.2, facing: a.3, accent: a.1, variant: UInt8(i + 1))
        }

        // structural columns (white round pillars through both floors, on the walkway line)
        for x in columnXs {
            m.addSolid(Rect(center: V2(x, columnZ), size: V2(0.9, 0.9)), level: 0, h: 6, kind: .column, round: true)
            m.addSolid(Rect(center: V2(x, columnZ), size: V2(0.9, 0.9)), level: 1, h: 9, kind: .column, round: true)
        }
        // entrance canopy columns (L1 curb side)
        for x in canopyColumnXs {
            m.addSolid(Rect(center: V2(x, 18.5), size: V2(0.7, 0.7)), level: 0, h: 5.7, kind: .column, round: true)
        }

        buildEscalators(m)
        buildDecor(m)
        buildSpots(m, security: sec)
    }

    // MARK: escalators + atrium railings

    private static func buildEscalators(_ m: Mall) {
        let w: Float = 1.2, landing: Float = 1.6
        for (bx, tx) in [(Float(-9.6), Float(-24)), (Float(9.6), Float(24))] {
            let upId = m.escalators.count
            m.escalators.append(Escalator(id: upId, lower: 0, upper: 1, bottom: V2(bx, -0.8), top: V2(tx, -0.8), width: w, up: true, landing: landing))
            m.escalators.append(Escalator(id: upId + 1, lower: 0, upper: 1, bottom: V2(bx, 0.8), top: V2(tx, 0.8), width: w, up: false, landing: landing))
            let x0 = min(bx, tx), x1 = max(bx, tx)
            let rise = Mall.floorY[1] - Mall.floorY[0] + 1.1
            for lv in [0, 1] {
                for (z0, z1) in [(Float(-1.6), Float(-1.4)), (Float(-0.2), Float(0.2)), (Float(1.4), Float(1.6))] {
                    m.addSolid(Rect(x0, z0, x1, z1), level: lv, h: rise, kind: .escalator, base: Mall.floorY[0] - Mall.floorY[lv])
                }
            }
            let dir: Float = tx > bx ? 1 : -1
            let fx0 = bx + dir * 0.8
            m.addSolid(Rect(min(fx0, tx), -1.6, max(fx0, tx), 1.6), level: 0, h: Mall.storyHeight, kind: .escalator)
        }
        for v in m.voids {
            for z in [v.minZ, v.maxZ] { m.addWall(level: 1, V2(v.minX, z), V2(v.maxX, z), kind: .railing, thick: 0.2, h: 1.1) }
            for x in [v.minX, v.maxX] {
                var gaps: [(Float, Float)] = []
                for e in m.escalators where e.upper == 1 && abs(e.top.x - x) < 0.8 { gaps.append((-1.6, 1.6)); break }
                m.addWall(level: 1, V2(x, v.minZ), V2(x, v.maxZ), kind: .railing, thick: 0.2, h: 1.1, gaps: gaps)
            }
        }
    }

    // MARK: decor

    private static func buildDecor(_ m: Mall) {
        let n: Float = 0, s: Float = .pi
        let west: Float = .pi / 2, east: Float = -.pi / 2
        // ---- L1
        m.addDecor(.infoDesk, 0, -8.6, level: 0, size: V2(2.6, 2.6), h: 1.1, solid: .desk, round: true, label: "INFO")
        m.addDecor(.kiosk, -34, -8, level: 0, size: V2(3.2, 1.8), h: 2.4, solid: .kiosk, label: "DEAD SEA-ISH")
        m.addDecor(.kiosk, -50, 6, level: 0, size: V2(3.2, 1.8), h: 2.4, solid: .kiosk, label: "NECK PILLOWZ")
        m.addDecor(.kiosk, 50, 6, level: 0, size: V2(3.2, 1.8), h: 2.4, solid: .kiosk, label: "CHARGE-ISH")
        m.addDecor(.directory, -28, -22, level: 0, size: V2(1.2, 0.4), h: 2.2, solid: .kiosk, label: "DIRECTORY")
        m.addDecor(.vending, -71.3, -14, level: 0, yaw: -.pi / 2, size: V2(1.0, 0.8), h: 2.0, solid: .vending, label: "SODA")
        m.addDecor(.vending, -71.3, -10, level: 0, yaw: -.pi / 2, size: V2(1.0, 0.8), h: 2.0, solid: .vending, label: "SNACKS")
        m.addDecor(.vending, 71.3, -14, level: 0, yaw: .pi / 2, size: V2(1.0, 0.8), h: 2.0, solid: .vending, label: "SNACKS")
        m.addDecor(.vending, 71.3, -10, level: 0, yaw: .pi / 2, size: V2(1.0, 0.8), h: 2.0, solid: .vending, label: "SODA")
        for (x, z) in [(Float(-26), Float(10.5)), (26, 10.5), (-55, 10.5), (55, 10.5)] {
            m.addDecor(.palm, x, z, level: 0, size: V2(1.7, 1.7), h: 0.8, solid: .planter, round: true)
        }
        for (x, z) in [(Float(-47), Float(10.8)), (-5, 10.8), (5, 10.8), (47, 10.8), (-60, -12), (60, -12)] {
            m.addDecor(.luggageCart, x, z, level: 0, yaw: Float(Int(x) % 3) * 0.5, size: V2(1.2, 0.7), h: 1.1, solid: .fixture)
        }
        for (x, z) in [(Float(-20), Float(-19)), (20, -19), (0, -20), (-48, 3), (48, 3), (-20, 9), (20, 9)] {
            m.addDecor(.trash, x, z, level: 0, size: V2(0.7, 0.7), h: 1.0, solid: .trash, round: true)
        }
        // free-standing seat rows in the arrivals hall (4 seats each)
        for (x, z, yaw) in [(Float(-12), Float(-20.5), s), (12, -20.5, s), (-34, 7.5, n), (34, 7.5, n)] {
            m.addDecor(.seatRow, x, z, level: 0, yaw: yaw, size: V2(2.4, 0.7), h: 0.9, solid: .bench)
            addSeatRow(m, x: x, z: z, yaw: yaw, level: 0, n: 4)
        }
        // taxi / pickup lane: cars on the curb (never in front of a door)
        for x: Float in [-62, -54, -26, -20, 0, 20, 26, 54, 62] {
            m.addDecor(.car, x, 21.5, level: 0, yaw: .pi / 2, size: V2(2.0, 4.6), h: 1.5, solid: .car)
        }
        for x: Float in [-33, 33] { m.addDecor(.lamp, x, 38, level: 0, size: V2(0.4, 0.4), h: 8, solid: .lamp, round: true) }
        // flight boards over the baggage hall
        m.addDecor(.flightBoard, -32, -30, level: 0, yaw: west, size: V2(3.4, 5.4), h: 0, solid: nil, label: "ARRIVALS")
        m.addDecor(.flightBoard, 32, -30, level: 0, yaw: west, size: V2(3.4, 5.4), h: 0, solid: nil, label: "ARRIVALS")

        // ---- L2
        for i in 0..<gateCount {
            let gx = gateCenterX(i)
            m.addDecor(.jetBridge, gx + bridgeDX, -57, level: 1, yaw: 0, size: V2(2.9, planeGates.contains(i) ? 8 : 5), h: 0, solid: nil, label: "\(i)")
            m.addDecor(.trash, gx + 8.3, -43, level: 1, size: V2(0.7, 0.7), h: 1.0, solid: .trash, round: true)
        }
        for i in planeGates {
            let gx = gateCenterX(i)
            m.addDecor(.plane, gx + planeDX, -76, level: 0, yaw: .pi, size: V2(32, 38), h: 0, solid: nil, label: "\(i)")
        }
        for x: Float in [-48, -16, 16, 48] {
            m.addDecor(.flightBoard, x, columnZ, level: 1, yaw: west, size: V2(4.4, 9), h: 0, solid: nil, label: "DEPARTURES")
        }
        for x: Float in [-50, 50] {
            m.addDecor(.flightBoard, x, 0, level: 1, yaw: west, size: V2(4.4, 9), h: 0, solid: nil, label: "DEPARTURES")
        }
        m.addDecor(.kiosk, -54, -30, level: 1, size: V2(3.2, 1.8), h: 2.4, solid: .kiosk, label: "SELFIE-STIX")
        m.addDecor(.kiosk, 54, -30, level: 1, size: V2(3.2, 1.8), h: 2.4, solid: .kiosk, label: "PASSPORT PHOTOZ")
        m.addDecor(.directory, 0, -29, level: 1, size: V2(1.2, 0.4), h: 2.2, solid: .kiosk, label: "DIRECTORY")
        m.addDecor(.directory, -36, -3, level: 1, size: V2(1.2, 0.4), h: 2.2, solid: .kiosk, label: "DIRECTORY")
        for (x, z, yaw) in [(Float(-71.3), Float(-31), -.pi / 2), (71.3, -31, Float.pi / 2), (-71.3, 0, -.pi / 2), (71.3, 0, Float.pi / 2)] {
            m.addDecor(.vending, x, z, level: 1, yaw: yaw, size: V2(1.0, 0.8), h: 2.0, solid: .vending, label: x < 0 ? "SODA" : "SNACKS")
        }
        for (x, z) in [(Float(-30), Float(-3.5)), (-30, 3.5), (30, -3.5), (30, 3.5), (-58, 0), (58, 0), (-40, -30), (40, -30)] {
            m.addDecor(.palm, x, z, level: 1, size: V2(1.7, 1.7), h: 0.8, solid: .planter, round: true)
        }
        for (x, z) in [(Float(-16), Float(9.5)), (16, 9.5), (-62, -2), (62, -2)] {
            m.addDecor(.luggageCart, x, z, level: 1, yaw: Float(Int(abs(x)) % 4) * 0.4, size: V2(1.2, 0.7), h: 1.1, solid: .fixture)
        }
        for (x, z) in [(Float(-8), Float(-8)), (8, -8), (-62, 3), (62, 3), (13, -30), (59, -30), (-14, -30), (-56, -30)] {
            m.addDecor(.trash, x, z, level: 1, size: V2(0.7, 0.7), h: 1.0, solid: .trash, round: true)
        }
        // landside seat rows in the check-in hall
        for (x, z, yaw) in [(Float(-36), Float(7), n), (36, 7, n), (-8, 8.2, s), (8, 8.2, s)] {
            m.addDecor(.seatRow, x, z, level: 1, yaw: yaw, size: V2(2.4, 0.7), h: 0.9, solid: .bench)
            addSeatRow(m, x: x, z: z, yaw: yaw, level: 1, n: 4)
        }
        // queue stanchions: check-in lines + the TSA maze
        for st in m.stores where st.kind == .checkIn && st.level == 1 {
            let c = st.rect.center
            let zq = st.facing.y > 0 ? st.rect.maxZ - 1.9 : st.rect.minZ + 1.9
            m.addDecor(.stanchions, c.x, zq, level: 1, size: V2(st.rect.w - 6, 2.6), h: 0, solid: nil)
        }
        m.addDecor(.stanchions, 0, -11.5, level: 1, size: V2(16, 4), h: 0, solid: nil)

        // food court tables (+ seats) under the shop-row sign; second row spills into the walkway
        for z: Float in [-24.5, -29.2] {
            for x in stride(from: Float(15), through: 57, by: 6) {
                m.addDecor(.foodTable, x, z, level: 1, size: V2(1.2, 1.2), h: 0.75, solid: .table, round: true)
                let tagIdx = m.decor.count - 1
                for (dx, dz) in [(Float(0.95), Float(0)), (-0.95, 0), (0, 0.95), (0, -0.95)] {
                    m.seats.append(Spot(pos: V3(x + dx, Mall.floorY[1], z + dz), yaw: yawOf(V2(-dx, -dz)), level: 1, tag: tagIdx))
                }
            }
        }
        // gate seating: a few seat spots per row (matches the gateSeats fixtures)
        for i in 0..<gateCount {
            let gx = gateCenterX(i)
            for side: Float in [-1, 1] {
                for (rowIdx, z) in [Float(-46), Float(-48.4)].enumerated() {
                    let cx = gx + side * 4.4
                    let offs: [Float] = rowIdx == 0 ? [-1.8, 0, 1.8] : [-1.2, 1.2]
                    for o in offs { m.seats.append(Spot(pos: V3(cx + o, Mall.floorY[1], z), yaw: 0, level: 1, tag: -1)) }
                }
            }
        }
    }

    private static func addSeatRow(_ m: Mall, x: Float, z: Float, yaw: Float, level: Int, n: Int) {
        let r = right2(yaw)
        let tag = m.decor.count - 1
        for i in 0..<n {
            let o = (Float(i) - Float(n - 1) / 2) * 0.58
            let p = V2(x, z) + r * o
            m.seats.append(Spot(pos: V3(p.x, Mall.floorY[level], p.y), yaw: yaw, level: level, tag: tag))
        }
    }

    // MARK: spawns, panels, spots

    private static func buildSpots(_ m: Mall, security sec: Int) {
        let s = m.stores[sec]
        let g = [V2(-3, 4), V2(0, 4), V2(3, 4), V2(0, 7)].map { s.world(u: $0.x, v: $0.y) }
        m.guardSpawns = g.map { Spot(pos: V3($0.x, 0, $0.y), yaw: 0, level: 0) }
        let east: Float = -.pi / 2
        m.vehicleSpawns = [
            (.cart, Spot(pos: V3(-46, 6, -34), yaw: east, level: 1)),
            (.cart, Spot(pos: V3(46, 6, -34), yaw: .pi / 2, level: 1)),
            (.scooter, Spot(pos: V3(-62, 0, -9), yaw: east, level: 0)),
            (.scooter, Spot(pos: V3(-58, 0, -9), yaw: east, level: 0)),
            (.scooter, Spot(pos: V3(24, 6, -38), yaw: east, level: 1)),
        ]
        m.panels = [Spot(pos: V3(-28, 0, -55.6), yaw: 0, level: 0),
                    Spot(pos: V3(-70.8, 6, -31), yaw: .pi / 2, level: 1),
                    Spot(pos: V3(70.8, 6, -31), yaw: -.pi / 2, level: 1)]
        m.escPanels = [Spot(pos: V3(-8.2, 0, -2.6), yaw: 0, level: 0, tag: 0),
                       Spot(pos: V3(8.2, 0, -2.6), yaw: 0, level: 0, tag: 2)]
        let bag = m.stores.firstIndex { $0.kind == .baggage } ?? 0
        for x: Float in [-30, 0, 30] {
            m.wallSpots.append(Spot(pos: V3(x, 0, -55.6), yaw: 0, level: 0, tag: bag))
        }
        m.infoDesk = Spot(pos: V3(0, 0, -6.8), yaw: 0, level: 0)
    }

    // MARK: store interiors (absolute coordinates; yaw = the way the fixture's front faces)

    private static func fx(_ x: Float, _ z: Float, _ sx: Float, _ sz: Float, _ h: Float, _ k: FixtureKind, yaw: Float = 0, variant: UInt8 = 0) -> Fixture {
        Fixture(rect: Rect(center: V2(x, z), size: V2(sx, sz)), height: h, kind: k, yaw: yaw, variant: variant)
    }

    private static func isMine(_ k: StoreKind) -> Bool {
        switch k {
        case .gate, .checkIn, .securityCheck, .baggage, .dutyFree, .newsstand, .cafe, .lounge: return true
        default: return false
        }
    }

    /// Check-in desks of one area: 4 desks along x, customers on the facade side.
    private static func deskXs(_ s: Store) -> [Float] {
        let cnt = s.rect.w > 30 ? 6 : 4
        let pitch = s.rect.w / Float(cnt)
        return (0..<cnt).map { s.rect.minX + pitch * (Float($0) + 0.5) }
    }
    private static func deskZ(_ s: Store, v: Float) -> Float { s.facing.y > 0 ? s.rect.maxZ - v : s.rect.minZ + v }

    static func fixtures(for s: Store) -> [Fixture]? {
        guard isMine(s.kind) else { return nil }
        let front = yawOf(s.facing)
        let into = yawOf(-s.facing)
        var out: [Fixture] = []
        switch s.kind {
        case .gate:
            let cx = s.rect.center.x
            let f0 = s.rect.maxZ                              // facade z (-41)
            for side: Float in [-1, 1] {
                out.append(fx(cx + side * 4.4, f0 - 5.0, 5.4, 1.0, 0.9, .gateSeats, yaw: 0, variant: s.variant))
                out.append(fx(cx + side * 4.4, f0 - 7.4, 5.4, 1.0, 0.9, .gateSeats, yaw: 0, variant: s.variant))
            }
            out.append(fx(cx, f0 - 14, 4.6, 1.0, 1.1, .gateDesk, yaw: .pi, variant: s.variant))
        case .checkIn:
            for x in deskXs(s) { out.append(fx(x, deskZ(s, v: 5.6), 2.6, 1.6, 1.0, .checkInDesk, yaw: front, variant: s.variant)) }
        case .securityCheck:
            for c: Float in [-6, 0, 6] {
                out.append(fx(c - 1.4, -16, 1.0, 4.0, 1.2, .bagScanner, yaw: .pi))
                out.append(fx(c + 1.4, -16.2, 1.0, 1.0, 2.3, .metalDetector, yaw: .pi))
            }
        case .baggage:
            for (i, x) in belts.enumerated() { out.append(fx(x, beltZ, 14, 4.6, 0.55, .baggageBelt, yaw: .pi, variant: UInt8(i + 1))) }
        case .lounge:
            let cx = s.rect.center.x
            for side: Float in [-1, 1] {
                let x = cx + side * 8.5
                out.append(fx(x, -23.8, 3.0, 1.0, 0.85, .loungeSofa, yaw: .pi))
                out.append(fx(x, -21.6, 1.4, 0.8, 0.5, .table))
                out.append(fx(x, -19.4, 3.0, 1.0, 0.85, .loungeSofa, yaw: 0))
            }
            out.append(fx(cx, -17.1, 9.0, 0.8, 1.05, .counter, yaw: 0))
        case .dutyFree:
            let cx = s.rect.center.x
            out.append(fx(cx - 5.5, -20.5, 0.6, 7.5, 2.2, .wallShelf, yaw: yawOf(V2(1, 0))))
            out.append(fx(cx + 5.5, -20.5, 0.6, 7.5, 2.2, .wallShelf, yaw: yawOf(V2(-1, 0))))
            for dx: Float in [-2.6, 2.6] { for z: Float in [-21.2, -18.2] { out.append(fx(cx + dx, z, 1.6, 1.0, 1.2, .perfumeStand, yaw: 0)) } }
            out.append(fx(cx + 1.5, -17.2, 3.0, 0.8, 1.05, .register, yaw: 0))
        case .newsstand:
            let cx = s.rect.center.x
            out.append(fx(cx - 5.5, -20.5, 0.6, 7.0, 1.9, .magazineRack, yaw: yawOf(V2(1, 0))))
            out.append(fx(cx + 5.5, -20.5, 0.6, 7.0, 1.9, .magazineRack, yaw: yawOf(V2(-1, 0))))
            out.append(fx(cx - 2.2, -21.5, 2.4, 0.9, 1.5, .magazineRack, yaw: .pi))
            out.append(fx(cx + 2.2, -21.5, 2.4, 0.9, 1.5, .magazineRack, yaw: .pi))
            out.append(fx(cx, -17.2, 3.0, 0.8, 1.05, .register, yaw: 0))
        case .cafe:
            let cx = s.rect.center.x
            out.append(fx(cx, -17.4, 8.0, 0.9, 1.05, .register, yaw: 0))
            for dx: Float in [-3.5, 3.5] {
                out.append(fx(cx + dx, -22.2, 1.2, 1.2, 0.75, .table))
                out.append(fx(cx + dx - 0.95, -22.2, 0.5, 0.5, 0.9, .chair, yaw: -.pi / 2))
                out.append(fx(cx + dx + 0.95, -22.2, 0.5, 0.5, 0.9, .chair, yaw: .pi / 2))
            }
        default: break
        }
        _ = into
        return out
    }

    static func browseSpots(for s: Store) -> [V2]? {
        guard isMine(s.kind) else { return nil }
        let cx = s.rect.center.x
        switch s.kind {
        case .gate:
            return [V2(cx, -43.6), V2(cx, -51.6), V2(cx - 8.2, -47.2), V2(cx + 8.2, -47.2)]
        case .checkIn:
            return deskXs(s).map { V2($0, deskZ(s, v: 3.4)) }
        case .securityCheck:
            var o: [V2] = []
            for x: Float in [-6, -3, 0, 3, 6] { for z: Float in [-11.5, -16, -20.5] { o.append(V2(x, z)) } }
            return o
        case .baggage:
            var o: [V2] = []
            for x in belts { for dx: Float in [-3, 3] { o.append(V2(x + dx, -34.8)); o.append(V2(x + dx, -43.2)) } }
            return o
        case .lounge: return [V2(cx - 3.5, -21.6), V2(cx + 3.5, -21.6), V2(cx - 3.5, -19), V2(cx + 3.5, -19)]
        case .dutyFree: return [V2(cx, -21.2), V2(cx, -18.2), V2(cx - 4.2, -22)]
        case .newsstand: return [V2(cx, -21.5), V2(cx, -24), V2(cx - 3.8, -19)]
        case .cafe: return [V2(cx, -21), V2(cx, -24.5)]
        default: return nil
        }
    }

    static func clerkSpot(for s: Store) -> Spot?? {
        guard isMine(s.kind) else { return nil }
        let cx = s.rect.center.x
        let y = Mall.floorY[s.level]
        switch s.kind {
        case .gate: return .some(Spot(pos: V3(cx + 3.6, y, -54.6), yaw: .pi, level: s.level, tag: s.index))
        case .checkIn:
            let xs = deskXs(s)
            return .some(Spot(pos: V3(xs[0], y, deskZ(s, v: 7.3)), yaw: yawOf(s.facing), level: s.level, tag: s.index))
        case .lounge: return .some(Spot(pos: V3(cx, y, -16.1), yaw: 0, level: s.level, tag: s.index))
        case .dutyFree, .newsstand: return .some(Spot(pos: V3(cx + (s.kind == .dutyFree ? 1.5 : 0), y, -16.1), yaw: 0, level: s.level, tag: s.index))
        case .cafe: return .some(Spot(pos: V3(cx, y, -16.1), yaw: 0, level: s.level, tag: s.index))
        default: return .some(nil)
        }
    }
}
