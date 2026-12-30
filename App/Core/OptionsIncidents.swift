import Foundation
import simd

// Option provider: INTERVIEW (involved people + witnesses of an investigation, the massage-chair hog, the escalator
// proposal), CCTV (security office desk while an investigation is open), LOCK (exits during LOCKUP), SEARCH (store
// sweep during LOCKUP: only the stores with a straggler hiding inside). All PRIMARY options with the priorities in
// ActionOptions.Prio. ACCUSE and the question chips live in the HUD's interview panel (ActionKind.accuse / .ask).
// Same answer on every phone (snapshot + Mall only); the host re-validates.

extension ActionOptions {
    static func incidentOptions(_ x: OptionInput, _ out: inout [ActionOption]) {
        let me = x.me
        guard me.pose == .stand, me.veh == 0 else { return }
        let snap = x.snap
        let mall = x.mall
        let myLevel = Int(me.level)

        // INTERVIEW: nearest person who has something to say
        var talkTo: CharSnap? = nil
        var talkLabel = "INTERVIEW"
        var bd = Tune.interviewRange
        for c in snap.chars where c.id != me.id && c.pose != .gone && c.inc != 0 {
            if Int(c.level) != myLevel || abs(c.pos.y - me.pos.y) > 2 { continue }
            let d = dist2(c.pos, me.pos)
            if d >= bd { continue }
            guard let label = interviewLabel(snap, c) else { continue }
            bd = d; talkTo = c; talkLabel = label
        }
        if let c = talkTo {
            var o = ActionOption(kind: .context, ctx: .interview, target: c.id, label: talkLabel, icon: icon(.interview), slot: .primary)
            o.prio = Prio.interview
            o.pos = c.pos
            out.append(o)
        }

        // CCTV at the security office desk while a case is open (newest case without the footage first)
        if myLevel == 0, let desk = MallLot.cctvDesk(mall), dist2(desk, me.pos) < Tune.cctvRange {
            var best: IncSnap? = nil
            for i in snap.incs where i.state == .active && i.flags.contains(.investigate) && !i.clues.contains(.cctv) {
                if best == nil || i.id > (best?.id ?? 0) { best = i }
            }
            if let i = best {
                var o = ActionOption(kind: .context, ctx: .cctv, target: i.id, label: "CCTV", icon: icon(.cctv), slot: .primary)
                o.prio = Prio.cctv
                o.pos = desk
                out.append(o)
            }
        }

        guard snap.team.phase == .lockup, myLevel == 0 || snapHasHider(snap, level: myLevel) else { return }
        // LOCK the exit I'm standing at
        if myLevel == 0 {
            for (i, _) in mall.exits.enumerated() where i < 8 && snap.team.exitsLocked & (1 << UInt8(i)) == 0 {
                let s = MallLot.lockSpot(mall, i)
                if dist2(s, me.pos) < 2.6 {
                    var o = ActionOption(kind: .context, ctx: .lock, target: UInt16(i), label: "LOCK", icon: icon(.lock), slot: .primary)
                    o.prio = Prio.lock
                    o.pos = s
                    out.append(o)
                    break
                }
            }
        }
        // SEARCH a flagged store (a straggler is hiding inside) from its door
        for c in snap.chars where c.flags.contains(.hiding) && Int(c.level) == myLevel {
            guard let si = mall.storeAt(xz(c.pos), level: myLevel), si < mall.stores.count else { continue }
            let s = mall.stores[si]
            let near = min(simd_length(s.doorOut - xz(me.pos)), simd_length(s.doorIn - xz(me.pos)))
            if near < 2.8 {
                var o = ActionOption(kind: .context, ctx: .search, target: UInt16(si), label: "SEARCH", icon: icon(.search), slot: .primary)
                o.prio = Prio.search
                o.pos = v3(s.doorIn, s.y)
                out.append(o)
                break
            }
        }
    }

    private static func snapHasHider(_ snap: WorldSnapshot, level: Int) -> Bool {
        for c in snap.chars where c.flags.contains(.hiding) && Int(c.level) == level { return true }
        return false
    }

    /// The button label for talking to this person, or nil if there's nothing to talk about.
    static func interviewLabel(_ snap: WorldSnapshot, _ c: CharSnap) -> String? {
        guard let i = snap.inc(c.inc), i.state == .active else { return nil }
        switch i.kind {
        case .massageHog:
            return i.suspects.first == c.id && c.pose == .sit ? "ASK NICELY" : nil
        case .proposal:
            return i.suspects.contains(c.id) ? "WRAP IT UP" : nil
        default:
            guard i.flags.contains(.investigate) else { return nil }
            if c.flags.contains(.involved) || c.flags.contains(.witness) { return "INTERVIEW" }
            return nil
        }
    }
}
