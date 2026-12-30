import SceneKit
import UIKit

// Airport fixtures: gate seating, check-in desks, TSA bag scanners + metal detectors, baggage carousels (with
// suitcases), gate desks, lounge sofas, magazine racks. Local frame: centered on x/z, floor y = 0, front faces -z,
// w = width across the front, d = depth.

enum PAFix {
    static let luggage: [UInt32] = [0x1E3A8A, 0xB71C1C, 0x111111, 0x2E7D32, 0x6A1B9A, 0xE65100, 0x37474F, 0xF2C230, 0x00838F, 0xAD1457]

    static func build(_ f: Fixture, w: Float, d: Float, accent: UInt32, seed: UInt32) -> SCNNode? {
        let n = SCNNode()
        var r = PKRand(seed)
        switch f.kind {
        case .gateSeats: seatRow(n, count: max(2, Int(w / 0.6)), width: w, &r)
        case .checkInDesk: checkIn(n, w: w, d: d, accent: accent, &r)
        case .bagScanner: scanner(n, w: w, d: d, &r)
        case .metalDetector: detector(n, w: w, d: d)
        case .baggageBelt: carousel(n, w: w, d: d, number: Int(f.variant), &r)
        case .gateDesk: gateDesk(n, w: w, d: d, gate: Int(f.variant), &r)
        case .loungeSofa:
            let c = FxCtx(w: w, d: d, h: f.height, accent: 0x5A3D7A, store: .lounge, variant: 0)
            PKFix.sofa(n, c, &r)
        case .magazineRack: magazines(n, w: w, d: d, h: f.height, &r)
        default: return nil
        }
        return n
    }

    // MARK: seating (also used by the free-standing seatRow decor)

    static func seatRow(_ n: SCNNode, count: Int, width w: Float, _ r: inout PKRand) {
        let steel = PK.g(.brushedSteel), dark = PK.g(.blackMetal)
        let pitch = w / Float(count)
        n.pkBox(w, 0.06, 0.1, steel, 0, 0.3, 0.14)
        for i in 0...(count / 3) {
            let x = -w / 2 + 0.2 + (w - 0.4) * Float(i) / Float(max(1, count / 3))
            n.pkBox(0.05, 0.3, 0.46, dark, x, 0, 0.04)
        }
        let fabrics = [PK.m(0x2F5D9E, 0.9), PK.m(0x3E4A5C, 0.9), PK.m(0x2F5D9E, 0.9)]
        for i in 0..<count {
            let x = -w / 2 + pitch * (Float(i) + 0.5)
            let fab = fabrics[i % 3]
            n.pkBox(pitch - 0.05, 0.08, 0.5, fab, x, 0.38, -0.04, r: 0.02)
            n.pkBox(pitch - 0.05, 0.46, 0.08, fab, x, 0.44, 0.24, rx: -0.12, r: 0.02)
            n.pkBox(0.04, 0.04, 0.42, steel, x + pitch / 2, 0.62, 0.02)
        }
        if w > 3 {
            // power pylon + a forgotten bag
            n.pkBox(0.12, 0.7, 0.12, PK.g(.plasticBlack), w * 0.25, 0, 0.3)
            n.pkBox(0.03, 0.03, 0.02, PK.glow(0x3DDC84, 1), w * 0.25, 0.62, 0.23)
            if r.f() < 0.5 { n.pkBox(0.45, 0.3, 0.2, PK.m(r.pick(luggage), 0.7), -w * 0.2, 0.0, -0.45, ry: r.range(-0.4, 0.4)) }
        }
    }

    // MARK: check-in desk (customers on the -z side; bag belt on the left)

