import SceneKit
import UIKit
import simd

// Harness scenes for the skinned characters + mocap clips (they need the model and clip files):
//   -harness chars [-hview wide|guards|faces|npcs|variants] [-hspeed m/s] [-hact act]   every model + look variants
//   -harness clips [-hpage N] [-clip id[,id...]] [-hmodel chr_nacho] [-hu 0...1]          every clip on a model (6 x 4 grid
//        per page, pair clips with their partner aligned), -hu freezes every clip at that fraction of its length
//   -harness proceduralchars                                       the procedural lineup

extension CharacterNode {
    /// Harness only: build this model instead of the archetype's (nil = normal choice).
    static var forceModel: String? = nil
}

extension CharHarness {
    private final class MeshEntry {
        let node: CharacterNode
        var snap: CharSnap
        let root: V3
        init(node: CharacterNode, snap: CharSnap, root: V3) { self.node = node; self.snap = snap; self.root = root }
    }

    /// Every shipped model (15) + the food crew look (a reused NPC model with visor + apron) = 18 in the lineup.
    static let modelLineup: [(String, Archetype)] = [
        ("chr_terry", .officer), ("chr_luke", .officer), ("chr_deb", .officer), ("chr_nacho", .officer),
        ("mon_parking", .monster), ("npc_guest", .angryGuest), ("npc_shoplifter", .thief), ("npc_student", .foodWorker),
        ("npc_womanA", .foodWorker), ("npc_manA", .foodWorker), ("npc_womanA", .shopper), ("npc_womanB", .shopper),
        ("npc_manA", .shopper), ("npc_flannel", .brawler), ("npc_student", .teen), ("npc_teen", .teen),
        ("npc_oldman", .elder), ("npc_worker", .clerk)]

