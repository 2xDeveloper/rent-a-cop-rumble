import SceneKit
import UIKit
import simd

// Props + decals for SceneWorld (which keeps pooling them): spent taser cartridges, training-round casings, the
// proposal ring, the sample tray, the ride-on kiddie car, a dropped taser; tire marks and muddy monster footprints.
// Simple shapes built in code.

enum SceneWorldItems {
    static func buildProp(_ k: PropKind, into s: SCNNode) {
        switch k {
        case .cartridge:
            SceneGeo.box(s, 0.035, 0.03, 0.05, MatLib.color(0xF2C230, rough: 0.5), V3(0, 0.015, 0), chamfer: 0.004)
        case .casing:
            SceneGeo.box(s, 0.01, 0.01, 0.022, MatLib.color(0xC9A13A, rough: 0.25, metal: 1), V3(0, 0.005, 0))
        case .ring:
            // open velvet box with a gold ring (incidents: the escalator proposal)
            SceneGeo.box(s, 0.06, 0.035, 0.06, MatLib.color(0x7A1030, rough: 0.9), V3(0, 0.0175, 0), chamfer: 0.006)
            let lid = SceneGeo.box(s, 0.06, 0.03, 0.008, MatLib.color(0x7A1030, rough: 0.9), V3(0, 0.05, 0.03))
            lid.eulerAngles.x = -0.5
            let ring = SceneGeo.cyl(s, 0.012, 0.006, MatLib.color(0xF2C230, rough: 0.15, metal: 1), V3(0, 0.04, 0))
            ring.eulerAngles.x = .pi / 2
            SceneGeo.box(s, 0.008, 0.008, 0.008, MatLib.emissive(0xE8F6FF, intensity: 1.6), V3(0, 0.054, 0))
        case .sampleTray:
            // a food-court sample tray: toothpicks in little paper cups (incidents: the sample bandit)
            SceneGeo.box(s, 0.36, 0.02, 0.26, MatLib.color(0xD8D8DC, rough: 0.2, metal: 1), V3(0, 0.01, 0))
            let cup = MatLib.color(0xF4F4F0, rough: 0.8)
            let food = MatLib.color(0xC9622A, rough: 0.5)
            let pick = MatLib.color(0xE8D2A0, rough: 0.8)
            for i in 0..<6 {
                let x = -0.11 + Float(i % 3) * 0.11, z = -0.06 + Float(i / 3) * 0.12
                _ = SceneGeo.cyl(s, 0.03, 0.03, cup, V3(x, 0.02, z))
                SceneGeo.box(s, 0.03, 0.02, 0.03, food, V3(x, 0.045, z), chamfer: 0.008)
                SceneGeo.box(s, 0.004, 0.06, 0.004, pick, V3(x + 0.005, 0.07, z))
            }
        case .kiddieCar:
            // little red ride-on car (incidents: the grown man driving it through the food court); faces -z
            let red = MatLib.color(0xD8343A, rough: 0.3)
            let black = MatLib.color(0x18181A, rough: 0.7)
            let yellow = MatLib.color(0xF2C230, rough: 0.4)
            SceneGeo.box(s, 0.62, 0.26, 1.15, red, V3(0, 0.27, 0), chamfer: 0.08)
            SceneGeo.box(s, 0.58, 0.2, 0.42, red, V3(0, 0.46, -0.32), chamfer: 0.07)
            SceneGeo.box(s, 0.5, 0.18, 0.05, MatLib.color(0xBFE6FF, rough: 0.05), V3(0, 0.62, -0.12))
            SceneGeo.box(s, 0.52, 0.08, 0.4, black, V3(0, 0.4, 0.22), chamfer: 0.03)
            let wheel = SceneGeo.cyl(s, 0.03, 0.02, yellow, V3(0, 0.66, -0.02))
            wheel.eulerAngles.x = 1.1
            SceneGeo.cyl(s, 0.11, 0.005, yellow, V3(0, 0.67, 0.0)).eulerAngles.x = 1.1
            for (x, z) in [(Float(-0.33), Float(-0.38)), (0.33, -0.38), (-0.33, 0.4), (0.33, 0.4)] {
                let w = SceneGeo.cyl(s, 0.13, 0.08, black, V3(x, 0.13, z))
                w.eulerAngles.z = .pi / 2
            }
            SceneGeo.box(s, 0.08, 0.06, 0.02, MatLib.emissive(0xFFF3C0, intensity: 1.2), V3(-0.2, 0.36, -0.58))
            SceneGeo.box(s, 0.08, 0.06, 0.02, MatLib.emissive(0xFFF3C0, intensity: 1.2), V3(0.2, 0.36, -0.58))
        case .taser:
            SceneGeo.box(s, 0.04, 0.09, 0.16, MatLib.color(0xF2C230, rough: 0.45), V3(0, 0.045, 0), chamfer: 0.01)
        default:
            SceneGeo.box(s, 0.1, 0.1, 0.1, MatLib.color(0x888888, rough: 0.6), V3(0, 0.05, 0))
        }
    }

    /// Pool key for decal kinds (>= 500).
    static func decalKey(_ d: DecalSnap) -> Int {
        switch d.kind {
        case .tireMark: return 500 + Int(d.seed) % 2
        case .muddyPrint: return 600 + Int(d.seed) % 2
        default: return 900
        }
    }

    static func decalMaterial(_ kind: DecalKind, variant v: Int, _ m: SCNMaterial) {
        m.lightingModel = .constant
        m.diffuse.contents = SceneTex.scorch(v)
        if kind == .muddyPrint { m.multiply.contents = UIColor(red: 0.45, green: 0.32, blue: 0.2, alpha: 1) }
    }
}
