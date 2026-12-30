import Foundation
import simd

// Bot fighting (bot guards + -autopilot). GuardBots.chase calls `CombatBots.fight` first, so bots fight with the new
// moves: jab -> cross -> hook combos, BLOCK (guard up between combos, reactive blocks), CLINCH -> KNEE -> TAKEDOWN,
// double-leg shots, sprint TACKLE on runners, then on the ground (CombatMoves.topTick -> `CombatBots.grapple`): side
// control -> MOUNT -> GROUND & POUND (or an ARMBAR) / TAKE BACK -> CHOKE, then CUFF from control. Taser per role (two
// probes from range at runners, a taser plan on some fights, drive-stun up close); the pistol only on the monster.
// Fight presses go through w.aiw.botActions (the same PlayerAction path as a human's buttons, applied the same tick);
// grapple steps call CombatMoves.start directly (host-side, same validation).
//
// Plans (chosen per suspect, w.rng): 0 BOX (combos, then a takedown), 1 CLINCH (jab-cross, clinch, knees, takedown),
// 2 SHOOT (double-leg), 3 TASER (probes from range, drive-stun up close, then the cuffs).

enum CombatBots {
    enum Plan { static let box = 0, clinch = 1, shoot = 2, taser = 3 }
    /// false = bots use only the plain presses of GuardBots (PUNCH / TASER / TACKLE / CUFF).
    static var enabled = true
    /// Launch flag `-botplan box|clinch|shoot|taser`: every bot fight uses that plan.
    static let forcedPlan: Int? = {
        switch DevArgs.value("-botplan") {
        case "box": return Plan.box
        case "clinch": return Plan.clinch
        case "shoot", "takedown": return Plan.shoot
        case "taser": return Plan.taser
        default: return nil
        }
    }()

    // MARK: - presses

    /// A bot button press (same path as a human's PlayerAction; applied this tick by Players.applyActions).
    static func press(_ w: World, _ g: Char, _ kind: ActionKind, arg: Int16 = 0, target: UInt16 = 0,
                      ctx: ContextKind = .none, aim: V3? = nil) {
        var a = PlayerAction()
        a.slot = UInt8(clamping: max(0, g.slot))
        a.seq = w.aiw.seq
        w.aiw.seq &+= 1
        a.kind = kind
        a.ctx = ctx
        a.target = target
        a.arg = arg
        a.eye = g.eye
        if let p = aim {
            let dv = p - g.eye
            a.yaw = yawOf(V2(dv.x, dv.z))
            a.pitch = atan2(dv.y, max(0.2, simd_length(V2(dv.x, dv.z))))
            g.yaw = a.yaw
            g.pitch = a.pitch
        } else {
            a.yaw = g.yaw
            a.pitch = g.pitch
        }
        w.aiw.botActions.append(a)
    }

    private static func chest(_ s: Char) -> V3 {
        let sc = Combat.bodyScale(s)
        switch s.pose {
        case .down, .sideTop, .mountTop, .backTop, .sideBottom, .mountBottom, .backBottom, .pinned, .pinning:
            return s.pos + V3(0, 0.55, 0)
        default:
            return s.pos + V3(0, 1.2 * sc, 0)
        }
    }

    private static func pressMove(_ w: World, _ g: Char, _ m: MoveKind, _ s: Char) {
        press(w, g, .move, arg: Int16(m.rawValue), target: s.id, aim: chest(s))
    }

    private static func draw(_ w: World, _ g: Char, _ k: WeaponKind) {
        guard g.weapon != k, g.cb.botWeaponT <= 0 else { return }
        g.cb.botWeaponT = 0.4
        press(w, g, .weapon, arg: Int16(k.rawValue))
    }

    private static func face(_ g: Char, _ p: V3, _ dt: Float, rate: Float = 14) {
        let dv = V2(p.x - g.pos.x, p.z - g.pos.z)
        if simd_length(dv) > 0.05 { g.yaw = turnToward(g.yaw, yawOf(dv), rate * dt) }
    }