    static func makeMeshChars() -> (scene: SCNScene, camera: SCNNode)? {
        let (scene, cam) = meshBaseScene()
        CharRagdoll.floorOverride = 0
        var entries: [MeshEntry] = []
        var nextId: CharID = 1
        let speed = DevArgs.float("-hspeed") ?? 0
        let act = DevArgs.value("-hact").flatMap { name in (0...200).compactMap { Act(rawValue: UInt8($0)) }.first { "\($0)" == name } }
        func add(_ model: String?, _ arch: Archetype, slot: Int8, at p: V3, yaw: Float = 0) {
            var s = CharSnap()
            s.id = nextId; nextId += 1
            s.arch = arch; s.slot = slot; s.seed = UInt32(nextId) &* 7919
            s.pos = p; s.yaw = yaw + Float.pi
            CharacterNode.forceModel = model
            let n = CharacterNode(snap: s, look: Look.npc(seed: s.seed, arch: arch), name: nil, slotColor: nil, quality: .high,
                                  character: slot >= 0 ? GuardCharacter(rawValue: UInt8(slot)) : nil)
            CharacterNode.forceModel = nil
            scene.rootNode.addChildNode(n)
            entries.append(MeshEntry(node: n, snap: s, root: p))
        }
        // row 1 (front): guards, monster, angry guest, shoplifter, food workers; row 2: the other NPCs; row 3: variants
        for (i, m) in modelLineup.enumerated() {
            let row = i < 9 ? 0 : 1
            let col = i % 9
            let x = (Float(col) - 4) * 1.25
            let z: Float = row == 0 ? 0 : -2.6
            var slot: Int8 = -1
            if m.1 == .officer { slot = Int8(i) }
            add(m.0, m.1, slot: slot, at: V3(x, 0, z))
        }
        let variants: [Archetype] = [.santa, .mannequin, .figure, .kid, .cop, .mascot, .lotionGuy, .raccoon]
        for (i, a) in variants.enumerated() {
            add(nil, a, slot: -1, at: V3((Float(i) - 3.5) * 1.3, 0, -5.2))
        }
        let view = DevArgs.value("-hview") ?? "wide"
        switch view {
        case "guards": placeCam(cam, -3.75, 1.25, 3.6, yaw: 0, pitch: -0.08)
        case "faces": placeCam(cam, -3.75, 1.6, 1.25, yaw: 0, pitch: -0.05)
        case "front": placeCam(cam, 0, 1.6, 6.5, yaw: 0, pitch: -0.12)
        case "npcs": placeCam(cam, 0, 1.4, 4.0, yaw: 0, pitch: -0.1)
        case "variants": placeCam(cam, 0, 1.5, -1.0, yaw: 0, pitch: -0.1)
        default: placeCam(cam, 0, 4.2, 9.5, yaw: 0, pitch: -0.3)
        }
        if let c = DevArgs.floats("-cam"), c.count >= 5 { placeCam(cam, c[0], c[1], c[2], yaw: c[3], pitch: c[4]) }
        // -hview tour: a new close-up every 3 s from 9 s on (SHOTS=5 GAP=3 WAIT=10 screenshots)
        let tour: [[Float]] = [[-3.75, 1.3, 3.2, 0, -0.08], [1.9, 1.35, 3.4, 0, -0.06], [6.3, 1.35, 3.4, 0, -0.06],
                               [0.6, 1.3, 1.2, 0, -0.08], [0, 1.4, -1.6, 0, -0.1], [-3.75, 1.62, 1.0, 0, -0.04]]
        let touring = view == "tour"
        var lastTime = CACurrentMediaTime()
        let t0 = lastTime
        let driver = SCNAction.repeatForever(SCNAction.customAction(duration: 1) { _, _ in
            let now = CACurrentMediaTime()
            let dt = Float(min(now - lastTime, 0.05))
            lastTime = now
            let t = Float(now - t0)
            if touring {
                let c = tour[max(0, min(tour.count - 1, Int((t - 8.5) / 3)))]
                placeCam(cam, c[0], c[1], c[2], yaw: c[3], pitch: c[4])
            }
            for e in entries {
                var s = e.snap
                s.poseT += dt; s.actT += dt
                s.pos = e.root
                s.speed = speed
                s.vel = speed > 0 ? V3(-sin(s.yaw), 0, -cos(s.yaw)) * speed : .zero
                if let a = act { s.act = a }
                e.snap = s
                e.node.apply(s, dt: dt, time: Double(t))
            }
        })
        scene.rootNode.runAction(driver)
        return (scene, cam)
    }

    // MARK: clips

    private final class ClipCell {
        let ms: CharMeshState
        let node: SCNNode
        let clip: String
        var partner: (ms: CharMeshState, node: SCNNode, clip: String)?
        init(ms: CharMeshState, node: SCNNode, clip: String) { self.ms = ms; self.node = node; self.clip = clip }
    }

