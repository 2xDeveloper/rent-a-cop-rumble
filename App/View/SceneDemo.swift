import Foundation
import simd

#if DEBUG

// DEBUG-only `-fxdemo` launch flag: fakes events, props, decals, a guide path and a dazed head once per second
// in front of the camera so every effect can be seen in a screenshot.

final class SceneDemo {
    static let enabled = DevArgs.has("-fxdemo")
    private var lastTick = -1
    private(set) var dazeHead = V3.zero

    func inject(snap: inout WorldSnapshot, local: inout LocalView, events: inout [GameEvent], camPos: V3, yaw: Float, time: Double) {
        let f = fwd(yaw)
        let r = V3(cos(yaw), 0, -sin(yaw))
        let fy = Mall.floorY[Mall.levelOf(y: camPos.y)]
        let base = V3(camPos.x, fy, camPos.z) + f * 5
        dazeHead = base + r * 1.6 + V3(0, 1.9, 0)

        // props in a row, 3 m ahead
        let kinds: [PropKind] = [.lootBag, .skateboard, .ringLight, .wetSign, .pretzel, .mascotHead, .phone, .fries]
        for (i, k) in kinds.enumerated() {
            var p = PropSnap()
            p.id = PropID(60001 + i)
            p.kind = k
            p.pos = V3(camPos.x, fy, camPos.z) + f * 3.2 + r * (-2.8 + Float(i) * 0.8)
            p.yaw = yaw + 0.3 * Float(i)
            snap.props.append(p)
        }
        // decals: floor row 4.5 m ahead, graffiti floating facing the camera
        let dk: [DecalKind] = [.spill, .spill, .glass, .trash, .scorch]
        for (i, k) in dk.enumerated() {
            var d = DecalSnap()
            d.id = UInt16(61001 + i)
            d.kind = k
            d.pos = V3(camPos.x, fy, camPos.z) + f * 4.4 + r * (-2.4 + Float(i) * 1.2)
            d.size = k == .spill ? 1.2 : 1.0
            d.seed = UInt8(i)
            snap.decals.append(d)
        }
        for i in 0..<3 {
            var d = DecalSnap()
            d.id = UInt16(61101 + i)
            d.kind = .graffiti
            d.pos = V3(camPos.x, fy + 1.7, camPos.z) + f * 7.5 + r * (-2.6 + Float(i) * 2.6)
            d.normal = -f
            d.size = 2.0
            d.amount = [0.4, 0.75, 1.0][i]
            d.seed = UInt8(i * 3 + 1)
            snap.decals.append(d)
        }
        // guide path + target
        let p0 = V3(camPos.x, fy, camPos.z) + f * 1.5
        local.guide = [p0, p0 + f * 8, p0 + f * 13 + r * 3, p0 + f * 15 + r * 9]
        local.guideTarget = local.guide.last

        // events once per second
        let tick = Int(time)
        if tick != lastTick {
            lastTick = tick
            let at = V3(camPos.x, fy, camPos.z) + f * 5
            func ev(_ k: EventKind, _ p: V3, vec: V3 = .zero, value: Int32 = 0, text: UInt16 = 0) {
                var e = GameEvent(kind: k)
                e.pos = p; e.vec = vec; e.value = value; e.text = text
                events.append(e)
            }
            switch tick % 4 {
            case 0:
                ev(.punch, at + r * -1.3 + V3(0, 1.5, 0))
                ev(.slap, at + r * 1.3 + V3(0, 1.5, 0))
                ev(.points, at + V3(0, 2.0, 0), value: 100, text: Lines.id("pop.arrest"))
            case 1:
                var e = GameEvent(kind: .taserFire)
                e.pos = at + r * -3 + V3(0, 1.5, 3)
                e.vec = at + r * 1.5 + V3(0, 1.2, 0)
                events.append(e)
                ev(.tased, at + r * 1.5)
                ev(.popup, at + r * 1.5 + V3(0, 2.2, 0), value: 1, text: Lines.id("pop.friendlyFire"))
            case 2:
                ev(.glassBreak, at + r * -2 + V3(0, 1.4, 0))
                ev(.splash, at + r * 2 + V3(0, 0.3, 0))
            default:
                ev(.spray, at + r * -2.5 + V3(0, 1.4, 0))
                ev(.land, at + r * 1.0, value: 700)
                ev(.points, at + r * 2.5 + V3(0, 2.0, 0), value: -50, text: Lines.id("pop.complaint"))
            }
        }
    }
}
#endif
