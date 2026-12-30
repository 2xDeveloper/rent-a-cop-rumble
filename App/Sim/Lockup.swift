import Foundation
import simd

// LOCKUP phase (10 PM, ShiftPhase.lockup): the shoppers are gone, the team must LOCK every exit
// (ContextKind.lock, World.exitsLocked) and SEARCH the stores flagged with stragglers (ContextKind.search), tracked by
// an IncKind.lockup incident (progress = done fraction). Then, from Tune.monsterFromShift: "last walk to the cars"
// (the exit nearest the patrol car opens again) and "SOMETHING IS IN THE PARKING LOT" (IncKind.monster,
// Archetype.monster, Sim/LockupMonster.swift): survive Tune.monsterSurvive s or get every guard into the security
// office / the patrol car driven 60 m away; then Shift.endShift (report card). Shift 1 ends after the checklist.
// Shift.tick calls begin() at Tune.lockupAtClock and tick() every tick during .lockup.

/// LOCKUP + monster state (World.aiw.lock).
struct LockupState {
    var stage = 0                   // 0 not started, 1 checklist, 2 walk to the cars, 3 the monster hunt, 4 over (report pending)
    var inc: IncID = 0              // the .lockup checklist incident
    var walk: IncID = 0             // stage 2: a .lockup incident with variant 1 = "LAST WALK TO THE CARS" (GPS to the car)
    var mon: IncID = 0              // the .monster incident
    var monster: CharID = 0
    var flagged: [Int] = []         // stores with a straggler hiding inside
    var searched: [Int] = []        // stores searched so far (flagged or not)
    var escape = -1                 // the exit opened for the walk to the cars
    var t: Float = 0                // time in the current stage
    var outsideT: Float = 0         // how long somebody has been out in the lot (monster cue)
    var safeSeen: UInt8 = 0         // guard slots that already got their SAFE popup
    var endT: Float = 0             // stage 4: seconds until the report
    var grabT: Float = 0            // monster: grab cooldown
    var holdT: Float = 0            // monster: how long it has held its victim
    var roarT: Float = 6            // monster: next roar
    var pounceT: Float = 0
    var stepD: Float = 0            // footprint spacing
    var lastP: V3 = .zero
    var grabs = 0                   // tests
    var tosses = 0
    var hits = 0
    var won = 0                     // 1 survived (time), 2 everybody safe
    // the stalk (Sim/LockupStalk.swift)
    var phase = 4                   // monster: 0 hidden, 1 rise, 2 watch, 3 stalk, 4 hunt
    var phaseT: Float = 0           // seconds since it showed up
    var stalkFor: Float = 26        // the hunt starts at this phaseT at the latest
    var ducks = 0                   // WATCH: times it dropped out of sight (max 2)
    var watchT: Float = 0           // WATCH: seconds a human has had it in view
    var unseenT: Float = 0          // seconds since a human last had it in view
    var goal = V2.zero              // duck / hop target
    var moving = false
    var moveT: Float = 0
    var maxOut = 0                  // most guards out in the lot at once ("one left outside" trigger)
}

enum Lockup {
    static func bit(_ i: Int) -> UInt8 { UInt8(1) << UInt8(max(0, min(7, i))) }
    static func exitCount(_ w: World) -> Int { min(8, w.mall.exits.count) }
    static func allLocked(_ w: World) -> Bool {
        let n = exitCount(w)
        return n == 0 || (0..<n).allSatisfy { w.exitsLocked & bit($0) != 0 }
    }

    // MARK: begin

