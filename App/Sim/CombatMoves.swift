import Foundation
import simd

// MMA-style moves on the host: strikes (range / cone / startup / active / daze / stagger from Core/Moves.swift),
// BLOCK (Char.held .block, parry window), combos (NEXT move = +daze), CLINCH / TAKEDOWN / position changes / GROUND &
// POUND / ARMBAR / CHOKE / CUFF from control, sprint TACKLE into side control (miss = faceplant), NPC blocks, counters,
// sprawls and reversals. PlayerAction.target = the char the client chose: accepted within the move's range +
// Tune.targetSlack (lag), else the host re-picks with Combat.findTarget.
// Grapples: both grapplers leave .stand (their phones follow the snapshot) and the HOST owns both positions; partner
// links point at each other. A knocked-out / choked-out bottom stays .down under the top (cuff from control).
//
// For other areas: npcMove(w, c, m, target:) (AI / incidents / the monster), canStart(w, c, m) (bots + options),
// isTop(pose), breakGrapple(w, c), isFighter(w, c). Bots: Sim/CombatBots.swift.

enum CombatMoves {
    // MARK: - entry points

    /// A client's (or a bot's) .move press.
    static func perform(_ w: World, _ c: Char, _ a: PlayerAction) {
        guard let m = MoveKind(rawValue: UInt8(truncatingIfNeeded: a.arg)) else { return }
        if c.pose == .stand || c.pose == .clinch {
            if a.yaw.isFinite { c.yaw = a.yaw }
            if a.pitch.isFinite { c.pitch = clampf(a.pitch, -Tune.pitchLimit - 0.2, Tune.pitchLimit + 0.2) }
        }
        _ = start(w, c, m, target: w.char(CharID(truncatingIfNeeded: a.target)))
    }

    /// NPCs / scripted host-side moves (brawlers, Santa, the angry guest, the monster's swipe): same rules as a player's press.
    /// Incidents / AI call this (they can't send PlayerActions). Returns false if the move can't start now.
    @discardableResult
    static func npcMove(_ w: World, _ c: Char, _ m: MoveKind, target: Char?) -> Bool {
        if let t = target, c.pose == .stand, t !== c { c.yaw = yawOf(V2(t.pos.x - c.pos.x, t.pos.z - c.pos.z)) }
        return start(w, c, m, target: target)
    }

    /// Could `c` start move `m` right now? (bots and the option fan ask; the host re-validates the press anyway)
    static func canStart(_ w: World, _ c: Char, _ m: MoveKind) -> Bool {
        if c.remove || c.veh != 0 { return false }
        switch m {
        case .jab, .cross, .hook, .uppercut, .body, .slap:
            return c.pose == .stand && c.cb.moveCD <= Tune.strikeBuffer && c.hold == 0
        case .knee: return (c.pose == .stand || c.pose == .clinch) && c.cb.moveCD <= Tune.strikeBuffer
        case .groundPound: return c.pose == .mountTop && c.cb.moveCD <= Tune.strikeBuffer && partnerAwake(w, c)
        case .block: return c.pose == .stand
        case .clinch, .tackle: return c.pose == .stand && c.hold == 0 && (m != .tackle || c.cb.tackleCD <= 0)
        case .takedown: return (c.pose == .stand && c.hold == 0) || c.pose == .clinch
        case .release: return isTop(c.pose) && c.partner != 0
        case .mount, .takeBack:
            return (c.pose == .sideTop || (m == .takeBack && c.pose == .mountTop)) && c.cb.grapNext == .stand && partnerAwake(w, c) && busyFree(c)
        case .armbar: return c.pose == .mountTop && partnerAwake(w, c) && busyFree(c)
        case .choke: return c.pose == .backTop && partnerAwake(w, c) && c.cb.chokeT <= 0 && c.cb.cuffCtl <= 0
        case .cuff:
            if isGroundTop(c.pose), let p = w.char(c.partner) { return c.cb.cuffCtl <= 0 && cuffable(p) }
            return c.pose == .stand
        case .sprawl: return c.pose == .stand
        case .none: return false
        }
    }

    /// Starts move `m` (any state). Returns false if it can't happen now.
    @discardableResult
    static func start(_ w: World, _ c: Char, _ m: MoveKind, target t: Char?) -> Bool {
        if c.remove || c.pose == .gone { return false }
        switch m {
        case .jab, .cross, .hook, .uppercut, .body, .slap:
            return strike(w, c, m, target: t)
        case .knee:
            if c.pose == .clinch { return strike(w, c, .knee, target: w.char(c.partner)) }
            return strike(w, c, .knee, target: t)
        case .groundPound:
            guard c.pose == .mountTop, partnerAwake(w, c) else { return false }
            return strike(w, c, .groundPound, target: w.char(c.partner))
        case .block:
            guard c.pose == .stand else { return false }
            c.cb.npcBlockT = max(c.cb.npcBlockT, 0.6)      // a tap of BLOCK (holding uses Char.held)
            return true
        case .clinch:
            return clinch(w, c, t)
        case .takedown:
            if c.pose == .clinch, let p = w.char(c.partner), p.pose == .clinched {
                beginTakedown(w, c, p)
                combo(c, .takedown)
                return true
            }
            return shoot(w, c, t)
        case .release:
            return release(w, c)
        case .mount:
            return transition(w, c, to: .mountTop)
        case .takeBack:
            return transition(w, c, to: .backTop)
        case .armbar:
            if c.pose == .mountTop { return armbarFromMount(w, c) }
            guard c.pose == .stand else { return false }
            if let x = t ?? nearestDowned(w, c, range: 1.8) { return Combat.startArmbar(w, c, target: x) }
            return false
        case .choke:
            return choke(w, c)
        case .cuff:
            if isGroundTop(c.pose) { return cuffControl(w, c) }
            guard c.pose == .stand else { return false }
            if let x = t ?? nearestDowned(w, c, range: 2.0) { return Combat.startCuff(w, c, target: x) }
            return false
        case .tackle:
            return sprintTackle(w, c, t)
        case .sprawl:
            guard c.pose == .stand else { return false }
            c.setAct(.sprawl)
            return true
        case .none:
            return false
        }
    }

    // MARK: - helpers

    static func isTop(_ p: Pose) -> Bool { p == .clinch || p == .takedown || p == .sideTop || p == .mountTop || p == .backTop }
    static func isGroundTop(_ p: Pose) -> Bool { p == .sideTop || p == .mountTop || p == .backTop }
    static func bottomOf(_ top: Pose) -> Pose {
        switch top {
        case .clinch: return .clinched
        case .takedown: return .takenDown
        case .sideTop: return .sideBottom
        case .mountTop: return .mountBottom
        case .backTop: return .backBottom
        default: return .down
        }
    }

    /// NPC who fights back (blocks, counters, sprawls, reversals): brawlers, Santa, and suspects of a fight.
    static func isFighter(_ w: World, _ c: Char) -> Bool {
        if c.isGuard { return false }
        switch c.arch {
        case .brawler, .santa: return true
        default: break
        }
        if c.flags.contains(.suspect), c.inc != 0, let i = w.incident(c.inc) {
            return i.kind == .fight || i.kind == .santaBrawl || i.kind == .dispute
        }
        return false
    }

