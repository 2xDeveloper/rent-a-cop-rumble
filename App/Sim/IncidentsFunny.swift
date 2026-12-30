import Foundation
import simd

// Funny callouts: kid inside the claw machine, the massage-chair hog, the escalator proposal, the free-sample bandit,
// the grown man on the kiddie car, plus the two detective cases (mall-Santa brawl, dispute report) whose
// INVESTIGATE stage lives in Sim/Investigate.swift. Per-character scratch: ai.tag (role in the callout), ai.once bits
// (1 = statement taken, 2 = complaint filed, 4 = knocked, 8 = revealed / done), ai.timer / timer2 / t3.

extension Incidents {
    // MARK: placement helpers

    /// A spot in front of a store facade, 2.4 m to the side of its door (so the door stays free). Prefers `kinds`.
    static func facadeSpot(_ w: World, prefer kinds: [StoreKind] = [], levels: [Int]? = nil) -> (V3, Int, Int)? {
        let idx = AIIndex.d
        var cands = idx.shopStores.filter { kinds.contains(w.mall.stores[$0].kind) }
        if let lv = levels { cands = cands.filter { lv.contains(w.mall.stores[$0].level) } }
        if cands.isEmpty { cands = idx.shopStores.filter { levels?.contains(w.mall.stores[$0].level) ?? true } }
        if cands.isEmpty { cands = idx.shopStores }
        for _ in 0..<14 {
            guard let si = w.rng.pick(cands) else { return nil }
            let s = w.mall.stores[si]
            let along = V2(-s.facing.y, s.facing.x)
            for side: Float in [2.4, -2.4, 3.4, -3.4] {
                let p = s.doorOut + along * side + s.facing * 0.4
                if CalloutKit.clear(w.mall, s.level, p, 0.75) { return (v3(p, s.y), s.level, si) }
            }
        }
        return nil
    }

    /// Nearby shoppers stop and film (proposals, Santa fights).
    static func gatherCrowd(_ w: World, at p: V3, max n: Int) {
        var k = 0
        for c in w.chars where AI.isCrowd(c.arch) && c.arch != .kid && k < n {
            if c.ai.brain == .script || c.ai.brain == .leave || c.ai.brain == .flee || c.ai.brain == .gather || c.ai.brain == .film { continue }
            if abs(c.pos.y - p.y) > 3 || dist2(c.pos, p) > 24 { continue }
            if AIReact.startGather(w, c, at: p) { k += 1 }
        }
    }

    // MARK: kid in the claw machine (FIX "OPEN" at the machine, or grab him out)

    static func beginClawKid(_ w: World) -> Incident? {
        guard let (p, lv, si) = facadeSpot(w, prefer: [.toys, .games, .candy]) else { return nil }
        let s = w.mall.stores[si]
        let inc = w.newIncident(.clawKid, at: p, level: lv, timeLeft: 95)
        inc.store = si
        inc.spotted = true
        let kid = IK.person(w, inc, .kid, at: p + V3(0, 0.22, 0), level: lv, yaw: yawOf(s.facing), suspect: false)
        kid.setPose(.sit)
        kid.setAct(.wave)
        kid.ai.tag = 1
        kid.ai.timer = 2
        let side = V2(-s.facing.y, s.facing.x)
        let pp = xz(p) + s.facing * 1.4 + side * 0.7
        let parent = IK.person(w, inc, .parent, at: v3(pp, s.y), level: lv, yaw: yawOf(xz(p) - pp), suspect: false)
        parent.seed = CalloutKit.seed(w, man: w.rng.chance(0.5))
        parent.setAct(.yell)
        parent.ai.tag = 2
        parent.ai.timer = 1
        inc.vars["parent"] = Float(parent.id)
        announce(w, inc, "disp.clawKid")
        return inc
    }

