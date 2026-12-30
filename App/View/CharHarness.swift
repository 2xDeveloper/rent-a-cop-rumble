import SceneKit
import UIKit
import simd

// Test scenes: `-harness chars` (a lineup of every archetype + poses incl. ragdolls mid-flight)
// and `-harness arms` (the first-person arms + taser).
//   -harness chars [-hview wide|guards|poses|arch]   (or -cam x,y,z,yaw,pitch)
//   -harness arms  [-hpose N] [-hsheet]               (hsheet = a contact sheet of poses in the world)

enum CharHarness {
    private final class Entry {
        let node: CharacterNode
        var snap: CharSnap
        let mod: (inout CharSnap, Float) -> Void
        let root: V3
        var kicked = false
        init(node: CharacterNode, snap: CharSnap, root: V3, mod: @escaping (inout CharSnap, Float) -> Void) {
            self.node = node; self.snap = snap; self.root = root; self.mod = mod
        }
    }

    static func make(_ name: String) -> (scene: SCNScene, camera: SCNNode)? {
        if name == "arms" { return makeArms() }
        if name == "clips" { return makeClips() }
        if name == "fp" { return makeFirstPerson() }
        if name == "chars" && CharClipLib.available && !DevArgs.has("-proceduralchars") { return makeMeshChars() }
        return makeChars()      // "proceduralchars" (+ -proceduralchars): every archetype + poses / ragdolls
    }

    // MARK: common

    private static func baseScene() -> (SCNScene, SCNNode) {
        let scene = SCNScene()
        scene.background.contents = UIColor(red: 0.50, green: 0.58, blue: 0.68, alpha: 1)
        // simple gradient environment so PBR materials have something to reflect
        let f = UIGraphicsImageRendererFormat(); f.scale = 1
        let env = UIGraphicsImageRenderer(size: CGSize(width: 256, height: 128), format: f).image { ctx in
            let cs = CGColorSpaceCreateDeviceRGB()
            let cols = [UIColor(white: 0.95, alpha: 1).cgColor, UIColor(red: 0.75, green: 0.8, blue: 0.9, alpha: 1).cgColor, UIColor(white: 0.35, alpha: 1).cgColor] as CFArray
            if let g = CGGradient(colorsSpace: cs, colors: cols, locations: [0, 0.5, 1]) {
                ctx.cgContext.drawLinearGradient(g, start: .zero, end: CGPoint(x: 0, y: 128), options: [])
            }
        }
        scene.lightingEnvironment.contents = env
        scene.lightingEnvironment.intensity = 1.1
        let sun = SCNNode()
        sun.light = SCNLight()
        sun.light?.type = .directional
        sun.light?.intensity = 1100
        sun.light?.castsShadow = true
        sun.light?.shadowMode = .deferred
        sun.light?.shadowRadius = 4
        sun.light?.shadowSampleCount = 4
        sun.eulerAngles = SCNVector3(-0.9, 0.5, 0)
        scene.rootNode.addChildNode(sun)
        let fill = SCNNode()
        fill.light = SCNLight()
        fill.light?.type = .ambient
        fill.light?.intensity = 350
        scene.rootNode.addChildNode(fill)
        let floor = SCNFloor()
        floor.reflectivity = 0.05
        floor.firstMaterial = MatLib.color(0x6E7078, rough: 0.8)
        let fn = SCNNode(geometry: floor)
        scene.rootNode.addChildNode(fn)
        let cam = SCNNode()
        let c = SCNCamera()
        c.fieldOfView = 60
        c.zNear = 0.05
        c.zFar = 300
        cam.camera = c
        scene.rootNode.addChildNode(cam)
        return (scene, cam)
    }

    private static func place(_ cam: SCNNode, _ x: Float, _ y: Float, _ z: Float, yaw: Float, pitch: Float) {
        cam.simdPosition = V3(x, y, z)
        cam.eulerAngles = SCNVector3(pitch, yaw, 0)
    }

    // MARK: chars

