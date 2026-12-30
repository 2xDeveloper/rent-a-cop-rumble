import Foundation
import simd

// Client-side verlet ragdoll (visual only): 15 particles, distance constraints, gravity, floors via Mall.groundBelow,
// walls via Mall.pushOut. The authoritative pelvis position from the snapshot softly drags the whole body so every
// phone agrees on where bodies end up.

final class CharRagdoll {
    static let iHead = 0, iChest = 1, iPelvis = 2, iShL = 3, iShR = 4, iElL = 5, iElR = 6, iHandL = 7, iHandR = 8
    static let iHipL = 9, iHipR = 10, iKneeL = 11, iKneeR = 12, iFootL = 13, iFootR = 14
    static let count = 15
    /// Harness override: flat floor at this height, no wall collisions.
    static var floorOverride: Float? = nil

    private struct Con { var a: Int; var b: Int; var rest: Float; var isMin: Bool }

    var pos = [V3](repeating: V3(0, 0, 0), count: CharRagdoll.count)
    private var prev = [V3](repeating: V3(0, 0, 0), count: CharRagdoll.count)
    private var rad: [Float] = [0.13, 0.12, 0.11, 0.07, 0.07, 0.05, 0.05, 0.05, 0.05, 0.08, 0.08, 0.07, 0.07, 0.07, 0.07]
    private var invMass: [Float] = [1.0, 0.7, 0.55, 1.1, 1.1, 1.3, 1.3, 1.5, 1.5, 0.9, 0.9, 1.1, 1.1, 1.3, 1.3]
    private var cons: [Con] = []
    private var scale: Float = 1
    private var acc: Float = 0
    private var calm: Float = 0
    var settled = false
    private var frame = 0
    private var levelHint = 0

    /// Constraints from the starting pose: bone lengths are measured, so any rig proportions stay consistent.
    private func build(_ sc: Float) {
        scale = sc
        cons.removeAll(keepingCapacity: true)
        func add(_ a: Int, _ b: Int) { cons.append(Con(a: a, b: b, rest: simd_length(pos[a] - pos[b]), isMin: false)) }
        func addMin(_ a: Int, _ b: Int, _ rest: Float) { cons.append(Con(a: a, b: b, rest: rest * sc, isMin: true)) }
        let H = CharRagdoll.iHead, C = CharRagdoll.iChest, P = CharRagdoll.iPelvis
        let SL = CharRagdoll.iShL, SR = CharRagdoll.iShR, EL = CharRagdoll.iElL, ER = CharRagdoll.iElR
        let HL = CharRagdoll.iHandL, HR = CharRagdoll.iHandR, GL = CharRagdoll.iHipL, GR = CharRagdoll.iHipR
        let KL = CharRagdoll.iKneeL, KR = CharRagdoll.iKneeR, FL = CharRagdoll.iFootL, FR = CharRagdoll.iFootR
        add(C, H); add(P, C)
        add(C, SL); add(C, SR); add(P, SL); add(P, SR); add(SL, SR)
        add(P, GL); add(P, GR); add(GL, GR)
        add(C, GL); add(C, GR); add(SL, GL); add(SR, GR); add(SL, GR); add(SR, GL)
        add(H, SL); add(H, SR)
        addMin(H, P, 0.62)
        add(SL, EL); add(EL, HL); add(SR, ER); add(ER, HR)
        add(GL, KL); add(KL, FL); add(GR, KR); add(KR, FR)
        addMin(SL, HL, 0.2); addMin(SR, HR, 0.2)
        addMin(GL, FL, 0.3); addMin(GR, FR, 0.3)
        addMin(HL, GL, 0.1); addMin(HR, GR, 0.1)
    }

    func start(positions: [V3], vel: V3, scale sc: Float) {
        for i in 0..<CharRagdoll.count {
            pos[i] = positions[i]
            prev[i] = positions[i] - vel * (1.0 / 60.0)
        }
        build(sc)
        settled = false
        calm = 0
        acc = 0
    }

    /// Adds a velocity (m/s) to every particle; the head/hands lead and the feet lag a bit so bodies tumble.
    func kick(_ v: V3) {
        let h: Float = 1.0 / 60.0
        for i in 0..<CharRagdoll.count {
            var m: Float = 1
            switch i {
            case CharRagdoll.iHead: m = 1.12
            case CharRagdoll.iHandL, CharRagdoll.iHandR: m = 1.08
            case CharRagdoll.iFootL, CharRagdoll.iFootR: m = 0.86
            case CharRagdoll.iKneeL, CharRagdoll.iKneeR: m = 0.93
            default: break
            }
            prev[i] -= v * m * h
        }
        settled = false
        calm = 0
    }

