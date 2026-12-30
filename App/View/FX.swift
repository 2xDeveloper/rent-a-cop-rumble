import SceneKit
import UIKit
import simd

// One-shot and short-lived effects driven by GameEvents: taser wires + sparks, comic hit bursts, dust puffs and
// thud rings, glass shards, fountain splashes, spray paint mist, dazed stars, floating 3D popups ("+100 ARREST"),
// sparks at broken panels, and (via FXGuide) the objective beacon + the GPS guide chevrons on the floor.
// X2 taser = one thin wire per probe from the gun hand to where it landed (flies at Tune.probeSpeed,
// stays attached while WorldSnapshot.gear says the shooter is wired to that person, crackles while he's shocked;
// AFID confetti + spent cartridges), drive-stun arcs, pistol muzzle flash + tracer + brass casings + impacts, strike
// impacts by StrikeResult (hit / block sparks / parry flash / knockout), takedown + ground & pound + faceplant dust.
// Everything is pooled and capped: no per-frame allocation.

struct FXParticle {
    var pos = V3.zero
    var vel = V3.zero
    var life: Float = 0           // remaining seconds; <= 0 = inactive
    var maxLife: Float = 1
    var size0: Float = 0.1
    var size1: Float = 0.1
    var gravity: Float = 0
    var drag: Float = 0
    var rot: Float = 0
    var spin: Float = 0
    var floorY: Float = -1000
    var alpha: Float = 1
}

/// A ring buffer of billboard (or flat) sprite nodes sharing one texture.
final class FXPool {
    let nodes: [SCNNode]
    private var p: [FXParticle]
    private var next = 0
    private var live = 0
    private let billboard: Bool
    private let flatQ = simd_quatf(angle: -.pi / 2, axis: V3(1, 0, 0))

    init(cap: Int, texture: UIImage, additive: Bool, billboard: Bool = true, parent: SCNNode, order: Int = 50) {
        self.billboard = billboard
        var arr: [SCNNode] = []
        arr.reserveCapacity(cap)
        for _ in 0..<cap {
            let g = SCNPlane(width: 1, height: 1)
            let m = SCNMaterial()
            m.lightingModel = .constant
            m.diffuse.contents = texture
            m.blendMode = additive ? .add : .alpha
            m.writesToDepthBuffer = false
            m.isDoubleSided = true
            g.firstMaterial = m
            let n = SCNNode(geometry: g)
            n.isHidden = true
            n.castsShadow = false
            n.renderingOrder = order
            parent.addChildNode(n)
            arr.append(n)
        }
        nodes = arr
        p = Array(repeating: FXParticle(), count: cap)
    }

    func spawn(_ pos: V3, vel: V3 = .zero, life: Float, size0: Float, size1: Float, color: UIColor = .white,
               gravity: Float = 0, drag: Float = 0, rot: Float = 0, spin: Float = 0, floorY: Float = -1000, alpha: Float = 1) {
        let i = next
        next = (next + 1) % p.count
        if p[i].life <= 0 { live += 1 }
        p[i] = FXParticle(pos: pos, vel: vel, life: life, maxLife: life, size0: size0, size1: size1, gravity: gravity,
                          drag: drag, rot: rot, spin: spin, floorY: floorY, alpha: alpha)
        let n = nodes[i]
        n.isHidden = false
        n.geometry?.firstMaterial?.multiply.contents = color
        n.simdPosition = pos
        n.simdScale = V3(size0, size0, size0)
        n.opacity = CGFloat(alpha)
        if !billboard { n.simdOrientation = flatQ * simd_quatf(angle: rot, axis: V3(0, 0, 1)) }
    }

    func update(dt: Float, camQ: simd_quatf) {
        if live == 0 { return }
        for i in 0..<p.count where p[i].life > 0 {
            var q = p[i]
            q.life -= dt
            let n = nodes[i]
            if q.life <= 0 {
                n.isHidden = true
                q.life = 0
                p[i] = q
                live -= 1
                continue
            }
            q.vel.y -= q.gravity * dt
            if q.drag > 0 { q.vel *= max(0, 1 - q.drag * dt) }
            q.pos += q.vel * dt
            if q.pos.y < q.floorY {
                q.pos.y = q.floorY
                if q.vel.y < 0 { q.vel = V3(q.vel.x * 0.7, -q.vel.y * 0.3, q.vel.z * 0.7) }
            }
            q.rot += q.spin * dt
            let t = 1 - q.life / q.maxLife
            let s = lerpf(q.size0, q.size1, t)
            let a = q.alpha * min(1, q.life / (q.maxLife * 0.5))
            n.simdPosition = q.pos
            n.simdScale = V3(s, s, s)
            n.opacity = CGFloat(a)
            if billboard { n.simdOrientation = camQ * simd_quatf(angle: q.rot, axis: V3(0, 0, 1)) }
            p[i] = q
        }
    }
}

/// One taser probe wire (two per shot).
private struct FXWire {
    var active = false
    var age: Float = 0              // seconds since the shot
    var flight: Float = 0.1         // probe flight time (dist / Tune.probeSpeed)
    var left: Float = 1.4           // seconds left once nothing holds it (attached wires refill this)
    var shooter: CharID = 0
    var victim: CharID = 0          // the probe is stuck in this character (0 = missed)
    var from = V3.zero              // muzzle at fire time
    var end = V3.zero               // world end point (misses; hits use local)
    var local = V3.zero             // end relative to the victim's pelvis
    var floorY: Float = 0           // a missed probe drops to this
    var dir = V3(0, 0, -1)
    var probe = 0
    var hold = false                // sync(): the shooter's gear says the wires are still in the victim
    var shock = false               // sync(): the victim is being shocked (crackle)
    var seed: UInt32 = 0
    var jitterT: Float = 0
    var sparkT: Float = 0
}

/// A pistol tracer (one thin bright segment, very short life).
private struct FXTracer {
    var t: Float = 0
    var life: Float = 0
    var a = V3.zero
    var b = V3.zero
}

private struct FXPopup {
    var active = false
    var t: Float = 0
    var life: Float = 1.8
    var base = V3.zero
    var size: Float = 0.34
}