    /// Bot guards (and -autopilot): CombatBots drives their grapples.
    static func isBotGuard(_ w: World, _ c: Char) -> Bool { c.isGuard && !w.isHuman(slot: c.slot) }

    /// The phone owns this body's position (human guard on its feet / driving): pushes must be a pose change.
    static func clientOwned(_ w: World, _ c: Char) -> Bool {
        c.isGuard && w.isHuman(slot: c.slot) && (c.pose == .stand || c.pose == .ride)
    }

    /// Can be grappled / tackled into side control (people only; never kids, the monster or a mannequin).
    static func grapplable(_ v: Char) -> Bool {
        !(v.arch.isChild || v.arch.isMonster || v.arch == .mannequin || v.arch == .raccoon)
    }

    static func cuffable(_ v: Char) -> Bool { v.arch.isCuffable && !v.arch.isChild && !v.cb.cuffed }

    private static func partnerAwake(_ w: World, _ c: Char) -> Bool {
        guard let p = w.char(c.partner), p.partner == c.id else { return false }
        return p.pose.isGrappleBottom
    }

    private static func busyFree(_ c: Char) -> Bool { c.cb.chokeT <= 0 && c.cb.cuffCtl <= 0 && c.cb.move == .none }

    /// Stop a strike in progress (knockdowns, tases, staggers).
    static func cancelMove(_ c: Char) {
        c.cb.move = .none
        c.cb.moveHit = false
        c.cb.queued = .none
    }

    private static func combo(_ c: Char, _ m: MoveKind) {
        c.cb.comboMove = m
        c.cb.comboT = 0
    }

    static func isBlocking(_ c: Char) -> Bool {
        guard c.pose == .stand, c.cb.move == .none else { return false }
        return c.held.contains(.block) || c.cb.npcBlockT > 0
    }

    private static func nearestDowned(_ w: World, _ g: Char, range: Float) -> Char? {
        var best: Char? = nil
        var bestD = range
        for t in w.chars where t !== g && !t.remove && (t.pose == .down || t.pose == .tased || t.pose == .pinned) && t.partner == 0 {
            let d = dist2(g.pos, t.pos)
            if d < bestD && abs(g.pos.y - t.pos.y) < 2.0 { bestD = d; best = t }
        }
        return best
    }

    /// Strike acts last MoveInfo.total; other one-shot acts have fixed lengths. nil = not a timed act.
    static func actDuration(_ a: Act) -> Float? {
        switch a {
        case .jab: return Moves.info(.jab).total
        case .cross: return Moves.info(.cross).total
        case .hook: return Moves.info(.hook).total
        case .uppercut: return Moves.info(.uppercut).total
        case .bodyShot: return Moves.info(.body).total
        case .knee: return Moves.info(.knee).total
        case .groundPound: return Moves.info(.groundPound).total
        case .slap: return Moves.info(.slap).total
        case .sprawl: return 0.9
        case .draw, .holster: return 0.45
        case .shoot: return 0.3
        case .fumble: return 0.95
        case .driveStun: return 0.5
        case .throwing: return 0.5
        default: return nil
        }
    }

    /// What a character goes back to after a one-shot act (brawlers keep their fight stance).
    static func idleAct(_ w: World, _ c: Char) -> Act {
        if c.pose == .stand && isBlocking(c) { return .block }
        if !c.isGuard && c.pose == .stand && (c.arch == .brawler || c.arch == .santa) && c.flags.contains(.suspect) { return .brawl }
        return .none
    }

    // MARK: - per tick (Combat.tick calls this for every character)

    static func tickChar(_ w: World, _ c: Char, dt: Float) {
        if c.isGuard && isBotGuard(w, c) { CombatBots.tickTimers(w, c, dt: dt) }
        let cb = c.cb
        if cb.comboT < 99 { c.cb.comboT = cb.comboT + dt }
        if cb.moveCD > 0 { c.cb.moveCD = max(0, cb.moveCD - dt) }
        if cb.npcBlockT > 0 { c.cb.npcBlockT = max(0, cb.npcBlockT - dt) }
        // BLOCK: the raise edge starts the parry window; the act shows the guard up
        let blk = isBlocking(c)
        if blk && !cb.blockWas { c.cb.blockAt = w.time }
        c.cb.blockWas = blk
        if c.pose == .stand {
            if blk {
                if c.act == .none || c.act == .brawl || c.act == .yell { c.setAct(.block) }
            } else if c.act == .block {
                c.setAct(idleAct(w, c))
            }
        }
        // strike in progress
        if c.cb.move != .none {
            let m = c.cb.move
            let okPose: Bool
            switch m {
            case .knee: okPose = c.pose == .stand || c.pose == .clinch
            case .groundPound: okPose = c.pose == .mountTop
            default: okPose = c.pose == .stand
            }
            if !okPose {
                cancelMove(c)
            } else {
                c.cb.moveT += dt
                if !c.cb.moveHit && c.cb.moveT >= Moves.info(m).startup { resolve(w, c) }
            }
        } else if c.cb.queued != .none && c.cb.moveCD <= 0 {
            let q = c.cb.queued
            c.cb.queued = .none
            _ = start(w, c, q, target: w.char(c.cb.queuedTarget))
        }
        // NPC counter-punch after a block
        if c.cb.counterT > 0 {
            c.cb.counterT -= dt
            if c.cb.counterT <= 0, c.pose == .stand, let t = w.char(c.cb.counterTarget), dist2(t.pos, c.pos) < 2.2 {
                _ = npcMove(w, c, hashf(c.seed, UInt32(truncatingIfNeeded: w.tick)) < 0.5 ? .cross : .hook, target: t)
            }
        }
    }

    // MARK: - strikes

    private static func strike(_ w: World, _ c: Char, _ m: MoveKind, target t: Char?) -> Bool {
        let ok: Bool
        switch m {
        case .knee: ok = c.pose == .stand || c.pose == .clinch
        case .groundPound: ok = c.pose == .mountTop
        default: ok = c.pose == .stand
        }
        guard ok, c.veh == 0, Combat.holds(w, c) == nil, c.cb.cuffTarget == 0 else { return false }
        if c.cb.move != .none || c.cb.moveCD > 0 {
            // mashing: queue it if the recovery is nearly over
            if c.cb.moveCD <= Tune.strikeBuffer {
                c.cb.queued = m
                c.cb.queuedTarget = t?.id ?? 0
                return true
            }
            return false
        }
        let inf = Moves.info(m)
        c.cb.moveNext = c.cb.comboT < Tune.comboWindow && Moves.next(after: c.cb.comboMove) == m
        c.cb.move = m
        c.cb.moveT = 0
        c.cb.moveHit = false
        c.cb.moveTarget = t?.id ?? 0
        c.cb.moveCD = inf.total
        combo(c, m)
        c.act = inf.act
        c.actT = 0
        if inf.startup <= 0 { resolve(w, c) }
        return true
    }

    private static func strikeable(_ v: Char) -> Bool {
        Combat.punchable(v) || v.pose == .clinch || v.pose == .clinched
    }

