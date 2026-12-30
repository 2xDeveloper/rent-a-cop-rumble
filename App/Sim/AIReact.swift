import Foundation
import simd

// Crowd reactions to this tick's events (tasers, fights, knockdowns, arrests) + bookkeeping of who did what to whom
// (w.aiw.lastTouch / lastCuffer: incidents use them to credit the right guard).

enum AIReact {
    static func scan(_ w: World) {
        if w.events.count < w.aiw.evSeen { w.aiw.evSeen = 0 }
        let n = w.events.count
        if w.aiw.evSeen >= n { return }
        let from = w.aiw.evSeen
        w.aiw.evSeen = n
        var reacts = 0
        for i in from..<n {                       // credit for every event; crowd reactions max 4 per tick
            let e = w.events[i]
            switch e.kind {
            case .punch, .slap:
                if e.b != 0 { touch(w, e.a, e.b); if reacts < 4, react(w, e, danger: true, level: 12, at: e.pos) { reacts += 1 } }
            case .tackleHit, .suplex, .yeet, .armbar:
                touch(w, e.a, e.b)
                if reacts < 4, react(w, e, danger: true, level: 12, at: e.pos == .zero ? posOf(w, e.b) : e.pos) { reacts += 1 }
            case .grab:
                touch(w, e.a, e.b)
            case .taserFire:
                if e.b != 0 { touch(w, e.a, e.b) }
                if reacts < 4, react(w, e, danger: true, level: 13, at: e.pos) { reacts += 1 }
            case .tased:
                touch(w, e.b, e.a)
                if reacts < 4, react(w, e, danger: true, level: 13, at: posOf(w, e.a)) { reacts += 1 }
            case .knockdown:
                if let by = w.char(e.b), by.isGuard { w.aiw.lastTouch[e.a] = by.id }
                if let v = w.char(e.a), v.isGuard {
                    laughAt(w, v.pos)           // a guard falls: the mall is delighted
                } else {
                    if reacts < 4, react(w, e, danger: true, level: 12, at: e.pos == .zero ? posOf(w, e.a) : e.pos) { reacts += 1 }
                }
            case .cuff:
                w.aiw.lastCuffer[e.b] = e.a
                w.aiw.lastTouch[e.b] = e.a
                cheerAt(w, posOf(w, e.b))
            case .smash, .glassBreak, .alarm:
                if reacts < 4, react(w, e, danger: false, level: 10, at: e.pos) { reacts += 1 }
            // hits: same credit + crowd reactions as a plain punch
            case .strike, .groundPound, .driveStun:
                if e.b != 0 { touch(w, e.a, e.b); if reacts < 4, react(w, e, danger: true, level: 12, at: e.pos == .zero ? posOf(w, e.b) : e.pos) { reacts += 1 } }
            case .takedown, .position, .clinch, .choke, .taserCycle:
                touch(w, e.a, e.b)
                if reacts < 4, react(w, e, danger: true, level: 12, at: posOf(w, e.b)) { reacts += 1 }
            case .chokeOut:
                touch(w, e.b, e.a)
            case .reversal:
                touch(w, e.a, e.b)
                touch(w, e.b, e.a)
            case .taserProbe:
                if e.b != 0 { touch(w, e.a, e.b) }
                if e.value == 0, reacts < 4, react(w, e, danger: true, level: 13, at: e.pos) { reacts += 1 }
            case .gunshot:
                if e.b != 0 { touch(w, e.a, e.b) }
                if reacts < 4 { panic(w, at: e.pos, radius: 30); reacts += 1 }
            case .panic:
                if reacts < 4 { panic(w, at: e.pos, radius: Float(max(8, min(60, e.value)))); reacts += 1 }
            case .roar:
                panic(w, at: e.pos, radius: 30)
            case .monsterHit:
                if e.b != 0 { touch(w, e.b, e.a) }
            default: break
            }
        }
    }

    private static func posOf(_ w: World, _ id: CharID) -> V3 { w.char(id)?.pos ?? .zero }

    /// Gunshots, the monster's roar: everybody in the radius runs screaming (no filming this time).
    static func panic(_ w: World, at pos: V3, radius: Float) {
        var n = 0
        for c in w.chars where AI.isCrowd(c.arch) && c.ai.brain != .script && c.ai.brain != .leave && n < 24 {
            if c.pose != .stand && c.pose != .sit { continue }
            if abs(c.pos.y - pos.y) > 7 { continue }
            if dist2(c.pos, pos) > radius { continue }
            startFlee(w, c, from: pos, bark: n < 3)
            n += 1
        }
    }

    private static func touch(_ w: World, _ attacker: CharID, _ victim: CharID) {
        guard victim != 0, let a = w.char(attacker), a.isGuard else { return }
        w.aiw.lastTouch[victim] = attacker
    }

    /// Fan out an event to nearby crowd members. Returns true if somebody reacted.
    private static func react(_ w: World, _ e: GameEvent, danger: Bool, level radius: Float, at pos: V3) -> Bool {
        var gathered = 0
        var any = false
        let lv = Mall.levelOf(y: pos.y)
        for c in w.chars where AI.isCrowd(c.arch) && c.ai.reactCD <= 0 && c.ai.brain != .script && c.ai.brain != .leave {
            if c.pose != .stand && c.pose != .sit { continue }
            if abs(c.pos.y - pos.y) > 3.5 { continue }
            let d = dist2(c.pos, pos)
            if d > radius { continue }
            let r = w.rng.float()
            if danger && d < 5 {
                let p: Float = c.arch == .teen ? 0.55 : (c.arch == .elder ? 0.6 : 0.9)
                if r < p { startFlee(w, c, from: pos, bark: true); any = true; continue }
            }
            let film: Float
            switch c.arch {
            case .teen: film = 0.8
            case .shopper: film = 0.4
            case .elder: film = 0.25
            case .mallWalker: film = 0.1
            case .parent: film = 0.15
            default: film = 0
            }
            if r < film && gathered < 9 && c.level == lv {
                if startGather(w, c, at: pos) { gathered += 1; any = true }
            } else if danger && d < 9 && r > 0.8 {
                startFlee(w, c, from: pos, bark: false); any = true
            }
        }
        return any
    }

