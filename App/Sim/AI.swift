import Foundation
import simd

// NPC brains: shoppers (browse stores, ride escalators, eat in the food court, sit, film fights, flee, laugh at
// guards who eat floor), clerks, food workers. Troublemakers are driven by Incidents (brain == .script).
// AI sets c.wish (desired velocity) / c.act / c.flags; Physics moves bodies; Combat does hits.

enum AI {
    // MARK: setup + crowd size

    static func isCrowd(_ a: Archetype) -> Bool {
        switch a {
        case .shopper, .teen, .kid, .elder, .mallWalker, .parent: return true
        default: return false
        }
    }

    static func targetCrowd(_ w: World) -> Int {
        if let n = DevArgs.int("-npcs") { return n }
        let s = w.team.shift
        let base = Tune.shoppers[Tune.shiftIndex(s)]
        if s == 5 { return Int(Float(base) * 1.5) }
        if s > 5 { return min(80, base + 4 * (s - 5)) }
        return base
    }

    static func setup(_ w: World) {
        spawnCrowd(w)
        spawnWorkers(w)
    }

    static func pickArch(_ rng: inout RNG) -> Archetype {
        let r = rng.float()
        if r < 0.40 { return .shopper }
        if r < 0.56 { return .teen }
        if r < 0.66 { return .elder }
        if r < 0.76 { return .mallWalker }
        if r < 0.88 { return .parent }
        return .kid
    }

    static func initChar(_ c: Char) {
        switch c.arch {
        case .elder: c.ai.speedMul = 0.62
        case .mallWalker: c.ai.speedMul = 1.55
        case .kid: c.ai.speedMul = 1.1
        case .teen: c.ai.speedMul = 1.05 + hashf(c.seed, 3) * 0.2
        default: c.ai.speedMul = 0.85 + hashf(c.seed, 5) * 0.3
        }
    }

    static func spawnCrowd(_ w: World) {
        let n = targetCrowd(w)
        let idx = AIIndex.d
        var made: [Char] = []
        for _ in 0..<n {
            let lv = w.rng.chance(0.5) ? 0 : (w.rng.chance(0.65) ? 1 : 2)
            guard let node = w.rng.pick(idx.walk[lv]) else { continue }
            let arch = pickArch(&w.rng)
            let p = w.mall.nav[node].pos + V3(w.rng.range(-0.7, 0.7), 0, w.rng.range(-0.7, 0.7))
            let c = w.spawn(arch, at: p, level: lv, yaw: w.rng.range(-.pi, .pi))
            initChar(c)
            c.ai.cur = node
            made.append(c)
            if arch == .parent {
                let k = w.spawn(.kid, at: p + V3(0.8, 0, 0.3), level: lv, yaw: c.yaw)
                initChar(k)
                k.ai.cur = node
                k.ai.leader = c.id
                k.ai.brain = .follow
            }
        }
        // kids without a parent tag along behind a random adult; teens roam in groups of up to 3
        for c in made where c.arch == .kid {
            if let l = w.rng.pick(made.filter { $0.arch == .shopper || $0.arch == .parent }) { c.ai.leader = l.id; c.ai.brain = .follow }
        }
        let teens = made.filter { $0.arch == .teen }
        var i = 0
        while i < teens.count {
            let lead = teens[i]
            for j in 1..<3 where i + j < teens.count {
                let f = teens[i + j]
                f.pos = lead.pos + V3(w.rng.range(-0.9, 0.9), 0, w.rng.range(-0.9, 0.9))
                f.level = lead.level
                f.ai.leader = lead.id
                f.ai.brain = .follow
                f.ai.cur = lead.ai.cur
            }
            i += 3
        }
    }

    static func spawnWorkers(_ w: World) {
        for s in w.mall.stores where s.kind == .foodCounter {
            let c = w.spawn(.foodWorker, at: v3(s.doorIn, s.y), level: s.level, yaw: yawOf(s.facing))
            c.ai.brain = .stand
            c.ai.timer = w.rng.range(2, 14)
        }
    }

    // MARK: tick

