import Foundation
import simd

// Option provider: what the fight buttons are right now, from the snapshot (same on every phone).
//   held / grappled underneath / being choked   -> WIGGLE only (slot .wiggle)
//   clinch (top)        -> fan KNEE / TAKEDOWN / THROW / SUPLEX, primary RELEASE
//   side control (top)  -> fan MOUNT / TAKE BACK / RELEASE, primary CUFF
//   mount (top)         -> fan GROUND & POUND / ARMBAR / TAKE BACK / RELEASE, primary CUFF
//   back (top)          -> fan CHOKE / RELEASE, primary CUFF (the bottom out cold: CUFF + RELEASE)
//   armbar (pinning)    -> fan RELEASE
//   standing, hands, a person within Tune.strikeRange in front (kids never):
//                          fan [NEXT combo move or JAB] [CROSS / HOOK / UPPERCUT] [BLOCK (hold)] [CLINCH <= 1.3 m |
//                          TAKEDOWN | TACKLE when sprinting]
//   sprinting toward a person within Tune.tackleOptionRange in front: TACKLE
//   always on foot / riding: the small WEAPON toggle; with a weapon drawn: FIRE (ammo pips, reload ring) + RELOAD.
// The NEXT combo move glows for Tune.comboWindow after the previous one (Moves.next). The host re-validates every press.

extension ActionOptions {
    /// Prio of RELEASE as a primary (loses to CUFF / ARMBAR).
    static let releasePrio = 20

    static func combatOptions(_ x: OptionInput, _ out: inout [ActionOption]) {
        let me = x.me
        // underneath / held / being choked: WIGGLE only
        if me.pose == .held || me.pose.isGrappleBottom {
            out.append(ActionOption(kind: .wiggle, label: "WIGGLE", icon: "arrow.left.and.right", slot: .wiggle, prio: 100))
            return
        }
        switch me.pose {
        case .clinch, .takedown, .sideTop, .mountTop, .backTop, .pinning:
            grappleOptions(x, &out)
            return
        case .stand, .ride:
            break
        default:
            return
        }
        // the patrol car's driver has his hands on the wheel (passengers keep WEAPON / FIRE)
        if me.veh != 0, let v = x.snap.veh(me.veh), v.kind == .patrolCar, v.driver == me.id { return }
        weaponOptions(x, &out)
        guard me.pose == .stand, me.hold == 0, me.veh == 0 else { return }
        standingOptions(x, &out)
    }

    // MARK: - weapon

    private static func weaponOptions(_ x: OptionInput, _ out: inout [ActionOption]) {
        let w = x.gear.weapon
        let label: String, icon: String
        switch w {
        case .hands: label = "HANDS"; icon = "hand.raised.fill"
        case .taser: label = "TASER"; icon = "bolt.fill"
        case .pistol: label = "PISTOL"; icon = "scope"
        }
        out.append(ActionOption(kind: .weapon, arg: -1, label: label, icon: icon, slot: .weapon))
        guard w != .hands else { return }
        let count = Int(w == .taser ? x.gear.cartridges : x.gear.rounds)
        let maxN = w == .taser ? Tune.taserCartridges : Tune.pistolRounds
        let wired = w == .taser && x.gear.wired != 0
        var f = ActionOption(kind: .fire, label: wired ? "ZAP" : "FIRE", icon: w == .taser ? "bolt.fill" : "scope", slot: .fire, prio: 100)
        f.count = count
        f.countMax = maxN
        f.cooldown = x.gear.reload
        if wired, let v = x.snap.char(x.gear.wired) { f.target = v.id; f.pos = v.pos }
        out.append(f)
        if count < maxN && x.gear.reload <= 0 {
            var r = ActionOption(kind: .reload, label: "RELOAD", icon: "arrow.triangle.2.circlepath", slot: .fire, prio: count == 0 ? 60 : 40)
            r.count = count
            r.countMax = maxN
            out.append(r)
        }
    }

    // MARK: - standing

    private static func moveOption(_ m: MoveKind, target: CharSnap?, prio: Int, next: MoveKind?) -> ActionOption {
        let inf = Moves.info(m)
        var o = ActionOption(kind: .move, move: m, target: target?.id ?? 0, label: inf.label, icon: inf.icon, slot: .fan, prio: prio)
        if let t = target { o.pos = t.pos }
        if next == m { o.next = true; o.prio = max(o.prio, 50) }
        return o
    }

