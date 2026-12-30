import SceneKit
import UIKit
import simd

// The parking-lot lamps at night. Each lamp (Mall.decor .lamp) gets a sodium light pool on the
// asphalt, a faint light cone hanging from its head and its own head glow (the merged lamp glow can't flicker per
// lamp, so a slightly bigger cap covers it). Tiers S + A add one real downward spot: at the lamp nearest the monster
// when it is within 10 m of one (the reveal under a lamp is properly lit), else at the lamp nearest me.
// Lamps die near the monster (client-side from the snapshot, same on every phone): dark within 6 m, flickering
// within 12 m, dead for 4 s with sparks after a roar within 15 m. While the team walks out to the cars a random lamp
// flickers now and then ("if the lot lights flicker, that's normal"); at dawn (.survived) they switch off one by
// one. Islands of orange light in blue fog: you track the monster by the dying lights. Per frame: no allocation.

final class NightLamps {
    let node = SCNNode()
    private let quality: GraphicsQuality
    private var heads: [V3] = []                    // lamp head (world, the glowing face)
    private var pools: [SCNNode] = []
    private var cones: [SCNNode] = []
    private var caps: [SCNNode] = []
    private var capMats: [SCNMaterial] = []
    private var lampF: [Float] = []                 // 0 dead ... 1 burning
    private var shownF: [Float] = []                // last value written to the nodes
    private var kill: [Float] = []                  // roar: dead for this many seconds
    private var offAt: [Float] = []                 // dawn: switch-off order (s)
    private let spot = SCNNode()
    private var spotLamp = -1
    private var spotK: Float = 0
    private let sparks: FXPool
    private var on: Float = 0                       // night factor for all lamps
    private var shown = false
    private var randT: Float = 14
    private var randLamp = -1
    private var randLeft: Float = 0
    private var dawn = false
    private var dawnT: Float = 0
    private var zapCD: Float = 0
    static let sodium: UInt32 = 0xFFB869
    static let sparkColor = uiColor(0xFF9A3A)

    init(mall: Mall, quality: GraphicsQuality) {
        self.quality = quality
        let sparkRoot = SCNNode()
        sparks = FXPool(cap: 36, texture: SceneTex.glow, additive: true, parent: sparkRoot, order: 60)
        node.name = "lotLamps"
        node.addChildNode(sparkRoot)
        let tint = uiColor(NightLamps.sodium)
        let poolMat = NightGeo.additive(NightGeo.radial(core: 0.62, mid: 0.3), tint: tint, soft: false)
        let pool = SCNPlane(width: 15, height: 15)
        pool.firstMaterial = poolMat
        let coneMat = NightGeo.additive(NightGeo.lengthGradient(0.2, power: 1.15), tint: tint, soft: true)
        let cone = NightGeo.openCone(top: 0.35, bottom: 6.0, height: 7.7)
        cone.firstMaterial = coneMat
        for d in mall.decor where d.kind == .lamp && d.level == 0 {
            // PKDecor.lamp: the head hangs 0.9 m in front of the pole (local -z), its glowing face at y 7.92...7.95
            let head = d.pos + V3(0, 7.92, 0) + fwd(d.yaw) * 0.9
            heads.append(head)
            let p = SCNNode(geometry: pool)
            p.eulerAngles.x = -.pi / 2
            p.simdPosition = V3(head.x, d.pos.y + 0.015, head.z)
            p.renderingOrder = 20
            p.castsShadow = false
            node.addChildNode(p)
            pools.append(p)
            let c = SCNNode(geometry: cone)
            c.simdPosition = V3(head.x, head.y - 7.7 / 2, head.z)
            c.renderingOrder = 21
            c.castsShadow = false
            node.addChildNode(c)
            cones.append(c)
            let m = SCNMaterial()
            m.lightingModel = .constant
            m.diffuse.contents = tint
            m.emission.contents = tint
            m.emission.intensity = 3
            let cap = SCNNode(geometry: SCNBox(width: 0.36, height: 0.034, length: 0.72, chamferRadius: 0))
            cap.geometry?.firstMaterial = m
            cap.simdPosition = V3(head.x, head.y + 0.014, head.z)
            cap.eulerAngles.y = d.yaw
            cap.castsShadow = false
            node.addChildNode(cap)
            caps.append(cap)
            capMats.append(m)
        }
        let n = heads.count
        lampF = [Float](repeating: 1, count: n)
        shownF = [Float](repeating: -1, count: n)
        kill = [Float](repeating: 0, count: n)
        offAt = (0..<n).map { Float(hash32(UInt32($0) &* 2654435761 &+ 17) % 1000) / 1000 * 4 + 0.6 }
        if quality != .low {
            let l = SCNLight()
            l.type = .spot
            l.spotInnerAngle = 60
            l.spotOuterAngle = 110
            l.intensity = 0
            l.color = tint
            l.attenuationStartDistance = 2
            l.attenuationEndDistance = 14
            l.attenuationFalloffExponent = 2
            l.castsShadow = false
            spot.light = l
            spot.simdOrientation = simd_quatf(angle: -.pi / 2, axis: V3(1, 0, 0))   // shines straight down
            node.addChildNode(spot)
        }
        setShown(false)
    }

