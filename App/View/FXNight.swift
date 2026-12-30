import SceneKit
import UIKit
import simd

// Night look: lights out on a floor (TeamSnap.lights), after-hours half lighting (bit 7), flicker + blackout cuts on
// jump scares / roars, a flashlight cone from your hand when it's dark, thick fog out in the lot during LOCKUP,
// LOCKUP rolling shutters over locked exits (TeamSnap.exitsLocked), the monster's glowing eyes, and the set dressing
// the callouts need (the claw machine with a kid inside, the massage chair, a blinking breaker, the CCTV desk glow
// while a case is open). Everything comes from the snapshot, so every phone sees the same thing.
// GameRenderer creates ONE NightFX, adds `node` to the scene, calls handle() for every event and update() per frame.
// Daytime is untouched; it only gets dark when the snapshot says so.

final class NightFX {
    let node = SCNNode()
    private let mall: Mall
    private weak var shell: MallShellNode?
    private let quality: GraphicsQuality

    // light control (absolute targets on top of what the shell sets, never compounding)
    private var captured = false
    /// The after-hours lighting (FXNightLook.swift: panels, glows, fills / key / moon, night env,
    /// fog + night sky, EXIT signs). The renderer sets it; capture() / applyLights() hand it the light state.
    var look: NightLook? = nil
    private var others: [(SCNNode, CGFloat)] = []          // fills + interior key light, base intensity
    private var baseEnv: CGFloat = 0.42, lastEnv: CGFloat = -1
    private var baseSun: CGFloat = 800, lastSun: CGFloat = -1
    private var signBase: [CGFloat] = []
    private var baseFogColor: UIColor = .black
    private var lastFogColor: UIColor? = nil
    private var dim: Float = 1                              // smoothed scene light multiplier
    private var fogMix: Float = 0                           // 0 = shell fog, 1 = night fog
    private var cut: Float = 0                              // blackout seconds left (jump scare / roar)
    private var flicker: Float = 0                          // flicker seconds left (lights going out / coming back)
    private var nextDip: Float = 4
    private var dipT: Float = 0
    private var scares: [V3] = []                           // jump scares this frame (camera distance checked in update)
    private var roars: [V3] = []
    private var blinks: [V3] = []                           // mannequin moves this frame

    // my flashlight (FXNightFlash.swift) + the shared per-frame night state
    private let flashlight: NightFlashlight
    private let beams: NightBeams                   // my teammates' flashlights (FXNightBeams.swift)
    private let lamps: NightLamps                   // the lot lamps (FXNightLamps.swift)
    private let nightCam = NightCam()               // night camera post, fear FOV offset, roar rumble (FXNightCam.swift)
    private var dawn = false                        // .survived this frame (the lamps switch off one by one)
    private var frame = NightFrame()
    private weak var myBody: CharacterNode?
    private var myBodyId: CharID = 0

    // shutters (one per exit, max 8)
    private var shutters: [SCNNode] = []                    // pivot at the top of the door, scale.y = how far down
    private var shutterHousing: [SCNNode] = []
    private var shutterDown: [Float] = []

    // monster eyes (fallback pair; the mesh monster's are on its head bone) + set dressing
    private let eyes = SCNNode()
    private let eyeLight = SCNNode()
    private var eyeIgnite: Float = 0
    private var eyeWasUp = false
    private var nextBlink: Float = 7
    private var blinkT: Float = 0
    private var dressing: [IncID: SCNNode] = [:]
    private var dressT: Float = 0
    private var cctvGlow: SCNNode?
    private var breakers: [IncID: SCNNode] = [:]

    init(mall: Mall, shell: MallShellNode, quality: GraphicsQuality) {
        self.mall = mall
        self.shell = shell
        self.quality = quality
        flashlight = NightFlashlight(quality: quality)
        beams = NightBeams(quality: quality)
        lamps = NightLamps(mall: mall, quality: quality)
        node.name = "nightFX"
        node.addChildNode(flashlight.node)
        node.addChildNode(beams.node)
        node.addChildNode(lamps.node)
        buildShutters()
        buildEyes()
    }

