import Foundation
import simd

// Nav helpers for NPCs / troublemakers / bots: a once-built index over Mall.nav (main connected component, store
// nodes, seats, exits) and path following that turns a node route into c.wish.

struct AIIndexData {
    var main: [Bool] = []
    var walk: [[Int]] = [[], [], []]            // main-component walk nodes per level
    var browse: [Int: [Int]] = [:]              // store → browse nodes (main component)
    var doorOut: [Int: Int] = [:]               // store → doorOut node
    var doorIn: [Int: Int] = [:]
    var queue: [Int: Int] = [:]                 // food counter store → queue node
    var shopStores: [Int] = []                  // retail stores a shopper can browse (door + browse nodes reachable)
    var counters: [Int] = []                    // food counters with a reachable queue node
    var benchSeats: [Int] = []                  // seat node ids on benches
    var foodSeats: [Int] = []                   // seat node ids at food court tables
    var exitOut: [Int] = []                     // per mall.exits order
    var exitIn: [Int] = []
    var fountain: [Int] = []
    var restrooms: [Int] = []                   // restroom store indices
    var trashNodes: [Int] = []
    var seatSpot: [Int: Spot] = [:]             // seat node → spot
}

enum AIIndex {
    private static var cached: (ObjectIdentifier, AIIndexData)?
    private static let lock = NSLock()
    /// Index for the CURRENT map (rebuilt when Mall.shared changes).
    static var d: AIIndexData {
        lock.lock(); defer { lock.unlock() }
        let id = ObjectIdentifier(Mall.shared)
        if let c = cached, c.0 == id { return c.1 }
        let v = build(Mall.shared)
        cached = (id, v)
        return v
    }

    private static func build(_ mall: Mall) -> AIIndexData {
        var o = AIIndexData()
        let n = mall.nav.count
        // main component = forward-reachable AND can get back, from the first L1 walk node
        var rev = [[Int]](repeating: [], count: n)
        for a in 0..<n { for e in mall.edges[a] { rev[e.to].append(a) } }
        let root = mall.nav.first { $0.kind == .walk && $0.level == 0 }?.id ?? 0
        func reach(_ adj: (Int) -> [Int]) -> [Bool] {
            var seen = [Bool](repeating: false, count: n)
            var stack = [root]; seen[root] = true
            while let x = stack.popLast() { for y in adj(x) where !seen[y] { seen[y] = true; stack.append(y) } }
            return seen
        }
        let f = reach { x in mall.edges[x].map { $0.to } }
        let b = reach { x in rev[x] }
        o.main = (0..<n).map { f[$0] && b[$0] }
        var seatK = 0
        for node in mall.nav {
            let ok = o.main[node.id]
            switch node.kind {
            case .walk: if ok { o.walk[node.level].append(node.id) }
            case .browse: if ok { o.browse[node.store, default: []].append(node.id) }
            case .doorOut: if ok { o.doorOut[node.store] = node.id }
            case .doorIn: if ok { o.doorIn[node.store] = node.id }
            case .queue: if ok { o.queue[node.store] = node.id }
            case .seat:
                if seatK < mall.seats.count {
                    let sp = mall.seats[seatK]
                    seatK += 1
                    if ok {
                        o.seatSpot[node.id] = sp
                        let isBench = sp.tag >= 0 && sp.tag < mall.decor.count && mall.decor[sp.tag].kind == .bench
                        if isBench { o.benchSeats.append(node.id) } else { o.foodSeats.append(node.id) }
                    }
                }
            case .spot:
                if ok && node.level == 0 && simd_length(xz(node.pos) - mall.fountainCenter) < mall.fountainRadius + 1.6 { o.fountain.append(node.id) }
            case .exitIn: o.exitIn.append(node.id)
            case .exitOut: o.exitOut.append(node.id)
            default: break
            }
        }
        for s in mall.stores {
            switch s.kind {
            case .foodCounter: if o.queue[s.index] != nil { o.counters.append(s.index) }
            case .restroom: if o.doorIn[s.index] != nil { o.restrooms.append(s.index) }
            case .security, .foodCourt: break
            default:
                if o.doorOut[s.index] != nil, o.doorIn[s.index] != nil, !(o.browse[s.index] ?? []).isEmpty { o.shopStores.append(s.index) }
            }
        }
        for t in mall.trashCans {
            if let k = mall.nearestNav(xz(t.pos), level: t.level), o.main[k] { o.trashNodes.append(k) }
        }
        return o
    }
}

