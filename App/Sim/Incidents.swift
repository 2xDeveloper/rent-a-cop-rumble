import Foundation
import simd

// Dispatch: spawns incidents over the shift (pace by Tune + guard count), runs each one's state machine with the
// troublemakers it spawns, resolves/fails them, radios lines.
// Per-kind logic lives in IncidentsSuspects.swift / IncidentsNuisance.swift.

enum Incidents {
    // minShift, weight
    static let table: [IncKind: (Int, Float)] = [
        .shoplifter: (1, 10), .spill: (1, 7), .lostKid: (1, 6), .broken: (1, 7), .fountainGuy: (1, 4), .tagger: (1, 6),
        .pickpocket: (2, 7), .fight: (2, 8), .angryGuest: (2, 6), .raccoon: (2, 5), .influencer: (2, 4), .lotionGuy: (2, 4),
        .smasher: (3, 6), .skaters: (3, 5), .mascot: (3, 4),
    ]
    static let multi: Set<IncKind> = [.shoplifter, .spill, .lostKid, .broken, .fight]   // may run twice at once

    static func tick(_ w: World, dt: Float) {
        IK.syncProps(w)
        IK.processTick(w, dt: dt)
        w.aiw.pruneT -= dt
        if w.aiw.pruneT <= 0 {
            w.aiw.pruneT = 15
            w.aiw.lastTouch = w.aiw.lastTouch.filter { w.char($0.key) != nil }
            w.aiw.lastCuffer = w.aiw.lastCuffer.filter { w.char($0.key) != nil }
        }
        spawnTick(w, dt: dt)
        if w.incidents.isEmpty { return }
        let list = w.incidents
        for inc in list {
            inc.t += dt
            if inc.state == .active {
                step(w, inc, dt)
                if inc.state == .active {
                    inc.timeLeft -= dt
                    if inc.timeLeft <= 0 { timeout(w, inc) }
                }
            } else {
                inc.doneT += dt
            }
        }
        if list.contains(where: { $0.state != .active && $0.doneT > 4 }) {
            for inc in list where inc.state != .active && inc.doneT > 4 { cleanup(w, inc) }
            w.incidents.removeAll { $0.state != .active && $0.doneT > 4 }
        }
    }

    // MARK: pacing

    static func guardCount(_ w: World) -> Int { max(1, w.guards.count) }

    static func spawnTick(_ w: World, dt: Float) {
        if w.team.phase == .open || w.team.phase == .closing { scaryTick(w, dt: dt) }   // night callouts
        guard w.team.phase == .open else { return }
        let idx = Tune.shiftIndex(w.team.shift)
        let guards = guardCount(w)
        var cap = Tune.maxIncidentsExtra[min(idx, Tune.maxIncidentsExtra.count - 1)] + guards
        if w.team.shift >= 5 { cap += 1 }
        surgeTick(w, dt: dt, cap: cap)                                  // overload surges (IncidentsSpecial)
        w.aiw.nextIncidentT -= dt
        if w.aiw.nextIncidentT > 0 { return }
        let active = w.incidents.filter { $0.state == .active }
        if active.count >= cap { w.aiw.nextIncidentT = 3; return }
        let kind = pickKind(w, active: active)
        let gap = Tune.incidentGap[idx] / (0.7 + 0.3 * Float(guards))
        if start(w, kind: kind) != nil {
            w.aiw.nextIncidentT = gap * w.rng.range(0.8, 1.25)
        } else {
            w.aiw.nextIncidentT = 2
        }
    }

    /// Kinds that need a map feature this map doesn't have are never dispatched.
    static func available(_ w: World, _ k: IncKind) -> Bool {
        let m = w.mall
        switch k {
        case .fountainGuy: return m.fountainRadius > 0
        case .raccoon: return m.stores.contains { $0.kind == .foodCourt }
        case .influencer: return m.escalators.contains { $0.lower == 0 && $0.up }
        case .lotionGuy: return m.kiosks.contains { $0.tag >= 0 && $0.tag < m.decor.count && m.decor[$0.tag].label == "DEAD SEA-ISH" }
        case .tagger: return !m.wallSpots.isEmpty
        case .angryGuest: return m.stores.contains { $0.isRetail }
        default: return k.isSpecial ? specialAvailable(w, k) : true
        }
    }

    static func pickKind(_ w: World, active: [Incident]) -> IncKind {
        var total: Float = 0
        var opts: [(IncKind, Float)] = []
        for k in IncKind.allCases {
            guard let (minS, wt) = table[k] ?? specialTable[k], w.team.shift >= minS, available(w, k) else { continue }
            let n = active.filter { $0.kind == k }.count
            if n >= (multi.contains(k) ? 2 : 1) { continue }
            var weight = wt * (n > 0 ? 0.4 : 1)
            if w.team.shift >= 4 && (k == .fight || k == .mascot || k == .skaters || k == .smasher) { weight *= 1.4 }
            if w.team.shift == 5 && (k == .fight || k == .smasher || k == .shoplifter) { weight *= 1.4 }
            opts.append((k, weight)); total += weight
        }
        if opts.isEmpty { return .spill }
        var r = w.rng.range(0, total)
        for (k, wt) in opts { r -= wt; if r <= 0 { return k } }
        return opts[0].0
    }

    // MARK: start