    private static func standingOptions(_ x: OptionInput, _ out: inout [ActionOption]) {
        let me = x.me
        // the person in front (nearest + most centered)
        var best: CharSnap? = nil
        var bestScore = Float.greatestFiniteMagnitude
        var bestD: Float = 99
        for c in x.snap.chars where c.id != me.id && !c.arch.isChild {
            guard c.pose == .stand || c.pose == .stagger else { continue }
            if abs(c.pos.y - me.pos.y) > 1.5 { continue }
            let d = dist2(c.pos, me.pos)
            if d >= Tune.tackleOptionRange { continue }
            let rel = abs(wrapAngle(yawOf(V2(c.pos.x - me.pos.x, c.pos.z - me.pos.z)) - x.yaw))
            if rel > (d < 1.0 ? 1.6 : (d <= Tune.strikeRange ? 0.75 : 0.5)) { continue }
            let score = d + rel * 1.5
            if score < bestScore { bestScore = score; best = c; bestD = d }
        }
        guard let t = best else { return }
        let sprint = x.sprinting || x.speed > 5
        let next: MoveKind? = x.lastMoveAge < Tune.comboWindow ? Moves.next(after: x.lastMove) : nil
        if bestD <= Tune.strikeRange && x.gear.weapon == .hands {
            // 1: the NEXT combo move (or JAB), 2: a power shot, 3: BLOCK, 4: CLINCH / TAKEDOWN / TACKLE
            let strikes: Set<MoveKind> = [.jab, .cross, .hook, .uppercut, .body]
            let first: MoveKind = (next.map { strikes.contains($0) } ?? false) ? (next ?? .jab) : .jab
            let power: MoveKind = [MoveKind.cross, .hook, .uppercut].first { $0 != first } ?? .cross
            out.append(moveOption(first, target: t, prio: 40, next: next))
            out.append(moveOption(power, target: t, prio: 35, next: next))
            var b = moveOption(.block, target: t, prio: 30, next: nil)
            b.hold = true
            b.holdKey = .block
            out.append(b)
            if sprint && bestD > 1.0 {
                out.append(moveOption(.tackle, target: t, prio: 45, next: nil))
            } else if bestD <= Tune.clinchRange {
                out.append(moveOption(.clinch, target: t, prio: 25, next: next))
            } else {
                out.append(moveOption(.takedown, target: t, prio: 25, next: next))
            }
        } else if sprint && bestD > 1.0 {
            out.append(moveOption(.tackle, target: t, prio: 45, next: nil))
        }
    }

    // MARK: - grapples (top side)

    private static func grappleOptions(_ x: OptionInput, _ out: inout [ActionOption]) {
        let me = x.me
        let p = x.snap.char(me.partner)
        let next: MoveKind? = x.lastMoveAge < Tune.comboWindow ? Moves.next(after: x.lastMove) : nil
        let out0 = out.count
        func release(_ slot: OptionSlot, _ prio: Int) {
            out.append(ActionOption(kind: .move, move: .release, target: p?.id ?? 0, label: "RELEASE",
                                    icon: Moves.info(.release).icon, slot: slot, prio: prio))
        }
        func cuff() {
            guard let v = p, v.arch.isCuffable, !v.arch.isChild, v.pose != .cuffed else { return }
            var o = ActionOption(kind: .move, move: .cuff, target: v.id, label: "CUFF", icon: Moves.info(.cuff).icon,
                                 slot: .primary, prio: Prio.cuff)
            o.pos = v.pos
            out.append(o)
        }
        let ko = p?.pose == .down     // the bottom is out cold (KO / choked out): only CUFF or let go
        switch me.pose {
        case .clinch:
            out.append(moveOption(.knee, target: p, prio: 40, next: next))
            out.append(moveOption(.takedown, target: p, prio: 35, next: next))
            out.append(ActionOption(kind: .grab, label: "THROW", icon: "figure.disc.sports", slot: .fan, prio: 30))
            out.append(ActionOption(kind: .suplex, label: "SUPLEX", icon: "figure.gymnastics", slot: .fan, prio: 25))
            release(.primary, releasePrio)
        case .takedown:
            break       // driving through the double-leg (1.1 s)
        case .sideTop:
            if !ko {
                out.append(moveOption(.mount, target: p, prio: 40, next: next))
                out.append(moveOption(.takeBack, target: p, prio: 35, next: next))
            }
            release(.fan, 20)
            cuff()
        case .mountTop:
            if !ko {
                out.append(moveOption(.groundPound, target: p, prio: 40, next: next))
                if p?.pose == .mountBottom { out.append(moveOption(.armbar, target: p, prio: 35, next: next)) }
                out.append(moveOption(.takeBack, target: p, prio: 30, next: next))
            }
            release(.fan, 20)
            cuff()
        case .backTop:
            if !ko { out.append(moveOption(.choke, target: p, prio: 40, next: next)) }
            release(.fan, 20)
            cuff()
        case .pinning:
            release(.fan, 20)
        default:
            break
        }
        // aim markers on the partner
        if let v = p { for i in out0..<out.count where out[i].pos == .zero { out[i].pos = v.pos } }
    }
}