    /// Per-tick bot timers (CombatMoves.tickChar, bot guards only). BLOCK is released when its time is up.
    static func tickTimers(_ w: World, _ c: Char, dt: Float) {
        if c.cb.botT > 0 { c.cb.botT -= dt }
        if c.cb.botWeaponT > 0 { c.cb.botWeaponT -= dt }
        if c.cb.botFireT > 0 { c.cb.botFireT -= dt }
        if c.cb.botGuardAt > 0 {
            c.cb.botGuardAt -= dt
            if c.cb.botGuardAt <= 0 && c.pose == .stand && c.cb.move == .none && c.cb.botBlockT <= 0 {
                c.cb.botBlockT = c.cb.botGuardFor
                c.held.insert(.block)
            }
        }
        if c.cb.botBlockT > 0 {
            c.cb.botBlockT -= dt
            if c.cb.botBlockT <= 0 || c.pose != .stand { c.cb.botBlockT = 0; c.held.remove(.block) }
        } else if c.held.contains(.block) {
            c.held.remove(.block)
        }
    }

    private static func pickPlan(_ w: World, _ g: Char, _ s: Char) {
        g.cb.botTarget = s.id
        g.cb.botStep = 0
        g.cb.botCombos = 0
        let taserW: Float = g.role == .newbie ? 0.25 : 0.15
        let violent = Weapons.isViolent(w, s)
        let r = w.rng.float()
        if let f = forcedPlan { g.cb.botPlan = f; return }
        if !CombatMoves.grapplable(s) { g.cb.botPlan = r < taserW ? Plan.taser : Plan.box; return }
        if r < taserW { g.cb.botPlan = Plan.taser }
        else if r < taserW + (violent ? 0.42 : 0.25) { g.cb.botPlan = Plan.box }
        else if r < taserW + (violent ? 0.70 : 0.6) { g.cb.botPlan = Plan.clinch }
        else { g.cb.botPlan = Plan.shoot }
    }

    // MARK: - fight (GuardBots.chase)

    /// Bot guard `g` deals with suspect `s` this tick. Returns false to let GuardBots' own logic run (riding, the
    /// suspect is down: cuff / armbar, held by someone, another level...).
    static func fight(_ w: World, _ g: Char, _ s: Char, _ dt: Float) -> Bool {
        guard enabled, g.pose == .stand, g.veh == 0, !s.remove, s.pose != .gone, s !== g else { return false }
        if g.cb.botTarget != s.id { pickPlan(w, g, s) }
        let d = dist2(g.pos, s.pos)
        // butterfingers: the fumbled taser is on the floor nearby -> pick it up first
        if g.cb.noTaser, let p = droppedTaser(w, g, within: 9) {
            if GuardBots.moveTo(w, g, p.pos, level: p.level, stop: 1.0, dt: dt) && g.cb.botT <= 0 {
                g.cb.botT = 0.5
                press(w, g, .context, target: p.id, ctx: .pickUp, aim: p.pos)
            }
            return true
        }
        if s.arch.isMonster { return monster(w, g, s, d, dt) }
        if s.pose == .held || (s.heldBy != 0 && s.heldBy != g.id) { return false }
        if s.partner != 0 { return assist(w, g, s, d, dt) }
        if Combat.isDown(s) || s.pose == .cuffed {
            // hands free for the cuffs (keep the taser while the wires still hold him)
            if g.weapon == .pistol || (g.weapon == .taser && g.cb.wired != s.id) { draw(w, g, .hands) }
            return false
        }
        guard s.pose == .stand || s.pose == .stagger, g.level == s.level, abs(g.pos.y - s.pos.y) < 2 else {
            if g.weapon != .hands { draw(w, g, .hands) }
            return false
        }
        let los = d < 14 && w.mall.segmentClear(g.level, xz(g.pos), xz(s.pos))
        let running = s.flags.contains(.fleeing) || s.speed > 2.6
        // 1. sprint TACKLE on runners: homing dive into side control
        if running && los && d > 1.4 && d < 5.0 && g.cb.tackleCD <= 0 && g.speed > 3.4 && CombatMoves.grapplable(s) && g.cb.botT <= 0 {
            if g.weapon != .hands { g.cb.botWeaponT = 0; draw(w, g, .hands) }
            g.cb.botT = 0.6
            g.cb.botStep = 0
            pressMove(w, g, .tackle, s)
            return true
        }
        // 2. taser: runners out of tackle reach, or the taser plan
        let taserOK = !g.cb.noTaser && RolePerks.canUse(g.role, .taser) && los && (g.cb.taserAmmo > 0 || g.cb.wired == s.id)
        if taserOK && (running ? (d > 5.0 && d < 9.5) : (g.cb.botPlan == Plan.taser && d > 2.4 && d < 8.0)) {
            return taser(w, g, s, d, dt)
        }
        // 3. close quarters: box + grapple
        if d < 2.4 { return close(w, g, s, d, dt) }
        // 4. close the distance (weapon away unless the taser plan is still on)
        if g.weapon == .pistol || (g.weapon == .taser && g.cb.botPlan != Plan.taser) { draw(w, g, .hands) }
        GuardBots.moveTo(w, g, s.pos, level: s.level, stop: 1.3, dt: dt, chasing: true)
        return true
    }

