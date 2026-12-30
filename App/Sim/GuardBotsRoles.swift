import Foundation
import simd

// Bot guards: role-aware speeds (MoveSpeed), the new callouts (claw machine, massage chair, proposal, lights out,
// mannequin, restroom kid), detective work (interviews, CCTV, ACCUSE), the supervisor's ASSIGN / CALL BACKUP, the
// LOCKUP checklist (lock exits, search flagged stores) and the monster night (walk to the cars, then run for the
// security office or drive the patrol car away). Fighting / subduing stays in GuardBots.chase, which asks CombatBots
// first. Bots press buttons through w.aiw.botActions like humans.

extension GuardBots {
    // MARK: speeds

    /// Ground speed a bot asks for: walk / jog / sprint like a human stick (newbies sprint 12% faster).
    static func botSpeed(_ g: Char, dist d: Float, chasing: Bool) -> Float {
        if d > 7 || chasing { return MoveSpeed.speed(stick: V2(0, 1), sprint: true, role: g.role) }
        if d > 3 { return MoveSpeed.speed(stick: V2(0, 0.9), sprint: false, role: g.role) }
        return MoveSpeed.speed(stick: V2(0, 0.62), sprint: false, role: g.role)
    }

    /// Wiggle cadence when held (the monster's grip is hard to break: bots usually get thrown).
    static func wiggleGap(_ w: World, _ g: Char) -> Float {
        if let h = w.char(g.heldBy), h.arch == .monster { return 0.32 }
        return 0.12
    }

    // MARK: supervisor duties (ASSIGN / CALL BACKUP)

    static func supervise(_ w: World, _ g: Char, _ slot: Int) {
        guard RolePerks.canAssign(g.role), w.team.phase == .open || w.team.phase == .closing else { return }
        w.aiw.supervisorT -= 0.4
        if w.aiw.supervisorT > 0 { return }
        w.aiw.supervisorT = w.rng.range(5, 8)
        // the newest unassigned callout goes to the nearest teammate who isn't busy
        let open = w.incidents.filter { $0.state == .active && $0.assigned < 0 && $0.kind != .lockup && $0.kind != .monster }
        if let inc = open.max(by: { $0.id < $1.id }) {
            var best = -1
            var bd = Float.greatestFiniteMagnitude
            for (s, id) in w.guards where s != slot {
                guard let o = w.char(id), o.pose != .gone else { continue }
                let busy = isBot(w, slot: s, o) && o.ai.botMode == 1 && o.ai.botInc != inc.id
                if busy { continue }
                if w.incidents.contains(where: { $0.state == .active && $0.assigned == s }) { continue }
                let d = dist2(o.pos, inc.pos) + Float(abs(o.level - inc.level)) * 14
                if d < bd { bd = d; best = s }
            }
            if best < 0 { best = slot }
            press(w, g, .assign, target: inc.id, arg: Int16(best))
        }
        // backup on the big ones
        if let big = w.incidents.first(where: { $0.state == .active && !$0.flags.contains(.backup) &&
                                                ($0.flags.contains(.surge) || ($0.kind == .fight && $0.suspects.count >= 3) || $0.kind == .santaBrawl) }) {
            press(w, g, .backup, target: big.id)
        }
    }

    /// How attractive an incident is for this bot (lower = better), nil = skip.
    static func scoreSpecial(_ w: World, _ g: Char, _ slot: Int, _ inc: Incident, claims: Int) -> Float? {
        if inc.kind == .lockup || inc.kind == .monster { return nil }
        var cap = 2
        switch inc.kind {
        case .clawKid, .massageHog, .proposal, .restroomCry, .mannequin: cap = 1
        case .lightsOut, .dispute, .santaBrawl: cap = 2
        default: if inc.flags.contains(.investigate) { cap = 2 }
        }
        if inc.kind.isSpecial && claims >= cap && g.ai.botInc != inc.id { return nil }
        var sc = dist2(g.pos, inc.pos) + Float(abs(g.level - inc.level)) * 14
        if inc.assigned == slot { sc *= 0.3 }
        if inc.flags.contains(.backup) { sc *= 0.6 }
        return sc
    }

