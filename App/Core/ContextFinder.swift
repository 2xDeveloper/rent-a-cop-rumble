import Foundation
import simd

// Decides what the context button does right now for a guard, from the snapshot (works the same on every phone).
// The HUD shows `label`; on press the phone sends PlayerAction(kind: .context, ctx: kind, target: target) and the
// host validates with the same rules.
//
// Priority: GET OFF > CUFF > HELP > ARMBAR > RIDE > PICK UP > FIX/SCRUB/MOP/TRASH > DROP.
// Targets: CUFF/ARMBAR/HELP = char id, GET OFF/RIDE = vehicle id, PICK UP = prop id, FIX on a broken incident = incident
// id, MOP/SCRUB on a decal = decal id, personal task buttons = 0.

struct ContextChoice: Equatable {
    var kind: ContextKind
    var target: UInt16          // char / vehicle / incident / decal / prop id (depends on kind)
    var label: String           // "CUFF", "ARMBAR", "RIDE", "GET OFF", "FIX", "SCRUB", "MOP", "HELP", "PICK UP"...
    var pos: V3
}

enum ContextFinder {
    static func find(snap: WorldSnapshot, mall: Mall, me: CharSnap, eye: V3, yaw: Float, pitch: Float) -> ContextChoice? {
        _ = (mall, pitch)
        // 1. riding: GET OFF
        if me.pose == .ride || me.veh != 0 {
            if me.veh != 0 { return ContextChoice(kind: .getOff, target: UInt16(me.veh), label: "GET OFF", pos: me.pos) }
        }
        guard me.pose == .stand else { return nil }
        // holding someone: buttons are throw / suplex, no context
        if me.hold != 0, let h = snap.char(me.hold), h.heldBy == me.id { return nil }

        let myLevel = Int(me.level)
        // 2. CUFF: a downed suspect in front within 2 m. 4. ARMBAR: any downed non-kid within 1.8 m.
        var cuffT: CharSnap? = nil, cuffD: Float = 2.0
        var armT: CharSnap? = nil, armD: Float = 1.8
        var helpT: CharSnap? = nil, helpD: Float = 2.5
        for c in snap.chars where c.id != me.id {
            if abs(c.pos.y - me.pos.y) > 2.0 { continue }
            let d = dist2(c.pos, me.pos)
            if d > 2.6 { continue }
            switch c.pose {
            case .down, .tased, .pinned:
                guard c.heldBy == 0 else { continue }
                let infront = d < 1.0 || abs(wrapAngle(yawOf(V2(c.pos.x - me.pos.x, c.pos.z - me.pos.z)) - yaw)) < 1.2
                if c.flags.contains(.suspect) || c.flags.contains(.subdued) {
                    if infront && d < cuffD && !isCuffed(c) && combatCuffOK(c) { cuffD = d; cuffT = c }
                }
                if c.pose != .pinned && !c.arch.isChild && !c.flags.contains(.subdued) && d < armD && infront && combatArmbarOK(c) { armD = d; armT = c }
            case .stand, .stagger:
                if c.arch == .kid && (c.flags.contains(.suspect) || helpKid(snap, c)) && !c.flags.contains(.following) && d < helpD {
                    helpD = d; helpT = c
                }
            default: break
            }
        }
        if let c = cuffT { return ContextChoice(kind: .cuff, target: c.id, label: "CUFF", pos: c.pos) }
        if let c = helpT { return ContextChoice(kind: .help, target: c.id, label: "HELP", pos: c.pos) }
        if let c = armT { return ContextChoice(kind: .armbar, target: c.id, label: "ARMBAR", pos: c.pos) }

        // 5. RIDE a free seat within 2.2 m
        var rideV: VehSnap? = nil
        var rideD: Float = 2.2
        for v in snap.vehs {
            if abs(v.pos.y - me.pos.y) > 2.5 { continue }
            let d = v.kind == .patrolCar ? MallCar.enterDistance(v, me.pos) : dist2(v.pos, me.pos)   // car body reach
            if d >= rideD { continue }
            let free = v.driver == 0 || (v.kind == .cart && v.riders.count < 3) || (v.kind == .patrolCar && MallCar.hasFreeSeat(v))
            if free { rideD = d; rideV = v }
        }
        if let v = rideV {
            let label = v.kind == .patrolCar && v.driver == 0 ? "DRIVE" : "RIDE"     // patrol car
            return ContextChoice(kind: .ride, target: UInt16(v.id), label: label, pos: v.pos)
        }

        // 6. PICK UP a prop within 1.5 m (unless my hands are full)
        var carrying = false
        for p in snap.props where p.heldBy == me.id { carrying = true; break }
        if !carrying {
            var best: PropSnap? = nil
            var bestD: Float = 1.5
            for p in snap.props where p.heldBy == 0 && Int(p.level) == myLevel {
                let d = dist2(p.pos, me.pos)
                if d < bestD && abs(p.pos.y - me.pos.y) < 2.0 { bestD = d; best = p }
            }
            if let p = best { return ContextChoice(kind: .pickUp, target: p.id, label: "PICK UP", pos: p.pos) }
        }

        // 7. my personal task, then incident targets
        for t in snap.tasks where Int(t.slot) == me.slot && Int(t.level) == myLevel {
            let kind: ContextKind
            let label: String
            switch t.kind {
            case .fix: kind = .fix; label = "FIX"
            case .mop: kind = .mop; label = "MOP"
            case .scrub: kind = .scrub; label = "SCRUB"
            case .trash: kind = .trash; label = "TRASH"
            default: continue
            }
            if dist2(t.target, me.pos) <= 2.0 && abs(t.target.y - me.pos.y) < 2.5 {
                return ContextChoice(kind: kind, target: 0, label: label, pos: t.target)
            }
        }
        var decal: DecalSnap? = nil
        var decalD: Float = 2.2
        for d in snap.decals where Int(d.level) == myLevel && d.amount > 0.05 {
            if d.kind != .spill && d.kind != .graffiti { continue }
            let dd = dist2(d.pos, me.pos)
            let reach = d.kind == .spill ? max(1.6, d.size * 0.5 + 0.9) : 2.4
            if dd < min(decalD, reach) && abs(d.pos.y - me.pos.y) < 3.0 { decalD = dd; decal = d }
        }
        if let d = decal {
            return d.kind == .spill
                ? ContextChoice(kind: .mop, target: d.id, label: "MOP", pos: d.pos)
                : ContextChoice(kind: .scrub, target: d.id, label: "SCRUB", pos: d.pos)
        }
        for i in snap.incs where i.state == .active && Int(i.level) == myLevel {
            // the claw machine with a kid inside (OPEN) and the breaker panel of a dark floor (BREAKER) are FIX jobs too
            let label: String
            switch i.kind {
            case .broken: label = "FIX"
            case .clawKid: label = "OPEN"
            case .lightsOut: label = "BREAKER"
            default: continue
            }
            if dist2(i.pos, me.pos) <= (i.kind == .broken ? 2.0 : 2.4) && abs(i.pos.y - me.pos.y) < 3.0 {
                return ContextChoice(kind: .fix, target: i.id, label: label, pos: i.pos)
            }
        }

        // 8. DROP what I'm carrying
        if carrying {
            return ContextChoice(kind: .drop, target: 0, label: "DROP", pos: me.pos)
        }
        return nil
    }

