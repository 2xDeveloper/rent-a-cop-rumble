import Foundation
import simd

// The parking-lot monster (Archetype.monster, 2.6 m): hunts the guards who are out in the lot, never comes inside.
// Prowls the lot at Tune.monsterWalk, charges at Tune.monsterRun (a sprinting guard just outruns it), grabs within
// Tune.monsterGrabRange, holds Tune.monsterGrabHold s, then throws (Tune.monsterThrowSpeed, the victim stays down
// Tune.monsterThrowDown s, stat monsterGrabs). Roars now and then (.roar + .panic). Tasers stun it (it shrugs off a
// knockdown fast), guards who grab it bounce off, it can't be cuffed. Muddy footprints on the asphalt.

enum LockupMonster {
    static func tick(_ w: World, _ i: Incident, dt: Float) {
        guard let m = w.char(w.aiw.lock.monster), !m.remove else { return }
        // the objective / GPS points at safety (the security office), not at the thing
        if let safe = MallLot.officeCenter(w.mall) { i.pos = safe; i.level = 0 } else { IK.syncPos(w, i, m) }
        w.aiw.lock.grabT = max(0, w.aiw.lock.grabT - dt)
        w.aiw.lock.roarT -= dt
        w.aiw.lock.pounceT = max(0, w.aiw.lock.pounceT - dt)
        footprints(w, m)
        // hit reactions
        if m.pose != m.ai.lastPose {
            switch m.pose {
            case .tased:
                w.aiw.lock.hits += 1
                w.emit(.monsterHit, a: m.id, b: w.aiw.lastTouch[m.id] ?? 0, pos: m.eye, value: 0)
                beginHunt(w, m, roar: false)                    // tased during the stalk = it hunts (roars it off)
            case .stagger, .down:
                if m.ai.lastPose == .stand {
                    w.aiw.lock.hits += 1
                    w.emit(.monsterHit, a: m.id, b: w.aiw.lastTouch[m.id] ?? 0, pos: m.eye, value: 1)
                    beginHunt(w, m, roar: true)                 // shot during the stalk = it hunts
                }
            case .held:
                beginHunt(w, m, roar: false)
            case .stand:
                if m.ai.lastPose == .getUp || m.ai.lastPose == .tased || m.ai.lastPose == .down { roar(w, m, shake: true) }
            default: break
            }
            m.ai.lastPose = m.pose
        }
        switch m.pose {
        case .held:
            // a guard tried to grab it: it shrugs him off (bounce)
            if let h = w.char(m.heldBy) {
                Combat.releaseGrips(w, m)
                m.setPose(.stand)
                let away = V2(h.pos.x - m.pos.x, h.pos.z - m.pos.z)
                let l = max(simd_length(away), 0.1)
                Combat.knockDown(w, h, by: m, impulse: V3(away.x / l * 6, 3.5, away.y / l * 6), time: 2.2)
                AI.bark(w, h, "bark.botMonster", chance: 0.6)
            } else {
                m.heldBy = 0
                m.setPose(.stand)
            }
            m.wish = .zero
            return
        case .down:
            m.cb.downTime = min(m.cb.downTime, 1.1)          // it doesn't stay down
            m.wish = .zero
            return
        case .tased:
            if m.poseT > 1.7 { m.setPose(.stand); m.flags.remove(.shocked) }   // ~2 s stun, then it roars it off (no fall)
            m.wish = .zero
            return
        case .stand:
            break
        default:
            m.wish = .zero
            return
        }
        // holding a victim: shake him, then throw
        if let v = Combat.holds(w, m) {
            m.wish = .zero
            w.aiw.lock.holdT += dt
            if m.act != .swipe { m.setAct(.swipe) }
            if w.aiw.lock.holdT >= Tune.monsterGrabHold {
                let f = throwDir(w, m)
                let vel = V3(f.x * Tune.monsterThrowSpeed, 5.2, f.y * Tune.monsterThrowSpeed)
                m.yaw = yawOf(f)
                Combat.release(w, m, throwVel: vel)
                v.cb.downTime = Tune.monsterThrowDown
                w.aiw.lock.tosses += 1
                w.emit(.monsterThrow, a: m.id, b: v.id, pos: v.pos, vec: vel)
                w.aiw.lock.grabT = 3.2
                w.aiw.lock.roarT = min(w.aiw.lock.roarT, 0.6)
            }
            return
        }
        w.aiw.lock.holdT = 0
        if m.act == .roar && m.actT < 1.5 { m.wish = .zero; return }
        if m.act == .swipe || m.act == .pounce, m.actT > 0.7 { m.setAct(.none) }
        if m.act == .roar { m.setAct(.none) }
        // never inside the building
        let e = w.aiw.lock.escape
        if !MallLot.isOutside(w.mall, xz(m.pos)) || m.level != 0 {
            if e >= 0 && e < w.mall.exits.count {
                let x = w.mall.exits[e]
                let out = x.outside + x.facing * 4
                let dv = out - xz(m.pos)
                let l = simd_length(dv)
                if w.mall.building.inflated(-1.5).contains(xz(m.pos)) || m.level != 0 {
                    m.pos = v3(out, 0); m.vel = .zero; m.level = 0; m.esc = -1
                    AIMove.clearPath(m)
                }
                m.wish = l > 0.1 ? dv / l * Tune.monsterWalk : .zero
            } else { m.wish = .zero }
            return
        }
        // the stalk first (hidden, rise, watch, stalk); the hunt below once it is over
        if w.aiw.lock.phase < 4 && stalk(w, m, dt: dt) { return }
        if w.aiw.lock.roarT <= 0 { roar(w, m, shake: false); return }
        // hunt
        if let (g, d) = target(w, m) {
            let dv = V2(g.pos.x - m.pos.x, g.pos.z - m.pos.z)
            if d < Tune.monsterGrabRange && w.aiw.lock.grabT <= 0 && abs(g.pos.y - m.pos.y) < 1.6 {
                m.yaw = yawOf(dv)
                if Combat.grab(w, m, target: g) {
                    w.aiw.lock.holdT = 0
                    w.aiw.lock.grabs += 1
                    m.setAct(.swipe)
                    w.emit(.monsterGrab, a: m.id, b: g.id, pos: g.eye)
                    w.emit(.jumpScare, a: m.id, pos: m.eye)
                    if g.slot >= 0 { Shift.stat(w, slot: g.slot, \.monsterGrabs) }
                    AI.bark(w, g, "bark.botMonster", chance: 0.8)
                    return
                }
                w.aiw.lock.grabT = 0.6
            }
            var speed = d < 34 ? Tune.monsterRun : Tune.monsterWalk * 1.5
            if g.pose == .down || g.pose == .getUp { speed = Tune.monsterWalk * 1.6 }       // it savors it
            if d > 2.6 && d < 5 && w.aiw.lock.pounceT <= 0 && g.onFeet {
                w.aiw.lock.pounceT = 5
                m.setAct(.pounce)
                speed = Tune.monsterRun * 1.25
            }
            move(w, m, to: xz(g.pos), speed: speed, dt: dt)
        } else {
            prowl(w, m, dt: dt)
        }
    }