    // MARK: callouts

    /// Returns true when the incident was handled here.
    static func actSpecialIncident(_ w: World, _ g: Char, _ slot: Int, _ inc: Incident, _ dt: Float) -> Bool {
        if inc.flags.contains(.investigate) { investigate(w, g, slot, inc, dt); return true }
        switch inc.kind {
        case .clawKid, .lightsOut:
            if inc.kind == .lightsOut, let f = IK.suspects(w, inc).first(where: { $0.arch == .figure }),
               !Incidents.isDone(f), f.level == g.level, dist2(f.pos, g.pos) < 4.5 || (f.flags.contains(.fleeing) && dist2(f.pos, g.pos) < 9) {
                chase(w, g, f, dt)
                return true
            }
            if moveTo(w, g, inc.pos, level: inc.level, stop: 1.9, dt: dt), g.ai.botCD <= 0, g.speed < 1 {
                g.ai.botCD = 1
                face(g, toward: inc.pos, dt: 1)
                press(w, g, .context, ctx: .fix, target: inc.id)
            }
            return true
        case .massageHog:
            guard let hog = IK.mainSuspect(w, inc), hog.pose == .sit else { g.ai.botMode = 0; return true }
            talk(w, g, to: hog, dt)
            return true
        case .proposal:
            guard let man = IK.suspects(w, inc).first(where: { $0.ai.tag == 1 }) else { g.ai.botMode = 0; return true }
            talk(w, g, to: man, dt)
            return true
        case .mannequin:
            guard let m = IK.mainSuspect(w, inc), m.ai.once & 8 == 0 else { g.ai.botMode = 0; return true }
            if moveTo(w, g, m.pos, level: m.level, stop: 1.3, dt: dt) { face(g, toward: m.pos, dt: dt) }
            return true
        case .restroomCry:
            guard let k = IK.mainSuspect(w, inc) else { g.ai.botMode = 0; return true }
            if !inc.spotted {
                moveTo(w, g, k.pos, level: k.level, stop: 1.2, dt: dt)
            } else if k.ai.script == 1 && k.ai.leader == g.id {
                if moveTo(w, g, w.mall.infoDesk.pos, level: 0, stop: 1.8, dt: dt) { g.wish = .zero }
            } else if k.ai.script == 0, moveTo(w, g, k.pos, level: k.level, stop: 1.6, dt: dt), g.ai.botCD <= 0 {
                g.ai.botCD = 0.8
                press(w, g, .context, ctx: .help, target: k.id)
            }
            return true
        case .lockup, .monster:
            g.wish = .zero
            return true
        default:
            return false
        }
    }

    /// Walk up to someone and INTERVIEW them (stand still while it runs).
    static func talk(_ w: World, _ g: Char, to p: Char, _ dt: Float) {
        if moveTo(w, g, p.pos, level: p.level, stop: 1.6, dt: dt) {
            face(g, toward: p.pos, dt: dt)
            if g.ai.botCD <= 0 && g.speed < 1 {
                g.ai.botCD = 1
                press(w, g, .context, ctx: .interview, target: p.id, aim: p.eye)
            }
        }
    }

    // MARK: detective work

