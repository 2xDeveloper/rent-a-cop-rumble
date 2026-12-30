import SceneKit
import UIKit
import simd

// Everything inside the building that isn't structure: store interiors from StoreLayout fixtures (racks with
// clothes, shoe walls, phone tables, beds, arcade cabinets, cinema concessions...), products, mannequins, registers,
// food court counters/menus/tables/chairs, kiosks, benches, planters + trees, trash cans, vending machines, the
// carousel, kids play area, info desk, security office (CCTV wall, lockers, holding cell), and the parking lot
// cars + lamps. Build from Mall.decor / Mall.fixtures / Mall.stores.
// Geometry is built from cached shared primitives and flattened per store / per area chunk (a few draw calls each).

final class MallPropsNode {
    let node = SCNNode()
    private var carousel: PKDecor.Carousel?
    private var heli: SCNNode?
    private var rotor: SCNNode?
    private var heliCenter = V3.zero
    private var cullable: [(node: SCNNode, center: V3, radius: Float)] = []
    private var cullFrame = 0

    init(mall: Mall, quality: GraphicsQuality) {
        node.name = "mallProps"
        PK.low = quality == .low
        buildStores(mall, quality)
        buildDecor(mall)
        if let x = PropsMaps.extras(mall: mall, quality: quality) { node.addChildNode(x) }
        for c in node.childNodes {
            c.enumerateHierarchy { n, _ in n.castsShadow = false }
            let (mn, mx) = c.boundingBox
            let lo = V3(Float(mn.x), Float(mn.y), Float(mn.z)), hi = V3(Float(mx.x), Float(mx.y), Float(mx.z))
            if hi.x < lo.x { continue }
            let ctr = c.simdConvertPosition((lo + hi) * 0.5, to: nil)
            cullable.append((c, ctr, simd_length(hi - lo) * 0.5))
        }
        PKMerge.clearCaches()
        PK.geo.removeAll()          // free the build-time cache; flattened nodes keep their own geometry
        PK.carProtosClear()
    }

    private func buildStores(_ mall: Mall, _ quality: GraphicsQuality) {
        for s in mall.stores {
            let box = SCNNode()
            let list = s.index < mall.fixtures.count ? mall.fixtures[s.index] : []
            for (k, fx) in list.enumerated() {
                let sideways = abs(sin(fx.yaw)) > 0.7
                let w = sideways ? fx.rect.d : fx.rect.w
                let d = sideways ? fx.rect.w : fx.rect.d
                let seed = UInt32(truncatingIfNeeded: s.index * 131 + k * 17 + 3)
                let m = PKFix.build(fx, w: w, d: d, accent: s.accent, store: s.kind, storeVariant: s.variant, seed: seed)
                let c = fx.rect.center
                m.simdPosition = V3(c.x, s.y, c.y)
                m.eulerAngles.y = fx.yaw
                box.addChildNode(m)
            }
            let fc = s.facadeCenter
            let frame = SCNNode()
            frame.simdPosition = V3(fc.x, s.y, fc.y)
            frame.eulerAngles.y = yawOf(s.facing)
            PKStore.extras(s, frame, quality: quality)
            if !frame.childNodes.isEmpty { box.addChildNode(frame) }
            if box.childNodes.isEmpty { continue }
            let flat = box.pkFlattened()
            flat.name = "props_store_\(s.index)"
            node.addChildNode(flat)
        }
    }

