import SceneKit
import UIKit

// Shell pieces for the SUPERMARKET map (floors, high ceiling, door headers, parking lot, roof). MallShellNode.init calls
// buildSuperShell() instead of the mall's floors/ceilings/atrium code when mall.kind == .supermarket.

extension MallShellNode {
    /// Interior fill lights for the big box (4 omnis low under the roof, replacing the mall's atrium fills).
    static let superFills: [(V3, Float, UInt32)] = [
        (V3(-32, 7.6, -12), 2300, 0xFFF3E0), (V3(32, 7.6, -12), 2300, 0xFFF3E0),
        (V3(-16, 7.6, 18), 2100, 0xFFF1DC), (V3(16, 7.6, 18), 2100, 0xFFF1DC),
    ]

    func buildSuperShell() {
        buildSuperFloors()
        buildSuperCeiling()
        buildWalls()
        buildSuperHeaders()
        buildStorefronts()
        buildDoors()
        buildSuperExterior()
    }

    // MARK: floors

    private func zoneFloor(_ s: Store) -> (SCNMaterial, Float)? {
        switch s.name {
        case "PRODUCE": return (MatLib.tint(.tileWhite, 0xCFE6BE), MatLib.tile(.tileWhite))
        case "BAKERY": return (MatLib.tint(.woodFloor, 0xD9C7AE), MatLib.tile(.woodFloor))
        case "DAIRY": return (MatLib.tint(.tileWhite, 0xD2E6F6), MatLib.tile(.tileWhite))
        case "FROZEN FOODS": return (MatLib.tint(.tileWhite, 0xBFE0F2), MatLib.tile(.tileWhite))
        case "DELI": return (MatLib.tint(.tileWhite, 0xF3E3C8), MatLib.tile(.tileWhite))
        case "BUTCHER": return (MatLib.tint(.tileWhite, 0xF0CFC8), MatLib.tile(.tileWhite))
        case "GARDEN CENTER": return (MatLib.tint(.concrete, 0x9A9C94), MatLib.tile(.concrete))
        case "ELECTRONICS": return (MatLib.tint(.concrete, 0x6B717C), MatLib.tile(.concrete))
        case "TOYS": return (MatLib.tint(.tileWhite, 0xBFD8F0), MatLib.tile(.tileWhite))
        case "CLOTHING": return (MatLib.get(.carpet), MatLib.tile(.carpet))
        case "HOME": return (MatLib.get(.woodFloor), MatLib.tile(.woodFloor))
        default: return nil
        }
    }

    func buildSuperFloors() {
        let b = mall.building
        let base = MatLib.tint(.tileWhite, 0x8E949E), bt = MatLib.tile(.tileWhite)
        flo(0, b, y: 0, base, tile: bt)
        for s in mall.stores where s.kind != .foodCounter {
            if s.kind == .grocery && s.variant == 7 { continue }
            if s.walled { flo(0, s.rect, y: 0.012, MatLib.floorMat(for: s), tile: MatLib.floorTile(for: s)) }
            else if let z = zoneFloor(s) { flo(0, s.rect, y: 0.012, z.0, tile: z.1) }
        }
        // checkout apron + action alley: painted lines
        let yellow = MatLib.color(0xE8C020, rough: 0.6)
        let blue = MatLib.color(0x1E5AA8, rough: 0.6)
        for x: Float in [-5.55, 5.55] {
            flo(0, Rect(x - 0.07, -22, x + 0.07, 13), y: 0.02, yellow, tile: 1)
        }
        for z: Float in [-22, 13.2] { flo(0, Rect(-5.6, z - 0.07, 5.6, z + 0.07), y: 0.02, yellow, tile: 1) }
        flo(0, Rect(-20.2, 16.9, 20.2, 17.1), y: 0.02, blue, tile: 1)
        flo(0, Rect(-20.2, 26.9, 20.2, 27.1), y: 0.02, blue, tile: 1)
        // lane stripes under every checkout lane
        for x in MapSupermarket.laneXs { flo(0, Rect(x - 0.9, 19.5, x + 0.9, 26.5), y: 0.016, MatLib.tint(.tileWhite, 0xB9C3D0), tile: 1.5) }
        // rubber entrance mats
        let rubber = MatLib.color(0x1B1C1F, rough: 0.9)
        for e in mall.exits {
            let c = e.door.center - e.facing * 1.6
            flo(0, Rect(center: c, size: V2(e.door.w - 0.6, 2.8)), y: 0.022, rubber, tile: 1)
        }
    }

    // MARK: ceilings