    // MARK: events

    func handle(_ e: GameEvent, snap: WorldSnapshot) {
        _ = snap
        switch e.kind {
        case .jumpScare: scares.append(e.pos)
        case .mannequinMove: blinks.append(e.pos)      // "the lights blinked and it moved"
        case .roar: roars.append(e.pos)
        case .lightsOut: flicker = max(flicker, 1.3)
        case .lightsOn: flicker = max(flicker, 0.7)
        case .monsterSpawn: flicker = max(flicker, 0.35)       // it appears hidden: no blackout, the power just dips
        case .survived: dawn = true
        case .lockupStart: cut = max(cut, 0.25); flicker = max(flicker, 0.9)   // 10 PM: 0.25 s of black, KA-CHUNK
        default: break
        }
    }

    // MARK: per frame

    func update(snap: WorldSnapshot, local: LocalView, dt: Float, time: Double, camera: SCNNode) {
        let dt = min(max(dt, 0), 0.1)
        if !captured { capture() }
        let cam = camera.simdWorldPosition
        let lights = snap.team.lights
        let afterHours = lights & 0x80 != 0 || snap.team.phase == .lockup
        let myLevel = max(0, min(2, Mall.levelOf(y: cam.y - 1.0)))
        let dark = lights & (UInt8(1) << UInt8(myLevel)) != 0
        let outside = MallLot.isOutside(mall, xz(cam)) && cam.y < 4
        // scares near me
        // every scare = 0.12 s of black, then the fringe spike + FOV punch (+ the stinger, the HUD's dark flash)
        for p in scares where simd_length(p - cam) < 26 { cut = max(cut, 0.12); flicker = max(flicker, 0.5); nightCam.scare(); flashlight.burst() }
        for p in blinks where simd_length(p - cam) < 20 { dipT = max(dipT, 0.08) }
        blinks.removeAll(keepingCapacity: true)
        for p in roars where simd_length(p - cam) < 45 { flicker = max(flicker, 0.5); if simd_length(p - cam) < 18 { cut = max(cut, 0.1) } }
        for p in roars where simd_length(p - cam) < 25 { flashlight.burst(); nightCam.roar(dist: simd_length(p - cam)) }
        for p in roars { lamps.roar(at: p) }                 // lamps within 15 m die for 4 s (sparks)
        if dawn { lamps.dawnBreaks(); dawn = false }
        scares.removeAll(keepingCapacity: true)
        roars.removeAll(keepingCapacity: true)

        // target light level + fog
        var target: Float = 1
        var fogTarget: Float = 0
        if afterHours { target = 0.42; fogTarget = 0.35 }
        if afterHours && outside { target = 0.3; fogTarget = 1 }
        if dark { target = 0.06; fogTarget = 1 }
        // random dips once it's creepy (fear), short and rare
        nextDip -= dt
        if local.fear > 0.35 && nextDip <= 0 {
            nextDip = Float.random(in: 12...25)                 // rare (was every 3-8 s)
            dipT = Float.random(in: 0.05...0.14)
        }
        var mul: Float = 1
        if dipT > 0 { dipT -= dt; mul = 0.35 }
        if flicker > 0 {
            flicker -= dt
            mul *= (sin(Float(time) * 47) * sin(Float(time) * 13.3) > 0.1) ? 1 : 0.15
        }
        if cut > 0 { cut -= dt; mul = 0.02 }
        dim = approach(dim, target, dt * (target < dim ? 1.6 : 0.9))
        fogMix = approach(fogMix, fogTarget, dt * 0.8)
        applyLights(dim * mul, fogMix: fogMix, outside: outside, dark: dark, afterHours: afterHours, lights: lights, cut: mul, dt: dt)

        // the night state for this frame, shared by the flashlight / beams / lamps / camera
        frame.afterHours = afterHours
        frame.dark = dark
        frame.outside = outside
        frame.lockup = snap.team.phase == .lockup
        frame.dim = dim
        frame.cut = cut > 0
        frame.fear = local.fear
        NightHeart.advance(fear: local.fear, dt: dt)          // the one heartbeat clock
        frame.cam = cam
        frame.level = myLevel
        frame.clock = snap.team.clock
        frame.hasMonster = false
        frame.monsterD = 999
        for c in snap.chars where c.arch == .monster && c.pose != .gone {
            frame.monster = c
            frame.hasMonster = true
            frame.monsterD = simd_length(c.pos + V3(0, 1.5, 0) - cam)
            break
        }

        // my flashlight: on when it's dark around me
        if !local.firstPerson && (myBody == nil || myBodyId != local.charId) {
            myBodyId = local.charId          // knocked down: the light stays on my body (found once by node name)
            myBody = node.parent?.childNode(withName: "char\(local.charId)", recursively: false) as? CharacterNode
        }
        flashlight.update(frame, local: local, mall: mall, camera: camera, body: local.firstPerson ? nil : myBody, dt: dt, time: time)
        beams.update(frame, snap: snap, local: local, mall: mall, dt: dt)
        lamps.update(frame, snap: snap, dt: dt, camQ: camera.simdWorldOrientation) { p in AudioManager.shared.nightSfx(.flicker, at: p, vol: 0.6) }

        updateShutters(snap: snap, afterHours: afterHours, dt: dt)
        updateEyes(snap: snap, time: time, dt: dt)
        dressT -= dt
        updateDressing(snap: snap, time: time, rebuild: dressT <= 0)
        if dressT <= 0 { dressT = 0.25 }
        // the night camera last (its rumble / sway rotate the camera after the flashlight read it)
        nightCam.update(frame, camera: camera, firstPerson: local.firstPerson, dt: dt, time: time)
    }

