import SceneKit
import UIKit
import simd

// The night camera. SCNCamera's own post (it needs wantsHDR; no SCNTechnique): film grain (also
// dithers dark gradients on 8-bit OLEDs), chromatic fringe, a fear-driven vignette, colder / flatter color, bloom on
// lamps, EXIT signs, eyes and beam hotspots, a little more exposure. The field of view narrows with fear as an OFFSET
// on top of the base FOV (the rig / settings own the base), a punch on scares and close roars, a low rumble on roars
// (rotation only, a separate channel from the hit shake) and a slow scared breathing sway.
// Day values = whatever the renderer set (captured, re-read when someone else changes them): at fear 0 in the day
// nothing here is applied. Per frame: no allocation.

/// ONE heartbeat clock (beats as a running count; the fraction is the phase). NightFX advances it every frame
/// from my fear; the HUD FearOverlay, the audio heartbeat and the camera vignette read it.
enum NightHeart {
    private static let lock = NSLock()
    private static var beats: Double = 0
    static func advance(fear: Float, dt: Float) {
        let b = Double(Fear.heartbeatBPM(fear) / 60 * min(max(dt, 0), 0.1))
        lock.lock(); beats += b; lock.unlock()
    }
    /// Beats so far (Int part = beat count, fraction = phase).
    static var now: Double { lock.lock(); defer { lock.unlock() }; return beats }
    /// Lub-dub pulse 0...1 right now.
    static func pulse() -> Float { let b = now; return Fear.beatShape(Float(b - floor(b))) }
}

final class NightCam {
    /// The camera does the fear look right now (HDR on, night): the SwiftUI FearOverlay keeps only its red pulse.
    static var postActive = false
    /// NIGHT BRIGHTNESS hook (EV): the renderer sets it from the settings; added to the night exposure only.
    static var exposureBias: Float = 0
    /// The vertical FOV after the night / fear / scare offset (what the HUD projection should use at night).
    private(set) static var fovOut: Float = 66

    private struct Post {
        var expo: Float = -0.5, white: Float = 1, contrast: Float = 0.16, sat: Float = 1.12
        var bloomT: Float = 1.05, bloomI: Float = 0.5, vig: Float = 0.5, vigP: Float = 1.3, grain: Float = 0, fringe: Float = 0
    }
    private var base = Post()               // the day look (the renderer's applyPost)
    private var cur = Post()                // smoothed
    private var written = Post()            // last values written (detects someone else changing them)
    private var captured = false
    private var active = false              // currently writing night values
    private var spikeF: Float = 0           // fringe spike, decays 3/s
    private var spikeV: Float = 0           // vignette spike
    private var spikeS: Float = 0           // desaturation spike
    private var fovOff: Float = 0           // smoothed night/fear narrowing (degrees)
    private var punchT: Float = 9           // seconds since the last FOV punch
    private var baseFov: CGFloat = 66
    private var lastFov: CGFloat = -1
    private var rumbleT: Float = 0
    private var rumbleA: Float = 0

    /// A jump scare near me: fringe spike, vignette closes in, color drains, FOV punch.
    func scare() {
        spikeF = 1.6
        spikeV = 0.3
        spikeS = 0.2
        punchT = 0
    }

    /// A roar d metres away: fringe + FOV punch within 20 m, a low rumble within 25 m.
    func roar(dist d: Float) {
        if d < 20 { spikeF = max(spikeF, 1.6 * (1 - d / 25)); punchT = 0 }
        if d < 25 { rumbleT = 1.2; rumbleA = max(rumbleA * (rumbleT / 1.2), 0.6 * (1 - d / 25)) }
    }

    private func read(_ c: SCNCamera) -> Post {
        Post(expo: Float(c.exposureOffset), white: Float(c.whitePoint), contrast: Float(c.contrast), sat: Float(c.saturation),
             bloomT: Float(c.bloomThreshold), bloomI: Float(c.bloomIntensity), vig: Float(c.vignettingIntensity),
             vigP: Float(c.vignettingPower), grain: Float(c.grainIntensity), fringe: Float(c.colorFringeStrength))
    }

