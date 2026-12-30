import Foundation
import simd

// Detective side on the host. A case fight (santaBrawl, some 2-person fights) goes to INVESTIGATE once both are
// subdued / cuffed / down; a .dispute report starts there. Incident.flags .investigate, Incident.truth = the real
// aggressor (hidden), suspects[0...1] = the two involved people (CharFlags.involved, ai.tag 1 / 2), witnesses = 1-3
// shoppers who saw it (CharFlags.witness; they wait nearby).
//   INTERVIEW (ContextKind.interview, target = person) -> GuardWork for RolePerks.interviewTime -> .statement
//       (involved: blames the other one, the aggressor LIES: vec.x = 1, detectives see it; witness: a partial clue ->
//       .clue event with IncClues bit index in vec.x, b = the person it's about, 0 = vague)
//   ASK (ActionKind.ask, arg = question 0...2) -> another .statement (q.where / q.who / q.why answers)
//   CCTV (ContextKind.cctv at the security office desk) -> RolePerks.cctvTime -> decisive .clue (IncClues.cctv)
//   ACCUSE (ActionKind.accuse, target = person, arg = incident) -> right: arrest + Tune.pointsSolved; wrong: complaint
//       + Tune.pointsWrongAccuse, the real one walks (failed).
// Statements / clues are Lines keys with {name} = PersonDesc of event.b. INTERVIEW also drives the massage-chair hog
// ("ASK NICELY") and the escalator proposal ("WRAP IT UP").

enum Investigate {
    // MARK: entering the INVESTIGATE stage

    static func begin(_ w: World, _ i: Incident, involved: [Char], truth: Char, radio: Bool = true) {
        guard involved.count >= 2 else { return }
        i.flags.insert(.investigate)
        i.timeLeft = Tune.investigateTime
        i.truth = truth.id
        i.clues = []
        i.spotted = true
        var order = involved.prefix(2).map { $0.id }
        for id in i.suspects where !order.contains(id) { order.append(id) }
        i.suspects = Array(order.prefix(4))
        for (k, c) in involved.prefix(2).enumerated() {
            c.flags.insert(.involved)
            c.flags.remove(.suspect)
            c.flags.remove(.fleeing)
            c.ai.tag = k + 1
            c.ai.once = 0
            c.ai.script = 60
            c.ai.brain = .script
            c.ai.timer = w.rng.range(1, 3)
            c.wish = .zero
            AIMove.clearPath(c)
            if c.act == .brawl || c.act == .punchL || c.act == .punchR { c.setAct(.none) }
        }
        // extra brawlers (3-4 person fights never become cases, but be safe): they just leave
        for c in IK.suspects(w, i) where !c.flags.contains(.involved) && c.ai.script != 100 && c.ai.script != 101 {
            c.flags.remove(.suspect)
            IK.send(w, c)
        }
        pickWitnesses(w, i)
        w.emit(.investigate, pos: i.pos, value: Int32(i.id), text: radio ? Lines.id("upd.investigate") : 0)
        if radio { IK.update(w, i, "upd.investigate") }                 // the dispatcher says it too (radio voice)
    }

    static func pickWitnesses(_ w: World, _ i: Incident) {
        let want = Tune.witnessCount.lowerBound + w.rng.int(Tune.witnessCount.upperBound - Tune.witnessCount.lowerBound + 1)
        var cands: [(Char, Float)] = []
        for c in w.chars where AI.isCrowd(c.arch) && c.arch != .kid && !c.remove && c.inc == 0 {
            if c.ai.brain == .script || c.ai.brain == .leave || c.ai.brain == .follow { continue }
            if c.pose != .stand && c.pose != .sit { continue }
            if c.level != i.level { continue }
            let d = dist2(c.pos, i.pos)
            if d < Tune.witnessRange { cands.append((c, d)) }
        }
        cands.sort { $0.1 < $1.1 }
        for (c, _) in cands.prefix(want) { makeWitness(w, i, c) }
        // nobody around: somebody who "saw the whole thing" walks up anyway
        var tries = 0
        while i.witnesses.count < max(1, min(want, 2)) && tries < 6 {
            tries += 1
            guard let n = IK.randomWalkNode(w, level: i.level) else { break }
            let p = w.mall.nav[n].pos
            let d = dist2(p, i.pos)
            if d < 5 || d > 18 { continue }
            let c = w.spawn(w.rng.chance(0.5) ? .shopper : .elder, at: p, level: i.level, yaw: yawOf(V2(i.pos.x - p.x, i.pos.z - p.z)))
            AI.initChar(c)
            c.ai.cur = n
            makeWitness(w, i, c)
        }
    }

