import SceneKit
import UIKit
import simd

// Airport shell pieces (floors, ceilings, glass curtain walls, tarmac/road/roof) as an extension of MallShellNode,
// called from MallShellNode.init when mall.kind == .airport. The generic parts (walls, escalators, doors, railings,
// storefronts) reuse the mall shell.

extension MallShellNode {
    func buildAirportShell() {
        airportFloors()
        airportCeilings()
        buildWalls()
        buildFascia()
        buildRailings()
        buildStorefronts()
        airportWindows()
        buildDoors()
        buildEscalators()
        airportExterior()
        airportRoof()
    }

    // MARK: floors

    func airportFloors() {
        let B = mall.building
        let terr = MatLib.get(.terrazzo), tt = MatLib.tile(.terrazzo)
        flo(0, B, y: 0, terr, tile: tt)
        for r in mall.slabs[1] { flo(1, r, y: Mall.floorY[1], terr, tile: tt) }
        let carpet = MatLib.tint(.carpet, 0x3C4A66), ct = MatLib.tile(.carpet)
        let conc = MatLib.tint(.concrete, 0x80838A), cot = MatLib.tile(.concrete)
        let tile = MatLib.get(.tileWhite), tlt = MatLib.tile(.tileWhite)
        for s in mall.stores {
            let y = s.y + 0.015
            switch s.kind {
            case .foodCounter, .checkIn, .foodCourt: continue
            case .gate: flo(s.level, s.rect, y: y, carpet, tile: ct)
            case .baggage: flo(0, s.rect, y: y, conc, tile: cot)
            case .securityCheck: flo(s.level, s.rect, y: y, tile, tile: tlt)
            default: flo(s.level, s.rect, y: y, MatLib.floorMat(for: s), tile: MatLib.floorTile(for: s))
            }
        }
        // food court floor patch (the tables stand in front of the counters)
        flo(1, Rect(12, -29.8, 60, -20), y: Mall.floorY[1] + 0.015, MatLib.tint(.tileWhite, 0x9AA0A8), tile: tlt)
        // painted guide stripes on the airside walkway + yellow edge lines around the carousels
        let yel = MatLib.color(0xF2C230, rough: 0.7)
        for z: Float in [-31.2, -36.8] {
            flo(1, Rect(-70, z - 0.06, -14, z + 0.06), y: Mall.floorY[1] + 0.02, yel, tile: 2)
            flo(1, Rect(14, z - 0.06, 70, z + 0.06), y: Mall.floorY[1] + 0.02, yel, tile: 2)
        }
        for x in MapAirport.belts {
            let r = Rect(x - 8.2, MapAirport.beltZ - 3.0, x + 8.2, MapAirport.beltZ + 3.0)
            for a in [Rect(r.minX, r.minZ, r.maxX, r.minZ + 0.12), Rect(r.minX, r.maxZ - 0.12, r.maxX, r.maxZ),
                      Rect(r.minX, r.minZ, r.minX + 0.12, r.maxZ), Rect(r.maxX - 0.12, r.minZ, r.maxX, r.maxZ)] {
                flo(0, a, y: 0.03, yel, tile: 2)
            }
        }
        let rubber = MatLib.color(0x1B1C1F, rough: 0.9)
        for e in mall.exits {
            let c = e.door.center - e.facing * 1.3
            let size = abs(e.facing.x) > 0.5 ? V2(2.4, e.door.d - 0.6) : V2(e.door.w - 0.6, 2.4)
            flo(0, Rect(center: c, size: size), y: 0.02, rubber, tile: 1)
        }
    }

    // MARK: ceilings

    func airportCeilings() {
        let cm = MatLib.get(.ceiling), ct = plasterTile
        for r in mall.slabs[1] {
            flo(0, r, y: 5.4, cm, tile: ct, down: true)
            panelGrid(0, r, y: 5.38, spacing: 5.0, pw: 2.2, pd: 0.8)
        }
        let B = mall.building
        flo(1, B, y: MapAirport.ceilingY2, cm, tile: ct, down: true)
        panelGrid(1, B, y: MapAirport.ceilingY2 - 0.02, spacing: 6.0, pw: 3.2, pd: 1.0)
        for s in mall.stores where s.walled && s.kind != .foodCounter && s.kind != .foodCourt {
            let y = s.y + (s.kind == .lounge ? 5.2 : 4.5)
            flo(s.level, s.rect, y: y, cm, tile: ct, down: true)
            panelGrid(s.level, s.rect, y: y - 0.02, spacing: 4.0)
        }
    }

