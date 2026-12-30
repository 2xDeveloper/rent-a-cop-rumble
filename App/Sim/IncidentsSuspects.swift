import Foundation
import simd

// Incident kinds, part 1: shoplifter, pickpocket, fight, tagger, smasher, angry guest, fountain guy.
// Suspect scratch: c.ai.script = stage (0.. kind specific, 90 = bolting, 100/101 = arrested / being sent away),
// c.ai.timer / timer2 / mood = timers.

extension Incidents {
    static func isDone(_ c: Char) -> Bool { c.ai.script == 100 || c.ai.script == 101 }

    // MARK: shoplifter

    static func beginShoplifter(_ w: World) -> Incident? {
        let idx = AIIndex.d
        let cands = idx.shopStores.filter { w.mall.stores[$0].value >= 25 }
        guard let si = w.rng.pick(cands), let out = idx.doorOut[si], let spots = idx.browse[si], !spots.isEmpty else { return nil }
        let s = w.mall.stores[si]
        let inc = w.newIncident(.shoplifter, at: v3(s.doorIn, s.y), level: s.level, timeLeft: 100)
        inc.store = si
        let c = IK.person(w, inc, .thief, at: w.mall.nav[out].pos, level: s.level, yaw: yawOf(-s.facing))
        c.ai.cur = out
        inc.vars["node"] = Float(w.rng.pick(spots) ?? spots[0])
        announce(w, inc, "disp.shoplifter")
        return inc
    }

    static func stepShoplifter(_ w: World, _ i: Incident, _ dt: Float) {
        guard let c = IK.mainSuspect(w, i) else { IK.checkAll(w, i); if i.state == .active && i.suspects.isEmpty { IK.fail(w, i) }; return }
        if IK.arrested(w, i, c) { IK.checkAll(w, i); return }
        if isDone(c) { IK.checkAll(w, i); return }
        if i.spotted { IK.syncPos(w, i, c) }
        guard c.pose == .stand else { c.wish = .zero; return }
        let idx = AIIndex.d
        // a guard close enough with a clear line of sight spooks him once he has the goods
        if c.ai.script >= 1 && c.ai.script < 90 {
            c.ai.mood -= dt
            if c.ai.mood <= 0 {
                c.ai.mood = 0.25
                if let (g, _) = IK.nearestGuard(w, to: c.pos, within: 8), IK.canSee(w, g, c) { IK.bolt(w, i, c) }
            }
        }
        switch c.ai.script {
        case 0:
            if IK.goTo(w, c, node: Int(IK.get(i, "node")), speed: 1.5, dt: dt) {
                c.ai.script = 1
                c.ai.timer = 2.4
                c.setAct(.browse)
            }
        case 1:
            c.wish = .zero
            c.ai.timer -= dt
            if c.ai.timer <= 0 {
                c.flags.insert(.loot)
                _ = IK.giveProp(w, .lootBag, to: c)
                let v = w.mall.stores[max(0, i.store)].value
                i.vars["val"] = Float(v * (2 + w.rng.int(3)))
                c.setAct(.none)
                c.ai.script = 2
                AI.bark(w, c, "bark.thief", chance: 0.6)
            }
        case 2:
            if let out = idx.doorOut[i.store] {
                if IK.goTo(w, c, node: out, speed: 1.55, dt: dt) { thiefAtDoor(w, i, c) }
            } else { c.ai.script = 3 }
        case 3:
            if IK.runToExit(w, c, speed: 1.55, dt: dt) { IK.escape(w, i, c, stolen: Int(IK.get(i, "val", 120))) }
        default:
            c.setAct(.none)
            if IK.runToExit(w, c, speed: Tune.thiefRun, dt: dt) { IK.escape(w, i, c, stolen: Int(IK.get(i, "val", 120))) }
        }
    }

    private static func thiefAtDoor(_ w: World, _ i: Incident, _ c: Char) {
        if w.rng.chance(0.65) {
            w.emit(.alarm, pos: c.pos, value: Int32(i.store))
            IK.update(w, i, "upd.alarm")
            IK.bolt(w, i, c)
        } else {
            c.ai.script = 3
        }
    }

