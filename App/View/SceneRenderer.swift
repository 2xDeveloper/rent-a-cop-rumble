import SceneKit
import UIKit
import simd

// The 3D game view: owns the SCNScene, the first-person camera (head bob, sway, shake, ragdoll cam when you're
// down, seated cam on vehicles), post-processing (HDR, bloom, SSAO by quality tier), character/vehicle/prop/decal
// nodes kept in sync with the interpolated snapshot, the first-person arms, FX, the objective beacon and GPS path.
// GameSession calls ONLY this API.

final class GameRenderer {
    let scene = SCNScene()
    let camera = SCNNode()
    let mall: Mall
    let quality: GraphicsQuality
    let localSlot: Int
    private(set) var players: [PlayerInfo]
    let shell: MallShellNode
    let props: MallPropsNode
    let fx: FXSystem
    let night: NightFX                  // lights out, LOCKUP shutters, monster fog, flicker
    let nightLook: NightLook            // after-hours lighting, driven through NightFX
    let arms: FirstPersonArms
    private let worldNodes = SceneWorldNodes()

    private struct CharEntry { var node: CharacterNode; var stamp: UInt32; var marker: CharMarker }
    private struct VehEntry { var node: VehicleNode; var stamp: UInt32 }
    private var chars: [CharID: CharEntry] = [:]
    private var vehs: [VehID: VehEntry] = [:]
    private var stamp: UInt32 = 0
    private var scratchC: [CharID] = []
    private var scratchV: [VehID] = []
    private var dazeList: [(CharID, V3)] = []
    private var localHidden: Bool? = nil
    private var rig = SceneCameraRig()
    private var fixedCam: [Float]? = DevArgs.floats("-cam")
    private var tourStart: Double = -1
    private var statsStart: Double = -1
    static let tour: [[Float]] = [
        [-46, 1.7, 0, -1.5708, 0],          // L1 concourse looking east
        [0, 13.6, -7.2, 3.14159, -0.5],     // L3 balcony looking down the atrium
        [0, 8.4, 11, 3.14159, -0.22],       // L2 food court
        [-20, 7.7, -6.6, -1.5708, 0],       // L2 north walkway, storefronts
        [-3, 2.4, 5.5, 1.25, 0.08],         // L1 escalators + fountain
        [-52, 1.7, 0, 1.5708, 0.02],        // west entrance from inside
    ]
    /// `-looktour`: daytime spots (L1 concourse, L3 balcony, food court, BEST BYE inside, the west
    /// entrance), 6 s each.
    static let lookTourOn = DevArgs.has("-looktour")
    /// `-guideat x,y,z`: put the objective beacon there (GPS beacon screenshots).
    static let guideAt: V3? = DevArgs.floats("-guideat").flatMap { $0.count >= 3 ? V3($0[0], $0[1], $0[2]) : nil }
    static let lookTour: [[Float]] = [
        [-46, 1.7, 0, -1.5708, 0],
        [0, 13.6, -7.2, 3.14159, -0.5],
        [0, 8.4, 11, 3.14159, -0.22],
        [-46, 1.7, 11.2, 3.14159, -0.1],
        [-52, 1.7, 0, 1.5708, 0.02],
    ]
    #if DEBUG
    private let demo: SceneDemo? = SceneDemo.enabled ? SceneDemo() : nil
    #endif
    // settings copied in by GameSession every frame (FOV, night brightness, graphics, SHOW FPS),
    // frame-time stats for the SHOW FPS line
    var settings = GameSettings()
    private var applied: GameSettings? = nil
    private weak var view: SCNView?
    private let perf = FramePerf()
    private var overlay: PerfOverlay? = nil
    private let fovFlag: Float? = DevArgs.float("-fov")
    // graphics tiers: picked by GPU family (ViewUtil), render scale + MSAA + bloom per tier, dynamic resolution + heat
    let tier: Tier
    private var baseScale: CGFloat
    private var gov = PerfGovernor()
    private var perfSec = 0
    private var perfMax: Float = 0
    private var perfMiss = 0

