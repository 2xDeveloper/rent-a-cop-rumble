import Foundation
import simd

// The mocap animator of one character: a base layer (speed-matched locomotion blend or a full-body clip), an
// upper-body layer from the Spine up (strikes, aim, phone...), procedural aim pitch, and pose-snapshot crossfades
// (every switch freezes the current output and fades from it, so ragdoll -> get-up, clip -> clip and layer changes
// never pop). Output: CharPose on the canonical skeleton (rotations + Hips offset in metres). No per-frame allocation.

final class CharAnimator {
    let model: CharModel
    var scale: Float = 1                  // instance scale (height variety): natural ground speeds scale with it
    let out = CharPose()
    private let live = CharPose()
    private let tmp = CharPose()
    private let acc = CharPose()
    private let fadeFrom = CharPose()
    private var fadeT: Float = 1
    private var fadeDur: Float = 0.2
    private var started = false

    // base layer
    private(set) var choice = ClipChoice(base: "idle")
    private(set) var baseClip: RCClip?
    private(set) var baseT: Float = 0     // seconds inside the base clip (clip time, not wall time)
    private var ownT: Float = 0
    private var idleT: Float = 0
    private var cyclePos: Float = 0
    private var vSmooth: Float = 0
    private var dirF: Float = 1, dirB: Float = 0, dirL: Float = 0, dirR: Float = 0
    private var lastClockT: Float = -1
    /// Root track of the base clip at baseT (x, 0, z in metres, yaw) relative to `from` (pair alignment, falls).
    private(set) var rootNow = SIMD4<Float>(0, 0, 0, 0)

    // upper layer
    private(set) var upperClip: RCClip?
    private var upperT: Float = 0
    private var upperOwn: Float = 0
    private var upperLastClock: Float = -1

    // procedural
    var aimPitch: Float = 0               // look pitch (rad, + up) applied over the spine / neck
    var aimWeight: Float = 0
    var recoil: Float = 0                 // 0...1 kick (pistol shots)
    var fingers = true                    // sample finger tracks (close characters only)
    /// Seconds of the current base choice (one-shot progress for callers).
    private(set) var choiceAge: Float = 0
    /// Footfalls of this update (bit 0 left, bit 1 right) from the dominant locomotion clip's step events.
    private(set) var steps: UInt8 = 0
    /// Playback rate cap for speed matching (monster: lumbering strides slide a bit instead of frantic legs).
    var maxRate: Float = 2.2

    private static let upperMask: [Float] = {
        var m = [Float](repeating: 0, count: CharModel.B.count)
        m[1] = 0.3; m[2] = 0.65; m[3] = 1; m[4] = 1; m[5] = 0.85
        for k in 6...43 { m[k] = 1 }
        return m
    }()
    private var spineAxis: [V3] = []      // model X axis in each spine bone's local frame (aim pitch)
    private static let aimShare: [Float] = [0.2, 0.25, 0.3, 0.12, 0.13]
    private static let aimBones = [CharModel.B.spine, CharModel.B.spine1, CharModel.B.spine2, CharModel.B.neck, CharModel.B.head]

    init(model: CharModel) {
        self.model = model
        for k in [CharModel.B.spine, CharModel.B.spine1, CharModel.B.spine2, CharModel.B.neck, CharModel.B.head] {
            if model.has(k) { spineAxis.append(model.restWorldQ[model.local[k]].inverse.act(V3(1, 0, 0))) } else { spineAxis.append(V3(1, 0, 0)) }
        }
        for k in 0..<CharModel.B.count where model.has(k) { out.q[k] = model.restQ[model.local[k]] }
        idleT = Float.random(in: 0...8)
    }

    /// Freezes the current output and crossfades from it over `dur` seconds (any discrete change).
    func snapshotFade(_ dur: Float) {
        guard started else { return }
        fadeFrom.copy(from: out)
        fadeT = 0
        fadeDur = max(dur, 0.01)
    }

    /// Start from a given pose (ragdoll end): the next frames fade from it.
    func fadeFromPose(_ p: CharPose, dur: Float) {
        fadeFrom.copy(from: p)
        out.copy(from: p)
        fadeT = 0
        fadeDur = max(dur, 0.01)
        started = true
    }

    // MARK: per frame

