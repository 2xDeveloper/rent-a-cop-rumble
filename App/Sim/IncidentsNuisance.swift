import Foundation
import simd

// Incident kinds, part 2: lost kid, raccoon, mascot, skaters, influencer, lotion guy, spill, broken stuff.

extension Incidents {
    // MARK: lost kid

    static func beginLostKid(_ w: World) -> Incident? {
        let lv = w.rng.chance(0.55) ? 0 : (w.rng.chance(0.6) ? 1 : 2)
        var node: Int?
        for _ in 0..<8 {
            if let n = IK.randomWalkNode(w, level: lv) {
                node = n
                if lv != 0 || dist2(w.mall.nav[n].pos, w.mall.infoDesk.pos) > 25 { break }
            }
        }
        guard let n = node else { return nil }
        let np = w.mall.nav[n]
        let inc = w.newIncident(.lostKid, at: np.pos, level: lv, timeLeft: 115)
        inc.store = IK.nearestStore(w, level: lv, p: xz(np.pos))
        let kid = IK.person(w, inc, .kid, at: np.pos, level: lv, yaw: w.rng.range(-3, 3), suspect: false)
        kid.ai.cur = n
        kid.setAct(.cry)
        kid.ai.timer = 2
        inc.spotted = true
        announce(w, inc, "disp.lostKid")
        return inc
    }

    static func stepLostKid(_ w: World, _ i: Incident, _ dt: Float) {
        guard let k = IK.mainSuspect(w, i) else { IK.fail(w, i); return }
        IK.syncPos(w, i, k)
        if k.ai.script == 2 { k.wish = .zero; return }          // delivered
        guard k.pose == .stand else { k.wish = .zero; return }
        if k.ai.script == 1 {
            guard let g = w.char(k.ai.leader), g.pose != .gone, !g.remove else {
                kidDrop(k); return
            }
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
            return
        }
        // crying and wandering
        if k.act != .cry { k.setAct(.cry) }
        k.ai.timer -= dt
        if k.ai.timer <= 0 {
            k.ai.timer = w.rng.range(5, 8)
            w.emit(.cry, a: k.id, pos: k.eye)
            AI.bark(w, k, "bark.kidCry", chance: 1)
        }
        if k.ai.wait > 0 {
            k.ai.wait -= dt
            k.wish = .zero
        } else {
            if IK.get(i, "node", -1) < 0 {
                if let n = IK.randomWalkNode(w, level: k.level), dist2(w.mall.nav[n].pos, k.pos) < 12 { i.vars["node"] = Float(n) }
                else { k.ai.wait = 1 }
            }
            if IK.get(i, "node", -1) >= 0, IK.goTo(w, k, node: Int(IK.get(i, "node")), speed: 0.85, dt: dt) {
                i.vars["node"] = -1
                k.ai.wait = w.rng.range(3, 6)
            }
        }
    }

    static func kidDrop(_ k: Char) {
        k.ai.script = 0
        k.ai.leader = 0
        k.flags.remove(.following)
        k.hold = 0
        k.ai.brain = .script
        k.ai.mood = 0
        AIMove.clearPath(k)
    }

    // MARK: raccoon

    static func beginRaccoon(_ w: World) -> Incident? {
        guard let fcs = w.mall.stores.first(where: { $0.kind == .foodCourt }) else { return nil }
        let lv = fcs.level
        let nodes = AIIndex.d.walk[min(lv, 2)].filter { fcs.rect.inflated(3).contains(xz(w.mall.nav[$0].pos)) }
        guard let n = w.rng.pick(nodes) else { return nil }
        let np = w.mall.nav[n]
        let inc = w.newIncident(.raccoon, at: np.pos, level: lv, timeLeft: 85)
        inc.store = fcs.index
        let c = IK.person(w, inc, .raccoon, at: np.pos, level: lv, yaw: w.rng.range(-3, 3))
        c.ai.cur = n
        c.ai.timer = 1.5
        _ = IK.giveProp(w, .fries, to: c)
        inc.spotted = true
        announce(w, inc, "disp.raccoon")
        return inc
    }