    static func checkIn(_ n: SCNNode, w: Float, d: Float, accent: UInt32, _ r: inout PKRand) {
        let steel = PK.g(.brushedSteel)
        let body = PK.m(0xE8E8EC, 0.4)
        // desk
        n.pkBox(1.7, 0.98, 0.7, body, 0.45, 0, 0.08, r: 0.02)
        n.pkBox(1.78, 0.05, 0.78, PK.g(.tileDark), 0.45, 0.98, 0.08)
        n.pkBox(1.7, 0.16, 0.02, PK.glow(accent, 0.9), 0.45, 0.5, -0.285)
        n.pkBox(0.5, 0.03, 0.4, PK.g(.plasticBlack), 0.0, 1.03, 0.12)
        let g = n.pkGroup(0.0, 1.06, 0.2)
        g.pkBox(0.46, 0.3, 0.03, PK.g(.plasticBlack), 0, 0.02, 0.02)
        g.pkPlane(0.42, 0.26, PK.screen(3, 4, accent), 0, 0.17, 0)
        g.eulerAngles = SCNVector3(-0.2, 0, 0)
        n.pkBox(0.3, 0.12, 0.25, PK.m(0xF4F4F4, 0.5), 0.85, 1.03, 0.1)         // printer
        n.pkBox(0.14, 0.02, 0.1, PK.g(.paper), 0.85, 1.15, 0.05)
        // bag belt + scale
        n.pkBox(0.8, 0.3, 1.5, PK.g(.blackMetal), -0.95, 0.0, 0.0)
        n.pkBox(0.7, 0.03, 1.46, PK.g(.rubber), -0.95, 0.3, 0.0)
        for sx: Float in [-1, 1] { n.pkBox(0.04, 0.08, 1.5, steel, -0.95 + sx * 0.4, 0.3, 0) }
        n.pkBox(0.3, 0.12, 0.2, PK.g(.plasticBlack), -0.35, 0.9, -0.5)
        n.pkPlane(0.26, 0.08, PK.sign("23.5 KG", bg: 0x101418, fg: 0x3DDC84, w: 160, h: 48), -0.35, 1.0, -0.605)
        if r.f() < 0.6 {
            let col = r.pick(luggage)
            n.pkBox(0.6, 0.42, 0.3, PK.m(col, 0.6), -0.95, 0.33, -0.2, ry: 0.15)
            n.pkBox(0.2, 0.03, 0.03, PK.g(.chrome), -0.95, 0.75, -0.2)
        }
        // overhead pylon with the airline color
        n.pkBox(0.1, 1.2, 0.1, PK.g(.blackMetal), 1.2, 1.0, 0.3)
        n.pkBox(0.7, 0.3, 0.06, PK.m(accent, 0.4), 1.2, 2.15, 0.3)
    }

    // MARK: TSA

    static func scanner(_ n: SCNNode, w: Float, d: Float, _ r: inout PKRand) {
        let steel = PK.g(.brushedSteel)
        let dark = PK.m(0x2E3238, 0.45)
        // input + exit roller beds
        for (z0, len) in [(Float(-2.0), Float(1.25)), (Float(0.85), Float(1.15))] {
            n.pkBox(w - 0.1, 0.1, len, dark, 0, 0.72, z0 + len / 2)
            n.pkBox(w - 0.2, 0.03, len - 0.05, steel, 0, 0.82, z0 + len / 2)
            for sx: Float in [-1, 1] { for sz: Float in [0.1, 0.9] { n.pkBox(0.05, 0.72, 0.05, dark, sx * (w / 2 - 0.1), 0, z0 + len * sz) } }
        }
        // the tunnel
        n.pkBox(w, 1.05, 1.5, PK.m(0x3A4048, 0.4), 0, 0.5, -0.0)
        n.pkBox(w + 0.04, 0.12, 1.54, PK.m(0x1E5FBF, 0.35), 0, 1.5, 0)
        n.pkBox(w - 0.1, 0.5, 0.05, PK.g(.rubber), 0, 0.88, -0.78)
        n.pkBox(w - 0.1, 0.5, 0.05, PK.g(.rubber), 0, 0.88, 0.78)
        n.pkBox(0.06, 0.06, 0.02, PK.glow(0xFF3B30, 1.2), w / 2 - 0.12, 1.45, -0.77)
        // monitor on the tunnel
        let g = n.pkGroup(-0.15, 1.62, -0.1)
        g.pkBox(0.5, 0.36, 0.04, PK.g(.plasticBlack), 0, 0.0, 0.02)
        g.pkPlane(0.46, 0.32, PK.screen(2, 5, 0x2A6A3A), 0, 0.18, 0)
        g.eulerAngles = SCNVector3(-0.25, 0.4, 0)
        // grey bins + a bag on the input bed
        for i in 0..<3 { n.pkBox(0.62, 0.06, 0.42, PK.m(0x6E7A86, 0.6), 0, 0.85 + Float(i) * 0.07, -1.5, ry: Float(i) * 0.05) }
        n.pkBox(0.5, 0.3, 0.25, PK.m(r.pick(luggage), 0.6), 0, 0.85, -0.7, ry: 0.2)
        n.pkBox(0.34, 0.06, 0.4, PK.m(0x6E7A86, 0.6), 0, 0.85, 1.4)
        n.pkBox(0.2, 0.12, 0.2, PK.m(0x2A2A2E, 0.5), 0.05, 0.91, 1.4)
    }