    /// Advances the animation. `poseT` / `actT` drive clips on the snapshot clocks; `vel` (world) + `yaw` pick the
    /// locomotion direction. `sync` (pair bottom) forces the base clip time to the partner's.
    func update(_ c: ClipChoice, speed: Float, vel: V3, yaw: Float, poseT: Float, actT: Float, dt: Float, sync: Float? = nil) {
        let dt = max(0, min(dt, 0.1))
        // ---- choice changes -> crossfade
        let baseChanged = c.base != choice.base || c.loco != choice.loco || c.key != choice.key || (c.loco == nil && c.from != choice.from)
        let upperChanged = c.upper != choice.upper
        if started && (baseChanged || upperChanged) {
            snapshotFade(baseChanged ? c.fade : max(0.08, min(c.fade, 0.18)))
        }
        if baseChanged || !started {
            baseClip = c.loco == nil ? CharClipLib.clip(c.base) : nil
            ownT = 0
            lastClockT = -1
            choiceAge = 0
            if c.loco != nil && choice.loco == nil { cyclePos = Float.random(in: 0...0.2) }
        }
        if upperChanged || !started {
            upperClip = c.upper.flatMap { CharClipLib.clip($0) }
            upperOwn = 0
            upperLastClock = -1
        }
        choice = c
        choiceAge += dt
        steps = 0
        fadeT += dt
        idleT += dt
        // smoothed speed + direction (character space)
        vSmooth += (speed - vSmooth) * min(1, dt * 10)
        if vSmooth < 0.02 && speed < 0.02 { vSmooth = 0 }
        let f = V3(-sin(yaw), 0, -cos(yaw)), r = V3(cos(yaw), 0, -sin(yaw))
        let vf = simd_dot(vel, f), vr = simd_dot(vel, r)
        let vh = sqrt(vf * vf + vr * vr)
        var tf: Float = 1, tb: Float = 0, tl: Float = 0, tr: Float = 0
        if vh > 0.25 && vSmooth < 3.2 {
            let cf = vf / vh, cr = vr / vh
            tf = cf > 0 ? cf * cf : 0
            tb = cf < 0 ? cf * cf : 0
            tr = cr > 0 ? cr * cr : 0
            tl = cr < 0 ? cr * cr : 0
        }
        let k = min(1, dt * 8)
        dirF += (tf - dirF) * k; dirB += (tb - dirB) * k; dirL += (tl - dirL) * k; dirR += (tr - dirR) * k

        // ---- base layer
        if let set = c.loco {
            evalLoco(set, dt: dt)
            rootNow = .zero
        } else if let clip = baseClip {
            let t = baseTime(c, clip: clip, poseT: poseT, actT: actT, dt: dt, sync: sync)
            baseT = t
            sample(clip, t, loop: c.loop && !c.pingPong, into: live)
            if c.stripYaw, clip.root != nil { stripYaw(clip, t, c.from, live) }
            if clip.root != nil {
                let r0 = clip.rootAt(c.from), r1 = clip.rootAt(t)
                let d = r1 - r0
                rootNow = SIMD4<Float>(d.x * model.hipHeight, 0, d.z * model.hipHeight, d.w)
            } else { rootNow = .zero }
        } else {
            evalLoco(.normal, dt: dt)
            rootNow = .zero
        }

        // ---- upper layer
        if let uc = upperClip {
            var t: Float
            switch c.upperClock {
            case .act: t = c.upperFrom + actT * c.upperRate
            case .pose: t = c.upperFrom + poseT * c.upperRate
            case .own: upperOwn += dt * c.upperRate; t = c.upperFrom + upperOwn
            }
            if c.upperClock != .own {
                let ck = c.upperClock == .act ? actT : poseT
                if upperLastClock >= 0 && ck < upperLastClock - 0.05 { snapshotFade(0.08) }   // re-pressed: restart
                upperLastClock = ck
            }
            if !c.upperLoop { t = min(t, uc.playLength) }
            upperT = t
            sample(uc, t, loop: c.upperLoop, into: tmp)
            let m = CharAnimator.upperMask
            for k in 1..<CharModel.B.count where m[k] > 0 && model.has(k) {
                if !fingers && CharModel.B.isFinger(k) { continue }
                live.q[k] = m[k] >= 1 ? tmp.q[k] : CharAnimator.nlerp(live.q[k], tmp.q[k], m[k])
            }
        }

        // ---- procedural aim pitch over the spine + neck (+ recoil)
        let pitchW = aimWeight
        if pitchW > 0.001 || recoil > 0.001 {
            let p = clampf(aimPitch, -1.1, 1.1) * pitchW
            let share = CharAnimator.aimShare
            let ks = CharAnimator.aimBones
            for i in 0..<5 where model.has(ks[i]) {
                var a = p * share[i]
                if i == 2 || i == 1 { a += recoil * 0.12 }
                live.q[ks[i]] = simd_normalize(live.q[ks[i]] * simd_quatf(angle: a, axis: spineAxis[i]))
            }
        }

        // ---- crossfade from the frozen pose
        if fadeT < fadeDur && started {
            let w = smooth01(fadeT / fadeDur)
            for k in 0..<CharModel.B.count where model.has(k) {
                out.q[k] = CharAnimator.nlerp(fadeFrom.q[k], live.q[k], w)
            }
            out.hips = fadeFrom.hips + (live.hips - fadeFrom.hips) * w
        } else {
            out.copy(from: live)
        }
        started = true
    }

