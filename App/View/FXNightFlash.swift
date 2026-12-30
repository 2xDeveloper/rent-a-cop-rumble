import SceneKit
import UIKit
import simd

// The night pieces NightFX drives every frame. This file: the shared per-frame night state and
// my flashlight (chest mount, a beam that trails fast turns, flicker bursts when the monster is close or roars,
// a hotspot that never blows a close wall to white, shadows on the top tier only, kept on while I'm knocked down).
// Tiers: GraphicsQuality .high = S, .medium = A, .low = B/C. Per frame: no allocation.

/// One frame of night state, computed once by NightFX.update and handed to its parts (plain values).
struct NightFrame {
    var afterHours = false      // after-hours lighting (TeamSnap.lights bit 7) or the LOCKUP phase
    var dark = false            // my floor is blacked out
    var outside = false         // I'm out in the lot
    var lockup = false          // ShiftPhase.lockup
    var dim: Float = 1          // NightFX's smoothed scene light multiplier (1 day ... 0.06 dark floor)
    var cut = false             // blackout right now (jump scare / roar)
    var fear: Float = 0
    var cam = V3.zero
    var level = 0               // my floor
    var clock: Float = 0
    var monster = CharSnap()    // valid when hasMonster
    var hasMonster = false
    var monsterD: Float = 999   // monster distance from the camera (m)
}

final class NightFlashlight {
    let node = SCNNode()
    private let quality: GraphicsQuality
    private var on: Float = 0
    private var power: Float = 950             // smoothed lumens (after hours 950, dark floor / lot 1400)
    private var q = simd_quatf(ix: 0, iy: 0, iz: 0, r: 1)
    private var started = false
    private var closeK: Float = 1              // close-surface dimming (eye adaptation): 1 = far
    // flicker bursts: 2-4 dropouts to 10 % for 60-120 ms each
    private var burstLeft = 0
    private var burstT: Float = 0
    private var dropping = false
    private var nearT: Float = 0
    private var lastRange: Float = 0

    static let mount = SIMD4<Float>(0.16, -0.28, -0.05, 1)   // eye space: right shoulder / chest light

    init(quality: GraphicsQuality) {
        self.quality = quality
        let l = SCNLight()
        l.type = .spot
        l.spotInnerAngle = 14
        l.spotOuterAngle = 40
        l.attenuationStartDistance = 0.4
        l.attenuationEndDistance = 24
        l.attenuationFalloffExponent = 1.8
        l.color = UIColor(red: 1, green: 0.95, blue: 0.86, alpha: 1)
        l.intensity = 0
        if quality == .high {
            // tier S: a real shadow map (the shell, the monster, the scary ones close by cast into the beam)
            l.castsShadow = true
            l.shadowMode = .forward
            l.shadowSampleCount = 8
            l.shadowRadius = 2.5
            l.shadowMapSize = CGSize(width: 1024, height: 1024)
            l.shadowColor = UIColor(white: 0, alpha: 0.75)
            l.zNear = 0.4
            l.zFar = 24
        }
        if quality != .low {
            // a real torch: hot core, a faint ring, soft edge (tiers S + A)
            l.gobo?.contents = NightFlashlight.goboImage
            l.gobo?.intensity = 1
        }
        node.light = l
        node.name = "flashlight"
        node.isHidden = true
    }

    /// A flicker burst (roar nearby, the monster close, a scare).
    func burst() {
        if burstLeft > 0 { return }
        burstLeft = Int.random(in: 2...4)
        burstT = Float.random(in: 0...0.06)
        dropping = false
    }