    static func stepRaccoon(_ w: World, _ i: Incident, _ dt: Float) {
        guard let c = IK.mainSuspect(w, i) else { IK.fail(w, i); return }
        IK.syncPos(w, i, c)
        // the two ways to win: into a trash can, or out of the building
        var done = false
        if !w.mall.building.contains(xz(c.pos)) && c.pose != .held { done = true }
        else if c.pose == .down {
            for t in w.mall.trashCans where t.level == c.level && dist2(t.pos, c.pos) < 1.3 && abs(t.pos.y - c.pos.y) < 2.5 { done = true; break }
        }
        if done {
            let g = IK.credit(w, c)
            w.emit(.trashPanda, a: g?.id ?? 0, pos: c.pos)
            w.popup("pop.trashPanda", at: c.pos, style: 2)
            i.vars["by"] = Float(g?.slot ?? -1)
            IK.resolve(w, i, by: g, at: c.pos)
            IK.update(w, i, "upd.raccoonGone")
            IK.puff(w, c)
            return
        }
        guard c.pose == .stand else { c.wish = .zero; return }
        let spooked = IK.nearestGuard(w, to: c.pos, within: 4) != nil
        c.ai.timer -= dt
        if c.ai.script == 1 {                               // pausing to eat
            c.wish = .zero
            if c.ai.timer <= 0 { c.ai.script = 0; c.setAct(.none); i.vars["node"] = -1 }
            if !spooked { return }
            c.ai.script = 0
            c.setAct(.none)
            i.vars["node"] = -1
        }
        if IK.get(i, "node", -1) < 0 || (spooked && c.ai.mood <= 0) {
            let nodes = AIIndex.d.walk[1].filter { w.mall.nav[$0].pos.z > 10 && dist2(w.mall.nav[$0].pos, c.pos) < 16 && dist2(w.mall.nav[$0].pos, c.pos) > 3 }
            if let n = w.rng.pick(nodes) { i.vars["node"] = Float(n); AIMove.clearPath(c); c.ai.mood = 1.2 }
        }
        c.ai.mood -= dt
        if IK.get(i, "node", -1) >= 0 {
            if IK.goTo(w, c, node: Int(IK.get(i, "node")), speed: spooked ? 4.6 : 3.0, dt: dt) {
                c.ai.script = 1
                c.ai.timer = w.rng.range(1.2, 2.6)
                c.setAct(.eat)
                AI.bark(w, c, "bark.raccoon", chance: 0.5)
                i.vars["node"] = -1
            }
        }
    }

    // MARK: mascot

    static func beginMascot(_ w: World) -> Incident? {
        let lv = w.rng.chance(0.7) ? 0 : 1
        guard let n = IK.randomWalkNode(w, level: lv) else { return nil }
        let np = w.mall.nav[n]
        let inc = w.newIncident(.mascot, at: np.pos, level: lv, timeLeft: 75)
        inc.store = IK.nearestStore(w, level: lv, p: xz(np.pos))
        let c = IK.person(w, inc, .mascot, at: np.pos, level: lv, yaw: w.rng.range(-3, 3))
        c.flags.insert(.costume)
        c.ai.cur = n
        inc.spotted = true
        announce(w, inc, "disp.mascot")
        return inc
    }

    static func stepMascot(_ w: World, _ i: Incident, _ dt: Float) {
        guard let c = IK.mainSuspect(w, i) else { IK.fail(w, i); return }
        if IK.arrested(w, i, c) {
            c.flags.remove(.costume)
            let p = w.newProp(.mascotHead, at: c.pos + V3(0, 0.2, 0), level: c.level)
            p.life = 40
            IK.update(w, i, "upd.mascotHead")
            IK.checkAll(w, i)
            return
        }
        if isDone(c) { return }
        IK.syncPos(w, i, c)
        guard c.pose == .stand else { c.wish = .zero; return }
        c.ai.timer -= dt
        c.ai.mood -= dt
        // victim: nearest person standing nearby (shoppers and guards alike)
        var victim = w.char(c.ai.target)
        if let v = victim, v.pose != .stand || v.remove || dist2(v.pos, c.pos) > 18 || abs(v.pos.y - c.pos.y) > 3.5 { victim = nil }
        if victim == nil && c.ai.mood <= 0 {
            c.ai.mood = 0.4
            var bd: Float = 16
            for o in w.chars where (AI.isCrowd(o.arch) || o.isGuard) && o.pose == .stand && o.level == c.level && !o.remove {
                let d = dist2(o.pos, c.pos)
                if d < bd { bd = d; victim = o }
            }
            c.ai.target = victim?.id ?? 0
        }
        if let v = victim {
            let dv = V2(v.pos.x - c.pos.x, v.pos.z - c.pos.z)
            let d = max(simd_length(dv), 0.01)
            c.wish = dv / d * Tune.mascotRun
            if d < 1.15 && c.ai.timer <= 0 {
                c.ai.timer = 0.9
                Combat.knockDown(w, v, by: c, impulse: V3(dv.x / d * 5.5, 3.4, dv.y / d * 5.5), time: 2.4)
                i.vars["hits"] = IK.get(i, "hits") + 1
                Shift.rating(w, -0.25)
                c.ai.target = 0
                AI.bark(w, c, "bark.mascot", chance: 0.5)
            }
            if c.ai.stuck > 1.2 { c.ai.target = 0; c.ai.stuck = 0 }
            if c.speed < 0.3 { c.ai.stuck += dt } else { c.ai.stuck = max(0, c.ai.stuck - dt) }
        } else {
            // wander to somewhere else
            if IK.get(i, "node", -1) < 0 || c.ai.goal < 0 {
                if let n = IK.randomWalkNode(w, level: c.level) { i.vars["node"] = Float(n); AIMove.clearPath(c) }
            }
            if IK.goTo(w, c, node: Int(IK.get(i, "node", 0)), speed: Tune.mascotRun * 0.7, dt: dt) { i.vars["node"] = -1 }
        }
    }

