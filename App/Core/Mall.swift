import Foundation
import simd

// THE MALL: single source of truth for layout, collision, floors, escalators and the nav graph.
// Built once (`Mall.shared`), deterministic, identical on every phone. Sim, View, UI and Audio all read it.
// Levels are indexed 0 (L1, y=0), 1 (L2, y=6), 2 (L3, y=12). V2 = (x, z).

struct Rect: Equatable {
    var minX: Float, minZ: Float, maxX: Float, maxZ: Float
    init(_ x0: Float, _ z0: Float, _ x1: Float, _ z1: Float) {
        minX = min(x0, x1); maxX = max(x0, x1); minZ = min(z0, z1); maxZ = max(z0, z1)
    }
    init(center c: V2, size s: V2) { self.init(c.x - s.x / 2, c.y - s.y / 2, c.x + s.x / 2, c.y + s.y / 2) }
    var w: Float { maxX - minX }
    var d: Float { maxZ - minZ }
    var center: V2 { V2((minX + maxX) * 0.5, (minZ + maxZ) * 0.5) }
    func contains(_ p: V2, inset: Float = 0) -> Bool {
        p.x >= minX + inset && p.x <= maxX - inset && p.y >= minZ + inset && p.y <= maxZ - inset
    }
    func inflated(_ r: Float) -> Rect { Rect(minX - r, minZ - r, maxX + r, maxZ + r) }
    func intersects(_ o: Rect) -> Bool { minX < o.maxX && maxX > o.minX && minZ < o.maxZ && maxZ > o.minZ }
    func clamp(_ p: V2) -> V2 { V2(min(max(p.x, minX), maxX), min(max(p.y, minZ), maxZ)) }
}

enum SolidKind: UInt8 {
    case wall = 0, glass, railing, fixture, counter, fountain, kiosk, column, escalator, planter, bench, table, desk
    case vending, carousel, play, car, trash, cell, lamp
}

/// A collision obstacle on one level (vertical span y0...y1). `round` = collide as the circle inscribed in rect.
struct Solid {
    var rect: Rect
    var y0: Float
    var y1: Float
    var level: Int
    var kind: SolidKind
    var round: Bool = false
    var radius: Float { min(rect.w, rect.d) * 0.5 }
}

enum StoreKind: UInt8 {
    case clothing = 0, shoes, electronics, phone, games, toys, books, sports, beauty, jewelry, candy, gifts, music
    case pets, eyewear, furniture, foodCounter, foodCourt, cinema, arcade, anchor, security, restroom
    // supermarket departments (open floor, no walls)
    case produce, bakery, deli, butcher, dairy, frozen, grocery, checkout, pharmacy, liquor, customerService
    // airport
    case gate, checkIn, securityCheck, baggage, dutyFree, newsstand, cafe, lounge
}

struct Store {
    let index: Int
    let name: String
    let kind: StoreKind
    let level: Int
    let rect: Rect          // wall center lines (interior ≈ rect inset 0.15)
    let facing: V2          // unit outward normal of the facade (toward the concourse)
    let door: Rect          // the walk-through gap in the facade
    let doorOut: V2         // 1.6 m outside the door (concourse side). Food counters: the queue spot.
    let doorIn: V2          // 1.6 m inside. Food counters: where the cook stands.
    let accent: UInt32      // brand color 0xRRGGBB (sign, interior accents)
    let value: Int          // $ per stolen item
    let variant: UInt8      // theme variant for the props builder
    var y: Float { Mall.floorY[level] }
    /// Facade line: z (rows) or x (cinema/anchor).
    var facadeCenter: V2 {
        if abs(facing.y) > 0.5 { return V2(rect.center.x, facing.y > 0 ? rect.maxZ : rect.minZ) }
        return V2(facing.x > 0 ? rect.maxX : rect.minX, rect.center.y)
    }
    /// Store width along the facade and depth into the store.
    var width: Float { abs(facing.y) > 0.5 ? rect.w : rect.d }
    var depth: Float { abs(facing.y) > 0.5 ? rect.d : rect.w }
    /// Local store frame: u along the facade, v = meters into the store from the facade.
    func world(u: Float, v: Float) -> V2 {
        let dIn = -facing
        let wAx = V2(dIn.y, -dIn.x)
        return facadeCenter + wAx * u + dIn * v
    }
    func localRect(u: Float, v: Float, su: Float, sv: Float) -> Rect {
        let c = world(u: u, v: v)
        return abs(facing.y) > 0.5 ? Rect(center: c, size: V2(su, sv)) : Rect(center: c, size: V2(sv, su))
    }
    var isRetail: Bool {
        switch kind {
        case .foodCounter, .foodCourt, .cinema, .arcade, .security, .restroom, .checkout, .gate, .checkIn, .securityCheck, .baggage, .lounge, .customerService: return false
        default: return true
        }
    }
    /// Open-floor areas (supermarket departments, airport gates/halls) get no walls, facade or store ceiling.
    var walled: Bool {
        switch kind {
        case .produce, .bakery, .deli, .butcher, .dairy, .frozen, .grocery, .checkout, .gate, .checkIn, .securityCheck, .baggage: return false
        default: return true
        }
    }
}

/// One escalator LANE (each physical escalator has an up lane and a down lane). All run along x.
struct Escalator {
    let id: Int
    let lower: Int, upper: Int
    let bottom: V2, top: V2       // end centers (x, z); bottom is on `lower`, top on `upper`
    let width: Float              // walkable lane width
    let up: Bool                  // conveyor moves bottom → top
    let landing: Float            // flat part at each end
    var dirX: Float { top.x > bottom.x ? 1 : -1 }
    var axis: V2 { V2(dirX, 0) }
    var length: Float { abs(top.x - bottom.x) }
    var rect: Rect { Rect(min(bottom.x, top.x), bottom.y - width / 2, max(bottom.x, top.x), bottom.y + width / 2) }
    var y0: Float { Mall.floorY[lower] }
    var y1: Float { Mall.floorY[upper] }
    /// +1 if the steps move toward the top end, -1 toward the bottom end.
    var moveSign: Float { up ? 1 : -1 }
    /// Distance from the bottom end along the lane (0 at bottom, length at top).
    func along(_ p: V2) -> Float { (p.x - bottom.x) * dirX }
    func height(along t: Float) -> Float {
        let inc = max(length - 2 * landing, 0.1)
        return y0 + (y1 - y0) * clampf((t - landing) / inc, 0, 1)
    }
    func heightAt(_ p: V2) -> Float { height(along: along(p)) }
    func point(along t: Float) -> V3 { V3(bottom.x + dirX * t, height(along: t), bottom.y) }
}

struct Exit {
    let name: String
    let door: Rect          // the gap in the outer wall (automatic glass doors)
    let inside: V2
    let outside: V2         // walk here to leave the mall (despawn point)
    let facing: V2          // outward
}

struct Spot {
    var pos: V3
    var yaw: Float          // the way a person standing here faces
    var level: Int
    var tag: Int = -1       // store index / decor index / escalator id, depends on the list
}

enum DecorKind: UInt8 {
    case bench = 0, planter, tree, trash, kiosk, vending, atm, directory, infoDesk, carousel, playArea, fountain
    case column, foodTable, car, lamp, photoBooth
    // other maps
    case cartRow, pallet, sampleStand, flightBoard, luggageCart, seatRow, palm, stanchions, plane, jetBridge
}

struct Decor {
    var kind: DecorKind
    var pos: V3
    var yaw: Float
    var level: Int
    var size: V2            // footprint (along local x, local z before yaw); circles use size.x as diameter
    var label: String = ""
    var seed: UInt32 = 0
}