    static func makeWitness(_ w: World, _ i: Incident, _ c: Char) {
        guard i.witnesses.count < 3 else { return }
        AI.standUp(w, c, move: true)
        c.ai.plan.removeAll()
        AIMove.clearPath(c)
        c.ai.brain = .script
        c.ai.script = 61
        c.ai.tag = 3 + i.witnesses.count
        c.ai.once = 0
        c.inc = i.id
        c.flags.insert(.witness)
        c.flags.remove(.filming)
        c.flags.remove(.fleeing)
        c.setAct(.witness)
        // where they wait: a ring around the scene
        let a = Float(i.witnesses.count) * 2.1 + hashf(c.seed, 9) * 0.8
        var p = xz(i.pos) + V2(cos(a), sin(a)) * 3.4
        w.mall.pushOut(&p, level: i.level, y: Mall.floorY[i.level], radius: 0.4)
        c.ai.threat = v3(p, Mall.floorY[i.level])
        i.witnesses.append(c.id)
        AI.bark(w, c, "bark.witnessCall", chance: 0.5)
    }

    static func releaseWitnesses(_ w: World, _ i: Incident) {
        for id in i.witnesses {
            guard let c = w.char(id), c.flags.contains(.witness) else { continue }
            c.flags.remove(.witness)
            if c.inc == i.id { c.inc = 0 }
            c.ai.brain = .idle
            c.ai.script = 0
            c.ai.tag = 0
            c.setAct(.none)
            AIMove.clearPath(c)
        }
    }

    // MARK: case fights (santaBrawl, 2-person fights with vars["case"])

    static func subdued(_ c: Char) -> Bool {
        if c.pose == .cuffed || c.cb.cuffed || c.flags.contains(.subdued) { return true }
        switch c.pose {
        case .down, .tased, .pinned, .held, .getUp: return true
        default: return c.pose.isGrappleBottom
        }
    }

    static func fightStep(_ w: World, _ i: Incident, _ dt: Float) {
        if i.flags.contains(.investigate) { step(w, i, dt); return }
        let all = IK.suspects(w, i).filter { $0.ai.script != 100 && $0.ai.script != 101 }
        if all.count < 2 {
            // one of them is gone (thrown out, removed): nothing left to figure out
            if all.isEmpty { IK.fail(w, i) } else { IK.resolve(w, i, by: nil); for c in all { IK.send(w, c) } }
            return
        }
        var live: [Char] = []
        var stopped = 0
        for b in all { if subdued(b) { stopped += 1 } else { live.append(b) } }
        var cx: Float = 0, cz: Float = 0
        for b in all { cx += b.pos.x; cz += b.pos.z }
        i.pos = V3(cx / Float(all.count), all[0].pos.y, cz / Float(all.count))
        i.level = all[0].level
        if stopped == all.count {
            let truth = w.char(CharID(IK.get(i, "truth"))) ?? all[0]
            let pair = [all[0], all[1]]
            Investigate.begin(w, i, involved: pair, truth: pair.contains(where: { $0 === truth }) ? truth : pair[0])
            return
        }
        let standing = live.filter { $0.pose == .stand || $0.pose == .stagger }
        for b in live { Incidents.fightTick(w, i, b, live: standing, dt: dt) }
        if i.kind == .santaBrawl {
            for b in live where b.pose == .stand { AI.bark(w, b, b.arch == .santa ? "bark.santa" : "bark.santaDad", chance: 0.004) }
        }
    }

    // MARK: the INVESTIGATE stage

    static func involvedChars(_ w: World, _ i: Incident) -> [Char] {
        IK.suspects(w, i).filter { $0.flags.contains(.involved) }
    }

    static func other(_ w: World, _ i: Incident, _ p: Char) -> Char? {
        involvedChars(w, i).first { $0 !== p }
    }