    /// A kid that belongs to a lost-kid style callout (lost kid, the restroom kid once found) can be helped.
    private static func helpKid(_ snap: WorldSnapshot, _ c: CharSnap) -> Bool {
        guard c.inc != 0, let i = snap.inc(c.inc), i.state == .active else { return false }
        return i.kind == .lostKid || (i.kind == .restroomCry && i.spotted)
    }

    /// Cuffed characters are on their feet (pose .cuffed), so a downed one is never already cuffed; kept for clarity.
    private static func isCuffed(_ c: CharSnap) -> Bool { c.pose == .cuffed }

    // MARK: - combat rules

    /// CUFF on a downed person: people only (never a kid, the monster, a mannequin or the raccoon), and not someone
    /// held down in a grapple (the guard on top cuffs from control; an armbar victim (.pinned) stays cuffable).
    static func combatCuffOK(_ c: CharSnap) -> Bool {
        guard c.arch.isCuffable, !c.arch.isChild else { return false }
        return c.partner == 0 || c.pose == .pinned
    }

    /// ARMBAR on a downed person: people only (no kid, monster, mannequin, raccoon), not inside someone's grapple.
    static func combatArmbarOK(_ c: CharSnap) -> Bool {
        guard c.arch.isCuffable, !c.arch.isChild else { return false }
        return c.partner == 0
    }
}
