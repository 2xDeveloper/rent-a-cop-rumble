import Foundation
import simd

// Hits, grabs, throws, tackles, taser, cuffs, armbars, suplexes + their timers.
// Other systems (AI troublemakers, bots, vehicles) call the static API below; keep these signatures.
// Rules of thumb: kids are never harmed (boop), `holds()` is the only trusted "who am I holding" (kids that follow a
// guard reuse `hold` for the guard id), complaints go through `complain()` (once per victim per few seconds).

enum Combat {
    // MARK: - helpers

    @inline(__always) static func levelAt(_ y: Float) -> Int { y >= 11.9 ? 2 : (y >= 5.9 ? 1 : 0) }
    @inline(__always) static func scale(_ c: Char) -> Float { c.arch == .kid ? Tune.kidScale : 1 }

    /// The character `a` is really holding (both links agree).
    static func holds(_ w: World, _ a: Char) -> Char? {
        guard a.hold != 0, let v = w.char(a.hold), v.heldBy == a.id else { return nil }
        return v
    }

    static func isDown(_ c: Char) -> Bool { c.pose == .down || c.pose == .tased || c.pose == .pinned || c.pose == .getUp }

    /// Can a punch/slap land on this character right now?
    static func punchable(_ c: Char) -> Bool {
        switch c.pose {
        case .stand, .stagger, .sit, .cuffed, .swim, .held, .dive, .ride: return true
        default: return false
        }
    }

    /// First blocked point along a segment (walls, glass, railings at that height), or nil.
    static func lineHit(_ w: World, from: V3, to: V3) -> V3? {
        let d = to - from
        let len = simd_length(d)
        if len < 0.05 { return nil }
        let n = max(1, Int(len / 0.3))
        for i in 1...n {
            let p3 = from + d * (Float(i) / Float(n))
            var p = V2(p3.x, p3.z)
            let push = w.mall.pushOut(&p, level: levelAt(p3.y), y: p3.y - 0.05, height: 0.1, radius: 0.04)
            if push != .zero { return p3 }
        }
        return nil
    }

    /// Best character in a cone in front of `eye` (nearest + most centered). `ok` filters candidates.
    static func findTarget(_ w: World, from a: Char, eye: V3, yaw: Float, range: Float, cone: Float,
                           ok: (Char) -> Bool) -> Char? {
        var best: Char? = nil
        var bestScore = Float.greatestFiniteMagnitude
        for c in w.chars {
            if c === a || c.remove || c.pose == .gone || c.pose == .pinned || c.pose == .pinning { continue }
            if c.heldBy == a.id { continue }
            if abs(c.pos.y - a.pos.y) > 2.0 { continue }
            if !ok(c) { continue }
            let dx = c.pos.x - eye.x, dz = c.pos.z - eye.z
            let d = (dx * dx + dz * dz).squareRoot()
            if d > range + 0.3 { continue }
            var diff: Float = 0
            if d > 0.3 {
                diff = abs(wrapAngle(atan2(-dx, -dz) - yaw))
                if diff > cone + 0.34 / d { continue }
            }
            let score = d + diff * 1.5
            if score < bestScore { bestScore = score; best = c }
        }
        if let b = best {
            let tp = b.pos + V3(0, (b.pose == .down ? 0.3 : 1.0) * scale(b), 0)
            if lineHit(w, from: eye, to: tp) != nil { return nil }
        }
        return best
    }

    /// File a complaint (guard hurt an innocent). Once per victim per 4 s. Kids are never hurt, so never here.
    static func complain(_ w: World, _ g: Char, _ v: Char, _ key: String = "pop.complaint") {
        guard g.isGuard, v.arch.isInnocent, !v.arch.isChild, !v.flags.contains(.suspect) else { return }
        if w.time - v.cb.complaintAt < 4 { return }
        v.cb.complaintAt = w.time
        w.combat.complaintsFiled += 1
        Shift.complaint(w, guardChar: g, victim: v, key)
    }

    /// Consequences of a guard hurting `v`: friendly-fire event for coworkers, complaint for innocents.
    static func harm(_ w: World, _ a: Char, _ v: Char, force: Bool = false) {
        guard a.isGuard, v !== a else { return }
        if v.isGuard {
            if v.cb.hitReact <= 0 || force { w.emit(.friendlyFire, a: a.id, b: v.id, pos: v.pos); v.cb.hitReact = 1.0 }
            return
        }
        complain(w, a, v)
    }

    static func bumpStat(_ w: World, _ c: Char, _ kp: WritableKeyPath<GuardStats, UInt16>) {
        if c.isGuard && c.slot >= 0 { Shift.stat(w, slot: c.slot, kp) }
    }

    // MARK: - tick