enum AIMove {
    /// Starting node for a route from the character's current position.
    static func startNode(_ w: World, _ c: Char) -> Int {
        let mall = w.mall
        if c.ai.cur >= 0, c.ai.cur < mall.nav.count {
            let n = mall.nav[c.ai.cur]
            if n.level == c.level && dist2(n.pos, c.pos) < 4.5 { return c.ai.cur }
        }
        return mall.nearestNav(xz(c.pos), level: c.level, mustSee: true) ?? mall.nearestNav(xz(c.pos), level: c.level) ?? -1
    }

    /// Plans a route to a nav node. Returns 1 ok, 0 try again next tick (no A* budget / on an escalator), -1 unreachable.
    @discardableResult
    static func plan(_ w: World, _ c: Char, to node: Int) -> Int {
        guard node >= 0, node < w.mall.nav.count else { return -1 }
        if c.esc >= 0 { return 0 }
        if w.aiw.routesLeft <= 0 { return 0 }
        w.aiw.routesLeft -= 1
        let s = startNode(w, c)
        if s < 0 { return -1 }
        var r = Nav.route(w.mall, from: s, to: node)
        if r.isEmpty { return -1 }
        // already past the first node? skip it (otherwise replans make walkers wiggle backwards)
        if r.count >= 2, w.mall.nav[r[1]].level == c.level, w.mall.nav[r[0]].level == c.level,
           (w.mall.edges[r[0]].first { $0.to == r[1] }?.esc ?? -1) < 0 {
            let a = w.mall.nav[r[0]].pos, b = w.mall.nav[r[1]].pos
            if dist2(c.pos, b) < dist2(a, b) { r.removeFirst() }
        }
        c.ai.path = r
        c.ai.pathI = 0
        c.ai.goal = node
        c.ai.stuck = 0
        c.ai.progD = .infinity
        c.ai.progT = 0
        c.ai.hasFinal = false
        return 1
    }

    /// Route to the nav node nearest a world position (then walk straight to it).
    @discardableResult
    static func planPos(_ w: World, _ c: Char, to p: V2, level: Int, final: Bool = true) -> Int {
        guard let k = w.mall.nearestNav(p, level: level, mustSee: true) ?? w.mall.nearestNav(p, level: level) else { return -1 }
        let r = plan(w, c, to: k)
        if r == 1 && final { c.ai.hasFinal = true; c.ai.finalPos = p }
        return r
    }

    static func clearPath(_ c: Char) {
        c.ai.path.removeAll(keepingCapacity: true)
        c.ai.pathI = 0
        c.ai.hasFinal = false
        c.ai.goal = -1
    }

