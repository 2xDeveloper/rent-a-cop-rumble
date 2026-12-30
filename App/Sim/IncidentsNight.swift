import Foundation
import simd

// Night callouts (after 8:30 PM from shift 2, IncFlags.scary, at most Tune.scaryMax at once):
//   lightsOut    a floor goes dark (World.lights bit), a hooded figure stands in the dark and creeps closer while
//                nobody looks, bolts when seen; FIX "BREAKER" at the floor's panel brings the lights back (resolves).
//                Caught = a prankster teen filming for his channel.
//   mannequin    a mannequin that wasn't there; it moves when nobody is looking; get close = JUMP SCARE: a
//                performance artist, who puts his own hands behind his back.
//   restroomCry  crying from a closed restroom; inside a kid jumps out ("BOO!" - hide and seek since 7 PM); HELP ->
//                bring him to the Info Desk like a lost kid.

extension Incidents {
    // MARK: lights out

    static func beginLightsOut(_ w: World) -> Incident? {
        let m = w.mall
        let panels = m.panels.filter { p in w.lights & (1 << UInt8(max(0, min(2, p.level)))) == 0 }
        guard let panel = w.rng.pick(panels) else { return nil }
        let lv = max(0, min(2, panel.level))
        let inc = w.newIncident(.lightsOut, at: panel.pos, level: lv, timeLeft: 110)
        inc.flags.insert(.scary)
        inc.store = IK.nearestStore(w, level: lv, p: xz(panel.pos))
        w.lights |= UInt8(1) << UInt8(lv)
        w.emit(.lightsOut, pos: panel.pos, value: Int32(1 << lv))
        // the figure: somewhere in the dark, away from the panel and the guards
        var spot: V3? = nil
        for _ in 0..<16 {
            guard let n = IK.randomWalkNode(w, level: lv) else { break }
            let p = m.nav[n].pos
            let d = dist2(p, panel.pos)
            if d < 10 || d > 34 { continue }
            if IK.nearestGuard(w, to: p, within: 12) != nil { continue }
            spot = p
            break
        }
        if spot == nil, let n = IK.randomWalkNode(w, level: lv) { spot = m.nav[n].pos }
        if let p = spot {
            let f = IK.person(w, inc, .figure, at: p, level: lv, yaw: yawOf(V2(panel.pos.x - p.x, panel.pos.z - p.z)), suspect: false)
            f.ai.script = 0
            f.ai.timer = 1
            f.ai.speedMul = 1
        }
        announce(w, inc, "disp.lightsOut")
        return inc
    }

    /// Lights back on that floor (FIX at the breaker, timeout, cleanup).
    static func lightsBack(_ w: World, _ i: Incident) {
        let b = UInt8(1) << UInt8(max(0, min(2, i.level)))
        guard w.lights & b != 0 else { return }
        // another lights-out incident on the same floor keeps it dark
        if w.incidents.contains(where: { $0 !== i && $0.kind == .lightsOut && $0.state == .active && $0.level == i.level }) { return }
        w.lights &= ~b
        w.emit(.lightsOn, pos: i.pos, value: Int32(b))
    }

    static func stepLightsOut(_ w: World, _ i: Incident, _ dt: Float) {
        let fig = IK.suspects(w, i).first { $0.arch == .figure }
        if IK.get(i, "fixed") >= 1 {
            lightsBack(w, i)
            let g = w.guardChar(slot: IK.creditSlot(w, i))
            w.popup("pop.lightsOn", at: i.pos, style: 2)
            IK.update(w, i, "upd.lightsOn")
            IK.resolve(w, i, by: g, at: i.pos)
            if let f = fig, !isDone(f), f.pose == .stand { IK.bolt(w, i, f, key: "bark.figure") }
            return
        }
        guard let f = fig else { return }
        if IK.arrested(w, i, f) {
            w.popup("pop.prankster", at: f.pos, style: 2)
            w.bark(f, "bark.figureCaught")
            f.ai.barkCD = 4
            return
        }
        if isDone(f) { return }
        if CalloutKit.knocked(f) {
            if f.ai.once & 4 == 0 { f.ai.once |= 4; w.bark(f, "bark.figureCaught"); f.ai.barkCD = 4 }
            f.wish = .zero
            return
        }
        guard f.pose == .stand else { f.wish = .zero; return }
        if f.ai.script == 90 {
            // running through the dark to somewhere else on the floor, then lurking again
            let node = Int(IK.get(i, "flee", -1))
            if node < 0 || IK.goTo(w, f, node: node, speed: 5.0, dt: dt) {
                f.ai.script = 0
                f.ai.timer = 1.5
                f.flags.remove(.fleeing)
                i.vars["flee"] = -1
            }
            return
        }
        // lurking: stands still, faces the nearest guard, creeps closer while nobody looks
        f.ai.timer -= dt
        let near = IK.nearestGuard(w, to: f.pos, within: 30)
        if let (g, d) = near {
            f.yaw = turnToward(f.yaw, yawOf(V2(g.pos.x - f.pos.x, g.pos.z - f.pos.z)), 3 * dt)
            if d < 2.4 {
                if f.ai.once & 1 == 0 {
                    f.ai.once |= 1
                    w.emit(.jumpScare, a: f.id, pos: f.eye)
                    w.bark(f, "bark.figure")
                    f.ai.barkCD = 3
                }
                figureFlee(w, i, f)
                return
            }
            let seen = CalloutKit.watched(w, f, within: 11)
            if seen {
                f.ai.t3 += dt
                if f.ai.t3 > 0.7 { figureFlee(w, i, f); return }
                f.wish = .zero
                return
            }
            f.ai.t3 = 0
            if d > 6 && IK.canSee(w, g, f) {
                let dv = V2(g.pos.x - f.pos.x, g.pos.z - f.pos.z) / d
                f.wish = dv * 0.7
            } else {
                f.wish = .zero
            }
        } else {
            f.wish = .zero
        }
        if f.ai.timer <= 0 {
            f.ai.timer = w.rng.range(7, 12)
            AI.bark(w, f, "bark.figure", chance: 0.5)
        }
    }

