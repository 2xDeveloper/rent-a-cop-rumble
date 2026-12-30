import Foundation
import simd

// Incident kinds: dispatch (begin / step / timeout / cleanup for every kind), the dispatcher table, callout
// overload SURGES and the night scheduler for the scary callouts. The kinds themselves:
//   IncidentsFunny.swift  funny callouts (claw-machine kid, massage-chair hog, escalator proposal, free-sample bandit,
//                         kiddie-car rider) + the mall-Santa brawl / dispute (-> Sim/Investigate.swift)
//   IncidentsNight.swift  night scary callouts (lights out + a figure, the mannequin that moved, crying in the restroom)
//   Lockup.swift / LockupMonster.swift   LOCKUP checklist + the parking-lot monster

extension Incidents {
    /// Callouts in the normal dispatcher rotation: minShift, weight (the basic kinds are in `Incidents.table`).
    static let specialTable: [IncKind: (Int, Float)] = [
        .clawKid: (1, 4), .massageHog: (1, 4), .sampleBandit: (1, 5),
        .proposal: (2, 4), .kiddieRider: (2, 4), .dispute: (2, 5), .santaBrawl: (3, 4),
    ]
    /// Night callouts (after Tune.nightAtClock, from shift 2): minShift, weight.
    static let scaryTable: [IncKind: (Int, Float)] = [.lightsOut: (2, 5), .mannequin: (2, 5), .restroomCry: (2, 4)]

    static func beginSpecial(_ w: World, kind: IncKind) -> Incident? {
        switch kind {
        case .clawKid: return beginClawKid(w)
        case .massageHog: return beginMassageHog(w)
        case .proposal: return beginProposal(w)
        case .sampleBandit: return beginSampleBandit(w)
        case .santaBrawl: return beginSantaBrawl(w)
        case .kiddieRider: return beginKiddieRider(w)
        case .dispute: return beginDispute(w)
        case .lightsOut: return beginLightsOut(w)
        case .mannequin: return beginMannequin(w)
        case .restroomCry: return beginRestroomCry(w)
        case .lockup: return Lockup.forceStart(w)
        case .monster: return Lockup.forceMonster(w)
        default: return nil
        }
    }

    static func stepSpecial(_ w: World, _ i: Incident, _ dt: Float) {
        switch i.kind {
        case .clawKid: stepClawKid(w, i, dt)
        case .massageHog: stepMassageHog(w, i, dt)
        case .proposal: stepProposal(w, i, dt)
        case .sampleBandit: stepSampleBandit(w, i, dt)
        case .santaBrawl: Investigate.fightStep(w, i, dt)
        case .kiddieRider: stepKiddieRider(w, i, dt)
        case .dispute: Investigate.step(w, i, dt)
        case .lightsOut: stepLightsOut(w, i, dt)
        case .mannequin: stepMannequin(w, i, dt)
        case .restroomCry: stepRestroomCry(w, i, dt)
        case .lockup: Lockup.stepChecklist(w, i, dt)
        case .monster: break                                        // LockupMonster.tick (from Lockup.tick)
        default: IK.fail(w, i)
        }
    }

    static func timeoutSpecial(_ w: World, _ i: Incident) {
        if i.flags.contains(.investigate) { Investigate.timeout(w, i); return }
        switch i.kind {
        case .lockup: Lockup.checklistTimeout(w, i); return
        case .monster: Lockup.monsterTimeout(w, i); return
        case .clawKid: IK.fail(w, i, update: "upd.clawFail")
        case .massageHog: IK.fail(w, i, update: "upd.hogFail")
        case .proposal: IK.fail(w, i, update: "upd.proposalFail")
        case .kiddieRider:
            Shift.damage(w, 60)
            IK.fail(w, i, update: "upd.kiddieFail")
        case .sampleBandit:
            Shift.stolen(w, 40)
            IK.fail(w, i)
        case .lightsOut:
            lightsBack(w, i)
            IK.fail(w, i, update: "upd.lightsFail")
        case .mannequin:
            for c in IK.suspects(w, i) where c.arch == .mannequin { IK.puff(w, c) }
            IK.fail(w, i, update: "upd.mannequinFail")
        case .restroomCry:
            IK.fail(w, i, update: "upd.restroomFail")
        case .santaBrawl:
            Shift.damage(w, 40)
            IK.fail(w, i)
        default:
            IK.fail(w, i)
        }
        for c in IK.suspects(w, i) where c.ai.script != 100 && c.ai.script != 101 {
            CalloutKit.standUp(c)
            c.flags.remove(.fleeing)
            c.flags.remove(.suspect)
            IK.send(w, c)
        }
    }