    static func stepClawKid(_ w: World, _ i: Incident, _ dt: Float) {
        let parent = w.char(CharID(IK.get(i, "parent")))
        guard let kid = IK.suspects(w, i).first(where: { $0.arch == .kid }) else { IK.fail(w, i); return }
        let s = w.mall.stores[max(0, min(w.mall.stores.count - 1, i.store))]
        if IK.get(i, "fixed") >= 1 || kid.pose != .sit {
            // out of the machine (OPEN finished, or somebody grabbed him out)
            if kid.pose == .sit {
                kid.setPose(.stand)
                var q = xz(i.pos) + s.facing * 1.1
                w.mall.pushOut(&q, level: i.level, y: s.y, radius: 0.3)
                kid.pos = v3(q, s.y)
            }
            kid.setAct(.cheer)
            w.bark(kid, "bark.clawKid")
            w.popup("pop.clawFree", at: i.pos, style: 2)
            IK.update(w, i, "upd.clawFree")
            let g = IK.get(i, "fixed") >= 1 ? w.guardChar(slot: IK.creditSlot(w, i)) : (CalloutKit.blame(w, kid) ?? IK.credit(w, kid))
            if let g = g { i.vars["by"] = Float(g.slot) }
            IK.resolve(w, i, by: g, at: i.pos)
            if let p = parent { p.setAct(.none) }
            return
        }
        kid.wish = .zero
        kid.ai.timer -= dt
        if kid.ai.timer <= 0 {
            kid.ai.timer = w.rng.range(5, 8)
            kid.setAct(kid.act == .wave ? .cry : .wave)
            AI.bark(w, kid, "bark.clawKid", chance: 0.8)
        }
        if let p = parent, p.pose == .stand {
            p.wish = .zero
            var look = xz(i.pos)
            if let (g, _) = IK.nearestGuard(w, to: p.pos, within: 5) { look = xz(g.pos) }
            p.yaw = turnToward(p.yaw, yawOf(look - xz(p.pos)), 5 * dt)
            if p.act != .yell && p.act != .point { p.setAct(.yell) }
            p.ai.timer -= dt
            if p.ai.timer <= 0 {
                p.ai.timer = w.rng.range(6, 9)
                p.setAct(p.act == .yell ? .point : .yell)
                AI.bark(w, p, "bark.clawParent", chance: 1)
            }
        }
    }

    // MARK: massage-chair hog (ASK NICELY 3x, or CLINCH + THROW him out; tasing him = complaint)

    static func beginMassageHog(_ w: World) -> Incident? {
        guard let (p, lv, si) = facadeSpot(w, prefer: [.electronics, .gifts, .sports], levels: [0, 1]) else { return nil }
        let s = w.mall.stores[si]
        let inc = w.newIncident(.massageHog, at: p, level: lv, timeLeft: 100)
        inc.store = si
        inc.spotted = true
        let hog = IK.person(w, inc, .shopper, at: p, level: lv, yaw: yawOf(s.facing), suspect: true)
        hog.seed = CalloutKit.seed(w, man: true)
        hog.setPose(.sit)
        hog.setAct(.sleep)
        hog.ai.tag = 1
        hog.ai.timer = 3
        inc.vars["seat"] = 1
        announce(w, inc, "disp.massageHog")
        return inc
    }