    private static func droppedTaser(_ w: World, _ g: Char, within r: Float) -> Prop? {
        var best: Prop? = nil
        var bd = r
        for p in w.props where p.kind == .taser && p.heldBy == 0 && p.level == g.level {
            let d = dist2(p.pos, g.pos)
            if d < bd { bd = d; best = p }
        }
        return best
    }

    /// Stand, aim, FIRE (draws the taser first).
    private static func taser(_ w: World, _ g: Char, _ s: Char, _ d: Float, _ dt: Float) -> Bool {
        g.wish = .zero
        face(g, s.pos, dt)
        if g.weapon != .taser { draw(w, g, .taser); return true }
        if g.cb.botWeaponT <= 0 && g.cb.botFireT <= 0 && g.cb.taserCD <= 0 && g.cb.reloadT <= 0 {
            g.cb.botFireT = w.rng.range(0.8, 1.3)
            var aim = chest(s)
            if s.speed > 1 { aim += V3(s.vel.x, 0, s.vel.z) * (d / Tune.probeSpeed) }   // lead a runner a little
            press(w, g, .fire, target: s.id, aim: aim)
        }
        return true
    }

    /// Someone is already grappling `s`.
    private static func assist(_ w: World, _ g: Char, _ s: Char, _ d: Float, _ dt: Float) -> Bool {
        guard let p = w.char(s.partner) else { return false }
        if !p.isGuard && CombatMoves.isTop(s.pose) && p.pose.isGrappleBottom {
            // an NPC reversed a coworker and is on top of him: tase the NPC off (or stand there and shout)
            if !g.cb.noTaser && RolePerks.canUse(g.role, .taser) && (g.cb.taserAmmo > 0 || g.cb.wired == s.id) && d > 1.6 && d < 7 {
                return taser(w, g, s, d, dt)
            }
            if GuardBots.moveTo(w, g, s.pos, level: s.level, stop: 2.2, dt: dt, chasing: true) { face(g, s.pos, dt) }
            return true
        }
        // a coworker is handling him: stand by, close enough to cuff if he gets loose
        if g.weapon != .hands { draw(w, g, .hands) }
        if GuardBots.moveTo(w, g, s.pos, level: s.level, stop: 1.9, dt: dt) { face(g, s.pos, dt) }
        return true
    }