    /// Extra cleanup before the common cleanup (props, lights, witnesses, seated people).
    static func cleanupSpecial(_ w: World, _ i: Incident) {
        switch i.kind {
        case .lockup, .monster: Lockup.cleanup(w, i)
        case .santaBrawl:
            if let k = w.char(CharID(IK.get(i, "kid"))), !k.remove { IK.send(w, k) }
        case .clawKid:
            if let p = w.char(CharID(IK.get(i, "parent"))), !p.remove, p.ai.script != 100 { IK.send(w, p) }
        default: break
        }
        for c in IK.suspects(w, i) {
            CalloutKit.standUp(c)
            c.flags.remove(.involved)
            c.flags.remove(.hiding)
        }
        Investigate.releaseWitnesses(w, i)
        for key in ["tray", "car", "ring"] where i.vars[key] != nil {
            let id = PropID(clamping: Int(IK.get(i, key)))
            w.props.removeAll { $0.id == id }
        }
        if i.kind == .lightsOut { lightsBack(w, i) }
    }

    // MARK: pacing: surges ("ALL UNITS, WE'RE SLAMMED")

    /// From shift 2, every Tune.surgeEvery (+-25%) the dispatcher gets buried: 3-5 callouts over ~20 s, allowed past
    /// the normal cap by Tune.surgeExtraCap. Called by spawnTick while the mall is open.
    static func surgeTick(_ w: World, dt: Float, cap: Int) {
        guard w.team.shift >= Tune.surgeFromShift else { return }
        let every = Tune.surgeEvery[min(Tune.shiftIndex(w.team.shift), Tune.surgeEvery.count - 1)]
        guard every > 0 else { return }
        if w.aiw.surgeLeft > 0 {
            w.aiw.surgeGap -= dt
            if w.aiw.surgeGap > 0 { return }
            let active = w.incidents.filter { $0.state == .active }
            if active.count < cap + Tune.surgeExtraCap, let i = start(w, kind: pickKind(w, active: active)) {
                i.flags.insert(.surge)
                w.aiw.surgeLeft -= 1
                w.aiw.surgeGap = Tune.surgeWindow / Float(max(1, w.aiw.surgeN)) * w.rng.range(0.6, 1.3)
            } else {
                w.aiw.surgeGap = 1.5
            }
            return
        }
        if w.aiw.surgeT < 0 { w.aiw.surgeT = every * w.rng.range(0.55, 0.9) }
        w.aiw.surgeT -= dt
        if w.aiw.surgeT > 0 || w.team.clock > Tune.closingAtClock - 25 { return }
        startSurge(w)
    }

    /// Kick off a surge now (also called by the tests).
    static func startSurge(_ w: World) {
        let every = Tune.surgeEvery[min(Tune.shiftIndex(w.team.shift), Tune.surgeEvery.count - 1)]
        let n = Tune.surgeSize.lowerBound + w.rng.int(Tune.surgeSize.upperBound - Tune.surgeSize.lowerBound + 1)
        w.aiw.surgeN = n
        w.aiw.surgeLeft = n
        w.aiw.surgeGap = 0.8
        w.aiw.surgeT = max(30, every) * w.rng.range(0.75, 1.25)
        w.aiw.surges += 1
        let text = Lines.id("disp.surge")
        w.emit(.surge, value: Int32(n), text: text)
        w.emit(.radio, value: 0, text: text)
    }

    // MARK: pacing: the night (scary callouts)