    init(mall: Mall, players: [PlayerInfo], localSlot: Int, quality: GraphicsQuality) {
        self.mall = mall
        self.players = players
        self.localSlot = localSlot
        self.quality = quality
        let gs = GameSettings.load()
        tier = DeviceTier.tier(graphics: gs.graphics)
        baseScale = DeviceTier.renderScale(graphics: gs.graphics)
        shell = MallShellNode(mall: mall, quality: quality)
        props = MallPropsNode(mall: mall, quality: quality)
        fx = FXSystem(quality: quality)
        night = NightFX(mall: mall, shell: shell, quality: quality)
        nightLook = NightLook(mall: mall, quality: quality)
        let myLook = players.first { $0.slot == localSlot }?.look ?? Look()
        arms = FirstPersonArms(look: myLook, quality: quality)
        let cam = SCNCamera()
        cam.fieldOfView = CGFloat(fovFlag ?? gs.fov)
        cam.zNear = 0.05
        cam.zFar = 400
        GameRenderer.applyPost(cam, quality: quality, tier: tier)
        camera.camera = cam
        camera.name = "playerCamera"
        camera.addChildNode(arms)
        scene.rootNode.addChildNode(shell.node)
        scene.rootNode.addChildNode(props.node)
        scene.rootNode.addChildNode(worldNodes.node)
        scene.rootNode.addChildNode(fx.node)
        scene.rootNode.addChildNode(night.node)
        scene.rootNode.addChildNode(nightLook.node)
        night.look = nightLook
        scene.rootNode.addChildNode(camera)
        shell.install(in: scene)
        fx.pelvisOf = { [weak self] id in self?.chars[id]?.node.pelvisPosition }
        if GameRenderer.c2 {
            // normal-map check: every light off, no image-based light, one directional light straight down (it rakes
            // every wall: recessed grout must read dark-over-bright, i.e. lit from above)
            for n in scene.rootNode.childNodes where n.light != nil { n.isHidden = true }
            let d = SCNNode()
            let l = SCNLight()
            l.type = .directional
            l.intensity = 1800
            d.light = l
            d.eulerAngles = SCNVector3(-Float.pi / 2, 0, 0)
            scene.rootNode.addChildNode(d)
        }
    }
    /// `-c2`: the normal-map orientation check lighting.
    static let c2 = DevArgs.has("-c2")

    /// Cartoon-real look: HDR + bloom for emissive signs on EVERY tier (the lower render scale pays for it), bloom
    /// radius by tier, SSAO on high only (-ssao), a slight vignette and grade.
    /// Highlights get headroom instead of clipping (white point 1.6: the sunlit skylight patch and the floor
    /// highlights roll off), a softer grade (the textures are already saturated), no auto exposure (the
    /// night must be controlled darkness, not auto-brightened).
    static let dayExposure: CGFloat = -0.3
    private static func applyPost(_ cam: SCNCamera, quality: GraphicsQuality, tier: Tier) {
        cam.wantsExposureAdaptation = false
        cam.wantsHDR = !PerfLog.noHDR
        cam.exposureOffset = dayExposure
        cam.whitePoint = 1.6
        cam.bloomIntensity = 0.4
        cam.bloomThreshold = 1.0
        cam.bloomBlurRadius = tier.bloomRadius
        cam.vignettingIntensity = 0.35
        cam.vignettingPower = 1.5
        cam.contrast = 0.14
        cam.saturation = 1.05
        if quality == .high && DevArgs.has("-ssao") {
            cam.screenSpaceAmbientOcclusionIntensity = 0.7
            cam.screenSpaceAmbientOcclusionRadius = 0.9
            cam.screenSpaceAmbientOcclusionBias = 0.03
            cam.screenSpaceAmbientOcclusionDepthThreshold = 0.25
            cam.screenSpaceAmbientOcclusionNormalThreshold = 0.4
        }
    }