    static func tick(_ w: World, dt: Float) {
        for c in w.chars where !c.remove {
            c.cb.punchCD = max(0, c.cb.punchCD - dt)
            c.cb.slapCD = max(0, c.cb.slapCD - dt)
            c.cb.tackleCD = max(0, c.cb.tackleCD - dt)
            c.cb.taserCD = max(0, c.cb.taserCD - dt)
            c.cb.hitReact = max(0, c.cb.hitReact - dt)
            c.cb.grabGrace = max(0, c.cb.grabGrace - dt)
            c.cb.slipCD = max(0, c.cb.slipCD - dt)
            c.cb.runOverCD = max(0, c.cb.runOverCD - dt)
            c.cb.emoteCD = max(0, c.cb.emoteCD - dt)
            c.cb.hornCD = max(0, c.cb.hornCD - dt)
            c.cb.resyncT = max(0, c.cb.resyncT - dt)
            if c.cb.prevPose != c.pose {
                if c.pose == .stand { c.cb.resyncT = 0.3 }
                c.cb.prevPose = c.pose
            }
            if c.cb.daze > 0 {
                c.cb.dazeT -= dt
                if c.cb.dazeT <= 0 { c.cb.daze = 0 }
            }
            if c.cb.daze > 0 { c.flags.insert(.dazed) } else if c.flags.contains(.dazed) { c.flags.remove(.dazed) }
            if c.cb.wetT > 0 {
                c.cb.wetT -= dt
                if c.cb.wetT <= 0 { c.flags.remove(.wet) }
            }
            // taser cartridges / pistol magazine reload manually (Sim/Weapons.swift); strikes, blocks, combos
            CombatMoves.tickChar(w, c, dt: dt)
            if c.isGuard { Weapons.tickChar(w, c, dt: dt) }
            clearActs(w, c)

            switch c.pose {
            case .stagger:
                if c.poseT > (c.cb.staggerFor > 0 ? c.cb.staggerFor : Tune.staggerTime) {
                    c.cb.staggerFor = 0
                    c.setPose(c.cb.cuffed ? .cuffed : .stand)
                    switch c.act {
                    case .spin, .hitHead, .hitBody, .hitBig: c.setAct(.none)
                    default: break
                    }
                }
            case .tased:
                if c.poseT > (c.cb.tasedFor > 0 ? c.cb.tasedFor : Tune.tasedStiff) {
                    let down = c.cb.tasedDown
                    c.cb.tasedFor = 0
                    c.cb.tasedDown = 0
                    if down < 0 {
                        // the monster shakes it off and roars (no fall)
                        c.flags.remove(.shocked)
                        c.setPose(.stand)
                        w.emit(.roar, a: c.id, pos: c.pos + V3(0, 2.2, 0))
                    } else {
                        let back = fwd(c.yaw) * -1.6
                        knockCore(w, c, by: nil, impulse: V3(back.x, 2.2, back.z), time: down > 0 ? down : Tune.tasedDown, stat: false)
                    }
                }
            case .down:
                if c.poseT > c.cb.downTime && c.cb.lockedBy == 0 && !c.cb.air {
                    if c.act == .sleep && !c.isGuard && c.flags.contains(.subdued) && hashf(c.seed, w.tick) < 0.5 { w.bark(c, "bark.cbWakeUp") }
                    c.setPose(.getUp)
                    w.emit(.getUp, a: c.id, pos: c.pos)
                } else if c.poseT > c.cb.downTime + 10 {
                    c.cb.lockedBy = 0; c.cb.air = false
                }
            case .getUp:
                if c.act == .sleep || c.act == .choked || c.act == .wiggle { c.setAct(.none) }
                if c.poseT > Tune.getUpTime {
                    c.setPose(c.cb.cuffed ? .cuffed : .stand)
                    c.flags.remove(.subdued)
                    if c.cb.shooter == 0 { c.flags.remove(.shocked) }
                    c.cb.thrownBy = 0
                }
            case .held:
                heldTick(w, c, dt: dt)
            case .swim:
                if c.cb.swimT > 0 {
                    c.cb.swimT -= dt
                    if c.cb.swimT <= 0 { c.setPose(.getUp) }
                }
            case .dive:
                diveTick(w, c, dt: dt)
            default: break
            }
            if c.partner != 0 || c.pose.isGrapple { CombatMoves.grappleTick(w, c, dt: dt) }
            if c.cb.cuffTarget != 0 { cuffTick(w, c, dt: dt) }
            if c.cb.armTarget != 0 { armTick(w, c, dt: dt) }
        }
        Weapons.tickWorld(w, dt: dt)
    }