    static func makeClips() -> (scene: SCNScene, camera: SCNNode)? {
        let (scene, cam) = meshBaseScene()
        let modelName = DevArgs.value("-hmodel") ?? "chr_nacho"
        guard let model = CharModel.named(modelName) else { return (scene, cam) }
        let partnerModel = CharModel.named("npc_flannel") ?? model
        var ids = CharClipLib.allIds()
        if let only = DevArgs.value("-clip") { ids = only.split(separator: ",").map(String.init) }
        let per = 24
        let page = DevArgs.int("-hpage") ?? 0
        let slice = Array(ids.dropFirst(page * per).prefix(per))
        let cols = 6
        var cells: [ClipCell] = []
        let sx: Float = 2.6, sz: Float = 3.4
        for (i, id) in slice.enumerated() {
            let r = i / cols, c = i % cols
            let x = (Float(c) - Float(cols - 1) / 2) * sx
            let z = -Float(r) * sz
            let ms = CharMeshState(model: model, variant: .normal, scale: 1, seed: i)
            let n = SCNNode()
            n.addChildNode(ms.rig.root)
            ms.rig.setLOD(slice.count > 6 ? 1 : 0)
            n.simdPosition = V3(x, 0, z)
            n.eulerAngles.y = -0.35
            scene.rootNode.addChildNode(n)
            let cell = ClipCell(ms: ms, node: n, clip: id)
            if let cl = CharClipLib.clip(id), let pair = cl.pair, CharClipLib.clip(pair.partner) != nil {
                let pms = CharMeshState(model: partnerModel, variant: .normal, scale: 1, seed: i + 100)
                let pn = SCNNode()
                pn.addChildNode(pms.rig.root)
                pms.rig.setLOD(1)
                scene.rootNode.addChildNode(pn)
                cell.partner = (pms, pn, pair.partner)
            }
            cells.append(cell)
            // label on the floor in front of the cell
            let txt = SCNText(string: id, extrusionDepth: 0)
            txt.font = UIFont.boldSystemFont(ofSize: 3)
            txt.flatness = 0.2
            txt.firstMaterial = MatLib.color(0xFFFFFF)
            txt.firstMaterial?.lightingModel = .constant
            let ln = SCNNode(geometry: txt)
            let (mn, mx) = ln.boundingBox
            let w = Float(mx.x - mn.x) * 0.06
            ln.simdScale = V3(0.06, 0.06, 0.06)
            ln.eulerAngles.x = -.pi / 2
            ln.simdPosition = V3(x - w / 2, 0.01, z + 0.9)
            scene.rootNode.addChildNode(ln)
        }
        let rows = max(1, (slice.count + cols - 1) / cols)
        if slice.count == 1 { placeCam(cam, 0, 1.3, 4.2, yaw: 0, pitch: -0.08) }
        else { placeCam(cam, 0, 5.5 + Float(rows) * 1.2, 6.0, yaw: 0, pitch: -0.62) }
        if let c = DevArgs.floats("-cam"), c.count >= 5 { placeCam(cam, c[0], c[1], c[2], yaw: c[3], pitch: c[4]) }
        let freeze = DevArgs.float("-hu")
        var lastTime = CACurrentMediaTime()
        let t0 = lastTime
        let driver = SCNAction.repeatForever(SCNAction.customAction(duration: 1) { _, _ in
            let now = CACurrentMediaTime()
            let dt = Float(min(now - lastTime, 0.05))
            lastTime = now
            let t = Float(now - t0)
            for cell in cells {
                guard let cl = CharClipLib.clip(cell.clip) else { continue }
                // one-shots loop with a short hold at the end; -hu freezes every clip at that fraction
                let len = cl.playLength
                var ct = cl.loop ? t : fmodf(t, len + 0.6)
                if let u = freeze { ct = u * len }
                let ch = ClipChoice(base: cell.clip, loop: false, clock: .pose, fade: 0)
                cell.ms.anim.update(ch, speed: 0, vel: .zero, yaw: 0, poseT: cl.loop ? fmodf(ct, len) : min(ct, len), actT: 0, dt: dt)
                cell.ms.rig.write(cell.ms.anim.out, fingers: true)
                if let p = cell.partner, let pc = CharClipLib.clip(p.clip), let pair = cl.pair {
                    let pt = min(cell.ms.anim.baseClipTime, pc.playLength)
                    let pch = ClipChoice(base: p.clip, loop: false, clock: .pose, fade: 0)
                    p.ms.anim.update(pch, speed: 0, vel: .zero, yaw: 0, poseT: pt, actT: 0, dt: dt)
                    p.ms.rig.write(p.ms.anim.out, fingers: false)
                    // partner origin = pair offset in the top's model space (+ clip centres, + root tracks)
                    let tYaw = cell.node.eulerAngles.y
                    let rq = simd_quatf(angle: tYaw, axis: V3(0, 1, 0))
                    let pq = simd_quatf(angle: pair.yaw, axis: V3(0, 1, 0))
                    var off = pair.offset - cl.center * model.hipHeight + pq.act(pc.center * partnerModel.hipHeight)
                    if pair.applyRoot {
                        let rt = cl.rootAt(cell.ms.anim.baseClipTime), rb = pc.rootAt(pt)
                        off += pq.act(V3(rb.x, 0, rb.z) * partnerModel.hipHeight) - V3(rt.x, 0, rt.z) * model.hipHeight
                    }
                    p.node.simdPosition = cell.node.simdPosition + rq.act(off)
                    p.node.eulerAngles.y = tYaw + pair.yaw
                }
            }
        })
        scene.rootNode.runAction(driver)
        return (scene, cam)
    }