    // MARK: glass curtain walls (north + south, both floors) with mullions, kick plates and rails

    func airportWindows() {
        let g = glass, dk = dark
        let B = mall.building
        let kickM = marbleM
        for s in mall.solids where s.kind == .glass && s.y1 - s.y0 > 3 {
            let r = s.rect
            guard r.w >= r.d else { continue }
            let zc = r.center.y
            let north = abs(zc - B.minZ) < 0.3, south = abs(zc - B.maxZ) < 0.3
            guard north || south else { continue }
            let nrm = V3(0, 0, north ? 1 : -1)
            let m = mesh(s.level, r.center.x)
            let y0 = s.y0, y1 = s.y1
            let len = r.w
            let n = max(1, Int(ceil(len / 3.6)))
            let kick: Float = 0.35
            for i in 0..<n {
                let x0 = r.minX + len * Float(i) / Float(n), x1 = r.minX + len * Float(i + 1) / Float(n)
                m.quad(V3(x0, y0 + kick, zc), V3(x1, y0 + kick, zc), V3(x1, y1, zc), V3(x0, y1, zc), n: nrm, g)
            }
            for i in 0...n {
                let x = r.minX + len * Float(i) / Float(n)
                let xa = min(max(x, r.minX + 0.05), r.maxX - 0.05)
                m.solid(V3(xa - 0.06, y0, zc - 0.12), V3(xa + 0.06, y1, zc + 0.12), dk, tile: 1, caps: false)
            }
            m.solid(V3(r.minX, y0, zc - 0.14), V3(r.maxX, y0 + kick, zc + 0.14), kickM, tile: 3)
            m.solid(V3(r.minX, y1 - 0.14, zc - 0.14), V3(r.maxX, y1, zc + 0.14), dk, tile: 1)
            if y1 - y0 > 7 {
                m.solid(V3(r.minX, y0 + 4.6, zc - 0.1), V3(r.maxX, y0 + 4.72, zc + 0.1), dk, tile: 1)
            } else {
                m.solid(V3(r.minX, y0 + 3.45, zc - 0.1), V3(r.maxX, y0 + 3.55, zc + 0.1), dk, tile: 1)
            }
        }
        // checkpoint glass screens
        for s in mall.solids where s.kind == .glass && s.y1 - s.y0 < 3 && s.level == 1 {
            let r = s.rect
            let m = mesh(1, r.center.x)
            let y0 = s.y0, y1 = s.y1
            for nz: Float in [-1, 1] { m.quad(V3(r.minX, y0 + 0.2, r.center.y), V3(r.maxX, y0 + 0.2, r.center.y), V3(r.maxX, y1, r.center.y), V3(r.minX, y1, r.center.y), n: V3(0, 0, nz), g) }
            m.solid(V3(r.minX, y0, r.center.y - 0.06), V3(r.maxX, y0 + 0.2, r.center.y + 0.06), dk, tile: 1)
            m.solid(V3(r.minX, y1 - 0.05, r.center.y - 0.06), V3(r.maxX, y1, r.center.y + 0.06), dk, tile: 1)
        }
    }

    // MARK: outside: tarmac, apron, runway, curb road