    private static func clearActs(_ w: World, _ c: Char) {
        if let d = CombatMoves.actDuration(c.act) {
            // one-shot acts (strikes last MoveInfo.total, draw / shoot / fumble / sprawl ...)
            if c.actT > d { c.setAct(CombatMoves.idleAct(w, c)) }
            return
        }
        switch c.act {
        case .punchL, .punchR, .taser, .spin:
            if c.actT > 0.4 { c.setAct(.none) }
        case .throwing:
            if c.actT > 0.5 { c.setAct(.none) }
        case .suplex:
            if c.actT > 0.9 { c.setAct(.none) }
        case .grab:
            if c.actT > 0.35 { c.setAct(holds(w, c) != nil ? .carry : .none) }
        case .carry:
            if c.isGuard && holds(w, c) == nil { c.setAct(.none) }
        case .cuff:
            if c.cb.cuffTarget == 0 && c.cb.cuffCtl <= 0 { c.setAct(.none) }
        case .wiggle:
            if c.pose != .held && !c.pose.isGrappleBottom { c.setAct(.none) }
        case .reload:
            if c.cb.reloadT <= 0 { c.setAct(.none) }
        case .choke:
            if c.cb.chokeT <= 0 { c.setAct(.none) }
        case .choked:
            if c.pose != .backBottom { c.setAct(.none) }
        case .drive:
            if c.isGuard && c.veh == 0 { c.setAct(.none) }
        default: break
        }
    }

    // MARK: - hits

    /// A punch or slap from `a` along its eye/yaw/pitch (players, bots and NPC brawlers all use this).
    static func punch(_ w: World, _ a: Char, slap: Bool) {
        guard a.pose == .stand, !a.remove else { return }
        guard holds(w, a) == nil else { return }
        // NPCs (brawlers, Santa, the angry guest...) throw real combos through the move system (blockable, NEXT bonus)
        if !a.isGuard { CombatMoves.npcPunch(w, a, slap: slap); return }
        if slap { if a.cb.slapCD > 0 { return } } else if a.cb.punchCD > 0 { return }
        let fist = a.cb.nextFist & 1
        if slap {
            a.cb.slapCD = Tune.slapCooldown
            a.cb.punchCD = max(a.cb.punchCD, 0.2)
            a.setAct(.slap)
        } else {
            a.cb.punchCD = Tune.punchCooldown
            a.cb.nextFist += 1
            a.setAct(fist == 0 ? .punchL : .punchR)
        }
        let eye = a.eye
        guard let v = findTarget(w, from: a, eye: eye, yaw: a.yaw, range: Tune.punchRange, cone: Tune.punchCone,
                                 ok: { punchable($0) }) else {
            let whiff = eye + lookDir(yaw: a.yaw, pitch: a.pitch) * Tune.punchRange
            w.emit(slap ? .slap : .punch, a: a.id, b: 0, pos: whiff, value: Int32(fist))
            return
        }
        let hitPos = v.pos + V3(0, 1.3 * scale(v), 0)
        w.emit(slap ? .slap : .punch, a: a.id, b: v.id, pos: hitPos, value: Int32(fist))
        if slap { bumpStat(w, a, \.slaps) } else { bumpStat(w, a, \.punches) }
        if v.arch.isChild {
            // gentle boop: a little shove, nothing harmful
            v.vel += fwd(a.yaw) * 0.8
            return
        }
        let dir = fwd(a.yaw)
        if v.pose == .tased { return }
        if v.pose == .held || v.pose == .ride {
            v.cb.daze += 1
            v.cb.dazeT = Tune.dazeWindow
            if v.cb.daze >= Tune.dazeToKnock {
                v.cb.daze = 0
                knockCore(w, v, by: a, impulse: dir * 3 + V3(0, 2.5, 0), time: Tune.knockTime, stat: true)
            }
            harm(w, a, v)
            return
        }
        let runningThief = (v.arch == .thief || v.arch == .pickpocket) && (v.speed > 3.0 || v.flags.contains(.fleeing))
        v.cb.daze += 1
        v.cb.dazeT = Tune.dazeWindow
        if runningThief || v.cb.daze >= Tune.dazeToKnock {
            v.cb.daze = 0
            knockCore(w, v, by: a, impulse: dir * (slap ? 3.5 : 4.6) + V3(0, 2.6, 0), time: Tune.knockTime, stat: true)
        } else {
            stagger(w, v, by: a)
            if slap {
                v.setAct(.spin)
                v.yaw = wrapAngle(v.yaw + 1.6)
            }
            v.vel += dir * (slap ? 1.5 : 2.4)
        }
        harm(w, a, v)
    }

    /// Knock a character down (ragdoll) with an impulse velocity (m/s). `time` = seconds on the floor.
    static func knockDown(_ w: World, _ v: Char, by: Char?, impulse: V3, time: Float = Tune.knockTime) {
        knockCore(w, v, by: by, impulse: impulse, time: time, stat: true)
    }