    /// The character the strike lands on: the client's pick (within range + lag slack, roughly in front), else the
    /// best one in the move's cone.
    private static func pick(_ w: World, _ a: Char, _ inf: MoveInfo) -> Char? {
        let human = a.isGuard && w.isHuman(slot: a.slot)
        if let t = w.char(a.cb.moveTarget), t !== a, !t.remove, t.pose != .gone, strikeable(t), abs(t.pos.y - a.pos.y) < 2 {
            let d = dist2(a.pos, t.pos)
            let slack: Float = human ? Tune.targetSlack : 0.3
            if d <= inf.range + slack {
                let rel = abs(wrapAngle(yawOf(V2(t.pos.x - a.pos.x, t.pos.z - a.pos.z)) - a.yaw))
                if d < 0.7 || rel <= inf.cone + (human ? 0.6 : 0.35) {
                    let tp = t.pos + V3(0, 1.0 * Combat.bodyScale(t), 0)
                    if Combat.lineHit(w, from: a.eye, to: tp) == nil { return t }
                }
            }
        }
        return Combat.findTarget(w, from: a, eye: a.eye, yaw: a.yaw, range: inf.range, cone: inf.cone, ok: { strikeable($0) })
    }

    private static func resolve(_ w: World, _ a: Char) {
        let m = a.cb.move
        let inf = Moves.info(m)
        let next = a.cb.moveNext
        a.cb.moveHit = true
        a.cb.move = .none
        if m == .groundPound { groundPound(w, a, next: next); return }
        var target: Char? = nil
        if m == .knee && a.pose == .clinch { target = w.char(a.partner) } else { target = pick(w, a, inf) }
        guard let v = target else {
            let whiff = a.eye + lookDir(yaw: a.yaw, pitch: a.pitch) * max(1, inf.range)
            w.emit(.strike, a: a.id, b: 0, pos: whiff, value: Int32(m.rawValue))
            return
        }
        if !(a.isGuard && w.isHuman(slot: a.slot)) { a.yaw = yawOf(V2(v.pos.x - a.pos.x, v.pos.z - a.pos.z)) }
        applyHit(w, a, v, m, inf, next: next)
    }

    private static func emitStrike(_ w: World, _ a: Char, _ v: Char, _ m: MoveKind, _ r: StrikeResult, _ p: V3) {
        w.emit(.strike, a: a.id, b: v.id, pos: p, value: Int32(m.rawValue) | (Int32(r.rawValue) << 8))
    }

    /// Knockback that respects who owns the body: host-owned bodies get the velocity; a human guard on its feet is
    /// only knocked back through a pose change (a short stagger, then the host moves it), never a lost velocity nudge.
    static func shove(_ w: World, _ v: Char, _ vel: V3, allowStagger: Bool = true) {
        if clientOwned(w, v) {
            guard allowStagger, v.pose == .stand, simd_length(V2(vel.x, vel.z)) >= Tune.humanShoveMin else { return }
            Combat.stagger(w, v, by: nil, time: Tune.flinchTime, act: .hitHead)
            v.vel += vel
            return
        }
        switch v.pose {
        case .stand, .stagger, .cuffed, .down: v.vel += vel
        default: break
        }
    }

    private static func applyHit(_ w: World, _ a: Char, _ v: Char, _ m: MoveKind, _ inf: MoveInfo, next: Bool) {
        var dir = V3(v.pos.x - a.pos.x, 0, v.pos.z - a.pos.z)
        let dl = simd_length(dir)
        dir = dl > 0.05 ? dir / dl : fwd(a.yaw)
        let s = Combat.bodyScale(v)
        let hitPos = v.pos + V3(0, (m == .body || m == .knee ? 1.12 : 1.55) * s, 0)
        // kids: a gentle boop. The monster: you punched a 2.6 m monster. Nothing happens to it.
        if v.arch.isChild {
            if !clientOwned(w, v) { v.vel += dir * 0.8 }
            emitStrike(w, a, v, m, .blocked, hitPos)
            return
        }
        if v.arch.isMonster {
            emitStrike(w, a, v, m, .blocked, hitPos)
            if a.isGuard { shove(w, a, dir * -2.2) }
            return
        }
        if v.pose == .tased {
            emitStrike(w, a, v, m, .hit, hitPos)
            return
        }
        // block / parry (from the front only)
        let facing = abs(wrapAngle(yawOf(V2(a.pos.x - v.pos.x, a.pos.z - v.pos.z)) - v.yaw)) <= Tune.blockArc
        var blocked = inf.blockable && facing && isBlocking(v)
        var parried = blocked && w.time - v.cb.blockAt < Double(Tune.parryWindow)
        if !blocked && inf.blockable && facing && v.pose == .stand && v.cb.move == .none && isFighter(w, v)
            && (a.isGuard || isFighter(w, a)) && w.rng.chance(a.isGuard ? Tune.npcBlockChance : Tune.npcBlockChance * 0.5) {
            // NPC brawlers keep their hands up (sometimes a parry: the guard eats the stagger)
            blocked = true
            v.cb.npcBlockT = Tune.npcBlockTime
            v.cb.blockWas = true
            v.setAct(.block)
            parried = w.rng.chance(Tune.npcParryChance)
        }
        if parried {
            emitStrike(w, a, v, m, .parried, hitPos)
            if v.isGuard { w.popup("pop.parry", at: v.pos, style: 3) }
            Combat.stagger(w, a, by: v, time: Tune.staggerTime + 0.15, act: .hitBig)
            npcCounter(w, v, a)
            return
        }
        if blocked {
            v.cb.dazeChip += Float(inf.daze) * Tune.blockDazeMul
            if v.cb.dazeChip >= 1 {
                v.cb.dazeChip -= 1
                if v.cb.daze < Tune.koDazeAt - 1 { v.cb.daze += 1 }     // a guard up never gets you knocked out
                v.cb.dazeT = Tune.dazeWindow
            }
            shove(w, v, dir * inf.push * 0.5, allowStagger: false)
            emitStrike(w, a, v, m, .blocked, hitPos)
            if !v.isGuard && a.isGuard && hashf(v.seed, w.tick) < 0.12 { w.bark(v, "bark.cbBlocked") }
            Combat.harm(w, a, v)
            npcCounter(w, v, a)
            return
        }
        // clean hit
        v.cb.daze += inf.daze + (next ? Tune.comboDazeBonus : 0)
        v.cb.dazeT = Tune.dazeWindow
        if a.isGuard { Combat.bumpStat(w, a, \.strikes) }
        let runningThief = (v.arch == .thief || v.arch == .pickpocket) && (v.speed > 3.0 || v.flags.contains(.fleeing))
        if v.pose == .held || v.pose == .ride || v.pose == .clinch || v.pose == .clinched || v.pose == .sit || v.pose == .swim {
            if v.cb.daze >= Tune.koDazeAt {
                knockout(w, a, v, m, inf, dir, hitPos)
            } else {
                emitStrike(w, a, v, m, .hit, hitPos)
            }
            Combat.harm(w, a, v)
            return
        }
        if (runningThief && m != .jab) || v.cb.daze >= Tune.koDazeAt || (runningThief && v.cb.daze >= 2) {
            knockout(w, a, v, m, inf, dir, hitPos)
        } else if inf.stagger {
            let act: Act = m == .body ? .hitBody : (m == .uppercut || m == .hook || m == .knee ? .hitBig : .hitHead)
            emitStrike(w, a, v, m, .hit, hitPos)
            Combat.stagger(w, v, by: a, time: Tune.staggerTime + (act == .hitBig ? 0.12 : 0), act: act)
            if m == .slap {
                v.act = .spin
                v.yaw = wrapAngle(v.yaw + 1.6)
            }
            shove(w, v, dir * inf.push)
        } else {
            // jab: a flinch, no stagger (tiny push on host-owned bodies only)
            emitStrike(w, a, v, m, .hit, hitPos)
            shove(w, v, dir * inf.push, allowStagger: false)
        }
        Combat.harm(w, a, v)
    }