    static func tick(_ w: World, dt: Float) {
        w.aiw.routesLeft = 6
        w.aiw.barkCD = max(0, w.aiw.barkCD - dt)
        AIReact.scan(w)
        // seat bookkeeping (rebuilt now and then so removed sitters don't leak seats)
        w.aiw.seatCheckT -= dt
        if w.aiw.seatCheckT <= 0 {
            w.aiw.seatCheckT = 3
            var s = Set<Int>()
            for c in w.chars where c.ai.seat >= 0 && !c.remove { s.insert(c.ai.seat) }
            w.aiw.seatTaken = s
        }
        arrivals(w, dt: dt)
        let closing = w.team.phase == .closing || w.team.phase == .report || w.team.phase == .fired
        let n = w.chars.count
        if n == 0 { return }
        let start = Int(w.tick) % n
        for k in 0..<n {
            let c = w.chars[(start + k) % n]
            if c.remove { continue }
            switch c.arch {
            case .shopper, .teen, .kid, .elder, .mallWalker, .parent: crowd(w, c, dt: dt, closing: closing)
            case .clerk, .foodWorker: worker(w, c, dt: dt)
            default: break
            }
        }
    }

    static func arrivals(_ w: World, dt: Float) {
        guard w.team.phase == .open else { return }
        w.aiw.arriveT -= dt
        if w.aiw.arriveT > 0 { return }
        w.aiw.arriveT = w.team.shift >= 5 ? w.rng.range(1.2, 2.6) : w.rng.range(2.5, 5)
        var count = 0
        for c in w.chars where isCrowd(c.arch) && c.ai.brain != .leave && c.ai.script == 0 { count += 1 }
        if count >= targetCrowd(w) { return }
        let idx = AIIndex.d
        guard !idx.exitOut.isEmpty else { return }
        let e = w.rng.int(idx.exitOut.count)
        let node = w.mall.nav[idx.exitOut[e]]
        var arch = pickArch(&w.rng)
        if arch == .kid { arch = .parent }
        let c = w.spawn(arch, at: node.pos + V3(w.rng.range(-0.5, 0.5), 0, w.rng.range(-0.5, 0.5)), level: 0, yaw: yawOf(w.mall.exits[e].facing) + .pi)
        initChar(c)
        c.ai.cur = node.id
        if arch == .parent {
            let k = w.spawn(.kid, at: c.pos + V3(0.6, 0, 0.4), level: 0, yaw: c.yaw)
            initChar(k)
            k.ai.cur = node.id
            k.ai.leader = c.id
            k.ai.brain = .follow
        }
    }

    // MARK: workers

    static func worker(_ w: World, _ c: Char, dt: Float) {
        if c.ai.brain == .script { return }
        c.wish = .zero
        guard c.pose == .stand else { return }
        c.ai.timer -= dt
        if c.ai.timer <= 0 {
            c.ai.timer = w.rng.range(8, 20)
            if c.act == .none { c.setAct(.talk); c.ai.wait = 2.2; bark(w, c, "bark.foodWorker", chance: 0.5) } else { c.setAct(.none) }
        } else if c.act == .talk {
            c.ai.wait -= dt
            if c.ai.wait <= 0 { c.setAct(.none) }
        }
    }

    // MARK: crowd brain

