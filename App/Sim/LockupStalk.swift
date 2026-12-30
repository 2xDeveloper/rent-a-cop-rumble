import Foundation
import simd

// The monster's build-up before the hunt (host only; clients see it through the snapshot: pose,
// CharFlags.hiding = crouched / creeping, position). Dread first, then the chase:
//   0 HIDDEN  (0-1.5 s)  crouched behind the parked cars ~34 m out. No roar, no scare, no panic: a distant thud.
//   1 RISE    (1.5-3 s)  it stands up: the eyes ignite, the lamp above it dies (both client-side).
//   2 WATCH   (3-12 s)   it stands still facing the nearest guard. A HUMAN who keeps it in view for 1 s makes it duck:
//                        it crouches and creeps 5-8 m sideways behind a car while nobody looks, then stands (2x max).
//   3 STALK   (12 s -> Tune.monsterStalk)  it only moves while no human looks: crouched hops of 4-6 m from car to car
//                        toward the nearest guard, never closer than 9 m; watched = it stands up and freezes.
//   4 HUNT    the hunt (roar, charge, pounce, grab, throw). Starts at Tune.monsterStalk, or when an unwatched
//             guard comes within 8 m (a watched one within 4 m), it gets tased / shot / grabbed, a guard gets into
//             the patrol car, or one guard is left outside after others were out with him.
// Grabs are impossible before the HUNT. Bots never count as watchers (3 bots would freeze it forever in a solo game).
// Tune.monsterStalkOn = false = an instant hunt without the build-up (used by the tests).

extension LockupMonster {
    /// Called every tick while the monster stands and the stalk is not over. Returns false once it hunts.
    static func stalk(_ w: World, _ m: Char, dt: Float) -> Bool {
        w.aiw.lock.phaseT += dt
        let t = w.aiw.lock.phaseT
        w.aiw.lock.grabT = 999                                  // no grabs before the hunt
        w.aiw.lock.roarT = 999
        m.setAct(.none)
        var outside = 0
        for (_, id) in w.guards {
            guard let g = w.char(id), g.pose != .gone, g.level == 0, MallLot.isOutside(w.mall, xz(g.pos)), Lockup.isSafe(w, g) == nil else { continue }
            outside += 1
        }
        w.aiw.lock.maxOut = max(w.aiw.lock.maxOut, outside)
        if huntTrigger(w, m, outside: outside) { beginHunt(w, m, roar: true); return false }

        let target = LockupMonster.target(w, m)
        let crouched = m.flags.contains(.hiding)
        let seen: Bool
        switch w.aiw.lock.phase {
        case 2: seen = watched(w, m, within: Tune.monsterWatchRange, cone: Tune.monsterWatchCone, crouched: crouched)
        default: seen = watched(w, m, within: Tune.monsterStalkRange, cone: Tune.monsterStalkCone, crouched: crouched)
        }
        if seen { w.aiw.lock.unseenT = 0 } else { w.aiw.lock.unseenT += dt }
        m.wish = .zero

        switch w.aiw.lock.phase {
        case 0:
            // HIDDEN: crouched behind the cars
            m.flags.insert(.hiding)
            if t >= 1.5 { w.aiw.lock.phase = 1; m.flags.remove(.hiding) }
        case 1:
            // RISE: it stands up, the eyes ignite (client), it turns to the nearest guard
            face(m, target?.0, dt: dt)
            if t >= 3 { w.aiw.lock.phase = 2 }
        case 2:
            // WATCH: stands still and stares; a human who keeps it in view makes it drop behind a car
            if w.aiw.lock.moving {
                // it only creeps while nobody sees it (crouched: the cars hide it)
                let arrived = seen ? false : creep(w, m, dt: dt)
                if seen { w.aiw.lock.moveT += dt }
                if arrived || w.aiw.lock.moveT > 4.5 {
                    w.aiw.lock.moving = false
                    m.flags.remove(.hiding)                     // stands up again somewhere else
                    w.aiw.lock.watchT = 0
                }
            } else {
                face(m, target?.0, dt: dt)
                if seen { w.aiw.lock.watchT += dt }
                if w.aiw.lock.watchT > 1.0 && w.aiw.lock.ducks < 2, let g = target?.0, let p = duckGoal(w, m, from: g) {
                    w.aiw.lock.ducks += 1
                    w.aiw.lock.goal = p
                    w.aiw.lock.moving = true
                    w.aiw.lock.moveT = 0
                    m.flags.insert(.hiding)
                }
            }
            if t >= 12 && !w.aiw.lock.moving { w.aiw.lock.phase = 3 }
        default:
            // STALK: moves only while no human looks (crouched, car to car); watched = it stands up and freezes.
            // Waiting crouched behind a car and you look that way: it slowly stands up behind it (and freezes).
            let peek = !seen && !w.aiw.lock.moving && crouched
                && watched(w, m, within: Tune.monsterStalkRange, cone: Tune.monsterStalkCone, crouched: false)
            if seen || peek {
                w.aiw.lock.moving = false
                m.flags.remove(.hiding)
                face(m, target?.0, dt: dt)
            } else if w.aiw.lock.unseenT > 0.4 {
                m.flags.insert(.hiding)
                if !w.aiw.lock.moving, let g = target?.0, let p = hopGoal(w, m, toward: g) {
                    w.aiw.lock.goal = p
                    w.aiw.lock.moving = true
                    w.aiw.lock.moveT = 0
                }
                if w.aiw.lock.moving && (creep(w, m, dt: dt) || w.aiw.lock.moveT > 5) { w.aiw.lock.moving = false }
                if !w.aiw.lock.moving { face(m, target?.0, dt: dt) }
            } else {
                face(m, target?.0, dt: dt)
            }
        }
        return true
    }