    // MARK: lights

    private func capture() {
        guard let sh = shell, let scene = sh.scene else { return }
        captured = true
        look?.capture(scene: scene, shell: sh)
        for n in scene.rootNode.childNodes where n.light != nil && n !== sh.sun && n !== node {
            others.append((n, n.light?.intensity ?? 0))
        }
        signBase = sh.signMats.map { $0.emission.intensity }
        baseFogColor = (scene.fogColor as? UIColor) ?? UIColor(white: 0.2, alpha: 1)
    }

    private func applyLights(_ k: Float, fogMix f: Float, outside: Bool, dark: Bool, afterHours: Bool = false, lights: UInt8 = 0,
                             cut: Float = 1, dt: Float = 1.0 / 60) {
        guard let sh = shell, let scene = sh.scene else { return }
        // the night look owns the lights / env / fog / sky (absolute values by state, x the flicker)
        if let lk = look {
            lk.apply(scene: scene, shell: sh, afterHours: afterHours, lights: lights, myDark: dark, outside: outside, fogMix: f,
                     cut: cut, dt: dt)
            return
        }
        // the shell rewrites env / sun / fog color when the clock moves: re-read the base when it changed under us
        let env = scene.lightingEnvironment.intensity
        if abs(env - lastEnv) > 0.0005 { baseEnv = env }
        if let sl = sh.sun.light {
            if abs(sl.intensity - lastSun) > 0.5 { baseSun = sl.intensity }
            let sunK: CGFloat = outside ? CGFloat(max(k, 0.5)) : CGFloat(k)
            sl.intensity = baseSun * sunK
            lastSun = sl.intensity
        }
        let e = baseEnv * CGFloat(max(0.035, k))
        scene.lightingEnvironment.intensity = e
        lastEnv = e
        for (n, b) in others { n.light?.intensity = b * CGFloat(k) }
        // signs: a dark floor kills the store signs too (the shell sets their base when the clock moves)
        if sh.signMats.count == signBase.count {
            for (i, m) in sh.signMats.enumerated() {
                if abs(m.emission.intensity - signBase[i] * lastSignK) > 0.01 { signBase[i] = m.emission.intensity }
                m.emission.intensity = signBase[i] * CGFloat(0.15 + 0.85 * min(1, k * 1.4))
            }
            lastSignK = CGFloat(0.15 + 0.85 * min(1, k * 1.4))
        }
        // fog
        if let fc = scene.fogColor as? UIColor, lastFogColor == nil || !fc.isEqual(lastFogColor) { baseFogColor = fc }
        if f > 0.01 {
            let near: Float = dark ? 2 : (outside ? 5 : 18)
            let far: Float = dark ? 26 : (outside ? 46 : 120)
            scene.fogStartDistance = CGFloat(lerpf(160, near, f))
            scene.fogEndDistance = CGFloat(lerpf(430, far, f))
            let night = UIColor(red: 0.03, green: 0.035, blue: 0.055, alpha: 1)
            let c = blend(baseFogColor, night, CGFloat(f))
            scene.fogColor = c
            lastFogColor = c
        } else if lastFogColor != nil {
            scene.fogStartDistance = 160
            scene.fogEndDistance = 430
            scene.fogColor = baseFogColor
            lastFogColor = nil
        }
    }
    private var lastSignK: CGFloat = 1