enum NavKind: UInt8 { case walk = 0, doorOut, doorIn, browse, escBottom, escTop, exitIn, exitOut, seat, queue, spot, clerk, aisle, lot }   // lot = outdoor parking lot (MallLot)
struct NavNode { let id: Int; let pos: V3; let level: Int; let kind: NavKind; let store: Int; let yaw: Float }
struct NavEdge { let to: Int; let cost: Float; let esc: Int }   // esc >= 0: ride that escalator lane

struct Ground { var y: Float; var level: Int; var esc: Int; var water: Bool }

final class Mall {
    private static var cache: [MapKind: Mall] = [:]
    private static let cacheLock = NSLock()
    /// The CURRENT map. GameSession calls Mall.use(start.map) before building the simulation/renderer.
    static var shared: Mall = Mall.map(.mall)
    static func map(_ k: MapKind) -> Mall {
        cacheLock.lock(); defer { cacheLock.unlock() }
        if let m = cache[k] { return m }
        let m = Mall(kind: k)
        cache[k] = m
        return m
    }
    static func use(_ k: MapKind) { shared = map(k) }
    let kind: MapKind
    static let floorY: [Float] = [0, 6, 12]
    static let storyHeight: Float = 6
    static let levelNames = ["L1", "L2", "L3"]
    static func levelOf(y: Float) -> Int { y < 3 ? 0 : (y < 9 ? 1 : 2) }

    // Map builders (MapSupermarket / MapAirport) set these; the defaults are the mall's.
    var site = Rect(-110, -62, 100, 62)
    var building = Rect(-64, -28, 76, 28)
    var fountainCenter = V2(0, 0)
    var fountainRadius: Float = 3.5                 // 0 = this map has no fountain
    var levelCount = 3

    var slabs: [[Rect]] = [[], [], []]
    var voids: [Rect] = []
    var stores: [Store] = []
    var escalators: [Escalator] = []
    var solids: [Solid] = []
    var decor: [Decor] = []
    var exits: [Exit] = []
    var guardSpawns: [Spot] = []
    var vehicleSpawns: [(kind: VehKind, spot: Spot)] = []
    var seats: [Spot] = []         // food court chairs + benches (yaw = facing while seated)
    var trashCans: [Spot] = []
    var panels: [Spot] = []        // electrical panels on walls (stand here, face yaw)
    var escPanels: [Spot] = []     // one per escalator PAIR, tag = up-lane id (down lane = tag + 1)
    var wallSpots: [Spot] = []     // graffiti spots on facades (stand here, face the wall); tag = store
    var kiosks: [Spot] = []        // in front of each kiosk; tag = decor index
    var vending: [Spot] = []       // in front of each vending machine; tag = decor index
    var fountainSpots: [Spot] = [] // around the fountain rim
    var infoDesk = Spot(pos: V3(0, 0, 9.0), yaw: 0, level: 0)
    var fixtures: [[Fixture]] = [] // per store (StoreLayout)
    var nav: [NavNode] = []
    var edges: [[NavEdge]] = []
    /// LOCKUP: bit i = exits[i] is locked (shutter down = solid). Set every tick / frame from the authoritative
    /// state (Simulation.tick on the host, GameSession from the snapshot on every phone).
    var lockedExits: UInt8 = 0

    // Spatial indexes
    private let bucketSize: Float = 4
    private var bucketW = 0, bucketH = 0
    private var buckets: [[[Int32]]] = []       // [level][cell] → solid indices
    private let occCell: Float = 0.5
    private var occW = 0, occH = 0
    private var occ: [[UInt8]] = []             // [level][cell] 1 = blocked for a 0.3 m body (nav)
    private var navByLevel: [[Int]] = [[], [], []]
    var openings: [[Rect]] = [[], [], []]   // exit gaps cut out of walls (per level)

    init(kind: MapKind) {
        self.kind = kind
        switch kind {
        case .mall:
            buildSlabs()
            buildStores()
            buildOpenings()
            buildStructure()
            buildEscalators()
            buildDecor()
            buildFoodCourt()
            buildParking()
            buildMallSpots()
        case .supermarket:
            MapSupermarket.build(self)
        case .airport:
            MapAirport.build(self)
        }
        // common pipeline for every map
        for s in MallCar.patrolCarSpots(self) { vehicleSpawns.append((kind: .patrolCar, spot: s)) }
        buildStoreWalls()
        buildFixtures()
        buildDecorSpots()
        buildSpatial()
        buildNav()
    }

    // MARK: - Queries

    /// Is there floor at `p` on `level`? (L1 = the whole site; L2/L3 = slabs, i.e. not over the atrium void.)
    func hasFloor(_ level: Int, _ p: V2) -> Bool {
        if level <= 0 { return site.contains(p) }
        for r in slabs[min(level, 2)] where r.contains(p) { return true }
        return false
    }

    /// Is `p` (on L2/L3) over the open atrium void?
    func overVoid(_ p: V2) -> Bool { voids.contains { $0.contains(p) } }

    /// Highest walkable surface at `p` that is at or below `y + tolerance` (floors, escalator lanes, fountain basin).
    func groundBelow(_ p: V2, y: Float, tolerance: Float = 0.3) -> Ground? {
        var best: Ground? = nil
        for lv in stride(from: 2, through: 0, by: -1) {
            let fy = Mall.floorY[lv]
            if fy <= y + tolerance && hasFloor(lv, p) {
                var g = Ground(y: fy, level: lv, esc: -1, water: false)
                if lv == 0 && fountainRadius > 0 && simd_length(p - fountainCenter) < fountainRadius - 0.25 { g.y = 0.15; g.water = true }
                best = g
                break
            }
        }
        for e in escalators where e.rect.contains(p) {
            let h = e.heightAt(p)
            if h <= y + tolerance, h > (best?.y ?? -1000) {
                best = Ground(y: h, level: h > (e.y0 + e.y1) * 0.5 ? e.upper : e.lower, esc: e.id, water: false)
            }
        }
        return best
    }

    /// Pushes a circle body (center `p`, vertical span y...y+height) out of the solids on `level`.
    /// Returns the total push (zero = no contact). `skipEscalator`: ignore escalator balustrades (riding one).
    @discardableResult
    func pushOut(_ p: inout V2, level: Int, y: Float, height: Float = Tune.bodyHeight,
                 radius: Float = Tune.bodyRadius, skipEscalator: Bool = false) -> V2 {
        let lv = max(0, min(2, level))
        var total = V2.zero
        for _ in 0..<3 {
            var hit = false
            let r = radius + 0.05
            let x0 = bucketIndexX(p.x - r - 1), x1 = bucketIndexX(p.x + r + 1)
            let z0 = bucketIndexZ(p.y - r - 1), z1 = bucketIndexZ(p.y + r + 1)
            if x0 > x1 || z0 > z1 { break }
            for bz in z0...z1 {
                for bx in x0...x1 {
                    for si in buckets[lv][bz * bucketW + bx] {
                        let s = solids[Int(si)]
                        if s.y1 <= y + 0.02 || s.y0 >= y + height { continue }
                        if skipEscalator && s.kind == .escalator { continue }
                        let push: V2
                        if s.round {
                            let c = s.rect.center
                            let d = p - c
                            let dist = simd_length(d)
                            let minD = s.radius + radius
                            if dist >= minD { continue }
                            push = dist > 1e-4 ? d / dist * (minD - dist) : V2(minD, 0)
                        } else {
                            let q = s.rect.clamp(p)
                            let d = p - q
                            let dist = simd_length(d)
                            if dist >= radius { continue }
                            if dist > 1e-4 {
                                push = d / dist * (radius - dist)
                            } else {
                                // center inside the box: leave by the shallowest side
                                let l = p.x - s.rect.minX, rr = s.rect.maxX - p.x
                                let t = p.y - s.rect.minZ, b = s.rect.maxZ - p.y
                                let m = min(l, rr, t, b)
                                if m == l { push = V2(-(l + radius), 0) }
                                else if m == rr { push = V2(rr + radius, 0) }
                                else if m == t { push = V2(0, -(t + radius)) }
                                else { push = V2(0, b + radius) }
                            }
                        }
                        p += push
                        total += push
                        hit = true
                    }
                }
            }
            // locked exits are solid (level 0 doors only)
            if lv == 0 && lockedExits != 0 && y < 3 {
                for (i, x) in exits.enumerated() where i < 8 && lockedExits & (1 << UInt8(i)) != 0 {
                    let q = x.door.clamp(p)
                    let d = p - q
                    let dist = simd_length(d)
                    if dist >= radius { continue }
                    let n = dist > 1e-4 ? d / dist : x.facing * -1
                    let push = n * (radius - dist + (dist > 1e-4 ? 0 : 0.01))
                    p += push
                    total += push
                    hit = true
                }
            }
            if !hit { break }
        }
        return total
    }