    /// Clip time for the base clip from its clock (+ ping-pong, clamp, sync).
    private func baseTime(_ c: ClipChoice, clip: RCClip, poseT: Float, actT: Float, dt: Float, sync: Float?) -> Float {
        if let s = sync { return s }
        let end = c.to > c.from ? c.to : clip.playLength
        var t: Float
        switch c.clock {
        case .pose, .act:
            let ck = c.clock == .pose ? poseT : actT
            if lastClockT >= 0 && ck < lastClockT - 0.05 { snapshotFade(c.fade) }     // the same move again: restart
            lastClockT = ck
            t = c.from + ck * c.rate
        case .own:
            ownT += dt * c.rate
            t = c.from + ownT
        }
        if c.pingPong {
            let span = max(end - c.from, 0.05)
            let u = (t - c.from).truncatingRemainder(dividingBy: 2 * span)
            t = c.from + (u < span ? u : 2 * span - u)
        } else if !c.loop {
            t = min(t, end)
        } else if c.to > c.from {
            let span = c.to - c.from
            t = c.from + (t - c.from).truncatingRemainder(dividingBy: span)
        }
        return t
    }

    /// True when a one-shot base clip reached its end.
    var baseDone: Bool {
        guard choice.loco == nil, !choice.loop, let c = baseClip else { return true }
        let end = choice.to > choice.from ? choice.to : c.playLength
        return baseT >= end - 0.02
    }

    // MARK: locomotion

    private func natural(_ c: RCClip, anchor: Float) -> Float {
        let v = c.groundSpeed * model.hipHeight * scale
        return v > 0.05 ? v : max(anchor, 0.3)
    }

    /// Cycle length (m per gait cycle) of a locomotion clip.
    private func cycleLen(_ c: RCClip, anchor: Float) -> Float {
        max(0.2, natural(c, anchor: anchor) * c.playLength / Float(c.cycles))
    }

    private func cycleTime(_ c: RCClip, at pos: Float? = nil) -> Float {
        let n = Float(c.cycles)
        var u = (pos ?? cyclePos).truncatingRemainder(dividingBy: n)
        if u < 0 { u += n }
        return Float(c.stepFrame) / 30 + u / n * c.playLength
    }

    private func evalLoco(_ set: LocoSet, dt: Float) {
        let v = vSmooth
        let moveW = smooth01((v - 0.06) / 0.4)
        // forward chain: two neighbours by anchor speed
        var ia = 0, ib = 0
        var w: Float = 0
        let ch = set.chain
        if ch.count > 1 {
            if v <= ch[0].anchor { ia = 0; ib = 0 }
            else if v >= ch[ch.count - 1].anchor { ia = ch.count - 1; ib = ia }
            else {
                for i in 0..<(ch.count - 1) where v >= ch[i].anchor && v < ch[i + 1].anchor {
                    ia = i; ib = i + 1
                    w = smooth01((v - ch[i].anchor) / (ch[i + 1].anchor - ch[i].anchor))
                }
            }
        }
        let ca = ch.isEmpty ? nil : CharClipLib.clip(ch[ia].id)
        let cb = ch.isEmpty ? nil : CharClipLib.clip(ch[ib].id)
        let useDir = v < 3.2 && set.back != nil
        let cBack = useDir && dirB > 0.02 ? set.back.flatMap { CharClipLib.clip($0) } : nil
        let cLeft = useDir && dirL > 0.02 ? set.left.flatMap { CharClipLib.clip($0) } : nil
        let cRight = useDir && dirR > 0.02 ? set.right.flatMap { CharClipLib.clip($0) } : nil
        // blended cycle length -> cadence
        var lenF: Float = 1.2
        if let a = ca { lenF = cycleLen(a, anchor: ch[ia].anchor) }
        if let b = cb, ib != ia { lenF = lenF * (1 - w) + cycleLen(b, anchor: ch[ib].anchor) * w }
        var wF = useDir ? dirF : 1
        let wB = cBack != nil ? dirB : 0, wL = cLeft != nil ? dirL : 0, wR = cRight != nil ? dirR : 0
        if wF + wB + wL + wR < 0.01 { wF = 1 }
        let tot = wF + wB + wL + wR
        var len = lenF * wF
        if let c = cBack { len += cycleLen(c, anchor: 1) * wB }
        if let c = cLeft { len += cycleLen(c, anchor: 1.4) * wL }
        if let c = cRight { len += cycleLen(c, anchor: 1.4) * wR }
        len /= tot
        let prevPos = cyclePos
        if moveW > 0 {
            // speed matched: cadence = speed / blended stride (capped: faster than the cap the feet slide a little)
            var adv = max(v, 0.3) * dt / max(len, 0.2)
            if let d = ca {
                let own = Float(d.cycles) / max(d.playLength, 0.1) * dt       // the clip's own cadence
                adv = min(adv, own * maxRate)
            }
            cyclePos += adv
        }
        // footfalls of the dominant clip
        if moveW > 0.5, let d = (ia == ib || w < 0.5) ? ca : cb, !d.events.isEmpty {
            let n = Float(d.frames)
            let a = (cycleTime(d, at: prevPos) * 30).truncatingRemainder(dividingBy: n)
            let b = (cycleTime(d, at: cyclePos) * 30).truncatingRemainder(dividingBy: n)
            for e in d.events where e.name.hasPrefix("step_") {
                let f = Float(e.frame)
                let hit = b >= a ? (f > a && f <= b) : (f > a && f <= n) || f <= b
                if hit { steps |= e.name == "step_l" ? 1 : 2 }
            }
        }
        // idle
        var haveIdle = false
        if moveW < 0.999, let ic = CharClipLib.clip(set.idle) {
            let it = set.idleRate == 1 ? idleT : idleT * set.idleRate
            sample(ic, it, loop: true, into: live)
            haveIdle = true
        }
        if moveW <= 0.001 && haveIdle { return }
        // moving blend into acc (incremental weighted average)
        var accW: Float = 0
        func addTo(_ c: RCClip?, _ wt: Float) {
            guard let c = c, wt > 0.005 else { return }
            if accW <= 0 {
                sample(c, cycleTime(c), loop: true, into: acc)
                accW = wt
                return
            }
            sample(c, cycleTime(c), loop: true, into: tmp)
            accW += wt
            blendInto(acc, tmp, wt / accW)
        }
        if ia == ib { addTo(ca, wF) } else { addTo(ca, wF * (1 - w)); addTo(cb, wF * w) }
        addTo(cBack, wB)
        addTo(cLeft, wL)
        addTo(cRight, wR)
        if accW <= 0 { return }
        if haveIdle { blendInto(live, acc, moveW) } else { live.copy(from: acc) }
    }