    // MARK: pickpocket

    static func beginPickpocket(_ w: World) -> Incident? {
        let lv = w.rng.chance(0.6) ? 0 : 1
        guard let node = IK.randomWalkNode(w, level: lv) else { return nil }
        let n = w.mall.nav[node]
        let inc = w.newIncident(.pickpocket, at: n.pos, level: lv, timeLeft: 80)
        inc.store = IK.nearestStore(w, level: lv, p: xz(n.pos))
        let c = IK.person(w, inc, .pickpocket, at: n.pos, level: lv, suspect: false)
        c.ai.cur = node
        c.ai.timer = 7
        announce(w, inc, "disp.pickpocket")
        return inc
    }

    static func stepPickpocket(_ w: World, _ i: Incident, _ dt: Float) {
        guard let c = IK.mainSuspect(w, i) else { IK.checkAll(w, i); if i.state == .active && i.suspects.isEmpty { IK.fail(w, i) }; return }
        if IK.arrested(w, i, c) { IK.checkAll(w, i); return }
        if isDone(c) { IK.checkAll(w, i); return }
        if i.spotted { IK.syncPos(w, i, c) }
        guard c.pose == .stand else { c.wish = .zero; return }
        if c.ai.script < 90 {
            c.ai.mood -= dt
            if c.ai.mood <= 0 {
                c.ai.mood = 0.3
                if IK.nearestGuard(w, to: c.pos, within: 10) != nil {
                    c.ai.script = 90
                    AIMove.clearPath(c)
                    c.flags.insert(.suspect)
                    c.flags.insert(.fleeing)
                    i.spotted = true
                    IK.update(w, i, "upd.spotted")
                    AI.bark(w, c, "bark.pickpocket", chance: 1)
                    return
                }
            }
        }
        if c.ai.script == 90 {
            if IK.runToExit(w, c, speed: Tune.thiefRun, dt: dt) { IK.escape(w, i, c) }
            return
        }
        // blend into the crowd
        if IK.goTo(w, c, node: Int(IK.get(i, "node", -1)), speed: Tune.npcWalk * 1.05, dt: dt) || IK.get(i, "node", -1) < 0 {
            if let n = IK.randomWalkNode(w, level: c.level), dist2(w.mall.nav[n].pos, c.pos) > 6 { i.vars["node"] = Float(n); AIMove.clearPath(c) }
        }
        c.ai.timer -= dt
        if c.ai.timer <= 0 {
            c.ai.timer = w.rng.range(11, 16)
            var victim: Char?
            var bd: Float = 2.6
            for o in w.chars where AI.isCrowd(o.arch) && o.pose == .stand && o.level == c.level {
                let d = dist2(o.pos, c.pos)
                if d < bd { bd = d; victim = o }
            }
            if let v = victim {
                let amt = 80 + w.rng.int(70)
                Shift.stolen(w, amt)
                c.flags.insert(.loot)
                w.popup("pop.wallet", at: v.pos, style: 1)
                if v.ai.barkCD <= 0 { w.bark(v, "bark.wallet"); v.ai.barkCD = 5 }
                if !i.spotted { i.pos = v.pos; i.level = v.level }
            } else {
                c.ai.timer = 2.5
            }
        }
    }

    // MARK: fight

    static func beginFight(_ w: World) -> Incident? {
        let lv = w.rng.chance(0.55) ? 0 : (w.rng.chance(0.6) ? 1 : 2)
        guard let node = IK.randomWalkNode(w, level: lv) else { return nil }
        let n = w.mall.nav[node]
        let inc = w.newIncident(.fight, at: n.pos, level: lv, timeLeft: 70)
        inc.store = IK.nearestStore(w, level: lv, p: xz(n.pos))
        var count = 2
        if w.team.shift >= 2 && w.rng.chance(0.5) { count += 1 }
        if w.team.shift >= 4 && w.rng.chance(0.5) { count += 1 }
        for k in 0..<min(4, count) {
            spawnBrawler(w, inc, center: n.pos, angle: Float(k) / Float(count) * 2 * .pi)
        }
        inc.vars["spread"] = 24
        // some 2-person fights are cases: once both are down / cuffed, INVESTIGATE who started it (Sim/Investigate.swift)
        if count == 2 && w.team.shift >= 2 && w.rng.chance(Tune.fightCaseChance), let first = inc.suspects.first {
            inc.vars["case"] = 1
            inc.vars["truth"] = Float(w.rng.chance(0.5) ? first : (inc.suspects.last ?? first))
        }
        announce(w, inc, "disp.fight")
        return inc
    }