    static func begin(_ w: World) {
        guard w.team.phase != .lockup else { return }
        w.team.phase = .lockup
        w.team.phaseT = 0
        w.team.clock = Tune.lockupAtClock
        w.lights |= 0x80                                    // after-hours lighting
        standDown(w)
        w.tasks.removeAll()                                 // after hours the checklist is the only task
        w.aiw.lock = LockupState()
        w.aiw.lock.stage = 1
        let m = w.mall
        let start = exitCount(w) > 0 ? MallLot.lockSpot(m, 0) : m.infoDesk.pos
        let inc = w.newIncident(.lockup, at: start, level: 0, timeLeft: Tune.lockupChecklist)
        w.aiw.lock.inc = inc.id
        // stragglers hiding in a few stores (different floors when possible)
        let idx = Tune.shiftIndex(w.team.shift)
        let want = Tune.stragglers[min(idx, Tune.stragglers.count - 1)]
        var pool = AIIndex.d.shopStores.filter { !(AIIndex.d.browse[$0] ?? []).isEmpty }
        var levelsUsed: [Int] = []
        var tries = 0
        while w.aiw.lock.flagged.count < want && !pool.isEmpty && tries < 40 {
            tries += 1
            let k = w.rng.int(pool.count)
            let si = pool[k]
            let s = m.stores[si]
            if levelsUsed.contains(s.level) && tries < 20 && m.levelCount > 1 { continue }
            pool.remove(at: k)
            guard let spots = AIIndex.d.browse[si], let node = w.rng.pick(spots) else { continue }
            levelsUsed.append(s.level)
            let arch: Archetype = [.shopper, .teen, .elder, .shopper][w.rng.int(4)]
            let c = IK.person(w, inc, arch, at: m.nav[node].pos, level: s.level, yaw: w.rng.range(-3, 3), suspect: false)
            c.setPose(.crouch)
            c.flags.insert(.hiding)
            c.ai.tag = si
            c.ai.script = 0
            w.aiw.lock.flagged.append(si)
        }
        inc.store = w.aiw.lock.flagged.first ?? -1
        w.emit(.lockupStart, pos: start)
        Incidents.announce(w, inc, "disp.lockup")
        retarget(w, inc)
    }

    /// Leftover callouts close quietly, the last shoppers and the staff go home (the mall is empty after hours).
    static func standDown(_ w: World) {
        for i in w.incidents where i.state == .active {
            i.state = .failed
            i.doneT = 0
        }
        for c in w.chars where !c.isGuard && !c.remove {
            if AI.isCrowd(c.arch) || c.arch == .clerk || c.arch == .foodWorker { c.remove = true }
        }
        for slot in Array(w.aiw.work.keys) { w.aiw.work[slot] = nil }
    }

    // MARK: per tick (phase level)

    static func tick(_ w: World, dt: Float) {
        w.aiw.lock.t += dt
        if w.team.phaseT > Tune.lockupSeconds && w.aiw.lock.stage < 4 { finish(w, after: 0.1) }
        switch w.aiw.lock.stage {
        case 0:
            // started by a launch flag / test without begin(): treat as over
            finish(w, after: 0.5)
        case 2:
            walkOutTick(w, dt: dt)
        case 3:
            if let i = w.incident(w.aiw.lock.mon), i.state == .active {
                LockupMonster.tick(w, i, dt: dt)
                safetyTick(w, i)
            } else {
                finish(w, after: 3)
            }
        case 4:
            if w.aiw.lock.monster != 0, let m = w.char(w.aiw.lock.monster) { LockupMonster.leave(w, m, dt: dt) }
            w.aiw.lock.endT -= dt
            if w.aiw.lock.endT <= 0 {
                if let m = w.char(w.aiw.lock.monster) { m.remove = true }
                w.aiw.lock.monster = 0
                w.aiw.lock.stage = 5
                Shift.endShift(w)
            }
        default: break
        }
    }

    static func finish(_ w: World, after s: Float) {
        guard w.aiw.lock.stage < 4 else { return }
        w.aiw.lock.stage = 4
        w.aiw.lock.endT = s
        w.aiw.lock.t = 0
        if let i = w.incident(w.aiw.lock.inc), i.state == .active { i.state = .failed; i.doneT = 0 }
        if let i = w.incident(w.aiw.lock.walk), i.state == .active { i.state = .resolved; i.doneT = 0 }
        if let i = w.incident(w.aiw.lock.mon), i.state == .active { i.state = .resolved; i.doneT = 0 }
    }

    // MARK: the checklist

    static func stepChecklist(_ w: World, _ i: Incident, _ dt: Float) {
        if i.variant == 1 { walkStep(w, i); return }                    // stage 2: the walk to the cars
        // stragglers: hidden ones stay crouched; found ones walk out through the security office
        for c in IK.suspects(w, i) {
            if c.flags.contains(.hiding) {
                c.wish = .zero
                if c.pose == .stand { c.setPose(.crouch) }
                continue
            }
            if c.ai.script == 50 {
                guard c.pose == .stand else { c.wish = .zero; continue }
                if let door = MallLot.officeDoor(w.mall) {
                    if c.level != 0 || dist2(c.pos, v3(door, 0)) > 1.3 {
                        if IK.goToPos(w, c, pos: door, level: 0, speed: 2.0, dt: dt) { IK.puff(w, c) }
                    } else { IK.puff(w, c) }
                } else if c.ai.script == 50 {
                    IK.send(w, c)
                }
            }
        }
        i.progress = progress(w)
        if i.progress >= 1 { complete(w, i, by: nil); return }
        retarget(w, i)
    }