    // MARK: sampling

    private func sample(_ c: RCClip, _ t: Float, loop: Bool, into p: CharPose) {
        let (f0, f1, a) = c.frameAt(t, loop: loop)
        let m = model
        let fin = fingers
        for k in 0..<CharModel.B.count where m.local[k] >= 0 {
            if !fin && CharModel.B.isFinger(k) { continue }
            let q0 = c.q(f0, k).vector, q1 = c.q(f1, k).vector
            let v = q0 + (q1 - q0) * a
            let l = simd_length(v)
            p.q[k] = l > 1e-6 ? simd_quatf(vector: v / l) : simd_quatf(ix: 0, iy: 0, iz: 0, r: 1)
        }
        let h = c.hips[f0] + (c.hips[f1] - c.hips[f0]) * a
        p.hips = (h - c.center) * m.hipHeight + V3(0, c.hipsY, 0)
    }

    /// Removes the clip's root heading change (relative to `from`) from the Hips rotation + offset.
    private func stripYaw(_ c: RCClip, _ t: Float, _ from: Float, _ p: CharPose) {
        let dy = c.rootAt(t).w - c.rootAt(from).w
        if abs(dy) < 1e-4 { return }
        let q = simd_quatf(angle: -dy, axis: V3(0, 1, 0))
        p.q[0] = simd_normalize(q * p.q[0])
        p.hips = q.act(p.hips)
    }

    private func blendInto(_ a: CharPose, _ b: CharPose, _ w: Float) {
        for k in 0..<CharModel.B.count where model.local[k] >= 0 {
            if !fingers && CharModel.B.isFinger(k) { continue }
            a.q[k] = CharAnimator.nlerp(a.q[k], b.q[k], w)
        }
        a.hips = a.hips + (b.hips - a.hips) * w
    }

    @inline(__always) static func nlerp(_ a: simd_quatf, _ b: simd_quatf, _ w: Float) -> simd_quatf {
        let va = a.vector
        var vb = b.vector
        if simd_dot(va, vb) < 0 { vb = -vb }
        let v = va + (vb - va) * w
        let l = simd_length(v)
        return l > 1e-6 ? simd_quatf(vector: v / l) : a
    }

    /// Current base clip time (pair bottoms read their top's).
    var baseClipTime: Float { baseT }
    /// The two-person clip this character drives as the top (base clip, or an upper-body carry while walking).
    var pairClip: RCClip? {
        if let b = baseClip, choice.loco == nil, b.pair != nil { return b }
        if let u = upperClip, u.pair != nil { return u }
        return nil
    }
    var pairTime: Float {
        if let b = baseClip, choice.loco == nil, b.pair != nil { return baseT }
        return upperT
    }
}