    /// True when a 0.3 m body can walk straight from a to b on `level` (uses the nav occupancy grid).
    /// `skipA`/`skipB`: meters at each end that may be blocked (seats, spots and doors sit inside padded obstacles).
    func segmentClear(_ level: Int, _ a: V2, _ b: V2, skipA: Float = 0, skipB: Float = 0) -> Bool {
        let d = b - a
        let len = simd_length(d)
        let n = max(1, Int(len / 0.2))
        for i in 0...n {
            let t = Float(i) / Float(n)
            if t * len < skipA || (1 - t) * len < skipB { continue }
            if occBlocked(level, a + d * t) { return false }
        }
        return true
    }

    /// Nav occupancy: true if a 0.3 m body can't stand at p on level.
    func occBlocked(_ level: Int, _ p: V2) -> Bool {
        let cx = Int(floor((p.x - site.minX) / occCell)), cz = Int(floor((p.y - site.minZ) / occCell))
        if cx < 0 || cz < 0 || cx >= occW || cz >= occH { return true }
        return occ[max(0, min(2, level))][cz * occW + cx] != 0
    }

    /// Nearest nav node on `level` to p (optionally only nodes that can see p).
    func nearestNav(_ p: V2, level: Int, mustSee: Bool = false) -> Int? {
        var best = -1
        var bestD: Float = .greatestFiniteMagnitude
        for i in navByLevel[max(0, min(2, level))] {
            let n = nav[i]
            let d = simd_length_squared(xz(n.pos) - p)
            if d < bestD {
                if mustSee && !segmentClear(level, xz(n.pos), p) { continue }
                bestD = d; best = i
            }
        }
        return best >= 0 ? best : nil
    }

    func storeAt(_ p: V2, level: Int) -> Int? {
        for s in stores where s.level == level && s.kind != .foodCounter && s.rect.contains(p) { return s.index }
        return nil
    }

    /// Escalator lane whose rect contains p, if any.
    func escalatorAt(_ p: V2) -> Int? { escalators.first { $0.rect.contains(p) }?.id }

    // MARK: - Build: floors

    private func buildSlabs() {
        slabs[0] = [site]
        let upper = [Rect(-64, -28, 76, -4), Rect(-64, 4, 76, 28), Rect(-64, -4, -44, 4), Rect(44, -4, 76, 4),
                     Rect(-30, -4, -24, 4), Rect(24, -4, 30, 4)]
        slabs[1] = upper
        slabs[2] = upper
        voids = [Rect(-44, -4, -30, 4), Rect(-24, -4, 24, 4), Rect(30, -4, 44, 4)]
    }

    // MARK: - Build: stores

    struct SD { let name: String; let kind: StoreKind; let accent: UInt32; let value: Int; var variant: UInt8 = 0; var door: Float? = nil }

    func valueOf(_ k: StoreKind) -> Int {
        switch k {
        case .electronics: return 400
        case .phone: return 300
        case .jewelry: return 500
        case .shoes: return 120
        case .clothing: return 60
        case .beauty: return 45
        case .games: return 70
        case .toys: return 35
        case .books: return 20
        case .sports: return 80
        case .gifts: return 30
        case .music: return 150
        case .pets: return 25
        case .eyewear: return 150
        case .candy: return 8
        case .furniture: return 900
        case .anchor: return 120
        case .foodCounter, .foodCourt: return 9
        case .cinema: return 15
        case .arcade: return 5
        case .security, .restroom: return 0
        case .produce, .bakery, .deli, .butcher, .dairy, .frozen, .grocery: return 25
        case .checkout, .customerService, .gate, .checkIn, .securityCheck, .baggage, .lounge: return 0
        case .pharmacy: return 60
        case .liquor: return 45
        case .dutyFree: return 140
        case .newsstand, .cafe: return 12
        }
    }

    private func sd(_ n: String, _ k: StoreKind, _ c: UInt32, v: UInt8 = 0, door: Float? = nil) -> SD {
        SD(name: n, kind: k, accent: c, value: valueOf(k), variant: v, door: door)
    }

    func addStore(_ d: SD, level: Int, rect: Rect, facing: V2) {
        let width = abs(facing.y) > 0.5 ? rect.w : rect.d
        let dw: Float
        if d.kind == .foodCourt { dw = width } else { dw = d.door ?? min(width - 3, 8) }
        let fc: V2 = abs(facing.y) > 0.5 ? V2(rect.center.x, facing.y > 0 ? rect.maxZ : rect.minZ)
                                         : V2(facing.x > 0 ? rect.maxX : rect.minX, rect.center.y)
        let door = abs(facing.y) > 0.5 ? Rect(fc.x - dw / 2, fc.y - 0.2, fc.x + dw / 2, fc.y + 0.2)
                                       : Rect(fc.x - 0.2, fc.y - dw / 2, fc.x + 0.2, fc.y + dw / 2)
        var out = fc + facing * 1.6
        var inn = fc - facing * 1.6
        if d.kind == .foodCounter { out = fc + facing * 1.2; inn = fc - facing * 2.4 }
        stores.append(Store(index: stores.count, name: d.name, kind: d.kind, level: level, rect: rect, facing: facing,
                            door: door, doorOut: out, doorIn: inn, accent: d.accent, value: d.value, variant: d.variant))
    }

    /// Convenience for map builders. Returns the store index.
    @discardableResult
    func addStore(_ name: String, _ kind: StoreKind, level: Int, rect: Rect, facing: V2, accent: UInt32,
                  door: Float? = nil, variant: UInt8 = 0, value: Int? = nil) -> Int {
        addStore(SD(name: name, kind: kind, accent: accent, value: value ?? valueOf(kind), variant: variant, door: door),
                 level: level, rect: rect, facing: facing)
        return stores.count - 1
    }