    /// The stalk is over: roar (rumble, fringe, FOV punch and sparks on close phones) and hunt.
    static func beginHunt(_ w: World, _ m: Char, roar r: Bool) {
        guard w.aiw.lock.phase < 4 else { return }
        w.aiw.lock.phase = 4
        w.aiw.lock.moving = false
        m.flags.remove(.hiding)
        w.aiw.lock.grabT = 1.6                                   // the roar first
        w.aiw.lock.roarT = 7
        w.aiw.lock.pounceT = 2
        if r {
            roar(w, m, shake: true)
            w.emit(.jumpScare, a: m.id, pos: m.eye)
        }
    }

    /// HUNT triggers (see the header).
    static func huntTrigger(_ w: World, _ m: Char, outside: Int) -> Bool {
        if w.aiw.lock.phaseT >= w.aiw.lock.stalkFor { return true }
        for (_, id) in w.guards {
            guard let g = w.char(id), g.pose != .gone else { continue }
            if g.veh != 0, let v = w.vehicle(g.veh), v.kind == .patrolCar { return true }         // into the car: it goes
            guard g.level == 0, g.onFeet, MallLot.isOutside(w.mall, xz(g.pos)) else { continue }
            let d = dist2(g.pos, m.pos)
            if d < 4 { return true }
            if d < 8 && !sees(w, g, m, crouched: m.flags.contains(.hiding), cone: Tune.monsterStalkCone, range: 9) { return true }
        }
        // one guard left outside after others were out with him: it picks off the straggler
        if w.aiw.lock.phaseT > 8 && outside == 1 && w.aiw.lock.maxOut >= 2 { return true }
        return false
    }

    /// Does any HUMAN guard have it in view (cone around his look, line of sight)?
    static func watched(_ w: World, _ m: Char, within r: Float, cone: Float, crouched: Bool) -> Bool {
        for (slot, id) in w.guards where w.isHuman(slot: slot) {
            guard let g = w.char(id), g.pose == .stand else { continue }
            if sees(w, g, m, crouched: crouched, cone: cone, range: r) { return true }
        }
        return false
    }

    /// Guard g has the monster in view: inside his look cone, within range, nothing in the way. Standing, it is taller
    /// than the cars (only the building hides it); crouched, the parked cars hide it too.
    static func sees(_ w: World, _ g: Char, _ m: Char, crouched: Bool, cone: Float, range: Float) -> Bool {
        if abs(g.pos.y - m.pos.y) > 3 { return false }
        let a = xz(g.pos), b = xz(m.pos)
        let dv = b - a
        let d = simd_length(dv)
        if d > range { return false }
        if d > 0.5 && simd_dot(dv / d, fwd2(g.yaw)) < cos(cone) { return false }
        if crouched || !MallLot.isOutside(w.mall, a) { return w.mall.segmentClear(0, a, b, skipA: 0.4, skipB: 0.9) }
        let inner = w.mall.building.inflated(-0.4)
        let n = max(1, Int(d))
        for i in 1..<max(2, n) where inner.contains(a + dv * (Float(i) / Float(n))) { return false }
        return true
    }

