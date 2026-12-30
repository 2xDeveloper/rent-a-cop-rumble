import Foundation
import simd

// Patrol car placement + where it may drive (the parking lot only: the building interior is blocked) + the car's
// shared geometry (collision circles, seats, doors) used by the host, every phone's driving model and the view.
// Mall.init appends one VehKind.patrolCar spawn per spot returned here (every map).
//
// Car local space: forward -z, right +x, origin on the ground midway between the axles (same as the car model file).
// Seats: 0 driver (front left), 1 front passenger, 2 rear left, 3 rear right (VehSnap.riders[i] sits in seat i + 1;
// the patrol car keeps zeros in riders as empty seats so nobody changes seats when someone else gets out).

enum MallCar {
    // MARK: - parking spots

    /// Patrol car parking spots (yaw = facing): one per map, right outside the security office in the lot.
    static func patrolCarSpots(_ m: Mall) -> [Spot] {
        var cands: [(V2, Float)]
        switch m.kind {
        case .mall: cands = [(V2(-71, 13.5), 0), (V2(-71, 20), 0), (V2(-71, -14), .pi)]
        case .supermarket: cands = [(V2(-56, 41), .pi / 2), (V2(-66, 30), 0), (V2(-40, 40.5), .pi / 2)]
        case .airport: cands = [(V2(-50, 27), .pi / 2), (V2(-80, 4), 0), (V2(-46, 31), .pi / 2)]
        }
        // generic fallback: around the first guard spawn, outside the building
        if let g = m.guardSpawns.first {
            let b = m.building
            let gp = V2(g.pos.x, g.pos.z)
            for d: Float in [8, 11, 14] {
                cands.append((V2(b.minX - d, clampf(gp.y, b.minZ + 3, b.maxZ - 3)), 0))
                cands.append((V2(clampf(gp.x, b.minX + 3, b.maxX - 3), b.maxZ + d), .pi / 2))
                cands.append((V2(clampf(gp.x, b.minX + 3, b.maxX - 3), b.minZ - d), .pi / 2))
                cands.append((V2(b.maxX + d, clampf(gp.y, b.minZ + 3, b.maxZ - 3)), 0))
            }
        }
        for (p, yaw) in cands where fits(m, p, yaw: yaw) && clearOfSolids(m, p, yaw: yaw, margin: 0.35) {
            return [Spot(pos: V3(p.x, 0, p.y), yaw: yaw, level: 0)]
        }
        return []
    }

    // MARK: - body shape

    /// Collision circle centers (front, rear) for a car at `p` facing `yaw`.
    @inline(__always) static func circles(_ p: V2, yaw: Float) -> (V2, V2) {
        let f = fwd2(yaw) * Tune.carCircleOffset
        return (p + f, p - f)
    }

    /// The whole car body is in the lot: both circles outside the building and inside the site.
    static func fits(_ m: Mall, _ p: V2, yaw: Float) -> Bool {
        let (a, b) = circles(p, yaw: yaw)
        return circleOK(m, a) && circleOK(m, b)
    }

    @inline(__always) private static func circleOK(_ m: Mall, _ c: V2) -> Bool {
        let r = Tune.carRadius
        return m.site.contains(c, inset: r) && !m.building.inflated(r).contains(c)
    }

    /// Pushes a body circle out of the building footprint and back inside the site. Returns the push.
    @discardableResult
    static func blockOut(_ m: Mall, _ c: inout V2, radius r: Float) -> V2 {
        let start = c
        let b = m.building.inflated(r + 0.02)
        if b.contains(c) {
            let l = c.x - b.minX, rr = b.maxX - c.x, t = c.y - b.minZ, bt = b.maxZ - c.y
            let mn = min(l, rr, t, bt)
            if mn == l { c.x = b.minX } else if mn == rr { c.x = b.maxX } else if mn == t { c.y = b.minZ } else { c.y = b.maxZ }
        }
        let s = m.site
        c.x = clampf(c.x, s.minX + r, s.maxX - r)
        c.y = clampf(c.y, s.minZ + r, s.maxZ - r)
        return c - start
    }

    /// True when no level-0 solid (parked cars, lamps, columns...) overlaps the car body (+ margin). Slow: setup only.
    static func clearOfSolids(_ m: Mall, _ p: V2, yaw: Float, margin: Float) -> Bool {
        let (a, b) = circles(p, yaw: yaw)
        let r = Tune.carRadius + margin
        for s in m.solids where s.level == 0 && s.y0 < Mall.floorY[0] + 1.6 {
            for c in [a, b] {
                let q = s.rect.clamp(c)
                if simd_length(c - q) < r { return false }
            }
        }
        return true
    }

    /// Point (x, z) in car-local space (forward -z, right +x) -> world (x, z).
    @inline(__always) static func toWorld(_ p: V2, yaw: Float, local l: V2) -> V2 {
        p + right2(yaw) * l.x - fwd2(yaw) * l.y
    }
    /// World (x, z) -> car-local (x right, z back).
    @inline(__always) static func toLocal(_ p: V2, yaw: Float, world w: V2) -> V2 {
        let d = w - p
        return V2(simd_dot(d, right2(yaw)), -simd_dot(d, fwd2(yaw)))
    }