    static func knockCore(_ w: World, _ v: Char, by: Char?, impulse: V3, time: Float, stat: Bool) {
        if v.pose == .gone || v.remove { return }
        // any knockdown ends a grapple (both sides), a strike in progress, a choke / cuff from control
        if v.partner != 0 && v.pose != .pinned && v.pose != .pinning { CombatMoves.breakGrapple(w, v) }
        CombatMoves.cancelMove(v)
        v.cb.tasedFor = 0
        v.cb.tasedDown = 0
        v.cb.staggerFor = 0
        if v.pose == .pinned, let g = w.char(v.cb.pinnedBy) {
            endPin(w, guardChar: g, victim: v)
        } else if v.pose == .pinning, let t = w.char(v.cb.armTarget) {
            endPin(w, guardChar: v, victim: t)
        }
        releaseGrips(w, v)
        if v.veh != 0 { Vehicles.exit(w, v) }
        if v.cb.cuffTarget != 0 { cancelCuff(w, v) }
        v.setPose(.down)
        v.setAct(.none)
        v.cb.downTime = time
        v.cb.air = true
        v.cb.airMaxY = v.pos.y
        v.vel = impulse
        v.esc = -1
        v.grounded = false
        w.emit(.knockdown, a: v.id, b: by?.id ?? 0, pos: v.pos, vec: impulse)
        if stat && v.isGuard { bumpStat(w, v, \.knockedDown) }
    }

    static func stagger(_ w: World, _ v: Char, by: Char?) {
        switch v.pose {
        case .stand, .stagger, .sit, .cuffed:
            releaseGrips(w, v)
            CombatMoves.cancelMove(v)
            v.cb.staggerFor = 0
            v.setPose(.stagger)
            w.emit(.stagger, a: v.id, b: by?.id ?? 0, pos: v.pos)
        default: break
        }
    }

    /// Stagger with a length and a hit-reaction act (.hitHead / .hitBody / .hitBig). Same poses as stagger().
    static func stagger(_ w: World, _ v: Char, by: Char?, time: Float, act: Act) {
        switch v.pose {
        case .stand, .stagger, .sit, .cuffed:
            stagger(w, v, by: by)
            v.poseT = 0
            v.cb.staggerFor = time
            v.act = act
            v.actT = 0
        default: break
        }
    }

    /// Body size for hit tests (kids small, the monster 2.6 m).
    @inline(__always) static func bodyScale(_ c: Char) -> Float {
        c.arch == .kid ? Tune.kidScale : (c.arch == .monster ? 1.48 : 1)
    }

    /// Complaint with an explicit reason (shot an innocent / a coworker = big: double rating hit; excessive force
    /// on an unarmed suspect). Once per victim per 4 s, like complain().
    static func complainWithReason(_ w: World, _ g: Char, _ v: Char, _ key: String, big: Bool) {
        guard g.isGuard, v !== g, !v.arch.isChild, v.arch != .mannequin, !v.arch.isMonster else { return }
        if w.time - v.cb.complaintAt < 4 { return }
        v.cb.complaintAt = w.time
        w.combat.complaintsFiled += 1
        let before = w.team.complaints
        Shift.complaint(w, guardChar: g, victim: v, key)
        if big && w.team.complaints != before {     // (Shift has a per-guard complaint cooldown)
            Shift.rating(w, Tune.ratingComplaint)
            Shift.addPoints(w, slot: g.slot, Tune.pointsComplaint, key, at: v.pos)
        }
    }

    // MARK: - grab / throw

    /// `a` grabs `target`. Returns false if not possible.
    @discardableResult
    static func grab(_ w: World, _ a: Char, target t: Char) -> Bool {
        guard a.pose == .stand, !a.remove, t !== a, t.heldBy == 0, t.cb.grabGrace <= 0 else { return false }
        guard holds(w, a) == nil else { return false }
        switch t.pose {
        case .stand, .stagger, .down, .getUp, .tased, .cuffed, .sit, .swim: break
        default: return false
        }
        guard dist2(a.pos, t.pos) <= Tune.grabRange + 0.5, abs(a.pos.y - t.pos.y) < 2.2 else { return false }
        if holds(w, t) != nil { releaseGrips(w, t) }
        if t.cb.cuffTarget != 0 { cancelCuff(w, t) }
        t.cb.lockedBy = 0
        a.hold = t.id
        t.heldBy = a.id
        t.setPose(.held)
        t.setAct(.none)
        t.vel = .zero
        t.cb.heldT = 0
        t.cb.wiggle = 0
        t.cb.air = false
        t.esc = -1
        a.setAct(.grab)
        w.emit(.grab, a: a.id, b: t.id, pos: t.pos + V3(0, 1, 0))
        return true
    }

