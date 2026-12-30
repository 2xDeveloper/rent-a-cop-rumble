import SceneKit
import UIKit

// Shell: floors, ceilings, walls, slab fascia, atrium railings, columns, exterior ground, roof.

extension MallShellNode {
    /// The concourse walkway floor pieces of a level (the part of the slab that is not store floor).
    func walkRects(_ lv: Int) -> [Rect] {
        if lv == 0 { return [Rect(-64, -10, 52, 10), Rect(-4, -28, 4, -10), Rect(-4, 10, 4, 28)] }
        let x0: Float = lv == 2 ? -52 : -64
        return [Rect(x0, -10, 52, -4), Rect(x0, 4, 52, 10), Rect(x0, -4, -44, 4), Rect(44, -4, 52, 4),
                Rect(-30, -4, -24, 4), Rect(24, -4, 30, 4)]
    }

    func buildFloors() {
        let terr = MatLib.get(.terrazzo), tt = MatLib.tile(.terrazzo)
        for lv in 0..<3 {
            for r in walkRects(lv) { flo(lv, r, y: Mall.floorY[lv], terr, tile: tt) }
        }
        for s in mall.stores where s.kind != .foodCounter {
            flo(s.level, s.rect, y: s.y, MatLib.floorMat(for: s), tile: MatLib.floorTile(for: s))
        }
        // rubber entrance mats just inside each door
        let rubber = MatLib.color(0x1B1C1F, rough: 0.9)
        for e in mall.exits {
            let c = e.door.center - e.facing * 1.3
            let size = abs(e.facing.x) > 0.5 ? V2(2.4, e.door.d - 0.6) : V2(e.door.w - 0.6, 2.4)
            flo(0, Rect(center: c, size: size), y: 0.02, rubber, tile: 1)
        }
    }

    // MARK: ceilings

    func panelGrid(_ lv: Int, _ r: Rect, y: Float, spacing: Float = 4.0, pw: Float = 2.2, pd: Float = 0.8) {
        guard r.w > 2.5, r.d > 2.5 else { return }
        // per-level materials, every third panel on the "night" set that stays on after hours
        let day = MatLib.lightPanel(level: lv, night: false), night = MatLib.lightPanel(level: lv, night: true)
        let nx = max(1, Int(r.w / spacing)), nz = max(1, Int(r.d / spacing))
        for i in 0..<nx {
            for j in 0..<nz {
                let cx = r.minX + r.w * (Float(i) + 0.5) / Float(nx)
                let cz = r.minZ + r.d * (Float(j) + 0.5) / Float(nz)
                let panel = (i + j) % 3 == 0 ? night : day
                mesh(lv, cx).quad(V3(cx - pw / 2, y, cz - pd / 2), V3(cx + pw / 2, y, cz - pd / 2),
                                  V3(cx + pw / 2, y, cz + pd / 2), V3(cx - pw / 2, y, cz + pd / 2), n: V3(0, -1, 0), panel)
            }
        }
    }

    func buildCeilings() {
        let cm = MatLib.get(.ceiling), ct = plasterTile
        for lv in 0..<3 {
            let cy: Float = lv == 2 ? 18.0 : Mall.floorY[lv + 1] - 0.6
            for r in walkRects(lv == 2 ? 2 : 1) {
                flo(lv, r, y: cy, cm, tile: ct, down: true)
                panelGrid(lv, r, y: cy - 0.02, spacing: 4.0, pw: 2.2, pd: 0.9)
            }
        }
        for r in [Rect(-4, -28, 4, -10), Rect(-4, 10, 4, 28)] where mall.kind == .mall {
            flo(0, r, y: 4.5, cm, tile: ct, down: true)
            panelGrid(0, r, y: 4.48)
        }
        for s in mall.stores where s.kind != .foodCounter && s.kind != .foodCourt && s.walled {
            let big = s.kind == .anchor || s.kind == .cinema || s.kind == .arcade
            let y = s.y + (big ? 5.2 : 4.5)
            flo(s.level, s.rect, y: y, cm, tile: ct, down: true)
            panelGrid(s.level, s.rect, y: y - 0.02, spacing: big ? 5.0 : 4.0)
        }
        // food court: high ceiling with wooden baffles and light panels
        if let fc = mall.stores.first(where: { $0.kind == .foodCourt }) {
            let y = fc.y + 5.3
            flo(fc.level, fc.rect, y: y, cm, tile: ct, down: true)
            panelGrid(fc.level, fc.rect, y: y - 0.02, spacing: 6, pw: 2.6, pd: 1.2)
            let wood = MatLib.get(.woodDark)
            var x: Float = fc.rect.minX + 2
            while x < fc.rect.maxX - 1 {
                mesh(fc.level, x).solid(V3(x - 0.07, y - 0.6, fc.rect.minZ + 0.3), V3(x + 0.07, y, fc.rect.maxZ - 0.3), wood, tile: 1.6)
                x += 3
            }
        }
    }

