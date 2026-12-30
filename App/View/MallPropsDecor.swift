import SceneKit
import UIKit

// Procedural models for DecorKind (benches, planters, trees, kiosks, vending, carousel, play area, cars...).
// Local frame: centered on the decor position, floor at y = 0, front faces local -z.

enum PKDecor {
    static let carColors: [UInt32] = [0xB71C1C, 0x1E3A8A, 0xE0E0E0, 0x222222, 0x6B7280, 0xF2C230, 0x2E7D32, 0x8B5E34]
    static var carProtos: [Int: SCNNode] = [:]

    static func build(_ d: Decor, accentHint: UInt32 = 0) -> SCNNode? {
        if let m = PropsMaps.decor(d) { return m }
        let n = SCNNode()
        var r = PKRand(d.seed &+ 11)
        switch d.kind {
        case .bench: bench(n, d.size.x)
        case .planter: planter(n, d.size.x, &r)
        case .tree: tree(n, d.size.x, &r)
        case .trash: trash(n)
        case .kiosk:
            if d.label == "DIRECTORY" { directory(n, d.size.x, d.label) } else if d.label == "PHOTO" { photoBooth(n, d.size.x, d.size.y) } else { kiosk(n, d.size.x, d.size.y, d.label, &r) }
        case .vending: vending(n, d.label)
        case .atm: atm(n)
        case .directory: directory(n, d.size.x, d.label)
        case .infoDesk: infoDesk(n, d.size.x, d.label)
        case .playArea: playArea(n, d.size.x, d.size.y, &r)
        case .foodTable: foodTable(n, &r)
        case .car: return nil   // handled with prototypes
        case .lamp: lamp(n)
        case .photoBooth: photoBooth(n, d.size.x, d.size.y)
        case .carousel, .fountain, .column: return nil
        case .cartRow, .pallet, .sampleStand, .flightBoard, .luggageCart, .seatRow, .palm, .stanchions, .plane, .jetBridge: return nil   // other maps: PropsMaps.decor
        }
        return n
    }

    // MARK: street furniture

    static func bench(_ n: SCNNode, _ w: Float) {
        let wood = PK.g(.woodLight), metal = PK.g(.blackMetal)
        for i in 0..<3 { n.pkBox(w, 0.04, 0.13, wood, 0, 0.44, -0.22 + Float(i) * 0.16, r: 0.01) }
        for i in 0..<3 { n.pkBox(w, 0.13, 0.03, wood, 0, 0.58 + Float(i) * 0.16, 0.3, rx: -0.12, r: 0.01) }
        for sx: Float in [-1, 1] {
            let x = sx * (w / 2 - 0.1)
            n.pkBox(0.05, 0.44, 0.6, metal, x, 0, 0.0)
            n.pkBox(0.05, 0.05, 0.5, metal, x, 0.62, 0.05)
            n.pkBox(0.05, 0.6, 0.05, metal, x, 0.44, 0.3, rx: -0.12)
        }
    }

    static func planter(_ n: SCNNode, _ dia: Float, _ r: inout PKRand) {
        let rad = dia / 2 * 0.92
        n.pkCyl(rad, 0.62, PK.m(0xC9C2B4, 0.7), 0, 0, 0)
        n.pkCyl(rad + 0.04, 0.06, PK.m(0xB5AE9F, 0.7), 0, 0.6, 0)
        n.pkCyl(rad - 0.05, 0.04, PK.g(.soil), 0, 0.62, 0)
        let greens: [UInt32] = [0x2F7A34, 0x3E8E3A, 0x56A04A]
        for i in 0..<(PK.low ? 3 : 5) {
            let a = Float(i) * 1.26 + r.range(0, 0.5)
            let rr = r.range(0, rad * 0.45)
            n.pkSph(r.range(0.25, 0.38), PK.m(greens[i % 3], 0.8), cos(a) * rr, 0.85 + r.range(0, 0.2), sin(a) * rr, sy: 0.85, seg: 8)
        }
        if !PK.low { for _ in 0..<5 { n.pkSph(0.05, PK.m(r.pick([0xFF4D6D, 0xFFD23F, 0xFFFFFF, 0xB65CFF]), 0.6), r.range(-0.3, 0.3), r.range(0.95, 1.25), r.range(-0.3, 0.3), seg: 6) } }
    }