    static func crowd(_ w: World, _ c: Char, dt: Float, closing: Bool) {
        if c.ai.brain == .script { return }
        c.ai.reactCD = max(0, c.ai.reactCD - dt)
        c.ai.barkCD = max(0, c.ai.barkCD - dt)
        switch c.pose {
        case .stand: break
        case .sit: if !c.ai.sitting { c.setPose(.stand) }
        case .stagger:
            c.wish = .zero
            return
        default:
            c.wish = .zero
            if !c.ai.wasDown {
                c.ai.wasDown = true
                standUp(w, c, move: false)
                c.ai.plan.removeAll()
                AIMove.clearPath(c)
                c.flags.remove(.filming)
            }
            return
        }
        if c.ai.wasDown {
            c.ai.wasDown = false
            c.ai.brain = .idle
            c.setAct(.none)
            if c.arch != .elder || w.rng.chance(0.5) { AIReact.startFlee(w, c, from: c.pos + fwd(c.yaw) * 2, bark: true) }
        }
        // closing time: everybody heads home
        if closing && c.ai.script == 0 && c.ai.brain != .leave {
            c.ai.script = 1
            c.ai.leaveDelay = w.rng.range(0, 8)
        }
        if c.ai.script == 1 && c.ai.brain != .leave {
            c.ai.leaveDelay -= dt
            if c.ai.leaveDelay <= 0 && c.ai.brain != .flee { beginLeave(w, c) }
        }
        let base = Tune.npcWalk * c.ai.speedMul
        switch c.ai.brain {
        case .idle:
            c.wish = .zero
            if !c.ai.plan.isEmpty { nextStop(w, c) } else { choosePlan(w, c) }
        case .travel:
            if AIMove.follow(w, c, speed: base, dt: dt) {
                arrive(w, c)
            } else if c.ai.stuck > 2.5 {
                AIMove.clearPath(c)
                c.ai.plan.removeAll()
                c.ai.stuck = 0
                c.ai.brain = .idle
                releaseSeat(w, c)
            }
        case .dwell:
            c.wish = .zero
            c.ai.wait -= dt
            if c.ai.wait <= 0 { endDwell(w, c) }
        case .flee:
            c.ai.scared -= dt
            if c.act == .scream && c.actT > 0.9 { c.setAct(.none) }
            let done = AIMove.follow(w, c, speed: Tune.npcHurry * 1.25, dt: dt)
            if done || c.ai.scared <= 0 || c.ai.stuck > 1.5 {
                c.flags.remove(.fleeing)
                c.setAct(.none)
                AIMove.clearPath(c)
                c.ai.stuck = 0
                c.ai.brain = .idle
                c.wish = .zero
            }
        case .gather:
            if AIMove.follow(w, c, speed: Tune.npcHurry, dt: dt) || c.ai.stuck > 2 {
                AIMove.clearPath(c)
                c.ai.stuck = 0
                c.ai.brain = .film
                c.ai.wait = w.rng.range(5, 12)
                c.setAct(.phone)
                c.flags.insert(.filming)
                c.wish = .zero
            }
        case .film:
            c.wish = .zero
            c.ai.wait -= dt
            let d = V2(c.ai.threat.x - c.pos.x, c.ai.threat.z - c.pos.z)
            if simd_length(d) > 0.3 { c.yaw = turnToward(c.yaw, yawOf(d), 6 * dt) }
            if c.ai.wait <= 0 {
                c.flags.remove(.filming)
                c.setAct(.none)
                c.ai.brain = .idle
            }
        case .follow:
            followLeader(w, c, dt: dt)
        case .leave:
            if c.ai.path.isEmpty && !c.ai.hasFinal {
                let r = AIMove.planExit(w, c, exit: c.ai.mood > 0 ? Int(c.ai.mood) - 1 : nil)
                if r == -1 { c.ai.mood = Float(w.rng.int(w.mall.exits.count) + 1) }
                c.wish = .zero
            } else if AIMove.follow(w, c, speed: max(Tune.npcHurry * 0.95, base * 1.8), dt: dt) {
                c.remove = true
            } else if c.ai.stuck > 3 {
                AIMove.clearPath(c)
                c.ai.stuck = 0
            }
        case .stand, .script:
            c.wish = .zero
        }
    }

    static func beginLeave(_ w: World, _ c: Char) {
        standUp(w, c, move: true)
        c.ai.plan.removeAll()
        AIMove.clearPath(c)
        c.ai.brain = .leave
        c.ai.leader = 0
        c.flags.remove(.filming)
        c.flags.remove(.following)
        c.setAct(.none)
    }

    // MARK: plans

    static func choosePlan(_ w: World, _ c: Char) {
        let idx = AIIndex.d
        let r = w.rng.float()
        var ok = false
        switch c.arch {
        case .mallWalker:
            ok = planWander(w, c, far: true, dwell: 0, act: .none)
        case .teen:
            if r < 0.50 { ok = planWander(w, c, far: false, dwell: w.rng.range(3, 9), act: w.rng.chance(0.5) ? .talk : .phone) }
            else if r < 0.75 { ok = planBrowse(w, c) }
            else if r < 0.88 { ok = planFood(w, c) }
            else { ok = planLevelChange(w, c) }
        case .elder:
            if r < 0.40 { ok = planBench(w, c) }
            else if r < 0.70 { ok = planBrowse(w, c) }
            else if r < 0.85 { ok = planFood(w, c) }
            else { ok = planWander(w, c, far: false, dwell: w.rng.range(2, 6), act: .none) }
        default:
            if r < 0.38 { ok = planBrowse(w, c) }
            else if r < 0.52 { ok = planFood(w, c) }
            else if r < 0.62 { ok = planBench(w, c) }
            else if r < 0.67 { ok = planFountain(w, c) }
            else if r < 0.71 { ok = planRestroom(w, c) }
            else if r < 0.82 { ok = planLevelChange(w, c) }
            else { ok = planWander(w, c, far: false, dwell: w.rng.range(1, 4), act: .none) }
        }
        _ = idx
        if !ok { c.ai.wait = 0; ok = planWander(w, c, far: false, dwell: 1, act: .none) }
        if c.ai.brain == .idle && !c.ai.plan.isEmpty { nextStop(w, c) }
    }