    private static func makeChars() -> (scene: SCNScene, camera: SCNNode)? {
        let (scene, cam) = baseScene()
        CharRagdoll.floorOverride = 0
        var entries: [Entry] = []
        var nextId: CharID = 1

        func add(_ arch: Archetype, _ look: Look, name: String? = nil, slot: Int8 = -1, at p: V3, yaw: Float = 0, flags: CharFlags = [],
                 mod: @escaping (inout CharSnap, Float) -> Void = { _, _ in }) {
            var s = CharSnap()
            s.id = nextId; nextId += 1
            s.arch = arch; s.slot = slot; s.seed = UInt32(nextId) &* 7919
            s.pos = p; s.yaw = yaw + Float.pi; s.flags = flags
            let col: UInt32? = slot >= 0 ? slotColors[Int(slot) % 4] : nil
            let n = CharacterNode(snap: s, look: look, name: name, slotColor: col, quality: .high)
            scene.rootNode.addChildNode(n)
            entries.append(Entry(node: n, snap: s, root: p, mod: mod))
        }

        // four guards
        var l0 = Look(); l0.skin = 2; l0.hair = HairStyle.short.rawValue; l0.hairColor = 0; l0.hat = HatStyle.cap.rawValue; l0.body = BodyType.average.rawValue
        var l1 = Look(); l1.skin = 5; l1.hair = HairStyle.afro.rawValue; l1.facial = FacialHair.goatee.rawValue; l1.body = BodyType.buff.rawValue; l1.hat = 0; l1.height = 4; l1.eyes = EyeStyle.angry.rawValue
        var l2 = Look(); l2.skin = 0; l2.hair = HairStyle.ponytail.rawValue; l2.hairColor = 3; l2.body = BodyType.skinny.rawValue; l2.hat = HatStyle.campaign.rawValue; l2.glasses = GlassesStyle.nerd.rawValue; l2.height = 1
        var l3 = Look(); l3.skin = 7; l3.hair = HairStyle.bald.rawValue; l3.facial = FacialHair.beard.rawValue; l3.body = BodyType.chunky.rawValue; l3.hat = HatStyle.cap.rawValue; l3.glasses = GlassesStyle.aviators.rawValue; l3.eyes = EyeStyle.sleepy.rawValue
        add(.officer, l0, name: "ACE", slot: 0, at: V3(-2.4, 0, 0), mod: { s, t in s.speed = 3.4; s.pitch = 0 })
        add(.officer, l1, name: "BIG MIKE", slot: 1, at: V3(-0.8, 0, 0), mod: { s, t in
            let c = fmodf(t, 1.2)
            s.act = c < 0.36 ? (fmodf(t, 2.4) < 1.2 ? .punchL : .punchR) : .brawl
            s.actT = c < 0.36 ? c : c - 0.36
        })
        add(.officer, l2, name: "ROOKIE", slot: 2, at: V3(0.8, 0, 0), mod: { s, t in s.act = .taser; s.actT = fmodf(t, 2.0); s.pitch = 0.05 })
        add(.officer, l3, name: "SARGE", slot: 3, at: V3(2.4, 0, 0), mod: { s, t in s.act = .flex })

        // archetype rows
        let archs: [Archetype] = [.shopper, .teen, .kid, .elder, .mallWalker, .parent, .clerk,
                                  .foodWorker, .thief, .pickpocket, .brawler, .tagger, .smasher, .angryGuest,
                                  .drunk, .mascot, .skater, .influencer, .lotionGuy, .cop, .raccoon]
        for (i, a) in archs.enumerated() {
            let row = i / 7, col = i % 7
            let x = (Float(col) - 3) * 1.7 + (row % 2 == 0 ? 0 : 0.4)
            let z = -5 - Float(row) * 3.4
            let look = Look.npc(seed: UInt32(100 + i * 37), arch: a)
            var fl: CharFlags = []
            if a == .mascot { fl.insert(.costume) }
            if a == .skater { fl.insert(.onBoard) }
            if a == .thief { fl.insert(.loot); fl.insert(.fleeing) }
            if a == .brawler || a == .smasher { fl.insert(.suspect) }
            add(a, look, name: nil, slot: -1, at: V3(x, 0, z), yaw: 0.25 * Float(col % 3) - 0.25, flags: fl, mod: { s, t in
                switch a {
                case .kid: s.act = .cry
                case .elder: s.speed = 1.0
                case .mallWalker: s.speed = 2.4
                case .parent: s.act = .phone
                case .clerk: s.act = .talk
                case .foodWorker: s.act = .scrub
                case .thief: s.speed = 5.0
                case .pickpocket: s.act = .browse
                case .brawler: s.act = .brawl
                case .tagger: s.act = .spray
                case .smasher: s.act = .smash
                case .angryGuest: s.act = .yell
                case .drunk: s.act = .laugh
                case .mascot: s.speed = 2.5
                case .skater: s.speed = 3.0
                case .influencer: s.act = .dance
                case .lotionGuy: s.act = .wave
                case .cop: s.act = .point
                case .raccoon: s.speed = 1.6
                default: break
                }
            })
        }
        // pose row
        let px: Float = -7.5
        func pose(_ i: Int, _ look: Look, _ mod: @escaping (inout CharSnap, Float) -> Void) {
            add(.shopper, look, at: V3(px + Float(i) * 1.5, 0, 4.0), yaw: 0.2, mod: mod)
        }
        var pl = Look.npc(seed: 4242, arch: .shopper)
        pl.top = TopStyle.hoodie.rawValue
        pose(0, pl) { s, t in
            let c = fmodf(t, 5)
            s.pose = c < 0.3 ? .stand : .down
            s.pos = V3(px, c < 0.3 ? 0 : 0.12, 4.0)
        }
        pose(1, pl) { s, t in s.pose = .tased; s.poseT = t }
        pose(2, pl) { s, t in s.pose = .held; s.act = .wiggle; s.pos.y = 0.4; s.poseT = t }
        pose(3, pl) { s, t in s.pose = .cuffed; s.speed = 1.2; s.poseT = t }
        pose(4, pl) { s, t in s.pose = .sit; s.poseT = t }
        pose(5, pl) { s, t in s.pose = .dive; s.pos.y = 0.1; s.poseT = t }
        pose(6, pl) { s, t in s.pose = .stagger; s.act = .spin; let c = fmodf(t, 1.6); s.poseT = c; s.actT = c }
        pose(7, pl) { s, t in s.pose = .pinned; s.poseT = t }
        pose(8, pl) { s, t in s.pose = .pinning; s.poseT = t }
        pose(9, pl) { s, t in s.pose = .swim; s.poseT = t }
        pose(10, pl) { s, t in
            // ballistic ragdoll: launched at t = 0.3, repeats every 4 s
            let c = fmodf(t, 4)
            if c < 0.3 { s.pose = .stand; s.pos = V3(px + 10 * 1.5, 0, 4.0); s.vel = .zero }
            else {
                let u = c - 0.3
                s.pose = .down
                let v0 = V3(1.5, 7.5, -3.5)
                var p = V3(px + 10 * 1.5, 0.9, 4.0) + v0 * u + V3(0, -10 * u * u, 0)
                if p.y < 0.12 { p.y = 0.12 }
                s.pos = p
                s.vel = V3(v0.x, v0.y - 20 * u, v0.z)
            }
        }
        // camera
        let view = DevArgs.value("-hview") ?? "wide"
        switch view {
        case "guards": place(cam, 0, 1.45, 3.3, yaw: 0, pitch: -0.05)
        case "faces": place(cam, -1.6, 1.74, 1.9, yaw: 0, pitch: -0.04)
        case "poses": place(cam, 0, 1.7, 10.5, yaw: 0, pitch: -0.1)
        case "arch": place(cam, 0, 1.7, -0.6, yaw: 0, pitch: -0.04)
        default: place(cam, 0, 6.0, 13.5, yaw: 0, pitch: -0.34)
        }
        if let c = DevArgs.floats("-cam"), c.count >= 5 { place(cam, c[0], c[1], c[2], yaw: c[3], pitch: c[4]) }
        // kick the ballistic ragdoll when it launches
        var lastTime: Double = CACurrentMediaTime()
        let t0 = lastTime
        let driver = SCNAction.repeatForever(SCNAction.customAction(duration: 1) { _, _ in
            let now = CACurrentMediaTime()
            let dt = Float(min(now - lastTime, 0.05))
            lastTime = now
            let t = Float(now - t0)
            for e in entries {
                var s = e.snap
                s.poseT += dt; s.actT += dt
                s.pos = e.root
                s.vel = .zero; s.speed = 0
                s.pose = .stand; s.act = .none
                e.mod(&s, t)
                if s.pose == .down && !e.kicked && s.vel.y > 1 { e.kicked = true; e.node.kick(V3(s.vel.x, 0, s.vel.z) * 0.2) }
                if s.pose != .down { e.kicked = false }
                s.pos.y = s.pose == .down ? s.pos.y : s.pos.y + e.root.y
                e.snap = s
                e.node.apply(s, dt: dt, time: Double(t))
            }
        })
        scene.rootNode.runAction(driver)
        return (scene, cam)
    }

