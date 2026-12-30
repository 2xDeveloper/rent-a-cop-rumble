import SceneKit
import UIKit

// Routes map-specific props to that map's builders. nil = not handled here.

enum PropsMaps {
    static func fixture(_ f: Fixture, w: Float, d: Float, accent: UInt32, store: StoreKind, storeVariant: UInt8, seed: UInt32) -> SCNNode? {
        PropsSupermarket.fixture(f, w: w, d: d, accent: accent, store: store, storeVariant: storeVariant, seed: seed)
            ?? PropsAirport.fixture(f, w: w, d: d, accent: accent, store: store, storeVariant: storeVariant, seed: seed)
    }
    static func decor(_ d: Decor) -> SCNNode? {
        PropsSupermarket.decor(d) ?? PropsAirport.decor(d)
    }
    /// Map-wide extra geometry (signage, structure, exterior) added under the props node.
    static func extras(mall: Mall, quality: GraphicsQuality) -> SCNNode? {
        switch mall.kind {
        case .mall: return nil
        case .supermarket: return PropsSupermarket.extras(mall: mall, quality: quality)
        case .airport: return PropsAirport.extras(mall: mall, quality: quality)
        }
    }
}