    /// `a` lets go of whoever it holds; with `throwVel` it's a yeet.
    static func release(_ w: World, _ a: Char, throwVel: V3?) {
        guard let v = holds(w, a) else { return }
        a.hold = 0
        v.heldBy = 0
        let f = fwd(a.yaw)
        if let tv = throwVel, !v.arch.isChild {
            a.setAct(.throwing)
            var sp = V2(a.pos.x + f.x * 0.6, a.pos.z + f.z * 0.6)
            w.mall.pushOut(&sp, level: a.level, y: a.pos.y + 0.8, height: 0.4, radius: 0.3)
            v.pos = V3(sp.x, a.pos.y + 1.0, sp.y)
            v.level = a.level
            v.cb.thrownFromLevel = a.level
            v.cb.thrownSuspect = v.flags.contains(.suspect)
            w.emit(.yeet, a: a.id, b: v.id, pos: v.pos, vec: tv)
            knockCore(w, v, by: a, impulse: tv, time: Tune.thrownKnockTime, stat: true)
            v.cb.thrownBy = a.id
            bumpStat(w, a, \.yeets)
            harm(w, a, v)
        } else {
            // gentle drop / kid set down on their feet
            var sp = V2(a.pos.x + f.x * 0.8, a.pos.z + f.z * 0.8)
            w.mall.pushOut(&sp, level: a.level, y: a.pos.y, radius: 0.3)
            v.pos = V3(sp.x, a.pos.y, sp.y)
            v.level = a.level
            v.vel = .zero
            v.grounded = true
            v.cb.grabGrace = 0.8
            v.setPose(v.cb.cuffed ? .cuffed : .stagger)
            w.emit(.drop, a: a.id, b: v.id, pos: v.pos)
        }
        if a.act == .carry || a.act == .grab { a.setAct(.none) }
    }

    /// Drops whoever `c` holds (they fall) and frees `c` from any grip. Used before knockdowns, tases, vehicle entry.
    static func releaseGrips(_ w: World, _ c: Char) {
        if let v = holds(w, c) {
            c.hold = 0
            v.heldBy = 0
            v.setPose(.down)
            v.cb.downTime = 0.9
            v.cb.air = true
            v.cb.airMaxY = v.pos.y
            v.cb.grabGrace = 0.8
            v.vel = V3(c.vel.x, 0.5, c.vel.z)
            w.emit(.drop, a: c.id, b: v.id, pos: v.pos)
        }
        if c.heldBy != 0 {
            if let h = w.char(c.heldBy), h.hold == c.id {
                h.hold = 0
                if h.act == .carry || h.act == .grab { h.setAct(.none) }
            }
            c.heldBy = 0
            if c.act == .wiggle { c.setAct(.none) }
        }
    }

    /// Mash to get out of a grip (players + bot guards).
    static func wiggle(_ w: World, _ c: Char) {
        guard c.pose == .held else { return }
        c.cb.wiggle += 1
        c.setAct(.wiggle)
        c.cb.wiggleEvT += 1
        if Int(c.cb.wiggleEvT) % 2 == 0 { w.emit(.wiggle, a: c.id, pos: c.pos) }
        if c.cb.wiggle >= Float(Tune.guardEscapeTaps), let h = w.char(c.heldBy) { escape(w, c, from: h) }
    }

    static func escape(_ w: World, _ v: Char, from h: Char) {
        h.hold = 0
        v.heldBy = 0
        if h.act == .carry || h.act == .grab { h.setAct(.none) }
        let f = fwd(h.yaw)
        w.emit(.escape, a: v.id, b: h.id, pos: v.pos)
        knockCore(w, v, by: nil, impulse: V3(f.x * 1.8, 1.6, f.z * 1.8), time: 0.9, stat: false)
        v.cb.grabGrace = 1.0
        stagger(w, h, by: v)
    }

    private static func heldTick(_ w: World, _ c: Char, dt: Float) {
        guard let h = w.char(c.heldBy), h.hold == c.id, h.pose != .gone else {
            c.heldBy = 0
            c.setPose(.down)
            c.cb.downTime = 0.8
            c.cb.air = true
            c.cb.airMaxY = c.pos.y
            c.vel = .zero
            return
        }
        switch h.pose {
        case .down, .tased, .getUp, .pinned, .pinning, .ride, .dive, .cuffed:
            releaseGrips(w, h)
            return
        default: break
        }
        c.cb.heldT += dt
        if c.isGuard && w.isHuman(slot: c.slot) {
            c.cb.wiggle = max(0, c.cb.wiggle - 2.5 * dt)
        } else {
            let lim = Tune.npcEscapeTime * (0.8 + 0.5 * hashf(c.seed, 3)) * (c.isGuard ? 1.5 : 1)
            c.cb.wiggleEvT += dt
            if c.cb.wiggleEvT >= 1.0 {
                c.cb.wiggleEvT = 0
                w.emit(.wiggle, a: c.id, pos: c.pos)
            }
            if c.act != .wiggle { c.setAct(.wiggle) }
            if c.cb.heldT > lim { escape(w, c, from: h) }
        }
    }

    // MARK: - tackle

