import SceneKit
import UIKit

// Airport decor models: departure/arrival boards, luggage carts, free-standing seat rows, palms, queue stanchions,
// parked airliners and jet bridges. Local frame: centered on the decor position, floor y = 0, front faces -z.

enum PADecor {
    static let tailColors: [UInt32] = [0x1E5FBF, 0xD32F2F, 0xF2C230, 0x2E7D32]

    static func build(_ d: Decor) -> SCNNode? {
        let n = SCNNode()
        var r = PKRand(d.seed &+ 31)
        switch d.kind {
        case .flightBoard: board(n, width: d.size.x, ceiling: d.size.y, label: d.label)
        case .luggageCart: cart(n, &r)
        case .seatRow: PAFix.seatRow(n, count: max(2, Int(d.size.x / 0.58)), width: d.size.x, &r)
        case .palm: palm(n, d.size.x, &r)
        case .stanchions: stanchions(n, w: d.size.x, d: d.size.y)
        case .plane: plane(n, tail: tailColors[(Int(d.label) ?? 0) / 2 % tailColors.count])
        case .jetBridge: bridge(n, width: d.size.x, length: d.size.y)
        default: return nil
        }
        return n
    }

    // MARK: flight information board (hangs from the ceiling; size.y = ceiling height above the floor)

    static func boardMaterial(_ label: String) -> SCNMaterial {
        let key = "fids|\(label)"
        if let m = PK.texCache[key] { return m }
        let w = PK.low ? 320 : 640, h = PK.low ? 160 : 320
        let fmt = UIGraphicsImageRendererFormat()
        fmt.scale = 1
        fmt.opaque = true
        let dep = label == "DEPARTURES"
        let dest = dep ? ["ORLANDO", "LAS VEGAS", "NEW YORK", "MIAMI", "DENVER", "CANCUN", "SEATTLE"]
                       : ["PORTLAND", "CHICAGO", "BOSTON", "DALLAS", "TAMPA", "PHOENIX", "NEWARK"]
        let times = ["6:40", "7:15", "7:15", "8:05", "9:30", "9:30", "10:10"]
        let stat = ["DELAYED", "DELAYED", "DELAYED", "ALSO DELAYED", "DELAYED", "SEE AGENT", "DELAYED"]
        let img = UIGraphicsImageRenderer(size: CGSize(width: w, height: h), format: fmt).image { ctx in
            let c = ctx.cgContext
            let s = CGFloat(w) / 640
            uiColor(0x07122A).setFill(); c.fill(CGRect(x: 0, y: 0, width: w, height: h))
            uiColor(0x103A7A).setFill(); c.fill(CGRect(x: 0, y: 0, width: w, height: Int(52 * s)))
            func text(_ t: String, _ x: CGFloat, _ y: CGFloat, _ size: CGFloat, _ col: UInt32) {
                let a: [NSAttributedString.Key: Any] = [.font: UIFont.monospacedSystemFont(ofSize: size * s, weight: .heavy), .foregroundColor: uiColor(col)]
                (t as NSString).draw(at: CGPoint(x: x * s, y: y * s), withAttributes: a)
            }
            text(label, 16, 8, 34, 0xFFC53D)
            text("DELAYED INTERNATIONAL", 300, 16, 18, 0xBFD4FF)
            for i in 0..<7 {
                let y = CGFloat(62 + i * 36)
                if i % 2 == 0 { uiColor(0x0D1D40).setFill(); c.fill(CGRect(x: 0, y: y * s - 2 * s, width: CGFloat(w), height: 34 * s)) }
                text(times[i], 16, y, 24, 0xFFFFFF)
                text(dest[i], 120, y, 24, 0xFFFFFF)
                text(String(format: "DL %03d", 120 + i * 37), 360, y, 22, 0x9FB6E8)
                text(stat[i], 480, y + 2, 20, i % 3 == 1 ? 0xFF6A5A : 0xFFB300)
            }
        }
        let m = SCNMaterial()
        m.lightingModel = .constant
        m.diffuse.contents = img
        m.emission.contents = img
        m.emission.intensity = 0.95
        PK.texCache[key] = m
        return m
    }

    static func board(_ n: SCNNode, width w: Float, ceiling: Float, label: String) {
        let h = w * 0.5
        let rod = min(2.4, ceiling * 0.25)
        let y0 = ceiling - rod - h
        let dk = PK.g(.blackMetal)
        let mat = boardMaterial(label)
        n.pkBox(w + 0.12, h + 0.12, 0.2, dk, 0, y0, 0, r: 0.02)
        n.pkPlane(w, h, mat, 0, y0 + h / 2, -0.106)
        n.pkPlane(w, h, mat, 0, y0 + h / 2, 0.106, ry: .pi)
        for sx: Float in [-1, 1] { n.pkCyl(0.035, rod + 0.05, dk, sx * (w / 2 - 0.3), y0 + h, 0, seg: 6) }
        n.pkBox(w * 0.9, 0.04, 0.2, PK.glow(0xBFD4FF, 0.5), 0, y0 - 0.03, 0)
    }

    // MARK: luggage cart