    static func stepMassageHog(_ w: World, _ i: Incident, _ dt: Float) {
        guard let hog = IK.mainSuspect(w, i) else { IK.fail(w, i); return }
        if isDone(hog) { return }
        if hog.pose == .tased && hog.ai.once & 2 == 0 {
            hog.ai.once |= 2
            if let g = CalloutKit.blame(w, hog) {
                Shift.complaint(w, guardChar: g, victim: hog, "pop.complaintHog")
                w.combat.complaintsFiled += 1
            }
        }
        if hog.pose != .sit {
            // out of the chair: thrown, grabbed, tased... the chair is free either way
            if hog.ai.once & 8 == 0 {
                hog.ai.once |= 8
                let g = CalloutKit.blame(w, hog)
                if let g = g { i.vars["by"] = Float(g.slot) }
                w.popup("pop.hogGone", at: i.pos, style: 2)
                IK.update(w, i, "upd.hogLeft")
                AI.bark(w, hog, "bark.hogLeave", chance: 1)
                hog.flags.remove(.suspect)
                IK.resolve(w, i, by: g, at: i.pos)
                IK.send(w, hog)
            }
            return
        }
        hog.wish = .zero
        hog.ai.timer -= dt
        if hog.ai.timer <= 0 {
            hog.ai.timer = w.rng.range(6, 10)
            hog.setAct(hog.act == .sleep ? .none : .sleep)
            AI.bark(w, hog, "bark.hog", chance: 0.7)
        }
        if let (g, _) = IK.nearestGuard(w, to: hog.pos, within: 3), hog.act == .sleep {
            hog.setAct(.none)
            hog.yaw = turnToward(hog.yaw, yawOf(V2(g.pos.x - hog.pos.x, g.pos.z - hog.pos.z)), 0.3)
        }
    }

    /// INTERVIEW finished on the hog ("ASK NICELY").
    static func hogAsked(_ w: World, _ i: Incident, _ hog: Char, by g: Char) {
        guard hog.pose == .sit, hog.ai.once & 8 == 0 else { return }
        let n = Int(IK.get(i, "asks")) + 1
        i.vars["asks"] = Float(n)
        i.progress = Float(n) / Float(Tune.hogAsks)
        w.emit(.statement, a: hog.id, b: 0, pos: hog.eye, value: Int32(i.id), text: Lines.id("stmt.hog.\(min(n, 3))"))
        if n < Tune.hogAsks {
            if n == 1 { IK.update(w, i, "upd.hogNo") }
            AI.bark(w, hog, "bark.hogNo", chance: 1)
            return
        }
        hog.ai.once |= 8
        hog.setPose(.stand)
        hog.setAct(.none)
        hog.pos += fwd(hog.yaw) * 0.5
        hog.flags.remove(.suspect)
        i.vars["by"] = Float(g.slot)
        w.popup("pop.hogGone", at: i.pos, style: 2)
        IK.update(w, i, "upd.hogLeft")
        AI.bark(w, hog, "bark.hogLeave", chance: 1)
        IK.resolve(w, i, by: g, at: i.pos)
        IK.send(w, hog)
    }

    // MARK: escalator proposal (WRAP IT UP; touching them = a huge complaint)

    static func beginProposal(_ w: World) -> Incident? {
        let m = w.mall
        let lanes = m.escalators.filter { $0.up }
        var base: V2
        var lv = 0
        var axis = V2(1, 0)
        if let e = w.rng.pick(lanes.filter { $0.lower == 0 }) ?? w.rng.pick(lanes) {
            base = e.bottom - e.axis * 2.3
            lv = e.lower
            axis = e.axis
        } else {
            guard let (p, l, _) = facadeSpot(w) else { return nil }
            base = xz(p); lv = l
        }
        var bp = base
        m.pushOut(&bp, level: lv, y: Mall.floorY[lv], radius: 0.5)
        let y = Mall.floorY[lv]
        let side = V2(-axis.y, axis.x)
        let inc = w.newIncident(.proposal, at: v3(bp, y), level: lv, timeLeft: 90)
        inc.store = IK.nearestStore(w, level: lv, p: bp)
        inc.spotted = true
        let manP = bp - side * 0.45
        let herP = bp + side * 0.45
        let man = IK.person(w, inc, .shopper, at: v3(manP, y), level: lv, yaw: yawOf(herP - manP), suspect: false)
        man.seed = CalloutKit.seed(w, man: true)
        man.setPose(.crouch)
        man.setAct(.talk)
        man.ai.tag = 1
        man.ai.timer = 2
        let her = IK.person(w, inc, .shopper, at: v3(herP, y), level: lv, yaw: yawOf(manP - herP), suspect: false)
        her.seed = CalloutKit.seed(w, man: false)
        her.setAct(.handsUp)
        her.ai.tag = 2
        her.ai.timer = 3
        let ring = IK.giveProp(w, .ring, to: man)
        inc.vars["ring"] = Float(ring.id)
        inc.vars["gather"] = 2
        announce(w, inc, "disp.proposal")
        gatherCrowd(w, at: inc.pos, max: 6)
        return inc
    }