    static func total(_ w: World) -> Int { exitCount(w) + w.aiw.lock.flagged.count }

    static func doneCount(_ w: World) -> Int {
        var n = 0
        for e in 0..<exitCount(w) where w.exitsLocked & bit(e) != 0 { n += 1 }
        for s in w.aiw.lock.flagged where w.aiw.lock.searched.contains(s) { n += 1 }
        return n
    }

    static func progress(_ w: World) -> Float {
        let t = total(w)
        return t == 0 ? 1 : Float(doneCount(w)) / Float(t)
    }

    /// Open checklist items: (position, level, store or -1, exit or -1).
    static func openItems(_ w: World) -> [(V3, Int, Int, Int)] {
        var out: [(V3, Int, Int, Int)] = []
        for e in 0..<exitCount(w) where w.exitsLocked & bit(e) == 0 { out.append((MallLot.lockSpot(w.mall, e), 0, -1, e)) }
        for si in w.aiw.lock.flagged where !w.aiw.lock.searched.contains(si) {
            let s = w.mall.stores[si]
            out.append((v3(s.doorOut, s.y), s.level, si, -1))
        }
        return out
    }

    /// GPS: the incident points at the open item nearest the first human guard (else slot 0).
    static func retarget(_ w: World, _ i: Incident) {
        var ref: Char? = nil
        for slot in w.guards.keys.sorted() where w.isHuman(slot: slot) { ref = w.guardChar(slot: slot); break }
        if ref == nil { ref = w.guardChar(slot: w.guards.keys.sorted().first ?? 0) }
        let items = openItems(w)
        guard !items.isEmpty else { return }
        var best = items[0]
        var bd = Float.greatestFiniteMagnitude
        for it in items {
            let d = ref.map { dist2($0.pos, it.0) + Float(abs($0.level - it.1)) * 16 } ?? 0
            if d < bd { bd = d; best = it }
        }
        i.pos = best.0
        i.level = best.1
        i.store = best.2
    }

    static func complete(_ w: World, _ i: Incident, by g: Char?) {
        guard i.state == .active else { return }
        i.progress = 1
        IK.resolve(w, i, by: g ?? w.guardChar(slot: IK.creditSlot(w, i)), at: i.pos)
        IK.update(w, i, "upd.lockupDone")
        afterChecklist(w)
    }

    static func checklistTimeout(_ w: World, _ i: Incident) {
        if i.variant == 1 { spawnMonster(w); return }                   // nobody went out: it comes anyway
        i.progress = progress(w)
        IK.fail(w, i, update: "upd.lockupFail")
        for c in IK.suspects(w, i) where c.flags.contains(.hiding) {
            w.popup("pop.lockedIn", at: c.pos, style: 1)
            c.remove = true
        }
        afterChecklist(w)
    }

    static func afterChecklist(_ w: World) {
        guard w.aiw.lock.stage == 1 else { return }
        if w.team.shift >= Tune.monsterFromShift && !w.mall.exits.isEmpty {
            beginWalkOut(w)
        } else {
            finish(w, after: 4)
        }
    }

    // MARK: LOCK / SEARCH (context presses + finished work)

    static func context(_ w: World, _ c: Char, _ a: PlayerAction) {
        guard w.team.phase == .lockup, w.aiw.lock.stage == 1, c.pose == .stand, c.slot >= 0 else { return }
        switch a.ctx {
        case .lock:
            let e = Int(a.target)
            guard e >= 0, e < exitCount(w), w.exitsLocked & bit(e) == 0, c.level == 0 else { return }
            let s = MallLot.lockSpot(w.mall, e)
            guard dist2(c.pos, s) < 3.2 else { return }
            _ = Tasks.startWork(w, c, c.slot, GuardWork(kind: .lock, inc: w.aiw.lock.inc, decal: 0, pos: s, level: 0, t: 0,
                                                        needed: Tune.lockTime, target: UInt16(e)))
        case .search:
            let si = Int(a.target)
            guard si >= 0, si < w.mall.stores.count, !w.aiw.lock.searched.contains(si) else { return }
            let st = w.mall.stores[si]
            let near = min(simd_length(st.doorOut - xz(c.pos)), simd_length(st.doorIn - xz(c.pos)))
            guard c.level == st.level, near < 3.4 else { return }
            _ = Tasks.startWork(w, c, c.slot, GuardWork(kind: .search, inc: w.aiw.lock.inc, decal: 0, pos: v3(st.doorIn, st.y),
                                                        level: st.level, t: 0, needed: Tune.searchTime, target: UInt16(si)))
        default: break
        }
    }