    private static func figureFlee(_ w: World, _ i: Incident, _ f: Char) {
        var best = -1
        var bd: Float = -1
        for _ in 0..<8 {
            guard let n = IK.randomWalkNode(w, level: f.level) else { break }
            let p = w.mall.nav[n].pos
            let gd = IK.nearestGuard(w, to: p, within: 60)?.1 ?? 60
            let d = gd - abs(dist2(p, f.pos) - 22) * 0.3
            if d > bd { bd = d; best = n }
        }
        guard best >= 0 else { return }
        i.vars["flee"] = Float(best)
        AIMove.clearPath(f)
        f.ai.script = 90
        f.flags.insert(.fleeing)
        f.flags.insert(.suspect)
        i.spotted = true
        if f.ai.once & 2 == 0 { f.ai.once |= 2; IK.update(w, i, "upd.figureRun") }
    }

    // MARK: the mannequin that moved

    static func beginMannequin(_ w: World) -> Incident? {
        guard let (p, lv, si) = facadeSpot(w, prefer: [.clothing, .shoes, .anchor]) else { return nil }
        let s = w.mall.stores[si]
        let inc = w.newIncident(.mannequin, at: p, level: lv, timeLeft: 100)
        inc.flags.insert(.scary)
        inc.store = si
        var q = xz(p) + s.facing * 1.6
        w.mall.pushOut(&q, level: lv, y: s.y, radius: 0.4)
        var yaw = yawOf(s.facing)
        if let office = MallLot.officeDoor(w.mall) { yaw = yawOf(office - q) }
        let c = IK.person(w, inc, .mannequin, at: v3(q, s.y), level: lv, yaw: yaw, suspect: false)
        c.ai.timer = 3
        c.setAct(.none)
        inc.pos = c.pos
        announce(w, inc, "disp.mannequin")
        return inc
    }

    static func stepMannequin(_ w: World, _ i: Incident, _ dt: Float) {
        guard let c = IK.mainSuspect(w, i) else { IK.fail(w, i); return }
        if isDone(c) { return }
        if c.ai.once & 8 != 0 {
            // revealed: "BOO" (arms up), a bow, then he puts his own hands behind his back and the callout is done
            c.wish = .zero
            c.ai.t3 += dt
            if c.pose == .stand && c.ai.t3 > 1.6 && c.act == .handsUp { c.setAct(.shrug) }
            if c.pose == .stand && c.ai.t3 > 3.2 {
                c.setPose(.cuffed)
                c.cb.cuffed = true
                let g = CalloutKit.blame(w, c)
                if let g = g { w.emit(.cuff, a: g.id, b: c.id, pos: c.pos); i.vars["by"] = Float(g.slot) }
                AI.bark(w, c, "bark.mannequinCuff", chance: 1)
                c.ai.script = 101
                IK.send(w, c)
                IK.resolve(w, i, by: g, at: c.pos)
            } else if c.ai.t3 > 12 {
                IK.resolve(w, i, by: CalloutKit.blame(w, c), at: c.pos)      // knocked out cold: done anyway
            }
            return
        }
        if CalloutKit.knocked(c) || c.pose == .stagger { reveal(w, i, c, jump: false); return }
        if let (g, d) = IK.nearestGuard(w, to: c.pos, within: 1.9), abs(g.pos.y - c.pos.y) < 2 {
            _ = d
            reveal(w, i, c, jump: true)
            return
        }
        c.wish = .zero
        IK.syncPos(w, i, c)
        guard c.pose == .stand else { return }
        // it only moves when nobody is looking
        c.ai.timer -= dt
        if c.ai.timer > 0 { return }
        c.ai.timer = w.rng.range(1.6, 3.2)
        if CalloutKit.watched(w, c, within: 45) { return }
        guard let (g, d) = IK.nearestGuard(w, to: c.pos, within: 40), d > 3.2 else { return }
        let dv = V2(g.pos.x - c.pos.x, g.pos.z - c.pos.z) / max(d, 0.01)
        let step = min(2.2, d - 3.0)
        var np = xz(c.pos) + dv * step
        w.mall.pushOut(&np, level: c.level, y: c.pos.y, radius: 0.35)
        guard !w.mall.occBlocked(c.level, np), w.mall.segmentClear(c.level, xz(c.pos), np) else { return }
        c.pos = v3(np, c.pos.y)
        c.vel = .zero
        c.yaw = yawOf(dv)
        w.emit(.mannequinMove, a: c.id, pos: c.pos)
    }