    static func tackle(_ w: World, _ a: Char) {
        guard a.pose == .stand, a.cb.tackleCD <= 0, holds(w, a) == nil else { return }
        let f = fwd2(a.yaw)
        a.cb.tackleCD = Tune.tackleCooldown
        a.cb.tackleT = Tune.tackleTime
        a.cb.tackleDir = f
        a.cb.tackleHit = false
        a.cb.sprintDive = false
        a.cb.tackleTarget = 0
        CombatMoves.cancelMove(a)
        a.setPose(.dive)
        a.vel = V3(f.x * Tune.tackleSpeed, 0, f.y * Tune.tackleSpeed)
        w.emit(.tackle, a: a.id, pos: a.pos, vec: V3(f.x, 0, f.y))
        bumpStat(w, a, \.tackles)
    }

    private static func diveTick(_ w: World, _ c: Char, dt: Float) {
        c.cb.tackleT -= dt
        if c.cb.sprintDive {
            CombatMoves.diveTick(w, c, dt: dt)      // sprint tackle: homing, side control on a hit, faceplant on a miss
            return
        }
        let dir = V3(c.cb.tackleDir.x, 0, c.cb.tackleDir.y)
        var victim: Char? = nil
        var bestD: Float = 1.05
        for o in w.chars where o !== c && !o.remove {
            switch o.pose {
            case .stand, .stagger, .sit, .cuffed, .swim: break
            default: continue
            }
            if abs(o.pos.y - c.pos.y) > 1.4 { continue }
            let dx = o.pos.x - c.pos.x, dz = o.pos.z - c.pos.z
            let d = (dx * dx + dz * dz).squareRoot()
            if d >= bestD { continue }
            if dx * dir.x + dz * dir.z < -0.3 { continue }
            bestD = d
            victim = o
        }
        if let v = victim {
            c.cb.tackleHit = true
            w.emit(.tackleHit, a: c.id, b: v.id, pos: v.pos + V3(0, 1, 0))
            if v.arch.isChild {
                stagger(w, v, by: c)
            } else {
                knockCore(w, v, by: c, impulse: dir * 5.5 + V3(0, 2.5, 0), time: Tune.knockTime, stat: true)
                harm(w, c, v)
            }
            knockCore(w, c, by: nil, impulse: dir * 2.5 + V3(0, 1.5, 0), time: Tune.tackleSelfDown, stat: false)
            return
        }
        let slow = c.poseT > 0.12 && simd_length(V2(c.vel.x, c.vel.z)) < 2.0
        if c.cb.tackleT <= 0 || slow {
            knockCore(w, c, by: nil, impulse: dir * 2.0 + V3(0, 1.2, 0), time: Tune.tackleSelfDown, stat: false)
        }
    }

    // MARK: - taser

    private static func raySphere(_ o: V3, _ d: V3, _ c: V3, _ r: Float) -> Float? {
        let oc = c - o
        let t = simd_dot(oc, d)
        if t < -r { return nil }
        let d2 = simd_length_squared(oc) - t * t
        if d2 > r * r { return nil }
        return max(0, t - (r * r - d2).squareRoot())
    }

    /// Ray vs sphere: distance along the (unit) ray to the sphere, or nil (the other combat files use it too).
    static func rayHitSphere(_ o: V3, _ d: V3, _ c: V3, _ r: Float) -> Float? { raySphere(o, d, c, r) }

    /// The TASER button: quick-draws the taser if needed and fires the X2 probes
    /// (Sim/Weapons.swift: 2 probes, wires, 5 s cycles, drive-stun < 1 m). Returns false if it couldn't fire.
    @discardableResult
    static func fireTaser(_ w: World, _ a: Char, eye: V3, yaw: Float, pitch: Float) -> Bool {
        guard a.pose == .stand || a.pose == .ride, !a.remove else { return false }
        if a.weapon != .taser {
            guard !a.cb.noTaser, !a.isGuard || RolePerks.canUse(a.role, .taser) else { return false }
            a.weapon = .taser
            a.cb.reloadT = 0
            w.emit(.draw, a: a.id, pos: a.pos, value: Int32(WeaponKind.taser.rawValue))
        }
        return Weapons.fireTaser(w, a, eye: eye, yaw: yaw, pitch: pitch)
    }

