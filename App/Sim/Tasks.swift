import Foundation
import simd

// One personal patrol task per guard at all times (check-ins, fix, mop, scrub, trash, fetch a pretzel for the
// boss...). Progress happens when the guard stands at the target (FIX/MOP/SCRUB via the context button).

enum Tasks {
    static let taskMaxAge: Float = 160

    static func tick(_ w: World, dt: Float) {
        for slot in w.guards.keys.sorted() {
            guard let g = w.guardChar(slot: slot), g.pose != .gone else { continue }
            workTick(w, g, slot, dt)
            if w.team.phase == .lockup { continue }         // after hours the only job is the LOCKUP checklist
            var t = w.tasks[slot] ?? GuardTask()
            if t.kind == .none {
                if w.team.phase == .report || w.team.phase == .fired { continue }
                assign(w, g, slot)
                continue
            }
            if w.team.phase == .report || w.team.phase == .fired { continue }
            let age = Float(w.time) - (w.aiw.tasksStart[slot] ?? Float(w.time))
            if age > taskMaxAge {
                cancel(w, slot)
                assign(w, g, slot)
                continue
            }
            if progress(w, g, slot, &t, dt) {
                complete(w, g, slot)
            } else {
                w.tasks[slot] = t
            }
        }
    }

    // MARK: assignment

    static func exitKey(_ i: Int) -> String {
        switch i {
        case 0: return "task.checkIn.west"
        case 1: return "task.checkIn.north"
        case 2: return "task.checkIn.south"
        default: return "task.checkIn.east"
        }
    }

    static func assign(_ w: World, _ g: Char, _ slot: Int) {
        let last = w.aiw.lastTaskKind[slot] ?? .none
        var opts: [(TaskKind, Float)] = [(.checkIn, 22), (.fix, 14), (.mop, 16), (.scrub, 14), (.trash, 16), (.fetch, 10), (.escort, 8)]
        opts.removeAll { $0.0 == last }
        var total: Float = 0
        for o in opts { total += o.1 }
        var kind = TaskKind.checkIn
        var r = w.rng.range(0, total)
        for o in opts { r -= o.1; if r <= 0 { kind = o.0; break } }
        var t: GuardTask?
        for k in [kind, .checkIn] {
            switch k {
            case .checkIn: t = makeCheckIn(w, g)
            case .fix: t = makeFix(w, g)
            case .mop: t = makeMop(w, g)
            case .scrub: t = makeScrub(w, g)
            case .trash: t = makeTrash(w, g)
            case .fetch: t = makeFetch(w)
            case .escort: t = makeEscort(w, g)
            default: break
            }
            if t != nil { break }
        }
        let nt = t ?? GuardTask(kind: .checkIn, target: g.pos, level: g.level, progress: 0, text: Lines.id("task.checkIn.info"), store: -1, step: 0, aux: .zero)
        w.tasks[slot] = nt
        w.aiw.lastTaskKind[slot] = nt.kind
        w.aiw.tasksStart[slot] = Float(w.time)
        w.aiw.taskIssued[Int(nt.kind.rawValue) & 7] += 1
        w.emit(.taskNew, a: g.id, value: Int32(slot))
    }

    private static func pickNear<T>(_ w: World, _ list: [T], from p: V3, pos: (T) -> V3, minD: Float = 6) -> T? {
        let sorted = list.sorted { dist2(pos($0), p) < dist2(pos($1), p) }
        let far = sorted.filter { dist2(pos($0), p) > minD || abs(pos($0).y - p.y) > 3 }
        let pool = Array((far.isEmpty ? sorted : far).prefix(3))
        return w.rng.pick(pool)
    }