    private func buildStores() {
        let slots: [(Float, Float)] = [(-52, -40), (-40, -28), (-28, -16), (-16, -4), (4, 16), (16, 28), (28, 40), (40, 52)]
        func row(_ level: Int, north: Bool, _ defs: [SD?]) {
            for (i, d) in defs.enumerated() {
                guard let d = d else { continue }
                let (x0, x1) = slots[i]
                let r = north ? Rect(x0, -28, x1, -10) : Rect(x0, 10, x1, 28)
                addStore(d, level: level, rect: r, facing: north ? V2(0, 1) : V2(0, -1))
            }
        }
        // L1
        row(0, north: true, [sd("FOOT LOCKDOWN", .shoes, 0xE2382F), sd("PEAR STORE", .electronics, 0xE8E8EE),
                             sd("FOREVER 41", .clothing, 0xF2C230), sd("SEPHORUH", .beauty, 0x111111),
                             sd("GAMESTONK", .games, 0xD7262E), sd("SPENDER'S", .gifts, 0x3BB54A),
                             sd("CHUMPS SPORTS", .sports, 0x1F5FBF), sd("CLARENCE'S", .jewelry, 0xC23B9A)])
        row(0, north: false, [sd("BEST BYE", .electronics, 0x1C4FD8), sd("BUILD-A-BADGER", .toys, 0xF08A24),
                              sd("AMERICAN SEAGULL", .clothing, 0x2C3E66), sd("BATH & BODY WORKED", .beauty, 0x5AA9E6),
                              sd("PANDORA'S BOX", .jewelry, 0xD9A6B3), sd("SKETCHY'S", .shoes, 0x101820),
                              sd("BRICKSTONE", .gifts, 0x8A6A4A, v: 1), sd("T-WOBBLE", .phone, 0xE20074)])
        addStore(sd("SUNGLASS SHED", .eyewear, 0xF26B1D), level: 0, rect: Rect(-64, -28, -52, -10), facing: V2(0, 1))
        addStore(sd("SECURITY", .security, 0x1D2A44, door: 3), level: 0, rect: Rect(-64, 10, -52, 28), facing: V2(0, -1))
        // L2
        row(1, north: true, [sd("LUKEWARM TOPIC", .clothing, 0x7A1FA2, v: 1), sd("BARNES & NOBODY", .books, 0x2E5E3A),
                             sd("UNDER ARMPIT", .sports, 0x222222), sd("BANANA PUBLIC", .clothing, 0xF5E6A8),
                             sd("ZOOMIEZ", .clothing, 0x2AA6A0, v: 2), sd("F.Y.I.", .music, 0xE5352B),
                             sd("PET SMORT", .pets, 0x0E5FB4), sd("LIDZ", .clothing, 0x0D1B2A, v: 3)])
        row(1, north: false, [sd("TEAVANNAH", .gifts, 0x7DA35A, v: 2), sd("GUITAR CORNER", .music, 0xB5121B, v: 1),
                              nil, nil, nil, nil,
                              sd("CROCKS", .shoes, 0x58B947), sd("MUSH", .beauty, 0x1A1A1A)])
        addStore(sd("RESTROOMS", .restroom, 0x5A6B7C, door: 3), level: 1, rect: Rect(-4, -28, 4, -10), facing: V2(0, 1))
        addStore(sd("OLD NAVAL", .clothing, 0x1B3A6B, v: 4), level: 1, rect: Rect(-64, -28, -52, -10), facing: V2(0, 1))
        addStore(sd("BURLAP COAT", .clothing, 0xA0522D, v: 5), level: 1, rect: Rect(-64, 10, -52, 28), facing: V2(0, -1))
        addStore(sd("FOOD COURT", .foodCourt, 0xF2A33A), level: 1, rect: Rect(-28, 10, 28, 28), facing: V2(0, -1))
        let foods: [(String, UInt32)] = [("PANDA EXCESS", 0xD7262E), ("SBARROW", 0x1E7A3C), ("ORANGE JULIAN", 0xF57F17),
                                         ("UNCLE DAN'S PRETZELS", 0x1F4E9C), ("CINNAMONSTER", 0x6D3B1F),
                                         ("DOG ON A STICK", 0xF2D021), ("SAMURAI SAL'S", 0xB71C1C), ("TACO BELLE", 0x6A1B9A)]
        for (i, f) in foods.enumerated() {
            let x0 = Float(-24 + 6 * i)
            addStore(SD(name: f.0, kind: .foodCounter, accent: f.1, value: 9, variant: UInt8(i), door: 5),
                     level: 1, rect: Rect(x0, 23, x0 + 6, 28), facing: V2(0, -1))
        }
        // L3
        row(2, north: true, [sd("MATTRESS FIRMLY", .furniture, 0xC8102E), sd("MATTRESS FIRMLY", .furniture, 0xC8102E, v: 1),
                             nil, nil,
                             sd("TOYS 'R' WE", .toys, 0x0072CE), sd("EB GAMBLES", .games, 0x4B2E83),
                             sd("SCENTS OF DREAD", .beauty, 0x2B2B2B, v: 1), sd("iFIX-ISH", .phone, 0x00A3E0)])
        addStore(sd("ROUND 2 ARCADE", .arcade, 0xFF2D95, door: 14), level: 2, rect: Rect(-28, -28, -4, -10), facing: V2(0, 1))
        addStore(sd("SUGAR CRASH", .candy, 0xFF69B4, door: 5), level: 2, rect: Rect(-4, -28, 4, -10), facing: V2(0, 1))
        row(2, north: false, [sd("SPORTS AUTHORITARIAN", .sports, 0x2B4C7E, v: 1), sd("ABERCRUMBY", .clothing, 0x3A2E2A, v: 6),
                              sd("HALLMARKED", .gifts, 0x5B2C83, v: 3), sd("UNIQLOW", .clothing, 0xE60012, v: 7),
                              sd("RADIO SHACKLE", .electronics, 0xC8102E, v: 1), sd("BRICKS 4 LIFE", .toys, 0xFFCF00, v: 1),
                              sd("SHIATSU-NAMI", .gifts, 0x4A7C8C, v: 1), sd("SAMSANG", .electronics, 0x1428A0, v: 2)])
        addStore(sd("KAY'S PAWN", .jewelry, 0x8C6D1F, v: 1, door: 5), level: 2, rect: Rect(-4, 10, 4, 28), facing: V2(0, -1))
        addStore(sd("MEGAPLEX 12", .cinema, 0xE50914, door: 12), level: 2, rect: Rect(-64, -28, -52, 28), facing: V2(1, 0))
        // East anchor on all floors (variant = floor theme: 0 cosmetics+shoes, 1 clothing, 2 home+beds)
        for lv in 0..<3 {
            addStore(sd("MAYBE'S", .anchor, 0xCC0000, v: UInt8(lv), door: 16), level: lv, rect: Rect(52, -28, 76, 28), facing: V2(-1, 0))
        }
    }

    // MARK: - Build: walls, railings, columns

    private func buildOpenings() {
        openings[0] = [Rect(-64.5, -5, -63.5, 5), Rect(-3, -28.5, 3, -27.5), Rect(-3, 27.5, 3, 28.5), Rect(75.5, -3, 76.5, 3)]
        exits = [
            Exit(name: "WEST ENTRANCE", door: Rect(-64.3, -5, -63.7, 5), inside: V2(-60, 0), outside: V2(-74, 0), facing: V2(-1, 0)),
            Exit(name: "NORTH ENTRANCE", door: Rect(-3, -28.3, 3, -27.7), inside: V2(0, -24), outside: V2(0, -38), facing: V2(0, -1)),
            Exit(name: "SOUTH ENTRANCE", door: Rect(-3, 27.7, 3, 28.3), inside: V2(0, 24), outside: V2(0, 38), facing: V2(0, 1)),
            Exit(name: "MAYBE'S EXIT", door: Rect(75.7, -3, 76.3, 3), inside: V2(72, 0), outside: V2(86, 0), facing: V2(1, 0)),
        ]
    }