    // MARK: scene

    /// A mall-ish lit stage: warm key light, cool fill, IBL gradient, glossy tile floor (characters judged in a light
    /// close to the game's).
    static func meshBaseScene() -> (SCNScene, SCNNode) {
        let scene = SCNScene()
        scene.background.contents = UIColor(red: 0.30, green: 0.33, blue: 0.38, alpha: 1)
        let f = UIGraphicsImageRendererFormat(); f.scale = 1
        let env = UIGraphicsImageRenderer(size: CGSize(width: 256, height: 128), format: f).image { ctx in
            let cs = CGColorSpaceCreateDeviceRGB()
            let cols = [UIColor(white: 1.0, alpha: 1).cgColor, UIColor(red: 0.85, green: 0.82, blue: 0.78, alpha: 1).cgColor,
                        UIColor(white: 0.3, alpha: 1).cgColor] as CFArray
            if let g = CGGradient(colorsSpace: cs, colors: cols, locations: [0, 0.5, 1]) {
                ctx.cgContext.drawLinearGradient(g, start: .zero, end: CGPoint(x: 0, y: 128), options: [])
            }
        }
        scene.lightingEnvironment.contents = env
        scene.lightingEnvironment.intensity = 1.0
        let key = SCNNode()
        key.light = SCNLight()
        key.light?.type = .directional
        key.light?.intensity = 900
        key.light?.color = UIColor(red: 1.0, green: 0.95, blue: 0.88, alpha: 1)
        key.light?.castsShadow = true
        key.light?.shadowMode = .deferred
        key.light?.shadowRadius = 3
        key.light?.shadowSampleCount = 4
        key.light?.orthographicScale = 14
        key.eulerAngles = SCNVector3(-0.85, 0.45, 0)
        scene.rootNode.addChildNode(key)
        let fill = SCNNode()
        fill.light = SCNLight()
        fill.light?.type = .ambient
        fill.light?.intensity = 220
        fill.light?.color = UIColor(red: 0.8, green: 0.86, blue: 1.0, alpha: 1)
        scene.rootNode.addChildNode(fill)
        let floor = SCNFloor()
        floor.reflectivity = 0.08
        floor.firstMaterial = MatLib.color(0x8A8782, rough: 0.55)
        scene.rootNode.addChildNode(SCNNode(geometry: floor))
        if DevArgs.has("-c2") {
            // normal-map orientation check: only one light, straight down; no IBL, no fill
            scene.lightingEnvironment.intensity = 0
            key.eulerAngles = SCNVector3(-Float.pi / 2, 0, 0)
            key.light?.castsShadow = false
            key.light?.intensity = 1400
            fill.light?.intensity = 0
        }
        let cam = SCNNode()
        let c = SCNCamera()
        c.fieldOfView = 60
        c.zNear = 0.05
        c.zFar = 300
        c.wantsHDR = true
        c.exposureOffset = -0.3
        cam.camera = c
        scene.rootNode.addChildNode(cam)
        return (scene, cam)
    }

    static func placeCam(_ cam: SCNNode, _ x: Float, _ y: Float, _ z: Float, yaw: Float, pitch: Float) {
        cam.simdPosition = V3(x, y, z)
        cam.eulerAngles = SCNVector3(pitch, yaw, 0)
    }
}

// MARK: first person