    private func blend(_ a: UIColor, _ b: UIColor, _ t: CGFloat) -> UIColor {
        var r1: CGFloat = 0, g1: CGFloat = 0, b1: CGFloat = 0, a1: CGFloat = 0
        var r2: CGFloat = 0, g2: CGFloat = 0, b2: CGFloat = 0, a2: CGFloat = 0
        a.getRed(&r1, green: &g1, blue: &b1, alpha: &a1)
        b.getRed(&r2, green: &g2, blue: &b2, alpha: &a2)
        return UIColor(red: r1 + (r2 - r1) * t, green: g1 + (g2 - g1) * t, blue: b1 + (b2 - b1) * t, alpha: 1)
    }

    // MARK: LOCKUP shutters

    private func buildShutters() {
        let slat = SCNMaterial()
        slat.lightingModel = .physicallyBased
        slat.diffuse.contents = NightFX.slatImage()
        slat.metalness.contents = 0.75
        slat.roughness.contents = 0.45
        slat.diffuse.wrapT = .repeat
        slat.diffuse.wrapS = .repeat
        let hazard = SCNMaterial()
        hazard.lightingModel = .physicallyBased
        hazard.diffuse.contents = NightFX.hazardImage()
        hazard.roughness.contents = 0.6
        let housingMat = MatLib.color(0x3A3F46, rough: 0.5, metal: 0.6)
        for (i, x) in mall.exits.enumerated() where i < 8 {
            let alongX = abs(x.facing.x) < 0.5
            let width = (alongX ? x.door.w : x.door.d) + 0.4
            let h: Float = 3.2
            let pivot = SCNNode()
            let c = x.door.center - x.facing * 0.35
            pivot.simdPosition = V3(c.x, h, c.y)
            pivot.eulerAngles.y = yawOf(x.facing)
            let box = SCNBox(width: CGFloat(width), height: CGFloat(h), length: 0.07, chamferRadius: 0)
            let m = slat.copy() as? SCNMaterial ?? slat
            m.diffuse.contentsTransform = SCNMatrix4MakeScale(Float(max(1, width / 1.2)), Float(h / 0.6), 1)
            box.materials = [m, m, m, m, m, m]
            let panel = SCNNode(geometry: box)
            panel.simdPosition = V3(0, -h / 2, 0)
            pivot.addChildNode(panel)
            let bar = SCNNode(geometry: SCNBox(width: CGFloat(width), height: 0.16, length: 0.1, chamferRadius: 0))
            bar.geometry?.materials = [hazard]
            bar.simdPosition = V3(0, -h + 0.08, 0)
            pivot.addChildNode(bar)
            pivot.simdScale = V3(1, 0.001, 1)
            pivot.isHidden = true
            node.addChildNode(pivot)
            shutters.append(pivot)
            let housing = SCNNode(geometry: SCNBox(width: CGFloat(width + 0.2), height: 0.36, length: 0.4, chamferRadius: 0.04))
            housing.geometry?.firstMaterial = housingMat
            housing.simdPosition = V3(c.x, h + 0.16, c.y)
            housing.eulerAngles.y = yawOf(x.facing)
            housing.isHidden = true
            node.addChildNode(housing)
            shutterHousing.append(housing)
            shutterDown.append(0)
        }
    }