    @discardableResult
    static func spawnBrawler(_ w: World, _ i: Incident, center: V3, angle: Float) -> Char {
        let p = center + V3(cos(angle) * 0.9, 0, sin(angle) * 0.9)
        let c = IK.person(w, i, .brawler, at: p, level: i.level, yaw: yawOf(V2(center.x - p.x, center.z - p.z)))
        c.setAct(.brawl)
        c.ai.timer = w.rng.range(0.3, 1.0)
        AI.bark(w, c, "bark.brawler", chance: 1)
        return c
    }

    static func stepFight(_ w: World, _ i: Incident, _ dt: Float) {
        if IK.get(i, "case") == 1 { Investigate.fightStep(w, i, dt); return }     // detective case
        let all = IK.suspects(w, i)
        var live: [Char] = []
        for b in all {
            if IK.arrested(w, i, b) { continue }
            if !isDone(b) { live.append(b) }
        }
        IK.checkAll(w, i)
        if i.state != .active { return }
        if live.isEmpty { return }
        var cx: Float = 0, cz: Float = 0
        for b in live { cx += b.pos.x; cz += b.pos.z }
        i.pos = V3(cx / Float(live.count), live[0].pos.y, cz / Float(live.count))
        i.level = live[0].level
        for b in live { fightTick(w, i, b, live: live, dt: dt) }
        // ignored fights grow
        if i.t > IK.get(i, "spread") && live.count < 4 && i.suspects.count < 4 {
            i.vars["spread"] = i.t + 22
            let b = spawnBrawler(w, i, center: i.pos, angle: w.rng.range(0, 2 * .pi))
            _ = b
            i.vars["n"] = IK.get(i, "n") + 1
            IK.update(w, i, "upd.fightSpread")
        }
    }

    static func fightTick(_ w: World, _ i: Incident, _ b: Char, live: [Char], dt: Float) {
        guard b.pose == .stand else { b.wish = .zero; return }
        b.ai.timer -= dt
        var tgt: Char?
        var td: Float = 99
        if let (g, gd) = IK.nearestGuard(w, to: b.pos, within: 2.4), g.pose == .stand || g.pose == .stagger,
           hashf(b.seed, UInt32(truncatingIfNeeded: w.tick / 45)) < 0.55 {
            tgt = g; td = gd
        } else {
            for o in live where o.id != b.id && (o.pose == .stand || o.pose == .stagger) {
                let d = dist2(o.pos, b.pos)
                if d < td { td = d; tgt = o }
            }
        }
        guard let t = tgt else {
            b.wish = .zero
            if b.act != .yell { b.setAct(.yell) }
            return
        }
        let dv = V2(t.pos.x - b.pos.x, t.pos.z - b.pos.z)
        let d = max(simd_length(dv), 0.01)
        b.wish = d > 1.35 ? dv / d * 1.9 : .zero
        if d <= 1.4 { b.yaw = turnToward(b.yaw, yawOf(dv), 12 * dt) }
        if d < Tune.punchRange - 0.2 && b.ai.timer <= 0 {
            b.ai.timer = w.rng.range(0.55, 1.15)
            b.yaw = yawOf(dv)
            b.pitch = atan2((t.pos.y + 1.2) - b.eye.y, max(d, 0.3))
            b.ai.botPunchSide ^= 1
            b.setAct(b.ai.botPunchSide == 0 ? .punchL : .punchR)
            Combat.punch(w, b, slap: w.rng.chance(0.15))
            AI.bark(w, b, "bark.brawler", chance: 0.08)
        } else if (b.act == .punchL || b.act == .punchR) && b.actT > 0.4 {
            b.setAct(.brawl)
        }
    }

