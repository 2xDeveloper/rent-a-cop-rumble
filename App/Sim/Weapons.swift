import Foundation
import simd

// Weapons on the host: WEAPON toggle (HANDS -> TASER -> PISTOL, RolePerks-limited), X2-style taser (2 probes with
// spread, probe flight time, both probes = lockup, 5 s cycles, wires stay attached and FIRE re-cycles, drive-stun
// < 1 m, 2 cartridges + manual RELOAD 3 s, newbie fumble), training-round pistol (15 rounds, 2 s reload, long
// knockdown, complaints, crowd panic, staggers the monster). Per-slot state for the HUD = GuardGear (gear()).

enum Weapons {
    static func perform(_ w: World, _ c: Char, _ a: PlayerAction) {
        if c.pose == .stand || c.pose == .ride {
            if a.yaw.isFinite { c.yaw = a.yaw }
            if a.pitch.isFinite { c.pitch = clampf(a.pitch, -Tune.pitchLimit - 0.2, Tune.pitchLimit + 0.2) }
        }
        switch a.kind {
        case .weapon:
            toggle(w, c, arg: Int(a.arg))
        case .fire:
            var eye = c.eye
            if a.eye.x.isFinite && a.eye.y.isFinite && a.eye.z.isFinite, simd_length(a.eye - eye) < 2.5 { eye = a.eye }
            fire(w, c, eye: eye, yaw: c.yaw, pitch: c.pitch)
        case .reload:
            reload(w, c)
        default:
            break
        }
    }

    // MARK: - WEAPON toggle

    /// The next weapon in the WEAPON cycle for this guard (skips a fumbled taser).
    static func nextWeapon(_ c: Char) -> WeaponKind {
        var n = RolePerks.nextWeapon(c.weapon, role: c.role)
        if n == .taser && c.cb.noTaser { n = RolePerks.nextWeapon(.taser, role: c.role) }
        return n
    }

    /// arg = WeaponKind raw wanted, -1 = cycle.
    static func toggle(_ w: World, _ c: Char, arg: Int) {
        guard c.pose == .stand || c.pose == .ride else { return }
        var want: WeaponKind = arg >= 0 ? (WeaponKind(rawValue: UInt8(truncatingIfNeeded: arg)) ?? .hands) : nextWeapon(c)
        if !RolePerks.canUse(c.role, want) || (want == .taser && c.cb.noTaser) { want = .hands }
        guard want != c.weapon else { return }
        c.cb.reloadT = 0
        c.weapon = want
        c.setAct(want == .hands ? .holster : .draw)
        c.actT = 0
        w.emit(.draw, a: c.id, pos: c.pos, value: Int32(want.rawValue))
        if want == .taser && fumbleRoll(w, c) { fumble(w, c) }
    }

    private static func fumbleRoll(_ w: World, _ c: Char) -> Bool {
        guard c.isGuard else { return false }
        let p = RolePerks.fumbleChance(c.role)
        return p > 0 && w.rng.chance(p)
    }

    /// Newbie drops the taser (comedy): it lies at his feet until someone PICKs it UP.
    static func fumble(_ w: World, _ c: Char) {
        if c.cb.wired != 0 { wiresOff(w, c) }
        let f = fwd(c.yaw)
        var p = V2(c.pos.x + f.x * 0.55, c.pos.z + f.z * 0.55)
        w.mall.pushOut(&p, level: c.level, y: c.pos.y, radius: 0.15)
        if !w.mall.hasFloor(c.level, p) { p = V2(c.pos.x, c.pos.z) }
        let prop = w.newProp(.taser, at: V3(p.x, c.pos.y, p.y), level: c.level)
        prop.yaw = c.yaw + 0.7
        prop.life = 900
        c.cb.noTaser = true
        c.cb.reloadT = 0
        c.weapon = .hands
        c.setAct(.fumble)
        c.actT = 0
        w.emit(.fumble, a: c.id, pos: prop.pos)
        Combat.bumpStat(w, c, \.fumbles)
        if w.rng.chance(0.6) { w.bark(c, "bark.cbFumble") }
    }

    /// PICK UP on a dropped taser prop: re-arms a guard who fumbled his. Returns true if it re-armed.
    @discardableResult
    static func pickUpTaser(_ w: World, _ c: Char, _ p: Prop) -> Bool {
        guard p.kind == .taser, p.heldBy == 0, c.isGuard, c.cb.noTaser else { return false }
        w.props.removeAll { $0 === p }
        c.cb.noTaser = false
        w.emit(.pickup, a: c.id, pos: p.pos, value: Int32(p.id))
        if RolePerks.canUse(c.role, .taser) {
            c.weapon = .taser
            c.setAct(.draw)
            c.actT = 0
            w.emit(.draw, a: c.id, pos: c.pos, value: Int32(WeaponKind.taser.rawValue))
        }
        return true
    }