    // MARK: walls

    func buildWalls() {
        let b = mall.building
        let brick = MatLib.get(.brick)
        var seen = Set<String>()
        func key(_ r: Rect, _ lv: Int) -> String { "\(lv):\(Int(r.minX * 10)):\(Int(r.minZ * 10)):\(Int(r.maxX * 10)):\(Int(r.maxZ * 10))" }
        for s in mall.solids where s.kind == .wall {
            let r = s.rect
            if !seen.insert(key(r, s.level)).inserted { continue }
            var inner: [SCNMaterial?] = [plaster, plaster, nil, nil, plaster, plaster]
            var outer: [SCNMaterial?] = [nil, nil, nil, nil, nil, nil]
            func ext(_ i: Int) { inner[i] = nil; outer[i] = brick }
            if r.minZ <= b.minZ + 0.01 && r.maxZ <= b.minZ + 0.5 { ext(5) }
            if r.maxZ >= b.maxZ - 0.01 && r.minZ >= b.maxZ - 0.5 { ext(4) }
            if r.minX <= b.minX + 0.01 && r.maxX <= b.minX + 0.5 { ext(1) }
            if r.maxX >= b.maxX - 0.01 && r.minX >= b.maxX - 0.5 { ext(0) }
            let m = mesh(s.level, r.center.x)
            m.box(V3(r.minX, s.y0, r.minZ), V3(r.maxX, s.y1, r.maxZ), inner, tile: plasterTile)
            if outer.contains(where: { $0 != nil }) {
                m.box(V3(r.minX, s.y0, r.minZ), V3(r.maxX, s.y1, r.maxZ), outer, tile: MatLib.tile(.brick))
            }
        }
        // entrance headers + wall above each door (the door gap is cut through the full height on L1)
        for e in mall.exits {
            let west = e.facing.x < -0.5
            let alongZ = abs(e.facing.x) > 0.5
            let c = e.door.center
            let lo: V3, hi: V3
            if alongZ { lo = V3(c.x - 0.2, 3.0, e.door.minZ); hi = V3(c.x + 0.2, 3.4, e.door.maxZ) }
            else { lo = V3(e.door.minX, 3.0, c.y - 0.2); hi = V3(e.door.maxX, 3.4, c.y + 0.2) }
            mesh(0, c.x).solid(lo, hi, dark, caps: true)
            if west { continue }
            let lo2: V3, hi2: V3
            if alongZ { lo2 = V3(c.x - 0.15, 3.4, e.door.minZ); hi2 = V3(c.x + 0.15, 6.0, e.door.maxZ) }
            else { lo2 = V3(e.door.minX, 3.4, c.y - 0.15); hi2 = V3(e.door.maxX, 6.0, c.y + 0.15) }
            var fi: [SCNMaterial?] = [nil, nil, nil, nil, nil, nil], fo = fi
            if alongZ {
                if e.facing.x > 0 { fi[1] = plaster; fo[0] = brick } else { fi[0] = plaster; fo[1] = brick }
            } else {
                if e.facing.y > 0 { fi[5] = plaster; fo[4] = brick } else { fi[4] = plaster; fo[5] = brick }
            }
            let m = mesh(0, c.x)
            m.box(lo2, hi2, fi, tile: plasterTile)
            m.box(lo2, hi2, fo, tile: MatLib.tile(.brick))
        }
    }

    // MARK: slab edges facing the atrium