    static func makeCheckIn(_ w: World, _ g: Char) -> GuardTask? {
        struct Spot3 { var pos: V3; var key: String; var level: Int }
        var spots: [Spot3] = []
        for (i, e) in w.mall.exits.enumerated() { spots.append(Spot3(pos: v3(e.inside, 0), key: w.mall.kind == .mall ? exitKey(i) : "task.checkIn", level: 0)) }
        spots.append(Spot3(pos: w.mall.infoDesk.pos + V3(0, 0, 1.4), key: "task.checkIn.info", level: 0))
        if let f = w.mall.fountainSpots.first { spots.append(Spot3(pos: f.pos, key: "task.checkIn.fountain", level: 0)) }
        guard let s = pickNear(w, spots, from: g.pos, pos: { $0.pos }, minD: 14) else { return nil }
        var t = GuardTask()
        t.kind = .checkIn
        t.target = s.pos
        t.level = s.level
        t.text = Lines.id(s.key)
        return t
    }

    static func makeFix(_ w: World, _ g: Char) -> GuardTask? {
        guard let p = pickNear(w, w.mall.panels, from: g.pos, pos: { $0.pos }, minD: 10) else { return nil }
        var t = GuardTask()
        t.kind = .fix
        t.target = p.pos
        t.level = p.level
        t.store = IK.nearestStore(w, level: p.level, p: xz(p.pos))
        t.text = Lines.id("task.fix")
        return t
    }

    static func makeMop(_ w: World, _ g: Char) -> GuardTask? {
        // an existing puddle that isn't an active dispatch call first
        let free = w.decals.filter { $0.kind == .spill && $0.amount > 0.05 && $0.inc == 0 }
        var d: Decal? = pickNear(w, free, from: g.pos, pos: { $0.pos }, minD: 4)
        if d == nil {
            let lv = g.level
            let nodes = AIIndex.d.walk[max(0, min(2, lv))].filter { let p = w.mall.nav[$0].pos; let dd = dist2(p, g.pos); return dd > 9 && dd < 28 }
            guard let n = w.rng.pick(nodes) else { return nil }
            let p = w.mall.nav[n].pos
            d = w.newDecal(.spill, at: p, normal: V3(0, 1, 0), size: 1.4, amount: 1, level: lv)
        }
        guard let dec = d else { return nil }
        var t = GuardTask()
        t.kind = .mop
        t.target = dec.pos
        t.level = Int(dec.level)
        t.aux = V3(Float(dec.id), 0, 0)
        t.store = IK.nearestStore(w, level: dec.level, p: xz(dec.pos))
        t.text = Lines.id("task.mop")
        return t
    }

    static func makeScrub(_ w: World, _ g: Char) -> GuardTask? {
        let free = w.decals.filter { $0.kind == .graffiti && $0.amount > 0.05 && $0.inc == 0 }
        var d: Decal? = pickNear(w, free, from: g.pos, pos: { $0.pos }, minD: 4)
        if d == nil {
            let spots = w.mall.wallSpots.filter { $0.level == g.level }
            guard let sp = pickNear(w, spots.isEmpty ? w.mall.wallSpots : spots, from: g.pos, pos: { $0.pos }, minD: 8) else { return nil }
            let f = fwd(sp.yaw)
            d = w.newDecal(.graffiti, at: sp.pos + f * 0.55 + V3(0, 1.5, 0), normal: -f, size: 1.6, amount: 0.9, level: sp.level)
        }
        guard let dec = d else { return nil }
        var t = GuardTask()
        t.kind = .scrub
        // stand a metre out from the wall
        t.target = V3(dec.pos.x, Mall.floorY[Int(dec.level)], dec.pos.z) + V3(dec.normal.x, 0, dec.normal.z) * 0.55
        t.level = Int(dec.level)
        t.aux = V3(Float(dec.id), 0, 0)
        t.store = IK.nearestStore(w, level: dec.level, p: xz(dec.pos))
        t.text = Lines.id("task.scrub")
        return t
    }

    static func makeTrash(_ w: World, _ g: Char) -> GuardTask? {
        guard let c = pickNear(w, w.mall.trashCans, from: g.pos, pos: { $0.pos }, minD: 8) else { return nil }
        var t = GuardTask()
        t.kind = .trash
        t.target = c.pos
        t.level = c.level
        t.store = IK.nearestStore(w, level: c.level, p: xz(c.pos))
        t.text = Lines.id("task.trash")
        return t
    }

