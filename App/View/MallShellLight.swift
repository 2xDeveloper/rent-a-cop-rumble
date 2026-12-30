import SceneKit
import UIKit
import simd

// Shell: lighting (image-based light + sun + a few big fills), sky cube + fog by time of day, per-frame animation
// (escalator belts, sliding doors, fountain).

private struct SkyKey {
    let m: Float
    let zenith: UInt32, horizon: UInt32, ground: UInt32, glow: UInt32
    let sun: V3, sunI: Float, env: Float
}

private let skyKeys: [SkyKey] = [
    SkyKey(m: 0, zenith: 0x3F7FD8, horizon: 0xB7D5F0, ground: 0x6F7B66, glow: 0xFFF4D6, sun: V3(1.0, 0.97, 0.88), sunI: 800, env: 0.55),
    SkyKey(m: 140, zenith: 0x4A7FCB, horizon: 0xE8DCC0, ground: 0x6B715C, glow: 0xFFE2A8, sun: V3(1.0, 0.9, 0.7), sunI: 740, env: 0.53),
    SkyKey(m: 200, zenith: 0x3A4F96, horizon: 0xFFA25C, ground: 0x4A4540, glow: 0xFF8A3C, sun: V3(1.0, 0.6, 0.3), sunI: 520, env: 0.50),
    SkyKey(m: 240, zenith: 0x1A2150, horizon: 0x9A5A70, ground: 0x2A2630, glow: 0xFF6E3A, sun: V3(0.9, 0.45, 0.35), sunI: 250, env: 0.45),
    SkyKey(m: 290, zenith: 0x0A0E26, horizon: 0x252B4A, ground: 0x14161E, glow: 0x4A5A9A, sun: V3(0.45, 0.55, 0.9), sunI: 110, env: 0.40),
    SkyKey(m: 360, zenith: 0x0A0E26, horizon: 0x252B4A, ground: 0x14161E, glow: 0x4A5A9A, sun: V3(0.45, 0.55, 0.9), sunI: 110, env: 0.40),
]

private func mixHex(_ a: UInt32, _ b: UInt32, _ t: Float) -> UInt32 {
    func ch(_ s: Int) -> UInt32 {
        let x = Float((a >> UInt32(s)) & 255), y = Float((b >> UInt32(s)) & 255)
        return UInt32(clampf(x + (y - x) * t, 0, 255))
    }
    return (ch(16) << 16) | (ch(8) << 8) | ch(0)
}

private func skyAt(_ m: Float) -> SkyKey {
    let mm = clampf(m, 0, 360)
    var i = 0
    while i < skyKeys.count - 2 && mm > skyKeys[i + 1].m { i += 1 }
    let a = skyKeys[i], b = skyKeys[i + 1]
    let t = saturate((mm - a.m) / max(b.m - a.m, 1))
    return SkyKey(m: mm, zenith: mixHex(a.zenith, b.zenith, t), horizon: mixHex(a.horizon, b.horizon, t),
                  ground: mixHex(a.ground, b.ground, t), glow: mixHex(a.glow, b.glow, t),
                  sun: a.sun + (b.sun - a.sun) * t, sunI: lerpf(a.sunI, b.sunI, t), env: lerpf(a.env, b.env, t))
}

extension MallShellNode {
    /// Lights, environment (image-based lighting), background, fog. Called once by the renderer.
    func install(in scene: SCNScene) {
        self.scene = scene
        scene.lightingEnvironment.contents = MatProc.envCube()
        scene.lightingEnvironment.intensity = 0.42
        scene.fogStartDistance = 160
        scene.fogEndDistance = 430
        scene.fogDensityExponent = 1

        let l = SCNLight()
        l.type = .directional
        l.intensity = 1300
        if quality == .high {
            l.categoryBitMask = -1
            l.castsShadow = !PerfLog.noShadow
            l.shadowMode = .deferred
            l.shadowRadius = 4
            l.shadowSampleCount = 8
            l.shadowCascadeCount = 2
            l.shadowCascadeSplittingFactor = 0.4
            l.maximumShadowDistance = 45
            l.shadowMapSize = CGSize(width: 2048, height: 2048)
            l.shadowColor = UIColor(white: 0, alpha: 0.5)
        } else {
            l.categoryBitMask = 2        // the sun only touches the exterior; the interior is lit by the environment + fills
        }
        sun.light = l
        sun.name = "sun"
        scene.rootNode.addChildNode(sun)

        // soft interior key light from above (gives walls/pillars side-to-side shading; the sun can't reach inside)
        let key = SCNNode()
        let kl = SCNLight()
        kl.type = .directional
        kl.intensity = 420
        kl.color = uiColor(0xFFF4E6)
        kl.categoryBitMask = 1
        key.light = kl
        key.simdPosition = V3(0.45, 1.0, 0.3) * 50
        key.simdLook(at: V3.zero)
        key.name = "interiorKey"
        scene.rootNode.addChildNode(key)
        keyLight = key
        keyBase = kl.intensity
        keyColor = (kl.color as? UIColor) ?? keyColor

        // a few big soft fills so the atrium + concourses have shape (SceneKit forward renderer: keep lights few)
        var spots: [(V3, Float, UInt32)] = [(V3(0, 9.5, 0), 2100, 0xFFF3E0), (V3(-32, 9, 0), 1700, 0xFFF1DC),
                                            (V3(32, 9, 0), 1700, 0xFFF1DC), (V3(0, 16.5, 0), 1500, 0xE6F0FF)]
        if mall.kind == .supermarket { spots = MallShellNode.superFills }
        if mall.kind == .airport { spots = PropsAirport.fillSpots }
        for (p, inten, col) in spots {
            let n = SCNNode()
            let f = SCNLight()
            f.type = .omni
            f.intensity = CGFloat(inten)
            f.color = uiColor(col)
            f.attenuationStartDistance = 9
            f.attenuationEndDistance = 55
            n.light = f
            n.simdPosition = p
            scene.rootNode.addChildNode(n)
            fills.append(n)
        }
        clock = -1000
        skyBucket = -1000
        setClock(0)
    }