    /// After 8:30 PM from shift 2: at most Tune.scaryMax scary callouts at once (also while the mall is closing).
    static func scaryTick(_ w: World, dt: Float) {
        guard w.team.shift >= 2, w.team.clock >= Tune.nightAtClock else { return }
        w.aiw.scaryT -= dt
        if w.aiw.scaryT > 0 { return }
        w.aiw.scaryT = Tune.scaryGap * w.rng.range(0.7, 1.3)
        let idx = Tune.shiftIndex(w.team.shift)
        let scary = w.incidents.filter { $0.state == .active && $0.flags.contains(.scary) }
        if scary.count >= Tune.scaryMax[min(idx, Tune.scaryMax.count - 1)] { return }
        var opts: [(IncKind, Float)] = []
        var total: Float = 0
        for (k, (minS, wt)) in scaryTable.sorted(by: { $0.key.rawValue < $1.key.rawValue }) where w.team.shift >= minS && available(w, k) {
            if scary.contains(where: { $0.kind == k }) { continue }
            opts.append((k, wt)); total += wt
        }
        guard !opts.isEmpty else { return }
        var r = w.rng.range(0, total)
        var pick = opts[0].0
        for (k, wt) in opts { r -= wt; if r <= 0 { pick = k; break } }
        _ = start(w, kind: pick)
    }

    /// Map features the kinds need.
    static func specialAvailable(_ w: World, _ k: IncKind) -> Bool {
        let m = w.mall
        switch k {
        case .lightsOut:
            return m.panels.contains { p in w.lights & (1 << UInt8(max(0, min(2, p.level)))) == 0 }
        case .restroomCry: return !AIIndex.d.restrooms.isEmpty
        case .dispute, .sampleBandit: return !AIIndex.d.shopStores.isEmpty
        default: return true
        }
    }
}

/// Small helpers shared by the callouts.
enum CalloutKit {
    /// Seated / crouched / kneeling scripted people get back on their feet (before walking off).
    static func standUp(_ c: Char) {
        if c.pose == .sit || c.pose == .crouch { c.setPose(.stand) }
        if c.act == .sleep || c.act == .cry || c.act == .yell { c.setAct(.none) }
    }

    /// Is the floor free in a small circle (so a scripted person or a machine fits there)?
    static func clear(_ m: Mall, _ level: Int, _ p: V2, _ r: Float) -> Bool {
        if m.occBlocked(level, p) { return false }
        for a in 0..<6 {
            let ang = Float(a) * .pi / 3
            if m.occBlocked(level, p + V2(cos(ang), sin(ang)) * r) { return false }
        }
        return true
    }

    /// A seed whose shopper look reads as a man (true) / a woman (false) (shopper models 2 and 3 are men).
    static func seed(_ w: World, man: Bool) -> UInt32 {
        for _ in 0..<64 {
            let s = w.rng.u32()
            let isMan = s % 5 == 2 || s % 5 == 3
            let dress = Look.npc(seed: s, arch: .shopper).top == TopStyle.dress.rawValue
            if isMan == man && dress == !man { return s }
            if isMan == man && man && !dress { return s }
        }
        return w.rng.u32()
    }

    /// The guard credited for something done to `c` (last touch), else the nearest guard.
    static func blame(_ w: World, _ c: Char) -> Char? {
        if let g = w.char(w.aiw.lastTouch[c.id] ?? 0), g.isGuard { return g }
        return IK.nearestGuard(w, to: c.pos, within: 12, sameLevel: false)?.0
    }

    /// Knocked off their feet (down, tased, grabbed, pinned...)?
    static func knocked(_ c: Char) -> Bool {
        switch c.pose {
        case .down, .tased, .getUp, .held, .pinned: return true
        default: return c.pose.isGrapple
        }
    }

    /// Is any guard looking at `c` (in their view cone, within `r`, line of sight)?
    static func watched(_ w: World, _ c: Char, within r: Float, cone: Float = 0.62) -> Bool {
        for (_, id) in w.guards {
            guard let g = w.char(id), g.pose != .gone, abs(g.pos.y - c.pos.y) < 3 else { continue }
            let dv = V2(c.pos.x - g.pos.x, c.pos.z - g.pos.z)
            let d = simd_length(dv)
            if d > r || d < 0.01 { continue }
            if simd_dot(dv / d, fwd2(g.yaw)) < cos(cone) { continue }
            if w.mall.segmentClear(c.level, xz(g.pos), xz(c.pos)) { return true }
        }
        return false
    }
}