    // MARK: tagger

    static func beginTagger(_ w: World) -> Incident? {
        let spots = w.mall.wallSpots
        guard let sp = w.rng.pick(spots) else { return nil }
        let inc = w.newIncident(.tagger, at: sp.pos, level: sp.level, timeLeft: 95)
        inc.store = sp.tag
        let c = IK.person(w, inc, .tagger, at: sp.pos, level: sp.level, yaw: sp.yaw)
        c.setAct(.spray)
        let f = fwd(sp.yaw)
        let d = w.newDecal(.graffiti, at: sp.pos + f * 0.55 + V3(0, 1.5, 0), normal: -f, size: 0.5, amount: 0.02, level: sp.level)
        d.inc = inc.id
        inc.vars["decal"] = Float(d.id)
        // old tags fade out of the list so the wall count stays sane
        let tags = w.decals.filter { $0.kind == .graffiti && $0.inc == 0 }
        if tags.count > 6, let old = tags.first { w.decals.removeAll { $0.id == old.id } }
        announce(w, inc, "disp.tagger")
        return inc
    }

    static func stepTagger(_ w: World, _ i: Incident, _ dt: Float) {
        guard let c = IK.mainSuspect(w, i) else { IK.checkAll(w, i); if i.state == .active && i.suspects.isEmpty { IK.fail(w, i) }; return }
        if IK.arrested(w, i, c) { IK.checkAll(w, i); return }
        if isDone(c) { IK.checkAll(w, i); return }
        let dec = w.decals.first { Float($0.id) == IK.get(i, "decal") }
        if i.spotted { IK.syncPos(w, i, c) }
        guard c.pose == .stand else { c.wish = .zero; return }
        if c.ai.script == 0 {
            c.wish = .zero
            if let d = dec {
                d.amount = min(1, d.amount + dt / 34)
                d.size = 0.5 + d.amount * 1.9
                i.progress = d.amount
                if d.amount >= 1 {
                    d.inc = 0
                    IK.update(w, i, "upd.graffitiDone")
                    IK.bolt(w, i, c, key: "bark.tagger")
                    return
                }
            }
            if c.act != .spray { c.setAct(.spray) }
            c.ai.timer -= dt
            if c.ai.timer <= 0 {
                c.ai.timer = 2.2
                w.emit(.spray, a: c.id, pos: c.eye)
                AI.bark(w, c, "bark.tagger", chance: 0.2)
            }
            c.ai.mood -= dt
            if c.ai.mood <= 0 {
                c.ai.mood = 0.3
                if let (g, _) = IK.nearestGuard(w, to: c.pos, within: 6), IK.canSee(w, g, c) {
                    dec?.inc = 0
                    IK.bolt(w, i, c, key: "bark.thiefRun")
                }
            }
        } else {
            c.setAct(.none)
            if IK.runToExit(w, c, speed: Tune.thiefRun, dt: dt) { IK.escape(w, i, c, damage: 120) }
        }
    }

    // MARK: smasher

    static func beginSmasher(_ w: World) -> Incident? {
        let mall = w.mall
        var spot: Spot
        var target: V3
        var store = -1
        if w.rng.chance(0.7), let v = w.rng.pick(mall.vending), v.tag >= 0, v.tag < mall.decor.count {
            spot = v
            target = mall.decor[v.tag].pos + V3(0, 1.1, 0)
            store = IK.nearestStore(w, level: v.level, p: xz(v.pos))
        } else if let sp = w.rng.pick(mall.wallSpots) {
            spot = sp
            target = sp.pos + fwd(sp.yaw) * 0.6 + V3(0, 1.3, 0)
            store = sp.tag
        } else { return nil }
        let inc = w.newIncident(.smasher, at: spot.pos, level: spot.level, timeLeft: 70)
        inc.store = store
        let c = IK.person(w, inc, .smasher, at: spot.pos, level: spot.level, yaw: yawOf(V2(target.x - spot.pos.x, target.z - spot.pos.z)))
        c.ai.timer = 1
        inc.vars["tx"] = target.x; inc.vars["ty"] = target.y; inc.vars["tz"] = target.z
        announce(w, inc, "disp.smasher")
        return inc
    }