    static func cart(_ n: SCNNode, _ r: inout PKRand) {
        let ch = PK.g(.chrome), dk = PK.g(.blackMetal)
        n.pkBox(1.05, 0.04, 0.6, ch, 0, 0.2, 0)
        n.pkBox(1.05, 0.03, 0.04, ch, 0, 0.5, 0.28)
        n.pkBox(1.0, 0.03, 0.03, ch, 0, 0.96, 0.3)
        for sx: Float in [-1, 1] {
            n.pkBox(0.03, 0.78, 0.03, ch, sx * 0.5, 0.2, 0.3)
            n.pkBox(0.03, 0.2, 0.55, ch, sx * 0.5, 0.0, 0.0)
            for sz: Float in [-1, 1] { n.pkCyl(0.06, 0.04, dk, sx * 0.5, 0.02, sz * 0.24, rz: .pi / 2, seg: 8) }
        }
        let cols = PAFix.luggage
        n.pkBox(0.7, 0.45, 0.28, PK.m(r.pick(cols), 0.55), -0.1, 0.24, -0.05, r: 0.02)
        n.pkBox(0.5, 0.35, 0.26, PK.m(r.pick(cols), 0.55), 0.3, 0.24, -0.05, ry: 0.1)
        if r.f() < 0.7 { n.pkBox(0.55, 0.32, 0.24, PK.m(r.pick(cols), 0.55), 0.0, 0.69, -0.05, ry: -0.1) }
    }

    // MARK: palm

    static func palm(_ n: SCNNode, _ dia: Float, _ r: inout PKRand) {
        let rad = dia / 2 * 0.92
        n.pkCyl(rad, 0.62, PK.m(0xD8D2C4, 0.6), 0, 0, 0)
        n.pkCyl(rad + 0.04, 0.06, PK.m(0xC4BDAD, 0.6), 0, 0.6, 0)
        n.pkCyl(rad - 0.05, 0.04, PK.g(.soil), 0, 0.62, 0)
        let bark = PK.m(0x7A5A3A, 0.9)
        var x: Float = 0
        var y: Float = 0.64
        for i in 0..<5 {
            let seg: Float = 0.62
            n.pkCyl(0.12 - Float(i) * 0.012, seg, bark, x, y, 0, seg: 8)
            y += seg - 0.04
            x += 0.07
        }
        let green = [PK.m(0x2F7A34, 0.8), PK.m(0x3E8E3A, 0.8)]
        for k in 0..<9 {
            let a = Float(k) * (2 * .pi / 9) + r.range(0, 0.3)
            let g = n.pkGroup(x, y, 0, ry: a)
            g.pkBox(1.5, 0.035, 0.34, green[k % 2], 0.75, 0, 0, rz: -0.5)
            g.pkBox(0.7, 0.03, 0.2, green[(k + 1) % 2], 1.55, -0.42, 0, rz: -0.9)
        }
        for k in 0..<3 { n.pkSph(0.09, PK.m(0x5A3B1E, 0.8), x + 0.12 * cos(Float(k) * 2.1), y - 0.12, 0.12 * sin(Float(k) * 2.1), seg: 6) }
    }

    // MARK: queue stanchions (serpentine), centered, size = footprint

    static func stanchions(_ n: SCNNode, w: Float, d: Float) {
        let post = PK.g(.chrome)
        let belt = PK.m(0x1E3A8A, 0.6)
        let pitch: Float = 1.2
        let cols = max(2, Int(w / pitch) + 1)
        let lanes = max(2, Int(d / 1.05) + 1)
        let sx = w / Float(cols - 1)
        let sz = d / Float(lanes - 1)
        for j in 0..<lanes {
            let z = -d / 2 + Float(j) * sz
            for i in 0..<cols {
                let x = -w / 2 + Float(i) * sx
                n.pkCyl(0.16, 0.025, PK.g(.blackMetal), x, 0, z, seg: 8)
                n.pkCyl(0.025, 0.9, post, x, 0.02, z, seg: 6)
                n.pkSph(0.045, post, x, 0.95, z, seg: 6)
                if i < cols - 1 {
                    // lane belts; alternate lanes leave the end open (the serpentine turn)
                    let skip = (j % 2 == 0 && i == cols - 2 && j < lanes - 1) || (j % 2 == 1 && i == 0)
                    if !skip { n.pkBox(sx, 0.07, 0.012, belt, x + sx / 2, 0.82, z) }
                }
            }
        }
    }

    // MARK: airliner (nose at local -z, base on the ground, fuselage center y = 5.8)