    // MARK: - FIRE / RELOAD

    static func fire(_ w: World, _ c: Char, eye: V3, yaw: Float, pitch: Float) {
        guard c.pose == .stand || c.pose == .ride, !c.remove else { return }
        switch c.weapon {
        case .taser: fireTaser(w, c, eye: eye, yaw: yaw, pitch: pitch)
        case .pistol: firePistol(w, c, eye: eye, yaw: yaw, pitch: pitch)
        case .hands: break
        }
    }

    static func reload(_ w: World, _ c: Char) {
        guard c.pose == .stand || c.pose == .ride, c.cb.reloadT <= 0 else { return }
        switch c.weapon {
        case .taser:
            guard !c.cb.noTaser, c.cb.taserAmmo < Tune.taserCartridges else { return }
            startReload(w, c, .taser)
        case .pistol:
            guard c.cb.rounds < Tune.pistolRounds else { return }
            startReload(w, c, .pistol)
        case .hands:
            break
        }
    }

    private static func startReload(_ w: World, _ c: Char, _ k: WeaponKind) {
        c.cb.reloadKind = k
        c.cb.reloadFor = k == .taser ? Tune.taserReloadTime : Tune.pistolReloadTime
        c.cb.reloadT = c.cb.reloadFor
        if c.pose == .stand && c.weapon == k { c.setAct(.reload) }
        if k == .taser {
            if c.cb.wired != 0 { wiresOff(w, c) }      // swapping cartridges pulls the wires
        } else {
            w.emit(.gunReload, a: c.id, pos: c.pos)
        }
    }

    /// Per-guard timers (Combat.tick): reloads, the gun cooldown, taser wires.
    static func tickChar(_ w: World, _ c: Char, dt: Float) {
        if c.cb.gunCD > 0 { c.cb.gunCD -= dt }
        if c.cb.reloadT > 0 {
            if (c.cb.reloadKind == .taser && c.weapon != .taser && c.weapon != .hands) || c.pose == .down || c.pose == .tased {
                c.cb.reloadT = 0
            } else {
                c.cb.reloadT -= dt
                if c.cb.reloadT <= 0 {
                    c.cb.reloadT = 0
                    if c.cb.reloadKind == .taser {
                        c.cb.taserAmmo = Tune.taserCartridges
                        w.emit(.taserReload, a: c.id, pos: c.pos, value: Int32(c.cb.taserAmmo))
                    } else {
                        c.cb.rounds = Tune.pistolRounds
                    }
                    if c.act == .reload { c.setAct(.none) }
                }
            }
        }
        if c.cb.wired != 0 {
            c.cb.wiredT += dt
            if let v = w.char(c.cb.wired), wiresOK(w, c, v) {
                v.flags.insert(.shocked)
                v.cb.shooter = c.id
            } else {
                wiresOff(w, c)
            }
        }
        // butterfingers: a coworker carrying my dropped taser hands it back; if it's gone, a spare from the office
        if c.cb.noTaser && (w.tick &+ UInt32(truncatingIfNeeded: max(0, c.slot))) % 8 == 0 { taserBack(w, c) }
        // bots reload an empty taser by themselves (players press RELOAD)
        if c.cb.taserAmmo == 0 && c.cb.reloadT <= 0 && !c.cb.noTaser && c.weapon != .pistol && !w.isHuman(slot: c.slot)
            && (c.pose == .stand || c.pose == .ride) {
            startReload(w, c, .taser)
        }
    }

    private static func taserBack(_ w: World, _ c: Char) {
        var any = false
        for p in w.props where p.kind == .taser {
            any = true
            if p.heldBy != 0 && p.heldBy != c.id && dist2(p.pos, c.pos) < 1.8 && abs(p.pos.y - c.pos.y) < 2.5 {
                p.heldBy = 0
                pickUpTaser(w, c, p)
                return
            }
        }
        if !any { c.cb.noTaser = false }
    }

    /// Probe flights in the air (Combat.tick, once per tick).
    static func tickWorld(_ w: World, dt: Float) {
        if w.combat.probes.isEmpty { return }
        var i = 0
        while i < w.combat.probes.count {
            w.combat.probes[i].t -= dt
            if w.combat.probes[i].t <= 0 {
                let s = w.combat.probes[i]
                w.combat.probes.remove(at: i)
                land(w, s)
            } else {
                i += 1
            }
        }
    }