    static func startFlee(_ w: World, _ c: Char, from: V3, bark: Bool) {
        AI.standUp(w, c, move: true)
        c.ai.plan.removeAll()
        AIMove.clearPath(c)
        c.ai.threat = from
        c.ai.scared = w.rng.range(4, 6.5)
        c.ai.brain = .flee
        c.ai.reactCD = 6
        c.flags.insert(.fleeing)
        c.flags.remove(.filming)
        c.setAct(.scream)
        // choose a spot far from the threat on this level
        let list = AIIndex.d.walk[max(0, min(2, c.level))]
        var best = -1
        var bd: Float = -1
        for _ in 0..<5 {
            guard let k = w.rng.pick(list) else { break }
            let p = w.mall.nav[k].pos
            let d = dist2(p, from) - dist2(p, c.pos) * 0.3
            if d > bd { bd = d; best = k }
        }
        if best >= 0 && AIMove.plan(w, c, to: best) == 1 { /* routed */ } else {
            let away = xz(c.pos) - xz(from)
            let l = simd_length(away)
            c.ai.finalPos = xz(c.pos) + (l > 0.05 ? away / l : V2(1, 0)) * 8
            c.ai.hasFinal = true
        }
        if bark, c.ai.barkCD <= 0, w.aiw.barkCD <= 0 {
            if w.rng.chance(0.55) && c.arch != .elder { w.emit(.scream, a: c.id, pos: c.eye) } else { w.bark(c, c.arch == .elder ? "bark.elder" : "bark.flee") }
            w.aiw.barkCD = 0.5
            c.ai.barkCD = 4
        }
    }

    static func startGather(_ w: World, _ c: Char, at pos: V3) -> Bool {
        let ang = hashf(c.seed, UInt32(truncatingIfNeeded: w.tick / 90)) * 2 * .pi
        let p = xz(pos) + V2(cos(ang), sin(ang)) * (3.6 + hashf(c.seed, 17) * 1.2)
        AI.standUp(w, c, move: true)
        c.ai.plan.removeAll()
        AIMove.clearPath(c)
        let lvl = Mall.levelOf(y: pos.y)
        let r = AIMove.planPos(w, c, to: p, level: lvl)
        if r != 1 { return false }
        c.ai.brain = .gather
        c.ai.threat = pos
        c.ai.reactCD = 9
        c.setAct(.none)
        if c.arch == .teen || c.arch == .shopper { AI.bark(w, c, "bark.film", chance: 0.25) }
        return true
    }

    /// A guard hit the floor: nearby shoppers point and laugh.
    static func laughAt(_ w: World, _ pos: V3) {
        var n = 0
        var emitted = false
        for c in w.chars where AI.isCrowd(c.arch) && n < 5 {
            if c.pose != .stand && c.pose != .sit { continue }
            if c.ai.brain == .flee || c.ai.brain == .leave || c.ai.brain == .script || c.ai.reactCD > 0 { continue }
            if abs(c.pos.y - pos.y) > 3.5 { continue }
            let d = dist2(c.pos, pos)
            if d > 14 || d < 0.5 { continue }
            if w.rng.chance(c.arch == .teen ? 0.8 : 0.5) {
                AI.standUp(w, c, move: true)
                c.ai.plan.removeAll()
                AIMove.clearPath(c)
                c.ai.brain = .film
                c.ai.threat = pos
                c.ai.wait = w.rng.range(2, 3.6)
                c.ai.reactCD = 7
                c.flags.remove(.filming)
                c.wish = .zero
                c.setAct(w.rng.chance(0.45) ? .point : .laugh)
                n += 1
                if !emitted { w.emit(.laugh, a: c.id, pos: c.eye); emitted = true }
                if n == 1 { AI.bark(w, c, "bark.laugh", chance: 0.6) }
            }
        }
    }

    /// An arrest: the crowd cheers.
    static func cheerAt(_ w: World, _ pos: V3) {
        var n = 0
        for c in w.chars where AI.isCrowd(c.arch) && n < 6 {
            if c.pose != .stand || c.ai.brain == .flee || c.ai.brain == .leave || c.ai.brain == .script { continue }
            if abs(c.pos.y - pos.y) > 3.5 || dist2(c.pos, pos) > 14 { continue }
            if w.rng.chance(0.5) {
                if c.ai.brain == .film { c.setAct(.cheer); c.ai.wait = max(c.ai.wait, 2); n += 1; continue }
                c.ai.plan.removeAll()
                AIMove.clearPath(c)
                AI.standUp(w, c, move: true)
                c.ai.brain = .film
                c.ai.threat = pos
                c.ai.wait = w.rng.range(1.8, 3)
                c.setAct(.cheer)
                c.wish = .zero
                n += 1
                if n == 1 { AI.bark(w, c, "bark.cheer", chance: 0.5) }
            }
        }
        if n > 0 { w.emit(.cheer, pos: pos) }
    }
}