    // MARK: arms

    private static func makeArms() -> (scene: SCNScene, camera: SCNNode)? {
        let (scene, cam) = baseScene()
        // a plain hallway so the arms read against something
        let wall = SCNNode(geometry: SCNBox(width: 30, height: 8, length: 0.2, chamferRadius: 0))
        wall.geometry?.firstMaterial = MatLib.get(.plaster)
        wall.position = SCNVector3(0, 4, -3.2)
        scene.rootNode.addChildNode(wall)
        let sheet = DevArgs.has("-hsheet")
        if sheet { return makeArmSheet(scene, cam) }
        cam.camera?.fieldOfView = 78
        cam.position = SCNVector3(0, Tune.eyeHeight, 0)
        let arms = FirstPersonArms(look: Look(), quality: .high)
        cam.addChildNode(arms)
        let frozen = DevArgs.int("-hpose")
        let states = armStates()
        var lastTime = CACurrentMediaTime()
        let t0 = lastTime
        var lastIdx = -1
        var didHold = false
        var lv = LocalView()
        let driver = SCNAction.repeatForever(SCNAction.customAction(duration: 1) { _, _ in
            let now = CACurrentMediaTime()
            let dt = Float(min(now - lastTime, 0.05))
            lastTime = now
            let t = now - t0
            let idx = frozen ?? (Int(t / 1.7) % states.count)
            if idx != lastIdx {
                lastIdx = idx
                lv = LocalView()
                states[idx].setup(&lv)
                if let c = states[idx].cue { arms.cue(c) }
                if let c2 = states[idx].cueLater { DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { arms.cue(c2) } }
            }
            if let c = states[idx].repeatCue, frozen == nil, fmodf(Float(t), 1.7) > 0.9, fmodf(Float(t) - dt, 1.7) <= 0.9 { arms.cue(c) }
            if let hold = DevArgs.float("-hhold"), frozen != nil {
                if !didHold {
                    didHold = true
                    for k in 0..<max(1, Int(hold * 60)) { arms.update(local: lv, dt: 1.0 / 60.0, time: Double(k) / 60.0 + 1) }
                }
                return
            }
            arms.update(local: lv, dt: dt, time: t)
        })
        scene.rootNode.runAction(driver)
        return (scene, cam)
    }