    // MARK: skaters

    static func beginSkaters(_ w: World) -> Incident? {
        guard let n = IK.randomWalkNode(w, level: 0) else { return nil }
        let np = w.mall.nav[n]
        let inc = w.newIncident(.skaters, at: np.pos, level: 0, timeLeft: 85)
        inc.store = IK.nearestStore(w, level: 0, p: xz(np.pos))
        for k in 0..<2 {
            let c = IK.person(w, inc, .skater, at: np.pos + V3(Float(k) * 1.0, 0, 0.5), level: 0, yaw: w.rng.range(-3, 3))
            c.flags.insert(.onBoard)
            c.setAct(.skate)
            c.ai.cur = n
            c.ai.timer = Float(k) * 0.4
        }
        inc.spotted = true
        announce(w, inc, "disp.skaters")
        return inc
    }

    static func stepSkaters(_ w: World, _ i: Incident, _ dt: Float) {
        let all = IK.suspects(w, i)
        var live: [Char] = []
        for c in all {
            if IK.arrested(w, i, c) { continue }
            if !isDone(c) { live.append(c) }
        }
        IK.checkAll(w, i)
        if i.state != .active || live.isEmpty { return }
        var cx: Float = 0, cz: Float = 0
        for c in live { cx += c.pos.x; cz += c.pos.z }
        i.pos = V3(cx / Float(live.count), 0, cz / Float(live.count))
        for c in live { skaterTick(w, i, c, dt: dt) }
    }

    private static func skaterTick(_ w: World, _ i: Incident, _ c: Char, dt: Float) {
        switch c.ai.script {
        case 0:
            if c.pose != .stand {
                c.wish = .zero
                if c.pose != .stagger {        // knocked off the board
                    c.flags.remove(.onBoard)
                    c.setAct(.none)
                    let p = w.newProp(.skateboard, at: c.pos + V3(0.4, 0, 0), level: c.level)
                    p.yaw = c.yaw
                    p.life = 40
                    c.ai.script = 1
                }
                return
            }
            if c.act != .skate { c.setAct(.skate) }
            if c.ai.goal < 0 || c.ai.path.isEmpty {
                for _ in 0..<6 {
                    if let n = IK.randomWalkNode(w, level: 0), dist2(w.mall.nav[n].pos, c.pos) > 30 { i.vars["n\(c.id)"] = Float(n); break }
                }
            }
            let node = Int(IK.get(i, "n\(c.id)", -1))
            if node >= 0 {
                if IK.goTo(w, c, node: node, speed: Tune.skaterSpeed, dt: dt) { i.vars["n\(c.id)"] = -1; AIMove.clearPath(c) }
            } else { c.wish = .zero }
            // bowling through shoppers
            c.ai.timer -= dt
            if c.ai.timer <= 0 && c.speed > 3 {
                for o in w.chars where AI.isCrowd(o.arch) && o.pose == .stand && o.level == c.level {
                    if dist2(o.pos, c.pos) < 0.85 {
                        let dv = V2(o.pos.x - c.pos.x, o.pos.z - c.pos.z)
                        let d = max(simd_length(dv), 0.05)
                        Combat.knockDown(w, o, by: c, impulse: V3(dv.x / d * 4.5, 2.6, dv.y / d * 4.5), time: 2.0)
                        Shift.rating(w, -0.3)
                        c.ai.timer = 1.6
                        AI.bark(w, c, "bark.skater", chance: 0.5)
                        break
                    }
                }
            }
        case 1:
            c.wish = .zero
            if c.pose == .stand { IK.bolt(w, i, c, key: "bark.skater") }
        default:
            guard c.pose == .stand else { c.wish = .zero; return }
            if IK.runToExit(w, c, speed: Tune.thiefRun, dt: dt) { IK.escape(w, i, c) }
        }
    }

