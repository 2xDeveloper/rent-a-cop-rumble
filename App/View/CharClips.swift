import Foundation
import simd

// Clip library: every .rcclip is loaded once (lazily, thread safe) and shared by all characters. Pair offsets for
// two-person moves come from clips.json (the index of the clip set); a few per-clip fixes live here.

enum CharClipLib {
    private static let lock = NSLock()
    private static var cache: [String: RCClip] = [:]
    private static var missing: Set<String> = []
    private static var pairs: [String: ClipPair]? = nil

    /// Clip by id ("walk", "jab"...), nil when the file is not in the bundle.
    static func clip(_ id: String) -> RCClip? {
        lock.lock()
        if let c = cache[id] { lock.unlock(); return c }
        if missing.contains(id) { lock.unlock(); return nil }
        lock.unlock()
        if PerfLog.on { PerfLog.clipMiss += 1 }
        guard let c = RCClip.load(id) else {
            lock.lock(); missing.insert(id); lock.unlock()
            return nil
        }
        c.pair = pairTable()[id]
        tweak(c)
        lock.lock()
        if let other = cache[id] { lock.unlock(); return other }
        cache[id] = c
        lock.unlock()
        return c
    }

    /// True when the clip files ship with the app (the mocap runtime is usable).
    static var available: Bool { clip("idle") != nil }

    /// Loads a set of clips (background warm-up).
    static func preload(_ ids: [String]) { for i in ids { _ = clip(i) } }

    private static func pairTable() -> [String: ClipPair] {
        lock.lock()
        if let p = pairs { lock.unlock(); return p }
        lock.unlock()
        var out: [String: ClipPair] = [:]
        if let u = CharRes.url("clips", "json"), let d = try? Data(contentsOf: u),
           let obj = try? JSONSerialization.jsonObject(with: d) as? [String: Any] {
            for (id, v) in obj {
                guard let e = v as? [String: Any], let p = e["pair"] as? [String: Any], let partner = p["partner"] as? String else { continue }
                var off = V3.zero
                if let a = p["partnerOffset"] as? [NSNumber], a.count == 3 { off = V3(a[0].floatValue, a[1].floatValue, a[2].floatValue) }
                let yaw = ((p["partnerYawDeg"] as? NSNumber)?.floatValue ?? 0) * Float.pi / 180
                let ar = (p["applyRoot"] as? Bool) ?? false
                out[id] = ClipPair(partner: partner, offset: off, yaw: yaw, applyRoot: ar)
            }
        }
        lock.lock(); pairs = out; lock.unlock()
        return out
    }

    /// Per-clip corrections.
    private static func tweak(_ c: RCClip) {
        switch c.id {
        case "laying_moan": c.hipsY = -0.86            // captured lying on a 0.9 m high surface
        default: break
        }
        // clips whose hips travel far from the origin (pair takes that start apart): remember the mean
        // horizontal offset so the body can be drawn on its own origin and the partner offset compensated
        if !c.inPlace && c.pair != nil && !c.hips.isEmpty {
            var s = V3.zero
            for h in c.hips { s += V3(h.x, 0, h.z) }
            c.center = s / Float(c.hips.count)
        }
    }

    /// First impact event (strike clips), frame index or nil.
    static func impactFrame(_ c: RCClip) -> Int? { c.events.first(where: { $0.name == "impact" })?.frame }

    /// Every installed clip id, sorted (harness lineup). Empty without clips.json.
    static func allIds() -> [String] {
        guard let u = CharRes.url("clips", "json"), let d = try? Data(contentsOf: u),
              let obj = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { return [] }
        return obj.keys.filter { !$0.hasPrefix("test_") && CharRes.url("clip_" + $0, "rcclip") != nil }.sorted()
    }
}

/// A locomotion family: the idle clip + the speed chain (anchor speed m/s where each clip has full weight) + the
/// optional back / strafe loops used at low speed when moving sideways or backwards.
struct LocoSet: Equatable {
    var idle: String
    var chain: [(id: String, anchor: Float)]
    var back: String? = nil
    var left: String? = nil
    var right: String? = nil
    var idleRate: Float = 1

    static func == (a: LocoSet, b: LocoSet) -> Bool {
        a.idle == b.idle && a.chain.count == b.chain.count && zip(a.chain, b.chain).allSatisfy { $0.id == $1.id } && a.back == b.back
    }

    static let normal = LocoSet(idle: "idle", chain: [("walk", 1.0), ("jog", 2.0), ("run", 3.6), ("sprint", 5.8)],
                                back: "walk_back", left: "strafe_l", right: "strafe_r")
    static let guardIdle = LocoSet(idle: "idle_alert", chain: [("walk", 1.0), ("jog", 2.0), ("run", 3.6), ("sprint", 5.8)],
                                   back: "walk_back", left: "strafe_l", right: "strafe_r")
    static let fight = LocoSet(idle: "fight_idle", chain: [("box_step", 0.6), ("run", 3.7)], back: "walk_back", left: "strafe_l", right: "strafe_r")
    static let sneak = LocoSet(idle: "idle", chain: [("sneak", 1.6), ("run", 3.7), ("sprint", 6.0)])
    static let flee = LocoSet(idle: "terrified", chain: [("walk", 1.0), ("goofy_run", 2.8), ("sprint", 6.0)])
    static let thiefRun = LocoSet(idle: "idle", chain: [("sneak", 1.6), ("run_look_back", 3.4), ("sprint", 6.0)])
    static let drunk = LocoSet(idle: "drunk_walk", chain: [("drunk_walk", 1.0)], idleRate: 0.15)
    static let injured = LocoSet(idle: "idle", chain: [("injured_walk", 1.4)])
    static let crouch = LocoSet(idle: "crouch_walk", chain: [("crouch_walk", 1.1)], idleRate: 0)
    static let text = LocoSet(idle: "texting", chain: [("text_walk", 0.9), ("walk", 1.6), ("jog", 2.6)])
    static let pistol = LocoSet(idle: "pistol_idle", chain: [("pistol_walk", 1.6), ("run", 3.7), ("sprint", 6.0)],
                                back: "walk_back", left: "strafe_l", right: "strafe_r")
    static let monster = LocoSet(idle: "mon_walk", chain: [("mon_walk", 2.0), ("mon_run", 5.0)], idleRate: 0)   // scare: frozen mid-stride, never the human idle
}
