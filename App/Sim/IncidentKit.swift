import Foundation
import simd

// Shared helpers for incident state machines.

enum IK {
    static func get(_ i: Incident, _ k: String, _ d: Float = 0) -> Float { i.vars[k] ?? d }

    // MARK: lookups

    /// Living suspects of an incident.
    static func suspects(_ w: World, _ i: Incident) -> [Char] {
        var out: [Char] = []
        for id in i.suspects { if let c = w.char(id), !c.remove { out.append(c) } }
        return out
    }

    static func mainSuspect(_ w: World, _ i: Incident) -> Char? {
        for id in i.suspects { if let c = w.char(id), !c.remove { return c } }
        return nil
    }

    static func nearestGuard(_ w: World, to p: V3, within r: Float, sameLevel: Bool = true) -> (Char, Float)? {
        var best: Char?
        var bd = r
        for (_, id) in w.guards {
            guard let g = w.char(id), g.pose != .gone else { continue }
            if sameLevel && abs(g.pos.y - p.y) > 3.5 { continue }
            let d = dist2(g.pos, p)
            if d < bd { bd = d; best = g }
        }
        if let b = best { return (b, bd) }
        return nil
    }

    static func canSee(_ w: World, _ a: Char, _ b: Char) -> Bool {
        if abs(a.pos.y - b.pos.y) > 3.5 { return false }
        return w.mall.segmentClear(a.level, xz(a.pos), xz(b.pos))
    }

    static func nearestStore(_ w: World, level: Int, p: V2) -> Int {
        var best = -1
        var bd = Float.greatestFiniteMagnitude
        for s in w.mall.stores where s.level == level && s.kind != .foodCourt && s.kind != .security {
            let d = simd_length(s.doorOut - p)
            if d < bd { bd = d; best = s.index }
        }
        return best
    }

    static func randomWalkNode(_ w: World, level: Int) -> Int? {
        w.rng.pick(AIIndex.d.walk[max(0, min(2, level))])
    }

    /// Guard credited for a suspect (the one who cuffed / last touched them), else the nearest guard.
    static func credit(_ w: World, _ c: Char?) -> Char? {
        if let c = c {
            if let g = w.char(w.aiw.lastCuffer[c.id] ?? 0), g.isGuard { return g }
            if let g = w.char(w.aiw.lastTouch[c.id] ?? 0), g.isGuard { return g }
            if let (g, _) = nearestGuard(w, to: c.pos, within: 14) { return g }
        }
        return w.guardChar(slot: w.guards.keys.sorted().first ?? 0)
    }

    // MARK: creating people

    @discardableResult
    static func person(_ w: World, _ i: Incident?, _ arch: Archetype, at p: V3, level: Int, yaw: Float = 0, suspect: Bool = true) -> Char {
        let c = w.spawn(arch, at: p, level: level, yaw: yaw)
        c.ai.brain = .script
        c.ai.script = 0
        c.ai.goal = -1
        AI.initChar(c)
        c.ai.speedMul = 1
        if let i = i {
            c.inc = i.id
            if suspect { c.flags.insert(.suspect) }
            if i.suspects.count < 4 { i.suspects.append(c.id) }
        }
        return c
    }

    static func puff(_ w: World, _ c: Char) {
        w.emit(.despawn, a: c.id, pos: c.pos)
        c.remove = true
    }

    // MARK: movement for troublemakers

    /// Plan (once) and follow a route to a nav node. Returns true on arrival. `goal` < 0 means "needs a plan".
    static func goTo(_ w: World, _ c: Char, node: Int, speed: Float, dt: Float) -> Bool {
        if c.ai.goal != node || (c.ai.path.isEmpty && !c.ai.hasFinal && c.ai.pathI == 0) {
            let r = AIMove.plan(w, c, to: node)
            if r == -1 { c.wish = .zero; c.ai.goal = -1; return true }      // unreachable: treat as arrived
            if r == 0 { c.wish = .zero; return false }
        }
        let done = AIMove.follow(w, c, speed: speed, dt: dt)
        if c.ai.stuck > 2.5 { AIMove.clearPath(c); c.ai.stuck = 0 }        // replan next tick
        if done { AIMove.clearPath(c) }
        return done
    }

    /// Walk toward a position (route to the nearest node, then straight). Returns true on arrival.
    static func goToPos(_ w: World, _ c: Char, pos: V2, level: Int, speed: Float, dt: Float) -> Bool {
        let near = dist2(c.pos, v3(pos, 0)) < 1.0 && c.level == level
        if near { c.wish = .zero; AIMove.clearPath(c); return true }
        if c.ai.goal < 0 && !c.ai.hasFinal {
            if c.level == level, w.mall.segmentClear(level, xz(c.pos), pos) {
                c.ai.finalPos = pos; c.ai.hasFinal = true; c.ai.path = []; c.ai.pathI = 0; c.ai.goal = 0
            } else {
                let r = AIMove.planPos(w, c, to: pos, level: level)
                if r == -1 { c.wish = .zero; return true }
                if r == 0 { c.wish = .zero; return false }
            }
        }
        let done = AIMove.follow(w, c, speed: speed, dt: dt)
        if c.ai.stuck > 2.5 { AIMove.clearPath(c); c.ai.stuck = 0 }
        if done { AIMove.clearPath(c) }
        return done
    }

