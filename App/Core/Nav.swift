import Foundation
import simd

// Pathfinding over Mall.nav (A*). Used by NPC AI on the host and by the HUD's GPS guide on every phone.

struct NavPoint {
    var pos: V3
    var level: Int
    var esc: Int        // >= 0: this leg rides escalator lane `esc` (pos = the far end node)
    var node: Int
}

enum Nav {
    /// Node ids from `a` to `b` inclusive, or [] if unreachable.
    static func route(_ mall: Mall, from a: Int, to b: Int) -> [Int] {
        if a == b { return [a] }
        let n = mall.nav.count
        guard a >= 0, b >= 0, a < n, b < n else { return [] }
        var g = [Float](repeating: .infinity, count: n)
        var came = [Int32](repeating: -1, count: n)
        var closed = [Bool](repeating: false, count: n)
        var heap = MinHeap()
        let goal = mall.nav[b].pos
        // outdoor lot nodes are only used when the route starts or ends outside (shoppers never wander out)
        let lotOK = mall.nav[a].kind == .lot || mall.nav[b].kind == .lot
        func h(_ i: Int) -> Float {
            let p = mall.nav[i].pos
            return simd_length(V2(p.x - goal.x, p.z - goal.z)) + abs(p.y - goal.y) * 1.5
        }
        g[a] = 0
        heap.push(h(a), a)
        while let (_, cur) = heap.pop() {
            if cur == b { break }
            if closed[cur] { continue }
            closed[cur] = true
            for e in mall.edges[cur] {
                // seat nodes sit inside benches/chairs: they're destinations, never stepping stones through the furniture
                if e.to != b && mall.nav[e.to].kind == .seat { continue }
                if !lotOK && mall.nav[e.to].kind == .lot { continue }
                if mall.lockedExits != 0 && exitLocked(mall, cur, e.to) { continue }   // LOCKUP: shutters down
                let ng = g[cur] + e.cost
                if ng < g[e.to] {
                    g[e.to] = ng
                    came[e.to] = Int32(cur)
                    heap.push(ng + h(e.to), e.to)
                }
            }
        }
        if came[b] < 0 { return [] }
        var out = [b]
        var c = b
        while c != a {
            c = Int(came[c])
            if c < 0 { return [] }
            out.append(c)
        }
        return out.reversed()
    }

    /// LOCKUP: does the level-0 edge a->b go through a locked exit (the exit's own in/out edge, or any edge that
    /// was auto-connected through the door gap)?
    static func exitLocked(_ mall: Mall, _ a: Int, _ b: Int) -> Bool {
        let na = mall.nav[a], nb = mall.nav[b]
        guard na.level == 0 && nb.level == 0 else { return false }
        return crossesLocked(mall, xz(na.pos), xz(nb.pos))
    }

    /// LOCKUP: does the straight segment p->q cross a locked exit's shutter (level 0)?
    static func crossesLocked(_ mall: Mall, _ p: V2, _ q: V2) -> Bool {
        if mall.lockedExits == 0 { return false }
        for (i, x) in mall.exits.enumerated() where i < 8 && mall.lockedExits & (1 << UInt8(i)) != 0 {
            if segmentHits(p, q, x.door.inflated(0.25)) { return true }
        }
        return false
    }

    /// Segment vs axis-aligned rect (Liang-Barsky clip), allocation-free.
    static func segmentHits(_ a: V2, _ b: V2, _ r: Rect) -> Bool {
        var t0: Float = 0, t1: Float = 1
        let d = b - a
        func clip(_ p: Float, _ q: Float) -> Bool {
            if p == 0 { return q >= 0 }
            let t = q / p
            if p < 0 { if t > t1 { return false }; if t > t0 { t0 = t } } else { if t < t0 { return false }; if t < t1 { t1 = t } }
            return true
        }
        return clip(-d.x, a.x - r.minX) && clip(d.x, r.maxX - a.x) && clip(-d.y, a.y - r.minZ) && clip(d.y, r.maxZ - a.y) && t0 <= t1
    }

    /// Waypoints from a world position to another (nearest visible nodes at both ends). Empty if unreachable.
    static func path(_ mall: Mall, from p: V3, level: Int, to q: V3, level ql: Int) -> [NavPoint] {
        guard let a = mall.nearestNav(xz(p), level: level, mustSee: true) ?? mall.nearestNav(xz(p), level: level),
              let b = mall.nearestNav(xz(q), level: ql, mustSee: true) ?? mall.nearestNav(xz(q), level: ql) else { return [] }
        let ids = route(mall, from: a, to: b)
        if ids.isEmpty { return [] }
        var out: [NavPoint] = []
        for (k, id) in ids.enumerated() {
            var esc = -1
            if k > 0 { esc = mall.edges[ids[k - 1]].first { $0.to == id }?.esc ?? -1 }
            let n = mall.nav[id]
            out.append(NavPoint(pos: n.pos, level: n.level, esc: esc, node: id))
        }
        out.append(NavPoint(pos: q, level: ql, esc: -1, node: -1))
        return out
    }
}

/// Binary min-heap of (priority, value).
struct MinHeap {
    private var a: [(Float, Int)] = []
    var isEmpty: Bool { a.isEmpty }
    mutating func push(_ p: Float, _ v: Int) {
        a.append((p, v))
        var i = a.count - 1
        while i > 0 {
            let parent = (i - 1) / 2
            if a[parent].0 <= a[i].0 { break }
            a.swapAt(parent, i); i = parent
        }
    }
    mutating func pop() -> (Float, Int)? {
        guard !a.isEmpty else { return nil }
        let top = a[0]
        let last = a.removeLast()
        if !a.isEmpty {
            a[0] = last
            var i = 0
            while true {
                let l = 2 * i + 1, r = l + 1
                var m = i
                if l < a.count && a[l].0 < a[m].0 { m = l }
                if r < a.count && a[r].0 < a[m].0 { m = r }
                if m == i { break }
                a.swapAt(i, m); i = m
            }
        }
        return top
    }
}