    func airportExterior() {
        let e = ext
        let B = mall.building
        func top(_ r: Rect, y: Float, _ m: SCNMaterial, tile: Float) {
            e.quad(V3(r.minX, y, r.maxZ), V3(r.maxX, y, r.maxZ), V3(r.maxX, y, r.minZ), V3(r.minX, y, r.minZ), n: V3(0, 1, 0), m, tile: tile)
        }
        let grass = MatLib.get(.grass)
        top(Rect(-700, -700, 700, 700), y: -0.07, grass, tile: 6)
        let asph = MatLib.get(.asphalt), at = MatLib.tile(.asphalt)
        let apron = MatLib.tint(.concrete, 0x8E9096), apt = MatLib.tile(.concrete)
        let walk = MatLib.get(.sidewalk), wt = MatLib.tile(.sidewalk)
        let dark = MatLib.tint(.asphalt, 0x1E1E20)
        // airside
        top(Rect(-400, -320, 400, B.minZ + 0.1), y: -0.05, asph, tile: at)
        top(Rect(-110, -112, 110, B.minZ + 0.1), y: -0.03, apron, tile: apt)
        top(Rect(-400, -260, 400, -190), y: -0.04, dark, tile: at)                       // runway
        let paint = MatLib.color(0xE6E6DC, rough: 0.8)
        let yel = MatLib.color(0xF2C230, rough: 0.8)
        var x: Float = -380
        while x < 380 { top(Rect(x, -225.5, x + 18, -224.5), y: -0.035, paint, tile: 2); x += 36 }
        top(Rect(-400, -259, 400, -258.4), y: -0.035, paint, tile: 2)
        top(Rect(-400, -191.6, 400, -191), y: -0.035, paint, tile: 2)
        top(Rect(-400, -150.12, 400, -149.88), y: -0.04, yel, tile: 2)                   // taxi line
        for i in 0..<MapAirport.gateCount {
            let gx = MapAirport.gateCenterX(i) + MapAirport.planeDX
            top(Rect(gx - 0.12, -112, gx + 0.12, B.minZ), y: -0.02, yel, tile: 2)        // stand lead-in lines
            top(Rect(gx - 2, -101.2, gx + 2, -100.8), y: -0.02, yel, tile: 2)
            top(Rect(-100, B.minZ - 6.1, 100, B.minZ - 5.9), y: -0.02, paint, tile: 2)   // service road line
        }
        // landside: sidewalk, road, lane lines
        top(Rect(-100, B.maxZ, 100, 18), y: 0.0, walk, tile: wt)
        top(Rect(-400, 18, 400, 40), y: -0.03, asph, tile: at)
        top(Rect(-100, 40, 100, 58), y: -0.03, asph, tile: at)
        var dx: Float = -150
        while dx < 150 { top(Rect(dx, 29.0 - 0.07, dx + 3.2, 29.0 + 0.07), y: -0.02, paint, tile: 2); dx += 6.4 }
        top(Rect(-400, 18.4, 400, 18.55), y: -0.02, yel, tile: 2)
        top(Rect(-400, 39.4, 400, 39.55), y: -0.02, paint, tile: 2)
        for ex in mall.exits {                                                         // zebra crossings at every door
            var k: Float = -2.6
            while k <= 2.6 { top(Rect(ex.inside.x + k - 0.25, 31.5, ex.inside.x + k + 0.25, 38.5), y: -0.02, paint, tile: 2); k += 1.0 }
        }
    }

    // MARK: roof

    func airportRoof() {
        let e = ext
        let B = mall.building
        let roof = MatLib.tint(.concrete, 0x6A6C72), rt = MatLib.tile(.concrete)
        let y: Float = 15.45
        let r = Rect(B.minX - 0.4, B.minZ - 5.0, B.maxX + 0.4, B.maxZ + 0.4)
        e.quad(V3(r.minX, y, r.maxZ), V3(r.maxX, y, r.maxZ), V3(r.maxX, y, r.minZ), V3(r.minX, y, r.minZ), n: V3(0, 1, 0), roof, tile: rt)
        let stone = MatLib.get(.stone)
        e.solid(V3(r.minX, 15.0, r.minZ), V3(r.maxX, y, r.minZ + 0.3), stone, tile: 2)
        e.solid(V3(r.minX, 15.0, r.maxZ - 0.3), V3(r.maxX, y, r.maxZ), stone, tile: 2)
        e.solid(V3(r.minX, 15.0, r.minZ), V3(r.minX + 0.3, y, r.maxZ), stone, tile: 2)
        e.solid(V3(r.maxX - 0.3, 15.0, r.minZ), V3(r.maxX, y, r.maxZ), stone, tile: 2)
        // overhang soffit over the airside glass
        e.quad(V3(r.minX, 15.0, B.minZ), V3(r.maxX, 15.0, B.minZ), V3(r.maxX, 15.0, r.minZ), V3(r.minX, 15.0, r.minZ), n: V3(0, -1, 0), MatLib.get(.ceiling), tile: 2.5)
    }
}

// MARK: - map-wide extras (props node): roof trusses, columns, hanging signs, curb canopy, tarmac equipment, skyline

enum PAExtras {
    static func build(mall: Mall) -> SCNNode {
        let root = SCNNode()
        for i in 0..<4 { add(root, "air_roof\(i)", roofBand(i)) }
        add(root, "air_cols", columns())
        add(root, "air_signs", signs(mall))
        add(root, "air_canopy", canopy())
        add(root, "air_gear", groundGear())
        add(root, "air_sky", skyline())
        return root
    }