final class FXSystem {
    let node = SCNNode()
    private let quality: GraphicsQuality
    private let guide = FXGuide()
    /// World pelvis of a character (set by the renderer; used so wires follow bodies).
    var pelvisOf: ((CharID) -> V3?)?

    private let sparks: FXPool
    private let puffs: FXPool
    private let bursts: FXPool
    private let rings: FXPool
    private let shards: FXPool

    private static let cSpark = uiColor(0xFFD866)
    private static let cHot = uiColor(0xFF9A3A)
    private static let cBlue = uiColor(0x9FD8FF)
    private static let cTaser = uiColor(0xBFE6FF)
    private static let cDust = uiColor(0xCFC6B8)
    private static let cWater = uiColor(0x8FD0FF)
    private static let cSmoke = uiColor(0x55524E)
    private static let cGold = uiColor(0xFFD23D)
    private static let mistCols: [UIColor] = [0xFF2D8A, 0x2DE1FF, 0xB6FF2D, 0xFFB62D, 0xA855FF].map { uiColor($0) }

    // wires (one per probe: 4 shooters x 2 probes)
    private var wires: [FXWire] = Array(repeating: FXWire(), count: 8)
    private var wireNodes: [[SCNNode]] = []
    private var wireFlash: [SCNNode] = []
    private static let wireSegs = 6
    // pistol tracers
    private var tracers: [FXTracer] = Array(repeating: FXTracer(), count: 4)
    private var tracerNodes: [SCNNode] = []
    private var tracerNext = 0
    private var snapChars: [CharSnap] = []          // last snapshot's characters (wire end points + shooters' hands)
    private var gear: [GuardGear] = Array(repeating: GuardGear(), count: maxPlayers)
    /// World position of a character's gun hand (the renderer may set it once bones exist; nil = estimated).
    var handOf: ((CharID) -> V3?)?
    private static let cBrass = uiColor(0xD9A441)
    private static let cMuzzle = uiColor(0xFFC266)
    private static let cWire = uiColor(0xC9B48A)
    private static let confetti: [UIColor] = [0xFF4FA3, 0x3DD8FF, 0xFFE14F, 0x7DFF4F, 0xFFFFFF].map { uiColor($0) }

    // popups
    private var popups: [FXPopup] = Array(repeating: FXPopup(), count: 10)
    private var popNodes: [SCNNode] = []
    private var popNext = 0

    // dazed stars
    private var dazeNodes: [CharID: SCNNode] = [:]
    private var dazeFree: [SCNNode] = []
    private var dazeSeen: [CharID] = []
    private var dazeStamp: [CharID: UInt32] = [:]
    private var dazeTick: UInt32 = 0

    // broken-panel sparks
    private var panelT: [IncID: Float] = [:]

    private var listener = V3.zero
    private var camQ = simd_quatf(angle: 0, axis: V3(0, 1, 0))
    private var camPos = V3.zero
    private var localCharId: CharID = 0
    private var localFP = true

    init(quality: GraphicsQuality) {
        self.quality = quality
        node.name = "fx"
        let low = quality == .low
        sparks = FXPool(cap: low ? 70 : 130, texture: SceneTex.glow, additive: true, parent: node, order: 60)
        puffs = FXPool(cap: low ? 36 : 70, texture: SceneTex.puff, additive: false, parent: node, order: 55)
        bursts = FXPool(cap: 10, texture: SceneTex.burst, additive: false, parent: node, order: 70)
        rings = FXPool(cap: 10, texture: SceneTex.ring, additive: true, billboard: false, parent: node, order: 52)
        shards = FXPool(cap: low ? 30 : 56, texture: SceneTex.shard, additive: false, parent: node, order: 58)
        node.addChildNode(guide.node)
        // wire segments share one box + one material (thin copper-ish wire that still reads at 10 m)
        let box = SCNBox(width: 1, height: 1, length: 1, chamferRadius: 0)
        let wm = SCNMaterial()
        wm.lightingModel = .constant
        wm.diffuse.contents = FXSystem.cWire
        wm.emission.contents = uiColor(0x6E6450)
        box.firstMaterial = wm
        // tracers: bright additive boxes
        let tbox = SCNBox(width: 1, height: 1, length: 1, chamferRadius: 0)
        let tm = SCNMaterial()
        tm.lightingModel = .constant
        tm.diffuse.contents = uiColor(0xFFE7A8)
        tm.blendMode = .add
        tm.writesToDepthBuffer = false
        tbox.firstMaterial = tm
        for _ in 0..<tracers.count {
            let n = SCNNode(geometry: tbox)
            n.isHidden = true
            n.castsShadow = false
            n.renderingOrder = 75
            node.addChildNode(n)
            tracerNodes.append(n)
        }
        let flashMat = SCNMaterial()
        flashMat.lightingModel = .constant
        flashMat.diffuse.contents = SceneTex.glow
        flashMat.multiply.contents = uiColor(0x9FD8FF)
        flashMat.blendMode = .add
        flashMat.writesToDepthBuffer = false
        flashMat.isDoubleSided = true
        for _ in 0..<wires.count {
            var segs: [SCNNode] = []
            for _ in 0..<FXSystem.wireSegs {
                let n = SCNNode(geometry: box)
                n.isHidden = true
                n.castsShadow = false
                node.addChildNode(n)
                segs.append(n)
            }
            wireNodes.append(segs)
            let f = SCNNode(geometry: SCNPlane(width: 1, height: 1))
            f.geometry?.firstMaterial = flashMat
            f.isHidden = true
            f.castsShadow = false
            f.renderingOrder = 80
            node.addChildNode(f)
            wireFlash.append(f)
        }
        // popups
        for _ in 0..<popups.count {
            let g = SCNPlane(width: 1, height: 0.3)
            let m = SCNMaterial()
            m.lightingModel = .constant
            m.blendMode = .alpha
            m.writesToDepthBuffer = false
            m.readsFromDepthBuffer = false
            m.isDoubleSided = true
            g.firstMaterial = m
            let n = SCNNode(geometry: g)
            n.isHidden = true
            n.castsShadow = false
            n.renderingOrder = 200
            node.addChildNode(n)
            popNodes.append(n)
        }
    }