    private func updateShutters(snap: WorldSnapshot, afterHours: Bool, dt: Float) {
        for i in 0..<shutters.count {
            let want: Float = snap.team.exitsLocked & (UInt8(1) << UInt8(i)) != 0 ? 1 : 0
            let cur = shutterDown[i]
            let next = approach(cur, want, dt * (want > cur ? 0.9 : 0.6))
            shutterDown[i] = next
            shutters[i].isHidden = next < 0.01
            if next != cur || (next > 0 && shutters[i].simdScale.y != next) { shutters[i].simdScale = V3(1, max(0.001, next), 1) }
            shutterHousing[i].isHidden = !afterHours && next < 0.01
        }
    }

    private static func slatImage() -> UIImage {
        let w = 64, h = 64
        let r = UIGraphicsImageRenderer(size: CGSize(width: w, height: h))
        return r.image { ctx in
            let c = ctx.cgContext
            for y in 0..<8 {
                let y0 = CGFloat(y * 8)
                c.setFillColor(UIColor(white: 0.62, alpha: 1).cgColor)
                c.fill(CGRect(x: 0, y: y0, width: CGFloat(w), height: 6))
                c.setFillColor(UIColor(white: 0.78, alpha: 1).cgColor)
                c.fill(CGRect(x: 0, y: y0 + 1, width: CGFloat(w), height: 1.5))
                c.setFillColor(UIColor(white: 0.3, alpha: 1).cgColor)
                c.fill(CGRect(x: 0, y: y0 + 6, width: CGFloat(w), height: 2))
            }
        }
    }

    private static func hazardImage() -> UIImage {
        let r = UIGraphicsImageRenderer(size: CGSize(width: 128, height: 16))
        return r.image { ctx in
            let c = ctx.cgContext
            c.setFillColor(UIColor(red: 0.95, green: 0.78, blue: 0.1, alpha: 1).cgColor)
            c.fill(CGRect(x: 0, y: 0, width: 128, height: 16))
            c.setFillColor(UIColor(white: 0.08, alpha: 1).cgColor)
            for k in stride(from: -16, to: 144, by: 16) {
                c.move(to: CGPoint(x: k, y: 16)); c.addLine(to: CGPoint(x: k + 8, y: 16))
                c.addLine(to: CGPoint(x: k + 16, y: 0)); c.addLine(to: CGPoint(x: k + 8, y: 0)); c.closePath()
                c.fillPath()
            }
        }
    }

    // MARK: the monster's eyes
    // the mesh monster carries its eyes on its head bone (FXNightEyes.swift: CharMeshProps.monsterEyes); this
    // drives them (ignite over 0.4 s when it stands up, a 100 ms blink every 6-9 s, brighter while it roars; they stay
    // lit through blackouts). The root-placed pair below is only the fallback for a procedural (non-mesh) monster.