    private static func knockout(_ w: World, _ a: Char, _ v: Char, _ m: MoveKind, _ inf: MoveInfo, _ dir: V3, _ hitPos: V3) {
        v.cb.daze = 0
        v.cb.dazeChip = 0
        emitStrike(w, a, v, m, .knockout, hitPos)
        Combat.knockCore(w, v, by: a, impulse: dir * (inf.push * 1.4 + 2.6) + V3(0, 2.6, 0), time: Tune.koDownTime, stat: true)
        Combat.harm(w, a, v)
        if a.isGuard {
            Combat.bumpStat(w, a, \.kos)
            w.popup("pop.knockout", at: v.pos, style: 2)
        }
    }

    private static func npcCounter(_ w: World, _ v: Char, _ a: Char) {
        guard !v.isGuard, isFighter(w, v), v.pose == .stand, v.cb.counterT <= 0 else { return }
        if w.rng.chance(Tune.npcCounterChance) {
            v.cb.counterT = 0.28
            v.cb.counterTarget = a.id
        }
    }

    /// NPC punches (Combat.punch for non-guards): jab -> cross -> hook combos, now and then a hook or a body shot.
    static func npcPunch(_ w: World, _ a: Char, slap: Bool) {
        if slap { _ = start(w, a, .slap, target: nil); return }
        var m: MoveKind = .jab
        let r = hashf(a.seed, UInt32(truncatingIfNeeded: w.tick) &* 7)
        if a.cb.comboT < 1.3, let n = Moves.next(after: a.cb.comboMove), n == .cross || n == .hook || n == .uppercut || n == .body {
            m = n
        } else if r < 0.2 {
            m = .hook
        } else if r < 0.3 {
            m = .body
        }
        _ = start(w, a, m, target: nil)
    }

    // MARK: - ground & pound

    private static func groundPound(_ w: World, _ a: Char, next: Bool) {
        guard a.pose == .mountTop, let v = w.char(a.partner), v.partner == a.id, v.pose == .mountBottom else { return }
        v.cb.daze += 1 + (next ? Tune.comboDazeBonus : 0)
        v.cb.dazeT = Tune.dazeWindow
        let p = v.pos + V3(0, 0.3, 0)
        w.emit(.groundPound, a: a.id, b: v.id, pos: p)
        if a.isGuard { Combat.bumpStat(w, a, \.strikes) }
        Combat.harm(w, a, v)
        if v.cb.daze >= Tune.koDazeAt {
            v.cb.daze = 0
            w.emit(.strike, a: a.id, b: v.id, pos: p, value: Int32(MoveKind.groundPound.rawValue) | (Int32(StrikeResult.knockout.rawValue) << 8))
            // KO = subdued (a guard KO'd from the bottom just stays down a while)
            koInPlace(w, v, by: a, time: v.isGuard ? Tune.koDownTime : Tune.gnpKoTime, subdue: !v.isGuard, act: .none, knockEvent: true)
            a.cb.grapT = 0
            if a.isGuard {
                Combat.bumpStat(w, a, \.kos)
                w.popup("pop.knockout", at: v.pos, style: 2)
            }
        }
    }

    /// Out cold under the top (KO / choke-out): .down in place, locked by the top (who can cuff from control).
    private static func koInPlace(_ w: World, _ v: Char, by top: Char, time: Float, subdue: Bool, act: Act, knockEvent: Bool) {
        v.setPose(.down)
        v.setAct(act)
        v.cb.downTime = time
        v.cb.air = false
        v.cb.airMaxY = v.pos.y
        v.vel = .zero
        v.speed = 0
        v.grounded = true
        v.cb.lockedBy = top.id
        v.cb.wiggle = 0
        v.cb.dazeChip = 0
        if subdue { v.flags.insert(.subdued) }
        if knockEvent { w.emit(.knockdown, a: v.id, b: top.id, pos: v.pos, vec: V3(0, 0.6, 0)) }
        if v.isGuard { Combat.bumpStat(w, v, \.knockedDown) }
    }

    // MARK: - grapple pairs

    /// Links `top` and `bot` in a grapple (both leave .stand; the host owns both positions from now on).
    private static func pair(_ w: World, _ top: Char, _ bot: Char, _ tp: Pose, _ bp: Pose) {
        for c in [top, bot] {
            Combat.releaseGrips(w, c)
            if c.cb.cuffTarget != 0 { Combat.cancelCuff(w, c) }
            cancelMove(c)
            c.vel = .zero
            c.wish = .zero
            c.speed = 0
            c.esc = -1
            c.cb.grapT = 0
            c.cb.grapNext = .stand
            c.cb.grapNextT = 0
            c.cb.chokeT = 0
            c.cb.cuffCtl = 0
            c.cb.wiggle = 0
            c.cb.escT = 0
            c.cb.counterT = 0
            c.cb.npcBlockT = 0
            c.cb.staggerFor = 0
            c.setAct(.none)
        }
        top.partner = bot.id
        bot.partner = top.id
        top.setPose(tp)
        bot.setPose(bp)
        bot.cb.heldT = 0
        bot.cb.escAt = escapeTime(w, bot, clinch: tp == .clinch)
    }

    private static func escapeTime(_ w: World, _ c: Char, clinch: Bool) -> Float {
        let base = clinch ? Tune.npcClinchEscape : Tune.npcEscapeGrapple
        return base * (0.8 + 0.45 * hashf(c.seed, UInt32(truncatingIfNeeded: w.tick) &+ 11)) * (c.isGuard ? 1.5 : 1)
    }

    /// Ends `c`'s grapple: clears both partner links and frees the other side (a top / bottom stands back up).
    static func breakGrapple(_ w: World, _ c: Char) {
        let pid = c.partner
        c.partner = 0
        c.cb.chokeT = 0
        c.cb.cuffCtl = 0
        c.cb.grapNext = .stand
        if c.pose == .down && c.cb.lockedBy == pid { c.cb.lockedBy = 0 }    // out cold under a top who is gone
        if let p = w.char(pid), p.partner == c.id {
            p.partner = 0
            free(w, p)
        }
    }