    static func makeFetch(_ w: World) -> GuardTask? {
        guard let s = w.mall.stores.first(where: { $0.name == "UNCLE DAN'S PRETZELS" }) else { return nil }
        var t = GuardTask()
        t.kind = .fetch
        t.target = v3(s.doorOut, s.y)
        t.level = s.level
        t.store = s.index
        t.step = 0
        t.text = Lines.id("task.fetch0")
        return t
    }

    static func makeEscort(_ w: World, _ g: Char) -> GuardTask? {
        let idx = AIIndex.d
        let lv = g.level
        let nodes = idx.walk[max(0, min(2, lv))].filter { let d = dist2(w.mall.nav[$0].pos, g.pos); return d > 10 && d < 38 }
        guard let n = w.rng.pick(nodes) else { return nil }
        let stores = idx.shopStores.filter { w.mall.stores[$0].level == lv && w.mall.stores[$0].kind != .anchor }
        guard let si = w.rng.pick(stores) else { return nil }
        let np = w.mall.nav[n]
        let e = w.spawn(.elder, at: np.pos, level: lv, yaw: w.rng.range(-3, 3))
        AI.initChar(e)
        e.ai.cur = n
        e.ai.brain = .script            // driven by Tasks until released
        e.ai.script = 7
        let s = w.mall.stores[si]
        var t = GuardTask()
        t.kind = .escort
        t.target = np.pos
        t.level = lv
        t.store = si
        t.step = 0
        t.aux = V3(Float(e.id), s.doorOut.x, s.doorOut.y)
        t.text = Lines.id("task.escort0")
        return t
    }

    static func cancel(_ w: World, _ slot: Int) {
        guard let t = w.tasks[slot] else { return }
        if t.kind == .escort, let e = w.char(UInt16(max(0, t.aux.x))) { releaseElder(w, e) }
        if t.kind == .fetch && t.step == 1 { w.props.removeAll { Float($0.id) == t.aux.x } }
        w.tasks[slot] = GuardTask()
        w.aiw.work[slot] = nil
    }

    static func releaseElder(_ w: World, _ e: Char) {
        e.ai.script = 0
        e.ai.leader = 0
        e.flags.remove(.following)
        e.ai.brain = .idle
        e.ai.speedMul = 0.62
    }

    // MARK: progress

    /// Returns true when the task is complete.
    static func progress(_ w: World, _ g: Char, _ slot: Int, _ t: inout GuardTask, _ dt: Float) -> Bool {
        func near2(_ r: Float) -> Bool { dist2(g.pos, t.target) < r && abs(g.pos.y - Mall.floorY[max(0, min(2, t.level))]) < 3 }
        switch t.kind {
        case .checkIn:
            if near2(2.8) && g.pose == .stand {
                t.aux.x += dt
                t.progress = clampf(t.aux.x / 1.2, 0, 1)
                return t.aux.x >= 1.2
            }
            t.aux.x = max(0, t.aux.x - dt)
            t.progress = clampf(t.aux.x / 1.2, 0, 1)
            return false
        case .fix, .trash:
            if let wk = w.aiw.work[slot], wk.kind == (t.kind == .fix ? .fix : .trash) { t.progress = clampf(wk.t / wk.needed, 0, 1) }
            else { t.progress = 0 }
            return false                // completed by finishWork
        case .mop, .scrub:
            let id = UInt16(max(0, t.aux.x))
            if let d = w.decals.first(where: { $0.id == id }), d.amount > 0.02 {
                t.progress = clampf(1 - d.amount, 0, 1)
                return false
            }
            return true
        case .fetch:
            if t.step == 0 {
                if near2(3.2) && g.level == t.level && g.pose == .stand {
                    pickUpPretzel(w, g, slot, &t)
                }
                t.progress = 0
                return false
            }
            if let s = w.mall.stores.first(where: { $0.kind == .security }) {
                let door = v3(s.doorIn, s.y)
                if dist2(g.pos, door) < 3.4 && g.level == 0 {
                    w.props.removeAll { Float($0.id) == t.aux.x }
                    return true
                }
            }
            t.progress = 0.5
            return false
        case .escort:
            guard let e = w.char(UInt16(max(0, t.aux.x))), !e.remove else { return true }     // elder vanished: no hard feelings
            if t.step == 0 {
                t.target = e.pos
                t.level = e.level
                if dist2(g.pos, e.pos) < 2.8 && abs(g.pos.y - e.pos.y) < 3 {
                    t.step = 1
                    e.ai.leader = g.id
                    e.ai.script = 8
                    e.flags.insert(.following)
                    let s = w.mall.stores[max(0, t.store)]
                    t.target = v3(V2(t.aux.y, t.aux.z), s.y)
                    t.level = s.level
                    t.text = Lines.id("task.escort1")
                    w.popup("pop.helping", at: e.pos, style: 3)
                }
                t.progress = 0
                return false
            }
            // step 1: he follows the guard (slowly); arrive together
            if g.pose == .stand || g.pose == .ride { AI.followLeader(w, e, dt: dt); e.ai.brain = .script }
            else { e.wish = .zero }
            t.progress = 0.5
            if dist2(e.pos, t.target) < 3.2 && e.level == t.level && dist2(g.pos, e.pos) < 7 {
                releaseElder(w, e)
                return true
            }
            if dist2(g.pos, e.pos) > 30 { e.ai.script = 7; e.flags.remove(.following); e.wish = .zero; t.step = 0 }
            return false
        case .none:
            return false
        }
    }