    /// Night targets for this frame (nil = day: leave the camera alone).
    private func target(_ f: NightFrame) -> Post? {
        let fear = f.fear
        var t = base
        if f.afterHours || f.dark {
            let lot = f.outside && f.afterHours
            // relative to the day look (exposure -0.3 by day -> -0.1 / -0.05 at night; white 1.6 -> 1.3 / 1.2), so it
            // stays right whatever the renderer's day values are (never below white 1.0: the hotspots need headroom)
            t.expo = base.expo + (f.dark || lot ? 0.25 : 0.2) + NightCam.exposureBias
            t.white = max(1, base.white * (f.dark || lot ? 0.75 : 0.81))
            t.contrast = f.dark || lot ? 0.24 : 0.22
            t.sat = f.dark ? 0.65 : (lot ? 0.6 : 0.72)
            t.bloomT = 0.8
            t.bloomI = f.dark || lot ? 0.8 : 0.75
            t.vig = 0.55 + 0.45 * fear
            t.vigP = 1.6 + 0.6 * fear
            t.grain = (f.dark ? 0.25 : (lot ? 0.3 : 0.18)) + 0.3 * fear
            t.fringe = (f.dark || lot ? 0.3 : 0.25) * fear
            return t
        }
        // 8:30-9:59 PM: the creep starts (sky fully night, the mall still lit)
        let e = saturate((f.clock - Tune.nightAtClock) / 30)
        if e <= 0 && fear < 0.05 { return nil }
        t.sat = lerpf(base.sat, min(base.sat, 1.0), e)
        t.bloomT = lerpf(base.bloomT, min(base.bloomT, 0.95), e)
        t.bloomI = lerpf(base.bloomI, max(base.bloomI, 0.5), e)
        t.vig = lerpf(base.vig, max(base.vig, 0.45), e) + 0.3 * fear
        t.grain = 0.05 * e + 0.25 * fear
        t.fringe = 0.2 * fear
        return t
    }