    static func stepProposal(_ w: World, _ i: Incident, _ dt: Float) {
        let pair = IK.suspects(w, i)
        guard let man = pair.first(where: { $0.ai.tag == 1 }), let her = pair.first(where: { $0.ai.tag == 2 }) else { IK.fail(w, i); return }
        // somebody tackled / tased / grabbed the proposal
        for c in pair where CalloutKit.knocked(c) && c.ai.once & 4 == 0 {
            c.ai.once |= 4
            if let g = CalloutKit.blame(w, c) {
                Shift.complaint(w, guardChar: g, victim: c, "pop.complaintProposal")
                w.combat.complaintsFiled += 1
            }
            if let r = w.props.first(where: { Float($0.id) == IK.get(i, "ring") }) { r.heldBy = 0; r.life = 30 }
            IK.fail(w, i, update: "upd.proposalRuined")
            AIReact.laughAt(w, i.pos)
            for o in pair { IK.send(w, o) }
            return
        }
        i.vars["gather"] = IK.get(i, "gather") - dt
        if IK.get(i, "gather") <= 0 { i.vars["gather"] = 9; gatherCrowd(w, at: i.pos, max: 3) }
        for c in pair where c.pose == .stand || c.pose == .crouch { c.wish = .zero }
        man.ai.timer -= dt
        if man.ai.timer <= 0 {
            man.ai.timer = w.rng.range(5.5, 8)
            AI.bark(w, man, "bark.proposal", chance: 1)
        }
        her.ai.timer -= dt
        if her.ai.timer <= 0 && her.pose == .stand {
            her.ai.timer = w.rng.range(3, 5)
            her.setAct(her.act == .handsUp ? .cry : .handsUp)
        }
    }

    /// INTERVIEW finished on the couple ("WRAP IT UP"): she answers.
    static func proposalWrapped(_ w: World, _ i: Incident, by g: Char) {
        let pair = IK.suspects(w, i)
        guard i.state == .active, let man = pair.first(where: { $0.ai.tag == 1 }), let her = pair.first(where: { $0.ai.tag == 2 }) else { return }
        w.emit(.statement, a: man.id, b: her.id, pos: man.eye, value: Int32(i.id), text: Lines.id("stmt.proposal"))
        let yes = hashf(man.seed, UInt32(i.id)) < 0.72
        if man.pose == .crouch { man.setPose(.stand) }
        i.vars["by"] = Float(g.slot)
        i.progress = 1
        if yes {
            w.bark(her, "bark.proposalYes")
            her.ai.barkCD = 4
            her.setAct(.cheer)
            man.setAct(.cheer)
            w.popup("pop.saidYes", at: i.pos, style: 2)
            IK.update(w, i, "upd.proposalYes")
            AIReact.cheerAt(w, i.pos)
        } else {
            w.bark(her, "bark.proposalNo")
            her.ai.barkCD = 4
            her.setAct(.shrug)
            man.setAct(.cry)
            w.popup("pop.saidNo", at: i.pos, style: 1)
            IK.update(w, i, "upd.proposalNo")
            AIReact.laughAt(w, i.pos)
        }
        IK.resolve(w, i, by: g, at: i.pos)
    }

    // MARK: free-sample bandit (bolts when a guard gets close: chase + cuff)

    static func sampleStops(_ w: World) -> [Int] {
        let idx = AIIndex.d
        let q = idx.counters.compactMap { idx.queue[$0] }
        if q.count >= 2 { return q }
        return idx.shopStores.compactMap { idx.doorOut[$0] }.filter { w.mall.nav[$0].level == 0 }
    }