    /// Run for the nearest exit. Returns true when the suspect has left the building.
    static func runToExit(_ w: World, _ c: Char, speed: Float, dt: Float) -> Bool {
        if c.ai.goal < 0 && c.ai.path.isEmpty {
            let r = AIMove.planExit(w, c)
            if r == 0 { c.wish = .zero; return false }
            if r == -1 { c.ai.timer2 += dt; c.wish = .zero; return c.ai.timer2 > 3 }
        }
        let done = AIMove.follow(w, c, speed: speed, dt: dt)
        if c.ai.stuck > 2.5 { AIMove.clearPath(c); c.ai.stuck = 0 }
        return done
    }

    /// Exit name key suffix for incident updates.
    static func exitKey(_ w: World, from c: Char) -> String {
        let e = AIMove.nearestExit(w, from: c.pos)
        switch e {
        case 0: return "upd.bolt.west"
        case 1: return "upd.bolt.north"
        case 2: return "upd.bolt.south"
        default: return "upd.bolt.east"
        }
    }

    // MARK: sending people away

    /// Troublemaker / arrested suspect walks out and disappears (cuffed ones bunny-hop).
    static func send(_ w: World, _ c: Char) {
        if c.ai.script == 100 && w.aiw.processing.contains(c.id) { return }
        c.ai.script = 100
        c.ai.brain = .script
        c.ai.cuffedT = 0
        AIMove.clearPath(c)
        c.ai.timer2 = 0
        c.flags.remove(.fleeing)
        if !w.aiw.processing.contains(c.id) { w.aiw.processing.append(c.id) }
    }

    static func processTick(_ w: World, dt: Float) {
        if w.aiw.processing.isEmpty { return }
        var keep: [CharID] = []
        keep.reserveCapacity(w.aiw.processing.count)
        for id in w.aiw.processing {
            guard let c = w.char(id), !c.remove else { continue }
            keep.append(id)
            if c.pose == .cuffed {
                c.ai.cuffedT += dt
                if c.ai.cuffedT < 2.2 { c.wish = .zero; continue }
            } else if c.pose != .stand {
                c.wish = .zero
                continue
            }
            let spd: Float = c.pose == .cuffed ? 2.4 : (c.arch == .raccoon ? 3.6 : 3.2)
            if c.ai.goal < 0 && c.ai.path.isEmpty {
                let r = AIMove.planExit(w, c)
                if r == 0 { c.wish = .zero; continue }
                if r == -1 { c.ai.timer2 += dt; c.wish = .zero; if c.ai.timer2 > 4 { puff(w, c) }; continue }
            }
            if AIMove.follow(w, c, speed: spd, dt: dt) { puff(w, c) }
            else if c.ai.stuck > 3 { AIMove.clearPath(c); c.ai.stuck = 0; c.ai.timer2 += 1; if c.ai.timer2 > 6 { puff(w, c) } }
        }
        w.aiw.processing = keep.filter { w.char($0) != nil }
    }

    // MARK: arrests + endings

    /// Call every tick for each suspect: detects the moment of arrest. Returns true the tick it happens.
    static func arrested(_ w: World, _ i: Incident, _ c: Char) -> Bool {
        guard c.pose == .cuffed, c.ai.script != 100, c.ai.script != 101 else { return false }
        c.ai.script = 101
        i.vars["arr"] = get(i, "arr") + 1
        c.flags.remove(.suspect)
        c.flags.remove(.fleeing)
        c.flags.remove(.onBoard)
        let g = credit(w, c)   // points + the arrests stat are awarded by Combat at the moment of the cuff
        i.vars["by"] = Float(g?.slot ?? -1)
        dropLoot(w, c)
        AI.bark(w, c, "bark.cuffed", chance: 0.8)
        send(w, c)
        return true
    }

    static func dropLoot(_ w: World, _ c: Char) {
        c.flags.remove(.loot)
        w.props.removeAll { $0.heldBy == c.id && $0.kind == .lootBag }
    }

    static func creditSlot(_ w: World, _ i: Incident) -> Int {
        let s = Int(get(i, "by", -1))
        if s >= 0 && w.guards[s] != nil { return s }
        return w.guards.keys.sorted().first ?? 0
    }