    static func pickUpPretzel(_ w: World, _ g: Char, _ slot: Int, _ t: inout GuardTask) {
        let p = IK.giveProp(w, .pretzel, to: g)
        t.step = 1
        t.aux = V3(Float(p.id), 0, 0)
        if let s = w.mall.stores.first(where: { $0.kind == .security }) {
            t.target = v3(s.doorIn, s.y)
            t.level = 0
        }
        t.text = Lines.id("task.fetch1")
        w.emit(.pickup, a: g.id, pos: g.pos, value: Int32(p.id))
        w.popup("pop.pickup", at: g.pos, style: 3)
    }

    static func complete(_ w: World, _ g: Char, _ slot: Int) {
        Shift.addPoints(w, slot: slot, Tune.pointsTask, "pop.task", at: g.pos)
        Shift.rating(w, Tune.ratingTask)
        Shift.stat(w, slot: slot, \.tasks)
        w.emit(.taskDone, a: g.id, value: Int32(slot))
        w.aiw.tasksDone += 1
        w.tasks[slot] = GuardTask()
        w.aiw.work[slot] = nil
        if w.team.phase != .report && w.team.phase != .fired { assign(w, g, slot) }
    }

    // MARK: context presses (FIX / SCRUB / MOP / TRASH / HELP / PICK UP)

