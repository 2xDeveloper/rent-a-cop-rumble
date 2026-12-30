import Foundation
import simd

// Snapshot buffering and interpolation (client), and tick-to-frame smoothing (host/solo).
// Discrete state (pose, act, ids, team, incidents...) comes from the newer snapshot; positions/yaw/speed are lerped.

/// Small thread-confined queue with a lock (MPC queue pushes, game loop drains).
final class Mailbox<T> {
    private let lock = NSLock()
    private var items: [T] = []
    private let cap: Int
    init(cap: Int = 400) { self.cap = cap }
    func push(_ x: T) {
        lock.lock()
        if items.count >= cap { items.removeFirst(items.count / 2) }   // never grow unbounded when nobody drains
        items.append(x)
        lock.unlock()
    }
    func drain() -> [T] {
        lock.lock(); defer { lock.unlock() }
        if items.isEmpty { return [] }
        let r = items
        items.removeAll(keepingCapacity: true)
        return r
    }
    func clear() { lock.lock(); items.removeAll(); lock.unlock() }
}

enum SnapInterp {
    @inline(__always) static func lerpAngle(_ a: Float, _ b: Float, _ t: Float) -> Float { wrapAngle(a + wrapAngle(b - a) * t) }

    /// Blend a (older) → b (newer) at t in 0...1.
    static func blend(_ a: WorldSnapshot, _ b: WorldSnapshot, t: Float) -> WorldSnapshot {
        if t >= 0.999 || a.tick == b.tick { return b }
        var out = b
        out.time = a.time + (b.time - a.time) * Double(t)
        let n = out.chars.count
        for i in 0..<n {
            let id = out.chars[i].id
            var src: CharSnap? = nil
            if i < a.chars.count && a.chars[i].id == id { src = a.chars[i] } else {
                for c in a.chars where c.id == id { src = c; break }
            }
            guard let p = src, out.chars[i].pose != .gone else { continue }
            let q = out.chars[i]
            if dist2(p.pos, q.pos) > 6 || abs(p.pos.y - q.pos.y) > 8 { continue }     // teleport / respawn: no lerp
            out.chars[i].pos = p.pos + (q.pos - p.pos) * t
            out.chars[i].yaw = lerpAngle(p.yaw, q.yaw, t)
            out.chars[i].pitch = lerpf(p.pitch, q.pitch, t)
            out.chars[i].speed = lerpf(p.speed, q.speed, t)
            out.chars[i].vel = p.vel + (q.vel - p.vel) * t
        }
        for i in 0..<out.vehs.count {
            let id = out.vehs[i].id
            var src: VehSnap? = nil
            if i < a.vehs.count && a.vehs[i].id == id { src = a.vehs[i] } else {
                for v in a.vehs where v.id == id { src = v; break }
            }
            guard let p = src else { continue }
            let q = out.vehs[i]
            if dist2(p.pos, q.pos) > 6 { continue }
            out.vehs[i].pos = p.pos + (q.pos - p.pos) * t
            out.vehs[i].yaw = lerpAngle(p.yaw, q.yaw, t)
            out.vehs[i].speed = lerpf(p.speed, q.speed, t)
            out.vehs[i].steer = lerpf(p.steer, q.steer, t)
        }
        for i in 0..<out.props.count where out.props[i].heldBy == 0 {
            let id = out.props[i].id
            if let p = a.props.first(where: { $0.id == id }), p.heldBy == 0, dist2(p.pos, out.props[i].pos) < 6 {
                out.props[i].pos = p.pos + (out.props[i].pos - p.pos) * t
            }
        }
        return out
    }
}

/// Client-side buffer of host snapshots, ordered by host time.
struct SnapBuffer {
    private(set) var snaps: [WorldSnapshot] = []
    var latest: WorldSnapshot? { snaps.last }
    var isEmpty: Bool { snaps.isEmpty }

    mutating func clear() { snaps.removeAll(keepingCapacity: true) }

    mutating func add(_ s: WorldSnapshot) {
        // host sim time restarted (new match): drop the old history
        if let l = snaps.last, s.time < l.time - 5 { snaps.removeAll(keepingCapacity: true) }
        if snaps.contains(where: { $0.tick == s.tick }) { return }
        var i = snaps.count
        while i > 0 && snaps[i - 1].time > s.time { i -= 1 }
        snaps.insert(s, at: i)
        if snaps.count > 10 { snaps.removeFirst(snaps.count - 10) }
    }

    /// The world as it was at host time `clock` (clamped to what we have).
    func sample(at clock: Double) -> WorldSnapshot? {
        guard let first = snaps.first, let last = snaps.last else { return nil }
        if clock <= first.time { return first }
        if clock >= last.time { return last }
        var i = snaps.count - 1
        while i > 0 && snaps[i - 1].time > clock { i -= 1 }
        let a = snaps[i - 1], b = snaps[i]
        let span = b.time - a.time
        let t = span > 0.0001 ? Float((clock - a.time) / span) : 1
        return SnapInterp.blend(a, b, t: t)
    }
}
