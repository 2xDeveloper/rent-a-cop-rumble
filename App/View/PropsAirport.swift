import SceneKit
import UIKit

// Props for the AIRPORT map: models for its FixtureKinds / DecorKinds and map-wide extras (roof structure, columns,
// hanging signs, curb canopy, tarmac equipment, skyline). Models live in PropsAirFix / PropsAirDecor / PropsAirShell.

enum PropsAirport {
    static func fixture(_ f: Fixture, w: Float, d: Float, accent: UInt32, store: StoreKind, storeVariant: UInt8, seed: UInt32) -> SCNNode? {
        _ = (store, storeVariant)
        return PAFix.build(f, w: w, d: d, accent: accent, seed: seed)
    }
    static func decor(_ d: Decor) -> SCNNode? { PADecor.build(d) }
    static func extras(mall: Mall, quality: GraphicsQuality) -> SCNNode? {
        _ = quality
        return PAExtras.build(mall: mall)
    }

    /// Soft interior fills for the shell's lighting (the mall's are at mall positions).
    static let fillSpots: [(V3, Float, UInt32)] = [
        (V3(-38, 12.5, -30), 3400, 0xFFF3E0), (V3(38, 12.5, -30), 3400, 0xFFF3E0),
        (V3(0, 12.5, 4), 3000, 0xFFF1DC), (V3(0, 5.0, -36), 1600, 0xFFF3E0),
    ]
}