    // MARK: - seats + doors (local space; the pivots of an installed car model override them)

    /// Hips point of each seat (x, y above the car origin, z).
    static let seatHips: [V3] = [V3(-0.38, 0.8, 0.163), V3(0.38, 0.8, 0.163), V3(-0.42, 0.82, 1.063), V3(0.42, 0.82, 1.063)]
    /// First-person eye of each seat.
    static let seatEye: [V3] = [V3(-0.38, 1.38, 0.13), V3(0.38, 1.38, 0.13), V3(-0.42, 1.4, 1.03), V3(0.42, 1.4, 1.03)]
    /// Standing points just outside each door (enter / exit).
    static let doors: [V2] = [V2(-1.38, 0.11), V2(1.38, 0.11), V2(-1.38, 1.06), V2(1.38, 1.06)]
    /// Steering wheel center, its tilt (rad, rim top leans toward the dash) and rim radius.
    static let wheelCenter = V3(-0.38, 1.0, -0.177)
    static let wheelTilt: Float = 1.13
    static let wheelRadius: Float = 0.19
    /// Steering wheel turns (rad) at full steering input.
    static let wheelTurns: Float = 2.4

    /// World floor point under a seat (riders' CharSnap.pos) for a car at `p` facing `yaw`.
    static func seatWorld(_ p: V3, yaw: Float, seat: Int) -> V3 {
        let s = seatHips[max(0, min(3, seat))]
        let w = toWorld(V2(p.x, p.z), yaw: yaw, local: V2(s.x, s.z))
        return V3(w.x, p.y, w.y)
    }

    /// RIDE / DRIVE reach for a person at `q` (ContextFinder scale: <= 2.2 = in reach). Within Tune.carEnterRange of the
    /// body AND Tune.carEnterCenter of the center (the host checks 2.9 m to the center), else far.
    static func enterDistance(_ v: VehSnap, _ q: V3) -> Float {
        let c = dist2(v.pos, q)
        if c > Tune.carEnterCenter { return 99 }
        return bodyDistance(V2(v.pos.x, v.pos.z), yaw: v.yaw, to: V2(q.x, q.z)) * (2.15 / Tune.carEnterRange)
    }

    /// A patrol car seat is free (driver or one of the 3 passenger seats; zeros in riders are empty seats).
    static func hasFreeSeat(_ v: VehSnap) -> Bool {
        if v.driver == 0 { return true }
        var taken = 0
        for r in v.riders where r != 0 { taken += 1 }
        return taken < Tune.carSeats - 1
    }

    /// Distance from a point to the car body outline (0 inside).
    static func bodyDistance(_ p: V2, yaw: Float, to q: V2) -> Float {
        let l = toLocal(p, yaw: yaw, world: q)
        let dx = max(0, abs(l.x) - Tune.carHalfWidth), dz = max(0, abs(l.y) - Tune.carHalfLength)
        return sqrt(dx * dx + dz * dz)
    }

    // MARK: - bot cruise loop

    private static var routes: [MapKind: [V2]] = [:]
    private static let routeLock = NSLock()

    /// A clear loop around the building (bots cruising, the -drive demo). Computed once per map (needs the spatial index).
    static func cruiseRoute(_ m: Mall) -> [V2] {
        routeLock.lock(); defer { routeLock.unlock() }
        if let r = routes[m.kind] { return r }
        var best: [V2] = []
        var bestBad = Int.max
        for d: Float in [7, 9, 5.5, 11, 13, 16] {
            let b = m.building.inflated(d)
            let c: Float = min(6, d * 0.8)
            let pts = [V2(b.minX + c, b.minZ), V2(b.maxX - c, b.minZ), V2(b.maxX, b.minZ + c), V2(b.maxX, b.maxZ - c),
                       V2(b.maxX - c, b.maxZ), V2(b.minX + c, b.maxZ), V2(b.minX, b.maxZ - c), V2(b.minX, b.minZ + c)]
                .map { V2(clampf($0.x, m.site.minX + 3, m.site.maxX - 3), clampf($0.y, m.site.minZ + 3, m.site.maxZ - 3)) }
            var bad = 0
            for i in 0..<pts.count {
                let a = pts[i], e = pts[(i + 1) % pts.count]
                let n = max(1, Int(simd_length(e - a) / 2))
                for k in 0...n {
                    var q = a + (e - a) * (Float(k) / Float(n))
                    let q0 = q
                    m.pushOut(&q, level: 0, y: 0, height: 1.5, radius: 1.3)
                    if simd_length(q - q0) > 0.01 || !fits(m, q0, yaw: yawOf(e - a)) { bad += 1 }
                }
            }
            if bad < bestBad { bestBad = bad; best = pts }
            if bad == 0 { break }
        }
        routes[m.kind] = best
        return best
    }
}