    /// One-time SCNView setup (called by the session when the view appears).
    func configure(_ view: SCNView) {
        self.view = view
        view.scene = scene
        view.pointOfView = camera
        view.isPlaying = true
        view.rendersContinuously = true
        view.backgroundColor = .black
        applyView(showFPS: GameSettings.load().showFPS)
        Prewarm.start(view: view)
    }

    /// Main thread: render scale (contentScaleFactor, never above the screen's native scale), MSAA by tier, the frame
    /// cap (60 even on ProMotion: 120 Hz would double GPU work + battery; 30 when hot / Low Power Mode), and SHOW FPS
    /// = SceneKit's statistics bar (fps, draw calls, triangles; tap it for the CPU / GPU split) + one PerfOverlay line.
    private func applyView(showFPS: Bool) {
        guard let v = view else { return }
        let native = v.window?.screen.nativeScale ?? v.traitCollection.displayScale
        let scale = max(1, min(native > 0 ? native : 3, baseScale + gov.scaleOffset + gov.heatOffset))
        if abs(v.contentScaleFactor - scale) > 0.01 { v.contentScaleFactor = scale }
        let aa: SCNAntialiasingMode = tier.msaa && !PerfLog.noMSAA ? .multisampling2X : .none
        if v.antialiasingMode != aa { v.antialiasingMode = aa }
        if v.preferredFramesPerSecond != gov.fps { v.preferredFramesPerSecond = gov.fps }
        let stats = showFPS || DevArgs.has("-fps")
        if v.showsStatistics != stats { v.showsStatistics = stats }
        if stats && overlay == nil {
            let o = PerfOverlay(size: v.bounds.size)
            overlay = o
            v.overlaySKScene = o
        } else if !stats && overlay != nil {
            v.overlaySKScene = nil
            overlay = nil
        }
    }

    /// Render thread, every frame: settings changes, the frame-time stats, dynamic resolution + heat / battery.
    /// (GRAPHICS changes the render scale at once; the tier's build-time detail follows on the next shift.)
    private func perfTick(dt: Float) {
        var viewDirty = false
        if applied != settings {
            let old = applied
            applied = settings
            if old != nil && old?.graphics != settings.graphics {
                baseScale = DeviceTier.renderScale(graphics: settings.graphics)
                gov.scaleOffset = 0
            }
            if old?.graphics != settings.graphics || old?.showFPS != settings.showFPS { viewDirty = true }
        }
        let second = perf.add(dt)
        if PerfLog.on { perfMax = max(perfMax, dt); if dt > 0.02 { perfMiss += 1 } }
        if gov.tick(dt: dt, p95: perf.p95, tier: tier, base: baseScale) {
            viewDirty = true
            let shadowsOn = !gov.shadowsOff && !PerfLog.noShadow
            if quality == .high, let l = shell.sun.light, l.castsShadow != shadowsOn { l.castsShadow = shadowsOn }
        }
        if viewDirty {
            let fps = settings.showFPS
            DispatchQueue.main.async { [weak self] in self?.applyView(showFPS: fps) }
        }
        if second && PerfLog.on {
            perfSec += 1
            let c = PerfLog.takeCPU(), sec = PerfLog.takeSec()
            print(String(format: "RACPERF t=%d tier=%@ scale=%.2f p50=%.1f p95=%.1f max=%.0f miss=%d cpu=%.1f cpumax=%.1f sim=%.1f ren=%.1f aud=%.1f heat=%d %@",
                         perfSec, tier.name, Double(baseScale + gov.scaleOffset + gov.heatOffset), Double(perf.p50),
                         Double(perf.p95), Double(perfMax * 1000), perfMiss, c.avg, c.max, sec[0], sec[1], sec[2],
                         ProcessInfo.processInfo.thermalState.rawValue, PerfLog.takeSub()))
            perfMax = 0; perfMiss = 0
            if let q = PerfLog.quitAfter, Double(perfSec) >= q { fflush(stdout); exit(0) }
        }
        if second, let o = overlay {
            let scale = Double(baseScale + gov.scaleOffset + gov.heatOffset)
            o.set(String(format: "TIER %@ %.2fx  p50 %.1f  p95 %.1f ms  cap %d", tier.name, scale, Double(perf.p50),
                         Double(perf.p95), gov.fps))
        }
    }