    func buildFascia() {
        let mar = marbleM, tr = chrome
        for lv in 1...2 where lv < mall.levelCount {
            let y = Mall.floorY[lv]
            let yb = y - 0.6
            for v in mall.voids {
                let m = mesh(lv, v.center.x)
                // (a, b) along the edge, normal pointing into the void
                let edges: [(V2, V2, V3)] = [(V2(v.minX, v.minZ), V2(v.maxX, v.minZ), V3(0, 0, 1)),
                                             (V2(v.maxX, v.maxZ), V2(v.minX, v.maxZ), V3(0, 0, -1)),
                                             (V2(v.minX, v.maxZ), V2(v.minX, v.minZ), V3(1, 0, 0)),
                                             (V2(v.maxX, v.minZ), V2(v.maxX, v.maxZ), V3(-1, 0, 0))]
                for (a, b, n) in edges {
                    m.quad(V3(a.x, yb, a.y), V3(b.x, yb, b.y), V3(b.x, y, b.y), V3(a.x, y, a.y), n: n, mar, tile: 3)
                    let o = n * 0.012
                    m.quad(V3(a.x, y - 0.16, a.y) + o, V3(b.x, y - 0.16, b.y) + o, V3(b.x, y - 0.08, b.y) + o, V3(a.x, y - 0.08, a.y) + o, n: n, tr, tile: 3)
                    // underside lip so the slab reads as a slab from below
                    let lip = n * 0.0
                    m.quad(V3(a.x, yb, a.y) + lip, V3(b.x, yb, b.y) + lip, V3(b.x, yb, b.y) - n * 0.01, V3(a.x, yb, a.y) - n * 0.01, n: V3(0, -1, 0), dark)
                }
            }
        }
    }

    // MARK: railings (glass panels + chrome handrail + kick plate) from the railing solids

    func buildRailings() {
        let g = glass, ch = chrome, st = steel
        for s in mall.solids where s.kind == .railing {
            let r = s.rect
            let alongX = r.w >= r.d
            let len = alongX ? r.w : r.d
            if len < 0.3 { continue }
            let start = alongX ? r.minX : r.minZ
            let c = alongX ? r.center.y : r.center.x
            let y0 = s.y0
            let m = mesh(s.level, r.center.x)
            func P(_ t: Float, _ y: Float) -> V3 { alongX ? V3(t, y, c) : V3(c, y, t) }
            let n = max(1, Int(ceil(len / 1.9)))
            let nrm: V3 = alongX ? V3(0, 0, 1) : V3(1, 0, 0)
            for i in 0..<n {
                let t0 = start + len * Float(i) / Float(n) + 0.03
                let t1 = start + len * Float(i + 1) / Float(n) - 0.03
                m.quad(P(t0, y0 + 0.18), P(t1, y0 + 0.18), P(t1, y0 + 1.0), P(t0, y0 + 1.0), n: nrm, g, tile: 2)
            }
            for i in 0...n {
                let t = start + len * Float(i) / Float(n)
                let tt = min(max(t, start + 0.04), start + len - 0.04)
                let plo = alongX ? V3(tt - 0.035, y0, c - 0.035) : V3(c - 0.035, y0, tt - 0.035)
                let phi = alongX ? V3(tt + 0.035, y0 + 1.09, c + 0.035) : V3(c + 0.035, y0 + 1.09, tt + 0.035)
                m.solid(plo, phi, ch, tile: 1)
            }
            let hw: Float = 0.045
            let lo = alongX ? V3(start, y0 + 1.0, c - hw) : V3(c - hw, y0 + 1.0, start)
            let hi = alongX ? V3(start + len, y0 + 1.09, c + hw) : V3(c + hw, y0 + 1.09, start + len)
            m.solid(lo, hi, ch, tile: 1)
            let kw: Float = 0.07
            let klo = alongX ? V3(start, y0, c - kw) : V3(c - kw, y0, start)
            let khi = alongX ? V3(start + len, y0 + 0.17, c + kw) : V3(c + kw, y0 + 0.17, start + len)
            m.solid(klo, khi, st, tile: 1)
        }
    }

    // MARK: columns