    static func stepSmasher(_ w: World, _ i: Incident, _ dt: Float) {
        guard let c = IK.mainSuspect(w, i) else { IK.checkAll(w, i); if i.state == .active && i.suspects.isEmpty { IK.fail(w, i) }; return }
        if IK.arrested(w, i, c) { IK.checkAll(w, i); return }
        if isDone(c) { IK.checkAll(w, i); return }
        if i.spotted { IK.syncPos(w, i, c) }
        guard c.pose == .stand else { c.wish = .zero; return }
        if c.ai.script == 0 {
            c.wish = .zero
            let tgt = V3(IK.get(i, "tx"), IK.get(i, "ty"), IK.get(i, "tz"))
            c.yaw = turnToward(c.yaw, yawOf(V2(tgt.x - c.pos.x, tgt.z - c.pos.z)), 8 * dt)
            c.ai.timer -= dt
            if c.ai.timer <= 0 {
                c.ai.timer = w.rng.range(1.3, 2.1)
                c.setAct(.smash)
                let dmg = 30 + w.rng.int(45)
                Shift.damage(w, dmg)
                i.vars["dmg"] = IK.get(i, "dmg") + Float(dmg)
                i.vars["hits"] = IK.get(i, "hits") + 1
                w.emit(.smash, a: c.id, pos: tgt, value: Int32(dmg))
                if Int(IK.get(i, "hits")) % 3 == 0 {
                    w.emit(.glassBreak, pos: tgt, value: Int32(i.store))
                    let d = w.newDecal(.glass, at: V3(c.pos.x, Mall.floorY[c.level], c.pos.z) + fwd(c.yaw) * 0.9, normal: V3(0, 1, 0),
                                       size: 1.1, amount: 1, level: c.level)
                    d.inc = 0
                    if w.decals.filter({ $0.kind == .glass }).count > 6, let old = w.decals.first(where: { $0.kind == .glass }) { w.decals.removeAll { $0.id == old.id } }
                }
                AI.bark(w, c, "bark.smasher", chance: 0.3)
            }
            c.ai.mood -= dt
            if c.ai.mood <= 0 {
                c.ai.mood = 0.3
                if IK.get(i, "dmg") >= 450 || IK.nearestGuard(w, to: c.pos, within: 3.2) != nil { IK.bolt(w, i, c, key: "bark.smasher") }
            }
        } else {
            c.setAct(.none)
            if IK.runToExit(w, c, speed: Tune.thiefRun * 0.95, dt: dt) { IK.escape(w, i, c) }
        }
    }

    // MARK: angry guest