    // MARK: per frame

    func update(snap snapIn: WorldSnapshot, events eventsIn: [GameEvent], local localIn: LocalView, dt: Float, time: Double) {
        var snap = snapIn
        var events = eventsIn
        var local = localIn
        let t = Float(time.truncatingRemainder(dividingBy: 3600))
        perfTick(dt: dt)
        if let g = GameRenderer.guideAt { local.guideTarget = g }
        if GameRenderer.c2 { scene.lightingEnvironment.intensity = 0 }
        #if DEBUG
        if let d = demo {
            let cp = fixedCam.map { $0.count >= 3 ? V3($0[0], $0[1], $0[2]) : local.pos } ?? (local.pos + V3(0, Tune.eyeHeight, 0))
            let yw = fixedCam.map { $0.count >= 4 ? $0[3] : local.yaw } ?? local.yaw
            d.inject(snap: &snap, local: &local, events: &events, camPos: cp, yaw: yw, time: time)
        }
        #endif
        stamp &+= 1
        let lid = local.charId
        var pt = PerfLog.on ? CACurrentMediaTime() : 0

        // characters
        var created = 0
        dazeList.removeAll(keepingCapacity: true)
        for c in snap.chars {
            let d = dist2(c.pos, local.pos)
            let cull = d > 55 || (Int(c.level) != local.level && d > 24) || c.pose == .gone
            var entry = chars[c.id]
            if entry == nil {
                // one new character a frame after the first 2 s (each costs 1-3 ms; 3-5 at once was a hitch)
                if cull || created >= (stamp < 120 ? 3 : 1) { continue }
                created += 1
                if PerfLog.on { PerfLog.created += 1 }
                let p = c.arch == .officer ? players.first { $0.slot == Int(c.slot) } : nil
                let look = p?.look ?? (c.arch == .officer ? Look.randomGuard(seed: UInt32(max(0, Int(c.slot)))) : Look.npc(seed: c.seed, arch: c.arch))
                let isMe = c.id == lid || (c.arch == .officer && Int(c.slot) == localSlot)
                let ct0 = PerfLog.on ? CACurrentMediaTime() : 0
                defer { if PerfLog.on { PerfLog.newMax = max(PerfLog.newMax, CACurrentMediaTime() - ct0) } }
                let n = CharacterNode(snap: c, look: look, name: isMe ? nil : p?.name,
                                      slotColor: c.slot >= 0 ? slotColors[Int(c.slot) % 4] : nil, quality: quality,
                                      character: p?.character)
                scene.rootNode.addChildNode(n)
                entry = CharEntry(node: n, stamp: stamp, marker: .none)
            }
            guard var e = entry else { continue }
            e.stamp = stamp
            if cull {
                e.node.isHidden = true
                chars[c.id] = e
                continue
            }
            e.node.isHidden = false
            let at0 = PerfLog.on ? CACurrentMediaTime() : 0
            e.node.apply(c, dt: dt, time: time)
            if PerfLog.on {
                let a = CACurrentMediaTime() - at0
                if a > PerfLog.applyMax { PerfLog.applyMax = a; PerfLog.applyWho = "\(c.arch)/\(c.pose)/act\(c.act)/d\(Int(d))" }
            }
            let m = GameRenderer.marker(for: c, localSlot: localSlot, localId: lid)
            if m != e.marker { e.node.setMarker(m); e.marker = m }
            if c.flags.contains(.dazed) { dazeList.append((c.id, e.node.headPosition)) }
            chars[c.id] = e
        }
        scratchC.removeAll(keepingCapacity: true)
        for (id, e) in chars where e.stamp != stamp { scratchC.append(id) }
        for id in scratchC {
            if let e = chars.removeValue(forKey: id) { e.node.removeFromParentNode() }
        }
        #if DEBUG
        if let d = demo { dazeList.append((60000, d.dazeHead)) }
        #endif

        PerfLog.lap(&pt, 0)
        // vehicles
        for v in snap.vehs {
            let far = dist2(v.pos, local.pos) > 90
            var entry = vehs[v.id]
            if entry == nil {
                if far { continue }
                let n = VehicleNode(v, quality: quality)
                scene.rootNode.addChildNode(n)
                entry = VehEntry(node: n, stamp: stamp)
            }
            guard var e = entry else { continue }
            e.stamp = stamp
            e.node.isHidden = far
            if !far {
                e.node.seatedView = local.pose == .ride && v.id == local.veh && !VehSeats.chaseOn(local, kind: v.kind)
                e.node.apply(v, dt: dt, time: time)
                // your own vehicle follows the locally predicted position (the snapshot lags ~100 ms)
                if local.pose == .ride && v.id == local.veh && v.driver == lid && lid != 0 && simd_length(local.pos - v.pos) < 3 {
                    e.node.simdPosition = local.pos
                }
            }
            vehs[v.id] = e
        }
        scratchV.removeAll(keepingCapacity: true)
        for (id, e) in vehs where e.stamp != stamp { scratchV.append(id) }
        for id in scratchV {
            if let e = vehs.removeValue(forKey: id) { e.node.removeFromParentNode() }
        }

        PerfLog.lap(&pt, 1)
        // events: ragdoll kicks + screen shake + FX
        for e in events {
            if e.kind == .knockdown || e.kind == .yeet || e.kind == .runOver { chars[e.kind == .yeet ? e.b : e.a]?.node.kick(e.vec) }
            if lid != 0 { applyShake(e, lid: lid, local: local) }
            fx.handle(e, snap: snap, mall: mall)
            night.handle(e, snap: snap)
        }

        PerfLog.lap(&pt, 2)
        // camera (-camtour cycles preset views every 4 s; -looktour: the daytime spots, 6 s each)
        var fc = fixedCam
        if DevArgs.has("-camtour") {
            if tourStart < 0 { tourStart = time }
            fc = GameRenderer.tour[Int((time - tourStart) / 4.0) % GameRenderer.tour.count]
        } else if GameRenderer.lookTourOn {
            if tourStart < 0 { tourStart = time }
            fc = GameRenderer.lookTour[Int((time - tourStart) / 6.0) % GameRenderer.lookTour.count]
        }
        let baseFov = clampf(fovFlag ?? settings.fov, 40, 100)       // FIELD OF VIEW setting (-fov N for A/B shots)
        if let c = fc, c.count >= 5 {
            camera.simdPosition = V3(c[0], c[1], c[2])
            camera.simdOrientation = SceneCameraRig.quat(yaw: c[3], pitch: c[4])
            camera.camera?.fieldOfView = CGFloat(baseFov)
            arms.isHidden = true
        } else {
            rig.baseFov = baseFov
            rig.update(local: local, snap: snap, mall: mall, dt: dt, time: t, target: chars[lid]?.node)
            // with my own body in first person nothing of it closer than 12 cm is drawn (collar / shoulder / a fist
            // at the lens were big blobs); walls stay >= 0.2 m away (body radius 0.34)
            let zn: CGFloat = CharHeadCam.bodyActive ? 0.12 : 0.05
            if let c = camera.camera, c.zNear != zn { c.zNear = zn }
            // my first-person arms at a natural viewmodel distance (after the eye is placed)
            if CharHeadCam.bodyActive, let me = chars[lid]?.node { me.fpArmView(camPos: rig.position, camQ: rig.orientation, local: local) }
            camera.simdPosition = rig.position
            camera.simdOrientation = rig.orientation
            camera.camera?.fieldOfView = CGFloat(rig.fov)
            let chase = VehSeats.chaseOn(local, kind: snap.veh(local.veh)?.kind)   // chase cam = my body, no FP arms
            arms.isHidden = rig.thirdBlend > 0.2 || chase
            let hide = rig.thirdBlend < 0.35 && !chase
            if localHidden != hide, let me = chars[lid]?.node {
                me.setFirstPersonHidden(hide)
                localHidden = hide
            }
        }
        arms.update(local: local, dt: dt, time: time)
        PerfLog.lap(&pt, 3)
        DevStats.maybeDump(scene: scene, time: time, startTime: &statsStart)
        shell.update(time: time, dt: dt, snap: snap)
        shell.setClock(snap.team.clock)
        props.update(time: time, dt: dt, snap: snap)
        props.cull(camera: camera.simdPosition)
        PerfLog.lap(&pt, 4)
        worldNodes.sync(snap: snap, local: local, time: t)
        fx.setDazed(dazeList, time: t)
        // the GPS beacon goes quiet at night (no pillar, dim cold chevrons): fear, after hours or LOCKUP
        FXGuide.night = local.fear > 0.25 || snap.team.lights & 0x80 != 0 || snap.team.phase == .lockup
        fx.sync(snap: snap, dt: dt)
        fx.update(dt: dt, time: time, local: local, camera: camera)
        PerfLog.lap(&pt, 5)
        // NIGHT BRIGHTNESS: added to the night exposure only, by the night camera (NightCam: day -0.3,
        // + 0.2 after hours / + 0.25 dark floor or lot, + this; the slider counts once)
        NightCam.exposureBias = settings.nightBrightness
        night.update(snap: snap, local: local, dt: dt, time: time, camera: camera)
        PerfLog.lap(&pt, 6)
        // the HUD projection uses the camera's real FOV this frame (after the night / fear narrowing)
        RenderInfo.fov = Float(camera.camera?.fieldOfView ?? CGFloat(baseFov))
        if let cam = camera.camera {
            // at night the far clip ends just past the fog (the GPU culls everything you can't see)
            let zf = CGFloat(nightLook.nightK > 0.5 ? min(400, nightLook.fogEnd + 15) : 400)
            if abs(cam.zFar - zf) > 0.5 { cam.zFar = zf }
        }
    }