    /// Taser lockup on `v`: one X2 cycle (Tune.taserCycleTime stiff, then down Tune.taserAfterDown).
    /// The monster only locks up Tune.monsterTaserStun and shakes it off (no fall).
    static func tase(_ w: World, _ v: Char, by: Char?) {
        guard v.pose != .gone, !v.remove, !v.arch.isChild else { return }
        if v.partner != 0 && v.pose != .pinned && v.pose != .pinning { CombatMoves.breakGrapple(w, v) }
        CombatMoves.cancelMove(v)
        if v.pose == .pinned, let g = w.char(v.cb.pinnedBy) {
            endPin(w, guardChar: g, victim: v)
        } else if v.pose == .pinning, let t = w.char(v.cb.armTarget) {
            endPin(w, guardChar: v, victim: t)
        }
        releaseGrips(w, v)
        if v.veh != 0 { Vehicles.exit(w, v) }
        if v.cb.cuffTarget != 0 { cancelCuff(w, v) }
        v.setPose(.tased)
        v.poseT = 0
        v.setAct(.none)
        v.vel = .zero
        v.flags.insert(.shocked)
        v.cb.air = false
        v.cb.staggerFor = 0
        if v.arch.isMonster {
            v.cb.tasedFor = Tune.monsterTaserStun
            v.cb.tasedDown = -1
            w.emit(.tased, a: v.id, b: by?.id ?? 0, pos: v.pos + V3(0, 1.6, 0))
            w.emit(.monsterHit, a: v.id, b: by?.id ?? 0, pos: v.pos + V3(0, 1.6, 0), value: 0)
            return
        }
        v.cb.tasedFor = Tune.taserCycleTime
        v.cb.tasedDown = Tune.taserAfterDown
        w.emit(.tased, a: v.id, b: by?.id ?? 0, pos: v.pos + V3(0, 1, 0))
        if !v.isGuard && v.arch != .mannequin && hashf(v.seed, w.tick) < 0.35 { w.bark(v, "bark.cbTased") }
        if let g = by, g.isGuard {
            bumpStat(w, g, \.tases)
            if v.isGuard {
                bumpStat(w, g, \.friendlyTases)
                w.emit(.friendlyFire, a: g.id, b: v.id, pos: v.pos)
            } else {
                complain(w, g, v)
            }
        }
        if v.isGuard { bumpStat(w, v, \.tasedTaken) }
    }

    // MARK: - suplex

    @discardableResult
    static func suplex(_ w: World, _ g: Char) -> Bool {
        guard g.pose == .stand, let v = holds(w, g) else { return false }
        if v.arch.isChild { release(w, g, throwVel: nil); return true }
        let f = fwd(g.yaw)
        g.hold = 0
        v.heldBy = 0
        v.pos = g.pos + f * 0.1 + V3(0, 1.9, 0)
        w.emit(.suplex, a: g.id, b: v.id, pos: g.pos)
        knockCore(w, v, by: g, impulse: V3(-f.x * 3.8, 4.4, -f.z * 3.8), time: Tune.suplexDown, stat: true)
        bumpStat(w, g, \.suplexes)
        if v.flags.contains(.suspect) { Shift.addPoints(w, slot: g.slot, Tune.pointsStyle, "pop.suplex", at: v.pos) }
        harm(w, g, v)
        knockCore(w, g, by: nil, impulse: V3(-f.x * 1.8, 2.0, -f.z * 1.8), time: 1.2, stat: false)
        return true
    }

    // MARK: - cuffs

    private static func cuffable(_ t: Char) -> Bool {
        (t.pose == .down || t.pose == .tased || t.pose == .pinned) && t.arch.isCuffable && !t.arch.isChild
    }

    /// Start cuffing a downed / tased / pinned character (0.9 s, stay close). Returns false if not allowed.
    /// Never the monster, a mannequin, a raccoon or a kid; someone held down in a grapple is cuffed from control.
    @discardableResult
    static func startCuff(_ w: World, _ g: Char, target t: Char) -> Bool {
        guard g.pose == .stand, g.cb.cuffTarget == 0, g.cb.armTarget == 0, holds(w, g) == nil else { return false }
        guard t !== g, cuffable(t), t.heldBy == 0, !t.cb.cuffed else { return false }
        guard t.partner == 0 || t.pose == .pinned else { return false }
        guard t.cb.lockedBy == 0 || t.cb.lockedBy == g.id || t.pose == .pinned else { return false }
        guard dist2(g.pos, t.pos) <= 2.4, abs(g.pos.y - t.pos.y) < 2.0 else { return false }
        g.cb.cuffTarget = t.id
        g.cb.cuffT = 0
        if t.pose != .pinned { t.cb.lockedBy = g.id }
        g.setAct(.cuff)
        g.vel = .zero
        w.emit(.cuffStart, a: g.id, b: t.id, pos: t.pos)
        return true
    }

    static func cancelCuff(_ w: World, _ g: Char) {
        if let t = w.char(g.cb.cuffTarget), t.cb.lockedBy == g.id { t.cb.lockedBy = 0 }
        g.cb.cuffTarget = 0
        g.cb.cuffT = 0
        if g.act == .cuff { g.setAct(.none) }
    }

    private static func cuffTick(_ w: World, _ g: Char, dt: Float) {
        guard let t = w.char(g.cb.cuffTarget), g.pose == .stand, cuffable(t), t.heldBy == 0,
              dist2(g.pos, t.pos) < 3.0 else { cancelCuff(w, g); return }
        g.cb.cuffT += dt
        if g.cb.cuffT < Tune.cuffTime { return }
        // done: arrest
        if t.pose == .pinned, let pg = w.char(t.cb.pinnedBy) { endPin(w, guardChar: pg, victim: t) }
        g.cb.cuffTarget = 0
        g.cb.cuffT = 0
        g.setAct(.none)
        t.cb.lockedBy = 0
        t.cb.cuffed = true
        t.cb.air = false
        t.vel = .zero
        t.flags.remove(.subdued)
        t.flags.remove(.shocked)
        t.flags.remove(.dazed)
        t.cb.daze = 0
        t.setPose(.cuffed)
        t.setAct(.none)
        w.emit(.cuff, a: g.id, b: t.id, pos: t.pos + V3(0, 1, 0))
        bumpStat(w, g, \.arrests)
        if t.flags.contains(.suspect) {
            Shift.addPoints(w, slot: g.slot, Tune.pointsArrest, "pop.arrest", at: t.pos)
        } else {
            complain(w, g, t)
        }
    }