    private func floorBelow(_ y: Float) -> Float { Mall.floorY[Mall.levelOf(y: y + 0.4)] }
    private func rnd(_ a: Float, _ b: Float) -> Float { Float.random(in: a...b) }
    private func randDir() -> V3 {
        let a = rnd(0, 6.2832), y = rnd(-0.3, 1)
        let r = sqrt(max(0, 1 - y * y))
        return V3(cos(a) * r, y, sin(a) * r)
    }
    private func near(_ p: V3, _ r: Float = 55) -> Bool { simd_length(p - listener) < r }

    // MARK: events

    func handle(_ e: GameEvent, snap: WorldSnapshot, mall: Mall) {
        func at(_ cid: CharID, _ h: Float) -> V3? { snap.char(cid).map { $0.pos + V3(0, h, 0) } }
        switch e.kind {
        case .punch:
            if e.b != 0, let p = e.pos != .zero ? e.pos : at(e.b, 1.4), near(p) { hitBurst(p, big: false) }
        case .slap:
            if e.b != 0, let p = e.pos != .zero ? e.pos : at(e.b, 1.5), near(p) { hitBurst(p, big: true) }
        case .tackleHit:
            if let p = e.pos != .zero ? e.pos : at(e.b, 1.0), near(p) { hitBurst(p, big: true); dust(V3(p.x, floorBelow(p.y), p.z), 0.45) }
        case .runOver:
            if let p = at(e.a, 0.9), near(p) { hitBurst(p, big: true); dust(V3(p.x, floorBelow(p.y), p.z), 0.5) }
        case .taserFire:
            // single event for both probes (effects demo): two probes side by side
            var e0 = e, e1 = e
            let r = simd_normalize(simd_cross(e.vec - e.pos + V3(0.0001, 0, 0), V3(0, 1, 0)) + V3(0.0001, 0, 0))
            e0.vec = e.vec + V3(0, 0.12, 0) + r * 0.05
            e0.value = 0
            e1.vec = e.vec - V3(0, 0.18, 0) - r * 0.05
            e1.value = 1
            addWire(e0, snap: snap)
            addWire(e1, snap: snap)
        case .taserProbe:
            addWire(e, snap: snap)
            if e.value == 0, near(e.pos) { afid(e.pos) }
        case .tased:
            if let p = at(e.a, 1.0), near(p) { tasedFlash(p) }
        case .taserCycle:
            if let p = at(e.b, 1.0), near(p) { tasedFlash(p) }
        case .driveStun:
            let p = e.pos != .zero ? e.pos : (at(e.b, 1.1) ?? .zero)
            if near(p) { driveStun(p) }
        case .taserReload:
            if let c = snap.char(e.a), near(c.pos) { spentCartridge(estHand(c)) }
        case .gunshot:
            gunshot(e, snap: snap)
        case .strike:
            strike(e, snap: snap)
        case .groundPound:
            if let p = e.pos != .zero ? e.pos : at(e.b, 0.3), near(p) {
                hitBurst(p + V3(0, 0.15, 0), big: false)
                dust(V3(p.x, floorBelow(p.y), p.z), 0.2)
            }
        case .takedown:
            if let p = e.pos != .zero ? e.pos : at(e.b, 0.6), near(p) {
                if e.value == 1 {
                    dust(V3(p.x, floorBelow(p.y), p.z), 0.55)
                    hitBurst(p, big: false)
                } else {
                    puffs.spawn(p, life: 0.4, size0: 0.3, size1: 0.9, color: UIColor.white, alpha: 0.5)
                }
            }
        case .position, .reversal:
            if let c = snap.char(e.b), near(c.pos) { dust(c.pos, 0.2) }
        case .faceplant:
            let p = e.pos != .zero ? e.pos : (snap.char(e.a)?.pos ?? .zero)
            if near(p) {
                dust(V3(p.x, floorBelow(p.y), p.z), 0.6)
                hitBurst(V3(p.x, floorBelow(p.y) + 0.3, p.z), big: true)
            }
        case .clinch:
            if near(e.pos) { puffs.spawn(e.pos, life: 0.35, size0: 0.2, size1: 0.6, color: UIColor.white, alpha: 0.35) }
        case .chokeOut:
            if let p = at(e.a, 0.4), near(p) { poof(p) }
        case .fumble:
            if near(e.pos) {
                for _ in 0..<5 {
                    sparks.spawn(e.pos + V3(0, 0.05, 0), vel: randDir() * rnd(0.8, 2), life: 0.3, size0: 0.08, size1: 0.02,
                                 color: FXSystem.cTaser, gravity: 6, drag: 1)
                }
                dust(e.pos, 0.12)
            }
        case .monsterHit:
            let p = e.pos != .zero ? e.pos : (at(e.a, 1.8) ?? .zero)
            if near(p) { hitBurst(p, big: true) }
        case .knockdown:
            if let c = snap.char(e.a), near(c.pos) {
                let amt = clampf(0.25 + simd_length(e.vec) * 0.03, 0.25, 0.7)
                dust(c.pos, amt)
            }
        case .land:
            let p = e.pos != .zero ? e.pos : (snap.char(e.a)?.pos ?? .zero)
            if near(p), e.value >= 45 {
                let amt = clampf(Float(e.value) / 800, 0.15, 1)
                dust(p, amt)
                if e.value >= 600 { hitBurst(p + V3(0, 0.5, 0), big: true) }
            }
        case .suplex:
            if let c = snap.char(e.b), near(c.pos) { dust(c.pos, 0.8) }
        case .slip:
            let p = e.pos != .zero ? e.pos : (snap.char(e.a)?.pos ?? .zero)
            if near(p) { dust(p, 0.25) }
        case .splash:
            let p = e.pos != .zero ? e.pos : (snap.char(e.a)?.pos ?? .zero)
            if near(p) { splash(p) }
        case .glassBreak:
            if near(e.pos) { glass(e.pos) }
        case .smash:
            if near(e.pos) { smash(e.pos) }
        case .spray:
            if near(e.pos) { mist(e.pos) }
        case .crash:
            if near(e.pos) { crash(e.pos) }
        case .cuff:
            if let p = at(e.b, 1.1), near(p) { cuffSparks(p) }
        case .despawn, .trashPanda:
            if let c = snap.char(e.a), near(c.pos) { poof(c.pos + V3(0, 0.9, 0)) }
            else if e.pos != .zero, near(e.pos) { poof(e.pos + V3(0, 0.6, 0)) }
        case .popup:
            let p = e.pos != .zero ? e.pos : (at(e.a, 1.9) ?? .zero)
            let s = Lines.fill(Lines.text(e.text))
            if !s.isEmpty, near(p, 90) {
                let style = Int(e.value)
                let col: UInt32 = style == 1 ? 0xFF5A4A : (style == 2 ? 0xFFD23D : (style == 3 ? 0xFFFFFF : 0x6BFF9A))
                popup(p, s, color: col, big: style == 2)
            }
        case .points:
            let p = e.pos != .zero ? e.pos : (at(e.a, 2.0) ?? .zero)
            var s = e.value >= 0 ? "+\(e.value)" : "\(e.value)"
            let why = Lines.fill(Lines.text(e.text))
            if !why.isEmpty { s += " " + why }
            if near(p, 90) {
                let col: UInt32 = e.value < 0 ? 0xFF5A4A : (e.value >= 100 ? 0xFFD23D : 0x6BFF9A)
                popup(p, s, color: col, big: e.value >= 100)
            }
        default: break
        }
    }