    static func resolve(_ w: World, _ i: Incident, by g: Char?, points: Bool = true, at: V3? = nil) {
        guard i.state == .active else { return }
        i.state = .resolved
        i.doneT = 0
        w.team.resolved += 1
        Shift.rating(w, Tune.ratingResolve)
        w.aiw.resolvedBy[Int(i.kind.rawValue)] += 1
        let slot = g?.slot ?? creditSlot(w, i)
        let gc = g ?? w.guardChar(slot: slot)
        let p = at ?? gc?.pos ?? i.pos
        if points {
            Shift.addPoints(w, slot: slot, Tune.pointsResolve, "pop.resolved", at: p)
            Shift.stat(w, slot: slot, \.resolved)
        }
        Roles.resolved(w, i, by: slot, at: p)      // supervisor-assigned bonus
        w.emit(.incidentResolved, a: gc?.id ?? 0, pos: p, value: Int32(i.id))
        for c in suspects(w, i) {
            c.flags.remove(.suspect)
            c.flags.remove(.fleeing)
        }
    }

    static func fail(_ w: World, _ i: Incident, update: String? = nil) {
        guard i.state == .active else { return }
        i.state = .failed
        i.doneT = 0
        w.team.failed += 1
        Shift.rating(w, Tune.ratingFail)
        w.aiw.failedBy[Int(i.kind.rawValue)] += 1
        w.emit(.incidentFailed, pos: i.pos, value: Int32(i.id))
        w.popup("pop.failed", at: i.pos, style: 1)
        if let u = update { w.emit(.incidentUpdate, pos: i.pos, value: Int32(i.id), text: Lines.id(u)) }
        for c in suspects(w, i) where c.pose != .cuffed {
            c.flags.remove(.fleeing)
        }
    }

    /// Suspect got away through an exit.
    static func escape(_ w: World, _ i: Incident, _ c: Char, stolen: Int = 0, damage: Int = 0) {
        let where_ = c.pos
        puff(w, c)
        i.suspects.removeAll { $0 == c.id }
        dropLoot(w, c)
        if stolen > 0 { Shift.stolen(w, stolen) }
        if damage > 0 { Shift.damage(w, damage) }
        i.vars["esc"] = get(i, "esc") + 1
        if i.state == .active {
            if !checkAll(w, i) { w.emit(.incidentUpdate, pos: where_, value: Int32(i.id), text: Lines.id("upd.escaped")) }
        }
    }

    /// Arrest-type incidents: once every suspect is arrested (resolved) or got away (failed), it's over.
    @discardableResult
    static func checkAll(_ w: World, _ i: Incident) -> Bool {
        guard i.state == .active else { return true }
        let n = get(i, "n")
        let arr = get(i, "arr"), esc = get(i, "esc")
        if n > 0 && arr + esc >= n {
            if esc == 0 { resolve(w, i, by: nil) } else { fail(w, i, update: "upd.escaped") }
            return true
        }
        return false
    }

    static func update(_ w: World, _ i: Incident, _ key: String) {
        w.emit(.incidentUpdate, pos: i.pos, value: Int32(i.id), text: Lines.id(key))
    }

    /// Start bolting: red marker, shout, radio line toward the exit.
    static func bolt(_ w: World, _ i: Incident, _ c: Char, key: String = "bark.thiefRun") {
        c.ai.script = 90
        AIMove.clearPath(c)
        c.ai.timer2 = 0
        c.flags.insert(.fleeing)
        c.flags.insert(.suspect)
        c.setAct(.none)
        i.spotted = true
        w.emit(.incidentUpdate, pos: c.pos, value: Int32(i.id), text: Lines.id(exitKey(w, from: c)))
        AI.bark(w, c, key, chance: 1)
    }

    static func syncPos(_ w: World, _ i: Incident, _ c: Char) {
        i.pos = c.pos
        i.level = c.level
    }

    // MARK: props carried by characters

    static func giveProp(_ w: World, _ kind: PropKind, to c: Char) -> Prop {
        let p = w.newProp(kind, at: c.pos + V3(0, 1, 0), level: c.level)
        p.heldBy = c.id
        p.life = 900
        return p
    }

    static func syncProps(_ w: World) {
        if w.props.isEmpty { return }
        for p in w.props where p.heldBy != 0 && (p.kind == .lootBag || p.kind == .pretzel || p.kind == .fries) {
            if let h = w.char(p.heldBy), !h.remove {
                p.pos = h.pos + V3(0, 0.9, 0)
                p.level = h.level
                p.yaw = h.yaw
                p.life = max(p.life, 30)
            } else {
                p.life = 0
            }
        }
        w.props.removeAll { $0.life <= 0 && ($0.kind == .lootBag || $0.kind == .pretzel || $0.kind == .fries) }
    }
}