    // MARK: - taser

    /// Probe direction i (0 = upper, 1 = lower) for a shot along yaw/pitch: the X2 fires the second probe ~8 deg
    /// below the first (newbies wider), each with a little random error. `jitter` = (dPitch, dYaw) in -1...1.
    static func probeDir(yaw: Float, pitch: Float, index: Int, spreadMul: Float, jitter: V2) -> V3 {
        let half = Tune.taserSpread * spreadMul * 0.5
        let dp = (index == 0 ? half : -half) + jitter.x * Tune.probeJitter
        return lookDir(yaw: yaw + jitter.y * Tune.probeJitter * 0.7, pitch: pitch + dp)
    }

    /// FIRE with the taser: re-cycle while wired, drive-stun up close, else two probes (1 cartridge).
    @discardableResult
    static func fireTaser(_ w: World, _ c: Char, eye: V3, yaw: Float, pitch: Float) -> Bool {
        guard c.cb.taserCD <= 0, !c.cb.noTaser, c.cb.reloadT <= 0 else { return false }
        // wires still in someone: another 5 s cycle, no cartridge
        if c.cb.wired != 0, let v = w.char(c.cb.wired), wiresOK(w, c, v) {
            c.cb.taserCD = 0.5
            c.setAct(.taser)
            c.actT = 0
            cycle(w, c, v)
            return true
        }
        // drive-stun: pressed against someone (< 1 m)
        if let v = Combat.findTarget(w, from: c, eye: eye, yaw: yaw, range: Tune.driveStunRange, cone: 0.8,
                                     ok: { !$0.arch.isChild && $0.pose != .down }),
           dist2(v.pos, c.pos) <= Tune.driveStunRange + 0.2 {
            c.cb.taserCD = 0.6
            c.setAct(.driveStun)
            c.actT = 0
            driveStun(w, c, v)
            return true
        }
        guard c.cb.taserAmmo > 0 else {
            c.cb.taserCD = 0.3
            w.emit(.taserEmpty, a: c.id, pos: c.pos)
            return false
        }
        if fumbleRoll(w, c) { fumble(w, c); return false }
        c.cb.taserAmmo -= 1
        c.cb.taserCD = Tune.taserFireCD
        c.setAct(.taser)
        c.actT = 0
        let mul = c.isGuard ? RolePerks.taserSpreadMul(c.role) : 1
        let muzzle = muzzlePos(c, eye: eye, yaw: yaw, pitch: pitch)
        var shot = ProbeShot()
        shot.shooter = c.id
        var flight: Float = 0
        for i in 0..<2 {
            let j = V2(w.rng.range(-1, 1), w.rng.range(-1, 1))
            let d = probeDir(yaw: yaw, pitch: pitch, index: i, spreadMul: mul, jitter: j)
            let (hit, t) = probeRay(w, c, eye, d, maxRange: Tune.taserMaxRange)
            let end = eye + d * t
            if i == 0 { shot.hit0 = hit?.id ?? 0; shot.end0 = end } else { shot.hit1 = hit?.id ?? 0; shot.end1 = end }
            flight = max(flight, t / Tune.probeSpeed)
            w.emit(.taserProbe, a: c.id, b: hit?.id ?? 0, pos: muzzle, vec: end, value: Int32(i))
        }
        shot.t = max(flight, 0.001)
        w.combat.probes.append(shot)
        return true
    }

    /// Where the gun is (first person: right hand, a bit below the eye).
    static func muzzlePos(_ c: Char, eye: V3, yaw: Float, pitch: Float) -> V3 {
        let r = right2(yaw)
        return eye + lookDir(yaw: yaw, pitch: pitch) * 0.45 + V3(r.x * 0.18, -0.22, r.y * 0.18)
    }

    /// First body along a probe / bullet ray (walls block). Kids are never hit; lying bodies are low spheres.
    static func probeRay(_ w: World, _ c: Char, _ eye: V3, _ d: V3, maxRange: Float) -> (Char?, Float) {
        var bestT = maxRange
        if let wall = Combat.lineHit(w, from: eye, to: eye + d * maxRange) { bestT = simd_length(wall - eye) }
        var found: Char? = nil
        for o in w.chars {
            if o === c || o.remove || o.pose == .gone || o.arch.isChild || o.heldBy == c.id { continue }
            if abs(o.pos.y - eye.y) > 4.5 { continue }
            let rel = o.pos - eye
            let along = simd_dot(rel, d)
            if along < -0.6 || along > bestT + 1.0 { continue }
            let s = Combat.bodyScale(o)
            var t: Float? = nil
            switch o.pose {
            case .down, .pinned, .pinning, .sideBottom, .mountBottom, .backBottom, .sideTop, .mountTop, .backTop:
                t = Combat.rayHitSphere(eye, d, o.pos + V3(0, 0.25, 0), 0.5)
            default:
                for (h, r) in Weapons.bodySpheres {
                    if let tt = Combat.rayHitSphere(eye, d, o.pos + V3(0, h * s, 0), r * s) { t = min(t ?? tt, tt) }
                }
            }
            if let tt = t, tt < bestT { bestT = tt; found = o }
        }
        return (found, bestT)
    }