    func update(_ f: NightFrame, camera: SCNNode, firstPerson: Bool, dt: Float, time: Double) {
        guard let c = camera.camera else { return }
        let k = 1 - exp(-2 * dt)                     // smoothing: 2 per second
        spikeF = max(0, spikeF - dt * 3)
        spikeV = max(0, spikeV - dt * 1.5)
        spikeS = max(0, spikeS - dt * 1.2)
        punchT += dt

        // --- FOV: a night / fear offset on top of the base the rig (or the settings) set this frame
        let fovNow = c.fieldOfView
        if abs(fovNow - lastFov) > 0.01 { baseFov = fovNow }
        let wantOff: Float = f.afterHours || f.dark ? (f.dark ? 6 : 4) + 4 * f.fear : 0
        fovOff += (wantOff - fovOff) * k
        var punch: Float = 0
        if punchT < 0.25 { punch = 6 * smooth01(punchT / 0.06) }
        else if punchT < 0.85 { punch = 6 * (1 - smooth01((punchT - 0.25) / 0.6)) }
        let off = min(12, fovOff + punch)
        if off > 0.01 || abs(fovNow - baseFov) > 0.01 {
            let v = max(30, baseFov - CGFloat(off))
            c.fieldOfView = v
            lastFov = v
        } else { lastFov = fovNow }
        NightCam.fovOut = Float(lastFov)

        // --- rumble (roars) + scared breathing sway: rotation only, on top of the rig's orientation
        var yawR: Float = 0, pitchR: Float = 0, rollR: Float = 0
        let t = Float(time.truncatingRemainder(dividingBy: 1000))
        if rumbleT > 0 {
            rumbleT = max(0, rumbleT - dt)
            let e = rumbleA * (rumbleT / 1.2) * (rumbleT / 1.2)
            pitchR += sin(t * 58.4) * 0.016 * e          // ~9.3 Hz
            rollR += sin(t * 79.8 + 1.1) * 0.03 * e      // ~12.7 Hz
            yawR += sin(t * 66.6 + 2.3) * 0.006 * e
            if rumbleT <= 0 { rumbleA = 0 }
        }
        if firstPerson && f.fear > 0.5 {
            let b = saturate((f.fear - 0.5) / 0.3)
            yawR += sin(t * 1.795) * 0.0035 * b          // 3.5 s period
            pitchR += sin(t * 0.9 + 1) * 0.0025 * b
        }
        if yawR != 0 || pitchR != 0 || rollR != 0 {
            camera.simdOrientation = camera.simdOrientation * SceneCameraRig.quat(yaw: yawR, pitch: pitchR, roll: rollR)
        }

        // --- post (HDR only; without it the SwiftUI FearOverlay is the fallback)
        guard c.wantsHDR else { NightCam.postActive = false; active = false; return }
        if !captured { base = read(c); cur = base; written = base; captured = true }
        let now = read(c)
        // someone else (the renderer's day look, a settings change) moved a value: that is the new day base
        func same(_ a: Float, _ b: Float) -> Bool { abs(a - b) < 0.002 }
        if !same(now.expo, written.expo) { base.expo = now.expo; cur.expo = now.expo }
        if !same(now.white, written.white) { base.white = now.white; cur.white = now.white }
        if !same(now.contrast, written.contrast) { base.contrast = now.contrast; cur.contrast = now.contrast }
        if !same(now.sat, written.sat) { base.sat = now.sat; cur.sat = now.sat }
        if !same(now.bloomT, written.bloomT) { base.bloomT = now.bloomT; cur.bloomT = now.bloomT }
        if !same(now.bloomI, written.bloomI) { base.bloomI = now.bloomI; cur.bloomI = now.bloomI }
        if !same(now.vig, written.vig) { base.vig = now.vig; cur.vig = now.vig }
        if !same(now.vigP, written.vigP) { base.vigP = now.vigP; cur.vigP = now.vigP }
        if !same(now.grain, written.grain) { base.grain = now.grain; cur.grain = now.grain }
        if !same(now.fringe, written.fringe) { base.fringe = now.fringe; cur.fringe = now.fringe }
        let spiking = spikeF > 0 || spikeV > 0 || spikeS > 0
        guard let tg = target(f) ?? (active || spiking ? base : nil) else { NightCam.postActive = false; return }
        cur.expo += (tg.expo - cur.expo) * k
        cur.white += (tg.white - cur.white) * k
        cur.contrast += (tg.contrast - cur.contrast) * k
        cur.sat += (tg.sat - cur.sat) * k
        cur.bloomT += (tg.bloomT - cur.bloomT) * k
        cur.bloomI += (tg.bloomI - cur.bloomI) * k
        cur.vig += (tg.vig - cur.vig) * k
        cur.vigP += (tg.vigP - cur.vigP) * k
        cur.grain += (tg.grain - cur.grain) * k
        cur.fringe += (tg.fringe - cur.fringe) * k
        var out = cur
        out.fringe += spikeF
        out.vig += spikeV + 0.08 * NightHeart.pulse() * saturate((f.fear - 0.25) / 0.3)     // the vignette beats
        out.sat = max(0, out.sat - spikeS)
        write(c, out)
        active = target(f) != nil || spiking || !same(cur.grain, base.grain) || !same(cur.sat, base.sat)
        if !active { write(c, base); cur = base }
        NightCam.postActive = f.afterHours || f.dark || f.clock > Tune.nightAtClock
    }

    private func write(_ c: SCNCamera, _ p: Post) {
        func same(_ a: Float, _ b: Float) -> Bool { abs(a - b) < 0.002 }
        if !same(p.expo, written.expo) { c.exposureOffset = CGFloat(p.expo); written.expo = p.expo }
        if !same(p.white, written.white) { c.whitePoint = CGFloat(p.white); written.white = p.white }
        if !same(p.contrast, written.contrast) { c.contrast = CGFloat(p.contrast); written.contrast = p.contrast }
        if !same(p.sat, written.sat) { c.saturation = CGFloat(p.sat); written.sat = p.sat }
        if !same(p.bloomT, written.bloomT) { c.bloomThreshold = CGFloat(p.bloomT); written.bloomT = p.bloomT }
        if !same(p.bloomI, written.bloomI) { c.bloomIntensity = CGFloat(p.bloomI); written.bloomI = p.bloomI }
        if !same(p.vig, written.vig) { c.vignettingIntensity = CGFloat(p.vig); written.vig = p.vig }
        if !same(p.vigP, written.vigP) { c.vignettingPower = CGFloat(p.vigP); written.vigP = p.vigP }
        if !same(p.grain, written.grain) {
            c.grainIntensity = CGFloat(p.grain); written.grain = p.grain
            c.grainScale = 1.2
            c.grainIsColored = false
        }
        if !same(p.fringe, written.fringe) {
            c.colorFringeStrength = CGFloat(p.fringe); written.fringe = p.fringe
            c.colorFringeIntensity = 0.8
        }
    }
}