    static func detector(_ n: SCNNode, w: Float, d: Float) {
        let post = PK.m(0xCFD3D8, 0.35)
        n.pkBox(w - 0.1, 0.03, d - 0.1, PK.g(.rubber), 0, 0, 0)
        for sx: Float in [-1, 1] {
            n.pkBox(0.14, 2.0, d * 0.78, post, sx * (w / 2 - 0.1), 0.03, 0, r: 0.02)
            n.pkBox(0.02, 1.5, 0.06, PK.glow(0x3DDC84, 1.0), sx * (w / 2 - 0.18), 0.4, -d * 0.3)
        }
        n.pkBox(w, 0.28, d * 0.78, post, 0, 2.03, 0, r: 0.03)
        n.pkBox(0.3, 0.1, 0.02, PK.glow(0x3DDC84, 1.2), 0, 2.15, -d * 0.39 - 0.01)
        n.pkBox(0.05, 0.1, 0.02, PK.glow(0xFF3B30, 0.9), 0.25, 2.15, -d * 0.39 - 0.01)
    }

    // MARK: baggage carousel

    static func carousel(_ n: SCNNode, w: Float, d: Float, number: Int, _ r: inout PKRand) {
        let steel = PK.g(.brushedSteel)
        let base = PK.m(0x4A4F58, 0.5, 0.3)
        let belt = PK.g(.rubber)
        let ls = w - d                                  // length of the straight part
        let rad = d / 2
        let h: Float = 0.5
        // body (stadium = box + two disks)
        n.pkBox(ls, h, d, base, 0, 0, 0)
        for sx: Float in [-1, 1] { n.pkCyl(rad, h, base, sx * ls / 2, 0, 0, seg: 18) }
        // rubber belt on top, island in the middle
        n.pkBox(ls, 0.04, d - 0.1, belt, 0, h, 0)
        for sx: Float in [-1, 1] { n.pkCyl(rad - 0.05, 0.04, belt, sx * ls / 2, h, 0, seg: 18) }
        let iw = d - 2.3
        n.pkBox(ls, 0.18, iw, steel, 0, h, 0)
        for sx: Float in [-1, 1] { n.pkCyl(iw / 2, 0.18, steel, sx * ls / 2, h, 0, seg: 14) }
        // sign post on the island
        n.pkBox(0.1, 1.8, 0.1, PK.g(.blackMetal), 0, h + 0.18, 0)
        let sg = PK.sign("CAROUSEL \(number)", bg: 0x101418, fg: 0xFFC53D, w: 384, h: 96)
        n.pkPlane(1.6, 0.4, sg, 0, h + 1.95, -0.07)
        n.pkPlane(1.6, 0.4, sg, 0, h + 1.95, 0.07, ry: .pi)
        // suitcases riding the loop
        let rc = (d / 2) - 0.58
        let per = 2 * ls + 2 * .pi * rc
        let count = 11
        let t0 = r.f() * per
        for i in 0..<count {
            let t = (t0 + per * Float(i) / Float(count) + r.range(-0.4, 0.4)).truncatingRemainder(dividingBy: per)
            var x: Float, z: Float, yaw: Float
            if t < ls { x = -ls / 2 + t; z = rc; yaw = 0 }
            else if t < ls + .pi * rc {
                let a = (t - ls) / rc
                x = ls / 2 + sin(a) * rc; z = cos(a) * rc; yaw = -a
            } else if t < 2 * ls + .pi * rc { x = ls / 2 - (t - ls - .pi * rc); z = -rc; yaw = .pi }
            else {
                let a = (t - 2 * ls - .pi * rc) / rc
                x = -ls / 2 - sin(a) * rc; z = -cos(a) * rc; yaw = .pi - a
            }
            let col = r.pick(luggage)
            let sw = r.range(0.5, 0.85), sh = r.range(0.3, 0.55), sd = r.range(0.22, 0.34)
            let g = n.pkGroup(x, h + 0.04, z, ry: yaw)
            g.pkBox(sw, sh, sd, PK.m(col, 0.55), 0, 0, 0, r: 0.03)
            g.pkBox(sw * 0.9, 0.03, sd + 0.02, PK.m(PK.shade(col, 0.6), 0.5), 0, sh * 0.5, 0)
            g.pkBox(0.14, 0.05, 0.04, PK.g(.blackMetal), 0, sh, 0)
            if r.f() < 0.3 { g.pkBox(0.06, 0.06, sd + 0.04, PK.m(0xFF2D55, 0.6), sw * 0.3, sh * 0.6, 0) }   // ribbon
        }
        // entry curtain stub on the far end
        n.pkBox(0.1, 1.3, d - 0.4, PK.g(.rubber), -w / 2 - 0.1, h, 0)
    }