    private struct ArmState {
        var name: String
        var setup: (inout LocalView) -> Void
        var cue: ActionKind? = nil
        var cueLater: ActionKind? = nil
        var repeatCue: ActionKind? = nil
    }

    private static func armStates() -> [ArmState] {
        [
            ArmState(name: "idle", setup: { _ in }),
            ArmState(name: "walk", setup: { $0.speed = 3.4 }),
            ArmState(name: "run", setup: { $0.speed = 6.2 }),
            ArmState(name: "punch", setup: { _ in }, cue: .punch, cueLater: .punch),
            ArmState(name: "slap", setup: { _ in }, cue: .slap),
            ArmState(name: "grab", setup: { _ in }, cue: .grab),
            ArmState(name: "hold", setup: { $0.holding = 5 }),
            ArmState(name: "throw", setup: { $0.holding = 5 }, cue: .grab),
            ArmState(name: "aim", setup: { $0.act = .taser }),
            ArmState(name: "fire", setup: { $0.act = .taser }, cue: .taser),
            ArmState(name: "tackle", setup: { _ in }, cue: .tackle),
            ArmState(name: "cuff", setup: { $0.act = .cuff }),
            ArmState(name: "fix", setup: { $0.act = .fix }),
            ArmState(name: "scrub", setup: { $0.act = .scrub }),
            ArmState(name: "mop", setup: { $0.act = .mop }),
            ArmState(name: "drive", setup: { $0.veh = 1; $0.speed = 6 }),
            ArmState(name: "held", setup: { $0.pose = .held }),
        ]
    }

    private static func makeArmSheet(_ scene: SCNScene, _ cam: SCNNode) -> (scene: SCNScene, camera: SCNNode)? {
        cam.camera?.fieldOfView = 55
        place(cam, 0, 1.5, 7.2, yaw: 0, pitch: 0)
        scene.background.contents = UIColor(red: 0.62, green: 0.66, blue: 0.72, alpha: 1)
        let cells: [(String, (inout LocalView) -> Void, ActionKind?, Int)] = [
            ("idle", { _ in }, nil, 90),
            ("punch", { _ in }, .punch, 8),
            ("slap", { _ in }, .slap, 15),
            ("hold", { $0.holding = 5 }, nil, 90),
            ("aim", { $0.act = .taser }, nil, 90),
            ("fire", { $0.act = .taser }, .taser, 3),
            ("mop", { $0.act = .mop }, nil, 90),
            ("cuff", { $0.act = .cuff }, nil, 90),
        ]
        for (i, c) in cells.enumerated() {
            let arms = FirstPersonArms(look: Look.npc(seed: UInt32(i * 5 + 3), arch: .officer), quality: .high)
            var lv = LocalView()
            c.1(&lv)
            if let k = c.2 { arms.cue(k) }
            for _ in 0..<c.3 { arms.update(local: lv, dt: 1.0 / 60.0, time: Double(i) + 1) }
            let holder = SCNNode()
            holder.addChildNode(arms)
            holder.simdScale = V3(5, 5, 5)
            let col = i % 4, row = i / 4
            holder.position = SCNVector3(Float(col) * 3.4 - 5.1, row == 0 ? 3.4 : 1.4, 0)
            scene.rootNode.addChildNode(holder)
            let label = SCNText(string: c.0, extrusionDepth: 0)
            label.font = UIFont.boldSystemFont(ofSize: 4)
            label.firstMaterial = MatLib.color(0x101010)
            let ln = SCNNode(geometry: label)
            ln.simdScale = V3(0.08, 0.08, 0.08)
            ln.position = SCNVector3(Float(col) * 3.4 - 5.4, row == 0 ? 2.0 : 0.0, 0)
            scene.rootNode.addChildNode(ln)
        }
        return (scene, cam)
    }
}