    /// Tasks.finishWork routes finished LOCK / SEARCH work here.
    static func finishWork(_ w: World, _ g: Char, _ wk: GuardWork) {
        guard let i = w.incident(w.aiw.lock.inc), i.state == .active else { return }
        i.vars["by"] = Float(g.slot)
        switch wk.kind {
        case .lock:
            let e = Int(wk.target)
            guard e < exitCount(w), w.exitsLocked & bit(e) == 0 else { return }
            w.exitsLocked |= bit(e)
            w.mall.lockedExits = w.exitsLocked
            w.emit(.exitLocked, a: g.id, pos: wk.pos, value: Int32(e))
            Shift.addPoints(w, slot: g.slot, Tune.pointsLock, "pop.locked", at: wk.pos)
            if allLocked(w) {
                w.emit(.allLocked, pos: wk.pos)
                IK.update(w, i, "upd.allLocked")
                w.popup("pop.allLocked", at: g.pos, style: 2)
            }
        case .search:
            let si = Int(wk.target)
            if !w.aiw.lock.searched.contains(si) { w.aiw.lock.searched.append(si) }
            var found = false
            for c in IK.suspects(w, i) where c.flags.contains(.hiding) && c.ai.tag == si {
                found = true
                c.flags.remove(.hiding)
                c.setPose(.stand)
                c.ai.script = 50
                c.yaw = yawOf(V2(g.pos.x - c.pos.x, g.pos.z - c.pos.z))
                AIMove.clearPath(c)
                w.emit(.straggler, a: c.id, b: g.id, pos: c.pos)
                w.emit(.jumpScare, a: c.id, pos: c.pos)
                AI.bark(w, c, "bark.straggler", chance: 1)
                IK.update(w, i, "upd.straggler")
                Shift.addPoints(w, slot: g.slot, Tune.pointsStraggler, "pop.found", at: c.pos)
            }
            if !found {
                w.popup("pop.clear", at: wk.pos, style: 0)
                AI.bark(w, g, "bark.botSearch", chance: 0.4)
            }
        default: break
        }
        i.progress = progress(w)
        if i.progress >= 1 { complete(w, i, by: g) }
    }

    // MARK: last walk to the cars + the monster

    static func beginWalkOut(_ w: World) {
        w.aiw.lock.stage = 2
        w.aiw.lock.t = 0
        w.aiw.lock.outsideT = 0
        let e = MallLot.escapeExit(w.mall)
        w.aiw.lock.escape = e
        if e >= 0 && e < 8 {
            w.exitsLocked &= ~bit(e)
            w.mall.lockedExits = w.exitsLocked
        }
        if e >= 0 && e < w.mall.exits.count { w.emit(.lightsOn, pos: v3(w.mall.exits[e].inside, 0), value: 0) }
        // the HUD objective + GPS for this stage: "LAST WALK TO THE CARS" (a .lockup incident, variant 1)
        let walk = w.newIncident(.lockup, at: carPoint(w), level: 0, timeLeft: Tune.monsterSpawnDelay + 8)
        walk.variant = 1
        walk.spotted = true
        walk.store = -1
        w.aiw.lock.walk = walk.id
        Incidents.announce(w, walk, "disp.monsterWalk")
    }

    /// Stage 2 objective: progress = share of the guards out by the car.
    static func walkStep(_ w: World, _ i: Incident) {
        let p = carPoint(w)
        i.pos = p
        i.level = 0
        var n = 0, near = 0
        for (_, id) in w.guards {
            guard let g = w.char(id), g.pose != .gone else { continue }
            n += 1
            if g.level == 0 && dist2(g.pos, p) < 9 { near += 1 }
        }
        i.progress = n > 0 ? Float(near) / Float(n) : 0
    }

    /// Where the guards walk to for the "last walk to the cars": the patrol car, else 14 m out of the open exit.
    static func carPoint(_ w: World) -> V3 {
        if let v = w.vehicles.first(where: { $0.kind == .patrolCar }) { return v.home.pos }
        let e = w.aiw.lock.escape
        guard e >= 0, e < w.mall.exits.count else { return w.mall.infoDesk.pos }
        let x = w.mall.exits[e]
        return v3(x.outside + x.facing * 12, 0)
    }