    static func tree(_ n: SCNNode, _ dia: Float, _ r: inout PKRand) {
        let rad = dia / 2 * 0.95
        n.pkCyl(rad, 0.55, PK.m(0x9C9689, 0.7), 0, 0, 0, seg: 16)
        n.pkCyl(rad + 0.05, 0.07, PK.m(0x857F73, 0.7), 0, 0.53, 0, seg: 16)
        n.pkCyl(rad - 0.08, 0.05, PK.g(.soil), 0, 0.56, 0, seg: 16)
        n.pkCyl(0.13, 2.7, PK.g(.bark), 0, 0.55, 0, seg: 8)
        n.pkCyl(0.07, 1.2, PK.g(.bark), 0.35, 2.4, 0, rz: -0.8, seg: 6)
        n.pkCyl(0.07, 1.1, PK.g(.bark), -0.3, 2.5, 0.1, rz: 0.7, seg: 6)
        let greens: [UInt32] = [0x2F7A34, 0x3E8E3A, 0x56A04A, 0x2A6B2E]
        let cnt = PK.low ? 4 : 7
        for i in 0..<cnt {
            let a = Float(i) * 6.28 / Float(cnt) + r.range(0, 0.4)
            let rr: Float = i == 0 ? 0 : r.range(0.5, 0.95)
            n.pkSph(r.range(0.7, 1.0), PK.m(greens[i % 4], 0.85), cos(a) * rr, 3.6 + r.range(-0.3, 0.7), sin(a) * rr, sy: 0.85, seg: 9)
        }
    }

    static func trash(_ n: SCNNode) {
        n.pkCyl(0.3, 0.9, PK.g(.brushedSteel), 0, 0, 0, seg: 12)
        n.pkCyl(0.31, 0.12, PK.m(0x2E9E4E, 0.5), 0, 0.2, 0, seg: 12)
        n.pkCyl(0.32, 0.06, PK.g(.blackMetal), 0, 0.9, 0, seg: 12)
        n.pkCyl(0.2, 0.02, PK.m(0x050505, 0.9), 0, 0.96, 0, seg: 10)
        n.pkBox(0.22, 0.1, 0.02, PK.m(0x0A0A0A, 0.9), 0, 0.72, -0.31)
    }

    static func atm(_ n: SCNNode) {
        n.pkBox(0.8, 1.9, 0.6, PK.m(0x2F3640, 0.4), 0, 0, 0, r: 0.03)
        n.pkPlane(0.5, 0.35, PK.screen(3, 4, 0x2E9E4E), 0, 1.45, -0.305)
        n.pkBox(0.5, 0.06, 0.2, PK.glow(0x3DDC84, 0.8), 0, 1.0, -0.3)
    }

    static func lamp(_ n: SCNNode) {
        n.pkCyl(0.2, 0.3, PK.g(.concrete), 0, 0, 0, seg: 10)
        n.pkCyl(0.07, 7.7, PK.m(0x30343C, 0.4, 0.6), 0, 0.3, 0, seg: 8)
        n.pkBox(0.1, 0.1, 1.0, PK.m(0x30343C, 0.4, 0.6), 0, 7.9, -0.4)
        n.pkBox(0.4, 0.12, 0.8, PK.m(0x30343C, 0.4, 0.6), 0, 7.95, -0.9)
        n.pkBox(0.34, 0.03, 0.7, PK.glow(0xFFE9B0, 1.2), 0, 7.92, -0.9)
    }

    // MARK: signage

    static let kioskColors: [String: UInt32] = ["CASE CLOSED": 0x1E88E5, "DEAD SEA-ISH": 0x00ACC1, "HELI-COPTERZ": 0xE53935, "CALENDARS 4 U": 0x7CB342]