    func addSolid(_ r: Rect, level: Int, h: Float, kind: SolidKind, round: Bool = false, base: Float = 0) {
        let y = Mall.floorY[level] + base
        solids.append(Solid(rect: r, y0: y, y1: y + h, level: level, kind: kind, round: round))
    }

    /// Axis-aligned wall from a to b (a.x == b.x or a.y == b.y), cut by exit openings and `gaps`.
    func addWall(level: Int, _ a: V2, _ b: V2, kind: SolidKind, thick: Float = 0.3, h: Float = Mall.storyHeight,
                         gaps: [(Float, Float)] = []) {
        let alongX = abs(a.y - b.y) < 0.01
        var lo = alongX ? min(a.x, b.x) : min(a.y, b.y)
        let hi = alongX ? max(a.x, b.x) : max(a.y, b.y)
        let c = alongX ? a.y : a.x
        var cuts = gaps
        for o in openings[level] {
            if alongX, o.minZ <= c, o.maxZ >= c { cuts.append((o.minX, o.maxX)) }
            if !alongX, o.minX <= c, o.maxX >= c { cuts.append((o.minZ, o.maxZ)) }
        }
        cuts.sort { $0.0 < $1.0 }
        func piece(_ s: Float, _ e: Float) {
            guard e - s > 0.05 else { return }
            let r = alongX ? Rect(s, c - thick / 2, e, c + thick / 2) : Rect(c - thick / 2, s, c + thick / 2, e)
            addSolid(r, level: level, h: h, kind: kind)
        }
        for g in cuts where g.1 > lo && g.0 < hi {
            piece(lo, max(lo, g.0))
            lo = max(lo, g.1)
        }
        piece(lo, hi)
    }

    private func buildStructure() {
        for lv in 0..<3 {
            // Outer walls (glass curtain wall in the middle of the west end)
            addWall(level: lv, V2(-64, -28), V2(-64, -10), kind: .wall)
            addWall(level: lv, V2(-64, -10), V2(-64, 10), kind: .glass)
            addWall(level: lv, V2(-64, 10), V2(-64, 28), kind: .wall)
            addWall(level: lv, V2(76, -28), V2(76, 28), kind: .wall)
            addWall(level: lv, V2(-64, -28), V2(76, -28), kind: .wall)
            addWall(level: lv, V2(-64, 28), V2(76, 28), kind: .wall)
        }
        // (store walls: buildStoreWalls, shared by every map)
        // Columns through all floors
        for x: Float in [-41, -20, 20, 41] {
            for z: Float in [-4.6, 4.6] {
                for lv in 0..<3 { addSolid(Rect(center: V2(x, z), size: V2(0.8, 0.8)), level: lv, h: Mall.storyHeight, kind: .column) }
                decor.append(Decor(kind: .column, pos: V3(x, 0, z), yaw: 0, level: 0, size: V2(0.8, 0.8)))
            }
        }
    }

    /// Walls around every walled store (side + back walls, facade with the door gap). Open areas get none.
    private func buildStoreWalls() {
        for s in stores where s.walled {
            let r = s.rect
            let lv = s.level
            if s.kind == .foodCounter {
                addWall(level: lv, V2(r.minX, r.minZ), V2(r.minX, r.maxZ), kind: .wall, thick: 0.2)
                addWall(level: lv, V2(r.maxX, r.minZ), V2(r.maxX, r.maxZ), kind: .wall, thick: 0.2)
                addSolid(Rect(r.minX + 0.1, r.minZ - 0.4, r.maxX - 0.1, r.minZ + 0.2), level: lv, h: 1.05, kind: .counter)
                continue
            }
            let front: SolidKind = (s.kind == .security || s.kind == .restroom) ? .wall : .glass
            if abs(s.facing.y) > 0.5 {
                let fz = s.facing.y > 0 ? r.maxZ : r.minZ
                let bz = s.facing.y > 0 ? r.minZ : r.maxZ
                addWall(level: lv, V2(r.minX, r.minZ), V2(r.minX, r.maxZ), kind: .wall)
                addWall(level: lv, V2(r.maxX, r.minZ), V2(r.maxX, r.maxZ), kind: .wall)
                addWall(level: lv, V2(r.minX, bz), V2(r.maxX, bz), kind: .wall)
                if s.kind != .foodCourt {
                    addWall(level: lv, V2(r.minX, fz), V2(r.maxX, fz), kind: front, gaps: [(s.door.minX, s.door.maxX)])
                }
            } else {
                let fx = s.facing.x > 0 ? r.maxX : r.minX
                let bx = s.facing.x > 0 ? r.minX : r.maxX
                addWall(level: lv, V2(r.minX, r.minZ), V2(r.maxX, r.minZ), kind: .wall)
                addWall(level: lv, V2(r.minX, r.maxZ), V2(r.maxX, r.maxZ), kind: .wall)
                addWall(level: lv, V2(bx, r.minZ), V2(bx, r.maxZ), kind: .wall)
                addWall(level: lv, V2(fx, r.minZ), V2(fx, r.maxZ), kind: front, gaps: [(s.door.minZ, s.door.maxZ)])
            }
        }
    }

    // MARK: - Build: escalators (+ railings, which need the escalator gaps)

    private func buildEscalators() {
        let w: Float = 1.2
        let landing: Float = 1.6
        // pairs: (lower, upper, bottomX, topX)
        let pairs: [(Int, Int, Float, Float)] = [(0, 1, -9.6, -24), (1, 2, -30, -44.4), (0, 1, 9.6, 24), (1, 2, 30, 44.4)]
        for p in pairs {
            let upId = escalators.count
            escalators.append(Escalator(id: upId, lower: p.0, upper: p.1, bottom: V2(p.2, -0.8), top: V2(p.3, -0.8),
                                        width: w, up: true, landing: landing))
            escalators.append(Escalator(id: upId + 1, lower: p.0, upper: p.1, bottom: V2(p.2, 0.8), top: V2(p.3, 0.8),
                                        width: w, up: false, landing: landing))
            let x0 = min(p.2, p.3), x1 = max(p.2, p.3)
            let rise = Mall.floorY[p.1] - Mall.floorY[p.0] + 1.1
            for lv in [p.0, p.1] {
                for (z0, z1) in [(Float(-1.6), Float(-1.4)), (Float(-0.2), Float(0.2)), (Float(1.4), Float(1.6))] {
                    addSolid(Rect(x0, z0, x1, z1), level: lv, h: rise, kind: .escalator, base: Mall.floorY[p.0] - Mall.floorY[lv])
                }
            }
            // Body under the incline on the lower floor (the first 0.8 m of the bottom landing stays free to step on).
            let dir: Float = p.3 > p.2 ? 1 : -1
            let fx0 = p.2 + dir * 0.8
            addSolid(Rect(min(fx0, p.3), -1.6, max(fx0, p.3), 1.6), level: p.0, h: Mall.storyHeight, kind: .escalator)
        }
        // Railings around the voids on L2 + L3, with gaps where escalators land.
        for lv in 1...2 {
            let y = Mall.floorY[lv]
            for v in voids {
                for z in [v.minZ, v.maxZ] {
                    addWall(level: lv, V2(v.minX, z), V2(v.maxX, z), kind: .railing, thick: 0.2, h: 1.1)
                }
                for x in [v.minX, v.maxX] {
                    var gaps: [(Float, Float)] = []
                    for e in escalators {
                        let endX: Float? = (e.lower == lv && abs(e.bottom.x - x) < 0.8) ? e.bottom.x
                                         : ((e.upper == lv && abs(e.top.x - x) < 0.8) ? e.top.x : nil)
                        if endX != nil { gaps.append((-1.6, 1.6)) }
                    }
                    addWall(level: lv, V2(x, v.minZ), V2(x, v.maxZ), kind: .railing, thick: 0.2, h: 1.1, gaps: gaps)
                }
            }
            _ = y
        }
    }