    private static func face(_ m: Char, _ g: Char?, dt: Float) {
        guard let g = g else { return }
        let dv = V2(g.pos.x - m.pos.x, g.pos.z - m.pos.z)
        if simd_length(dv) > 0.3 { m.yaw = turnToward(m.yaw, yawOf(dv), 2 * dt) }
    }

    /// Creep toward lock.goal (crouched, Tune.monsterCreep). True on arrival.
    private static func creep(_ w: World, _ m: Char, dt: Float) -> Bool {
        w.aiw.lock.moveT += dt
        let goal = w.aiw.lock.goal
        if simd_length(goal - xz(m.pos)) < 0.7 || tooClose(w, xz(m.pos), margin: 0.3) { m.wish = .zero; return true }
        move(w, m, to: goal, speed: Tune.monsterCreep, dt: dt)
        return false
    }

    /// Something to hide behind right next to p (a parked car, a lamp)?
    private static let around: [V2] = [V2(1.6, 0), V2(-1.6, 0), V2(0, 1.6), V2(0, -1.6)]
    private static func coverNear(_ w: World, _ p: V2) -> Bool {
        for k in around where w.mall.occBlocked(0, p + k) { return true }
        return false
    }

    private static func okSpot(_ w: World, _ p: V2) -> Bool {
        MallLot.isOutside(w.mall, p) && w.mall.site.contains(p, inset: 2.5) && !w.mall.occBlocked(0, p)
            && !w.mall.building.inflated(4).contains(p)
    }

    private static func tooClose(_ w: World, _ p: V2, margin: Float = 1.2) -> Bool {
        for (_, id) in w.guards {
            if let g = w.char(id), g.pose != .gone, simd_length(xz(g.pos) - p) < Tune.monsterKeepOff + margin { return true }
        }
        return false
    }

    /// WATCH duck: 5-8 m sideways (relative to the guard), preferably where he can't see it crouched.
    static func duckGoal(_ w: World, _ m: Char, from g: Char) -> V2? {
        let mp = xz(m.pos)
        let dv = mp - xz(g.pos)
        let l = max(simd_length(dv), 0.1)
        let away = dv / l
        let side = V2(-away.y, away.x)
        var best: V2? = nil
        var bs = Float.greatestFiniteMagnitude
        for k in 0..<8 {
            let s: Float = (k % 2 == 0 ? 1 : -1) * w.rng.range(5, 8)
            let p = mp + side * s + away * w.rng.range(-1, 2)
            guard okSpot(w, p), !tooClose(w, p) else { continue }
            var score = w.rng.float()
            if w.mall.segmentClear(0, xz(g.pos), p, skipA: 0.4, skipB: 0.9) { score += 3 }   // he would still see it
            if !coverNear(w, p) { score += 1.5 }
            if score < bs { bs = score; best = p }
        }
        return best
    }

    /// STALK hop: 4-6 m closer to the guard (never within Tune.monsterKeepOff), preferably next to a car.
    static func hopGoal(_ w: World, _ m: Char, toward g: Char) -> V2? {
        let mp = xz(m.pos), gp = xz(g.pos)
        let d = simd_length(gp - mp)
        if d < Tune.monsterKeepOff + 1.5 { return nil }
        let dir = (gp - mp) / d
        let side = V2(-dir.y, dir.x)
        var best: V2? = nil
        var bs = Float.greatestFiniteMagnitude
        for _ in 0..<8 {
            let hop = min(w.rng.range(4, 6), d - Tune.monsterKeepOff)
            let p = mp + dir * hop + side * w.rng.range(-3, 3)
            guard okSpot(w, p), !tooClose(w, p) else { continue }
            var score = w.rng.float()
            if w.mall.segmentClear(0, gp, p, skipA: 0.4, skipB: 0.9) { score += 2.5 }       // in the open
            if !coverNear(w, p) { score += 1.5 }
            if score < bs { bs = score; best = p }
        }
        return best
    }
}