    /// Follows the planned path: sets c.wish. Returns true once the path (and final leg) is finished.
    @discardableResult
    static func follow(_ w: World, _ c: Char, speed: Float, dt: Float) -> Bool {
        let mall = w.mall
        var wish = V2.zero
        var arrived = false
        while c.ai.pathI < c.ai.path.count {
            let id = c.ai.path[c.ai.pathI]
            if id < 0 || id >= mall.nav.count { c.ai.pathI += 1; continue }
            let n = mall.nav[id]
            let d = dist2(c.pos, n.pos)
            let last = c.ai.pathI == c.ai.path.count - 1
            var r: Float = last && !c.ai.hasFinal ? 0.45 : 0.85
            if d < 1.1 && !last {
                // lining up with an escalator lane: get right onto its axis before heading along it
                let nxt = c.ai.path[c.ai.pathI + 1]
                if (mall.edges[id].first { $0.to == nxt }?.esc ?? -1) >= 0 { r = 0.25 }
            }
            if c.esc < 0 && c.level == n.level && d < r { c.ai.cur = id; c.ai.pathI += 1; continue }
            let dv = V2(n.pos.x - c.pos.x, n.pos.z - c.pos.z)
            wish = d > 0.01 ? dv / d * speed : .zero
            break
        }
        if c.ai.pathI >= c.ai.path.count {
            if c.ai.hasFinal {
                let dv = c.ai.finalPos - xz(c.pos)
                let d = simd_length(dv)
                if d > 0.4 { wish = dv / d * min(speed, max(0.8, d * 2)) } else { arrived = true }
            } else {
                arrived = true
            }
        }
        c.wish = wish
        // stuck detection: wanting to move but not getting anywhere
        if arrived || c.esc >= 0 || simd_length(wish) < 0.3 {
            c.ai.stuck = max(0, c.ai.stuck - dt)
            c.ai.progD = .infinity
            c.ai.posT = 0
            c.ai.progPos = xz(c.pos)
        } else {
            if stuckCheck(c, dt: dt) { c.ai.stuck = max(c.ai.stuck, 3) } else { c.ai.stuck = max(0, c.ai.stuck - dt) }
            if c.ai.posT > 4.5, c.ai.pathI < c.ai.path.count {
                let n = mall.nav[c.ai.path[c.ai.pathI]]
                if n.level == c.level {
                    if w.aiw.hopSpots.count < 40 { w.aiw.hopSpots.append(c.pos); w.aiw.hopInfo.append("wish \(c.wish) speed \(c.speed) id \(c.id) near \(w.chars.filter { $0.id != c.id && dist2($0.pos, c.pos) < 1.0 }.count) \(c.arch) \(c.ai.brain) L\(c.level) pos \(c.pos) vel \(c.vel) gr \(c.grounded) node\(n.kind) -> \(n.pos) pathI \(c.ai.pathI)/\(c.ai.path.count) next \(c.ai.path.dropFirst(c.ai.pathI).prefix(3).map { "\($0):\(mall.nav[$0].kind):\(mall.nav[$0].pos)" })") }
                    w.aiw.hops += 1
                    c.pos.x = n.pos.x; c.pos.z = n.pos.z
                    c.vel = .zero
                    c.ai.posT = 0
                    c.ai.progPos = xz(c.pos)
                }
            }
        }
        return arrived
    }

    /// Position watchdog: true when the character wants to move but has covered < 0.6 m in 1.5 s.
    static func stuckCheck(_ c: Char, dt: Float) -> Bool {
        let p = xz(c.pos)
        if simd_length(p - c.ai.progPos) > 0.6 { c.ai.progPos = p; c.ai.posT = 0; return false }
        c.ai.posT += dt
        return c.ai.posT > 1.5
    }

    /// Nearest exit (index into mall.exits) by straight-line distance from a position.
    static func nearestExit(_ w: World, from p: V3) -> Int {
        var best = 0
        var bd = Float.greatestFiniteMagnitude
        for (i, e) in w.mall.exits.enumerated() {
            var d = simd_length(e.inside - xz(p))
            // upper floors: add the walk down
            d += Float(Mall.levelOf(y: p.y)) * 12
            if d < bd { bd = d; best = i }
        }
        return best
    }

    /// Plan a route out of the mall through the nearest exit. Returns plan result (see `plan`).
    @discardableResult
    static func planExit(_ w: World, _ c: Char, exit: Int? = nil) -> Int {
        let i = exit ?? nearestExit(w, from: c.pos)
        let idx = AIIndex.d
        guard i >= 0, i < idx.exitOut.count else { return -1 }
        return plan(w, c, to: idx.exitOut[i])
    }
}