    static func plane(_ n: SCNNode, tail: UInt32) {
        let white = PK.m(0xF2F4F6, 0.3)
        let paint = PK.m(tail, 0.35)
        let dark = PK.m(0x1B2733, 0.2)
        let engine = PK.m(0x9AA2AD, 0.3, 0.5)
        let rubber = PK.g(.rubber)
        let R: Float = 2.1, cy: Float = 5.8, Lc: Float = 26
        n.pkCyl(R, Lc, white, 0, cy - Lc / 2, 0, rx: .pi / 2, seg: 16)
        n.pkSph(R, white, 0, cy, -Lc / 2, sz: 2.3, seg: 14)
        let tailCone = n.pkCone(0.45, R, 9, white, 0, cy - 4.5, Lc / 2 + 4.5, seg: 16)
        tailCone.eulerAngles = SCNVector3(Float.pi / 2 - 0.1, 0, 0)
        // livery: window band, cheat line, cockpit
        for sx: Float in [-1, 1] {
            n.pkBox(0.03, 0.36, 22, dark, sx * (R - 0.005), cy + 0.55, 0)
            n.pkBox(0.03, 0.22, 25, paint, sx * (R - 0.003), cy - 0.05, 0.5)
        }
        n.pkBox(1.5, 0.45, 0.5, dark, 0, cy + 1.05, -Lc / 2 - 3.9, rx: 0.45)
        n.pkBox(0.05, 1.8, 1.0, PK.m(0x3A3F48, 0.5), -R + 0.02, cy - 0.9, -12)       // door (left side)
        // wings (low, swept) + engines
        for sx: Float in [-1, 1] {
            n.pkBox(15, 0.32, 4.6, white, sx * 9.2, cy - 1.15, 2.5, ry: -sx * 0.5, rz: sx * 0.06)
            n.pkBox(0.3, 1.2, 1.8, paint, sx * 16.3, cy - 0.5, 7.8, ry: -sx * 0.4)             // winglet
            n.pkCyl(0.95, 3.8, engine, sx * 6.4, cy - 2.65, -1.7 + 1.9, rx: .pi / 2, seg: 14)
            n.pkCyl(0.8, 0.5, dark, sx * 6.4, cy - 2.65, -1.7 - 0.1, rx: .pi / 2, seg: 12)
            n.pkBox(0.3, 0.9, 2.2, white, sx * 6.4, cy - 1.8, 0.4)
            // stabilizers
            n.pkBox(6, 0.22, 2.6, white, sx * 3.6, cy + 1.0, Lc / 2 + 6.2, ry: -sx * 0.5)
        }
        n.pkBox(0.3, 6.2, 5.2, paint, 0, cy + 1.2, Lc / 2 + 4.8, rx: 0.38)
        // landing gear
        func gear(_ x: Float, _ z: Float, _ twin: Bool) {
            n.pkCyl(0.12, cy - R, PK.g(.chrome), x, 0.5, z, seg: 6)
            for k in twin ? [Float(-0.32), 0.32] : [0] { n.pkCyl(0.5, 0.34, rubber, x + k, 0.0, z, rz: .pi / 2, seg: 12) }
        }
        gear(0, -12.5, true)
        gear(-3.0, 3.0, true)
        gear(3.0, 3.0, true)
    }

    // MARK: jet bridge (decor sits on the L2 window line, y = 0 is the L2 floor, runs toward -z; ground at y = -6)

    static func bridge(_ n: SCNNode, width w: Float, length L: Float) {
        let body = PK.m(0xE3E7EC, 0.4)
        let frame = PK.m(0x39404A, 0.45, 0.3)
        let glass = PK.m(0x1B2733, 0.1, 0.4)
        let rub = PK.g(.rubber)
        let y0: Float = -0.35
        // rotunda against the glass + two telescoping tunnel sections
        n.pkBox(w + 0.5, 3.0, 1.6, body, 0, y0, -0.8, r: 0.02)
        let l1 = (L - 1.6) * 0.55, l2 = (L - 1.6) * 0.55
        n.pkBox(w, 2.7, l1, body, 0, y0 + 0.05, -1.6 - l1 / 2)
        n.pkBox(w - 0.4, 2.5, l2, frame, 0, y0 + 0.1, -1.6 - l1 + 0.2 - l2 / 2)
        for sx: Float in [-1, 1] {
            n.pkBox(0.03, 0.9, l1 - 0.4, glass, sx * (w / 2 + 0.005), y0 + 1.1, -1.6 - l1 / 2)
        }
        // cab with a rubber bumper
        n.pkBox(w + 0.5, 3.0, 2.6, body, 0, y0, -L - 0.9, r: 0.03)
        n.pkBox(w + 0.3, 2.7, 0.3, rub, 0, y0 + 0.1, -L - 2.25)
        for sx: Float in [-1, 1] { n.pkBox(0.03, 1.0, 1.8, glass, sx * (w / 2 + 0.26), y0 + 1.1, -L - 0.9) }
        n.pkBox(w + 0.4, 0.12, 2.6, PK.glow(0xFFC53D, 0.6), 0, y0 + 3.0, -L - 0.9)
        // support column + wheels down to the apron (ground = -6)
        let sz = -L + 0.6
        n.pkBox(0.45, 5.7 - 0.0, 0.45, frame, 0, -6.0, sz)
        n.pkBox(2.3, 0.2, 0.5, frame, 0, -6.0 + 0.5, sz)
        for sx: Float in [-1, 1] { n.pkCyl(0.4, 0.3, rub, sx * 1.0, -6.0, sz, rz: .pi / 2, seg: 12) }
        n.pkBox(w - 0.3, 0.15, 0.9, glass, 0, y0 + 2.4, -0.2)
    }
}