    static func step(_ w: World, _ i: Incident, _ dt: Float) {
        guard i.flags.contains(.investigate) else { return }
        let inv = involvedChars(w, i)
        if inv.count < 2 { IK.fail(w, i, update: "upd.caseCold"); for c in inv { free(w, c) }; return }
        i.pos = (inv[0].pos + inv[1].pos) * 0.5
        i.level = inv[0].level
        i.progress = min(1, Float(clueCount(i)) / 3)
        for c in inv { waitTick(w, i, c, dt) }
        for id in i.witnesses {
            guard let c = w.char(id), c.flags.contains(.witness) else { continue }
            witnessTick(w, i, c, dt)
        }
    }

    static func clueCount(_ i: Incident) -> Int { i.clues.rawValue.nonzeroBitCount }

    private static func waitTick(_ w: World, _ i: Incident, _ c: Char, _ dt: Float) {
        c.wish = .zero
        guard c.pose == .stand || c.pose == .cuffed else { return }
        var look: V3? = nil
        if let (g, _) = IK.nearestGuard(w, to: c.pos, within: 5) { look = g.pos } else if let o = other(w, i, c) { look = o.pos }
        if let p = look { c.yaw = turnToward(c.yaw, yawOf(V2(p.x - c.pos.x, p.z - c.pos.z)), 4 * dt) }
        if c.act == .talk && c.actT > 2.5 { c.setAct(.none) }
        c.ai.timer -= dt
        if c.ai.timer <= 0 {
            c.ai.timer = w.rng.range(4, 7)
            if c.pose == .stand && c.act != .talk { c.setAct([Act.yell, .point, .shrug, .none][w.rng.int(4)]) }
            AI.bark(w, c, i.kind == .santaBrawl ? (c.arch == .santa ? "bark.santa" : "bark.santaDad") : "bark.dispute", chance: 0.5)
        }
    }

    private static func witnessTick(_ w: World, _ i: Incident, _ c: Char, _ dt: Float) {
        guard c.pose == .stand else { c.wish = .zero; return }
        let home = c.ai.threat
        if dist2(c.pos, home) > 1.0 && c.level == i.level {
            if IK.goToPos(w, c, pos: xz(home), level: i.level, speed: Tune.npcWalk * 1.2, dt: dt) { c.wish = .zero }
            return
        }
        c.wish = .zero
        let look: V3 = IK.nearestGuard(w, to: c.pos, within: 4)?.0.pos ?? i.pos
        c.yaw = turnToward(c.yaw, yawOf(V2(look.x - c.pos.x, look.z - c.pos.z)), 4 * dt)
        if c.act != .talk && c.act != .witness && c.act != .phone { c.setAct(.witness) }
        if c.act == .talk && c.actT > 2.5 { c.setAct(.witness) }
    }

    // MARK: INTERVIEW / CCTV

    /// ContextKind .interview / .cctv.
    static func context(_ w: World, _ c: Char, _ a: PlayerAction) {
        guard c.pose == .stand, c.slot >= 0 else { return }
        switch a.ctx {
        case .interview:
            guard let p = w.char(CharID(truncatingIfNeeded: a.target)), p !== c, let i = w.incident(p.inc), i.state == .active else { return }
            guard dist2(p.pos, c.pos) < Tune.interviewRange + 0.9, abs(p.pos.y - c.pos.y) < 2.2 else { return }
            var need = RolePerks.interviewTime(c.role)
            switch i.kind {
            case .massageHog:
                guard p.pose == .sit, p.ai.once & 8 == 0 else { return }
                need *= 0.6
            case .proposal:
                guard p.ai.tag == 1 || p.ai.tag == 2 else { return }
            default:
                guard i.flags.contains(.investigate), p.flags.contains(.involved) || p.flags.contains(.witness) else { return }
            }
            if Tasks.startWork(w, c, c.slot, GuardWork(kind: .interview, inc: i.id, decal: 0, pos: p.pos, level: p.level, t: 0,
                                                       needed: need, target: p.id)) {
                c.yaw = yawOf(V2(p.pos.x - c.pos.x, p.pos.z - c.pos.z))
                if p.pose == .stand || p.pose == .cuffed { p.setAct(.talk) }
            }
        case .cctv:
            guard c.level == 0, let desk = MallLot.cctvDesk(w.mall), dist2(desk, c.pos) < Tune.cctvRange + 1.4 else { return }
            var inc: Incident? = nil
            if let i = w.incident(IncID(truncatingIfNeeded: a.target)), i.state == .active, i.flags.contains(.investigate), !i.clues.contains(.cctv) { inc = i }
            if inc == nil {
                for i in w.incidents where i.state == .active && i.flags.contains(.investigate) && !i.clues.contains(.cctv) {
                    if inc == nil || i.id > (inc?.id ?? 0) { inc = i }
                }
            }
            guard let i = inc else { w.popup("pop.noFootage", at: c.pos, style: 1); return }
            _ = Tasks.startWork(w, c, c.slot, GuardWork(kind: .cctv, inc: i.id, decal: 0, pos: c.pos, level: 0, t: 0,
                                                        needed: RolePerks.cctvTime(c.role), target: i.id))
        default: break
        }
    }