    func buildColumns() {
        let mar = marbleM, st = steel
        let ring = MatLib.emissive(0xFFEBC8, intensity: 1.6)
        for d in mall.decor where d.kind == .column {
            let x = d.pos.x, z = d.pos.z
            let m = mesh(0, x)
            m.solid(V3(x - 0.4, 0, z - 0.4), V3(x + 0.4, 18, z + 0.4), mar, tile: 3, caps: false)
            for lv in 0..<3 {
                let y = Mall.floorY[lv]
                m.solid(V3(x - 0.46, y, z - 0.46), V3(x + 0.46, y + 0.22, z + 0.46), st, tile: 1)
                let top = lv == 2 ? 18.0 : y + 5.4
                m.solid(V3(x - 0.45, top - 0.22, z - 0.45), V3(x + 0.45, top, z + 0.45), st, tile: 1, caps: false)
                m.solid(V3(x - 0.43, y + 3.3, z - 0.43), V3(x + 0.43, y + 3.42, z + 0.43), ring, tile: 1, caps: false)
            }
        }
    }

    // MARK: exterior ground (parking lot, sidewalks, painted lines) + roof

    func buildExterior() {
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
        for r in [Rect(-71, -35, 83, -28), Rect(-71, 28, 83, 35), Rect(-71, -28, -64, 28), Rect(76, -28, 83, 28),
                  Rect(-78, -6, -71, 6), Rect(-4, -48, 4, -35), Rect(-4, 35, 4, 48), Rect(83, -6, 90, 6)] {
            top(r, y: 0.0, walk, tile: wt)
        }
        // parking lines
        let paint = MatLib.color(0xE6E6DC, rough: 0.8)
        var z: Float = -41.5
        while z <= 41.5 {
            if abs(z) > 4 {
                top(Rect(-90.7, z - 0.06, -85.4, z + 0.06), y: -0.012, paint, tile: 2)
                top(Rect(-82.7, z - 0.06, -77.3, z + 0.06), y: -0.012, paint, tile: 2)
            }
            z += 3
        }
        var x: Float = -57.5
        while x <= 69.5 {
            if abs(x) > 5 {
                top(Rect(x - 0.06, 39.5, x + 0.06, 44.6), y: -0.012, paint, tile: 2)
                top(Rect(x - 0.06, -44.6, x + 0.06, -39.5), y: -0.012, paint, tile: 2)
            }
            x += 3
        }
        // crosswalks in front of the north/south entrances
        for zc: Float in [-36.5, 36.5] {
            var k: Float = -3.0
            while k <= 3.0 { top(Rect(k - 0.3, zc - 1.2, k + 0.3, zc + 1.2), y: -0.012, paint, tile: 2); k += 1.0 }
        }
    }

    func buildRoof() {
        let e = ext
        let roof = MatLib.tint(.concrete, 0x6A6C72), rt = MatLib.tile(.concrete)
        let y: Float = 18.4
        for r in [Rect(-64, -28, 76, -4), Rect(-64, 4, 76, 28), Rect(-64, -4, -44, 4), Rect(44, -4, 76, 4)] {
            e.quad(V3(r.minX, y, r.maxZ), V3(r.maxX, y, r.maxZ), V3(r.maxX, y, r.minZ), V3(r.minX, y, r.minZ), n: V3(0, 1, 0), roof, tile: rt)
        }
        let stone = MatLib.get(.stone)
        // parapet around the building + curbs around the vault
        e.solid(V3(-64.3, y, -28.3), V3(76.3, y + 0.8, -27.8), stone, tile: 2)
        e.solid(V3(-64.3, y, 27.8), V3(76.3, y + 0.8, 28.3), stone, tile: 2)
        e.solid(V3(-64.3, y, -27.8), V3(-63.8, y + 0.8, 27.8), stone, tile: 2)
        e.solid(V3(75.8, y, -27.8), V3(76.3, y + 0.8, 27.8), stone, tile: 2)
        e.solid(V3(-44.5, 18.0, -4.5), V3(44.5, 18.9, -3.95), stone, tile: 2)
        e.solid(V3(-44.5, 18.0, 3.95), V3(44.5, 18.9, 4.5), stone, tile: 2)
        e.solid(V3(-44.5, 18.0, -3.95), V3(-43.95, 18.9, 3.95), stone, tile: 2)
        e.solid(V3(43.95, 18.0, -3.95), V3(44.5, 18.9, 3.95), stone, tile: 2)
    }
}