    private func buildDecor(_ mall: Mall) {
        var chunks: [Int: SCNNode] = [:]
        func chunk(_ level: Int, _ x: Float, _ z: Float) -> SCNNode {
            let bx = Int(floor((x + 120) / 32))
            let bz = z < -9 ? 0 : (z > 9 ? 2 : 1)
            let key = level * 1000 + bx * 10 + bz
            if let c = chunks[key] { return c }
            let c = SCNNode()
            chunks[key] = c
            return c
        }
        for d in mall.decor {
            switch d.kind {
            case .carousel:
                let c = PKDecor.Carousel()
                c.node.simdPosition = d.pos
                node.addChildNode(c.node)
                carousel = c
                continue
            case .fountain, .column:
                continue
            case .car:
                let ci = Int(d.seed % 8)
                let ty = Int((d.seed >> 5) % 3)
                let n = PKDecor.car(colorIdx: ci, type: ty)
                n.simdPosition = d.pos
                n.eulerAngles.y = d.yaw
                chunk(d.level, d.pos.x, d.pos.z).addChildNode(n)
                continue
            default:
                break
            }
            guard let n = PKDecor.build(d) else { continue }
            n.simdPosition = d.pos
            n.eulerAngles.y = d.yaw
            chunk(d.level, d.pos.x, d.pos.z).addChildNode(n)
            if d.kind == .kiosk && d.label == "HELI-COPTERZ" { makeHeli(at: d.pos) }
        }
        // food court chairs at the seats that belong to tables
        var rnd = PKRand(77)
        let chairColors: [UInt32] = [0xE53935, 0x1E88E5, 0xFDD835, 0x43A047, 0x8E24AA, 0xFB8C00]
        for s in mall.seats where s.tag >= 0 && s.tag < mall.decor.count && mall.decor[s.tag].kind == .foodTable {
            PKFix.chair(chunk(s.level, s.pos.x, s.pos.z), s.pos.x, s.pos.y, s.pos.z, accent: rnd.pick(chairColors), ry: s.yaw)
        }
        for (_, c) in chunks.sorted(by: { $0.key < $1.key }) {
            let flat = c.pkFlattened()
            flat.name = "props_decor"
            node.addChildNode(flat)
        }
    }

    private func makeHeli(at p: V3) {
        let h = SCNNode()
        let body = SCNNode()
        body.pkSph(0.11, PK.m(0xE53935, 0.3), 0, 0, 0, sx: 1.3, seg: 8)
        body.pkBox(0.04, 0.04, 0.3, PK.m(0xE53935, 0.3), 0, 0.02, 0.28)
        body.pkBox(0.02, 0.1, 0.05, PK.m(0xFFFFFF, 0.3), 0, 0.02, 0.43)
        body.pkBox(0.2, 0.012, 0.012, PK.g(.blackMetal), 0, -0.12, 0)
        h.addChildNode(body.flattenedClone())
        let r = SCNNode()
        r.pkBox(0.9, 0.01, 0.05, PK.g(.blackMetal), 0, 0.12, 0)
        r.pkBox(0.05, 0.01, 0.9, PK.g(.blackMetal), 0, 0.12, 0)
        h.addChildNode(r)
        h.simdPosition = p + V3(0, 3.2, 0)
        node.addChildNode(h)
        heli = h
        rotor = r
        heliCenter = p + V3(0, 3.2, 0)
    }

    /// Hide store interiors / decor chunks that are far from the camera (big draw-call saver). Called by the renderer.
    func cull(camera: V3) {
        cullFrame += 1
        if cullFrame % 8 != 1 { return }
        for c in cullable {
            var d = c.center - camera
            d.y *= 2.2                                  // other floors count as farther away
            let far = simd_length(d) - c.radius > 34
            if c.node.isHidden != far { c.node.isHidden = far }
        }
    }

    /// Per-frame animation: carousel spin + horse bob, the kiosk RC helicopter.
    func update(time: Double, dt: Float, snap: WorldSnapshot?) {
        carousel?.update(time: time)
        if let h = heli {
            let t = Float(time)
            h.simdPosition = heliCenter + V3(cos(t * 0.9) * 0.9, sin(t * 1.7) * 0.12, sin(t * 0.9) * 0.5)
            h.eulerAngles.y = -t * 0.9
            rotor?.eulerAngles.y += dt * 40
        }
    }
}

extension PK {
    static func carProtosClear() { PKDecor.carProtos.removeAll() }
}