    /// Nearest guard out in the lot who isn't already being thrown around or driving.
    static func target(_ w: World, _ m: Char) -> (Char, Float)? {
        var best: Char? = nil
        var bd: Float = 70
        for (_, id) in w.guards {
            guard let g = w.char(id), g.pose != .gone, g.veh == 0, g.heldBy == 0, g.level == 0 else { continue }
            if !MallLot.isOutside(w.mall, xz(g.pos)) { continue }
            if Lockup.isSafe(w, g) != nil { continue }
            let d = dist2(g.pos, m.pos) + (g.onFeet ? 0 : 6)
            if d < bd { bd = d; best = g }
        }
        if let b = best { return (b, dist2(b.pos, m.pos)) }
        return nil
    }

    /// Nobody outside: pace in front of the open doors, then press up to the glass and sniff (its eyes
    /// show through the glass, "It's sniffing the glass."): a slow sweep 2.2 m out from the doors, 4 m either side.
    static func prowl(_ w: World, _ m: Char, dt: Float) {
        let e = w.aiw.lock.escape
        guard e >= 0, e < w.mall.exits.count else { m.wish = .zero; return }
        let x = w.mall.exits[e]
        let side = V2(-x.facing.y, x.facing.x)
        let phase = Float(w.time * 0.12).truncatingRemainder(dividingBy: 2 * .pi)
        let p = x.door.center + x.facing * 2.2 + side * (sin(phase) * 4)
        if simd_length(p - xz(m.pos)) < 1.2 {
            m.wish = .zero
            m.yaw = turnToward(m.yaw, yawOf(-x.facing), 2 * dt)
            return
        }
        move(w, m, to: p, speed: Tune.monsterWalk, dt: dt)
    }