    func update(_ f: NightFrame, local: LocalView, mall: Mall, camera: SCNNode, body: CharacterNode?, dt: Float, time: Double) {
        guard let l = node.light else { return }
        let night = f.dim < 0.55 || f.dark
        let riding = local.veh != 0 || local.pose == .ride
        let want: Float = night && !riding ? 1 : 0
        on = approach(on, want, dt * 3)
        node.isHidden = on < 0.01
        if node.isHidden { started = false; return }

        // --- mount + lag (the beam trails fast turns: it reveals things late and feels heavy)
        let m = camera.simdWorldTransform
        var pos: V3
        var target: simd_quatf
        if local.firstPerson {
            let p = m * NightFlashlight.mount
            pos = V3(p.x, p.y, p.z)
            target = camera.simdWorldOrientation
        } else {
            // knocked down / held: the light stays with the body, a pool on the ground just ahead of it
            let pel = body?.pelvisPosition ?? (local.pos + V3(0, 0.3, 0))
            pos = pel + V3(0, 0.75, 0) - fwd(local.yaw) * 0.2
            target = SceneCameraRig.quat(yaw: local.yaw, pitch: -0.75)
        }
        if !started { q = target; started = true }
        q = simd_slerp(q, target, 1 - exp(-14 * dt))
        node.simdPosition = pos
        node.simdOrientation = q

        // --- the nearest surface along the beam (a height-aware solid probe every 0.4 m + the floor): a close wall
        // or shelf would clip to white, so the light dims like an eye adapting (low counters under the beam don't count)
        let dir = q.act(V3(0, 0, -1))
        var hit: Float = 6
        if dir.y < -0.03 {
            let floorY = Mall.floorY[max(0, min(2, f.level))]
            hit = min(hit, max(0.2, (pos.y - floorY) / -dir.y))
        }
        var d: Float = 0.4
        while d < hit {
            let p = pos + dir * d
            var q2 = V2(p.x, p.z)
            if mall.pushOut(&q2, level: f.level, y: p.y - 0.06, height: 0.12, radius: 0.06) != .zero { hit = d; break }
            d += 0.4
        }
        closeK = approach(closeK, clampf((hit - 0.3) / 4.0, 0.2, 1), dt * 4)

        // --- power, range, flicker
        power = approach(power, f.dark || f.outside ? 1400 : 950, dt * 900)
        let range: Float = f.outside ? 30 : 24
        if abs(range - lastRange) > 0.01 {
            lastRange = range
            l.attenuationEndDistance = CGFloat(range)
            if quality == .high { l.zFar = CGFloat(range) }
        }
        nearT -= dt
        if f.hasMonster && f.monsterD < 15 && nearT <= 0 { burst(); nearT = Float.random(in: 2.5...5) }
        var flick: Float = 1
        if burstLeft > 0 {
            burstT -= dt
            if burstT <= 0 {
                if dropping { dropping = false; burstLeft -= 1; burstT = Float.random(in: 0.04...0.14) }
                else { dropping = true; burstT = Float.random(in: 0.06...0.12) }
            }
            if dropping { flick = 0.1 }
        }
        if f.fear > 0.5 {
            let t = Float(time.truncatingRemainder(dividingBy: 1000))
            flick *= 0.96 + 0.04 * sin(t * 50.3 + 2 * sin(t * 13.1))      // a weak battery, ~8 Hz
        }
        if f.cut { flick *= 0.1 }
        l.intensity = CGFloat(on * power * (local.firstPerson ? closeK : 0.7) * flick)
    }

    /// 256 px radial gobo: 1.0 core out to 0.35 r, a faint 0.7 ring at 0.6 r, 0 at the edge.
    static let goboImage: UIImage = {
        let n = 256
        let fmt = UIGraphicsImageRendererFormat()
        fmt.scale = 1
        let r = UIGraphicsImageRenderer(size: CGSize(width: n, height: n), format: fmt)
        return r.image { ctx in
            let c = ctx.cgContext
            c.setFillColor(UIColor.black.cgColor)
            c.fill(CGRect(x: 0, y: 0, width: n, height: n))
            let stops: [(CGFloat, CGFloat)] = [(0, 1), (0.35, 1), (0.48, 0.62), (0.6, 0.7), (0.72, 0.42), (0.88, 0.12), (1, 0)]
            let cs = CGColorSpaceCreateDeviceGray()
            var comps: [CGFloat] = []
            var locs: [CGFloat] = []
            for s in stops { comps.append(s.1); comps.append(1); locs.append(s.0) }
            if let g = CGGradient(colorSpace: cs, colorComponents: comps, locations: locs, count: stops.count) {
                let ctr = CGPoint(x: CGFloat(n) / 2, y: CGFloat(n) / 2)
                c.drawRadialGradient(g, startCenter: ctr, startRadius: 0, endCenter: ctr, endRadius: CGFloat(n) / 2, options: [])
            }
        }
    }()
}