    static func kiosk(_ n: SCNNode, _ w: Float, _ d: Float, _ label: String, _ r: inout PKRand) {
        let col = kioskColors[label] ?? 0x8E24AA
        n.pkBox(w - 0.2, 0.95, d * 0.62, PK.m(col, 0.4), 0, 0, 0, r: 0.03)
        n.pkBox(w - 0.1, 0.05, d * 0.7, PK.g(.tileWhite), 0, 0.95, 0)
        for sx: Float in [-1, 1] { for sz: Float in [-1, 1] { n.pkBox(0.07, 1.4, 0.07, PK.g(.brushedSteel), sx * (w / 2 - 0.1), 1.0, sz * (d / 2 - 0.08)) } }
        n.pkBox(w + 0.1, 0.14, d + 0.1, PK.m(PK.shade(col, 0.7), 0.4), 0, 2.4 - 0.14, 0, r: 0.03)
        n.pkBox(w - 0.3, 0.05, 0.03, PK.glow(0xFFF3E0, 0.9), 0, 2.36, d / 2 - 0.06)
        n.pkBox(w - 0.3, 0.05, 0.03, PK.glow(0xFFF3E0, 0.9), 0, 2.36, -d / 2 + 0.06)
        let sg = PK.sign(label, bg: col, w: 512, h: 112)
        n.pkPlane(w - 0.2, 0.42, sg, 0, 1.85, -d / 2 - 0.02)
        n.pkPlane(w - 0.2, 0.42, sg, 0, 1.85, d / 2 + 0.02, ry: .pi)
        n.pkBox(w - 0.3, 0.04, 0.3, PK.m(0xF4F4F4, 0.5), 0, 1.3, 0)
        let cnt = Int((w - 0.5) / 0.3)
        for i in 0..<cnt {
            let x = -w / 2 + 0.4 + Float(i) * 0.3
            for side: Float in [-1, 1] {
                let z = side * d * 0.22
                switch label {
                case "DEAD SEA-ISH":
                    n.pkCyl(0.05, 0.18, PK.m(r.pick([0xFFFFFF, 0x80DEEA, 0xE0F7FA]), 0.3), x, 0.99, z, seg: 8)
                case "CALENDARS 4 U":
                    n.pkBox(0.22, 0.3, 0.02, PK.m(r.pick(PK.product), 0.5), x, 0.99, z, rx: side * -0.25)
                case "CASE CLOSED":
                    n.pkBox(0.09, 0.17, 0.02, PK.m(r.pick(PK.product + PK.candy), 0.3), x, 0.99, z, rx: side * -0.3)
                default:
                    n.pkBox(0.2, 0.08, 0.2, PK.m(r.pick(PK.product), 0.4), x, 0.99, z)
                }
            }
        }
    }

    static func photoBooth(_ n: SCNNode, _ w: Float, _ d: Float) {
        n.pkBox(w, 2.2, d, PK.m(0x5B2C83, 0.35), 0, 0, 0, r: 0.04)
        n.pkBox(w - 0.5, 1.1, 0.04, PK.m(0xC8102E, 0.9), 0, 0.5, -d / 2 - 0.01)
        n.pkBox(w - 0.2, 0.3, 0.05, PK.m(0x1A1A1E, 0.3), 0, 1.7, -d / 2 - 0.02)
        n.pkPlane(w - 0.3, 0.26, PK.sign("PHOTO", bg: 0xFFD23F, w: 256, h: 80), 0, 1.84, -d / 2 - 0.06)
        for sx: Float in [-1, 1] { n.pkBox(0.04, 1.0, 0.04, PK.glow(0xFFF3E0, 0.9), sx * (w / 2 - 0.1), 0.5, -d / 2 - 0.05) }
        n.pkBox(0.14, 0.2, 0.05, PK.g(.plasticBlack), w / 2 - 0.2, 1.1, -d / 2 - 0.03)
    }

    static func directory(_ n: SCNNode, _ w: Float, _ label: String) {
        n.pkBox(w, 0.08, 0.4, PK.g(.blackMetal), 0, 0, 0)
        n.pkBox(w, 2.1, 0.12, PK.m(0x23272E, 0.4), 0, 0.08, 0, r: 0.02)
        for side in 0..<2 {
            let ry: Float = side == 0 ? 0 : .pi
            let z: Float = (side == 0 ? -1 : 1) * 0.07
            n.pkPlane(w - 0.12, 0.3, PK.sign("DIRECTORY", bg: 0x1E5FBF, w: 256, h: 70), 0, 2.0, z, ry: ry)
            n.pkPlane(w - 0.12, 1.55, PK.screen(3, 7, 0x1E5FBF), 0, 1.05, z, ry: ry)
        }
    }