    private func buildEyes() {
        let pair = MonsterEyes.pair(spacing: 0.085, radius: 0.028)
        eyes.addChildNode(pair)
        let l = SCNLight()
        l.type = .omni
        l.color = UIColor(red: 1, green: 0.15, blue: 0.05, alpha: 1)
        l.intensity = 140
        l.attenuationStartDistance = 0.2
        l.attenuationEndDistance = 3.5
        eyeLight.light = l
        eyeLight.simdPosition = V3(0, 0, -0.25)
        eyes.addChildNode(eyeLight)
        eyes.isHidden = true
        node.addChildNode(eyes)
    }

    private func updateEyes(snap: WorldSnapshot, time: Double, dt: Float) {
        var mon: CharSnap? = nil
        for c in snap.chars where c.arch == .monster && c.pose != .gone { mon = c; break }
        // crouched behind the cars (CharFlags.hiding) = no eyes; they ignite when it stands up
        let up = mon.map { ($0.pose == .stand && !$0.flags.contains(.hiding)) || $0.pose == .stagger || $0.pose == .tased || $0.pose == .held } ?? false
        if up && !eyeWasUp { eyeIgnite = 0 }                 // it just stood up (or showed up): the eyes ignite
        eyeWasUp = up
        eyeIgnite = up ? min(1, eyeIgnite + dt / 0.4) : 0
        nextBlink -= dt
        if nextBlink <= 0 { nextBlink = Float.random(in: 6...9); blinkT = 0.1 }
        if blinkT > 0 { blinkT -= dt }
        let roar = mon?.act == .roar
        let k = eyeIgnite * eyeIgnite * (blinkT > 0 ? 0 : 1)
        // far away the eye spheres grow (2.7x at 35 m) so they stay two red points on a phone screen
        MonsterEyes.apply(k: k, glowMul: roar ? 1.35 : 1, lightMul: roar ? 2.5 : 1, scale: clampf(frame.monsterD / 13, 1, 3))
        // fallback: no mesh monster on screen -> root-placed eyes
        guard MonsterEyes.node == nil, let m = mon, up, k >= 0.02 else { eyes.isHidden = true; return }
        eyes.isHidden = false
        let f = fwd(m.yaw)
        let bob = 0.03 * sin(Float(time) * 6 + Float(m.id))
        eyes.simdPosition = m.pos + V3(0, Tune.monsterHeight - 0.24 + bob, 0) + f * 0.3
        eyes.eulerAngles = SCNVector3(0, m.yaw, 0)
        eyeLight.light?.intensity = CGFloat((roar ? 320 : 140) * k)
    }

    // MARK: set dressing for the callouts

    private func updateDressing(snap: WorldSnapshot, time: Double, rebuild: Bool) {
        if rebuild {
            var alive = Set<IncID>()
            for i in snap.incs where i.state == .active || dressing[i.id] != nil {
                switch i.kind {
                case .clawKid, .massageHog:
                    alive.insert(i.id)
                    if dressing[i.id] == nil, i.state == .active {
                        let n = i.kind == .clawKid ? NightFX.clawMachine() : NightFX.massageChair()
                        n.simdPosition = V3(i.pos.x, Mall.floorY[Int(min(2, i.level))], i.pos.z)
                        n.eulerAngles.y = yaw(forStore: Int(i.store))
                        node.addChildNode(n)
                        dressing[i.id] = n
                    }
                case .lightsOut:
                    if i.state == .active {
                        alive.insert(i.id)
                        if breakers[i.id] == nil {
                            let b = NightFX.breakerBlink()
                            b.simdPosition = i.pos + V3(0, 1.7, 0)
                            node.addChildNode(b)
                            breakers[i.id] = b
                        }
                    }
                default: break
                }
            }
            for (id, n) in dressing where !alive.contains(id) && !snap.incs.contains(where: { $0.id == id }) {
                n.removeFromParentNode(); dressing[id] = nil
            }
            for (id, n) in breakers where !alive.contains(id) { n.removeFromParentNode(); breakers[id] = nil }
            // CCTV desk glow while a case still needs the footage
            let needTape = snap.incs.contains { $0.state == .active && $0.flags.contains(.investigate) && !$0.clues.contains(.cctv) }
            if needTape && cctvGlow == nil, let desk = MallLot.cctvDesk(mall) {
                let g = NightFX.cctvHighlight()
                g.simdPosition = desk
                if let s = MallLot.office(mall) { g.eulerAngles.y = yawOf(s.facing) }
                node.addChildNode(g)
                cctvGlow = g
            } else if !needTape, let g = cctvGlow {
                g.removeFromParentNode()
                cctvGlow = nil
            }
        }
        // claw machine claw swing + breaker blink + CCTV pulse
        let t = Float(time)
        for (_, n) in dressing { if let claw = n.childNode(withName: "claw", recursively: false) { claw.eulerAngles.z = 0.18 * sin(t * 1.7) } }
        for (_, b) in breakers { b.isHidden = sin(t * 7) < -0.2 }
        if let g = cctvGlow, let l = g.childNode(withName: "glow", recursively: false)?.light { l.intensity = CGFloat(260 + 160 * sin(t * 3)) }
    }