    private static func reveal(_ w: World, _ i: Incident, _ c: Char, jump: Bool) {
        c.ai.once |= 8
        c.ai.t3 = 0
        if jump {
            w.emit(.jumpScare, a: c.id, pos: c.eye)
            if c.pose == .stand {
                c.setAct(.handsUp)                                      // BOO
                if let (g, _) = IK.nearestGuard(w, to: c.pos, within: 3) { c.yaw = yawOf(V2(g.pos.x - c.pos.x, g.pos.z - c.pos.z)) }
            }
        }
        w.bark(c, "bark.mannequinReveal")
        c.ai.barkCD = 4
        IK.update(w, i, "upd.mannequinReveal")
        w.popup("pop.artist", at: c.pos, style: 2)
        i.spotted = true
        if let g = CalloutKit.blame(w, c) { i.vars["by"] = Float(g.slot); w.aiw.lastTouch[c.id] = g.id }
    }

    // MARK: crying in the restroom

    static func beginRestroomCry(_ w: World) -> Incident? {
        let idx = AIIndex.d
        guard let ri = w.rng.pick(idx.restrooms) else { return nil }
        let s = w.mall.stores[ri]
        var p = s.world(u: 0, v: min(s.depth - 1.2, 6))
        if w.mall.occBlocked(s.level, p) { p = s.doorIn }
        let inc = w.newIncident(.restroomCry, at: v3(s.doorOut, s.y), level: s.level, timeLeft: 115)
        inc.flags.insert(.scary)
        inc.store = ri
        let kid = IK.person(w, inc, .kid, at: v3(p, s.y), level: s.level, yaw: yawOf(s.doorIn - p), suspect: false)
        kid.setPose(.crouch)
        kid.setAct(.cry)
        kid.ai.timer = 2
        announce(w, inc, "disp.restroomCry")
        return inc
    }

    static func stepRestroomCry(_ w: World, _ i: Incident, _ dt: Float) {
        guard let k = IK.mainSuspect(w, i) else { IK.fail(w, i); return }
        if !i.spotted {
            k.wish = .zero
            if k.pose == .stand { k.setPose(.crouch) }
            k.ai.timer -= dt
            if k.ai.timer <= 0 {
                k.ai.timer = w.rng.range(5, 8)
                w.emit(.cry, a: k.id, pos: k.eye)
                AI.bark(w, k, "bark.restroomCry", chance: 1)
            }
            if let (g, d) = IK.nearestGuard(w, to: k.pos, within: 2.8), d < 1.8 || IK.canSee(w, g, k) {
                i.spotted = true
                k.setPose(.stand)
                k.setAct(.wave)
                k.yaw = yawOf(V2(g.pos.x - k.pos.x, g.pos.z - k.pos.z))
                w.emit(.jumpScare, a: k.id, pos: k.eye)
                w.bark(k, "bark.restroomBoo")
                k.ai.barkCD = 4
                IK.update(w, i, "upd.restroomFound")
                IK.syncPos(w, i, k)
            }
            return
        }
        IK.syncPos(w, i, k)
        if k.ai.script == 2 { k.wish = .zero; return }
        guard k.pose == .stand else { k.wish = .zero; return }
        if k.ai.script == 1 {
            escortKid(w, i, k, dt)
            return
        }
        k.wish = .zero
        if k.act != .wave && k.act != .none { k.setAct(.none) }
    }

    /// A helped kid follows his guard to the Info Desk (same as the lost kid).
    static func escortKid(_ w: World, _ i: Incident, _ k: Char, _ dt: Float) {
        guard let g = w.char(k.ai.leader), g.pose != .gone, !g.remove else { kidDrop(k); return }
        let d = dist2(k.pos, g.pos)
        if d > 22 || abs(k.pos.y - g.pos.y) > 7 { k.ai.mood += dt } else { k.ai.mood = 0 }
        if k.ai.mood > 8 { kidDrop(k); return }
        k.hold = g.id
        AI.followLeader(w, k, dt: dt)
        k.ai.brain = .script
        let info = w.mall.infoDesk
        if k.level == 0 && g.level == 0 && (dist2(k.pos, info.pos) < 3.4 || dist2(g.pos, info.pos) < 3.0) {
            k.ai.script = 2
            k.flags.remove(.following)
            k.hold = 0
            k.wish = .zero
            k.setAct(.wave)
            w.emit(.kidReturned, a: g.id, b: k.id, pos: k.pos)
            w.popup("pop.kidHome", at: k.pos, style: 2)
            i.vars["by"] = Float(g.slot)
            IK.resolve(w, i, by: g, at: k.pos)
        }
    }
}