    /// Start an incident of this kind now (launch flag -incident, tests). Returns nil if it can't start.
    @discardableResult
    static func start(_ w: World, kind: IncKind) -> Incident? {
        switch kind {
        case .shoplifter: return beginShoplifter(w)
        case .pickpocket: return beginPickpocket(w)
        case .fight: return beginFight(w)
        case .tagger: return beginTagger(w)
        case .smasher: return beginSmasher(w)
        case .angryGuest: return beginAngryGuest(w)
        case .fountainGuy: return beginFountainGuy(w)
        case .lostKid: return beginLostKid(w)
        case .raccoon: return beginRaccoon(w)
        case .mascot: return beginMascot(w)
        case .skaters: return beginSkaters(w)
        case .influencer: return beginInfluencer(w)
        case .lotionGuy: return beginLotionGuy(w)
        case .spill: return beginSpill(w)
        case .broken: return beginBroken(w)
        case .clawKid, .massageHog, .proposal, .sampleBandit, .santaBrawl, .kiddieRider, .dispute, .lightsOut, .mannequin,
             .restroomCry, .lockup, .monster:
            return beginSpecial(w, kind: kind)                           // Sim/IncidentsSpecial.swift
        }
    }

    /// Common tail of every begin*: counters + radio.
    static func announce(_ w: World, _ i: Incident, _ key: String) {
        i.vars["n"] = Float(i.suspects.count)
        w.aiw.spawned[Int(i.kind.rawValue)] += 1
        w.emit(.incidentNew, pos: i.pos, value: Int32(i.id), text: Lines.id(key))
    }

    // MARK: per-tick dispatch

    static func step(_ w: World, _ i: Incident, _ dt: Float) {
        switch i.kind {
        case .shoplifter: stepShoplifter(w, i, dt)
        case .pickpocket: stepPickpocket(w, i, dt)
        case .fight: stepFight(w, i, dt)
        case .tagger: stepTagger(w, i, dt)
        case .smasher: stepSmasher(w, i, dt)
        case .angryGuest: stepAngryGuest(w, i, dt)
        case .fountainGuy: stepFountainGuy(w, i, dt)
        case .lostKid: stepLostKid(w, i, dt)
        case .raccoon: stepRaccoon(w, i, dt)
        case .mascot: stepMascot(w, i, dt)
        case .skaters: stepSkaters(w, i, dt)
        case .influencer: stepInfluencer(w, i, dt)
        case .lotionGuy: stepLotionGuy(w, i, dt)
        case .spill: stepSpill(w, i, dt)
        case .broken: stepBroken(w, i, dt)
        case .clawKid, .massageHog, .proposal, .sampleBandit, .santaBrawl, .kiddieRider, .dispute, .lightsOut, .mannequin,
             .restroomCry, .lockup, .monster:
            stepSpecial(w, i, dt)                                        // Sim/IncidentsSpecial.swift
        }
    }

    /// Time ran out: costs + the troublemakers walk off.
    static func timeout(_ w: World, _ i: Incident) {
        if i.kind.isSpecial || i.flags.contains(.investigate) { timeoutSpecial(w, i); return }    // Sim/IncidentsSpecial.swift
        switch i.kind {
        case .shoplifter: Shift.stolen(w, Int(IK.get(i, "val", 120)))
        case .tagger: Shift.damage(w, 120)
        case .smasher: Shift.damage(w, 120)
        case .raccoon: Shift.damage(w, 60)
        case .mascot: Shift.damage(w, 40)
        case .spill: Shift.damage(w, 120)
        case .broken: Shift.damage(w, i.variant == 0 ? 160 : 90)
        case .fight: Shift.damage(w, 50)
        default: break
        }
        IK.fail(w, i)
        for c in IK.suspects(w, i) where c.ai.script != 100 && c.ai.script != 101 {
            if c.pose == .swim {
                c.setPose(.stand)
                c.pos = v3(w.mall.fountainCenter + V2(w.mall.fountainRadius + 0.9, 0), 0)
            }
            c.flags.remove(.fleeing)
            c.flags.remove(.suspect)
            if c.arch == .clerk { continue }
            IK.send(w, c)
        }
    }

    /// An incident is removed a few seconds after it ends.
    static func cleanup(_ w: World, _ i: Incident) {
        if i.kind.isSpecial || i.flags.contains(.investigate) { cleanupSpecial(w, i) }   // Sim/IncidentsSpecial.swift (then the common part)
        for c in IK.suspects(w, i) {
            if c.arch == .clerk { IK.puff(w, c); continue }
            if c.ai.script != 100 && c.ai.script != 101 {
                if c.pose == .swim { c.setPose(.stand) }
                IK.send(w, c)
            }
        }
        if let cl = w.char(UInt16(IK.get(i, "clerk"))), cl.arch == .clerk { cl.remove = true }
        if i.kind == .broken && i.variant == 1 { clearEscStop(w, i) }
        if i.kind == .influencer || i.kind == .skaters || i.kind == .raccoon {
            if let p = w.props.first(where: { Float($0.id) == IK.get(i, "prop") && $0.kind == .ringLight }) { p.life = 0; w.props.removeAll { $0.id == p.id } }
        }
    }

    static func clearEscStop(_ w: World, _ i: Incident) {
        let lane = Int(IK.get(i, "lane", -1))
        guard lane >= 0 else { return }
        w.escStopped &= ~(UInt8(1) << UInt8(lane & 7))
        w.escStopped &= ~(UInt8(1) << UInt8((lane + 1) & 7))
        w.emit(.escFix, value: Int32(lane))
        w.emit(.escFix, value: Int32(lane + 1))
    }
}