    // MARK: effect recipes

    private func hitBurst(_ p: V3, big: Bool) {
        bursts.spawn(p, life: big ? 0.36 : 0.26, size0: big ? 0.5 : 0.3, size1: big ? 1.7 : 1.0, rot: rnd(-0.5, 0.5), spin: rnd(-1.5, 1.5))
        let n = big ? 9 : 5
        for _ in 0..<n {
            let d = randDir()
            sparks.spawn(p, vel: d * rnd(3, 6.5), life: rnd(0.25, 0.5), size0: 0.13, size1: 0.02, color: FXSystem.cSpark, gravity: 8, drag: 2.5)
        }
        if big { puffs.spawn(p, life: 0.4, size0: 0.3, size1: 0.9, color: UIColor.white, alpha: 0.5) }
    }

    private func dust(_ p: V3, _ amount: Float) {
        let a = saturate(amount)
        let n = 4 + Int(a * 8)
        for _ in 0..<n {
            let ang = rnd(0, 6.2832)
            let sp = rnd(0.8, 2.2) * (0.5 + a)
            puffs.spawn(p + V3(0, 0.08, 0), vel: V3(cos(ang) * sp, rnd(0.2, 0.9), sin(ang) * sp), life: rnd(0.7, 1.15),
                        size0: 0.22, size1: 0.7 + a * 0.6, color: FXSystem.cDust, drag: 1.8, rot: rnd(0, 6), spin: rnd(-1, 1), alpha: 0.6)
        }
        rings.spawn(p + V3(0, 0.03, 0), life: 0.5, size0: 0.4, size1: 1.8 + 2.6 * a, color: UIColor(white: 1, alpha: 1), rot: rnd(0, 6), alpha: 0.8)
    }

    private func poof(_ p: V3) {
        for _ in 0..<6 {
            let d = randDir()
            puffs.spawn(p, vel: d * rnd(0.4, 1.2), life: rnd(0.6, 0.9), size0: 0.3, size1: 1.0, color: UIColor.white, drag: 1.5, rot: rnd(0, 6), spin: rnd(-1, 1), alpha: 0.7)
        }
        for _ in 0..<5 {
            sparks.spawn(p, vel: randDir() * rnd(1, 3), life: 0.5, size0: 0.12, size1: 0.02, color: FXSystem.cGold, gravity: 2, drag: 1)
        }
    }

    private func cuffSparks(_ p: V3) {
        for _ in 0..<9 {
            sparks.spawn(p, vel: randDir() * rnd(1.5, 3.5), life: rnd(0.3, 0.55), size0: 0.12, size1: 0.02, color: FXSystem.cGold, gravity: 5, drag: 1.5)
        }
    }

    private func tasedFlash(_ p: V3) {
        for _ in 0..<10 {
            sparks.spawn(p, vel: randDir() * rnd(1.5, 4), life: rnd(0.2, 0.4), size0: 0.12, size1: 0.02, color: FXSystem.cTaser, gravity: 3, drag: 1.5)
        }
        sparks.spawn(p, life: 0.2, size0: 0.4, size1: 1.4, color: FXSystem.cBlue, alpha: 0.9)
    }

    private func splash(_ p: V3) {
        let fy = p.y - 0.1
        for _ in 0..<16 {
            let a = rnd(0, 6.2832), sp = rnd(0.6, 2.0)
            sparks.spawn(p, vel: V3(cos(a) * sp, rnd(2.4, 5.0), sin(a) * sp), life: rnd(0.7, 1.1), size0: 0.16, size1: 0.07, color: FXSystem.cWater, gravity: 12, floorY: fy, alpha: 0.9)
        }
        for _ in 0..<3 {
            puffs.spawn(p, vel: V3(rnd(-0.4, 0.4), rnd(0.8, 1.6), rnd(-0.4, 0.4)), life: 0.8, size0: 0.4, size1: 1.3, color: UIColor.white, drag: 1.2, rot: rnd(0, 6), alpha: 0.4)
        }
        rings.spawn(V3(p.x, fy + 0.02, p.z), life: 0.7, size0: 0.3, size1: 2.2, color: FXSystem.cWater, alpha: 0.8)
    }

    private func glass(_ p: V3) {
        let fy = floorBelow(p.y)
        let n = quality == .low ? 14 : 26
        for _ in 0..<n {
            let o = V3(rnd(-0.6, 0.6), rnd(-0.4, 0.6), rnd(-0.6, 0.6))
            shards.spawn(p + o, vel: V3(rnd(-1.8, 1.8), rnd(0.5, 2.5), rnd(-1.8, 1.8)), life: rnd(1.1, 1.8), size0: rnd(0.08, 0.2), size1: rnd(0.05, 0.12),
                         gravity: 9, rot: rnd(0, 6), spin: rnd(-9, 9), floorY: fy + 0.03)
        }
        for _ in 0..<8 {
            sparks.spawn(p + V3(rnd(-0.5, 0.5), rnd(-0.2, 0.5), rnd(-0.5, 0.5)), vel: randDir() * 1.2, life: rnd(0.3, 0.6), size0: 0.18, size1: 0.02, color: UIColor.white, gravity: 2)
        }
        puffs.spawn(p, life: 0.6, size0: 0.4, size1: 1.2, color: UIColor.white, alpha: 0.3)
    }