    static func walkOutTick(_ w: World, dt: Float) {
        var out = false
        for (_, id) in w.guards {
            if let g = w.char(id), g.level == 0, MallLot.isOutside(w.mall, xz(g.pos)) { out = true; break }
        }
        if out { w.aiw.lock.outsideT += dt }
        if w.aiw.lock.outsideT > 2.5 || w.aiw.lock.t > Tune.monsterSpawnDelay { spawnMonster(w) }
    }

    static func spawnMonster(_ w: World) {
        guard w.aiw.lock.stage == 2 else { return }
        if let wi = w.incident(w.aiw.lock.walk), wi.state == .active { wi.state = .resolved; wi.doneT = 0 }   // no points: it's a trap
        let m = w.mall
        var spawns = MallLot.monsterSpawns(m)
        let stalk = Tune.monsterStalkOn
        if stalk {
            // also a few spots right next to the lot lamps (the lamp dies when the thing stands up under it)
            for d in m.decor where d.kind == .lamp && d.level == 0 {
                for o in [V2(5.5, 0), V2(-5.5, 0), V2(0, 5.5), V2(0, -5.5), V2(7.5, 0), V2(-7.5, 0), V2(0, 7.5), V2(0, -7.5)] {
                    let p = xz(d.pos) + o
                    if m.site.contains(p, inset: 3) && !m.building.inflated(6).contains(p) && !m.occBlocked(0, p) { spawns.append(p) }
                }
            }
        }
        var guardsOut: [V3] = []
        var looks: [V2] = []
        for (slot, id) in w.guards {
            guard let g = w.char(id) else { continue }
            guardsOut.append(g.pos)
            if w.isHuman(slot: slot) { looks.append(fwd2(g.yaw)) }
        }
        var best = spawns.first ?? V2(m.site.minX + 8, m.site.minZ + 8)
        var bs = Float.greatestFiniteMagnitude
        for s in spawns {
            var dmin: Float = 999
            var hidden = true
            var near = V2.zero
            for p in guardsOut {
                let d = simd_length(xz(p) - s)
                if d < dmin { dmin = d; near = xz(p) }
                if stalk && d < 50 && m.segmentClear(0, xz(p), s, skipA: 0.4, skipB: 0.9) { hidden = false }
            }
            var score = stalk ? abs(dmin - Tune.monsterSpawnDist) * 0.6 : abs(dmin - 28)
            if dmin < 16 { score += 100 }
            if stalk {
                // crouched behind a row of parked cars, next to a lamp, where a human is roughly looking
                if !hidden { score += 6 }
                for d in m.decor where d.kind == .lamp && d.level == 0 {
                    let ld = simd_length(xz(d.pos) - s)
                    if ld > 3.5 && ld < 9 { score -= 5; break }
                }
                let to = simd_normalize(s - near + V2(0.0001, 0))
                if looks.contains(where: { simd_dot($0, to) > 0.64 }) { score -= 5 }
            }
            if score < bs { bs = score; best = s }
        }
        let e = w.aiw.lock.escape
        var face: Float = e >= 0 && e < m.exits.count ? yawOf(m.exits[e].outside - best) : 0
        if stalk, let g = guardsOut.min(by: { simd_length(xz($0) - best) < simd_length(xz($1) - best) }) { face = yawOf(xz(g) - best) }
        let inc = w.newIncident(.monster, at: v3(best, 0), level: 0, timeLeft: Tune.monsterSurvive)
        inc.flags.insert(.scary)
        inc.spotted = true
        inc.store = -1
        let mon = IK.person(w, inc, .monster, at: v3(best, 0), level: 0, yaw: face)
        mon.ai.speedMul = 1
        w.aiw.lock.mon = inc.id
        w.aiw.lock.monster = mon.id
        w.aiw.lock.stage = 3
        w.aiw.lock.t = 0
        w.aiw.lock.lastP = mon.pos
        Incidents.announce(w, inc, "disp.monster")
        w.emit(.monsterSpawn, a: mon.id, pos: mon.pos)
        if stalk {
            // it appears crouched behind the cars: no roar, no scare, no panic yet (a distant thud on the audio)
            mon.flags.insert(.hiding)
            w.aiw.lock.phase = 0
            w.aiw.lock.phaseT = 0
            w.aiw.lock.stalkFor = Tune.monsterStalk[min(Tune.shiftIndex(w.team.shift), Tune.monsterStalk.count - 1)]
            w.aiw.lock.ducks = 0
            w.aiw.lock.watchT = 0
            w.aiw.lock.unseenT = 0
            w.aiw.lock.moving = false
            w.aiw.lock.maxOut = 0
            w.aiw.lock.grabT = 999
            w.aiw.lock.roarT = 999
            return
        }
        w.aiw.lock.phase = 4
        mon.setAct(.roar)
        w.aiw.lock.roarT = 7
        w.aiw.lock.grabT = 2.5
        w.emit(.roar, a: mon.id, pos: mon.pos)
        w.emit(.jumpScare, a: mon.id, pos: mon.pos)
        w.emit(.panic, pos: mon.pos, value: 40)
    }

