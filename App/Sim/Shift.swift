import Foundation
import simd

// The shift clock, phases (briefing → open → closing → report / fired), mall rating, points, complaints, grades
// and awards. Other systems report through the static API below.

enum Shift {
    static func begin(_ w: World) {
        w.team.phase = .briefing
        w.team.phaseT = 0
        w.team.clock = DevArgs.float("-clock") ?? 0
        w.team.grade = 0
        w.aiw.nextIncidentT = 5 + w.rng.range(0, 4)
        w.aiw.closingStarted = false
        w.emit(.shiftStart, value: Int32(w.team.shift))
    }

    static func tick(_ w: World, dt: Float) {
        w.team.phaseT += dt
        switch w.team.phase {
        case .briefing:
            if w.team.phaseT > Tune.briefingSeconds {
                w.team.phase = .open
                w.team.phaseT = 0
                w.emit(.radio, value: 0, text: Lines.id("disp.open"))
            }
        case .open, .closing:
            w.team.clock += dt * 360 / Tune.shiftSeconds
            if w.team.rating <= 0 { fire(w); return }
            if w.team.phase == .open && w.team.clock >= Tune.closingAtClock {
                w.team.phase = .closing
                w.team.phaseT = 0
                w.aiw.closingStarted = true
                w.emit(.closing)
                w.emit(.radio, value: 0, text: Lines.id("disp.closing"))
                let p = w.guardChar(slot: w.guards.keys.sorted().first ?? 0)?.pos ?? .zero
                w.popup("pop.closing", at: p, style: 3)
            }
            if w.team.clock >= Tune.lockupAtClock { Lockup.begin(w) }   // LOCKUP phase (Sim/Lockup.swift)
        case .lockup:
            Lockup.tick(w, dt: dt)                                      // ends with Shift.endShift
        default: break
        }
    }

    // MARK: end of shift

    static func score(_ w: World) -> Float {
        let t = w.team
        var s = t.rating
        s += min(10, Float(t.resolved) * 0.8)
        s -= Float(t.failed) * 1.5
        s -= min(10, Float(t.complaints))
        return s
    }

    static func gradeFor(_ s: Float) -> Int {
        if s >= 80 { return 0 }
        if s >= 66 { return 1 }
        if s >= 52 { return 2 }
        if s >= 38 { return 3 }
        return 4
    }

    static func endShift(_ w: World) {
        w.team.clock = 360
        let g = gradeFor(score(w))
        w.team.grade = g
        w.team.phaseT = 0
        if g >= 4 {
            w.team.phase = .fired
            w.emit(.fired, value: Int32(g))
        } else {
            w.team.phase = .report
            w.emit(.shiftEnd, value: Int32(g))
        }
    }

    static func fire(_ w: World) {
        guard w.team.phase != .fired else { return }
        w.team.phase = .fired
        w.team.phaseT = 0
        w.team.grade = 4
        w.team.rating = 0
        w.emit(.fired, value: 4)
    }

    /// Host pressed NEXT SHIFT on the report card: new crowd, clean mall, guards back at the office.
    static func next(_ w: World) {
        w.team.shift += 1
        for c in w.chars where !c.isGuard { c.remove = true }
        w.sweep()
        w.incidents.removeAll()
        w.decals.removeAll()
        w.props.removeAll()
        w.tasks.removeAll()
        w.escStopped = 0
        w.exitsLocked = 0
        w.lights = 0
        w.aiw = AIWorld()
        w.team.rating = clampf(w.team.rating, 50, 100)
        w.team.stolen = 0
        w.team.damage = 0
        w.team.resolved = 0
        w.team.failed = 0
        w.team.complaints = 0
        w.team.grade = 0
        w.stats = Array(repeating: GuardStats(), count: maxPlayers)
        let sp = w.mall.guardSpawns
        for v in w.vehicles {
            v.pos = v.home.pos; v.yaw = v.home.yaw; v.level = v.home.level
            v.speed = 0; v.steer = 0; v.driver = 0; v.riders = []; v.flags = []
        }
        for (slot, id) in w.guards {
            guard let g = w.char(id), !sp.isEmpty else { continue }
            let s = sp[slot % sp.count]
            g.pos = s.pos; g.level = s.level; g.yaw = s.yaw; g.pitch = 0
            g.vel = .zero; g.wish = .zero; g.esc = -1; g.grounded = true
            g.hold = 0; g.heldBy = 0; g.veh = 0; g.partner = 0; g.weapon = .hands; g.held = []
            g.pose = .stand; g.poseT = 0; g.act = .none; g.actT = 0
            g.cb = CombatState()
            g.ai = AIState()
        }
        AI.setup(w)
        begin(w)
    }

    // MARK: reporting API (other systems call these)

    /// Points for a guard (popup at pos). `key` = Lines key for the reason ("pop.arrest").
    static func addPoints(_ w: World, slot: Int, _ pts: Int, _ key: String, at pos: V3) {
        guard slot >= 0 && slot < maxPlayers else { return }
        w.stats[slot].points += Int32(pts)
        w.emit(.points, a: w.guards[slot] ?? 0, pos: pos + V3(0, 1.9, 0), value: Int32(pts), text: Lines.id(key))
    }

    /// A guard hurt an innocent.
    static func complaint(_ w: World, guardChar g: Char, victim v: Char, _ key: String) {
        let slot = g.slot
        guard slot >= 0 && slot < maxPlayers else { return }
        let now = Float(w.time)
        if now - w.aiw.lastComplaint[slot] < 1.2 { return }
        w.aiw.lastComplaint[slot] = now
        w.team.complaints += 1
        rating(w, Tune.ratingComplaint)
        stat(w, slot: slot, \.complaints)
        addPoints(w, slot: slot, Tune.pointsComplaint, key, at: v.pos)
        w.emit(.complaint, a: g.id, b: v.id, pos: v.pos, text: Lines.id(key))
    }

    static func rating(_ w: World, _ delta: Float) { w.team.rating = clampf(w.team.rating + delta, 0, 100) }

    static func stolen(_ w: World, _ dollars: Int) {
        w.team.stolen += dollars
        rating(w, Tune.ratingPer100Stolen * Float(dollars) / 100)
    }

    static func damage(_ w: World, _ dollars: Int) {
        w.team.damage += dollars
        rating(w, Tune.ratingPer100Damage * Float(dollars) / 100)
    }

    /// Bump a stat for a guard slot (keyPath into GuardStats).
    static func stat(_ w: World, slot: Int, _ kp: WritableKeyPath<GuardStats, UInt16>) {
        guard slot >= 0 && slot < w.stats.count else { return }
        w.stats[slot][keyPath: kp] &+= 1
    }
}