    static func setPlan(_ c: Char, _ stops: [Stop]) { c.ai.plan = stops.reversed() }

    static func planBrowse(_ w: World, _ c: Char) -> Bool {
        let idx = AIIndex.d
        var cands = idx.shopStores.filter { w.mall.stores[$0].level == c.level }
        if cands.isEmpty || w.rng.chance(0.25) { cands = idx.shopStores }
        guard let si = w.rng.pick(cands), let spots = idx.browse[si], let out = idx.doorOut[si] else { return false }
        var stops: [Stop] = []
        let k = min(spots.count, 1 + w.rng.int(3))
        var pool = spots
        for _ in 0..<k {
            let j = w.rng.int(pool.count)
            stops.append(Stop(node: pool.remove(at: j), dwell: w.rng.range(3, 8), act: .browse))
        }
        stops.append(Stop(node: out, dwell: 0))
        setPlan(c, stops)
        return true
    }

    static func takeSeat(_ w: World, _ list: [Int]) -> Int? {
        for _ in 0..<10 {
            guard let s = w.rng.pick(list) else { return nil }
            if !w.aiw.seatTaken.contains(s) { w.aiw.seatTaken.insert(s); return s }
        }
        return nil
    }

    static func planFood(_ w: World, _ c: Char) -> Bool {
        let idx = AIIndex.d
        guard let ci = w.rng.pick(idx.counters), let q = idx.queue[ci], let seat = takeSeat(w, idx.foodSeats) else { return false }
        setPlan(c, [Stop(node: q, dwell: w.rng.range(3, 6), act: .talk),
                    Stop(node: seat, dwell: w.rng.range(22, 48), act: .eat, sit: true)])
        c.ai.seat = seat      // claimed (taken when we sit; released if the plan is abandoned)
        return true
    }

    static func planBench(_ w: World, _ c: Char) -> Bool {
        let idx = AIIndex.d
        var seats = idx.benchSeats.filter { w.mall.nav[$0].level == c.level }
        if seats.isEmpty { seats = idx.benchSeats }
        guard let seat = takeSeat(w, seats) else { return false }
        setPlan(c, [Stop(node: seat, dwell: w.rng.range(12, 30), act: w.rng.chance(0.4) ? .phone : .none, sit: true)])
        c.ai.seat = seat
        return true
    }

    static func planFountain(_ w: World, _ c: Char) -> Bool {
        let idx = AIIndex.d
        guard let f = w.rng.pick(idx.fountain) else { return false }
        setPlan(c, [Stop(node: f, dwell: w.rng.range(6, 14), act: .talk)])
        return true
    }

    static func planRestroom(_ w: World, _ c: Char) -> Bool {
        let idx = AIIndex.d
        guard let r = w.rng.pick(idx.restrooms), let n = idx.doorIn[r], let out = idx.doorOut[r] else { return false }
        setPlan(c, [Stop(node: n, dwell: w.rng.range(7, 14)), Stop(node: out, dwell: 0)])
        return true
    }

    static func planLevelChange(_ w: World, _ c: Char) -> Bool {
        let idx = AIIndex.d
        var lv = c.level + (w.rng.chance(0.5) ? 1 : -1)
        if lv < 0 { lv = 1 }
        if lv > 2 { lv = 1 }
        guard let n = w.rng.pick(idx.walk[lv]) else { return false }
        setPlan(c, [Stop(node: n, dwell: w.rng.range(0.5, 2))])
        return true
    }

    static func planWander(_ w: World, _ c: Char, far: Bool, dwell: Float, act: Act) -> Bool {
        let idx = AIIndex.d
        let list = idx.walk[max(0, min(2, c.level))]
        guard !list.isEmpty else { return false }
        for _ in 0..<8 {
            guard let n = w.rng.pick(list) else { break }
            let d = dist2(c.pos, w.mall.nav[n].pos)
            if far ? d > 28 : (d > 6 && d < 30) {
                setPlan(c, [Stop(node: n, dwell: dwell, act: act)])
                return true
            }
        }
        guard let n = w.rng.pick(list) else { return false }
        setPlan(c, [Stop(node: n, dwell: dwell, act: act)])
        return true
    }