    // MARK: - Build: decor (props with collision)

    func addDecor(_ k: DecorKind, _ x: Float, _ z: Float, level: Int, yaw: Float = 0, size: V2, h: Float,
                          solid: SolidKind?, round: Bool = false, label: String = "") {
        let seed = hash32(UInt32(decor.count) &* 7919 &+ 17)
        decor.append(Decor(kind: k, pos: V3(x, Mall.floorY[level], z), yaw: yaw, level: level, size: size, label: label, seed: seed))
        if let sk = solid {
            let rotated = abs(sin(yaw)) > 0.7
            let s = rotated ? V2(size.y, size.x) : size
            addSolid(Rect(center: V2(x, z), size: s), level: level, h: h, kind: sk, round: round)
        }
    }

    private func buildDecor() {
        let north: Float = 0, south: Float = .pi
        // L1 centerpieces
        addDecor(.fountain, 0, 0, level: 0, size: V2(7, 7), h: 0.65, solid: .fountain, round: true)
        addDecor(.carousel, -37, 0, level: 0, size: V2(7.8, 7.8), h: 5.5, solid: .carousel, round: true)
        addDecor(.playArea, 37, 0, level: 0, size: V2(7, 6), h: 0.9, solid: .play)
        addDecor(.infoDesk, 0, 7.2, level: 0, size: V2(2.6, 2.6), h: 1.1, solid: .desk, round: true, label: "INFO")
        addDecor(.kiosk, -30, -6.8, level: 0, size: V2(3.2, 1.8), h: 2.4, solid: .kiosk, label: "CASE CLOSED")
        addDecor(.kiosk, -14, 6.8, level: 0, size: V2(3.2, 1.8), h: 2.4, solid: .kiosk, label: "DEAD SEA-ISH")
        addDecor(.kiosk, 14, -6.8, level: 0, size: V2(3.2, 1.8), h: 2.4, solid: .kiosk, label: "HELI-COPTERZ")
        addDecor(.kiosk, 30, 6.8, level: 0, size: V2(3.2, 1.8), h: 2.4, solid: .kiosk, label: "CALENDARS 4 U")
        // benches stand in front of the walls between store doors (never in front of a door)
        for x: Float in [-40, -16, 16, 40] {
            addDecor(.bench, x, -8.2, level: 0, yaw: south, size: V2(2.2, 0.7), h: 0.5, solid: .bench)
            addDecor(.bench, x, 8.2, level: 0, yaw: north, size: V2(2.2, 0.7), h: 0.5, solid: .bench)
        }
        for (x, z) in [(Float(-48), Float(-4.5)), (-48, 4.5), (48, -4.5), (48, 4.5)] {
            addDecor(.tree, x, z, level: 0, size: V2(2.0, 2.0), h: 0.8, solid: .planter, round: true)
        }
        for (x, z) in [(Float(-20), Float(-5.6)), (20, 5.6), (-41, 5.6), (41, -5.6), (-20, 5.6), (20, -5.6)] {
            addDecor(.trash, x, z, level: 0, size: V2(0.7, 0.7), h: 1.0, solid: .trash, round: true)
        }
        addDecor(.vending, -63.3, -8.2, level: 0, yaw: -.pi / 2, size: V2(1.0, 0.8), h: 2.0, solid: .vending, label: "SODA")
        addDecor(.vending, -63.3, 8.2, level: 0, yaw: -.pi / 2, size: V2(1.0, 0.8), h: 2.0, solid: .vending, label: "SNACKS")
        addDecor(.directory, -50, 0, level: 0, size: V2(1.2, 0.4), h: 2.2, solid: .kiosk, label: "DIRECTORY")
        // Upper walkways: benches facing the void, trash cans, planters between doors
        for lv in 1...2 {
            for x: Float in [-34, -10, 10, 34] {
                addDecor(.bench, x, -5.3, level: lv, yaw: south, size: V2(2.2, 0.7), h: 0.5, solid: .bench)
                addDecor(.bench, x, 5.3, level: lv, yaw: north, size: V2(2.2, 0.7), h: 0.5, solid: .bench)
                addDecor(.trash, x + 1.7, -5.3, level: lv, size: V2(0.7, 0.7), h: 1.0, solid: .trash, round: true)
                addDecor(.trash, x + 1.7, 5.3, level: lv, size: V2(0.7, 0.7), h: 1.0, solid: .trash, round: true)
            }
            for x: Float in [-39, -15, 15, 39] {
                for z: Float in [-9.1, 9.1] where !doorNear(level: lv, x: x, z: z) && !(lv == 1 && z > 0 && abs(x) < 28) {
                    addDecor(.planter, x, z, level: lv, size: V2(1.2, 1.2), h: 0.9, solid: .planter, round: true)
                }
            }
        }
        addDecor(.tree, -58, -6, level: 1, size: V2(2.0, 2.0), h: 0.8, solid: .planter, round: true)
        addDecor(.tree, -58, 6, level: 1, size: V2(2.0, 2.0), h: 0.8, solid: .planter, round: true)
        addDecor(.directory, -48, 0, level: 1, size: V2(1.2, 0.4), h: 2.2, solid: .kiosk, label: "DIRECTORY")
        addDecor(.directory, 47, -1.5, level: 2, size: V2(1.2, 0.4), h: 2.2, solid: .kiosk, label: "DIRECTORY")
        addDecor(.photoBooth, -48, -8.2, level: 2, size: V2(1.6, 1.2), h: 2.2, solid: .kiosk, label: "PHOTO")
        addDecor(.vending, -46.5, 9.3, level: 2, size: V2(1.0, 0.8), h: 2.0, solid: .vending, label: "SODA")
    }

    private func doorNear(level: Int, x: Float, z: Float) -> Bool {
        stores.contains { $0.level == level && $0.door.inflated(1.2).contains(V2(x, z)) || ($0.level == level && $0.door.minX - 1 < x && $0.door.maxX + 1 > x && abs($0.door.center.y - z) < 2) }
    }

    private func buildFoodCourt() {
        let lv = 1
        for z: Float in [13, 16.2, 19.4] {
            for x: Float in stride(from: -24, through: 24, by: 6) {
                addDecor(.foodTable, x, z, level: lv, size: V2(1.2, 1.2), h: 0.75, solid: .table, round: true)
                for (dx, dz) in [(Float(0.95), Float(0)), (-0.95, 0), (0, 0.95), (0, -0.95)] {
                    let p = V3(x + dx, Mall.floorY[lv], z + dz)
                    seats.append(Spot(pos: p, yaw: yawOf(V2(-dx, -dz)), level: lv, tag: decor.count - 1))
                }
            }
        }
        for (x, z) in [(Float(-27), Float(11.5)), (27, 11.5), (-27, 21.4), (27, 21.4)] {
            addDecor(.trash, x, z, level: lv, size: V2(0.7, 0.7), h: 1.0, solid: .trash, round: true)
        }
    }