    static func beginSampleBandit(_ w: World) -> Incident? {
        let stops = sampleStops(w)
        guard let n = w.rng.pick(stops) else { return nil }
        let np = w.mall.nav[n]
        let inc = w.newIncident(.sampleBandit, at: np.pos, level: np.level, timeLeft: 95)
        inc.store = IK.nearestStore(w, level: np.level, p: xz(np.pos))
        let c = IK.person(w, inc, .shopper, at: np.pos, level: np.level, yaw: w.rng.range(-3, 3))
        c.seed = CalloutKit.seed(w, man: true)
        c.ai.cur = n
        c.ai.timer = 2
        c.setAct(.eat)
        c.ai.script = 1
        let tray = IK.giveProp(w, .sampleTray, to: c)
        inc.vars["tray"] = Float(tray.id)
        inc.vars["node"] = Float(n)
        inc.spotted = true
        announce(w, inc, "disp.sampleBandit")
        return inc
    }

    static func stepSampleBandit(_ w: World, _ i: Incident, _ dt: Float) {
        guard let c = IK.mainSuspect(w, i) else { IK.checkAll(w, i); if i.state == .active && i.suspects.isEmpty { IK.fail(w, i) }; return }
        if IK.arrested(w, i, c) {
            if let t = w.props.first(where: { Float($0.id) == IK.get(i, "tray") }) { t.heldBy = 0; t.life = 30 }
            IK.checkAll(w, i)
            return
        }
        if isDone(c) { IK.checkAll(w, i); return }
        IK.syncPos(w, i, c)
        guard c.pose == .stand else { c.wish = .zero; return }
        if c.ai.script < 90 {
            c.ai.mood -= dt
            if c.ai.mood <= 0 {
                c.ai.mood = 0.3
                if let (g, _) = IK.nearestGuard(w, to: c.pos, within: 4.5), IK.canSee(w, g, c) { IK.bolt(w, i, c, key: "bark.sampleRun"); return }
            }
        }
        switch c.ai.script {
        case 0:
            if IK.goTo(w, c, node: Int(IK.get(i, "node")), speed: 1.45, dt: dt) {
                c.ai.script = 1
                c.ai.timer = w.rng.range(2.2, 3.6)
                c.setAct(.eat)
                AI.bark(w, c, "bark.sample", chance: 0.7)
            }
        case 1:
            c.wish = .zero
            c.ai.timer -= dt
            if c.ai.timer <= 0 {
                Shift.stolen(w, 4)
                c.setAct(.none)
                let stops = sampleStops(w).filter { $0 != Int(IK.get(i, "node")) && dist2(w.mall.nav[$0].pos, c.pos) < 40 }
                if let n = w.rng.pick(stops) { i.vars["node"] = Float(n); AIMove.clearPath(c) }
                c.ai.script = 0
            }
        default:
            c.setAct(.none)
            if IK.runToExit(w, c, speed: Tune.thiefRun * 0.92, dt: dt) { IK.escape(w, i, c, stolen: 40) }
        }
    }

    // MARK: grown man on a kiddie car (TACKLE him off, cuff)

    static func beginKiddieRider(_ w: World) -> Incident? {
        var lv = 0
        var nodes: [Int] = []
        if let fc = w.mall.stores.first(where: { $0.kind == .foodCourt }) {
            lv = fc.level
            nodes = AIIndex.d.walk[min(lv, 2)].filter { fc.rect.inflated(4).contains(xz(w.mall.nav[$0].pos)) }
        }
        if nodes.isEmpty { lv = 0; nodes = AIIndex.d.walk[0] }
        guard let n = w.rng.pick(nodes) else { return nil }
        let np = w.mall.nav[n]
        let inc = w.newIncident(.kiddieRider, at: np.pos, level: lv, timeLeft: 85)
        inc.store = IK.nearestStore(w, level: lv, p: xz(np.pos))
        inc.spotted = true
        let c = IK.person(w, inc, .shopper, at: np.pos, level: lv, yaw: w.rng.range(-3, 3))
        c.seed = CalloutKit.seed(w, man: true)
        c.setPose(.sit)
        c.setAct(.drive)
        c.ai.script = 0
        let car = w.newProp(.kiddieCar, at: c.pos, level: lv)
        car.yaw = c.yaw
        car.life = 900
        inc.vars["car"] = Float(car.id)
        inc.vars["tx"] = c.pos.x; inc.vars["tz"] = c.pos.z
        announce(w, inc, "disp.kiddieRider")
        return inc
    }