    private func smash(_ p: V3) {
        for _ in 0..<8 {
            puffs.spawn(p + V3(0, 0.3, 0), vel: randDir() * rnd(0.5, 1.8), life: rnd(0.6, 1.0), size0: 0.25, size1: 0.8, color: FXSystem.cDust, drag: 1.5, rot: rnd(0, 6), alpha: 0.55)
        }
        for _ in 0..<10 {
            sparks.spawn(p + V3(0, 0.4, 0), vel: randDir() * rnd(2, 5), life: rnd(0.25, 0.5), size0: 0.13, size1: 0.02, color: FXSystem.cHot, gravity: 9, drag: 1.5)
        }
        hitBurst(p + V3(0, 0.5, 0), big: true)
    }

    private func crash(_ p: V3) {
        for _ in 0..<14 {
            sparks.spawn(p + V3(0, 0.5, 0), vel: randDir() * rnd(2, 6), life: rnd(0.3, 0.7), size0: 0.15, size1: 0.02, color: FXSystem.cHot, gravity: 9, drag: 1.2)
        }
        for _ in 0..<5 {
            puffs.spawn(p + V3(0, 0.6, 0), vel: randDir() * rnd(0.5, 1.5), life: rnd(0.8, 1.2), size0: 0.4, size1: 1.4, color: FXSystem.cSmoke, drag: 1.2, rot: rnd(0, 6), spin: rnd(-1, 1), alpha: 0.6)
        }
        bursts.spawn(p + V3(0, 0.8, 0), life: 0.4, size0: 0.6, size1: 2.2, rot: rnd(-0.4, 0.4))
    }

    private func mist(_ p: V3) {
        let col = FXSystem.mistCols[Int(abs(p.x * 3.1 + p.z * 1.7)) % FXSystem.mistCols.count]
        for _ in 0..<12 {
            puffs.spawn(p + V3(rnd(-0.1, 0.1), rnd(-0.1, 0.2), rnd(-0.1, 0.1)), vel: randDir() * rnd(0.2, 0.9), life: rnd(0.8, 1.3), size0: 0.15, size1: 0.55, color: col, drag: 2, rot: rnd(0, 6), alpha: 0.55)
        }
        for _ in 0..<4 {
            sparks.spawn(p, vel: randDir() * rnd(0.5, 1.4), life: rnd(0.4, 0.7), size0: 0.08, size1: 0.03, color: col, gravity: 3, drag: 1)
        }
    }

    // MARK: taser wires

    private func addWire(_ e: GameEvent, snap: WorldSnapshot) {
        var slot = -1
        for i in 0..<wires.count where !wires[i].active { slot = i; break }
        if slot < 0 {
            var best = 0
            for i in 1..<wires.count where wires[i].left < wires[best].left && !wires[i].hold { best = i }
            slot = best
        }
        var d = e.vec - e.pos
        let l = simd_length(d)
        d = l > 0.01 ? d / l : V3(0, 0, -1)
        var w = FXWire()
        w.active = true
        w.flight = max(0.03, l / Tune.probeSpeed)
        w.left = e.b != 0 ? 1.8 : 1.4
        w.shooter = e.a
        w.victim = e.b
        w.from = e.pos
        w.end = e.vec
        w.dir = d
        w.probe = Int(e.value)
        w.floorY = floorBelow(e.vec.y)
        w.seed = UInt32(truncatingIfNeeded: Int(e.vec.x * 100) ^ Int(e.vec.z * 57) ^ (Int(e.value) &* 977))
        if e.b != 0 {
            let pv = pelvisOf?(e.b) ?? (snap.char(e.b).map { $0.pos + V3(0, 0.95, 0) } ?? e.vec)
            w.local = e.vec - pv
        }
        wires[slot] = w
    }

    private func hash3(_ seed: UInt32, _ a: Int, _ b: Int) -> Float {
        hashf(seed &+ UInt32(truncatingIfNeeded: a &* 131 &+ b &* 7919), 0x51)
    }

    private func placeSeg(_ n: SCNNode, _ a: V3, _ b: V3, _ thick: Float) {
        let d = b - a
        let l = simd_length(d)
        if l < 0.002 || thick <= 0.0005 { n.isHidden = true; return }
        n.isHidden = false
        let u = d / l
        n.simdPosition = (a + b) * 0.5
        if u.z < -0.9999 { n.simdOrientation = simd_quatf(angle: .pi, axis: V3(0, 1, 0)) }
        else { n.simdOrientation = simd_quatf(from: V3(0, 0, 1), to: u) }
        n.simdScale = V3(thick, thick, l)
    }

    private func snapChar(_ id: CharID) -> CharSnap? {
        if id == 0 { return nil }
        for c in snapChars where c.id == id { return c }
        return nil
    }

    /// Estimated gun hand (right hand, chest height, a bit forward) from a snapshot.
    private func estHand(_ c: CharSnap) -> V3 {
        switch c.pose {
        case .stand, .stagger, .ride, .cuffed:
            let f = lookDir(yaw: c.yaw, pitch: c.pitch * 0.6)
            let r = right2(c.yaw)
            return c.pos + V3(0, 1.3, 0) + f * 0.42 + V3(r.x * 0.2, 0, r.y * 0.2)
        default:
            return c.pos + V3(0, 0.4, 0)
        }
    }

    /// Where a wire starts: my own gun in first person, else the shooter's hand.
    private func gunHand(_ id: CharID, fallback: V3) -> V3 {
        if id != 0 && id == localCharId && localFP {
            return camPos + camQ.act(V3(0, 0, -1)) * 0.5 + camQ.act(V3(1, 0, 0)) * 0.17 - camQ.act(V3(0, 1, 0)) * 0.2
        }
        if let h = handOf?(id) { return h }
        if let c = snapChar(id) { return estHand(c) }
        return fallback
    }