    static func vendingFace(_ label: String, _ base: UInt32) -> SCNMaterial {
        let key = "vf|\(label)|\(base)"
        if let m = PK.texCache[key] { return m }
        var rnd = PKRand(UInt32(label.count) &+ base)
        let fmt = UIGraphicsImageRendererFormat()
        fmt.scale = 1
        fmt.opaque = true
        let w = 128, h = 256
        let img = UIGraphicsImageRenderer(size: CGSize(width: w, height: h), format: fmt).image { ctx in
            let c = ctx.cgContext
            uiColor(0x101418).setFill(); c.fill(CGRect(x: 0, y: 0, width: w, height: h))
            uiColor(base).setFill(); c.fill(CGRect(x: 0, y: 0, width: w, height: 44))
            let attrs: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: 26, weight: .heavy), .foregroundColor: UIColor.white]
            (label as NSString).draw(at: CGPoint(x: 10, y: 8), withAttributes: attrs)
            for row in 0..<4 {
                for col in 0..<4 {
                    uiColor(0x2A3038).setFill(); c.fill(CGRect(x: 8 + col * 28, y: 54 + row * 42, width: 25, height: 34))
                    uiColor(rnd.pick(PK.product + PK.candy)).setFill()
                    c.fill(CGRect(x: 11 + col * 28, y: 60 + row * 42, width: 19, height: 24))
                }
            }
            uiColor(0xFFD23F).setFill(); c.fill(CGRect(x: 8, y: 224, width: 112, height: 6))
        }
        let m = SCNMaterial()
        m.lightingModel = .constant
        m.diffuse.contents = img
        m.emission.contents = img
        m.emission.intensity = 0.75
        PK.texCache[key] = m
        return m
    }

    static func vending(_ n: SCNNode, _ label: String) {
        let base: UInt32 = label == "SNACKS" ? 0x1E5FBF : 0xD32F2F
        n.pkBox(1.0, 1.95, 0.8, PK.m(PK.shade(base, 0.6), 0.35), 0, 0, 0, r: 0.03)
        n.pkPlane(0.72, 1.45, vendingFace(label, base), -0.1, 1.15, -0.405)
        n.pkBox(0.16, 0.9, 0.03, PK.m(0x2A2A30, 0.4), 0.38, 0.9, -0.405)
        n.pkBox(0.1, 0.08, 0.02, PK.glow(0x3DDC84, 0.9), 0.38, 1.55, -0.425)
        n.pkBox(0.6, 0.24, 0.04, PK.m(0x0A0A0A, 0.6), -0.1, 0.12, -0.4)
    }

    static func infoDesk(_ n: SCNNode, _ dia: Float, _ label: String) {
        let rad = dia / 2
        n.pkCyl(rad - 0.05, 1.0, PK.m(0xF2F2F4, 0.35), 0, 0, 0, seg: 28)
        n.pkCyl(rad - 0.03, 0.12, PK.m(0x1E5FBF, 0.35), 0, 0.2, 0, seg: 28)
        n.pkCyl(rad + 0.05, 0.07, PK.g(.marble), 0, 1.0, 0, seg: 28)
        n.pkCyl(0.05, 1.8, PK.g(.chrome), 0, 1.0, 0, seg: 8)
        let sg = PK.sign("INFO", bg: 0x1E5FBF, w: 256, h: 110, border: true)
        n.pkPlane(1.3, 0.56, sg, 0, 2.95, -0.04)
        n.pkPlane(1.3, 0.56, sg, 0, 2.95, 0.04, ry: .pi)
        n.pkBox(0.5, 0.32, 0.03, PK.g(.plasticBlack), 0.5, 1.12, 0.5, r: 0.01)
        n.pkPlane(0.46, 0.28, PK.screen(3, 5, 0x1E5FBF), 0.5, 1.28, 0.48, ry: .pi)
        n.pkCyl(0.05, 0.04, PK.g(.gold), -0.5, 1.07, -0.4, seg: 10)
        for i in 0..<4 { n.pkBox(0.12, 0.18, 0.03, PK.m(PK.product[i + 2], 0.5), -0.3 + Float(i) * 0.14, 1.07, 0.55, rx: -0.2) }
        n.pkPlane(0.5, 0.12, PK.sign("LOST KIDS? ASK US", bg: 0xFFFFFF, w: 256, h: 50), 0, 0.5, -rad + 0.04)
    }

    // MARK: kids play area

    static func playArea(_ n: SCNNode, _ w: Float, _ d: Float, _ r: inout PKRand) {
        n.pkFloorPlane(w, d, PK.g(.rubberPlay), 0, 0.02, 0)
        let cols: [UInt32] = [0xE53935, 0xFDD835, 0x43A047, 0x1E88E5, 0xFB8C00, 0x8E24AA]
        var ci = 0
        func foam(_ col: UInt32) -> SCNMaterial { PK.m(col, 0.85) }
        for sx: Float in [-1, 1] {
            var z = -d / 2 + 0.3
            while z < d / 2 {
                n.pkBox(0.3, 0.55, 0.6, foam(cols[ci % 6]), sx * (w / 2 - 0.15), 0.02, z, r: 0.08)
                z += 0.62
                ci += 1
            }
        }
        var x = -w / 2 + 0.3
        while x < w / 2 - 0.1 {
            n.pkBox(0.6, 0.55, 0.3, foam(cols[ci % 6]), x, 0.02, d / 2 - 0.15, r: 0.08)
            if abs(x) > 1.0 { n.pkBox(0.6, 0.55, 0.3, foam(cols[(ci + 3) % 6]), x, 0.02, -d / 2 + 0.15, r: 0.08) }
            x += 0.62
            ci += 1
        }
        n.pkBox(1.4, 0.45, 1.4, foam(0x1E88E5), -2.0, 0.02, 0.3, r: 0.12)
        n.pkBox(1.1, 0.45, 1.1, foam(0xFDD835), -2.0, 0.47, 0.3, r: 0.12)
        n.pkBox(0.8, 0.3, 0.8, foam(0xE53935), -2.0, 0.92, 0.3, r: 0.1)
        n.pkBox(0.9, 0.12, 2.0, foam(0x43A047), -0.7, 0.35, 0.8, rx: 0.5, r: 0.04)
        n.pkCyl(0.55, 0.5, foam(0xFB8C00), 1.6, 0.02, -1.4, seg: 18)
        n.pkCyl(0.4, 0.25, foam(0xFDD835), 1.6, 0.52, -1.4, seg: 18)
        n.pkTorus(0.55, 0.16, foam(0x8E24AA), 0.2, 0.55, -1.4, rx: .pi / 2)
        n.pkCyl(1.15, 0.28, foam(0xFDD835), 1.4, 0.02, 1.1, seg: 20)
        let balls = PK.low ? 14 : 42
        for _ in 0..<balls {
            let a = r.range(0, 6.28), rr = sqrt(r.f()) * 1.0
            n.pkSph(0.1, PK.m(cols[r.i(6)], 0.4), 1.4 + cos(a) * rr, 0.36, 1.1 + sin(a) * rr, seg: 7)
        }
        n.pkPlane(1.6, 0.4, PK.sign("KIDS ZONE", bg: 0xFDD835, w: 256, h: 70), 0, 1.45, -d / 2 + 0.2)
        n.pkBox(0.04, 1.3, 0.04, PK.g(.chrome), -0.7, 0.02, -d / 2 + 0.2)
        n.pkBox(0.04, 1.3, 0.04, PK.g(.chrome), 0.7, 0.02, -d / 2 + 0.2)
    }

    static func foodTable(_ n: SCNNode, _ r: inout PKRand) {
        let top = r.pick([0xF2F2F2, 0xFFB74D, 0x4DB6AC, 0xE57373])
        n.pkCyl(0.6, 0.04, PK.m(UInt32(top), 0.35), 0, 0.71, 0, seg: 20)
        n.pkCyl(0.05, 0.71, PK.g(.brushedSteel), 0, 0, 0, seg: 8)
        n.pkCyl(0.3, 0.03, PK.g(.blackMetal), 0, 0, 0, seg: 14)
        if r.f() < 0.45 {
            n.pkBox(0.4, 0.015, 0.3, PK.m(0xE53935, 0.5), r.range(-0.15, 0.15), 0.75, r.range(-0.15, 0.15))
            n.pkCyl(0.04, 0.11, PK.m(0xFFFFFF, 0.5), 0.15, 0.765, 0.1, seg: 8)
            n.pkCyl(0.09, 0.02, PK.m(0xF2C230, 0.6), -0.05, 0.765, 0.0, seg: 10)
        }
    }

    // MARK: cars

    static func car(colorIdx: Int, type: Int) -> SCNNode {
        let key = colorIdx * 10 + type
        if let c = carProtos[key] { return c.clone() }
        let n = SCNNode()
        let paint = PK.m(carColors[colorIdx % carColors.count], 0.25, 0.5)
        let glass = PK.m(0x1B2733, 0.1, 0.4)
        let dark = PK.g(.plasticBlack)
        n.pkBox(1.82, 0.5, 4.3, paint, 0, 0.3, 0, r: 0.1)
        let cabLen: Float = type == 2 ? 2.7 : (type == 1 ? 2.2 : 1.9)
        let cabZ: Float = type == 2 ? 0.55 : 0.35
        let cabH: Float = type == 2 ? 0.62 : 0.5
        n.pkBox(1.62, 0.04, cabLen, glass, 0, 0.8, cabZ)
        n.pkBox(1.58, cabH - 0.06, cabLen - 0.2, glass, 0, 0.8, cabZ, r: 0.06)
        n.pkBox(1.56, 0.07, cabLen - 0.1, paint, 0, 0.8 + cabH - 0.06, cabZ, r: 0.03)
        for sz: Float in [-1, 1] { for sx: Float in [-1, 1] { n.pkBox(0.06, cabH - 0.04, 0.07, paint, sx * 0.78, 0.8, cabZ + sz * (cabLen / 2 - 0.05)) } }
        for sx: Float in [-1, 1] {
            for sz: Float in [-1, 1] {
                n.pkCyl(0.34, 0.24, dark, sx * 0.9, 0.22, sz * 1.38, rz: .pi / 2, seg: 12)
                n.pkCyl(0.18, 0.26, PK.g(.chrome), sx * 0.9, 0.21, sz * 1.38, rz: .pi / 2, seg: 8)
            }
            n.pkBox(0.3, 0.12, 0.05, PK.glow(0xFFFFFF, 1), sx * 0.6, 0.6, -2.16)
            n.pkBox(0.3, 0.1, 0.05, PK.glow(0xFF2A2A, 0.8), sx * 0.62, 0.62, 2.16)
        }
        n.pkBox(1.88, 0.16, 0.12, dark, 0, 0.2, -2.14, r: 0.04)
        n.pkBox(1.88, 0.16, 0.12, dark, 0, 0.2, 2.14, r: 0.04)
        n.pkBox(1.6, 0.04, 0.7, glass, 0, 0.8, -1.2, rx: 0.0)
        carProtos[key] = n
        return n.clone()
    }

    // MARK: carousel (animated)

    final class Carousel {
        let node = SCNNode()
        let spin = SCNNode()
        let groupA = SCNNode()
        let groupB = SCNNode()

        init() {
            node.addChildNode(spin)
            let stat = SCNNode()
            stat.pkCyl(3.9, 0.3, PK.g(.woodDark), 0, 0, 0, seg: 32)
            stat.pkTorus(3.9, 0.08, PK.g(.gold), 0, 0.3, 0)
            node.addChildNode(stat.flattenedClone())
            let s = SCNNode()
            s.pkCyl(3.7, 0.12, PK.m(0xD2C4A2, 0.4), 0, 0.3, 0, seg: 32)
            s.pkCyl(1.0, 0.05, PK.g(.gold), 0, 0.42, 0, seg: 24)
            s.pkCyl(0.55, 4.6, PK.m(0xD6CBB0, 0.3), 0, 0.3, 0, seg: 16)
            for i in 0..<5 { s.pkCyl(0.58, 0.12, PK.g(.gold), 0, 0.8 + Float(i) * 0.8, 0, seg: 16) }
            s.pkCone(0.15, 4.0, 1.2, PK.stripes(0xC8102E, 0xF8F4E8, n: 16), 0, 4.65, 0, seg: 32)
            s.pkTorus(3.95, 0.1, PK.g(.gold), 0, 4.62, 0)
            s.pkSph(0.22, PK.g(.gold), 0, 5.95, 0, seg: 12)
            let bulbs = PK.low ? 12 : 28
            for i in 0..<bulbs {
                let a = Float(i) * 2 * .pi / Float(bulbs)
                s.pkSph(0.07, PK.glow(0xFFF0B0, 1.3), cos(a) * 3.95, 4.45, sin(a) * 3.95, seg: 6)
            }
            for i in 0..<10 {
                let a = Float(i) * 2 * .pi / 10
                let rr: Float = i % 2 == 0 ? 2.5 : 3.3
                s.pkCyl(0.025, 4.2, PK.g(.chrome), cos(a) * rr, 0.35, sin(a) * rr, seg: 6)
            }
            spin.addChildNode(s.flattenedClone())
            // painted-wood whites, not paper white (a flashlight at night blew 0xF8F4E8 horses out to a white blob)
            let colors: [UInt32] = [0xD8D1C3, 0xD9B88F, 0x8A5A3A, 0x2B2B2F, 0xA9ADB5, 0xDE93B4, 0x94CDB8, 0xD8D1C3, 0xD9B88F, 0xDE93B4]
            let accents: [UInt32] = [0xC8102E, 0x1E5FBF, 0xF2C230, 0x7A1FA2, 0x2E9E4E]
            spin.addChildNode(groupA)
            spin.addChildNode(groupB)
            for i in 0..<10 {
                let a = Float(i) * 2 * .pi / 10
                let rr: Float = i % 2 == 0 ? 2.5 : 3.3
                let h = SCNNode()
                PKDecor.horse(h, color: colors[i], accent: accents[i % 5])
                let hn = h.flattenedClone()
                let holder = SCNNode()
                holder.simdPosition = V3(cos(a) * rr, 0, sin(a) * rr)
                holder.eulerAngles.y = yawOf(V2(-sin(a), cos(a)))
                holder.addChildNode(hn)
                (i % 2 == 0 ? groupA : groupB).addChildNode(holder)
            }
        }

        func update(time: Double) {
            spin.eulerAngles.y = Float(time * 0.45)
            groupA.position.y = Float(0.9 + 0.28 * sin(time * 2.2))
            groupB.position.y = Float(0.9 - 0.28 * sin(time * 2.2))
        }
    }

    static func horse(_ n: SCNNode, color: UInt32, accent: UInt32) {
        let body = PK.m(color, 0.45)
        let acc = PK.m(accent, 0.4)
        n.pkBox(0.36, 0.4, 0.9, body, 0, 0.3, 0, r: 0.12)
        n.pkBox(0.22, 0.6, 0.24, body, 0, 0.55, -0.45, rx: -0.45, r: 0.07)
        n.pkBox(0.2, 0.22, 0.38, body, 0, 1.0, -0.72, rx: -0.3, r: 0.07)
        n.pkBox(0.14, 0.12, 0.14, PK.m(0xF2B8B8, 0.5), 0, 0.98, -0.92, r: 0.04)
        n.pkBox(0.06, 0.55, 0.13, acc, 0, 0.62, -0.38, rx: -0.45, r: 0.02)
        n.pkBox(0.05, 0.1, 0.05, body, -0.07, 1.18, -0.62)
        n.pkBox(0.05, 0.1, 0.05, body, 0.07, 1.18, -0.62)
        n.pkBox(0.42, 0.07, 0.4, acc, 0, 0.7, 0.05, r: 0.03)
        for sx: Float in [-1, 1] {
            n.pkBox(0.1, 0.4, 0.1, body, sx * 0.12, 0.0, -0.32, rx: 0.0, r: 0.03)
            n.pkBox(0.1, 0.4, 0.1, body, sx * 0.12, 0.0, 0.3, r: 0.03)
        }
        n.pkBox(0.07, 0.45, 0.09, acc, 0, 0.3, 0.52, rx: 0.3, r: 0.03)
    }
}