    /// Tasks.finishWork routes finished interviews here.
    static func finishInterview(_ w: World, _ g: Char, _ wk: GuardWork) {
        guard let i = w.incident(wk.inc), i.state == .active, let p = w.char(CharID(truncatingIfNeeded: wk.target)), !p.remove else { return }
        if g.slot >= 0 { Shift.stat(w, slot: g.slot, \.interviews) }
        switch i.kind {
        case .massageHog: Incidents.hogAsked(w, i, p, by: g); return
        case .proposal: Incidents.proposalWrapped(w, i, by: g); return
        default: break
        }
        guard i.flags.contains(.investigate) else { return }
        let fresh = p.ai.once & 1 == 0
        p.ai.once |= 1
        if p.flags.contains(.involved) {
            let o = other(w, i, p)
            let lie = p.id == i.truth
            w.emit(.statement, a: p.id, b: o?.id ?? 0, pos: p.eye, vec: V3(lie ? 1 : 0, 0, 0), value: Int32(i.id),
                   text: Lines.id(statementKey(i, p, lie: lie)))
            i.clues.insert(p.ai.tag == 1 ? .statementA : .statementB)
        } else if p.flags.contains(.witness), let k = i.witnesses.firstIndex(of: p.id) {
            let (key, about) = witnessClue(w, i, p)
            w.emit(.clue, a: p.id, b: about, pos: p.eye, vec: V3(Float(2 + k), 0, 0), value: Int32(i.id), text: Lines.id(key))
            i.clues.insert(IncClues(rawValue: UInt8(1) << UInt8(2 + min(k, 2))))
        }
        if p.pose == .stand || p.pose == .cuffed { p.setAct(.talk) }
        if fresh {
            Shift.addPoints(w, slot: g.slot, Tune.pointsStatement, "pop.statement", at: p.pos)
        }
        i.progress = min(1, Float(clueCount(i)) / 3)
    }

    static func statementKey(_ i: Incident, _ p: Char, lie: Bool) -> String {
        let s = lie ? "liar" : "honest"
        if i.kind == .santaBrawl { return p.arch == .santa ? "stmt.santa.\(s)" : "stmt.dad.\(s)" }
        return "stmt.blame.\(s)"
    }

    /// What a witness saw: (line key, who it's about). Deterministic per witness.
    static func witnessClue(_ w: World, _ i: Incident, _ p: Char) -> (String, CharID) {
        let h = hashf(p.seed, UInt32(i.id) &+ 41)
        let victim = involvedChars(w, i).first { $0.id != i.truth }
        if h < 0.55 { return ("clue.aggressor", i.truth) }
        if h < 0.8, let v = victim { return ("clue.victim", v.id) }
        return ("clue.vague", 0)
    }

    static func finishCCTV(_ w: World, _ g: Char, _ wk: GuardWork) {
        guard let i = w.incident(wk.inc), i.state == .active, i.flags.contains(.investigate) else { return }
        i.clues.insert(.cctv)
        w.emit(.clue, a: 0, b: i.truth, pos: g.eye, vec: V3(5, 0, 0), value: Int32(i.id), text: Lines.id("clue.cctv"))
        Shift.addPoints(w, slot: g.slot, Tune.pointsStatement * 2, "pop.footage", at: g.pos)
        i.progress = min(1, Float(clueCount(i)) / 3)
    }

    // MARK: ASK / ACCUSE