    /// Straight at it when the lot is clear, else along the lot nav (parked cars in the way).
    static func move(_ w: World, _ m: Char, to p: V2, speed: Float, dt: Float) {
        let d = simd_length(p - xz(m.pos))
        if d < 0.3 { m.wish = .zero; return }
        if w.mall.segmentClear(0, xz(m.pos), p) && !Nav.crossesLocked(w.mall, xz(m.pos), p) {
            AIMove.clearPath(m)
            m.wish = (p - xz(m.pos)) / d * speed
            return
        }
        m.ai.botRepath -= dt
        if m.ai.botRepath <= 0 || (m.ai.path.isEmpty && !m.ai.hasFinal) {
            m.ai.botRepath = 0.8
            if AIMove.planPos(w, m, to: p, level: 0) == -1 {
                m.wish = (p - xz(m.pos)) / d * speed
                return
            }
        }
        if AIMove.follow(w, m, speed: speed, dt: dt) { m.wish = (p - xz(m.pos)) / d * speed }
        if m.ai.stuck > 2 { AIMove.clearPath(m); m.ai.stuck = 0; m.ai.botRepath = 0 }
    }

    static func roar(_ w: World, _ m: Char, shake: Bool) {
        w.aiw.lock.roarT = w.rng.range(7, 11)
        m.wish = .zero
        m.setAct(.roar)
        w.emit(.roar, a: m.id, pos: m.eye, value: shake ? 1 : 0)
        w.emit(.panic, pos: m.pos, value: 30)
    }

    /// Throw away from the building (and away from the nearest parked car if it can).
    static func throwDir(_ w: World, _ m: Char) -> V2 {
        let f = fwd2(m.yaw)
        let c = w.mall.building.center
        var away = xz(m.pos) - c
        let l = simd_length(away)
        away = l > 0.1 ? away / l : f
        let d = simd_normalize(f + away * 0.8 + V2(0.0001, 0))
        return d
    }

    /// Muddy prints every ~1.5 m (a few, old ones fade out of the list).
    static func footprints(_ w: World, _ m: Char) {
        guard m.pose == .stand, m.speed > 0.6 else { return }
        if dist2(m.pos, w.aiw.lock.lastP) < 1.5 { return }
        w.aiw.lock.lastP = m.pos
        let side = right2(m.yaw) * (w.aiw.lock.stepD > 0 ? 0.22 : -0.22)
        w.aiw.lock.stepD = w.aiw.lock.stepD > 0 ? -1 : 1
        let p = V3(m.pos.x + side.x, Mall.floorY[0] + 0.01, m.pos.z + side.y)
        let d = w.newDecal(.muddyPrint, at: p, normal: V3(0, 1, 0), size: 0.5, amount: 1, level: 0)
        d.inc = 0
        let prints = w.decals.filter { $0.kind == .muddyPrint }
        if prints.count > 10, let old = prints.first { w.decals.removeAll { $0.id == old.id } }
    }

    /// The night is over: it walks off into the dark lot (then it's removed with the shift).
    static func leave(_ w: World, _ m: Char, dt: Float) {
        guard m.pose == .stand else { m.wish = .zero; return }
        if Combat.holds(w, m) != nil { Combat.release(w, m, throwVel: nil) }
        let away = xz(m.pos) - w.mall.building.center
        let l = max(simd_length(away), 0.1)
        m.wish = away / l * Tune.monsterWalk
        if !w.mall.site.contains(xz(m.pos) + away / l * 3, inset: 2) { m.wish = .zero }
    }
}