    static func investigate(_ w: World, _ g: Char, _ slot: Int, _ inc: Incident, _ dt: Float) {
        let inv = Investigate.involvedChars(w, inc)
        guard inv.count >= 2 else { g.ai.botMode = 0; return }
        let clues = Investigate.clueCount(inc)
        // enough to go on: point at somebody (bots get it right ~75%, ~95% with the footage)
        if clues >= 2 {
            let p: Float = inc.clues.contains(.cctv) ? 0.95 : Tune.botAccuseRight
            let right = hashf(UInt32(inc.id) &* 2654435761 &+ 7, 77) < p
            guard let truth = inv.first(where: { $0.id == inc.truth }) ?? inv.first else { return }
            let pick = right ? truth : (inv.first { $0 !== truth } ?? truth)
            if moveTo(w, g, pick.pos, level: pick.level, stop: 2.6, dt: dt) {
                face(g, toward: pick.pos, dt: dt)
                g.ai.botAskT += dt
                if g.ai.botAskT > 1.2 && g.ai.botCD <= 0 {
                    g.ai.botCD = 1
                    g.ai.botAskT = 0
                    press(w, g, .accuse, target: pick.id, arg: Int16(truncatingIfNeeded: Int(inc.id)), aim: pick.eye)
                }
            }
            return
        }
        g.ai.botAskT = 0
        // the detective checks the cameras once somebody has talked
        if g.role == .detective, clues >= 1, !inc.clues.contains(.cctv), let stand = MallLot.cctvStand(w.mall) {
            if moveTo(w, g, stand, level: 0, stop: 1.0, dt: dt), g.ai.botCD <= 0, g.speed < 1 {
                g.ai.botCD = 1
                press(w, g, .context, ctx: .cctv, target: inc.id)
            }
            return
        }
        // interview whoever hasn't talked yet (involved first), skipping people another guard is already on
        var targets: [Char] = inv
        for id in inc.witnesses { if let c = w.char(id), c.flags.contains(.witness) { targets.append(c) } }
        var best: Char? = nil
        var bd = Float.greatestFiniteMagnitude
        for p in targets where p.ai.once & 1 == 0 {
            var taken = false
            for (s, _) in w.guards where s != slot { if let wk = w.aiw.work[s], wk.kind == .interview, wk.target == p.id { taken = true } }
            if taken { continue }
            let d = dist2(p.pos, g.pos) + (p.flags.contains(.involved) ? 0 : 6)
            if d < bd { bd = d; best = p }
        }
        if let p = best { talk(w, g, to: p, dt); return }
        // everybody talked: ask the involved ones a question while the team thinks
        if let p = inv.first, moveTo(w, g, p.pos, level: p.level, stop: 2.2, dt: dt), g.ai.botCD <= 0 {
            g.ai.botCD = 2
            press(w, g, .ask, target: p.id, arg: Int16(w.rng.int(3)), aim: p.eye)
        }
    }

    // MARK: LOCKUP + the monster night

    /// Returns true during LOCKUP (the bot's whole job then).
    static func lockupThink(_ w: World, _ g: Char, _ slot: Int, _ dt: Float) -> Bool {
        guard w.team.phase == .lockup else { return false }
        switch w.aiw.lock.stage {
        case 1: checklist(w, g, slot, dt)
        case 2: walkOut(w, g, slot, dt)
        case 3: survive(w, g, slot, dt)
        default:
            if g.pose == .ride, let v = w.vehicle(g.veh), v.driver == g.id { v.speed = approach(v.speed, 0, 8 * dt) }
            g.wish = .zero
        }
        return true
    }

    static func itemOpen(_ w: World, _ item: Int) -> Bool {
        if item < 0 { return false }
        if item < 100 { return item < Lockup.exitCount(w) && w.exitsLocked & Lockup.bit(item) == 0 }
        let s = item - 100
        return w.aiw.lock.flagged.contains(s) && !w.aiw.lock.searched.contains(s)
    }