    static func beginAngryGuest(_ w: World) -> Incident? {
        let idx = AIIndex.d
        let cands = idx.shopStores.filter { si in
            let s = w.mall.stores[si]
            return s.kind != .anchor && s.kind != .cinema && s.kind != .arcade && StoreLayout.clerkSpot(for: s) != nil
        }
        // Prefer a store with a real clerk spot; any browsable shop/department works as a fallback (other maps).
        guard let si = w.rng.pick(cands) ?? w.rng.pick(idx.shopStores.filter { !(idx.browse[$0] ?? []).isEmpty }) else { return nil }
        let s = w.mall.stores[si]
        var csPos: V3
        if let c = StoreLayout.clerkSpot(for: s) {
            csPos = c.pos
        } else if let b = idx.browse[si]?.first {
            csPos = w.mall.nav[b].pos
        } else {
            return nil
        }
        // the guest stands on a free store node 1.5 - 4.5 m from the clerk (else 2 m toward the store front)
        var best: NavNode?
        var bd: Float = .greatestFiniteMagnitude
        for n in w.mall.nav where n.store == si && (n.kind == .browse || n.kind == .aisle || n.kind == .doorIn || n.kind == .walk) {
            let d = dist2(n.pos, csPos)
            if d >= 1.5 && d < bd && d < 4.5 { bd = d; best = n }
        }
        let knPos: V3
        if let b = best {
            knPos = b.pos
        } else {
            var p = xz(csPos) + s.facing * 2.0
            w.mall.pushOut(&p, level: s.level, y: csPos.y)
            knPos = v3(p, csPos.y)
        }
        struct KP { let pos: V3 }
        let kn = KP(pos: knPos)
        let cs = KP(pos: csPos)
        let inc = w.newIncident(.angryGuest, at: kn.pos, level: s.level, timeLeft: 85)
        inc.store = si
        let clerk = IK.person(w, inc, .clerk, at: cs.pos, level: s.level, yaw: yawOf(V2(kn.pos.x - cs.pos.x, kn.pos.z - cs.pos.z)), suspect: false)
        inc.suspects.removeAll { $0 == clerk.id }
        clerk.inc = 0
        let guest = IK.person(w, inc, .angryGuest, at: kn.pos, level: s.level, yaw: yawOf(V2(cs.pos.x - kn.pos.x, cs.pos.z - kn.pos.z)))
        guest.setAct(.yell)
        guest.ai.timer = 2
        inc.vars["clerk"] = Float(clerk.id)
        announce(w, inc, "disp.angryGuest")
        return inc
    }

    static func stepAngryGuest(_ w: World, _ i: Incident, _ dt: Float) {
        guard let k = IK.mainSuspect(w, i) else { IK.checkAll(w, i); if i.state == .active && i.suspects.isEmpty { IK.fail(w, i) }; return }
        let clerk = w.char(UInt16(IK.get(i, "clerk")))
        if IK.arrested(w, i, k) {
            clerk?.ai.brain = .stand
            IK.checkAll(w, i)
            return
        }
        if isDone(k) { return }
        if let cl = clerk, cl.pose == .stand {
            cl.wish = .zero
            cl.yaw = turnToward(cl.yaw, yawOf(V2(k.pos.x - cl.pos.x, k.pos.z - cl.pos.z)), 5 * dt)
            if cl.act != .handsUp && w.rng.chance(0.004) { cl.setAct(.handsUp) } else if cl.act == .handsUp && cl.actT > 2 { cl.setAct(.none) }
            if cl.ai.barkCD <= 0 && w.rng.chance(0.004) { AI.bark(w, cl, "bark.clerk", chance: 1) }
        }
        if k.pose == .held {
            k.wish = .zero
            k.ai.timer2 += dt
            if k.ai.timer2 > 0.7 && k.ai.script != 5, let g = w.char(k.heldBy) {
                k.ai.script = 5
                k.setAct(.slap)
                w.emit(.slap, a: k.id, b: g.id, pos: g.eye)
                Combat.stagger(w, g, by: k)
                AI.bark(w, k, "bark.angryGuestSlap", chance: 1)
            }
            return
        } else if k.ai.script == 5 { k.ai.script = 0; k.ai.timer2 = 0 }
        guard k.pose == .stand else { k.wish = .zero; return }
        k.wish = .zero
        if let cl = clerk { k.yaw = turnToward(k.yaw, yawOf(V2(cl.pos.x - k.pos.x, cl.pos.z - k.pos.z)), 5 * dt) }
        if k.act != .yell && k.act != .slap { k.setAct(.yell) } else if k.act == .slap && k.actT > 0.6 { k.setAct(.yell) }
        k.ai.timer -= dt
        if k.ai.timer <= 0 {
            k.ai.timer = w.rng.range(4, 6.5)
            AI.bark(w, k, "bark.angryGuest", chance: 1)
        }
        // talking her down: a guard standing close and calm for ~10 s
        var calm = false
        if let (g, _) = IK.nearestGuard(w, to: k.pos, within: 2.7), g.speed < 0.8, g.pose == .stand { calm = true; i.vars["by"] = Float(g.slot) }
        i.progress = clampf(i.progress + (calm ? dt / 10 : -dt / 20), 0, 1)
        if i.progress >= 1 {
            let g = w.guardChar(slot: IK.creditSlot(w, i))
            IK.resolve(w, i, by: g, at: k.pos)
            IK.update(w, i, "upd.talkedDown")
            w.popup("pop.talked", at: k.pos, style: 2)
            clerk?.ai.brain = .stand
            IK.send(w, k)
        }
    }