    // MARK: gate desk

    static func gateDesk(_ n: SCNNode, w: Float, d: Float, gate: Int, _ r: inout PKRand) {
        let steel = PK.g(.brushedSteel)
        n.pkBox(w, 1.0, d * 0.8, PK.m(0x2A3140, 0.4), 0, 0, 0, r: 0.03)
        n.pkBox(w + 0.06, 0.06, d * 0.85, PK.g(.tileWhite), 0, 1.0, 0)
        n.pkBox(w - 0.2, 0.1, 0.02, PK.glow(0xF2C230, 0.9), 0, 0.2, -d * 0.4 - 0.01)
        for sx: Float in [-1, 1] {
            let g = n.pkGroup(sx * 0.9, 1.06, 0.05)
            g.pkBox(0.46, 0.3, 0.03, PK.g(.plasticBlack), 0, 0.02, 0.02)
            g.pkPlane(0.42, 0.26, PK.screen(3, 2 + (sx > 0 ? 1 : 0), 0x2A6A9A), 0, 0.17, 0)
            g.eulerAngles = SCNVector3(-0.2, 0, 0)
        }
        n.pkBox(0.03, 0.4, 0.03, steel, 1.7, 1.06, 0.1)
        n.pkSph(0.04, PK.g(.blackMetal), 1.7, 1.48, 0.1, seg: 6)
        // little podium sign: GATE + DELAYED
        n.pkBox(0.06, 0.75, 0.06, PK.g(.blackMetal), -1.7, 1.06, -0.1)
        n.pkPlane(1.05, 0.5, PK.sign("GATE A\(gate)\nDELAYED", bg: 0x101418, fg: 0xFFB300, w: 320, h: 160), -1.7, 2.0, -0.14)
        n.pkBox(0.34, 0.03, 0.22, PK.m(0xF4F4F4, 0.8), 0.0, 1.06, -0.15)
    }

    // MARK: magazine rack

    static func magazines(_ n: SCNNode, w: Float, d: Float, h: Float, _ r: inout PKRand) {
        let wood = PK.m(0x4A3A2A, 0.55)
        n.pkBox(w, h, d, wood, 0, 0, 0, r: 0.02)
        let rows = max(2, Int((h - 0.3) / 0.42))
        let cols = max(2, Int(w / 0.24))
        for side: Float in [-1, 1] {
            if side > 0 && d < 0.7 { continue }
            for rr in 0..<rows {
                let y = 0.3 + Float(rr) * 0.4
                n.pkBox(w - 0.04, 0.03, 0.1, PK.g(.brushedSteel), 0, y - 0.01, side * (d / 2 + 0.04))
                for c in 0..<cols {
                    let x = -w / 2 + (Float(c) + 0.5) * w / Float(cols)
                    n.pkBox(w / Float(cols) - 0.03, 0.3, 0.015, PK.m(r.pick(PK.product + PK.candy), 0.4), x, y, side * (d / 2 + 0.03), rx: side * -0.12)
                }
            }
        }
        n.pkBox(w, 0.16, 0.03, PK.m(0xE53935, 0.4), 0, h - 0.18, -d / 2 - 0.02)
    }
}