    private func updateWires(dt: Float) {
        for wi in 0..<wires.count where wires[wi].active {
            var w = wires[wi]
            w.age += dt
            if w.hold && w.age > w.flight { w.left = max(w.left, 0.45) } else { w.left -= dt }
            let segs = wireNodes[wi]
            if w.left <= 0 {
                w.active = false
                for n in segs { n.isHidden = true }
                wireFlash[wi].isHidden = true
                wires[wi] = w
                continue
            }
            // endpoints: the gun hand -> the probe (flying, stuck in a body, or lying on the floor)
            let start = gunHand(w.shooter, fallback: w.from)
            var end = w.end
            if w.victim != 0, let pv = pelvisOf?(w.victim) ?? snapChar(w.victim).map({ $0.pos + V3(0, 0.95, 0) }) {
                end = pv + w.local
            } else if w.victim == 0 && w.age > w.flight {
                // a missed probe drops to the floor
                let k = saturate((w.age - w.flight) / 0.35)
                end.y = lerpf(w.end.y, w.floorY + 0.02, k * k)
            }
            let fly = saturate(w.age / w.flight)
            let tip = start + (end - start) * fly
            w.jitterT -= dt
            if w.jitterT <= 0 { w.jitterT = 0.045; w.seed = w.seed &+ 1 }
            let fade = saturate(w.left / 0.4)
            let thick = 0.0075 * fade
            let ns = FXSystem.wireSegs
            let len = simd_length(tip - start)
            let sag: Float = fly >= 1 ? min(0.3, 0.04 + len * 0.025) : 0
            let amp: Float = w.shock ? min(0.05, 0.01 + len * 0.004) : 0.006
            var prev = start
            for si in 1...ns {
                let f = Float(si) / Float(ns)
                var pt = start + (tip - start) * f
                if si < ns {
                    let env = sin(.pi * f)
                    pt.y -= sag * env
                    let jx = hash3(w.seed, w.probe * 10 + si, 1) - 0.5
                    let jy = hash3(w.seed, w.probe * 10 + si, 2) - 0.5
                    let jz = hash3(w.seed, w.probe * 10 + si, 3) - 0.5
                    pt += V3(jx, jy, jz) * (2 * amp * env)
                }
                placeSeg(segs[si - 1], prev, pt, thick)
                prev = pt
            }
            // the probe tip: a small arc flash while shocking
            let fl = wireFlash[wi]
            if fly >= 1 && w.shock && w.victim != 0 {
                fl.isHidden = false
                fl.simdPosition = end
                let pulse = 0.35 + 0.3 * sin(w.age * 47 + Float(w.probe) * 2) + 0.2 * hash3(w.seed, 5, 5)
                let fs = max(0.05, pulse) * fade * 0.6
                fl.simdScale = V3(fs, fs, fs)
                fl.simdOrientation = camQ
                fl.opacity = CGFloat(fade)
                w.sparkT -= dt
                if w.sparkT <= 0 {
                    w.sparkT = 0.07
                    sparks.spawn(end, vel: randDir() * rnd(1, 2.6), life: rnd(0.15, 0.3), size0: 0.08, size1: 0.02,
                                 color: FXSystem.cTaser, gravity: 6, drag: 1.5)
                }
            } else {
                fl.isHidden = true
            }
            wires[wi] = w
        }
    }

    // MARK: weapon + strike recipes

    /// Taser AFID confetti at the muzzle (the X2 spits little ID tags with every cartridge).
    private func afid(_ p: V3) {
        let n = quality == .low ? 5 : 10
        for i in 0..<n {
            let col = FXSystem.confetti[i % FXSystem.confetti.count]
            sparks.spawn(p, vel: randDir() * rnd(0.6, 1.8) + V3(0, 0.6, 0), life: rnd(0.8, 1.4), size0: 0.035, size1: 0.03,
                         color: col, gravity: 2.2, drag: 2.2, floorY: floorBelow(p.y) + 0.01)
        }
        sparks.spawn(p, life: 0.07, size0: 0.25, size1: 0.12, color: FXSystem.cBlue, alpha: 0.8)
    }

    /// RELOAD: the two spent cartridges drop out.
    private func spentCartridge(_ p: V3) {
        let fy = floorBelow(p.y) + 0.02
        for _ in 0..<2 {
            shards.spawn(p, vel: V3(rnd(-0.8, 0.8), rnd(0.5, 1.4), rnd(-0.8, 0.8)), life: 3.5, size0: 0.07, size1: 0.07,
                         color: uiColor(0xF2C230), gravity: 9.8, rot: rnd(0, 6), spin: rnd(-8, 8), floorY: fy)
        }
    }

    private func driveStun(_ p: V3) {
        for _ in 0..<12 {
            sparks.spawn(p, vel: randDir() * rnd(1.2, 3.5), life: rnd(0.15, 0.35), size0: 0.1, size1: 0.02, color: FXSystem.cTaser, gravity: 4, drag: 2)
        }
        sparks.spawn(p, life: 0.12, size0: 0.35, size1: 0.8, color: FXSystem.cBlue, alpha: 0.9)
        sparks.spawn(p, life: 0.2, size0: 0.15, size1: 0.5, color: UIColor.white, alpha: 0.9)
    }