    @discardableResult
    static func context(_ w: World, _ g: Char, _ kind: ContextKind, target: UInt16) -> Bool {
        let slot = g.slot
        guard slot >= 0, g.pose == .stand else { return false }
        switch kind {
        case .fix:
            // the claw machine with a kid inside (OPEN) and a dark floor's breaker (BREAKER) are FIX jobs too
            func fixable(_ i: Incident) -> Bool { i.state == .active && (i.kind == .broken || i.kind == .clawKid || i.kind == .lightsOut) }
            var inc: Incident?
            if let i = w.incident(target), fixable(i) { inc = i }
            if inc == nil {
                var bd: Float = 3.8
                for i in w.incidents where fixable(i) && i.level == g.level {
                    let d = dist2(i.pos, g.pos)
                    if d < bd { bd = d; inc = i }
                }
            }
            if let i = inc, dist2(i.pos, g.pos) < 4.2 {
                let need: Float = i.kind == .clawKid ? Tune.clawOpenTime : (i.kind == .lightsOut ? Tune.breakerTime : 3.2)
                return startWork(w, g, slot, GuardWork(kind: .fix, inc: i.id, decal: 0, pos: i.pos, level: i.level, t: 0, needed: need))
            }
            if let t = w.tasks[slot], t.kind == .fix, dist2(g.pos, t.target) < 4.2, g.level == t.level {
                return startWork(w, g, slot, GuardWork(kind: .fix, inc: 0, decal: 0, pos: t.target, level: t.level, t: 0, needed: 3))
            }
            return false
        case .scrub, .mop:
            let dk: DecalKind = kind == .scrub ? .graffiti : .spill
            var dec: Decal? = w.decals.first { $0.id == target && $0.kind == dk }
            if dec == nil, let i = w.incident(target), let d = w.decals.first(where: { $0.inc == i.id && $0.kind == dk }) { dec = d }
            if dec == nil {
                var bd: Float = 4
                for d in w.decals where d.kind == dk && d.amount > 0.02 && Int(d.level) == g.level {
                    let dd = dist2(d.pos, g.pos)
                    if dd < bd { bd = dd; dec = d }
                }
            }
            guard let d = dec, d.amount > 0.02, dist2(d.pos, g.pos) < 4.4 else { return false }
            let need: Float = kind == .scrub ? 3.0 : 2.6
            return startWork(w, g, slot, GuardWork(kind: kind, inc: 0, decal: d.id, pos: d.pos, level: Int(d.level), t: 0, needed: need,
                                                   startAmt: d.amount))
        case .trash:
            var best: Spot?
            var bd: Float = 2.8
            for t in w.mall.trashCans where t.level == g.level {
                let d = dist2(t.pos, g.pos)
                if d < bd { bd = d; best = t }
            }
            guard let c = best else { return false }
            return startWork(w, g, slot, GuardWork(kind: .trash, inc: 0, decal: 0, pos: c.pos, level: c.level, t: 0, needed: 2.0))
        case .help:
            var kid = w.char(target)
            if kid == nil || kid?.arch != .kid || kid?.inc == 0 {
                kid = nil
                var bd: Float = 3.4
                for c in w.chars where c.arch == .kid && c.inc != 0 && c.ai.script != 2 {
                    let d = dist2(c.pos, g.pos)
                    if d < bd && abs(c.pos.y - g.pos.y) < 3 { bd = d; kid = c }
                }
            }
            guard let k = kid, let inc = w.incident(k.inc), inc.kind == .lostKid || (inc.kind == .restroomCry && inc.spotted),
                  inc.state == .active, k.ai.script != 2 else { return false }
            if k.pose == .crouch { k.setPose(.stand) }
            k.ai.script = 1
            k.ai.leader = g.id
            k.ai.mood = 0
            AIMove.clearPath(k)
            k.flags.insert(.following)
            k.hold = g.id
            k.setAct(.none)
            w.popup("pop.helping", at: k.pos, style: 3)
            AI.bark(w, k, "bark.kidFollow", chance: 1)
            IK.update(w, inc, "upd.kid")
            return true
        case .pickUp:
            if var t = w.tasks[slot], t.kind == .fetch, t.step == 0, dist2(g.pos, t.target) < 4.2 {
                pickUpPretzel(w, g, slot, &t)
                w.tasks[slot] = t
                return true
            }
            return false
        default:
            return false
        }
    }

    static func startWork(_ w: World, _ g: Char, _ slot: Int, _ wk: GuardWork) -> Bool {
        if let cur = w.aiw.work[slot], cur.kind == wk.kind, cur.decal == wk.decal, cur.inc == wk.inc { return true }   // already at it
        w.aiw.work[slot] = wk
        switch wk.kind {
        case .fix: g.setAct(.fix)
        case .scrub: g.setAct(.scrub)
        case .mop: g.setAct(.mop)
        case .interview: g.setAct(.interview)
        case .lock: g.setAct(.lockDoor)
        case .cctv, .search: g.setAct(.inspect)
        default: g.setAct(.fix)
        }
        return true
    }

    /// Acts a guard shows while working (cleared when the work ends).
    static func isWorkAct(_ a: Act) -> Bool {
        switch a {
        case .fix, .scrub, .mop, .interview, .lockDoor, .inspect: return true
        default: return false
        }
    }

    // MARK: work in progress

