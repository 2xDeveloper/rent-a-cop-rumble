import Foundation
import simd

// How scary it is right now for one guard (0...1). GameSession smooths it into LocalView.fear; the HUD's
// FearOverlay (heartbeat vignette), the audio (heartbeat, night music) and the renderer (flicker) read LocalView.fear.
// Same answer on every phone (snapshot only). Daytime is 0, the creep starts at 8:30 PM and
// only spikes near the scary stuff (a dark floor, the mannequin, the monster).

enum Fear {
    static func level(snap: WorldSnapshot, pos: V3, level: Int) -> Float {
        var f: Float = 0
        let clock = snap.team.clock
        let mall = Mall.shared
        // late evening creeps in
        if clock > Tune.nightAtClock { f = max(f, 0.12 * saturate((clock - Tune.nightAtClock) / 60)) }
        // after hours (LOCKUP): empty mall, half the lights off
        if snap.team.lights & 0x80 != 0 || snap.team.phase == .lockup { f = max(f, 0.3) }
        // outside in the dark lot during LOCKUP: worse
        if snap.team.phase == .lockup && level == 0 && MallLot.isOutside(mall, xz(pos)) { f = max(f, 0.45) }
        // lights out on my floor
        if level >= 0 && level < 3 && snap.team.lights & (1 << UInt8(level)) != 0 { f = max(f, 0.55) }
        // scary callouts nearby
        for i in snap.incs where i.state == .active && (i.flags.contains(.scary) || i.kind.isScary) && i.kind != .monster {
            let d = dist2(i.pos, pos)
            if d < 30 && abs(Int(i.level) - level) <= 1 { f = max(f, 0.35 + 0.3 * (1 - d / 30)) }
        }
        // the things themselves
        for c in snap.chars where c.pose != .gone {
            switch c.arch {
            case .monster:
                let d = dist2(c.pos, pos)
                if d < 40 { f = max(f, 0.45 + 0.55 * (1 - d / 40)) }
            case .mannequin, .figure:
                if Int(c.level) != level { continue }
                let d = dist2(c.pos, pos)
                if d < 14 { f = max(f, 0.4 + 0.4 * (1 - d / 14)) }
            default: continue
            }
        }
        return saturate(f)
    }

    // MARK: one heartbeat: the HUD pulse, the audio thump and the camera vignette all beat on the
    // shared NightHeart clock (App/View/FXNightCam.swift) at this rate

    /// Heart rate for a fear level: calm 58 -> panicking 130 bpm.
    static func heartbeatBPM(_ fear: Float) -> Float { 58 + 72 * saturate(fear) }

    /// Lub-dub shape of one beat (phase 0...1): two quick bumps, 0 between beats.
    static func beatShape(_ ph: Float) -> Float {
        max(0, 1 - abs(ph - 0.08) / 0.08) + 0.6 * max(0, 1 - abs(ph - 0.3) / 0.09)
    }
}