    private func buildParking() {
        var k: UInt32 = 1
        func car(_ x: Float, _ z: Float, yaw: Float) {
            k &+= 1
            if hash32(k &* 2654435761) % 10 < 3 { return }   // 30% empty spaces
            addDecor(.car, x, z, level: 0, yaw: yaw, size: V2(2.0, 4.6), h: 1.5, solid: .car)
        }
        for x: Float in [-80, -88] {
            for z in stride(from: Float(-40), through: 40, by: 3.0) where abs(z) > 5 { car(x, z, yaw: .pi / 2) }
        }
        for x in stride(from: Float(-56), through: 68, by: 3.0) where abs(x) > 5 {
            car(x, -42, yaw: 0)
            car(x, 42, yaw: 0)
        }
        for (x, z) in [(Float(-84), Float(-30)), (-84, -15), (-84, 15), (-84, 30), (-30, -45), (30, -45), (-30, 45), (30, 45)] {
            addDecor(.lamp, x, z, level: 0, size: V2(0.4, 0.4), h: 8, solid: .lamp, round: true)
        }
    }

    private func buildFixtures() {
        fixtures = stores.map { StoreLayout.fixtures(for: $0) }
        for (i, list) in fixtures.enumerated() {
            let s = stores[i]
            for f in list where f.height > 0.2 {
                let kind: SolidKind = (f.kind == .counter || f.kind == .register || f.kind == .concession || f.kind == .ticket) ? .counter
                                    : (f.kind == .cellBars ? .cell : .fixture)
                addSolid(f.rect, level: s.level, h: f.height, kind: kind)
            }
        }
    }

    // MARK: - Build: spots

    private func buildMallSpots() {
        guardSpawns = [V2(-61, 14), V2(-58, 14), V2(-55, 14), V2(-58, 17)].map { Spot(pos: V3($0.x, 0, $0.y), yaw: 0, level: 0) }
        let east: Float = -.pi / 2
        vehicleSpawns = [
            (.cart, Spot(pos: V3(-55, 0, 6.2), yaw: east, level: 0)),
            (.cart, Spot(pos: V3(-55, 0, -6.2), yaw: east, level: 0)),
            (.scooter, Spot(pos: V3(-60.5, 0, -7.8), yaw: east, level: 0)),
            (.scooter, Spot(pos: V3(-59.0, 0, -7.8), yaw: east, level: 0)),
            (.scooter, Spot(pos: V3(48, 0, 7.4), yaw: .pi / 2, level: 0)),
            (.scooter, Spot(pos: V3(48, 6, -7.2), yaw: .pi / 2, level: 1)),
            (.scooter, Spot(pos: V3(-48, 12, 7.2), yaw: east, level: 2)),
        ]
        panels = [Spot(pos: V3(-63.2, 0, -9.3), yaw: .pi / 2, level: 0),
                  Spot(pos: V3(51.2, 6, -9.0), yaw: -.pi / 2, level: 1),
                  Spot(pos: V3(-51.2, 12, 8.6), yaw: .pi / 2, level: 2)]
        escPanels = [Spot(pos: V3(-8.2, 0, -2.6), yaw: 0, level: 0, tag: 0),
                     Spot(pos: V3(-28.6, 6, -2.6), yaw: 0, level: 1, tag: 2),
                     Spot(pos: V3(8.2, 0, -2.6), yaw: 0, level: 0, tag: 4),
                     Spot(pos: V3(28.6, 6, -2.6), yaw: 0, level: 1, tag: 6)]
        for a: Float in [0, .pi / 2, .pi, -.pi / 2] {
            let p = fountainCenter + V2(cos(a), sin(a)) * (fountainRadius + 0.9)
            fountainSpots.append(Spot(pos: V3(p.x, 0, p.y), yaw: yawOf(fountainCenter - p), level: 0))
        }
        infoDesk = Spot(pos: V3(0, 0, 9.0), yaw: 0, level: 0)
    }

    /// Seats on benches, trash cans, kiosks, vending machines (from decor) + graffiti spots on store facades.
    private func buildDecorSpots() {
        for (i, d) in decor.enumerated() {
            switch d.kind {
            case .bench:
                let f = fwd2(d.yaw)
                let side = V2(f.y, -f.x)
                for o: Float in [-0.55, 0.55] {
                    let p = xz(d.pos) + side * o - f * 0.05
                    seats.append(Spot(pos: V3(p.x, d.pos.y, p.y), yaw: d.yaw, level: d.level, tag: i))
                }
            case .trash:
                trashCans.append(Spot(pos: d.pos, yaw: 0, level: d.level, tag: i))
            case .kiosk where d.label != "DIRECTORY" && d.label != "PHOTO":
                let side: Float = d.pos.z > 0 ? -1 : 1
                kiosks.append(Spot(pos: d.pos + V3(0, 0, side * 1.6), yaw: side > 0 ? 0 : .pi, level: d.level, tag: i))
            case .vending:
                let f = fwd2(d.yaw)
                let p = xz(d.pos) + f * 1.2
                vending.append(Spot(pos: V3(p.x, d.pos.y, p.y), yaw: yawOf(-f), level: d.level, tag: i))
            default: break
            }
        }
        for s in stores where s.isRetail && s.walled && s.kind != .anchor {
            // the glass display windows on both sides of the door
            let w = s.width
            let dw = abs(s.facing.y) > 0.5 ? s.door.w : s.door.d
            let pieceW = (w - dw) / 2
            guard pieceW > 1.2 else { continue }
            for side: Float in [-1, 1] {
                let u = side * (dw / 2 + pieceW / 2)
                let p = s.world(u: u, v: 0) + s.facing * 0.6
                wallSpots.append(Spot(pos: V3(p.x, s.y, p.y), yaw: yawOf(-s.facing), level: s.level, tag: s.index))
            }
        }
    }

    // MARK: - Spatial indexes

    private func bucketIndexX(_ x: Float) -> Int { max(0, min(bucketW - 1, Int(floor((x - site.minX) / bucketSize)))) }
    private func bucketIndexZ(_ z: Float) -> Int { max(0, min(bucketH - 1, Int(floor((z - site.minZ) / bucketSize)))) }

    private func buildSpatial() {
        bucketW = Int(ceil(site.w / bucketSize)); bucketH = Int(ceil(site.d / bucketSize))
        buckets = Array(repeating: Array(repeating: [], count: bucketW * bucketH), count: 3)
        for (i, s) in solids.enumerated() {
            let r = s.rect.inflated(0.1)
            for bz in bucketIndexZ(r.minZ)...bucketIndexZ(r.maxZ) {
                for bx in bucketIndexX(r.minX)...bucketIndexX(r.maxX) {
                    buckets[s.level][bz * bucketW + bx].append(Int32(i))
                }
            }
        }
        occW = Int(ceil(site.w / occCell)); occH = Int(ceil(site.d / occCell))
        occ = Array(repeating: Array(repeating: 0, count: occW * occH), count: 3)
        let pad: Float = 0.3
        for lv in 0..<3 {
            for cz in 0..<occH {
                for cx in 0..<occW {
                    let p = V2(site.minX + (Float(cx) + 0.5) * occCell, site.minZ + (Float(cz) + 0.5) * occCell)
                    if !hasFloor(lv, p) { occ[lv][cz * occW + cx] = 1 }
                }
            }
        }
        for s in solids {
            // Only obstacles a standing body can bump into
            let lvY = Mall.floorY[s.level]
            if s.y1 <= lvY + 0.05 || s.y0 >= lvY + Tune.bodyHeight { continue }
            let r = s.rect.inflated(pad + occCell)
            let c = s.rect.center
            let rad = s.radius + pad
            let ir = s.rect.inflated(pad)
            let cx0 = max(0, Int(floor((r.minX - site.minX) / occCell))), cx1 = min(occW - 1, Int(floor((r.maxX - site.minX) / occCell)))
            let cz0 = max(0, Int(floor((r.minZ - site.minZ) / occCell))), cz1 = min(occH - 1, Int(floor((r.maxZ - site.minZ) / occCell)))
            if cx0 > cx1 || cz0 > cz1 { continue }
            for cz in cz0...cz1 {
                for cx in cx0...cx1 {
                    // a cell is blocked when its CENTER is within `pad` of the obstacle
                    let p = V2(site.minX + (Float(cx) + 0.5) * occCell, site.minZ + (Float(cz) + 0.5) * occCell)
                    if s.round { if simd_length(p - c) > rad { continue } } else if !ir.contains(p) { continue }
                    occ[s.level][cz * occW + cx] = 1
                }
            }
        }
    }