    static func workTick(_ w: World, _ g: Char, _ slot: Int, _ dt: Float) {
        guard var wk = w.aiw.work[slot] else { return }
        var ok = g.pose == .stand && g.speed < 1.0 && dist2(g.pos, wk.pos) < 4.8 && abs(g.pos.y - Mall.floorY[max(0, min(2, wk.level))]) < 3
        let basicWork = wk.kind == .fix || wk.kind == .scrub || wk.kind == .mop || wk.kind == .trash
        if wk.kind == .interview {
            // the person being interviewed must stay close; they face the guard and talk
            if let p = w.char(CharID(truncatingIfNeeded: wk.target)), !p.remove, dist2(p.pos, g.pos) < Tune.interviewRange + 1.4 {
                if p.pose == .stand || p.pose == .cuffed || p.pose == .sit {
                    if p.pose != .sit { p.yaw = turnToward(p.yaw, yawOf(V2(g.pos.x - p.pos.x, g.pos.z - p.pos.z)), 6 * dt) }
                    if p.act != .talk { p.setAct(.talk) }
                }
                g.yaw = turnToward(g.yaw, yawOf(V2(p.pos.x - g.pos.x, p.pos.z - g.pos.z)), 6 * dt)
            } else { ok = false }
        }
        var dec: Decal?
        var inc: Incident?
        if wk.decal != 0 {
            dec = w.decals.first { $0.id == wk.decal }
            if dec == nil || (dec?.amount ?? 0) <= 0.02 { ok = false }
        }
        if wk.inc != 0 {
            inc = w.incident(wk.inc)
            if inc == nil || inc?.state != .active { ok = false }
        }
        if !ok {
            w.aiw.work[slot] = nil
            if isWorkAct(g.act) { g.setAct(.none) }
            if wk.kind == .fix { inc?.progress = 0 }
            return
        }
        wk.t += dt
        wk.fxT -= dt
        let frac = clampf(wk.t / wk.needed, 0, 1)
        if let d = dec { d.amount = max(0, wk.startAmt * (1 - frac)) }
        if let i = inc, wk.kind == .fix { i.progress = frac }
        if wk.fxT <= 0 && basicWork {
            wk.fxT = 0.5
            let ev: EventKind = wk.kind == .scrub ? .scrub : (wk.kind == .mop ? .mop : .fix)
            w.emit(ev, a: g.id, pos: wk.pos)
        }
        if wk.t >= wk.needed {
            finishWork(w, g, slot, wk, dec: dec, inc: inc)
            return
        }
        w.aiw.work[slot] = wk
    }

    static func finishWork(_ w: World, _ g: Char, _ slot: Int, _ wk: GuardWork, dec: Decal?, inc: Incident?) {
        w.aiw.work[slot] = nil
        if isWorkAct(g.act) { g.setAct(.none) }
        // work kinds belong to their systems
        switch wk.kind {
        case .interview: Investigate.finishInterview(w, g, wk); return
        case .cctv: Investigate.finishCCTV(w, g, wk); return
        case .lock, .search: Lockup.finishWork(w, g, wk); return
        default: break
        }
        if let d = dec {
            if d.inc != 0, let li = w.incident(d.inc) { li.vars["by"] = Float(slot) }
            d.amount = 0
            w.decals.removeAll { $0.id == d.id }
            w.popup(wk.kind == .scrub ? "pop.scrubbed" : "pop.mopped", at: g.pos, style: 0)
        }
        if let i = inc {
            i.vars["fixed"] = 1
            i.vars["by"] = Float(slot)
            i.progress = 1
            w.popup("pop.fixed", at: g.pos, style: 0)
        }
        if wk.kind == .trash { w.popup("pop.trash", at: g.pos, style: 0) }
        // did this finish the guard's own task?
        if let t = w.tasks[slot] {
            var mine = false
            switch t.kind {
            case .fix: mine = wk.kind == .fix && wk.inc == 0
            case .trash: mine = wk.kind == .trash && dist2(t.target, wk.pos) < 3
            case .mop, .scrub: mine = false          // detected by progress() when the decal is gone
            default: break
            }
            if mine { complete(w, g, slot) }
        }
    }
}