    private static func add(_ root: SCNNode, _ name: String, _ n: SCNNode) {
        let f = n.pkFlattened()
        f.name = name
        root.addChildNode(f)
    }

    private static func roofBand(_ i: Int) -> SCNNode {
        let n = SCNNode()
        let steel = PK.m(0x39404A, 0.45, 0.5)
        let white = PK.m(0xE9ECEF, 0.4)
        let x0 = -72 + 36 * Float(i)
        let y0: Float = 14.0
        for k in 0..<3 {
            let x = x0 + 6 + 12 * Float(k)
            n.pkBox(0.5, 0.9, 70, steel, x, y0, -22)
            n.pkBox(0.7, 0.12, 70, white, x, y0 + 0.9, -22)
        }
        for z: Float in [-50, -38, -26, -14, -2, 8] {
            n.pkBox(36, 0.28, 0.32, steel, x0 + 18, y0 + 0.62, z)
        }
        for k in 0..<2 { for z: Float in [-44, -20, 2] {
            n.pkBox(7, 0.07, 0.5, PK.glow(0xFFF3E0, 0.9), x0 + 12 + 12 * Float(k), y0 - 0.06, z)
        } }
        return n
    }

    private static func columns() -> SCNNode {
        let n = SCNNode()
        let white = PK.m(0xF2F3F5, 0.35)
        let dark = PK.g(.blackMetal)
        for x in MapAirport.columnXs {
            let z = MapAirport.columnZ
            n.pkCyl(0.45, 15, white, x, 0, z, seg: 14)
            n.pkCyl(0.52, 0.3, dark, x, 0, z, seg: 14)
            n.pkCyl(0.52, 0.3, dark, x, 6.0, z, seg: 14)
            n.pkCyl(0.5, 0.1, PK.g(.chrome), x, 3.0, z, seg: 14)
            n.pkCyl(0.5, 0.1, PK.g(.chrome), x, 9.0, z, seg: 14)
            n.pkBox(1.3, 0.35, 1.3, white, x, 14.65, z)
        }
        return n
    }

    private static func hang(_ n: SCNNode, _ text: String, bg: UInt32, fg: UInt32, x: Float, y: Float, z: Float,
                             w: Float, h: Float, ceiling: Float, ry: Float = 0, bgBack: UInt32? = nil, textBack: String? = nil) {
        let g = n.pkGroup(x, 0, z, ry: ry)
        let dk = PK.g(.blackMetal)
        g.pkBox(w + 0.1, h + 0.1, 0.16, dk, 0, y - h / 2 - 0.05, 0)
        g.pkPlane(w, h, PK.sign(text, bg: bg, fg: fg, w: 512, h: Int(512 * h / w)), 0, y, -0.085)
        let t2 = textBack ?? text
        g.pkPlane(w, h, PK.sign(t2, bg: bgBack ?? bg, fg: fg, w: 512, h: Int(512 * h / w)), 0, y, 0.085, ry: .pi)
        for sx: Float in [-1, 1] { g.pkCyl(0.03, ceiling - (y + h / 2), dk, sx * (w / 2 - 0.3), y + h / 2, 0, seg: 6) }
    }