    /// The other side of a broken grapple gets back to its feet (a KO'd / asleep one stays down).
    private static func free(_ w: World, _ p: Char) {
        p.cb.chokeT = 0
        p.cb.cuffCtl = 0
        p.cb.grapNext = .stand
        if p.act == .choke || p.act == .choked || p.act == .cuff || p.act == .wiggle { p.setAct(.none) }
        switch p.pose {
        case .clinch: p.setPose(.stand)
        case .clinched: p.setPose(.stagger); p.cb.staggerFor = 0.35
        case .takedown, .takenDown, .sideTop, .sideBottom, .mountTop, .mountBottom, .backTop, .backBottom: p.setPose(.getUp)
        case .pinning:
            Combat.endPin(w, guardChar: p, victim: nil)
        case .pinned:
            Combat.endPin(w, guardChar: nil, victim: p)
        case .down:
            p.cb.lockedBy = 0
        default: break
        }
    }

    /// Grapple state machine, once per tick for each grappler (Combat.tick).
    static func grappleTick(_ w: World, _ c: Char, dt: Float) {
        guard c.partner != 0 else {
            // orphaned grapple pose (partner gone): stand back up
            if c.pose.isGrapple { free(w, c) }
            return
        }
        guard let p = w.char(c.partner), p.partner == c.id, !p.remove, p.pose != .gone, validPair(c.pose, p.pose) else {
            breakGrapple(w, c)
            if c.pose.isGrapple { free(w, c) }
            return
        }
        c.cb.grapT += dt
        c.vel = .zero
        switch c.pose {
        case .takedown: takedownTick(w, c, p, dt: dt)
        case .clinch, .sideTop, .mountTop, .backTop: topTick(w, c, p, dt: dt)
        case .clinched, .takenDown, .sideBottom, .mountBottom, .backBottom: bottomTick(w, c, p, dt: dt)
        default: break
        }
    }

    private static func validPair(_ a: Pose, _ b: Pose) -> Bool {
        switch a {
        case .clinch: return b == .clinched
        case .clinched: return b == .clinch
        case .takedown: return b == .takenDown
        case .takenDown: return b == .takedown
        case .sideTop: return b == .sideBottom || b == .down
        case .mountTop: return b == .mountBottom || b == .down
        case .backTop: return b == .backBottom || b == .down
        case .sideBottom: return b == .sideTop
        case .mountBottom: return b == .mountTop
        case .backBottom: return b == .backTop
        case .down: return b == .sideTop || b == .mountTop || b == .backTop
        case .pinning: return b == .pinned
        case .pinned: return b == .pinning
        default: return false
        }
    }

    /// Puts the top where it belongs relative to the bottom (side: beside, mount / back: on top).
    private static func place(_ w: World, top: Char, bot: Char) {
        top.level = bot.level
        switch top.pose {
        case .sideTop:
            let r = right2(bot.yaw)
            var p = V2(bot.pos.x + r.x * 0.45, bot.pos.z + r.y * 0.45)
            w.mall.pushOut(&p, level: bot.level, y: bot.pos.y, radius: 0.25)
            top.pos = w.mall.hasFloor(bot.level, p) ? V3(p.x, bot.pos.y, p.y) : bot.pos
            top.yaw = wrapAngle(bot.yaw + .pi / 2)
        case .mountTop, .backTop, .pinning:
            top.pos = bot.pos
            top.yaw = bot.yaw
        default: break
        }
        top.vel = .zero
        bot.vel = .zero
    }

    // MARK: clinch

    private static func standTarget(_ w: World, _ a: Char, _ t: Char?, range: Float, cone: Float) -> Char? {
        let human = a.isGuard && w.isHuman(slot: a.slot)
        if let v = t, v !== a, !v.remove, v.pose == .stand || v.pose == .stagger, abs(v.pos.y - a.pos.y) < 1.5,
           dist2(a.pos, v.pos) <= range + (human ? Tune.targetSlack : 0.3) {
            return v
        }
        return Combat.findTarget(w, from: a, eye: a.eye, yaw: a.yaw, range: range, cone: cone, ok: { ($0.pose == .stand || $0.pose == .stagger) && !$0.arch.isChild })
    }

    /// Bounced off the monster / a mannequin: the attacker goes flying (comedy). Event .takedown value 0.
    private static func bounce(_ w: World, _ a: Char, _ v: Char) {
        let f = fwd(a.yaw)
        w.emit(.takedown, a: a.id, b: v.id, pos: a.pos + V3(0, 1, 0), value: 0)
        Combat.knockCore(w, a, by: v, impulse: V3(-f.x * 4.5, 3.0, -f.z * 4.5), time: 1.4, stat: true)
        if a.isGuard { w.popup("pop.bounced", at: a.pos, style: 3) }
    }

    private static func canPair(_ v: Char) -> Bool {
        (v.pose == .stand || v.pose == .stagger) && v.veh == 0 && v.heldBy == 0 && v.partner == 0 && !v.cb.cuffed && v.esc < 0
    }

    private static func clinch(_ w: World, _ a: Char, _ t: Char?) -> Bool {
        guard a.pose == .stand, a.veh == 0, a.esc < 0, Combat.holds(w, a) == nil, a.cb.cuffTarget == 0 else { return false }
        guard let v = standTarget(w, a, t, range: Tune.clinchRange, cone: 0.8) else { return false }
        if v.arch.isChild { return false }
        if v.arch.isMonster || v.arch == .mannequin { bounce(w, a, v); return true }
        guard grapplable(v), canPair(v) else { return false }
        pair(w, a, v, .clinch, .clinched)
        let f = fwd(a.yaw)
        var p = V2(a.pos.x + f.x * 0.55, a.pos.z + f.z * 0.55)
        w.mall.pushOut(&p, level: a.level, y: a.pos.y, radius: 0.25)
        if w.mall.hasFloor(a.level, p) { v.pos = V3(p.x, a.pos.y, p.y) }
        v.level = a.level
        v.yaw = wrapAngle(a.yaw + .pi)
        combo(a, .clinch)
        w.emit(.clinch, a: a.id, b: v.id, pos: (a.pos + v.pos) * 0.5 + V3(0, 1.2, 0))
        return true
    }

    /// THROW from the clinch (over a railing too).
    static func clinchThrow(_ w: World, _ c: Char) {
        guard c.pose == .clinch, let v = w.char(c.partner), v.pose == .clinched, v.partner == c.id else { return }
        c.partner = 0
        v.partner = 0
        c.setPose(.stand)
        let f = fwd(c.yaw)
        let up = Tune.throwUp + max(0, c.pitch) * 5
        let tv = V3(f.x * Tune.throwSpeed, up, f.z * Tune.throwSpeed)
        var sp = V2(c.pos.x + f.x * 0.6, c.pos.z + f.z * 0.6)
        w.mall.pushOut(&sp, level: c.level, y: c.pos.y + 0.8, height: 0.4, radius: 0.3)
        v.pos = V3(sp.x, c.pos.y + 1.0, sp.y)
        v.level = c.level
        v.cb.thrownFromLevel = c.level
        v.cb.thrownSuspect = v.flags.contains(.suspect)
        c.setAct(.throwing)
        w.emit(.yeet, a: c.id, b: v.id, pos: v.pos, vec: tv)
        Combat.knockCore(w, v, by: c, impulse: tv, time: Tune.thrownKnockTime, stat: true)
        v.cb.thrownBy = c.id
        Combat.bumpStat(w, c, \.yeets)
        Combat.harm(w, c, v)
    }

