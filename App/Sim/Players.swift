import Foundation
import simd

// Guard characters: spawn, apply client inputs (trusted positions while on their feet / driving), route button
// presses to Combat / Vehicles / tasks.
// A standing human guard's position is the phone's: the host never nudges it with a velocity (it would be lost on
// the next input); knockbacks go through a pose change (stagger / grapple / knockdown) where the host owns the body.
// Context targets: CUFF/ARMBAR = char id, RIDE = vehicle id, PICK UP = prop id, FIX on a broken incident = incident id,
// MOP/SCRUB on a decal = decal id, HELP = kid char id, personal task buttons (FIX/MOP/SCRUB/TRASH) = 0.

enum Players {
    static func setup(_ w: World) {
        for p in w.players.sorted(by: { $0.slot < $1.slot }) {
            let sp = w.mall.guardSpawns[p.slot % w.mall.guardSpawns.count]
            let c = w.spawn(.officer, at: sp.pos, level: sp.level, yaw: sp.yaw, seed: UInt32(p.slot))
            c.slot = p.slot
            c.role = p.role
            c.character = p.character
            if p.bot { c.flags.insert(.bot) }
            w.guards[p.slot] = c.id
        }
    }

    private static func sane(_ v: V3) -> Bool { v.x.isFinite && v.y.isFinite && v.z.isFinite }

    static func applyInputs(_ w: World, inputs: [Int: PlayerInput], dt: Float) {
        for (slot, inp) in inputs {
            guard let c = w.guardChar(slot: slot), w.isHuman(slot: slot) else { continue }
            if inp.pitch.isFinite { c.pitch = clampf(inp.pitch, -Tune.pitchLimit - 0.2, Tune.pitchLimit + 0.2) }
            c.held = inp.held
            switch c.pose {
            case .stand:
                if c.cb.resyncT > 0 || !sane(inp.pos) || !sane(inp.vel) || !inp.yaw.isFinite { break }
                c.pos = inp.pos
                c.vel = inp.vel
                c.yaw = inp.yaw
                c.level = max(0, min(2, Int(inp.level)))
                c.esc = Int(inp.esc)
                c.grounded = inp.grounded
                c.speed = simd_length(V2(inp.vel.x, inp.vel.z))
            case .ride:
                // only the driver's phone drives; riders are seated by Vehicles.tick
                if let v = w.vehicle(c.veh), v.driver == c.id, inp.veh == v.id, sane(inp.vehPos), inp.vehYaw.isFinite {
                    v.pos = inp.vehPos
                    v.yaw = inp.vehYaw
                    v.speed = inp.vehSpeed.isFinite ? inp.vehSpeed : 0
                    v.steer = inp.vehSteer.isFinite ? inp.vehSteer : 0
                    v.level = max(0, min(2, Int(inp.level)))
                }
            default: break
            }
        }
        _ = dt
    }

    // MARK: - button presses

    static func applyActions(_ w: World, actions: [PlayerAction]) {
        for a in actions {
            guard let c = w.guardChar(slot: Int(a.slot)), !c.remove else { continue }
            perform(w, c, a)
        }
    }

    private static func aim(_ c: Char, _ a: PlayerAction) {
        if a.yaw.isFinite { c.yaw = a.yaw }
        if a.pitch.isFinite { c.pitch = clampf(a.pitch, -Tune.pitchLimit - 0.2, Tune.pitchLimit + 0.2) }
    }

    private static func perform(_ w: World, _ c: Char, _ a: PlayerAction) {
        switch a.kind {
        case .punch, .slap:
            guard c.pose == .stand else { return }
            aim(c, a)
            Combat.punch(w, c, slap: a.kind == .slap)
        case .grab:
            if c.pose == .clinch { aim(c, a); CombatMoves.clinchThrow(w, c); return }    // THROW from the clinch
            guard c.pose == .stand else { return }
            aim(c, a)
            if Combat.holds(w, c) != nil {
                let f = fwd(a.yaw)
                let up = Tune.throwUp + max(0, a.pitch) * 5
                Combat.release(w, c, throwVel: V3(f.x * Tune.throwSpeed, up, f.z * Tune.throwSpeed))
            } else if let t = Combat.findTarget(w, from: c, eye: c.eye, yaw: c.yaw, range: Tune.grabRange, cone: 0.8,
                                                ok: { grabbable($0) }) {
                Combat.grab(w, c, target: t)
            }
        case .tackle:
            guard c.pose == .stand else { return }
            aim(c, a)
            Combat.tackle(w, c)
        case .taser:
            guard c.pose == .stand || c.pose == .ride else { return }
            aim(c, a)
            var eye = c.eye
            if sane(a.eye), simd_length(a.eye - eye) < 2.5 { eye = a.eye }
            Combat.fireTaser(w, c, eye: eye, yaw: a.yaw.isFinite ? a.yaw : c.yaw, pitch: a.pitch.isFinite ? a.pitch : c.pitch)
        case .suplex:
            aim(c, a)
            if c.pose == .clinch { CombatMoves.clinchSuplex(w, c); return }               // SUPLEX from the clinch
            Combat.suplex(w, c)
        case .context:
            context(w, c, a)
        case .wiggle:
            if c.pose.isGrappleBottom { CombatMoves.wiggle(w, c) } else { Combat.wiggle(w, c) }
        case .emote:
            guard c.cb.emoteCD <= 0 else { return }
            c.cb.emoteCD = 0.8
            w.emit(.emote, a: c.id, pos: c.pos, value: Int32(a.arg))
        case .horn:
            guard c.pose == .ride, c.veh != 0, c.cb.hornCD <= 0 else { return }
            c.cb.hornCD = 0.4
            w.emit(.horn, a: c.id, pos: c.pos, value: Int32(c.veh))
        case .cancel:
            Combat.cancelActions(w, c)
        case .jump:
            break   // local only
        // handled in the file of that system
        case .move: CombatMoves.perform(w, c, a)                    // Sim/CombatMoves.swift
        case .weapon, .fire, .reload: Weapons.perform(w, c, a)      // Sim/Weapons.swift
        case .siren: Vehicles.siren(w, c, a)                        // Sim/VehiclesCar.swift
        case .assign, .backup: Roles.perform(w, c, a)               // Sim/Roles.swift
        case .ask, .accuse: Investigate.perform(w, c, a)            // Sim/Investigate.swift
        }
    }