    private func yaw(forStore si: Int) -> Float {
        guard si >= 0, si < mall.stores.count else { return 0 }
        return yawOf(mall.stores[si].facing)
    }

    /// Arcade claw machine big enough for a kid (glass front faces local -z = the store's facing).
    private static func clawMachine() -> SCNNode {
        let n = SCNNode()
        n.name = "clawMachine"
        let red = PK.m(0xD8262E, 0.35)
        let yellow = PK.m(0xF2C230, 0.4)
        let glass = PK.g(.glass)
        n.pkBox(1.25, 0.22, 1.25, red, 0, 0, 0)
        n.pkBox(1.27, 0.05, 1.27, yellow, 0, 0.22, 0)
        for (x, z) in [(Float(-0.6), Float(-0.6)), (0.6, -0.6), (-0.6, 0.6), (0.6, 0.6)] { n.pkBox(0.06, 1.75, 0.06, yellow, x, 0.22, z) }
        n.pkBox(1.2, 1.7, 0.02, glass, 0, 0.25, -0.61)
        n.pkBox(1.2, 1.7, 0.02, glass, 0, 0.25, 0.61)
        n.pkBox(0.02, 1.7, 1.2, glass, -0.61, 0.25, 0)
        n.pkBox(0.02, 1.7, 1.2, glass, 0.61, 0.25, 0)
        n.pkBox(1.3, 0.32, 1.3, red, 0, 1.97, 0)
        n.pkPlane(1.1, 0.26, PK.sign("CLAW KING", bg: 0xD8262E, fg: 0xFFE14A, w: 320, h: 80, glow: 1.2), 0, 2.13, -0.66)
        // the claw
        let claw = n.pkGroup(0.25, 1.95, 0.1)
        claw.name = "claw"
        claw.pkCyl(0.008, 0.5, PK.g(.chrome), 0, -0.5, 0, seg: 6)
        claw.pkSph(0.05, PK.g(.chrome), 0, -0.52, 0, seg: 8)
        for k in 0..<3 {
            let a = Float(k) * 2.094
            claw.pkBox(0.015, 0.14, 0.015, PK.g(.chrome), cos(a) * 0.05, -0.66, sin(a) * 0.05, rx: sin(a) * 0.4, rz: -cos(a) * 0.4)
        }
        // plush pile under the kid
        let colors: [UInt32] = [0xF48FB1, 0x7FD1F5, 0xFFD54F, 0xA5D6A7, 0xCE93D8, 0xFFAB91]
        var k = 0
        for x in stride(from: Float(-0.42), through: 0.42, by: 0.21) {
            for z in stride(from: Float(-0.42), through: 0.42, by: 0.28) {
                let h = 0.3 + 0.05 * Float(k % 3)
                n.pkSph(0.11, PK.m(colors[k % colors.count], 0.9), x, h, z, sy: 0.85, seg: 7)
                k += 1
            }
        }
        n.pkBox(0.5, 0.18, 0.06, PK.glow(0x3DFF7A, 0.9), -0.25, 0.02, -0.64)
        return n
    }