    /// SUPLEX from the clinch (both of you hit the floor).
    static func clinchSuplex(_ w: World, _ c: Char) {
        guard c.pose == .clinch, let v = w.char(c.partner), v.pose == .clinched, v.partner == c.id else { return }
        c.partner = 0
        v.partner = 0
        c.setPose(.stand)
        let f = fwd(c.yaw)
        v.pos = c.pos + f * 0.1 + V3(0, 1.9, 0)
        w.emit(.suplex, a: c.id, b: v.id, pos: c.pos)
        Combat.knockCore(w, v, by: c, impulse: V3(-f.x * 3.8, 4.4, -f.z * 3.8), time: Tune.suplexDown, stat: true)
        Combat.bumpStat(w, c, \.suplexes)
        if v.flags.contains(.suspect) { Shift.addPoints(w, slot: c.slot, Tune.pointsStyle, "pop.suplex", at: v.pos) }
        Combat.harm(w, c, v)
        Combat.knockCore(w, c, by: nil, impulse: V3(-f.x * 1.8, 2.0, -f.z * 1.8), time: 1.2, stat: false)
    }

    // MARK: takedown

    /// Double-leg shot from range (NPC fighters may sprawl: the attacker is stuffed and eats the floor).
    private static func shoot(_ w: World, _ a: Char, _ t: Char?) -> Bool {
        guard a.pose == .stand, a.veh == 0, a.esc < 0, Combat.holds(w, a) == nil, a.cb.cuffTarget == 0 else { return false }
        guard let v = standTarget(w, a, t, range: Moves.info(.takedown).range, cone: 0.7) else { return false }
        if v.arch.isChild { return false }
        if v.arch.isMonster || v.arch == .mannequin { bounce(w, a, v); return true }
        guard grapplable(v), canPair(v) else { return false }
        if isFighter(w, v) && v.pose == .stand && w.rng.chance(Tune.sprawlChance) {
            v.setAct(.sprawl)
            v.yaw = yawOf(V2(a.pos.x - v.pos.x, a.pos.z - v.pos.z))
            w.emit(.takedown, a: a.id, b: v.id, pos: v.pos + V3(0, 0.6, 0), value: 0)
            if hashf(v.seed, w.tick) < 0.6 { w.bark(v, "bark.cbSprawl") }
            let f = fwd(a.yaw)
            Combat.knockCore(w, a, by: v, impulse: V3(f.x * 1.2, 1.0, f.z * 1.2), time: Tune.sprawlDown, stat: false)
            v.cb.counterT = 0.9
            v.cb.counterTarget = a.id
            return true
        }
        beginTakedown(w, a, v)
        combo(a, .takedown)
        return true
    }

    private static func beginTakedown(_ w: World, _ a: Char, _ v: Char) {
        pair(w, a, v, .takedown, .takenDown)
        v.yaw = wrapAngle(a.yaw + .pi)
        let f = fwd(a.yaw)
        var p = V2(a.pos.x + f.x * 0.6, a.pos.z + f.z * 0.6)
        w.mall.pushOut(&p, level: a.level, y: a.pos.y, radius: 0.25)
        if w.mall.hasFloor(a.level, p) { v.pos = V3(p.x, a.pos.y, p.y) }
        v.level = a.level
        w.emit(.takedown, a: a.id, b: v.id, pos: v.pos + V3(0, 0.8, 0), value: 1)
        Combat.harm(w, a, v)
    }

    private static func takedownTick(_ w: World, _ a: Char, _ v: Char, dt: Float) {
        // drive through: both slide forward ~0.9 m
        let f = fwd2(a.yaw)
        let step = 0.9 * dt / Tune.takedownTime
        var p = V2(v.pos.x + f.x * step, v.pos.z + f.y * step)
        w.mall.pushOut(&p, level: v.level, y: v.pos.y, radius: 0.25)
        if w.mall.hasFloor(v.level, p) { v.pos.x = p.x; v.pos.z = p.y }
        a.pos = V3(v.pos.x - f.x * 0.55, v.pos.y, v.pos.z - f.y * 0.55)
        if a.cb.grapT >= Tune.takedownTime { land(w, a, v) }
    }

    /// Lands in side control (takedown done / tackle hit).
    private static func land(_ w: World, _ a: Char, _ v: Char) {
        a.setPose(.sideTop)
        v.setPose(.sideBottom)
        a.cb.grapT = 0
        v.cb.grapT = 0
        place(w, top: a, bot: v)
        w.emit(.position, a: a.id, b: v.id, pos: v.pos, value: Int32(Pose.sideTop.rawValue))
        Combat.bumpStat(w, a, \.takedowns)
        combo(a, .takedown)
        if a.isGuard && v.flags.contains(.suspect) { w.popup("pop.takedown", at: v.pos, style: 0) }
    }

    // MARK: ground positions

    private static func transition(_ w: World, _ c: Char, to next: Pose) -> Bool {
        guard c.pose == .sideTop || (next == .backTop && c.pose == .mountTop), c.cb.grapNext == .stand, busyFree(c),
              let p = w.char(c.partner), p.partner == c.id, p.pose.isGrappleBottom else { return false }
        c.cb.grapNext = next
        c.cb.grapNextT = 0
        combo(c, next == .mountTop ? .mount : .takeBack)
        return true
    }

    private static func armbarFromMount(_ w: World, _ c: Char) -> Bool {
        guard c.pose == .mountTop, busyFree(c), c.cb.grapNext == .stand, let p = w.char(c.partner), p.partner == c.id,
              p.pose == .mountBottom else { return false }
        c.setPose(.pinning)
        p.setPose(.pinned)
        p.vel = .zero
        p.cb.air = false
        p.cb.pinnedBy = c.id
        p.cb.lockedBy = c.id
        c.cb.armTarget = p.id
        c.cb.armT = 0
        place(w, top: c, bot: p)
        combo(c, .armbar)
        w.emit(.armbar, a: c.id, b: p.id, pos: p.pos)
        return true
    }

    private static func choke(_ w: World, _ c: Char) -> Bool {
        guard c.pose == .backTop, c.cb.chokeT <= 0, c.cb.cuffCtl <= 0, c.cb.grapNext == .stand,
              let p = w.char(c.partner), p.partner == c.id, p.pose == .backBottom else { return false }
        c.cb.chokeT = 0.0001
        c.setAct(.choke)
        p.setAct(.choked)
        combo(c, .choke)
        w.emit(.choke, a: c.id, b: p.id, pos: p.pos + V3(0, 0.6, 0))
        return true
    }