    private static func grabbable(_ c: Char) -> Bool {
        switch c.pose {
        case .stand, .stagger, .down, .getUp, .tased, .cuffed, .sit, .swim: return c.heldBy == 0 && c.cb.grabGrace <= 0
        default: return false
        }
    }

    private static func context(_ w: World, _ c: Char, _ a: PlayerAction) {
        switch a.ctx {
        case .none: return
        case .getOff:
            guard c.pose == .ride else { return }
            Vehicles.exit(w, c)
        case .ride:
            guard c.pose == .stand, Combat.holds(w, c) == nil,
                  let v = w.vehicle(VehID(truncatingIfNeeded: a.target)),
                  dist2(c.pos, v.pos) <= 2.9, abs(c.pos.y - v.pos.y) < 2.5 else { return }
            Vehicles.enter(w, c, v)
        case .cuff:
            if CombatMoves.isGroundTop(c.pose) { CombatMoves.start(w, c, .cuff, target: nil); return }   // from control
            guard c.pose == .stand else { return }
            if let t = w.char(CharID(truncatingIfNeeded: a.target)) {
                Combat.startCuff(w, c, target: t)
            } else if let t = nearestDowned(w, c, range: 2.0) {
                Combat.startCuff(w, c, target: t)
            }
        case .armbar:
            if c.pose == .mountTop { CombatMoves.start(w, c, .armbar, target: nil); return }        // from mount
            guard c.pose == .stand else { return }
            if let t = w.char(CharID(truncatingIfNeeded: a.target)) {
                Combat.startArmbar(w, c, target: t)
            } else if let t = nearestDowned(w, c, range: 1.8) {
                Combat.startArmbar(w, c, target: t)
            }
        case .pickUp:
            guard c.pose == .stand else { return }
            if c.cb.noTaser, let t = w.props.first(where: { $0.kind == .taser && $0.heldBy == 0 && dist2($0.pos, c.pos) < 2.4 && abs($0.pos.y - c.pos.y) < 2 }),
               a.target == 0 || t.id == PropID(truncatingIfNeeded: a.target) {
                Weapons.pickUpTaser(w, c, t)
                return
            }
            guard !w.props.contains(where: { $0.heldBy == c.id }) else { return }
            var best: Prop? = nil
            var bestD: Float = 2.0
            for p in w.props where p.heldBy == 0 && (a.target == 0 || p.id == PropID(truncatingIfNeeded: a.target)) {
                let d = dist2(p.pos, c.pos)
                if d < bestD && abs(p.pos.y - c.pos.y) < 2.0 { bestD = d; best = p }
            }
            if let p = best {
                if Weapons.pickUpTaser(w, c, p) { return }                      // a fumbled taser re-arms you
                p.heldBy = c.id
                w.emit(.pickup, a: c.id, pos: p.pos, value: Int32(p.id))
            }
        case .drop:
            guard let p = w.props.first(where: { $0.heldBy == c.id }) else { return }
            let f = fwd(c.yaw)
            var sp = V2(c.pos.x + f.x * 0.8, c.pos.z + f.z * 0.8)
            w.mall.pushOut(&sp, level: c.level, y: c.pos.y, radius: 0.2)
            p.heldBy = 0
            p.pos = V3(sp.x, c.pos.y, sp.y)
            p.level = c.level
        case .fix, .scrub, .mop, .help, .trash:
            guard c.pose == .stand else { return }
            Tasks.context(w, c, a.ctx, target: a.target)
        case .interview, .cctv:
            Investigate.context(w, c, a)
        case .lock, .search:
            Lockup.context(w, c, a)
        }
    }

    private static func nearestDowned(_ w: World, _ g: Char, range: Float) -> Char? {
        var best: Char? = nil
        var bestD = range
        for t in w.chars where t !== g && !t.remove && (t.pose == .down || t.pose == .tased || t.pose == .pinned) {
            let d = dist2(g.pos, t.pos)
            if d < bestD && abs(g.pos.y - t.pos.y) < 2.0 { bestD = d; best = t }
        }
        return best
    }
}