/// `-harness fp [-hpose N] [-hchar 0...3]` (0 TINY TERRY, 1 LUKE WARM, 2 DEPUTY DEB, 3 SGT. NACHO): my own skinned guard seen from the head-bone camera (the real
/// SceneCameraRig path) cycling idle / jab-cross-hook / block / taser / pistol / walk / look down every 2.5 s, with a
/// sparring partner in front. -hpose freezes one state.
extension CharHarness {
    static func makeFirstPerson() -> (scene: SCNScene, camera: SCNNode)? {
        let (scene, cam) = meshBaseScene()
        CharRagdoll.floorOverride = 0
        cam.camera?.fieldOfView = 78
        let wall = SCNNode(geometry: SCNBox(width: 30, height: 8, length: 0.2, chamferRadius: 0))
        wall.geometry?.firstMaterial = MatLib.get(.plaster)
        wall.position = SCNVector3(0, 4, -6)
        scene.rootNode.addChildNode(wall)
        let ch = GuardCharacter(rawValue: UInt8(max(0, min(3, DevArgs.int("-hchar") ?? 0)))) ?? .terry
        var me = CharSnap()
        me.id = 1; me.arch = .officer; me.slot = 0; me.seed = 11
        let node = CharacterNode(snap: me, look: Look(), name: nil, slotColor: nil, quality: .high, character: ch)
        scene.rootNode.addChildNode(node)
        var foe = CharSnap()
        foe.id = 2; foe.arch = .brawler; foe.seed = 99; foe.pos = V3(0.1, 0, -1.6); foe.flags = [.suspect]
        let foeNode = CharacterNode(snap: foe, look: Look.npc(seed: 99, arch: .brawler), name: nil, slotColor: nil, quality: .high)
        scene.rootNode.addChildNode(foeNode)
        node.setFirstPersonHidden(true)
        var rig = SceneCameraRig()
        var lv = LocalView()
        lv.charId = 1
        lv.firstPerson = true
        let frozen = DevArgs.int("-hpose")
        var lastTime = CACurrentMediaTime()
        let t0 = lastTime
        var lastState = -1
        var seq: UInt32 = 0
        var cues = 0
        let world = WorldSnapshot()
        let driver = SCNAction.repeatForever(SCNAction.customAction(duration: 1) { _, _ in
            let now = CACurrentMediaTime()
            let dt = Float(min(now - lastTime, 0.05))
            lastTime = now
            let t = Float(now - t0)
            let st = frozen ?? (Int(t / 2.5) % 7)
            let local = fmodf(t, 2.5)
            if st != lastState { lastState = st; cues = 0; me.act = .none; me.actT = 0 }
            me.weapon = st == 3 ? .taser : (st == 4 ? .pistol : .hands)
            me.speed = st == 5 ? 1.5 : 0
            lv.pitch = st == 6 ? -0.9 : (st == 3 || st == 4 ? -0.05 : -0.12)
            lv.speed = me.speed
            lv.weapon = me.weapon
            me.pitch = lv.pitch
            me.act = st == 2 ? .block : me.act
            if st == 1 {
                // jab -> cross -> hook, 0.6 s apart
                let want = min(3, Int(local / 0.6) + 1)
                if cues < want {
                    cues += 1
                    let m: MoveKind = cues == 1 ? .jab : (cues == 2 ? .cross : .hook)
                    seq &+= 1
                    lv.armsCueSeq = seq
                    lv.armsCue = .move
                    lv.moveCue = m
                    me.act = Moves.info(m).act
                    me.actT = 0
                }
                me.actT += dt
                if me.actT > 0.5 { me.act = .none }
            }
            me.vel = V3(0, 0, -me.speed)
            node.apply(me, dt: dt, time: Double(t))
            foe.act = .brawl
            foe.actT += dt
            foeNode.apply(foe, dt: dt, time: Double(t))
            rig.update(local: lv, snap: world, mall: Mall.shared, dt: dt, time: t, target: node)
            cam.simdPosition = rig.position
            cam.simdOrientation = rig.orientation
            cam.camera?.fieldOfView = CGFloat(rig.fov)          // the game's FOV (66)
            node.fpArmView(camPos: rig.position, camQ: rig.orientation, local: lv)
        })
        scene.rootNode.runAction(driver)
        return (scene, cam)
    }
}