    private func gunshot(_ e: GameEvent, snap: WorldSnapshot) {
        let shooter = snap.char(e.a)
        let muzzle: V3
        if e.a != 0 && e.a == localCharId && localFP {
            muzzle = camPos + camQ.act(V3(0, 0, -1)) * 0.6 + camQ.act(V3(1, 0, 0)) * 0.16 - camQ.act(V3(0, 1, 0)) * 0.16
        } else if let h = handOf?(e.a) {
            muzzle = h
        } else {
            muzzle = shooter.map { estHand($0) } ?? e.pos
        }
        let impact = e.vec
        let aimDir = simd_normalize(impact - muzzle + V3(0.0001, 0, 0))
        if near(muzzle, 70) {
            // muzzle flash: a hot core + a soft bloom + a few embers
            sparks.spawn(muzzle, life: 0.05, size0: 0.42, size1: 0.2, color: FXSystem.cMuzzle, alpha: 1)
            sparks.spawn(muzzle, life: 0.08, size0: 0.2, size1: 0.6, color: FXSystem.cHot, alpha: 0.7)
            for _ in 0..<4 {
                sparks.spawn(muzzle, vel: (aimDir + randDir() * 0.35) * rnd(3, 6), life: rnd(0.05, 0.12), size0: 0.06, size1: 0.01,
                             color: FXSystem.cMuzzle, drag: 4)
            }
            puffs.spawn(muzzle, vel: V3(0, 0.3, 0), life: 0.6, size0: 0.08, size1: 0.35, color: UIColor(white: 0.85, alpha: 1), drag: 1.5, alpha: 0.35)
            // a brass casing out of the right side
            let r = right2(shooter?.yaw ?? yawOf(aimDir))
            shards.spawn(muzzle + V3(0, 0.03, 0), vel: V3(r.x * rnd(1.4, 2.2), rnd(1.6, 2.6), r.y * rnd(1.4, 2.2)), life: 4,
                         size0: 0.045, size1: 0.045, color: FXSystem.cBrass, gravity: 9.8, rot: rnd(0, 6), spin: rnd(-14, 14),
                         floorY: floorBelow(muzzle.y - 1.2) + 0.015)
            // tracer
            let ti = tracerNext
            tracerNext = (tracerNext + 1) % tracers.count
            tracers[ti] = FXTracer(t: 0, life: 0.07, a: muzzle + aimDir * 0.3, b: impact)
        }
        if near(impact, 60) {
            if e.b != 0 {
                hitBurst(impact, big: false)
            } else {
                for _ in 0..<6 {
                    sparks.spawn(impact, vel: randDir() * rnd(1.5, 4), life: rnd(0.15, 0.35), size0: 0.07, size1: 0.01,
                                 color: FXSystem.cSpark, gravity: 9, drag: 1)
                }
                puffs.spawn(impact, vel: V3(0, 0.4, 0), life: 0.7, size0: 0.1, size1: 0.45, color: FXSystem.cDust, drag: 1.5, alpha: 0.55)
            }
        }
    }

    private func updateTracers(dt: Float) {
        for i in 0..<tracers.count {
            let n = tracerNodes[i]
            if tracers[i].t >= tracers[i].life {
                if !n.isHidden { n.isHidden = true }
                continue
            }
            tracers[i].t += dt
            let tr = tracers[i]
            let k = saturate(tr.t / max(0.001, tr.life))
            // a short bright streak racing from the muzzle to the impact
            let a = tr.a + (tr.b - tr.a) * max(0, k - 0.35)
            let b = tr.a + (tr.b - tr.a) * min(1, k + 0.35)
            placeSeg(n, a, b, 0.012 * (1 - k * 0.5))
        }
    }

    /// `.strike`: value = MoveKind | StrikeResult << 8.
    private func strike(_ e: GameEvent, snap: WorldSnapshot) {
        guard e.b != 0 else { return }
        let m = MoveKind(rawValue: UInt8(truncatingIfNeeded: e.value & 0xFF)) ?? .jab
        let r = StrikeResult(rawValue: UInt8(truncatingIfNeeded: (e.value >> 8) & 0xFF)) ?? .hit
        let p = e.pos != .zero ? e.pos : (snap.char(e.b).map { $0.pos + V3(0, 1.5, 0) } ?? .zero)
        guard near(p) else { return }
        switch r {
        case .hit:
            hitBurst(p, big: m == .hook || m == .uppercut || m == .knee || m == .cross)
        case .blocked:
            // forearms: a dull pop + a few white sparks
            puffs.spawn(p, life: 0.25, size0: 0.15, size1: 0.5, color: UIColor.white, alpha: 0.45)
            for _ in 0..<4 {
                sparks.spawn(p, vel: randDir() * rnd(1, 2.5), life: rnd(0.12, 0.25), size0: 0.07, size1: 0.01, color: UIColor.white, gravity: 6, drag: 2)
            }
        case .parried:
            sparks.spawn(p, life: 0.16, size0: 0.3, size1: 1.1, color: UIColor.white, alpha: 0.9)
            rings.spawn(p, life: 0.3, size0: 0.2, size1: 1.0, color: FXSystem.cBlue, rot: rnd(0, 6), alpha: 0.8)
            for _ in 0..<8 {
                sparks.spawn(p, vel: randDir() * rnd(2, 4.5), life: rnd(0.2, 0.4), size0: 0.1, size1: 0.02, color: FXSystem.cBlue, gravity: 6, drag: 2)
            }
        case .knockout:
            hitBurst(p, big: true)
            bursts.spawn(p, life: 0.45, size0: 0.6, size1: 2.2, rot: rnd(-0.5, 0.5), spin: rnd(-1, 1))
            for _ in 0..<6 {
                sparks.spawn(p, vel: randDir() * rnd(1.5, 3), life: rnd(0.5, 0.8), size0: 0.12, size1: 0.03, color: FXSystem.cGold, gravity: 3, drag: 1)
            }
        }
    }

    // MARK: popups

    private func popup(_ pos: V3, _ text: String, color: UInt32, big: Bool) {
        var slot = -1
        for _ in 0..<popups.count {
            let i = popNext
            popNext = (popNext + 1) % popups.count
            if !popups[i].active { slot = i; break }
        }
        if slot < 0 { slot = popNext; popNext = (popNext + 1) % popups.count }
        var base = pos + V3(0, 0.15, 0)
        // stack above any live popup that is too close
        for i in 0..<popups.count where popups[i].active && i != slot && simd_length(popups[i].base - base) < 0.9 {
            base.y = max(base.y, popups[i].base.y + 0.45)
        }
        let img = SceneTex.label(text, fill: color)
        let h: Float = big ? 0.5 : 0.36
        let w = h * Float(img.size.width / max(1, img.size.height))
        popups[slot] = FXPopup(active: true, t: 0, life: big ? 2.2 : 1.8, base: base, size: h)
        let n = popNodes[slot]
        if let g = n.geometry as? SCNPlane {
            g.width = CGFloat(w)
            g.height = CGFloat(h)
            g.firstMaterial?.diffuse.contents = img
        }
        n.isHidden = false
        n.simdPosition = base
        n.opacity = 0
    }