    /// Black leather massage chair (seat 0.45 m, faces local -z).
    private static func massageChair() -> SCNNode {
        let n = SCNNode()
        n.name = "massageChair"
        let leather = PK.g(.leather)
        let dark = PK.m(0x1A1A1E, 0.45)
        n.pkBox(0.8, 0.3, 0.9, dark, 0, 0, 0.05)
        n.pkBox(0.72, 0.14, 0.78, leather, 0, 0.3, 0.02)
        let back = n.pkBox(0.72, 0.95, 0.22, leather, 0, 0.42, 0.46, rx: -0.32)
        _ = back
        n.pkBox(0.16, 0.34, 0.82, leather, -0.44, 0.3, 0.04)
        n.pkBox(0.16, 0.34, 0.82, leather, 0.44, 0.3, 0.04)
        n.pkBox(0.62, 0.12, 0.5, leather, 0, 0.1, -0.62, rx: 0.5)
        n.pkBox(0.5, 0.26, 0.24, leather, 0, 1.28, 0.78, rx: -0.32)
        n.pkBox(0.16, 0.06, 0.1, PK.glow(0x46A8FF, 1.1), 0.44, 0.65, -0.3)
        n.pkPlane(0.6, 0.18, PK.sign("FREE DEMO", bg: 0x1A1A1E, fg: 0x46A8FF, w: 256, h: 64, glow: 1.0), 0, 0.2, -0.47)
        return n
    }

    private static func breakerBlink() -> SCNNode {
        let n = SCNNode()
        n.pkSph(0.05, PK.glow(0xFF3B1F, 2.0), 0, 0, 0, seg: 8)
        let l = SCNLight()
        l.type = .omni
        l.color = UIColor(red: 1, green: 0.25, blue: 0.1, alpha: 1)
        l.intensity = 220
        l.attenuationStartDistance = 0.3
        l.attenuationEndDistance = 5
        n.light = l
        return n
    }

    /// While a case still needs the footage: a big PLAYBACK monitor on the security desk (between its two CCTV screens,
    /// facing the operator's chair = local +z, like the desk fixture), a REC sign over it for whoever walks in, a glow.
    private static func cctvHighlight() -> SCNNode {
        let n = SCNNode()
        let black = PK.g(.plasticBlack)
        n.pkBox(0.12, 0.02, 0.12, black, 0, 1.0, -0.28)                                     // foot
        n.pkBox(0.04, 0.24, 0.04, black, 0, 1.0, -0.28)                                     // neck
        n.pkBox(0.8, 0.5, 0.05, black, 0, 1.2, -0.28)                                       // bezel
        n.pkPlane(0.74, 0.44, PK.sign("CAM 6  ◉ PLAYBACK", bg: 0x0A2A1A, fg: 0x9DFFB8, w: 320, h: 190, glow: 1.4), 0, 1.45, -0.25, ry: .pi)
        n.pkPlane(1.2, 0.26, PK.sign("◉ REC  CCTV", bg: 0x2A0808, fg: 0xFF5A4A, w: 384, h: 80, glow: 1.3), 0, 2.15, -0.3)
        let g = SCNNode()
        g.name = "glow"
        let l = SCNLight()
        l.type = .omni
        l.color = UIColor(red: 0.45, green: 0.75, blue: 1, alpha: 1)
        l.intensity = 300
        l.attenuationStartDistance = 0.5
        l.attenuationEndDistance = 4.5
        g.light = l
        g.simdPosition = V3(0, 1.6, 0)
        n.addChildNode(g)
        return n
    }
}