    static func checklist(_ w: World, _ g: Char, _ slot: Int, _ dt: Float) {
        if !itemOpen(w, g.ai.botAux) {
            g.ai.botAux = -1
            var best = -1
            var bd = Float.greatestFiniteMagnitude
            var claimed: [Int] = []
            for (s, id) in w.guards where s != slot { if let o = w.char(id), isBot(w, slot: s, o) { claimed.append(o.ai.botAux) } }
            for (p, lv, store, exit) in Lockup.openItems(w) {
                let item = exit >= 0 ? exit : 100 + store
                if claimed.contains(item) { continue }
                let d = dist2(p, g.pos) + Float(abs(lv - g.level)) * 18
                if d < bd { bd = d; best = item }
            }
            if best < 0 {
                // everything is claimed: help with the nearest open one anyway
                for (p, lv, store, exit) in Lockup.openItems(w) {
                    let d = dist2(p, g.pos) + Float(abs(lv - g.level)) * 18
                    if d < bd { bd = d; best = exit >= 0 ? exit : 100 + store }
                }
            }
            g.ai.botAux = best
        }
        let item = g.ai.botAux
        if item < 0 {
            if let door = MallLot.officeDoor(w.mall) { moveTo(w, g, v3(door, 0), level: 0, stop: 2, dt: dt) } else { g.wish = .zero }
            return
        }
        if item < 100 {
            let spot = MallLot.lockSpot(w.mall, item)
            if moveTo(w, g, spot, level: 0, stop: 1.1, dt: dt), g.ai.botCD <= 0, g.speed < 1 {
                g.ai.botCD = 1
                press(w, g, .context, ctx: .lock, target: UInt16(item))
                AI.bark(w, g, "bark.botLock", chance: 0.25)
            }
        } else {
            let s = w.mall.stores[item - 100]
            if moveTo(w, g, v3(s.doorOut, s.y), level: s.level, stop: 1.3, dt: dt), g.ai.botCD <= 0, g.speed < 1 {
                g.ai.botCD = 1
                face(g, toward: v3(s.doorIn, s.y), dt: 1)
                press(w, g, .context, ctx: .search, target: UInt16(item - 100))
                AI.bark(w, g, "bark.botSearch", chance: 0.3)
            }
        }
    }

    /// "Last walk to the cars": spread out around the patrol car / the lot spot past the open exit.
    static func walkOut(_ w: World, _ g: Char, _ slot: Int, _ dt: Float) {
        let p = Lockup.carPoint(w)
        let e = w.aiw.lock.escape
        var side = V2(1, 0)
        if e >= 0 && e < w.mall.exits.count { let f = w.mall.exits[e].facing; side = V2(-f.y, f.x) }
        let spot = p + v3(side * (Float(slot) - 1.5) * 2.4, 0)
        if moveTo(w, g, spot, level: 0, stop: 1.2, dt: dt) {
            g.wish = .zero
            g.yaw = turnToward(g.yaw, g.yaw + 0.6 * sin(Float(w.time) * 0.7 + Float(slot)), dt)     // looking around, nervous
        }
    }

    static func survive(_ w: World, _ g: Char, _ slot: Int, _ dt: Float) {
        let mon = w.char(w.aiw.lock.monster)
        if g.pose != .ride { g.ai.botStage = 0; g.ai.botT = 0 }      // (drive: the way round + the wait for a human)
        if g.pose == .ride, let v = w.vehicle(g.veh) {
            if v.driver == g.id && v.kind == .patrolCar { drive(w, v, away: mon, dt: dt, bot: g) }
            g.wish = .zero
            return
        }
        // a teammate in its hands: tase it (heroes exist)
        if let m = mon, let victim = Combat.holds(w, m), victim !== g, g.cb.taserAmmo > 0, g.ai.botTaserCD <= 0,
           dist2(m.pos, g.pos) < 9, w.mall.segmentClear(0, xz(g.pos), xz(m.pos)) {
            g.ai.botTaserCD = 3
            g.ai.botCD = 0.5
            press(w, g, .taser, aim: m.pos + V3(0, 1.5, 0))
            AI.bark(w, g, "bark.botMonster", chance: 0.5)
            return
        }
        if MallLot.inOffice(w.mall, g.pos) {
            if let c = MallLot.officeCenter(w.mall), dist2(c, g.pos) > 2.5 { moveTo(w, g, c, level: 0, stop: 1.5, dt: dt) } else { g.wish = .zero }
            return
        }
        // the patrol car right here and the thing isn't next to it: get in and drive
        if let v = w.vehicles.first(where: { $0.kind == .patrolCar }), dist2(g.pos, v.pos) < 7,
           mon.map({ dist2($0.pos, v.pos) > 7 }) ?? true, v.driver == 0 || !Vehicles.freeSeats(v).isEmpty {   // (zeros in riders = empty seats)
            if dist2(g.pos, v.pos) < 2.6 {
                g.wish = .zero
                if g.ai.botCD <= 0 { g.ai.botCD = 0.6; press(w, g, .context, ctx: .ride, target: UInt16(v.id)) }
            } else {
                moveTo(w, g, v.pos, level: 0, stop: 2.2, dt: dt, chasing: true)
            }
            return
        }
        guard let c = MallLot.officeCenter(w.mall) else { g.wish = .zero; return }
        moveTo(w, g, c, level: 0, stop: 1.5, dt: dt, chasing: true)
        if let m = mon, dist2(m.pos, g.pos) < 12 { AI.bark(w, g, "bark.botMonster", chance: 0.02) }
    }