    /// Standing body for probes / bullets: (height, radius) from the feet up to the head (1.75 m).
    static let bodySpheres: [(Float, Float)] = [(0.28, 0.2), (0.68, 0.21), (1.08, 0.23), (1.42, 0.21), (1.66, 0.13)]

    /// Both probes have landed: both in one person = lockup (wires stay on); one = a flinch.
    private static func land(_ w: World, _ s: ProbeShot) {
        guard let c = w.char(s.shooter) else { return }
        if s.hit0 != 0 && s.hit0 == s.hit1, let v = w.char(s.hit0), !v.remove, v.pose != .gone {
            if c.cb.wired != 0 && c.cb.wired != v.id { wiresOff(w, c) }
            Combat.tase(w, v, by: c)
            if v.arch.isMonster { return }
            c.cb.wired = v.id
            c.cb.wiredT = 0
            c.cb.cycles = 1
            v.cb.shooter = c.id
            w.emit(.taserWires, a: c.id, b: v.id, pos: v.pos + V3(0, 1, 0), value: 1)
            w.emit(.taserCycle, a: c.id, b: v.id, pos: v.pos + V3(0, 1, 0), value: 1)
            return
        }
        // one probe (or two different people): no circuit, just a flinch
        for id in [s.hit0, s.hit1] where id != 0 {
            guard let v = w.char(id), !v.remove else { continue }
            if v.arch.isMonster { continue }
            Combat.stagger(w, v, by: c, time: Tune.flinchTime, act: .hitBody)
            Combat.harm(w, c, v)
            if s.hit0 == s.hit1 { break }
        }
    }

    /// FIRE again while wired: another full cycle (works on someone already on the floor too).
    private static func cycle(_ w: World, _ c: Char, _ v: Char) {
        c.cb.cycles += 1
        switch v.pose {
        case .tased:
            v.poseT = 0
        case .down:
            v.cb.downTime = max(v.cb.downTime, v.poseT + Tune.taserCycleTime + 0.5)
            v.flags.insert(.shocked)
            v.setAct(.none)
            w.emit(.tased, a: v.id, b: c.id, pos: v.pos + V3(0, 0.4, 0))
        default:
            Combat.tase(w, v, by: c)
        }
        w.emit(.taserCycle, a: c.id, b: v.id, pos: v.pos + V3(0, 1, 0), value: Int32(c.cb.cycles))
    }

    static func wiresOK(_ w: World, _ c: Char, _ v: Char) -> Bool {
        guard c.weapon == .taser, !c.cb.noTaser, c.cb.wiredT < Tune.taserWireLife, !c.remove, !v.remove else { return false }
        switch c.pose {
        case .stand, .ride, .stagger: break
        default: return false
        }
        switch v.pose {
        case .gone, .cuffed, .ride, .held: return false
        default: break
        }
        return simd_length(v.pos - c.pos) <= Tune.taserWireMax
    }

    static func wiresOff(_ w: World, _ c: Char) {
        let id = c.cb.wired
        c.cb.wired = 0
        c.cb.cycles = 0
        c.cb.wiredT = 0
        guard let v = w.char(id) else { return }
        if v.cb.shooter == c.id { v.cb.shooter = 0 }
        if v.pose != .tased { v.flags.remove(.shocked) }
        w.emit(.taserWires, a: c.id, b: v.id, pos: v.pos + V3(0, 1, 0), value: 0)
    }

    private static func driveStun(_ w: World, _ c: Char, _ v: Char) {
        w.emit(.driveStun, a: c.id, b: v.id, pos: v.pos + V3(0, 1.1 * Combat.bodyScale(v), 0))
        if v.arch.isMonster { return }
        v.cb.daze += 1
        v.cb.dazeT = Tune.dazeWindow
        if v.cb.daze >= Tune.koDazeAt {
            v.cb.daze = 0
            let f = fwd(c.yaw)
            Combat.knockCore(w, v, by: c, impulse: V3(f.x * 2.5, 2.2, f.z * 2.5), time: Tune.knockTime, stat: true)
        } else {
            Combat.stagger(w, v, by: c, time: Tune.staggerTime + 0.25, act: .hitBody)
        }
        Combat.harm(w, c, v)
    }

