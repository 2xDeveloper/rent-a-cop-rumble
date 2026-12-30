import Foundation
import simd

// Bot guards (empty slots when "bot partners" is on, and -autopilot for the local player): go to the nearest
// incident, fight/tase/cuff suspects, do tasks. They press buttons through w.aiw.botActions exactly like humans
// and walk with c.wish (Physics moves them).

enum GuardBots {
    static func isBot(_ w: World, slot: Int, _ g: Char) -> Bool {
        if g.flags.contains(.bot) { return true }
        if let p = w.players.first(where: { $0.slot == slot }), p.bot { return true }
        return false
    }

    static func tick(_ w: World, dt: Float) {
        if w.guards.isEmpty { return }
        for slot in w.guards.keys.sorted() {
            guard let g = w.guardChar(slot: slot), isBot(w, slot: slot, g) else { continue }
            think(w, g, slot, dt)
        }
    }

    // MARK: pressing buttons

    static func press(_ w: World, _ g: Char, _ kind: ActionKind, ctx: ContextKind = .none, target: UInt16 = 0, arg: Int16 = 0, aim: V3? = nil) {
        var a = PlayerAction()
        a.slot = UInt8(clamping: g.slot)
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

    static func face(_ g: Char, toward p: V3, dt: Float, rate: Float = 9) {
        let dv = V2(p.x - g.pos.x, p.z - g.pos.z)
        if simd_length(dv) > 0.05 { g.yaw = turnToward(g.yaw, yawOf(dv), rate * dt) }
    }

    // MARK: movement

    /// Walk (or sprint) to a place. Returns true when within `stop` meters on the right level.
    @discardableResult
    static func moveTo(_ w: World, _ g: Char, _ pos: V3, level: Int, stop: Float, dt: Float, chasing: Bool = false) -> Bool {
        let d = dist2(g.pos, pos)
        if d <= stop && g.level == level && g.esc < 0 {
            g.wish = .zero
            AIMove.clearPath(g)
            return true
        }
        let speed = botSpeed(g, dist: d, chasing: chasing)               // role-aware (GuardBotsRoles)
        g.ai.directBan = max(0, g.ai.directBan - dt)
        if g.ai.directBan <= 0 && g.level == level && g.esc < 0 && d < 14 && w.mall.segmentClear(g.level, xz(g.pos), xz(pos))
            && (g.level != 0 || !Nav.crossesLocked(w.mall, xz(g.pos), xz(pos))) {          // LOCKUP shutters
            let dv = V2(pos.x - g.pos.x, pos.z - g.pos.z)
            g.wish = dv / max(d, 0.01) * speed
            g.ai.path = []
            g.ai.pathI = 0
            g.ai.hasFinal = false
            g.ai.goal = -1
            if AIMove.stuckCheck(g, dt: dt) { g.ai.directBan = 3; g.ai.posT = 0 }      // clipped a corner: use the nav graph for a bit
            return false
        }
        g.ai.botRepath -= dt
        if (g.ai.botRepath <= 0 || (g.ai.path.isEmpty && !g.ai.hasFinal)) && g.esc < 0 {
            g.ai.botRepath = chasing ? 0.6 : 1.5
            _ = AIMove.planPos(w, g, to: xz(pos), level: level)
        }
        if AIMove.follow(w, g, speed: speed, dt: dt) { g.wish = .zero }
        if g.ai.stuck > 2.5 { AIMove.clearPath(g); g.ai.stuck = 0; g.ai.botRepath = 0 }
        return false
    }

    // MARK: thinking

    static func think(_ w: World, _ g: Char, _ slot: Int, _ dt: Float) {
        g.ai.botCD = max(0, g.ai.botCD - dt)
        g.ai.botTaserCD = max(0, g.ai.botTaserCD - dt)
        if g.pose == .held {
            g.wish = .zero
            g.ai.botT -= dt
            if g.ai.botT <= 0 { g.ai.botT = wiggleGap(w, g); press(w, g, .wiggle) }
            return
        }
        guard g.pose == .stand || g.pose == .ride else { g.wish = .zero; return }
        if w.team.phase == .report || w.team.phase == .fired || w.team.phase == .briefing { g.wish = .zero; return }
        if g.ai.botHolding > 0 { g.ai.botHolding -= dt; g.wish = .zero; return }
        if w.aiw.work[slot] != nil { g.wish = .zero; return }
        if lockupThink(w, g, slot, dt) { return }                         // LOCKUP + monster night (GuardBotsRoles)
        g.ai.botT -= dt
        if g.ai.botT <= 0 {
            g.ai.botT = 0.4
            choose(w, g, slot)
        }
        if g.ai.botMode == 1, let inc = w.incident(g.ai.botInc), inc.state == .active {
            actIncident(w, g, slot, inc, dt)
        } else if g.ai.botMode == 2 {
            actTask(w, g, slot, dt)
        } else {
            patrol(w, g, dt)
        }
    }

    static func choose(_ w: World, _ g: Char, _ slot: Int) {
        supervise(w, g, slot)                                               // supervisor bot ASSIGN / BACKUP
        var best: Incident?
        var bs = Float.greatestFiniteMagnitude
        for inc in w.incidents where inc.state == .active {
            var claims = 0
            for (s2, id) in w.guards where s2 != slot {
                if let o = w.char(id), o.ai.botMode == 1, o.ai.botInc == inc.id { claims += 1 }
            }
            if inc.kind.isSpecial || inc.flags.contains(.investigate) || inc.assigned >= 0 || inc.flags.contains(.backup) {
                guard let sc = scoreSpecial(w, g, slot, inc, claims: claims) else { continue }
                if sc < bs { bs = sc; best = inc }
                continue
            }
            let cap = inc.kind == .fight ? 3 : (inc.kind == .spill || inc.kind == .broken || inc.kind == .lostKid ? 1 : 2)
            if claims >= cap && g.ai.botInc != inc.id { continue }
            var sc = dist2(g.pos, inc.pos) + Float(abs(g.level - inc.level)) * 14
            if inc.kind == .spill || inc.kind == .broken { sc += 25 }
            if inc.kind == .angryGuest { sc += 10 }
            if g.ai.botInc == inc.id { sc *= 0.5 }
            if sc < bs { bs = sc; best = inc }
        }
        if let b = best {
            if g.ai.botInc != b.id { if w.rng.chance(0.25) { AI.bark(w, g, "bark.bot", chance: 1) } }
            g.ai.botInc = b.id
            g.ai.botMode = 1
            return
        }
        g.ai.botInc = 0
        g.ai.botMode = (w.tasks[slot]?.kind ?? .none) != .none ? 2 : 0
    }

    // MARK: patrol / tasks

    static func patrol(_ w: World, _ g: Char, _ dt: Float) {
        g.ai.wait -= dt
        if g.ai.homeNode < 0 || g.ai.wait <= -8 {
            let list = AIIndex.d.walk[max(0, min(2, g.level))]
            if let n = w.rng.pick(list) { g.ai.homeNode = n; g.ai.wait = 0 }
        }
        guard g.ai.homeNode >= 0 else { g.wish = .zero; return }
        let n = w.mall.nav[g.ai.homeNode]
        if moveTo(w, g, n.pos, level: n.level, stop: 1.5, dt: dt) {
            if g.ai.wait > 0 { g.wish = .zero } else if g.ai.wait > -1 { g.ai.wait = w.rng.range(1.5, 4) } else { g.ai.homeNode = -1 }
        }
    }

    static func actTask(_ w: World, _ g: Char, _ slot: Int, _ dt: Float) {
        guard let t = w.tasks[slot], t.kind != .none else { patrol(w, g, dt); return }
        g.ai.botMode = 2
        switch t.kind {
        case .checkIn, .fetch, .escort:
            if moveTo(w, g, t.target, level: t.level, stop: t.kind == .checkIn ? 1.6 : 1.4, dt: dt) { g.wish = .zero }
        case .fix:
            if moveTo(w, g, t.target, level: t.level, stop: 2.2, dt: dt), g.ai.botCD <= 0, g.speed < 1 {
                g.ai.botCD = 1
                press(w, g, .context, ctx: .fix, target: 0)
            }
        case .mop, .scrub:
            if moveTo(w, g, t.target, level: t.level, stop: 2.0, dt: dt), g.ai.botCD <= 0, g.speed < 1 {
                g.ai.botCD = 1
                press(w, g, .context, ctx: t.kind == .mop ? .mop : .scrub, target: UInt16(max(0, t.aux.x)))
            }
        case .trash:
            if moveTo(w, g, t.target, level: t.level, stop: 2.0, dt: dt), g.ai.botCD <= 0, g.speed < 1 {
                g.ai.botCD = 1
                press(w, g, .context, ctx: .trash, target: 0)
            }
        case .none:
            break
        }
    }

    // MARK: incidents

    static func liveSuspects(_ w: World, _ inc: Incident) -> [Char] {
        IK.suspects(w, inc).filter { $0.ai.script != 100 && $0.ai.script != 101 && $0.pose != .cuffed && $0.pose != .gone }
    }

    static func nearest(_ g: Char, _ list: [Char]) -> Char? {
        var best: Char?
        var bd = Float.greatestFiniteMagnitude
        for c in list {
            let d = dist2(g.pos, c.pos) + Float(abs(g.level - c.level)) * 14
            if d < bd { bd = d; best = c }
        }
        return best
    }

    static func actIncident(_ w: World, _ g: Char, _ slot: Int, _ inc: Incident, _ dt: Float) {
        if actSpecialIncident(w, g, slot, inc, dt) { return }                  // kinds + investigations (GuardBotsRoles)
        switch inc.kind {
        case .spill:
            let id = UInt16(max(0, IK.get(inc, "decal")))
            guard let d = w.decals.first(where: { $0.id == id }) else { g.ai.botMode = 0; return }
            if moveTo(w, g, d.pos, level: Int(d.level), stop: 2.0, dt: dt), g.ai.botCD <= 0, g.speed < 1 {
                g.ai.botCD = 1
                press(w, g, .context, ctx: .mop, target: d.id)
            }
        case .broken:
            if moveTo(w, g, inc.pos, level: inc.level, stop: 2.2, dt: dt), g.ai.botCD <= 0, g.speed < 1 {
                g.ai.botCD = 1
                press(w, g, .context, ctx: .fix, target: inc.id)
            }
        case .lostKid:
            guard let kid = IK.mainSuspect(w, inc) else { g.ai.botMode = 0; return }
            if kid.ai.script == 1 && kid.ai.leader == g.id {
                // bring the kid to the Info Desk
                let info = w.mall.infoDesk
                if moveTo(w, g, info.pos, level: 0, stop: 1.8, dt: dt) { g.wish = .zero }
            } else if moveTo(w, g, kid.pos, level: kid.level, stop: 1.6, dt: dt), g.ai.botCD <= 0 {
                g.ai.botCD = 0.8
                press(w, g, .context, ctx: .help, target: kid.id)
            }
        case .angryGuest:
            guard let k = liveSuspects(w, inc).first(where: { $0.arch == .angryGuest }) else { g.ai.botMode = 0; return }
            if hashf(UInt32(truncatingIfNeeded: slot) &+ 77, UInt32(inc.id)) < 0.65 {
                // talk her down: stand there, calmly, for a while
                if moveTo(w, g, k.pos, level: k.level, stop: 1.9, dt: dt) { face(g, toward: k.pos, dt: dt) }
            } else { chase(w, g, k, dt) }
        case .fountainGuy:
            guard let s = IK.mainSuspect(w, inc) else { g.ai.botMode = 0; return }
            fountain(w, g, inc, s, dt)
        case .raccoon:
            guard let s = IK.mainSuspect(w, inc) else { g.ai.botMode = 0; return }
            raccoon(w, g, s, dt)
        case .pickpocket, .shoplifter:
            let sus = liveSuspects(w, inc)
            if !inc.spotted, let s = sus.first {
                // not spotted yet: get within sight of him (bots know the radio's hint better than the radio does) and look busy
                if moveTo(w, g, s.pos, level: s.level, stop: 5, dt: dt) { g.wish = .zero }
            } else if let s = nearest(g, sus) { chase(w, g, s, dt) }
            else { g.ai.botMode = 0 }
        default:
            guard let s = nearest(g, liveSuspects(w, inc)) else { g.ai.botMode = 0; return }
            chase(w, g, s, dt)
        }
    }

    /// Fight / arrest a suspect: tase at range, tackle runners, punch up close, cuff the downed.
    static func chase(_ w: World, _ g: Char, _ s: Char, _ dt: Float) {
        if CombatBots.fight(w, g, s, dt) { return }     // moves, grapples, taser per role
        let d = dist2(g.pos, s.pos)
        let sameLevel = abs(g.pos.y - s.pos.y) < 3
        let chest = s.pos + V3(0, 1.1, 0)
        if s.pose == .held || s.heldBy != 0 && s.heldBy != g.id {
            moveTo(w, g, s.pos, level: s.level, stop: 2.0, dt: dt, chasing: true)
            return
        }
        if Combat.isDown(s) {
            if sameLevel && d < 1.7 {
                g.wish = .zero
                face(g, toward: s.pos, dt: dt)
                if g.ai.botCD <= 0 {
                    g.ai.botCD = 0.4
                    if !s.flags.contains(.subdued) && s.pose == .down && hashf(g.seed, UInt32(truncatingIfNeeded: w.tick / 120)) < 0.2 && g.ai.botMode != 9 {
                        press(w, g, .context, ctx: .armbar, target: s.id, aim: chest)
                        g.ai.botHolding = Tune.armbarTime + 0.2
                    } else {
                        press(w, g, .context, ctx: .cuff, target: s.id, aim: chest)
                        g.ai.botHolding = Tune.cuffTime + 0.2
                    }
                }
            } else {
                moveTo(w, g, s.pos, level: s.level, stop: 1.2, dt: dt, chasing: true)
            }
            return
        }
        if sameLevel && d < 10 {
            let los = w.mall.segmentClear(g.level, xz(g.pos), xz(s.pos))
            if los && d > 2.4 && d < Tune.taserRange - 1.5 && g.ai.botTaserCD <= 0 && g.cb.taserAmmo > 0 && g.ai.botCD <= 0 {
                g.ai.botTaserCD = w.rng.range(3, 4.5)
                g.ai.botCD = 0.5
                var aim = chest
                if w.rng.chance(0.04) {          // occasional misfire at a coworker
                    for (_, id) in w.guards where id != g.id {
                        if let o = w.char(id), dist2(o.pos, g.pos) < 9, abs(o.pos.y - g.pos.y) < 2 { aim = o.pos + V3(0, 1.1, 0); AI.bark(w, g, "bark.botOops", chance: 1); break }
                    }
                }
                press(w, g, .taser, aim: aim)
                return
            }
            if los && d < 4.3 && d > 1.8 && (s.flags.contains(.fleeing) || s.speed > 2.5) && g.cb.tackleCD <= 0 && g.ai.botCD <= 0 {
                g.ai.botCD = 0.6
                press(w, g, .tackle, aim: s.pos + V3(0, 0.9, 0))
                return
            }
            if d < Tune.punchRange - 0.15 && g.ai.botCD <= 0 {
                g.ai.botCD = Tune.punchCooldown + 0.04
                g.ai.botPunchSide ^= 1
                press(w, g, g.ai.botPunchSide == 0 && w.rng.chance(0.2) ? .slap : .punch, aim: chest)
            }
            if d < Tune.punchRange - 0.5 { g.wish = .zero; face(g, toward: s.pos, dt: dt, rate: 14); return }
        }
        moveTo(w, g, s.pos, level: s.level, stop: 1.0, dt: dt, chasing: true)
    }

    static func fountain(_ w: World, _ g: Char, _ inc: Incident, _ s: Char, _ dt: Float) {
        let c = w.mall.fountainCenter
        let sp = xz(s.pos)
        // holding him: haul him outside the fountain plaza, then throw
        if g.hold == s.id {
            let away = xz(g.pos) - c
            let dir = simd_length(away) > 0.1 ? away / simd_length(away) : V2(0, 1)
            if simd_length(away) < 6.2 {
                let target = v3(c + dir * 7.2, 0)
                moveTo(w, g, target, level: 0, stop: 0.5, dt: dt)
            } else {
                g.wish = .zero
                if g.ai.botCD <= 0 {
                    g.ai.botCD = 0.8
                    press(w, g, .grab, aim: g.eye + V3(dir.x * 3, -0.4, dir.y * 3))
                }
            }
            return
        }
        if s.pose == .swim || Locomotion.inFountain(sp, w.mall) {
            // stand on the rim next to him and grab
            let toS = sp - c
            let dir = simd_length(toS) > 0.1 ? toS / simd_length(toS) : V2(1, 0)
            let rim = v3(c + dir * (w.mall.fountainRadius + 0.45), 0)
            if moveTo(w, g, rim, level: 0, stop: 0.6, dt: dt), g.ai.botCD <= 0 {
                g.wish = .zero
                face(g, toward: s.pos, dt: dt)
                g.ai.botCD = 0.9
                press(w, g, .grab, aim: s.pos + V3(0, 1.0, 0))
            }
            return
        }
        chase(w, g, s, dt)
    }

    static func raccoon(_ w: World, _ g: Char, _ s: Char, _ dt: Float) {
        if g.hold == s.id {
            // carry it to the nearest trash can on this level and throw it in
            var best: Spot?
            var bd = Float.greatestFiniteMagnitude
            for t in w.mall.trashCans where t.level == g.level {
                let d = dist2(t.pos, g.pos)
                if d < bd { bd = d; best = t }
            }
            guard let can = best else { return }
            if bd < 2.4 {
                g.wish = .zero
                if g.ai.botCD <= 0 {
                    g.ai.botCD = 0.8
                    press(w, g, .grab, aim: can.pos + V3(0, 1.1, 0))
                }
            } else {
                moveTo(w, g, can.pos, level: can.level, stop: 1.8, dt: dt)
            }
            return
        }
        let d = dist2(g.pos, s.pos)
        if s.pose == .stand {
            // slow it down first
            if d > 2.5 && d < 8 && g.ai.botTaserCD <= 0 && g.cb.taserAmmo > 0 && g.ai.botCD <= 0 && w.mall.segmentClear(g.level, xz(g.pos), xz(s.pos)) {
                g.ai.botTaserCD = 3.5
                g.ai.botCD = 0.5
                press(w, g, .taser, aim: s.pos + V3(0, 0.3, 0))
                return
            }
            moveTo(w, g, s.pos, level: s.level, stop: 1.2, dt: dt, chasing: true)
            if d < 1.8 && g.ai.botCD <= 0 { g.ai.botCD = 0.7; press(w, g, .grab, aim: s.pos + V3(0, 0.3, 0)) }
        } else if d < 1.9 {
            g.wish = .zero
            if g.ai.botCD <= 0 { g.ai.botCD = 0.7; press(w, g, .grab, aim: s.pos + V3(0, 0.2, 0)) }
        } else {
            moveTo(w, g, s.pos, level: s.level, stop: 1.2, dt: dt, chasing: true)
        }
    }
}