    /// A local button press: play the first-person animation right away.
    func cue(_ k: ActionKind) { arms.cue(k) }

    // MARK: helpers

    private static func marker(for c: CharSnap, localSlot: Int, localId: CharID) -> CharMarker {
        if c.arch == .officer { return (c.id != localId && Int(c.slot) != localSlot) ? .partner : .none }
        if c.arch == .monster { return .none }      // no marker gives away where it hides
        if c.arch == .kid && (c.flags.contains(.suspect) || c.flags.contains(.following) || c.inc != 0) { return .kid }
        if c.flags.contains(.suspect) { return .suspect }
        return .none
    }

    private func applyShake(_ e: GameEvent, lid: CharID, local: LocalView) {
        var s: Float = 0
        switch e.kind {
        case .punch: if e.b == lid { s = 0.4 } else if e.a == lid && e.b != 0 { s = 0.12 }
        case .slap: if e.b == lid { s = 0.55 } else if e.a == lid && e.b != 0 { s = 0.15 }
        case .stagger: if e.a == lid { s = 0.4 }
        case .knockdown: if e.a == lid { s = 0.9 }
        case .tackleHit: if e.b == lid { s = 0.85 } else if e.a == lid { s = 0.4 }
        case .runOver: if e.a == lid { s = 1.0 }
        case .suplex: if e.b == lid { s = 0.9 } else if e.a == lid { s = 0.5 }
        case .tased: if e.a == lid { s = 0.8 }
        case .yeet: if e.b == lid { s = 0.6 }
        case .land: if e.a == lid && e.value >= 150 { s = min(1, Float(e.value) / 600) }
        case .crash: if local.veh != 0 && Int32(local.veh) == e.value { s = 1.0 }
        case .smash: if simd_length(e.pos - local.pos) < 6 { s = 0.15 }
        default: break
        }
        if s > 0 { rig.addShake(s) }
    }
}