    /// The bot drives the patrol car away from the monster until it is Tune.monsterCarSafe (+ margin) from its parking
    /// spot: a Vehicles.botDrive order to a "carrot" 16 m ahead along the ring road around the building
    /// (MallCar.cruiseRoute), in the direction that leads away from the monster (kept once chosen: g.ai.botStage = +-1).
    /// It waits a few seconds for a human teammate who is
    /// running for the car. Far enough = no new order: the order lapses and the car stops by itself.
    static func drive(_ w: World, _ v: Vehicle, away mon: Char?, dt: Float, bot g: Char) {
        let m = w.mall
        if dist2(v.pos, v.home.pos) > Tune.monsterCarSafe + 12 { return }
        // a human teammate running for the car (and the thing isn't on top of it): hold on a moment
        if g.ai.botT < 6, mon.map({ dist2($0.pos, v.pos) > 14 }) ?? true {
            for (slot, id) in w.guards where w.isHuman(slot: slot) {
                guard let h = w.char(id), h.veh == 0, h.pose == .stand, h.level == 0 else { continue }
                if dist2(h.pos, v.pos) < 14 && dist2(v.pos, v.home.pos) < 4 { g.ai.botT += dt; return }
            }
        }
        let route = MallCar.cruiseRoute(m)
        guard route.count >= 3 else { return }
        let p = xz(v.pos)
        // nearest point on the ring (segment i, parameter t)
        var bi = 0
        var bt: Float = 0
        var bd = Float.greatestFiniteMagnitude
        for i in 0..<route.count {
            let a = route[i], b = route[(i + 1) % route.count]
            let ab = b - a
            let t = clampf(simd_dot(p - a, ab) / max(simd_length_squared(ab), 1e-4), 0, 1)
            let d = simd_length(a + ab * t - p)
            if d < bd { bd = d; bi = i; bt = t }
        }
        if g.ai.botStage != 1 && g.ai.botStage != -1 {
            // pick the way round that ends farther from the monster
            let fwdP = carrot(route, bi, bt, ahead: 30, dir: 1)
            let backP = carrot(route, bi, bt, ahead: 30, dir: -1)
            if let mm = mon { g.ai.botStage = dist2(v3(fwdP, 0), mm.pos) >= dist2(v3(backP, 0), mm.pos) ? 1 : -1 }
            else { g.ai.botStage = dist2(v3(fwdP, 0), v.home.pos) >= dist2(v3(backP, 0), v.home.pos) ? 1 : -1 }
        }
        let target = carrot(route, bi, bt, ahead: 16, dir: g.ai.botStage)
        Vehicles.botDrive(w, v, to: v3(target, 0), dt: dt)
    }

    /// The point `ahead` metres along the closed ring `route` from (segment i, t), forward (dir 1) or backward (-1).
    static func carrot(_ route: [V2], _ i: Int, _ t: Float, ahead: Float, dir: Int) -> V2 {
        let n = route.count
        var seg = i
        var pos = route[i] + (route[(i + 1) % n] - route[i]) * t
        var left = ahead
        for _ in 0..<(2 * n) {
            let next = dir > 0 ? route[(seg + 1) % n] : route[seg]
            let d = simd_length(next - pos)
            if d >= left { return pos + (next - pos) / max(d, 1e-4) * left }
            left -= d
            pos = next
            seg = dir > 0 ? (seg + 1) % n : (seg - 1 + n) % n
        }
        return pos
    }
}