    /// Start walking to the next plan stop.
    static func nextStop(_ w: World, _ c: Char) {
        guard let s = c.ai.plan.last else { c.ai.brain = .idle; return }
        let r = AIMove.plan(w, c, to: s.node)
        if r == 1 {
            c.ai.brain = .travel
        } else if r == -1 {
            c.ai.plan.removeAll()
            releaseSeat(w, c)
            c.ai.brain = .idle
        } else {
            c.ai.brain = .idle      // no budget this tick: retry next tick
        }
    }

    static func arrive(_ w: World, _ c: Char) {
        guard let s = c.ai.plan.popLast() else { c.ai.brain = .idle; return }
        c.wish = .zero
        c.ai.brain = .dwell
        c.ai.wait = max(0, s.dwell * w.rng.range(0.75, 1.25))
        if s.sit, let sp = AIIndex.d.seatSpot[s.node] {
            c.pos = sp.pos
            c.yaw = sp.yaw
            c.vel = .zero
            c.setPose(.sit)
            c.ai.sitting = true
            c.ai.seat = s.node
        }
        c.setAct(s.act)
        if s.act == .browse || s.act == .none { c.yaw += w.rng.range(-0.8, 0.8) * (s.sit ? 0 : 1) }
    }

    static func endDwell(_ w: World, _ c: Char) {
        c.setAct(.none)
        if c.ai.sitting { standUp(w, c, move: true) }
        if c.ai.plan.isEmpty { c.ai.brain = .idle } else { nextStop(w, c) }
    }

    static func standUp(_ w: World, _ c: Char, move: Bool) {
        if c.ai.sitting {
            c.ai.sitting = false
            if c.pose == .sit { c.setPose(.stand) }
            if move, let sp = AIIndex.d.seatSpot[c.ai.seat] {
                let isBench = sp.tag >= 0 && sp.tag < w.mall.decor.count && w.mall.decor[sp.tag].kind == .bench
                c.pos += fwd(c.yaw) * (isBench ? 0.45 : -0.5)
            }
        }
        releaseSeat(w, c)
    }

    static func releaseSeat(_ w: World, _ c: Char) {
        if c.ai.seat >= 0 { w.aiw.seatTaken.remove(c.ai.seat); c.ai.seat = -1 }
    }

    // MARK: followers (kids behind a parent, teen groups, escorted elders)

    static func followLeader(_ w: World, _ c: Char, dt: Float) {
        guard let L = w.char(c.ai.leader), !L.remove else {
            c.ai.leader = 0
            c.ai.brain = .idle
            c.flags.remove(.following)
            return
        }
        let d = dist2(c.pos, L.pos)
        let escort = L.isGuard
        let gap: Float = escort ? 1.5 : (c.arch == .kid ? 1.8 : 2.4)
        c.ai.wait -= dt
        var spd = max(Tune.npcWalk * c.ai.speedMul, L.speed * 1.15 + 0.3)
        if escort { spd = min(spd, Tune.npcWalk * c.ai.speedMul * 1.2) }
        if d > 7 { spd = max(spd, Tune.npcHurry) }
        if c.ai.wait <= 0 && d > gap + 0.5 {
            c.ai.wait = 0.9 + w.rng.range(0, 0.4)
            if L.esc < 0 { AIMove.planPos(w, c, to: xz(L.pos), level: L.level) }
        }
        if d <= gap + 0.2 && L.level == c.level {
            c.wish = .zero
            AIMove.clearPath(c)
            if escort { c.setAct(.none) } else if c.arch == .teen && c.act == .none && w.rng.chance(0.01) { c.setAct(.talk) } else if c.act == .talk && c.actT > 3 { c.setAct(.none) }
            return
        }
        if c.act == .talk { c.setAct(.none) }
        let finished = AIMove.follow(w, c, speed: spd, dt: dt)
        if finished { c.wish = .zero }
        if c.ai.stuck > 3 { AIMove.clearPath(c); c.ai.stuck = 0; c.ai.wait = 0 }
    }

    // MARK: barks

    static func bark(_ w: World, _ c: Char, _ key: String, chance: Float = 1) {
        if w.aiw.barkCD > 0 || c.ai.barkCD > 0 { return }
        if chance < 1 && !w.rng.chance(chance) { return }
        w.bark(c, key)
        w.aiw.barkCD = 0.6
        c.ai.barkCD = 4
    }
}