    /// Within ~2.4 m: hold the right distance, keep the guard up, throw combos, then go to the ground.
    private static func close(_ w: World, _ g: Char, _ s: Char, _ d: Float, _ dt: Float) -> Bool {
        face(g, s.pos, dt)
        // taser plan up close: drive-stun once, then box
        if g.weapon == .taser && g.cb.botPlan == Plan.taser && d < 1.1 && g.cb.botFireT <= 0 && g.cb.taserCD <= 0 {
            g.cb.botFireT = 1.2
            g.cb.botPlan = Plan.box
            press(w, g, .fire, target: s.id, aim: chest(s))
            return true
        }
        if g.weapon != .hands { draw(w, g, .hands); g.wish = .zero; return true }
        let plan = g.cb.botPlan
        let grappleTime = CombatMoves.grapplable(s) && (plan == Plan.shoot || plan == Plan.clinch && g.cb.botCombos >= 1 || g.cb.botCombos >= 2)
        // distance: step in for the clinch / the shot, else boxing range
        let want: Float = grappleTime ? (plan == Plan.clinch ? 1.0 : 1.5) : 1.45
        let dv = V2(s.pos.x - g.pos.x, s.pos.z - g.pos.z)
        let dir = d > 0.05 ? dv / d : fwd2(g.yaw)
        if d > want + 0.15 { g.wish = dir * (d > 1.9 ? 3.0 : 1.8) } else if d < 0.8 { g.wish = -dir * 1.2 } else { g.wish = .zero }
        // defense: a strike is coming at me -> guard up (sometimes in time for a parry)
        let fighter = CombatMoves.isFighter(w, s)
        if s.cb.move != .none && g.cb.botBlockT <= 0 && g.cb.move == .none && d < 2.3 {
            let att = abs(wrapAngle(yawOf(V2(g.pos.x - s.pos.x, g.pos.z - s.pos.z)) - s.yaw)) < 0.9
            if att && hashf(g.seed &+ UInt32(truncatingIfNeeded: w.tick), 0xB10C) < 0.45 {
                g.held.insert(.block)
                g.cb.botBlockT = 0.4
                return true
            }
        }
        if g.cb.botBlockT > 0 { return true }
        if g.cb.botT > 0 || g.cb.move != .none || g.cb.moveCD > 0.02 { return true }
        // offense
        if grappleTime {
            if plan == Plan.clinch && d <= Tune.clinchRange + 0.25 {
                g.cb.botStep = 0
                g.cb.botT = 0.5
                pressMove(w, g, .clinch, s)
                return true
            }
            if plan != Plan.clinch && d <= Moves.info(.takedown).range + 0.2 {
                g.cb.botStep = 0
                g.cb.botT = 0.6
                pressMove(w, g, .takedown, s)
                return true
            }
            return true     // still stepping in
        }
        // jab -> cross -> hook (-> uppercut when he's wobbly)
        let chain: [MoveKind] = s.pose == .stagger ? [.jab, .cross, .hook, .uppercut] : [.jab, .cross, .hook]
        let step = min(g.cb.botStep, chain.count - 1)
        let m = chain[step]
        if d > Moves.info(m).range + 0.1 { return true }
        pressMove(w, g, m, s)
        g.cb.botStep += 1
        if g.cb.botStep >= chain.count || (plan == Plan.clinch && g.cb.botStep >= 2) {
            // combo done: guard up for a beat, then the next one
            g.cb.botStep = 0
            g.cb.botCombos += 1
            let pause = w.rng.range(0.55, 0.95)
            g.cb.botT = Moves.info(m).total + pause
            if fighter { guardUpLater(g, after: Moves.info(m).total, for: pause) }
        } else {
            g.cb.botT = 0.02
        }
        return true
    }

    /// Keeps the guard up for `t` s after the current strike ends (bots between combos).
    private static func guardUpLater(_ g: Char, after: Float, for t: Float) {
        g.cb.botGuardAt = after
        g.cb.botGuardFor = t
    }