    private static func signs(_ mall: Mall) -> SCNNode {
        let n = SCNNode()
        let yellow: UInt32 = 0xF2C230
        // gate signs over each gate (readable from the walkway; the back faces the windows)
        for i in 0..<MapAirport.gateCount {
            let gx = MapAirport.gateCenterX(i)
            hang(n, "GATE A\(i + 1)\nDELAYED", bg: yellow, fg: 0x111111, x: gx, y: 11.4, z: MapAirport.gateFaceZ + 0.3,
                 w: 3.6, h: 1.5, ceiling: 15, ry: .pi)
        }
        // wayfinding over the walkway (faces east/west so people walking along the concourse see them)
        for x: Float in [-18, 18] {
            hang(n, "<  GATES A1-A4", bg: yellow, fg: 0x111111, x: x, y: 11.9, z: -34, w: 4.4, h: 1.0, ceiling: 15,
                 ry: -.pi / 2, textBack: "GATES A5-A8  >")
        }
        hang(n, "DEPARTURES\nSECURITY CHECKPOINT", bg: yellow, fg: 0x111111, x: 0, y: 11.0, z: -2, w: 7, h: 1.7, ceiling: 15, ry: .pi, textBack: "CHECK-IN / BAGS")
        hang(n, "SHOPS + FOOD  >>", bg: yellow, fg: 0x111111, x: 0, y: 11.6, z: -28.5, w: 5, h: 0.9, ceiling: 15, ry: .pi, textBack: "<<  SKY CLUB-ISH")
        // L1
        hang(n, "BAGGAGE CLAIM  v", bg: yellow, fg: 0x111111, x: 0, y: 4.2, z: -24.6, w: 6, h: 0.9, ceiling: 5.4, ry: .pi)
        hang(n, "DEPARTURES  ^\nESCALATORS UP", bg: yellow, fg: 0x111111, x: 0, y: 4.1, z: -12.5, w: 6.5, h: 1.3, ceiling: 5.4, ry: .pi)
        hang(n, "RENTAL CARS  >>", bg: yellow, fg: 0x111111, x: 40, y: 4.3, z: -8.6, w: 5, h: 0.9, ceiling: 5.4, ry: .pi)
        hang(n, "RESTROOMS  >>", bg: 0x1E5FBF, fg: 0xFFFFFF, x: 40, y: 4.3, z: -2, w: 3.6, h: 0.8, ceiling: 5.4, ry: .pi)
        for e in mall.exits {
            let g = n.pkGroup(e.inside.x, 0, 12.6)
            g.pkPlane(3.4, 0.62, PK.sign("TAXI + PICK-UP", bg: yellow, fg: 0x111111, w: 384, h: 70), 0, 4.6, 0)
        }
        return n
    }

    private static func canopy() -> SCNNode {
        let n = SCNNode()
        let white = PK.m(0xEDEFF2, 0.4)
        let steel = PK.m(0x39404A, 0.45, 0.5)
        n.pkBox(136, 0.4, 6.2, white, 0, 5.65, 16.1)
        n.pkBox(136, 0.5, 0.3, steel, 0, 5.6, 19.15)
        for x in MapAirport.canopyColumnXs { n.pkCyl(0.3, 5.7, white, x, 0, 18.5, seg: 12) }
        for x: Float in stride(from: -60, through: 60, by: 12) { n.pkBox(0.8, 0.06, 4.2, PK.glow(0xFFF3E0, 0.9), x, 5.62, 16.2) }
        for x: Float in [-36, 0, 36] {
            let sg = PK.sign("DELAYED INTERNATIONAL", bg: 0x0E2A5C, fg: 0xFFC53D, w: 1024, h: 128)
            n.pkPlane(12, 1.5, sg, x, 5.5, 19.31, ry: .pi)
        }
        return n
    }

    private static func vehicle(_ n: SCNNode, x: Float, z: Float, yaw: Float, color: UInt32, kind: Int) {
        let g = n.pkGroup(x, 0, z, ry: yaw)
        let col = PK.m(color, 0.4)
        let dk = PK.g(.plasticBlack), steel = PK.g(.brushedSteel)
        func wheel(_ wx: Float, _ wz: Float) { g.pkCyl(0.38, 0.3, dk, wx, 0.0, wz, rz: .pi / 2, seg: 10) }
        switch kind {
        case 0:   // pushback tug + two baggage carts
            g.pkBox(1.6, 0.8, 2.6, col, 0, 0.3, 0, r: 0.05)
            g.pkBox(1.4, 0.7, 1.2, PK.m(0x1B2733, 0.2), 0, 1.1, -0.4)
            g.pkBox(1.5, 0.08, 1.3, col, 0, 1.8, -0.4)
            for sx: Float in [-1, 1] { for sz: Float in [-1, 1] { wheel(sx * 0.8, sz * 0.9) } }
            for k in 0..<2 {
                let z0 = 3.2 + Float(k) * 3.6
                g.pkBox(1.7, 0.12, 3.2, steel, 0, 0.5, z0)
                g.pkBox(1.7, 0.9, 0.1, PK.m(0xC9CED6, 0.4), 0, 0.6, z0 - 1.55)
                g.pkBox(0.7, 0.5, 0.35, PK.m(PAFix.luggage[(k * 3) % 10], 0.6), -0.4, 0.62, z0)
                g.pkBox(0.7, 0.5, 0.35, PK.m(PAFix.luggage[(k * 3 + 2) % 10], 0.6), 0.4, 0.62, z0 + 0.5)
                for sx: Float in [-1, 1] { wheel(sx * 0.8, z0 - 1.0); wheel(sx * 0.8, z0 + 1.0) }
            }
        case 1:   // fuel truck
            g.pkBox(2.4, 0.7, 6.4, col, 0, 0.5, 0.6, r: 0.05)
            g.pkCyl(1.15, 4.6, PK.m(0xE8EAEE, 0.35), 0, 1.15, 1.2, rx: .pi / 2, seg: 14)
            g.pkBox(2.3, 1.7, 1.5, col, 0, 0.7, -2.2)
            g.pkBox(2.0, 0.7, 0.05, PK.m(0x1B2733, 0.2), 0, 1.5, -2.97)
            g.pkBox(2.45, 0.3, 4.4, PK.m(0xD32F2F, 0.4), 0, 1.0, 1.2)
            for sx: Float in [-1, 1] { for z: Float in [-2.2, 1.0, 2.6] { wheel(sx * 1.1, z) } }
        default:  // catering truck
            g.pkBox(2.4, 0.9, 6.0, col, 0, 0.5, 0, r: 0.05)
            g.pkBox(2.6, 2.6, 3.6, PK.m(0xE8EAEE, 0.4), 0, 2.0, 0.9)
            g.pkBox(2.5, 1.5, 1.6, col, 0, 0.7, -2.4)
            g.pkBox(2.0, 0.6, 0.05, PK.m(0x1B2733, 0.2), 0, 1.4, -3.22)
            for sx: Float in [-1, 1] { for z: Float in [-2.2, 1.9] { wheel(sx * 1.1, z) } }
        }
    }