    private static func cuffControl(_ w: World, _ c: Char) -> Bool {
        guard isGroundTop(c.pose), c.cb.cuffCtl <= 0, c.cb.grapNext == .stand, let p = w.char(c.partner), p.partner == c.id,
              cuffable(p) else { return false }
        if c.cb.chokeT > 0 { c.cb.chokeT = 0; if p.act == .choked { p.setAct(.none) } }
        c.cb.cuffCtl = 0.0001
        c.setAct(.cuff)
        combo(c, .cuff)
        w.emit(.cuffStart, a: c.id, b: p.id, pos: p.pos)
        return true
    }

    /// RELEASE (or CANCEL) from the top: everybody gets up (a KO'd bottom stays down).
    @discardableResult
    static func release(_ w: World, _ c: Char) -> Bool {
        guard isTop(c.pose) || c.pose == .pinning, c.partner != 0 else { return false }
        let pid = c.partner
        if c.pose == .pinning {
            Combat.endPin(w, guardChar: c, victim: w.char(c.cb.armTarget))
            return true
        }
        breakGrapple(w, c)
        free(w, c)
        if let p = w.char(pid) { w.emit(.drop, a: c.id, b: p.id, pos: p.pos) }
        return true
    }

    private static func topTick(_ w: World, _ c: Char, _ p: Char, dt: Float) {
        // position change in progress
        if c.cb.grapNext != .stand {
            c.cb.grapNextT += dt
            if !p.pose.isGrappleBottom { c.cb.grapNext = .stand }
            else if c.cb.grapNextT >= Tune.positionTime {
                let next = c.cb.grapNext
                c.cb.grapNext = .stand
                c.setPose(next)
                p.setPose(bottomOf(next))
                c.cb.grapT = 0
                place(w, top: c, bot: p)
                w.emit(.position, a: c.id, b: p.id, pos: p.pos, value: Int32(next.rawValue))
            }
        }
        // rear naked choke
        if c.cb.chokeT > 0 {
            if c.pose != .backTop || p.pose != .backBottom {
                c.cb.chokeT = 0
                if c.act == .choke { c.setAct(.none) }
            } else {
                c.cb.chokeT += dt
                if c.cb.chokeT >= Tune.chokeTime { chokeOut(w, c, p) }
            }
        }
        // cuff from control
        if c.cb.cuffCtl > 0 {
            c.cb.cuffCtl += dt
            if c.cb.cuffCtl >= Tune.cuffFromControl { finishCuff(w, c, p); return }
        }
        if !c.isGuard {
            npcTop(w, c, p, dt: dt)
        } else if isBotGuard(w, c) {
            CombatBots.grapple(w, c, p, dt: dt)
        }
    }

    private static func chokeOut(_ w: World, _ c: Char, _ p: Char) {
        c.cb.chokeT = 0
        c.setAct(.none)
        koInPlace(w, p, by: c, time: Tune.asleepTime, subdue: true, act: .sleep, knockEvent: false)
        w.emit(.chokeOut, a: p.id, b: c.id, pos: p.pos + V3(0, 0.4, 0))
        Combat.bumpStat(w, c, \.subs)
        if p.flags.contains(.suspect) {
            if c.isGuard { Shift.addPoints(w, slot: c.slot, Tune.pointsStyle, "pop.chokeOut", at: p.pos) }
        } else {
            Combat.harm(w, c, p)
        }
    }

    private static func finishCuff(_ w: World, _ c: Char, _ t: Char) {
        c.cb.cuffCtl = 0
        c.partner = 0
        t.partner = 0
        c.cb.chokeT = 0
        c.cb.grapNext = .stand
        t.cb.lockedBy = 0
        t.cb.cuffed = true
        t.cb.air = false
        t.vel = .zero
        t.cb.wiggle = 0
        t.flags.remove(.subdued)
        t.flags.remove(.shocked)
        t.flags.remove(.dazed)
        t.cb.daze = 0
        t.setPose(.cuffed)
        t.setAct(.none)
        c.setPose(.getUp)
        c.setAct(.none)
        w.emit(.cuff, a: c.id, b: t.id, pos: t.pos + V3(0, 1, 0))
        Combat.bumpStat(w, c, \.arrests)
        if t.flags.contains(.suspect) {
            if c.isGuard { Shift.addPoints(w, slot: c.slot, Tune.pointsArrest, "pop.arrest", at: t.pos) }
        } else {
            Combat.complain(w, c, t)
        }
    }

    /// An NPC on top (after a reversal): ground & pound the guard, get up after a while / once he's out.
    private static func npcTop(_ w: World, _ c: Char, _ p: Char, dt: Float) {
        if p.pose == .down || c.pose != .mountTop || c.cb.grapT > 7 {
            if p.pose == .down && c.cb.grapT < 0.9 { return }
            _ = release(w, c)
            return
        }
        c.cb.poundT -= dt
        if c.cb.poundT <= 0 && c.cb.move == .none {
            c.cb.poundT = Tune.npcTopPound * (0.8 + 0.4 * hashf(c.seed, UInt32(truncatingIfNeeded: w.tick)))
            _ = strike(w, c, .groundPound, target: p)
        }
    }

    private static func bottomTick(_ w: World, _ c: Char, _ p: Char, dt: Float) {
        if c.pose == .takenDown { return }
        if c.isGuard && w.isHuman(slot: c.slot) {
            c.cb.wiggle = max(0, c.cb.wiggle - Tune.wiggleDecay * dt)     // players mash WIGGLE
            return
        }
        // NPCs + bot guards: escape attempts on a timer (fighters sometimes reverse), a choke slows them down
        let rate: Float = c.act == .choked ? 0.3 : (c.pose == .mountBottom ? 0.75 : 1)
        c.cb.escT += dt
        if c.cb.escT >= Tune.npcEscapeTry {
            c.cb.escT = 0
            w.emit(.wiggle, a: c.id, pos: c.pos)
            if c.pose != .clinched && c.act != .choked && !c.isGuard && isFighter(w, c) && p.isGuard && w.rng.chance(Tune.reverseChance) {
                reversal(w, c, p)
                return
            }
        }
        c.cb.heldT += dt * rate
        if c.cb.heldT >= c.cb.escAt { escape(w, c, p) }
    }

    /// The bottom gets back to its feet; the top staggers.
    private static func escape(_ w: World, _ c: Char, _ p: Char) {
        let clinch = c.pose == .clinched
        c.partner = 0
        p.partner = 0
        p.cb.chokeT = 0
        p.cb.cuffCtl = 0
        p.cb.grapNext = .stand
        c.cb.wiggle = 0
        c.cb.grabGrace = 1.0
        if c.act == .choked || c.act == .wiggle { c.setAct(.none) }
        if p.act == .choke || p.act == .cuff { p.setAct(.none) }
        if clinch {
            c.setPose(.stagger)
            c.cb.staggerFor = 0.3
        } else {
            c.setPose(.getUp)
        }
        p.setPose(.stagger)
        p.cb.staggerFor = 0.65
        p.setAct(.hitBig)
        w.emit(.reversal, a: c.id, b: p.id, pos: c.pos + V3(0, 0.5, 0), value: 0)
        if !c.isGuard && isFighter(w, c) { c.cb.counterT = 1.0; c.cb.counterTarget = p.id }
    }