    private func updatePopups(dt: Float) {
        for i in 0..<popups.count where popups[i].active {
            popups[i].t += dt
            let p = popups[i]
            let n = popNodes[i]
            if p.t >= p.life { popups[i].active = false; n.isHidden = true; continue }
            let u = p.t / p.life
            let rise = 1.25 * (1 - (1 - u) * (1 - u))
            let pos = p.base + V3(0, rise, 0)
            let pop: Float = p.t < 0.15 ? lerpf(0.3, 1.18, p.t / 0.15) : (p.t < 0.3 ? lerpf(1.18, 1, (p.t - 0.15) / 0.15) : 1)
            let d = simd_length(pos - camPos)
            let k = clampf(d / 7, 1, 3.2)
            n.simdPosition = pos
            n.simdScale = V3(pop * k, pop * k, 1)
            n.simdOrientation = camQ
            n.opacity = CGFloat(min(1, p.t / 0.08) * min(1, (p.life - p.t) / 0.45))
        }
    }

    // MARK: dazed stars + broken-panel sparks

    /// Call once per frame with the characters that are dazed (id, head position).
    func setDazed(_ list: [(CharID, V3)], time: Float) {
        dazeTick &+= 1
        for (id, head) in list {
            let n: SCNNode
            if let e = dazeNodes[id] { n = e } else {
                n = dazeFree.popLast() ?? makeDazeNode()
                dazeNodes[id] = n
            }
            dazeStamp[id] = dazeTick
            n.isHidden = false
            n.simdPosition = head + V3(0, 0.26 + 0.03 * sin(time * 6 + Float(id)), 0)
            n.eulerAngles.y = time * 4 + Float(id)
            for (i, c) in n.childNodes.enumerated() {
                let a = Float(i) * 2.0944
                c.simdPosition = V3(cos(a) * 0.26, 0.03 * sin(time * 9 + Float(i) * 2), sin(a) * 0.26)
                c.simdWorldOrientation = camQ
            }
        }
        dazeSeen.removeAll(keepingCapacity: true)
        for (id, _) in dazeNodes where dazeStamp[id] != dazeTick { dazeSeen.append(id) }
        for id in dazeSeen {
            if let n = dazeNodes.removeValue(forKey: id) { n.isHidden = true; dazeFree.append(n) }
            dazeStamp[id] = nil
        }
    }

    private func makeDazeNode() -> SCNNode {
        let parent = SCNNode()
        let m = SCNMaterial()
        m.lightingModel = .constant
        m.diffuse.contents = SceneTex.star5
        m.blendMode = .alpha
        m.writesToDepthBuffer = false
        m.isDoubleSided = true
        for _ in 0..<3 {
            let g = SCNPlane(width: 0.22, height: 0.22)
            g.firstMaterial = m
            let c = SCNNode(geometry: g)
            c.castsShadow = false
            c.renderingOrder = 90
            parent.addChildNode(c)
        }
        node.addChildNode(parent)
        return parent
    }

    private func updatePanelSparks(snap: WorldSnapshot, dt: Float) {
        for inc in snap.incs where inc.kind == .broken && inc.variant == 0 && inc.state == .active {
            if !near(inc.pos, 40) { continue }
            var t = (panelT[inc.id] ?? Float(inc.id % 7) * 0.1) - dt
            if t <= 0 {
                t = rnd(0.25, 0.8)
                let p = inc.pos + V3(0, 1.3, 0)
                let n = 2 + Int(rnd(0, 4))
                for _ in 0..<n {
                    sparks.spawn(p, vel: randDir() * rnd(1, 3.5), life: rnd(0.3, 0.7), size0: 0.1, size1: 0.02, color: Bool.random() ? FXSystem.cSpark : FXSystem.cBlue, gravity: 8, drag: 1, floorY: Mall.floorY[Int(inc.level) % 3])
                }
                sparks.spawn(p, life: 0.12, size0: 0.5, size1: 0.9, color: FXSystem.cBlue, alpha: 0.7)
            }
            panelT[inc.id] = t
        }
        if panelT.count > 30 {
            var live = Set<IncID>()
            for i in snap.incs { live.insert(i.id) }
            panelT = panelT.filter { live.contains($0.key) }
        }
    }

    // MARK: frame

    /// Per-frame hook (renderer): snapshot-driven effects (broken panels, dazed stars come through setDazed).
    func sync(snap: WorldSnapshot, dt: Float) {
        updatePanelSparks(snap: snap, dt: dt)
        snapChars = snap.chars
        gear = snap.gear
        for i in 0..<wires.count where wires[i].active {
            var hold = false
            var shock = false
            if wires[i].victim != 0, let sh = snapChar(wires[i].shooter), sh.slot >= 0, Int(sh.slot) < gear.count {
                hold = gear[Int(sh.slot)].wired == wires[i].victim
                if hold, let v = snapChar(wires[i].victim) {
                    shock = v.pose == .tased || (v.flags.contains(.shocked) && v.pose == .down && v.poseT < 6)
                }
            }
            wires[i].hold = hold
            wires[i].shock = shock || (wires[i].victim != 0 && wires[i].age < wires[i].flight + 0.5)
        }
    }

    func update(dt: Float, time: Double, local: LocalView, camera: SCNNode) {
        listener = local.pos + V3(0, 1.5, 0)
        camQ = camera.simdWorldOrientation
        camPos = camera.simdWorldPosition
        localCharId = local.charId
        localFP = local.firstPerson
        updateWires(dt: dt)
        updateTracers(dt: dt)
        sparks.update(dt: dt, camQ: camQ)
        puffs.update(dt: dt, camQ: camQ)
        bursts.update(dt: dt, camQ: camQ)
        rings.update(dt: dt, camQ: camQ)
        shards.update(dt: dt, camQ: camQ)
        updatePopups(dt: dt)
        guide.update(local: local, time: Float(time.truncatingRemainder(dividingBy: 3600)), camQ: camQ, camPos: camPos)
    }
}