    // MARK: - pistol (training rounds)

    @discardableResult
    static func firePistol(_ w: World, _ c: Char, eye: V3, yaw: Float, pitch: Float) -> Bool {
        guard c.cb.gunCD <= 0, c.cb.reloadT <= 0 else { return false }
        guard c.cb.rounds > 0 else {
            c.cb.gunCD = 0.25
            w.emit(.dryFire, a: c.id, pos: c.pos)
            return false
        }
        c.cb.rounds -= 1
        c.cb.gunCD = Tune.pistolCooldown
        c.setAct(.shoot)
        c.actT = 0
        w.combat.shotsFired += 1
        Combat.bumpStat(w, c, \.shots)
        let d = lookDir(yaw: yaw + w.rng.range(-1, 1) * Tune.pistolSpread, pitch: pitch + w.rng.range(-1, 1) * Tune.pistolSpread)
        let (hit, t) = probeRay(w, c, eye, d, maxRange: Tune.pistolRange)
        let end = eye + d * t
        w.emit(.gunshot, a: c.id, b: hit?.id ?? 0, pos: muzzlePos(c, eye: eye, yaw: yaw, pitch: pitch), vec: end)
        w.emit(.panic, a: c.id, pos: c.pos, value: Int32(Tune.panicRadius))
        if let v = hit { shot(w, c, v, d) }
        return true
    }

    /// Violent suspects can be shot without a complaint (no style points either).
    static func isViolent(_ w: World, _ v: Char) -> Bool {
        switch v.arch {
        case .brawler, .smasher, .mascot, .santa, .monster: return true
        default: break
        }
        if v.flags.contains(.suspect), v.inc != 0, let i = w.incident(v.inc) {
            switch i.kind {
            case .fight, .santaBrawl, .kiddieRider, .smasher, .mascot: return true
            default: break
            }
        }
        return false
    }

    private static func shot(_ w: World, _ c: Char, _ v: Char, _ d: V3) {
        if v.arch.isMonster {
            Combat.stagger(w, v, by: c, time: Tune.monsterStagger, act: .hitBig)
            w.emit(.monsterHit, a: v.id, b: c.id, pos: v.pos + V3(0, 1.8, 0), value: 1)
            return
        }
        let f = simd_normalize(V3(d.x, 0, d.z) + V3(0.0001, 0, 0))
        Combat.knockCore(w, v, by: c, impulse: f * 4.2 + V3(0, 2.2, 0), time: Tune.pistolDown, stat: true)
        w.popup("pop.trainingRound", at: v.pos, style: 3)
        if !v.isGuard && hashf(v.seed, w.tick) < 0.55 { w.bark(v, "bark.cbShot") }
        guard c.isGuard else { return }
        if v.isGuard {
            if v.cb.hitReact <= 0 { w.emit(.friendlyFire, a: c.id, b: v.id, pos: v.pos); v.cb.hitReact = 1 }
            Combat.complainWithReason(w, c, v, "pop.shotCoworker", big: true)
        } else if v.arch.isInnocent && !v.flags.contains(.suspect) {
            Combat.complainWithReason(w, c, v, "pop.shotInnocent", big: true)
        } else if !isViolent(w, v) {
            Combat.complainWithReason(w, c, v, "pop.excessiveForce", big: false)
            if v.cb.complaintAt == w.time { Shift.addPoints(w, slot: c.slot, Tune.pointsExcessive, "pop.excessiveForce", at: v.pos) }
        }
    }

    // MARK: - HUD

    /// HUD / FX state for a guard slot (WorldSnapshot.gear).
    static func gear(_ w: World, slot: Int) -> GuardGear {
        var g = GuardGear()
        guard let c = w.guardChar(slot: slot) else { return g }
        g.weapon = c.weapon
        g.cartridges = c.cb.noTaser ? 0 : UInt8(clamping: c.cb.taserAmmo)
        g.rounds = RolePerks.canUse(c.role, .pistol) ? UInt8(clamping: c.cb.rounds) : 0
        g.reload = c.cb.reloadT > 0 && c.cb.reloadFor > 0 ? saturate(1 - c.cb.reloadT / c.cb.reloadFor) : 0
        g.wired = c.cb.wired
        return g
    }
}