    /// ActionKind .ask / .accuse.
    static func perform(_ w: World, _ c: Char, _ a: PlayerAction) {
        guard c.slot >= 0 else { return }
        switch a.kind {
        case .ask:
            guard let p = w.char(CharID(truncatingIfNeeded: a.target)), let i = w.incident(p.inc), i.state == .active,
                  i.flags.contains(.investigate), p.flags.contains(.involved) || p.flags.contains(.witness) else { return }
            guard dist2(p.pos, c.pos) < 6, abs(p.pos.y - c.pos.y) < 2.5 else { return }
            if Float(w.time) - c.ai.t3 < 1.0 && c.ai.t3 > 0 { return }
            c.ai.t3 = Float(w.time)
            let q = max(0, min(2, Int(a.arg)))
            let base = ["q.where", "q.who", "q.why"][q]
            var about: CharID = 0
            var lie = false
            let suffix: String
            if p.flags.contains(.witness) {
                suffix = "witness"
                about = witnessClue(w, i, p).1
                if about == 0 { about = i.truth }
            } else {
                lie = p.id == i.truth
                suffix = lie ? "liar" : "honest"
                about = other(w, i, p)?.id ?? 0
            }
            w.emit(.statement, a: p.id, b: about, pos: p.eye, vec: V3(lie ? 1 : 0, 0, 0), value: Int32(i.id), text: Lines.id("\(base).\(suffix)"))
            if p.pose == .stand || p.pose == .cuffed { p.setAct(.talk) }
            c.setAct(.interview)
        case .accuse:
            guard let p = w.char(CharID(truncatingIfNeeded: a.target)) else { return }
            var inc = w.incident(IncID(truncatingIfNeeded: a.arg))
            if inc == nil || inc?.flags.contains(.investigate) != true { inc = w.incident(p.inc) }
            guard let i = inc, i.state == .active, i.flags.contains(.investigate), p.flags.contains(.involved), p.inc == i.id else { return }
            accuse(w, i, by: c, accused: p)
        default:
            break
        }
    }

    static func accuse(_ w: World, _ i: Incident, by g: Char, accused p: Char) {
        guard i.state == .active, i.flags.contains(.investigate) else { return }
        let right = p.id == i.truth
        let o = other(w, i, p)
        w.emit(.accuse, a: g.id, b: p.id, pos: p.pos, vec: V3(right ? 1 : 0, 0, 0), value: Int32(i.id))
        if g.pose == .stand { g.setAct(.accuse) }
        i.vars["by"] = Float(g.slot)
        if right {
            i.flags.insert(.solved)
            Shift.stat(w, slot: g.slot, \.solved)
            Shift.addPoints(w, slot: g.slot, Tune.pointsSolved, "pop.solved", at: p.pos)
            w.popup("pop.solved", at: p.pos, style: 2)
            IK.update(w, i, "upd.solved")
            arrest(w, p, by: g)
            if let o = o { free(w, o) }
            IK.resolve(w, i, by: g, at: p.pos)
        } else {
            Shift.stat(w, slot: g.slot, \.wrongAccuse)
            Shift.complaint(w, guardChar: g, victim: p, "pop.wrongGuy")
            w.combat.complaintsFiled += 1
            Shift.addPoints(w, slot: g.slot, Tune.pointsWrongAccuse, "pop.wrongGuy", at: p.pos)
            w.popup("pop.wrongGuy", at: p.pos, style: 1)
            IK.fail(w, i, update: "upd.wrongGuy")
            free(w, p)
            if let o = o { free(w, o) }
        }
        releaseWitnesses(w, i)
    }

    /// The aggressor: cuffed (if not yet) and walked out.
    static func arrest(_ w: World, _ p: Char, by g: Char) {
        p.flags.remove(.involved)
        if p.pose != .cuffed {
            if p.pose == .sit || p.pose == .crouch || p.pose == .stand || p.pose == .stagger {
                p.setPose(.cuffed)
                p.cb.cuffed = true
                w.emit(.cuff, a: g.id, b: p.id, pos: p.pos)
            }
        }
        p.ai.script = 101
        IK.send(w, p)
    }

    /// Walks free (uncuffed).
    static func free(_ w: World, _ p: Char) {
        p.flags.remove(.involved)
        p.flags.remove(.suspect)
        if p.pose == .cuffed { p.setPose(.stand); p.cb.cuffed = false }
        p.setAct(.shrug)
        IK.send(w, p)
    }

    static func timeout(_ w: World, _ i: Incident) {
        IK.fail(w, i, update: "upd.caseCold")
        for c in involvedChars(w, i) { free(w, c) }
        releaseWitnesses(w, i)
    }
}