    /// Bot guard on the ground / in the clinch (called by CombatMoves.topTick every tick while on top).
    static func grapple(_ w: World, _ c: Char, _ p: Char, dt: Float) {
        if c.cb.botT > 0 { return }
        // bots only grapple suspects on purpose: let innocents and coworkers go
        if !p.flags.contains(.suspect) && !p.flags.contains(.involved) && c.cb.grapT > 0.5 {
            CombatMoves.release(w, c)
            return
        }
        if c.cb.grapT > 14 { CombatMoves.release(w, c); return }
        let downed = p.pose == .down
        // violent ones get the full treatment; a shoplifter / angry guest / skater mostly just gets cuffed from control
        let rough = Weapons.isViolent(w, p) || CombatMoves.isFighter(w, p) || CombatBots.forcedPlan != nil
        let h = hashf(c.seed &+ UInt32(p.id), 0x6A7)
        switch c.pose {
        case .clinch:
            if c.cb.grapT < 0.35 { return }
            if c.cb.botStep < 2 && CombatMoves.canStart(w, c, .knee) {
                CombatMoves.start(w, c, .knee, target: p)
                c.cb.botStep += 1
                c.cb.botT = 0.55
            } else if c.cb.move == .none {
                c.cb.botStep = 0
                c.cb.botT = 0.4
                CombatMoves.start(w, c, .takedown, target: p)
            }
        case .sideTop:
            if downed { cuff(w, c, p); return }
            if c.cb.grapT < 0.5 || c.cb.grapNext != .stand { return }
            if !rough && h < 0.6 { cuff(w, c, p); return }
            let mount = h < 0.55
            c.cb.botStep = 0
            c.cb.botT = 0.3
            CombatMoves.start(w, c, mount ? .mount : .takeBack, target: p)
        case .mountTop:
            if downed { cuff(w, c, p); return }
            if c.cb.grapNext != .stand || c.cb.grapT < 0.35 { return }
            if !rough { cuff(w, c, p); return }
            if c.cb.botStep >= 2 && hashf(c.seed &+ UInt32(p.id), 0xA4B) < 0.2 {
                c.cb.botT = 0.3
                CombatMoves.start(w, c, .armbar, target: p)
                return
            }
            if CombatMoves.canStart(w, c, .groundPound) && c.cb.move == .none {
                CombatMoves.start(w, c, .groundPound, target: p)
                c.cb.botStep += 1
                c.cb.botT = 0.4
            }
        case .backTop:
            if downed { cuff(w, c, p); return }
            if c.cb.grapNext != .stand || c.cb.grapT < 0.35 { return }
            if !rough { cuff(w, c, p); return }
            if c.cb.chokeT <= 0 && c.cb.cuffCtl <= 0 {
                c.cb.botT = 0.3
                CombatMoves.start(w, c, .choke, target: p)
            }
        default:
            break
        }
    }

    private static func cuff(_ w: World, _ c: Char, _ p: Char) {
        guard c.cb.cuffCtl <= 0 else { return }
        if c.cb.grapT < 0.5 { return }          // a beat to enjoy the KO
        c.cb.botT = 0.3
        if !CombatMoves.start(w, c, .cuff, target: p) { CombatMoves.release(w, c) }
    }

    // MARK: - the monster: pistol (supervisor / detective) or taser, keep your distance

    private static func monster(_ w: World, _ g: Char, _ s: Char, _ d: Float, _ dt: Float) -> Bool {
        let pistol = RolePerks.canUse(g.role, .pistol)
        let want: WeaponKind = pistol ? .pistol : (g.cb.noTaser ? .hands : .taser)
        if g.weapon != want { draw(w, g, want) }
        let dv = V2(g.pos.x - s.pos.x, g.pos.z - s.pos.z)
        if d < 6.5 {
            // too close: run (a sprinting guard just outruns it)
            let away = d > 0.05 ? dv / d : -fwd2(g.yaw)
            g.wish = away * Tune.sprintSpeed
            return true
        }
        let range: Float = want == .pistol ? 24 : 9.5
        let los = d < 30 && g.level == s.level && w.mall.segmentClear(g.level, xz(g.pos), xz(s.pos))
        if d > range {
            GuardBots.moveTo(w, g, s.pos, level: s.level, stop: range - 2, dt: dt, chasing: false)
            return true
        }
        if !los {
            // find a clear line (never closer than the run-away distance)
            GuardBots.moveTo(w, g, s.pos, level: s.level, stop: 7.5, dt: dt, chasing: false)
            return true
        }
        g.wish = .zero
        face(g, s.pos, dt)
        guard g.weapon == want, want != .hands, g.cb.botWeaponT <= 0, g.cb.botFireT <= 0, g.cb.reloadT <= 0 else { return true }
        if want == .pistol {
            if g.cb.rounds <= 0 { g.cb.botFireT = 0.5; press(w, g, .reload); return true }
            g.cb.botFireT = w.rng.range(0.32, 0.6)
            press(w, g, .fire, target: s.id, aim: s.pos + V3(0, 1.7, 0))
        } else if g.cb.taserAmmo > 0 || g.cb.wired == s.id {
            g.cb.botFireT = w.rng.range(1.0, 1.6)
            press(w, g, .fire, target: s.id, aim: s.pos + V3(0, 1.5, 0))
        }
        return true
    }
}