    // MARK: influencer

    static func beginInfluencer(_ w: World) -> Incident? {
        let lanes = w.mall.escalators.filter { $0.lower == 0 && $0.up }
        guard let e = w.rng.pick(lanes) else { return nil }
        let p = v3(e.bottom - e.axis * 1.7, 0)
        let inc = w.newIncident(.influencer, at: p, level: 0, timeLeft: 85)
        inc.store = IK.nearestStore(w, level: 0, p: xz(p))
        let c = IK.person(w, inc, .influencer, at: p, level: 0, yaw: yawOf(-e.axis))
        c.setAct(.dance)
        c.ai.timer = 3
        let light = w.newProp(.ringLight, at: p + V3(-e.axis.x * 1.1, 0, -e.axis.y * 1.1), level: 0)
        light.yaw = yawOf(e.axis)
        light.life = 900
        inc.vars["prop"] = Float(light.id)
        inc.vars["hx"] = p.x; inc.vars["hz"] = p.z
        inc.spotted = true
        announce(w, inc, "disp.influencer")
        return inc
    }

    static func stepInfluencer(_ w: World, _ i: Incident, _ dt: Float) {
        guard let c = IK.mainSuspect(w, i) else { IK.fail(w, i); return }
        if IK.arrested(w, i, c) { IK.checkAll(w, i); return }
        if isDone(c) { return }
        let home = V2(IK.get(i, "hx"), IK.get(i, "hz"))
        // moved along (yeeted, tackled, dragged away): the escalator is clear
        if dist2(c.pos, v3(home, 0)) > 4.5 || abs(c.pos.y) > 1 {
            let g = IK.credit(w, c)
            c.ai.script = 3
            IK.resolve(w, i, by: g, at: c.pos)
            IK.update(w, i, "upd.escaped")
            IK.send(w, c)
            return
        }
        guard c.pose == .stand else { c.wish = .zero; return }
        c.wish = .zero
        if c.act != .dance { c.setAct(.dance) }
        c.ai.timer -= dt
        if c.ai.timer <= 0 {
            c.ai.timer = w.rng.range(7, 11)
            AI.bark(w, c, "bark.influencer", chance: 1)
        }
    }

    // MARK: lotion guy

    static func beginLotionGuy(_ w: World) -> Incident? {
        let mall = w.mall
        guard let k = mall.kiosks.first(where: { $0.tag >= 0 && $0.tag < mall.decor.count && mall.decor[$0.tag].label == "DEAD SEA-ISH" }) else { return nil }
        let inc = w.newIncident(.lotionGuy, at: k.pos, level: k.level, timeLeft: 75)
        inc.store = IK.nearestStore(w, level: k.level, p: xz(k.pos))
        let c = IK.person(w, inc, .lotionGuy, at: k.pos, level: k.level, yaw: k.yaw)
        c.setAct(.talk)
        c.ai.timer = 2.5
        inc.vars["kx"] = k.pos.x; inc.vars["kz"] = k.pos.z
        inc.spotted = true
        announce(w, inc, "disp.lotionGuy")
        return inc
    }

    static func stepLotionGuy(_ w: World, _ i: Incident, _ dt: Float) {
        guard let c = IK.mainSuspect(w, i) else { IK.fail(w, i); return }
        if IK.arrested(w, i, c) { IK.checkAll(w, i); return }
        if isDone(c) { return }
        IK.syncPos(w, i, c)
        guard c.pose == .stand else { c.wish = .zero; return }
        let kiosk = V2(IK.get(i, "kx"), IK.get(i, "kz"))
        c.ai.timer -= dt
        var victim = w.char(c.ai.target)
        if let v = victim, v.pose != .stand || v.remove || v.ai.brain == .flee || dist2(v.pos, v3(kiosk, 0)) > 18 { victim = nil; c.ai.target = 0 }
        if victim == nil && c.ai.timer <= 0 {
            var bd: Float = 12
            for o in w.chars where AI.isCrowd(o.arch) && o.pose == .stand && o.level == 0 && o.ai.brain != .flee && o.ai.brain != .leave && o.ai.brain != .script {
                let d = simd_length(xz(o.pos) - kiosk)
                if d < bd { bd = d; victim = o }
            }
            c.ai.target = victim?.id ?? 0
            if victim == nil { c.ai.timer = 1 }
        }
        if let v = victim {
            let dv = V2(v.pos.x - c.pos.x, v.pos.z - c.pos.z)
            let d = max(simd_length(dv), 0.01)
            c.wish = dv / d * 2.9
            if c.act == .talk && d > 2 { c.setAct(.none) }
            if d < 1.3 {
                c.setAct(.talk)
                AI.bark(w, c, "bark.lotion", chance: 1)
                AIReact.startFlee(w, v, from: c.pos, bark: true)
                c.ai.target = 0
                c.ai.timer = 1.8
                c.wish = .zero
            }
        } else {
            if IK.goToPos(w, c, pos: kiosk, level: 0, speed: 1.9, dt: dt) {
                c.wish = .zero
                if c.act != .talk { c.setAct(.talk) }
                c.yaw = turnToward(c.yaw, 0, 3 * dt)
                AI.bark(w, c, "bark.lotion", chance: 0.004)
            }
        }
    }