    static func stepKiddieRider(_ w: World, _ i: Incident, _ dt: Float) {
        let car = w.props.first { Float($0.id) == IK.get(i, "car") }
        guard let c = IK.mainSuspect(w, i) else { IK.checkAll(w, i); if i.state == .active && i.suspects.isEmpty { IK.fail(w, i) }; return }
        if IK.arrested(w, i, c) { car?.life = 40; IK.checkAll(w, i); return }
        if isDone(c) { IK.checkAll(w, i); return }
        IK.syncPos(w, i, c)
        car?.life = max(car?.life ?? 0, 60)
        if c.ai.script == 0 {
            if c.pose != .sit {
                // knocked off the car
                c.ai.script = 1
                c.ai.timer = 0
                c.setAct(.none)
                IK.update(w, i, "upd.kiddieOff")
                return
            }
            drive(w, i, c, car, dt)
            return
        }
        // off the car: if he gets up before the cuffs, he walks back and climbs on again
        guard c.pose == .stand, let k = car else { c.wish = .zero; return }
        if IK.goToPos(w, c, pos: xz(k.pos), level: k.level, speed: 2.2, dt: dt) || dist2(c.pos, k.pos) < 0.9 {
            c.wish = .zero
            c.vel = .zero
            c.pos = V3(k.pos.x, c.pos.y, k.pos.z)
            c.yaw = k.yaw
            c.setPose(.sit)
            c.setAct(.drive)
            c.ai.script = 0
            AI.bark(w, c, "bark.kiddie", chance: 1)
        }
    }

    /// The seated rider is moved here (Physics leaves seated people alone): straight lines between open spots.
    private static func drive(_ w: World, _ i: Incident, _ c: Char, _ car: Prop?, _ dt: Float) {
        let m = w.mall
        var t = V2(IK.get(i, "tx"), IK.get(i, "tz"))
        if simd_length(t - xz(c.pos)) < 0.8 || c.ai.timer2 > 9 {
            c.ai.timer2 = 0
            for _ in 0..<8 {
                guard let n = IK.randomWalkNode(w, level: c.level) else { break }
                let p = xz(m.nav[n].pos)
                let d = simd_length(p - xz(c.pos))
                if d > 5 && d < 24 && m.segmentClear(c.level, xz(c.pos), p) { t = p; break }
            }
            i.vars["tx"] = t.x; i.vars["tz"] = t.y
        }
        c.ai.timer2 += dt
        let dv = t - xz(c.pos)
        let d = simd_length(dv)
        let dir = d > 0.01 ? dv / d : fwd2(c.yaw)
        c.yaw = turnToward(c.yaw, yawOf(dir), 2.6 * dt)
        let f = fwd2(c.yaw)
        let sp = Tune.kiddieSpeed * (0.6 + 0.4 * max(0, simd_dot(f, dir)))
        var np = xz(c.pos) + f * sp * dt
        let pushed = m.pushOut(&np, level: c.level, y: c.pos.y, radius: 0.4)
        if m.hasFloor(c.level, np) && !m.occBlocked(c.level, np) || pushed == .zero {
            c.pos.x = np.x; c.pos.z = np.y
        } else {
            c.ai.timer2 = 10                                    // blocked: pick a new heading next tick
        }
        c.vel = V3(f.x * sp, 0, f.y * sp)
        c.speed = sp
        c.wish = .zero
        if let k = car { k.pos = V3(c.pos.x, Mall.floorY[c.level], c.pos.z); k.yaw = c.yaw; k.level = c.level }
        // bumping into people
        c.ai.t3 -= dt
        if c.ai.t3 <= 0 {
            for o in w.chars where o !== c && AI.isCrowd(o.arch) && o.pose == .stand && o.level == c.level {
                if dist2(o.pos, c.pos) < 0.75 {
                    Combat.stagger(w, o, by: c)
                    o.vel += V3(f.x * 1.5, 0, f.y * 1.5)
                    Shift.rating(w, -0.2)
                    c.ai.t3 = 1.4
                    AI.bark(w, c, "bark.kiddieBump", chance: 0.7)
                    break
                }
            }
            if c.ai.t3 <= 0 { c.ai.t3 = 0.2 }
        }
        AI.bark(w, c, "bark.kiddie", chance: 0.006)
    }