    private func setShown(_ s: Bool) {
        shown = s
        for p in pools { p.isHidden = !s }
        for c in cones { c.isHidden = !s }
        for c in caps { c.isHidden = !s }
        spot.isHidden = !s
        for i in 0..<shownF.count { shownF[i] = -1 }
    }

    /// A roar: lamps within 15 m die for 4 s in a burst of sparks.
    func roar(at p: V3) {
        for i in 0..<heads.count where simd_length(xz(heads[i]) - xz(p)) < 15 {
            if kill[i] <= 0 && lampF[i] > 0.3 && shown { burstSparks(i) }
            kill[i] = 4
        }
    }

    /// The night is over (SURVIVED): dawn sensors switch them off one by one.
    func dawnBreaks() { if shown && !dawn { dawn = true; dawnT = 0 } }

    private func burstSparks(_ i: Int) {
        let h = heads[i] - V3(0, 0.05, 0)
        for k in 0..<12 {
            let a = Float(k) * 0.52 + Float.random(in: 0...0.4)
            let sp = Float.random(in: 1.2...3.2)
            sparks.spawn(h, vel: V3(cos(a) * sp, Float.random(in: -0.5...1.5), sin(a) * sp), life: Float.random(in: 0.5...1.1),
                         size0: 0.12, size1: 0.02, color: NightLamps.sparkColor, gravity: 9.8, drag: 0.6, floorY: 0.05)
        }
    }

    func update(_ f: NightFrame, snap: WorldSnapshot, dt: Float, camQ: simd_quatf, events zap: (V3) -> Void) {
        sparks.update(dt: dt, camQ: camQ)
        let nightK = f.lockup ? 1 : saturate((f.clock - 225) / 40)
        on = approach(on, nightK, dt * 0.5)
        if on < 0.01 {
            if shown { setShown(false) }
            dawn = false
            return
        }
        if !shown { setShown(true) }
        if !f.lockup { dawn = false }
        if dawn { dawnT += dt }
        // "if the lot lights flicker, that's normal": one random lamp now and then before the monster shows up
        randT -= dt
        if f.lockup && !f.hasMonster && randT <= 0 && !heads.isEmpty {
            randT = Float.random(in: 14...24)
            randLamp = Int.random(in: 0..<heads.count)
            randLeft = Float.random(in: 0.8...1.8)
        }
        if randLeft > 0 { randLeft -= dt } else { randLamp = -1 }
        let t = snap.time
        let slot = UInt32(truncatingIfNeeded: Int64((t * 12).rounded(.down)))
        let mp = xz(f.monster.pos)
        var nearMon = -1
        var nearMonD: Float = 10
        var nearMe = -1
        var nearMeD: Float = 1e9
        zapCD -= dt
        for i in 0..<heads.count {
            var target: Float = 1
            let hp = xz(heads[i])
            if f.hasMonster {
                // standing: dead within 6 m, flickering within 12 m; crouched behind the cars (stalking): only a
                // nervous flicker close by, so the lamp dies the moment the thing stands up under it
                let d = simd_length(mp - hp)
                let crouched = f.monster.flags.contains(.hiding)
                if d < 6 && !crouched { target = 0 }
                else if d < (crouched ? 7 : 12) { target = hashf(slot &+ UInt32(i) &* 977, 31) < (crouched ? 0.8 : 0.6) ? 1 : 0.08 }
                if d < nearMonD { nearMonD = d; nearMon = i }
            }
            if i == randLamp { target = min(target, hashf(slot &+ UInt32(i) &* 131, 7) < 0.55 ? 1 : 0.06) }
            if kill[i] > 0 { kill[i] -= dt; target = 0 }
            if dawn && dawnT > offAt[i] { target = 0 }
            target *= on
            let was = lampF[i]
            lampF[i] = approach(was, target, dt * (target < was ? 30 : 8))     // snaps off, warms up slowly
            if was > 0.6 && lampF[i] < 0.1 && zapCD <= 0 && simd_length(hp - xz(f.cam)) < 30 { zap(heads[i]); zapCD = 0.25 }
            let dm = simd_length(hp - xz(f.cam))
            if dm < nearMeD { nearMeD = dm; nearMe = i }
            let k = lampF[i] * (f.cut ? 0.04 : 1)                // a scare blackout takes the lamps too
            if abs(k - shownF[i]) > 0.01 {
                shownF[i] = k
                pools[i].opacity = CGFloat(k)
                cones[i].opacity = CGFloat(k)
                capMats[i].diffuse.intensity = CGFloat(k)
                capMats[i].emission.intensity = CGFloat(3 * k)
            }
        }
        // the one real light: under the monster's lamp when it's within 10 m of one, else the lamp nearest me
        if let l = spot.light {
            let pick = nearMon >= 0 ? nearMon : nearMe
            if pick != spotLamp, pick >= 0 { spotLamp = pick; spot.simdPosition = heads[pick] - V3(0, 0.1, 0) }
            let want: Float = spotLamp >= 0 && f.outside ? lampF[spotLamp] : 0
            spotK = approach(spotK, want, dt * 20)
            spot.isHidden = spotK < 0.01
            l.intensity = CGFloat(1600 * spotK)
        }
    }
}