    /// Who is safe: inside the security office, or in a patrol car driven Tune.monsterCarSafe from its parking spot.
    static func isSafe(_ w: World, _ g: Char) -> Int? {
        if g.pose == .gone { return nil }
        if MallLot.inOffice(w.mall, g.pos) && g.onFeet { return 0 }
        if g.veh != 0, let v = w.vehicle(g.veh), v.kind == .patrolCar, dist2(v.pos, v.home.pos) >= Tune.monsterCarSafe { return 1 }
        return nil
    }

    static func safetyTick(_ w: World, _ i: Incident) {
        var all = true
        var n = 0
        for (slot, id) in w.guards {
            guard let g = w.char(id), g.pose != .gone else { continue }
            if let how = isSafe(w, g) {
                n += 1
                if slot < 8 && w.aiw.lock.safeSeen & bit(slot) == 0 {
                    w.aiw.lock.safeSeen |= bit(slot)
                    w.emit(.safe, a: g.id, pos: g.pos, value: Int32(how))
                    Shift.addPoints(w, slot: slot, Tune.pointsSafe, "pop.safe", at: g.pos)
                }
            } else {
                all = false
            }
        }
        if all && n > 0 && w.aiw.lock.t > 1 {
            w.aiw.lock.won = 2
            w.emit(.survived, value: Int32(n))
            IK.update(w, i, "upd.allSafe")
            IK.resolve(w, i, by: w.guardChar(slot: IK.creditSlot(w, i)), points: false, at: i.pos)
            finish(w, after: 4)
        }
    }

    static func monsterTimeout(_ w: World, _ i: Incident) {
        var n = 0
        for (_, id) in w.guards { if let g = w.char(id), isSafe(w, g) != nil || g.onFeet { n += 1 } }
        w.aiw.lock.won = 1
        w.emit(.survived, value: Int32(n))
        IK.update(w, i, "upd.survived")
        let p = w.guardChar(slot: w.guards.keys.sorted().first ?? 0)?.pos ?? i.pos
        w.popup("pop.survived", at: p, style: 2)
        IK.resolve(w, i, by: nil, points: false, at: i.pos)
        for (slot, id) in w.guards { if let g = w.char(id) { Shift.addPoints(w, slot: slot, Tune.pointsSurvive, "pop.survived", at: g.pos) } }
        finish(w, after: 4)
    }

    // MARK: launch flags / tests

    /// -incident lockup / tests: jump to 10 PM now.
    static func forceStart(_ w: World) -> Incident? {
        if w.team.phase != .lockup { begin(w) }
        return w.incident(w.aiw.lock.inc)
    }

    /// -incident monster / tests: lock everything and skip to the walk to the cars (the monster shows up when somebody
    /// steps outside, or after Tune.monsterSpawnDelay). Returns nil until it's out (tests call spawnMonster).
    static func forceMonster(_ w: World) -> Incident? {
        if w.team.phase != .lockup { begin(w) }
        if w.aiw.lock.stage == 1, let i = w.incident(w.aiw.lock.inc) {
            for e in 0..<exitCount(w) { w.exitsLocked |= bit(e) }
            w.mall.lockedExits = w.exitsLocked
            for c in IK.suspects(w, i) { c.remove = true }
            w.aiw.lock.searched = w.aiw.lock.flagged
            i.progress = 1
            i.state = .resolved
            i.doneT = 0
            beginWalkOut(w)
        }
        return w.incident(w.aiw.lock.mon)
    }

    /// Before the common cleanup: stragglers go home, the monster is handled by tick() (stage 4) / Shift.next.
    static func cleanup(_ w: World, _ i: Incident) {
        if i.kind == .lockup { for c in IK.suspects(w, i) { c.remove = true } }
        if i.kind == .monster, w.team.phase != .lockup, let m = w.char(w.aiw.lock.monster) { m.remove = true }
        i.suspects.removeAll()
    }
}