    func buildSuperCeiling() {
        let b = mall.building
        let cm = MatLib.tint(.ceiling, 0x9AA0A8), ct = plasterTile
        flo(0, b, y: 8.0, cm, tile: ct, down: true)
        let ceil = MatLib.get(.ceiling)
        for s in mall.stores where s.walled && s.kind != .foodCounter && s.kind != .foodCourt {
            let y = s.y + 4.5
            flo(0, s.rect, y: y, ceil, tile: ct, down: true)
            panelGrid(0, s.rect, y: y - 0.02, spacing: 4.0)
        }
        // snack bar: lower ceiling with wooden baffles and light panels
        if let fc = mall.stores.first(where: { $0.kind == .foodCourt }) {
            let y: Float = 5.3
            flo(0, fc.rect, y: y, ceil, tile: ct, down: true)
            panelGrid(0, fc.rect, y: y - 0.02, spacing: 6, pw: 2.6, pd: 1.2)
            let wood = MatLib.get(.woodDark)
            var x: Float = fc.rect.minX + 2
            while x < fc.rect.maxX - 1 {
                mesh(0, x).solid(V3(x - 0.07, y - 0.6, fc.rect.minZ + 0.3), V3(x + 0.07, y, fc.rect.maxZ - 0.3), wood, tile: 1.6)
                x += 3
            }
        }
    }

    /// The outer walls are 8 m: fill the gap above each exit door (the mall code stops at 6 m).
    func buildSuperHeaders() {
        for e in mall.exits {
            let c = e.door.center
            let lo = V3(e.door.minX, 6.0, c.y - 0.15), hi = V3(e.door.maxX, 8.0, c.y + 0.15)
            mesh(0, c.x).solid(lo, hi, plaster, tile: plasterTile, caps: false)
        }
    }

    // MARK: exterior: lot, sidewalks, painted lines, roof

    func buildSuperExterior() {
        let e = ext
        let site = mall.site, b = mall.building
        let grass = MatLib.get(.grass)
        e.quad(V3(-600, -0.07, 600), V3(600, -0.07, 600), V3(600, -0.07, -600), V3(-600, -0.07, -600), n: V3(0, 1, 0), grass, tile: 6)
        let asph = MatLib.get(.asphalt), at = MatLib.tile(.asphalt)
        func top(_ r: Rect, y: Float, _ m: SCNMaterial, tile: Float) {
            e.quad(V3(r.minX, y, r.maxZ), V3(r.maxX, y, r.maxZ), V3(r.maxX, y, r.minZ), V3(r.minX, y, r.minZ), n: V3(0, 1, 0), m, tile: tile)
        }
        for r in [Rect(site.minX, site.minZ, site.maxX, b.minZ), Rect(site.minX, b.maxZ, site.maxX, site.maxZ),
                  Rect(site.minX, b.minZ, b.minX, b.maxZ), Rect(b.maxX, b.minZ, site.maxX, b.maxZ)] {
            top(r, y: -0.03, asph, tile: at)
        }
        let walk = MatLib.get(.sidewalk), wt = MatLib.tile(.sidewalk)
        for r in [Rect(-68, 35, 68, 41), Rect(-68, -41, 68, -35), Rect(-68, -35, -62, 35), Rect(62, -35, 68, 35), Rect(44, -46, 58, -41)] {
            top(r, y: 0.0, walk, tile: wt)
        }
        let paint = MatLib.color(0xE6E6DC, rough: 0.8)
        let ylw = MatLib.color(0xE8C020, rough: 0.8)
        // stall lines (two back-to-back double rows), none across the pedestrian lanes in front of the doors
        for (z0, z1) in [(Float(46.1), Float(56.9)), (63.7, 74.5)] {
            var x: Float = -82.5
            while x <= 84 {
                if abs(x + 28) > 5.8 && abs(x - 28) > 5.8 { top(Rect(x - 0.06, z0, x + 0.06, z1), y: -0.012, paint, tile: 2) }
                x += 3
            }
            top(Rect(-84, (z0 + z1) / 2 - 0.05, 84, (z0 + z1) / 2 + 0.05), y: -0.012, paint, tile: 2)
        }
        // zebra crossings in front of both entrances, across both drive lanes
        for xc: Float in [-28, 28] {
            for (za, zb) in [(Float(41.6), Float(45.6)), (57.1, 63.5)] {
                var k: Float = -2.6
                while k <= 2.6 { top(Rect(xc + k - 0.28, za, xc + k + 0.28, zb), y: -0.012, paint, tile: 2); k += 1.0 }
            }
        }
        // fire lane curb paint along the front sidewalk
        top(Rect(-62, 41, 62, 41.25), y: 0.002, ylw, tile: 2)
        // roof
        let roof = MatLib.tint(.concrete, 0x70737A), rt = MatLib.tile(.concrete)
        let y: Float = 8.4
        e.quad(V3(-62, y, 35), V3(62, y, 35), V3(62, y, -35), V3(-62, y, -35), n: V3(0, 1, 0), roof, tile: rt)
        let stone = MatLib.get(.stone)
        e.solid(V3(-62.3, y, -35.3), V3(62.3, y + 0.7, -34.8), stone, tile: 2)
        e.solid(V3(-62.3, y, 34.8), V3(62.3, y + 0.7, 35.3), stone, tile: 2)
        e.solid(V3(-62.3, y, -34.8), V3(-61.8, y + 0.7, 34.8), stone, tile: 2)
        e.solid(V3(61.8, y, -34.8), V3(62.3, y + 0.7, 34.8), stone, tile: 2)
    }
}