    private static func groundGear() -> SCNNode {
        let n = SCNNode()
        vehicle(n, x: -40, z: -68, yaw: 0.3, color: 0xF2C230, kind: 0)
        vehicle(n, x: -4, z: -70, yaw: 1.2, color: 0xD32F2F, kind: 1)
        vehicle(n, x: 33, z: -72, yaw: -0.2, color: 0x2E7D32, kind: 2)
        vehicle(n, x: 68, z: -66, yaw: 3.0, color: 0xF2C230, kind: 0)
        // floodlight masts + cones
        for (x, z) in [(Float(-70), Float(-88)), (-20, -100), (30, -102), (76, -88)] {
            n.pkCyl(0.25, 24, PK.m(0x6B7280, 0.5, 0.5), x, 0, z, seg: 8)
            n.pkBox(3.2, 0.5, 0.5, PK.m(0x2A2E36, 0.5), x, 24, z)
            n.pkBox(2.8, 0.1, 0.3, PK.glow(0xFFF3E0, 1.0), x, 23.9, z + 0.3)
        }
        for k in 0..<16 {
            let x = -86 + Float(k) * 11.5
            n.pkCone(0.05, 0.22, 0.6, PK.m(0xFF6A1F, 0.6), x, 0, -62.5, seg: 8)
        }
        return n
    }

    private static func skyline() -> SCNNode {
        let n = SCNNode()
        // control tower
        let conc = PK.m(0xC9CCD2, 0.7)
        n.pkCyl(2.2, 30, conc, 110, 0, -130, seg: 14)
        n.pkCyl(5.2, 3.8, PK.m(0x1B2733, 0.1, 0.3), 110, 30, -130, seg: 14)
        n.pkCyl(5.6, 0.5, conc, 110, 33.8, -130, seg: 14)
        n.pkCone(0.1, 4.6, 2.2, conc, 110, 34.3, -130, seg: 14)
        n.pkBox(0.2, 3.0, 0.2, PK.g(.blackMetal), 110, 36.4, -130)
        n.pkSph(0.25, PK.glow(0xFF3B30, 1.4), 110, 39.5, -130, seg: 6)
        // hangars
        for (x, z, w) in [(Float(-130), Float(-110), Float(48)), (-182, -112, 44), (160, -120, 50)] {
            n.pkBox(w, 13, 34, PK.m(0x8E9AA6, 0.6, 0.3), x, 0, z)
            n.pkBox(w * 0.7, 10, 0.4, PK.m(0x39404A, 0.5), x, 0, z + 17.1)
            n.pkBox(w + 1, 0.8, 35, PK.m(0x5B6570, 0.6, 0.3), x, 13, z)
        }
        // two distant parked airliners
        for (x, z, yaw, t) in [(Float(-95), Float(-165), Float(0.4), 1), (Float(70), Float(-175), Float(-0.5), 3)] {
            let p = SCNNode()
            PADecor.plane(p, tail: PADecor.tailColors[t])
            p.simdPosition = V3(x, 0, z)
            p.eulerAngles.y = yaw
            n.addChildNode(p)
        }
        return n
    }
}