    /// Hard-moves the whole body (teleports from the host, big corrections).
    private func shift(_ d: V3) {
        for i in 0..<CharRagdoll.count { pos[i] += d; prev[i] += d }
    }

    func step(dt: Float, pelvisTarget: V3) {
        // authoritative drag: horizontal always, vertical only when far off (falls between floors)
        let err = pelvisTarget - pos[CharRagdoll.iPelvis]
        let errH = V2(err.x, err.z)
        let eh = simd_length(errH)
        var corr = V3(0, 0, 0)
        if eh > 3.0 { corr.x = err.x; corr.z = err.z }
        else if eh > 0.02 {
            let f = 1 - exp(-7 * dt)
            corr.x = err.x * f; corr.z = err.z * f
        }
        if abs(err.y) > 1.2 {
            let f: Float = abs(err.y) > 4 ? 1 : 1 - exp(-4 * dt)
            corr.y = err.y * f
        }
        if corr != V3(0, 0, 0) { shift(corr); if simd_length(corr) > 0.01 { settled = false; calm = 0 } }
        if settled { return }
        acc += min(dt, 0.1)
        var steps = 0
        let h: Float = 1.0 / 60.0
        while acc >= h && steps < 3 {
            acc -= h
            steps += 1
            integrate(h)
        }
        if steps == 3 { acc = 0 }
        wallPass()
        // settle detection
        var e: Float = 0
        for i in 0..<CharRagdoll.count { e += simd_length_squared(pos[i] - prev[i]) }
        if e < 0.00004 { calm += dt } else { calm = 0 }
        if calm > 0.6 { settled = true }
    }

    private func integrate(_ h: Float) {
        let g = Tune.gravity * h * h
        for i in 0..<CharRagdoll.count {
            let cur = pos[i]
            var v = (cur - prev[i]) * 0.997
            v.y -= g
            prev[i] = cur
            pos[i] = cur + v
        }
        for _ in 0..<5 { solve() }
        ground()
        for _ in 0..<2 { solve() }
        ground()
    }

    private func solve() {
        for c in cons {
            let d = pos[c.b] - pos[c.a]
            let dist = simd_length(d)
            if dist < 1e-6 { continue }
            if c.isMin && dist >= c.rest { continue }
            let wa = invMass[c.a], wb = invMass[c.b]
            let diff = (dist - c.rest) / dist / (wa + wb)
            pos[c.a] += d * (diff * wa)
            pos[c.b] -= d * (diff * wb)
        }
    }

    private func floorAt(_ p: V3) -> Float {
        if let f = CharRagdoll.floorOverride { return f }
        if let g = Mall.shared.groundBelow(V2(p.x, p.z), y: p.y, tolerance: 0.5) { return g.y }
        return p.y > -20 ? 0 : p.y
    }

    private func ground() {
        for i in 0..<CharRagdoll.count {
            let r = rad[i] * scale
            let f = floorAt(pos[i]) + r
            if pos[i].y < f {
                let vy = pos[i].y - prev[i].y
                pos[i].y = f
                prev[i].y = f + vy * 0.18        // little bounce
                // friction on the floor
                let fr: Float = 0.28
                prev[i].x += (pos[i].x - prev[i].x) * fr
                prev[i].z += (pos[i].z - prev[i].z) * fr
            }
        }
    }

    private func wallPass() {
        if CharRagdoll.floorOverride != nil { return }
        frame += 1
        let lv = Mall.levelOf(y: pos[CharRagdoll.iPelvis].y + 0.3)
        levelHint = lv
        for i in 0..<CharRagdoll.count {
            let r = max(rad[i] * scale, 0.06)
            var p2 = V2(pos[i].x, pos[i].z)
            let push = Mall.shared.pushOut(&p2, level: lv, y: pos[i].y - r, height: r * 2, radius: r)
            if push.x != 0 || push.y != 0 {
                pos[i].x = p2.x; pos[i].z = p2.y
                prev[i].x = pos[i].x; prev[i].z = pos[i].z
            }
        }
    }

    var headPos: V3 { pos[CharRagdoll.iHead] }
    var pelvisPos: V3 { pos[CharRagdoll.iPelvis] }
}