    /// Time of day for the skylights/sky/exterior: minutes since 4 PM (0...360 -> afternoon -> sunset -> night).
    func setClock(_ minutes: Float) {
        guard let scene = scene, abs(minutes - clock) > 0.25 else { return }
        clock = minutes
        let k = skyAt(minutes)
        let night = smooth01((minutes - 215) / 60)
        // sun / moon
        let elDeg: Float = minutes < 200 ? 40 - 0.18 * minutes : 4 - 0.12 * (minutes - 200)
        let el = max(elDeg, 2) * .pi / 180
        let az: Float = 12 * .pi / 180
        let sunDir = V3(-cos(el) * cos(az), sin(el), cos(el) * sin(az))
        let moonDir = simd_normalize(V3(0.35, 0.8, -0.3))
        let mt = smooth01((2 - elDeg) / 8)
        let dir = simd_normalize(sunDir + (moonDir - sunDir) * mt)
        sun.simdPosition = dir * 120
        sun.simdLook(at: V3.zero)
        // (the bases are kept for NightLook; while it holds the night look it owns these lights)
        sunColor = UIColor(red: CGFloat(k.sun.x), green: CGFloat(k.sun.y), blue: CGFloat(k.sun.z), alpha: 1)
        sunBase = CGFloat(k.sunI)
        envBase = CGFloat(k.env)
        if !nightHold {
            sun.light?.color = sunColor
            sun.light?.intensity = sunBase
            scene.lightingEnvironment.intensity = envBase
        }
        signLevel = CGFloat(0.35 + 1.1 * night)
        applySigns()
        // sky cube (regenerated every ~4 game minutes: a handful of tiny images)
        let bucket = Int(minutes / 4)
        if bucket != skyBucket {
            skyLock.lock()
            let busy = skyBusy
            if !busy { skyBusy = true }
            skyLock.unlock()
            if !busy {
                skyBucket = bucket
                let fc = mixHex(k.horizon, k.ground, 0.25)
                let el = elDeg * .pi / 180, z = k.zenith, h = k.horizon, g = k.ground, gl = k.glow
                if skyFaces.isEmpty {
                    // the first sky (match start) right away
                    applySky(MatProc.skyCube(el: el, zenith: z, horizon: h, ground: g, glow: gl, night: night), fog: fc)
                    skyLock.lock(); skyBusy = false; skyLock.unlock()
                } else {
                    DispatchQueue.global(qos: .utility).async { [weak self] in
                        let faces = MatProc.skyCube(el: el, zenith: z, horizon: h, ground: g, glow: gl, night: night)
                        guard let self = self else { return }
                        self.skyLock.lock(); self.skyReady = (faces, fc); self.skyBusy = false; self.skyLock.unlock()
                    }
                }
            }
        }
    }

    private func applySky(_ faces: [UIImage], fog fc: UInt32) {
        skyFaces = faces
        fogColor = uiColor(fc)
        fogColorKey = fc
        if !skyHold, let scene = scene {
            scene.background.contents = faces
            scene.fogColor = fogColor
        }
    }

    /// Per-frame animation (escalator belts, sliding doors, fountain).
    func update(time: Double, dt: Float, snap: WorldSnapshot?) {
        skyLock.lock()
        let ready = skyReady
        skyReady = nil
        skyLock.unlock()
        if let r = ready { applySky(r.faces, fog: r.fog) }
        let stopped = snap?.escStopped ?? 0
        for i in 0..<belts.count {
            guard let m = belts[i] else { continue }
            if (stopped >> UInt8(i)) & 1 != 0 { continue }
            beltPhase[i] = (beltPhase[i] + min(dt, 0.1) * 1.4).truncatingRemainder(dividingBy: 1)
            m.diffuse.contentsTransform = SCNMatrix4MakeTranslation(-beltDir[i] * beltPhase[i], 0, 0)
        }
        for r in doors {
            var near = false
            if let s = snap {
                for c in s.chars where c.level == 0 {
                    let dx = c.pos.x - r.center.x, dz = c.pos.z - r.center.y
                    if dx * dx + dz * dz < 16 { near = true; break }
                }
            }
            let o = approach(r.open, near ? 1 : 0, min(dt, 0.1) * 1.6)
            if o != r.open { applyDoor(r, open: o) }
        }
        let t = Float(time)
        if let wm = waterMat {
            wm.normal.contentsTransform = SCNMatrix4Mult(SCNMatrix4MakeScale(2, 2, 1), SCNMatrix4MakeTranslation(t * 0.02, t * 0.013, 0))
        }
        for (i, j) in jets.enumerated() {
            let s = 1 + 0.12 * sin(t * 3.1 + Float(i) * 1.7)
            j.simdScale = V3(1, s, 1)
        }
    }
}