    // MARK: spill

    static func beginSpill(_ w: World) -> Incident? {
        let lv = w.rng.chance(0.7) ? 0 : 1
        guard let n = IK.randomWalkNode(w, level: lv) else { return nil }
        let np = w.mall.nav[n]
        let inc = w.newIncident(.spill, at: np.pos, level: lv, timeLeft: 120)
        inc.store = IK.nearestStore(w, level: lv, p: xz(np.pos))
        let d = w.newDecal(.spill, at: np.pos, normal: V3(0, 1, 0), size: 1.7, amount: 1, level: lv)
        d.inc = inc.id
        inc.vars["decal"] = Float(d.id)
        announce(w, inc, "disp.spill")
        return inc
    }

    static func stepSpill(_ w: World, _ i: Incident, _ dt: Float) {
        let dec = w.decals.first { Float($0.id) == IK.get(i, "decal") }
        guard let d = dec, d.amount > 0.02 else {
            IK.resolve(w, i, by: nil, at: i.pos)
            return
        }
        i.progress = 1 - d.amount
    }

    // MARK: broken stuff

    static func beginBroken(_ w: World) -> Incident? {
        let mall = w.mall
        var variant = 0
        let r = w.rng.float()
        if r > 0.8 { variant = 2 } else if r > 0.55 { variant = 1 }
        if variant == 1 {
            // a lane pair that's still running
            let free = mall.escPanels.filter { (w.escStopped & (UInt8(1) << UInt8($0.tag & 7))) == 0 }
            if free.isEmpty { variant = 0 }
        }
        switch variant {
        case 1:
            let free = mall.escPanels.filter { (w.escStopped & (UInt8(1) << UInt8($0.tag & 7))) == 0 }
            guard let p = w.rng.pick(free) else { return nil }
            let inc = w.newIncident(.broken, at: p.pos, level: p.level, timeLeft: 150)
            inc.variant = 1
            inc.store = IK.nearestStore(w, level: p.level, p: xz(p.pos))
            inc.vars["lane"] = Float(p.tag)
            w.escStopped |= UInt8(1) << UInt8(p.tag & 7)
            w.escStopped |= UInt8(1) << UInt8((p.tag + 1) & 7)
            w.emit(.escStop, pos: p.pos, value: Int32(p.tag))
            w.emit(.escStop, pos: p.pos, value: Int32(p.tag + 1))
            announce(w, inc, "disp.broken.escalator")
            return inc
        case 2:
            let idx = AIIndex.d
            let cands = idx.shopStores.filter { w.mall.stores[$0].kind != .anchor }
            guard let si = w.rng.pick(cands) else { return nil }
            let s = mall.stores[si]
            let inc = w.newIncident(.broken, at: v3(s.doorOut, s.y), level: s.level, timeLeft: 120)
            inc.variant = 2
            inc.store = si
            announce(w, inc, "disp.broken.sign")
            return inc
        default:
            guard let p = w.rng.pick(mall.panels) else { return nil }
            let inc = w.newIncident(.broken, at: p.pos, level: p.level, timeLeft: 120)
            inc.variant = 0
            inc.store = IK.nearestStore(w, level: p.level, p: xz(p.pos))
            announce(w, inc, "disp.broken.panel")
            return inc
        }
    }

    static func stepBroken(_ w: World, _ i: Incident, _ dt: Float) {
        if IK.get(i, "fixed") >= 1 {
            let slot = IK.creditSlot(w, i)
            if i.variant == 1 { clearEscStop(w, i) }
            IK.resolve(w, i, by: w.guardChar(slot: slot), at: i.pos)
        }
    }
}