    // MARK: - Nav graph

    private func buildNav() {
        var nodes: [NavNode] = []
        @discardableResult
        func add(_ p: V2, _ lv: Int, _ kind: NavKind, store: Int = -1, yaw: Float = 0, force: Bool = false) -> Int {
            if !force && occBlocked(lv, p) { return -1 }
            nodes.append(NavNode(id: nodes.count, pos: V3(p.x, Mall.floorY[lv], p.y), level: lv, kind: kind, store: store, yaw: yaw))
            return nodes.count - 1
        }
        var explicit: [(Int, Int, Float, Int)] = []   // a, b, cost, esc (one-way)
        // 1. Walk grid over the concourse, courts and bridges
        if kind == .mall {
            let zs: [Float] = [-8.4, -6.0, -2.6, 0, 2.6, 6.0, 8.4]
            for lv in 0..<3 {
                for x in stride(from: Float(-62), through: 74, by: 4) {
                    for z in zs { add(V2(x, z), lv, .walk) }
                }
            }
            for z: Float in [-13, -19, 13, 19] { add(V2(0, z), 0, .walk) }                 // L1 entrance corridors
            for x in stride(from: Float(-27), through: 27, by: 6) {                         // food court lanes
                for z: Float in [11.2, 14.6, 17.8, 21.2] { add(V2(x, z), 1, .walk) }
            }
        } else {
            // uniform grid over the whole building (open floors), skipping walled stores (they get door/aisle nodes)
            for lv in 0..<levelCount {
                for x in stride(from: building.minX + 1.5, through: building.maxX - 1.5, by: 3) {
                    for z in stride(from: building.minZ + 1.5, through: building.maxZ - 1.5, by: 3) {
                        let p = V2(x, z)
                        if stores.contains(where: { $0.level == lv && $0.walled && $0.rect.contains(p) }) { continue }
                        add(p, lv, .walk)
                    }
                }
            }
        }
        // 2. Stores
        for s in stores {
            switch s.kind {
            case .foodCourt: continue
            case .foodCounter:
                add(s.doorOut, s.level, .queue, store: s.index, yaw: yawOf(-s.facing), force: true)
                continue
            default: break
            }
            let o = add(s.doorOut, s.level, .doorOut, store: s.index, yaw: yawOf(-s.facing), force: true)
            let i = add(s.doorIn, s.level, .doorIn, store: s.index, yaw: yawOf(-s.facing), force: true)
            if o >= 0 && i >= 0 { explicit.append((o, i, 3.2, -1)); explicit.append((i, o, 3.2, -1)) }
            for b in StoreLayout.browseSpots(for: s) { add(b, s.level, .browse, store: s.index) }
            // aisle connectors so every browse spot is reachable around the fixtures (walled stores only)
            for u in stride(from: -s.width / 2 + 1.2, through: s.width / 2 - 1.2, by: 2.5) where s.walled {
                for v in stride(from: Float(1.2), through: s.depth - 0.8, by: 2.5) { add(s.world(u: u, v: v), s.level, .aisle, store: s.index) }
            }
            if let c = StoreLayout.clerkSpot(for: s) { add(xz(c.pos), s.level, .clerk, store: s.index, yaw: c.yaw, force: true) }
        }
        // 3. Escalators (explicit one-way edges)
        for e in escalators {
            let b = add(e.bottom - e.axis * 1.0, e.lower, .escBottom, yaw: yawOf(e.axis), force: true)
            let t = add(e.top + e.axis * 1.0, e.upper, .escTop, yaw: yawOf(-e.axis), force: true)
            if e.up { explicit.append((b, t, e.length * 0.7, e.id)) } else { explicit.append((t, b, e.length * 0.7, e.id)) }
        }
        // 4. Exits
        for x in exits {
            let i = add(x.inside, 0, .exitIn, yaw: yawOf(x.facing), force: true)
            let o = add(x.outside, 0, .exitOut, yaw: yawOf(x.facing), force: true)
            explicit.append((i, o, simd_length(x.outside - x.inside), -1))
            explicit.append((o, i, simd_length(x.outside - x.inside), -1))
        }
        // 5. Seats, info desk, fountain rim, kiosks, panels
        for s in seats { add(xz(s.pos), s.level, .seat, yaw: s.yaw, force: true) }
        add(xz(infoDesk.pos), 0, .spot, force: true)
        for s in fountainSpots { add(xz(s.pos), 0, .spot, yaw: s.yaw) }
        for s in kiosks + panels + escPanels + vending { add(xz(s.pos), s.level, .spot, yaw: s.yaw, force: true) }
        // 6. outdoor parking-lot nodes (MallLot)
        for p in MallLot.navPoints(self) { add(p, 0, .lot) }

        nav = nodes
        edges = Array(repeating: [], count: nodes.count)
        navByLevel = [[], [], []]
        for n in nodes { navByLevel[min(n.level, 2)].append(n.id) }
        // Auto-connect nodes that can see each other (bucketed)
        let R: Float = 6.2
        for lv in 0..<3 {
            let ids = navByLevel[lv]
            var grid: [Int: [Int]] = [:]
            func key(_ p: V3) -> Int { Int(floor(p.x / R)) * 10_000 + Int(floor(p.z / R)) }
            for i in ids { grid[key(nodes[i].pos), default: []].append(i) }
            for i in ids {
                let a = nodes[i]
                let kx = Int(floor(a.pos.x / R)), kz = Int(floor(a.pos.z / R))
                for dx in -1...1 {
                    for dz in -1...1 {
                        for j in grid[(kx + dx) * 10_000 + (kz + dz)] ?? [] where j > i {
                            let b = nodes[j]
                            let d = dist2(a.pos, b.pos)
                            if d > R || d < 0.01 { continue }
                            // seats only link to close neighbours
                            if (a.kind == .seat || b.kind == .seat) && d > 3.2 { continue }
                            // store-inside nodes only link inside their own store (doors are explicit)
                            let ai = (a.kind == .browse || a.kind == .doorIn || a.kind == .clerk || a.kind == .aisle) && a.store >= 0 && stores[a.store].walled
                            let bi = (b.kind == .browse || b.kind == .doorIn || b.kind == .clerk || b.kind == .aisle) && b.store >= 0 && stores[b.store].walled
                            if ai != bi { continue }
                            if ai && a.store != b.store { continue }
                            func skip(_ k: NavKind) -> Float { k == .seat ? 1.2 : (k == .walk || k == .browse || k == .aisle ? 0 : 0.8) }
                            let sa = skip(a.kind), sb = skip(b.kind)
                            if !segmentClear(lv, xz(a.pos), xz(b.pos), skipA: sa, skipB: sb) { continue }
                            edges[i].append(NavEdge(to: j, cost: d, esc: -1))
                            edges[j].append(NavEdge(to: i, cost: d, esc: -1))
                        }
                    }
                }
            }
        }
        for (a, b, c, e) in explicit where a >= 0 && b >= 0 {
            edges[a].append(NavEdge(to: b, cost: c, esc: e))
        }
    }
}