    /// Sweep: the NPC ends on top (mount) and ground & pounds you. Funny when it's the guard underneath.
    private static func reversal(_ w: World, _ c: Char, _ p: Char) {
        p.cb.chokeT = 0
        p.cb.cuffCtl = 0
        p.cb.grapNext = .stand
        cancelMove(p)
        c.setPose(.mountTop)
        p.setPose(.mountBottom)
        c.setAct(.none)
        p.setAct(.none)
        c.cb.grapT = 0
        p.cb.grapT = 0
        p.cb.heldT = 0
        p.cb.wiggle = 0
        p.cb.escT = 0
        p.cb.escAt = escapeTime(w, p, clinch: false)
        c.cb.poundT = 0.6
        place(w, top: c, bot: p)
        w.emit(.reversal, a: c.id, b: p.id, pos: c.pos + V3(0, 0.5, 0), value: 1)
        w.emit(.position, a: c.id, b: p.id, pos: p.pos, value: Int32(Pose.mountTop.rawValue))
        w.bark(c, "bark.cbReversal")
    }

    /// WIGGLE press from the bottom / clinched side (players + bots): Tune.wiggleEscape taps = back on your feet.
    static func wiggle(_ w: World, _ c: Char) {
        guard c.pose.isGrappleBottom, c.pose != .takenDown, let p = w.char(c.partner), p.partner == c.id else { return }
        c.cb.wiggle += 1
        if c.act != .choked { c.setAct(.wiggle) }
        c.cb.wiggleEvT += 1
        if Int(c.cb.wiggleEvT) % 2 == 0 { w.emit(.wiggle, a: c.id, pos: c.pos) }
        if c.cb.wiggle >= Float(Tune.wiggleEscape) { escape(w, c, p) }
    }

    // MARK: - sprint tackle

    /// TACKLE: a homing dive from a sprint. Hit = straight into side control; miss = FACEPLANT.
    private static func sprintTackle(_ w: World, _ c: Char, _ t: Char?) -> Bool {
        guard c.pose == .stand, c.cb.tackleCD <= 0, Combat.holds(w, c) == nil, c.veh == 0, c.cb.cuffTarget == 0 else { return false }
        var target: Char? = nil
        if let v = t, v !== c, !v.remove, v.pose == .stand || v.pose == .stagger, abs(v.pos.y - c.pos.y) < 1.5,
           dist2(v.pos, c.pos) <= Tune.tackleOptionRange + Tune.targetSlack {
            target = v
        } else {
            target = Combat.findTarget(w, from: c, eye: c.eye, yaw: c.yaw, range: Tune.tackleOptionRange, cone: 0.5,
                                       ok: { ($0.pose == .stand || $0.pose == .stagger) && !$0.arch.isChild })
        }
        var dir = fwd2(c.yaw)
        if let v = target {
            let dv = V2(v.pos.x - c.pos.x, v.pos.z - c.pos.z)
            if simd_length(dv) > 0.2 { dir = simd_normalize(dv) }
        }
        cancelMove(c)
        c.cb.tackleCD = Tune.tackleCooldown
        c.cb.tackleT = Tune.tackleDiveTime
        c.cb.tackleDir = dir
        c.cb.tackleHit = false
        c.cb.tackleTarget = target?.id ?? 0
        c.cb.sprintDive = true
        c.yaw = yawOf(dir)
        c.setPose(.dive)
        let sp = max(Tune.tackleDiveSpeed, c.speed + 2.5)
        c.vel = V3(dir.x * sp, 0, dir.y * sp)
        w.emit(.tackle, a: c.id, pos: c.pos, vec: V3(dir.x, 0, dir.y))
        Combat.bumpStat(w, c, \.tackles)
        combo(c, .tackle)
        return true
    }

    /// Dive step for a tackle (Combat.diveTick hands over when cb.sprintDive).
    static func diveTick(_ w: World, _ c: Char, dt: Float) {
        // home in a little on the target
        if let t = w.char(c.cb.tackleTarget), t.pose == .stand || t.pose == .stagger {
            let dv = V2(t.pos.x - c.pos.x, t.pos.z - c.pos.z)
            if simd_length(dv) > 0.3 {
                let want = yawOf(dv)
                let cur = turnToward(yawOf(c.cb.tackleDir), want, 2.2 * dt)
                c.cb.tackleDir = fwd2(cur)
                c.yaw = cur
            }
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
            c.cb.sprintDive = false
            w.emit(.tackleHit, a: c.id, b: v.id, pos: v.pos + V3(0, 1, 0))
            if v.arch.isChild {
                Combat.stagger(w, v, by: c)
                faceplant(w, c, dir)
                return
            }
            if v.arch.isMonster || v.arch == .mannequin {
                if v.arch == .mannequin { Combat.knockCore(w, v, by: c, impulse: dir * 4 + V3(0, 2, 0), time: Tune.knockTime, stat: false) }
                bounce(w, c, v)
                return
            }
            if grapplable(v) && (v.pose == .stand || v.pose == .stagger) && v.veh == 0 && v.heldBy == 0 && v.partner == 0 && v.esc < 0 && !v.cb.cuffed {
                pair(w, c, v, .sideTop, .sideBottom)
                v.yaw = wrapAngle(yawOf(V2(dir.x, dir.z)) + .pi)
                var p = V2(v.pos.x + dir.x * 0.5, v.pos.z + dir.z * 0.5)
                w.mall.pushOut(&p, level: v.level, y: v.pos.y, radius: 0.25)
                if w.mall.hasFloor(v.level, p) { v.pos = V3(p.x, v.pos.y, p.y) }
                c.cb.grapT = 0
                place(w, top: c, bot: v)
                w.emit(.takedown, a: c.id, b: v.id, pos: v.pos + V3(0, 0.6, 0), value: 1)
                w.emit(.position, a: c.id, b: v.id, pos: v.pos, value: Int32(Pose.sideTop.rawValue))
                Combat.bumpStat(w, c, \.takedowns)
                Combat.harm(w, c, v)
                combo(c, .takedown)
                if c.isGuard && v.flags.contains(.suspect) { w.popup("pop.takedown", at: v.pos, style: 0) }
                return
            }
            // can't be pinned (riding, cuffed, on an escalator...): a plain tackle, both go down
            Combat.knockCore(w, v, by: c, impulse: dir * 5.5 + V3(0, 2.5, 0), time: Tune.knockTime, stat: true)
            Combat.harm(w, c, v)
            Combat.knockCore(w, c, by: nil, impulse: dir * 2.5 + V3(0, 1.5, 0), time: Tune.tackleSelfDown, stat: false)
            return
        }
        let slow = c.poseT > 0.12 && simd_length(V2(c.vel.x, c.vel.z)) < 2.0
        if c.cb.tackleT <= 0 || slow { faceplant(w, c, dir) }
    }

    private static func faceplant(_ w: World, _ c: Char, _ dir: V3) {
        c.cb.sprintDive = false
        c.cb.tackleTarget = 0
        w.emit(.faceplant, a: c.id, pos: c.pos + dir * 0.6)
        Combat.knockCore(w, c, by: nil, impulse: dir * 2.0 + V3(0, 1.0, 0), time: Tune.tackleMissDown, stat: false)
    }
}