    // MARK: fountain guy

    static func beginFountainGuy(_ w: World) -> Incident? {
        guard w.mall.fountainRadius > 0 else { return nil }
        let fc = w.mall.fountainCenter
        let a = w.rng.range(0, 2 * .pi)
        let p = v3(fc + V2(cos(a), sin(a)) * 1.4, 0)
        let inc = w.newIncident(.fountainGuy, at: v3(fc, 0), level: 0, timeLeft: 95)
        inc.store = IK.nearestStore(w, level: 0, p: fc)
        let c = IK.person(w, inc, .drunk, at: p, level: 0, yaw: a)
        c.setPose(.swim)
        c.flags.insert(.wet)
        c.ai.timer = 0
        c.ai.mood = 4
        announce(w, inc, "disp.fountainGuy")
        return inc
    }

    static func stepFountainGuy(_ w: World, _ i: Incident, _ dt: Float) {
        guard let c = IK.mainSuspect(w, i) else { IK.checkAll(w, i); if i.state == .active && i.suspects.isEmpty { IK.fail(w, i) }; return }
        if IK.arrested(w, i, c) { IK.checkAll(w, i); return }
        if isDone(c) { return }
        let mall = w.mall
        if c.pose == .swim {
            // he paddles around the basin (swimmers aren't moved by Physics)
            c.ai.timer -= dt
            if c.ai.timer <= 0 {
                c.ai.timer = w.rng.range(1.5, 3)
                if let (g, _) = IK.nearestGuard(w, to: c.pos, within: 9) {
                    // "come on in!": he paddles over to the rim next to the guard
                    let dg = xz(g.pos) - mall.fountainCenter
                    let l = max(simd_length(dg), 0.1)
                    c.ai.finalPos = mall.fountainCenter + dg / l * 2.5
                } else {
                    let a = w.rng.range(0, 2 * .pi)
                    let r = w.rng.range(0.3, 2.4)
                    c.ai.finalPos = mall.fountainCenter + V2(cos(a), sin(a)) * r
                }
            }
            let dv = c.ai.finalPos - xz(c.pos)
            let l = simd_length(dv)
            if l > 0.15 {
                let step = dv / l * min(0.9 * dt, l)
                c.pos.x += step.x; c.pos.z += step.y
                c.yaw = turnToward(c.yaw, yawOf(dv), 4 * dt)
                c.speed = 0.9
            } else { c.speed = 0 }
            c.wish = .zero
            c.ai.mood -= dt
            if c.ai.mood <= 0 { c.ai.mood = w.rng.range(5, 8); AI.bark(w, c, "bark.drunk", chance: 1); if w.rng.chance(0.5) { w.emit(.splash, a: c.id, pos: c.pos) } }
            return
        }
        // out of the water (grabbed, thrown, fell out)
        if c.pose == .stand && Locomotion.inFountain(xz(c.pos), mall) { c.setPose(.swim); c.ai.script = 0; return }
        if c.ai.script == 0 {
            c.ai.script = 1
            i.spotted = true
            c.flags.insert(.wet)
            IK.update(w, i, "upd.fountainOut")
        }
        IK.syncPos(w, i, c)
        guard c.pose == .stand else { c.wish = .zero; return }
        // drunk wobble toward a random spot
        if IK.get(i, "node", -1) < 0 || c.ai.timer <= 0 {
            if let n = IK.randomWalkNode(w, level: 0) { i.vars["node"] = Float(n); AIMove.clearPath(c); c.ai.timer = 9 }
        }
        c.ai.timer -= dt
        if IK.goTo(w, c, node: Int(IK.get(i, "node", 0)), speed: 1.1, dt: dt) { c.ai.timer = 0; c.wish = .zero }
        AI.bark(w, c, "bark.drunk", chance: 0.01)
    }
}
