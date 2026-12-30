import Foundation
import simd

// The parking lot outside the building (LOCKUP monster hunt, patrol car destinations, bots outside) + the fixed
// spots the night / detective side needs on every map (LOCK spots inside the exits, the security office + its CCTV
// desk, the exit the guards take for the "last walk to the cars").
// Mall.buildNav adds `navPoints` as NavKind.lot nodes (auto-connected like walk nodes on level 0). Nav.route never
// uses lot nodes as stepping stones unless the route starts or ends on one, so shoppers never wander outside.
// Everything here is computed from Mall data (same answer on every phone).

enum MallLot {
    /// Width of the lot band around the building that gets nav points (the action stays near the doors).
    static let band: Float = 26
    static let grid: Float = 6                  // <= the nav auto-connect radius (6.2)

    /// Outdoor nav points on level 0: a 6 m grid over the site band around the building (Mall.buildNav drops the
    /// ones inside parked cars / lamps).
    static func navPoints(_ m: Mall) -> [V2] {
        let area = Rect(max(m.site.minX + 2, m.building.minX - band), max(m.site.minZ + 2, m.building.minZ - band),
                        min(m.site.maxX - 2, m.building.maxX + band), min(m.site.maxZ - 2, m.building.maxZ + band))
        let keep = m.building.inflated(2.6)
        var out: [V2] = []
        var x = area.minX
        while x <= area.maxX {
            var z = area.minZ
            while z <= area.maxZ {
                let p = V2(x, z)
                if !keep.contains(p) { out.append(p) }
                z += grid
            }
            x += grid
        }
        // door aprons: a few points right outside every exit so the lot grid always links up with the exit nodes
        for e in m.exits {
            let side = V2(-e.facing.y, e.facing.x)
            for p in [e.outside + e.facing * 3.2, e.outside + e.facing * 3.2 + side * 3.6, e.outside + e.facing * 3.2 - side * 3.6,
                      e.outside + e.facing * 7.5] where m.site.contains(p, inset: 1) && !m.building.contains(p) {
                out.append(p)
            }
        }
        return out
    }

    /// Where the monster may appear: out in the lot, 26-44 m past the escape exit, never inside a car.
    static func monsterSpawns(_ m: Mall) -> [V2] {
        let e = escapeExit(m)
        guard e >= 0, e < m.exits.count else {
            return [V2((m.site.minX + m.site.maxX) * 0.5, m.site.minZ + 6), V2((m.site.minX + m.site.maxX) * 0.5, m.site.maxZ - 6)]
        }
        let x = m.exits[e]
        let side = V2(-x.facing.y, x.facing.x)
        var out: [V2] = []
        for d: Float in [30, 38, 26, 44] {
            for s: Float in [-18, 18, -9, 9, 0] {
                let p = x.outside + x.facing * (d - 10) + side * s
                if !m.site.contains(p, inset: 3) || m.building.inflated(6).contains(p) || m.occBlocked(0, p) { continue }
                out.append(p)
            }
        }
        if out.isEmpty { out.append(x.outside + x.facing * 6) }
        return out
    }

    /// Is this point outside the building (in the lot)?
    static func isOutside(_ m: Mall, _ p: V2) -> Bool { m.site.contains(p) && !m.building.contains(p) }

    /// The exit the guards use for the "last walk to the cars": nearest the patrol car, else nearest the security office.
    static func escapeExit(_ m: Mall) -> Int {
        guard !m.exits.isEmpty else { return -1 }
        var target = officeDoor(m) ?? V2(m.building.minX, 0)
        if let car = MallCar.patrolCarSpots(m).first { target = xz(car.pos) }
        var best = 0
        var bd = Float.greatestFiniteMagnitude
        for (i, x) in m.exits.enumerated() {
            let d = simd_length(x.outside - target)
            if d < bd { bd = d; best = i }
        }
        return best
    }

    /// Where a guard stands to LOCK exit i (just inside the doors, level 0).
    static func lockSpot(_ m: Mall, _ i: Int) -> V3 {
        guard i >= 0, i < m.exits.count else { return .zero }
        let x = m.exits[i]
        return v3(x.door.center - x.facing * 1.8, 0)
    }

    // MARK: security office

    static func office(_ m: Mall) -> Store? { m.stores.first { $0.kind == .security } }

    /// Inside the security office (level 0)?
    static func inOffice(_ m: Mall, _ p: V3) -> Bool {
        guard let s = office(m), p.y < 3 else { return false }
        return s.rect.contains(xz(p), inset: 0.35)
    }

    /// Just inside the security office door.
    static func officeDoor(_ m: Mall) -> V2? { office(m)?.doorIn }

    /// Middle of the security office floor (where bots run to hide).
    static func officeCenter(_ m: Mall) -> V3? {
        guard let s = office(m) else { return nil }
        return v3(s.world(u: 0, v: 6.5), s.y)
    }

    /// The CCTV desk (StoreLayout puts the security desk at u -3, v 10 on every map) and where to stand at it.
    static func cctvDesk(_ m: Mall) -> V3? {
        guard let s = office(m) else { return nil }
        return v3(s.world(u: -3, v: 10), s.y)
    }
    static func cctvStand(_ m: Mall) -> V3? {
        guard let s = office(m) else { return nil }
        return v3(s.world(u: -3, v: 11.3), s.y)
    }
}