    // MARK: detective cases (begin; the rest is Sim/Investigate.swift)

    static func beginSantaBrawl(_ w: World) -> Incident? {
        let lv = w.rng.chance(0.65) ? 0 : 1
        guard let node = IK.randomWalkNode(w, level: lv) else { return nil }
        let n = w.mall.nav[node]
        let inc = w.newIncident(.santaBrawl, at: n.pos, level: lv, timeLeft: 80)
        inc.store = IK.nearestStore(w, level: lv, p: xz(n.pos))
        let santa = IK.person(w, inc, .santa, at: n.pos + V3(0.8, 0, 0), level: lv, yaw: yawOf(V2(-1, 0)))
        let dad = IK.person(w, inc, .parent, at: n.pos - V3(0.8, 0, 0), level: lv, yaw: yawOf(V2(1, 0)))
        dad.seed = CalloutKit.seed(w, man: true)
        for (k, b) in [santa, dad].enumerated() {
            b.setAct(.brawl)
            b.ai.timer = w.rng.range(0.4, 1.1)
            b.ai.tag = k + 1
        }
        inc.vars["truth"] = Float(w.rng.chance(0.55) ? santa.id : dad.id)
        // the kid who saw Santa get into it
        var kp = xz(n.pos) + V2(0, 2.6)
        w.mall.pushOut(&kp, level: lv, y: n.pos.y, radius: 0.3)
        let kid = IK.person(w, nil, .kid, at: v3(kp, n.pos.y), level: lv, yaw: yawOf(xz(n.pos) - kp), suspect: false)
        kid.setAct(.cry)
        inc.vars["kid"] = Float(kid.id)
        AI.bark(w, santa, "bark.santa", chance: 1)
        announce(w, inc, "disp.santaBrawl")
        gatherCrowd(w, at: n.pos, max: 5)
        return inc
    }

    static func beginDispute(_ w: World) -> Incident? {
        let idx = AIIndex.d
        guard let si = w.rng.pick(idx.shopStores), let out = idx.doorOut[si] else { return nil }
        let s = w.mall.stores[si]
        var p = xz(w.mall.nav[out].pos) + s.facing * 0.8
        w.mall.pushOut(&p, level: s.level, y: s.y, radius: 0.6)
        let side = V2(-s.facing.y, s.facing.x)
        let inc = w.newIncident(.dispute, at: v3(p, s.y), level: s.level, timeLeft: Tune.investigateTime)
        inc.store = si
        inc.spotted = true
        let ap = p - side * 0.85, bp = p + side * 0.85
        let a = IK.person(w, inc, .shopper, at: v3(ap, s.y), level: s.level, yaw: yawOf(bp - ap), suspect: false)
        a.seed = CalloutKit.seed(w, man: true)
        let b = IK.person(w, inc, w.rng.chance(0.5) ? .shopper : .teen, at: v3(bp, s.y), level: s.level, yaw: yawOf(ap - bp), suspect: false)
        b.seed = CalloutKit.seed(w, man: w.rng.chance(0.4))
        a.setAct(.yell)
        b.setAct(.point)
        announce(w, inc, "disp.dispute")
        Investigate.begin(w, inc, involved: [a, b], truth: w.rng.chance(0.5) ? a : b, radio: false)
        return inc
    }
}