    // MARK: - armbar

    @discardableResult
    static func startArmbar(_ w: World, _ g: Char, target t: Char) -> Bool {
        guard g.pose == .stand, g.cb.cuffTarget == 0, g.cb.armTarget == 0, holds(w, g) == nil else { return false }
        guard t !== g, t.pose == .down || t.pose == .tased, !t.arch.isChild, t.heldBy == 0, !t.cb.cuffed else { return false }
        guard !t.arch.isMonster, t.arch != .mannequin, t.arch != .raccoon, t.partner == 0 else { return false }
        guard t.cb.lockedBy == 0 else { return false }
        guard dist2(g.pos, t.pos) <= 2.2, abs(g.pos.y - t.pos.y) < 2.0 else { return false }
        t.setPose(.pinned)
        t.vel = .zero
        t.cb.air = false
        t.cb.pinnedBy = g.id
        t.cb.lockedBy = g.id
        g.setPose(.pinning)
        g.cb.armTarget = t.id
        g.cb.armT = 0
        g.vel = .zero
        // kneel beside the victim
        var dx = g.pos.x - t.pos.x, dz = g.pos.z - t.pos.z
        var d = (dx * dx + dz * dz).squareRoot()
        if d < 0.3 { let f = fwd(g.yaw); dx = -f.x; dz = -f.z; d = 1 }
        var p = V2(t.pos.x + dx / d * 0.85, t.pos.z + dz / d * 0.85)
        w.mall.pushOut(&p, level: g.level, y: g.pos.y, radius: 0.3)
        g.pos = V3(p.x, t.pos.y, p.y)
        g.yaw = yawOf(V2(t.pos.x - g.pos.x, t.pos.z - g.pos.z))
        g.partner = t.id        // the armbar pair (renderer alignment)
        t.partner = g.id
        w.emit(.armbar, a: g.id, b: t.id, pos: t.pos)
        return true
    }

    /// Ends an armbar. The guard gets up; the victim stays on the floor.
    static func endPin(_ w: World, guardChar g: Char?, victim v: Char?) {
        if let g = g {
            g.cb.armTarget = 0
            g.cb.armT = 0
            if g.pose == .pinning { g.setPose(.getUp) }
            if let v = v, g.partner == v.id { g.partner = 0 }
            else if g.partner != 0, w.char(g.partner)?.pose != .pinned { g.partner = 0 }
        }
        if let v = v {
            if g == nil || v.cb.pinnedBy == g?.id { v.cb.pinnedBy = 0; v.cb.lockedBy = 0 }
            if v.pose == .pinned { v.setPose(.down); v.cb.downTime = 1.0; v.cb.air = false }
            if g == nil || v.partner == g?.id { v.partner = 0 }
        }
    }

    private static func armTick(_ w: World, _ g: Char, dt: Float) {
        guard let t = w.char(g.cb.armTarget), g.pose == .pinning, t.pose == .pinned, t.cb.pinnedBy == g.id else {
            let vic = w.char(g.cb.armTarget)
            endPin(w, guardChar: g.pose == .pinning ? g : nil, victim: vic)
            g.cb.armTarget = 0
            return
        }
        g.cb.armT += dt
        if g.cb.armT < Tune.armbarTime { return }
        w.emit(.tapOut, a: t.id, b: g.id, pos: t.pos)
        endPin(w, guardChar: g, victim: t)
        t.flags.insert(.subdued)
        t.cb.downTime = Tune.subduedExtra
        t.setPose(.down)
        t.poseT = 0
        bumpStat(w, g, \.armbars)
        bumpStat(w, g, \.subs)
        if t.flags.contains(.suspect) {
            Shift.addPoints(w, slot: g.slot, Tune.pointsStyle, "pop.armbar", at: t.pos)
        } else {
            harm(w, g, t)
        }
    }

    /// CANCEL button: stop cuffing / armbarring.
    static func cancelActions(_ w: World, _ c: Char) {
        if c.cb.cuffTarget != 0 { cancelCuff(w, c) }
        if c.pose == .pinning, let t = w.char(c.cb.armTarget) { endPin(w, guardChar: c, victim: t) }
        else if c.partner != 0 && CombatMoves.isTop(c.pose) { _ = CombatMoves.release(w, c) }
    }
}
