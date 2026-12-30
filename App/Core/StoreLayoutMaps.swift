import Foundation
import simd

// Routes store layouts to the map that owns the store's kind.
// nil = not handled here, StoreLayout's own rules apply.

enum StoreLayoutMaps {
    static func fixtures(for s: Store) -> [Fixture]? {
        MapSupermarket.fixtures(for: s) ?? MapAirport.fixtures(for: s)
    }
    static func browseSpots(for s: Store) -> [V2]? {
        MapSupermarket.browseSpots(for: s) ?? MapAirport.browseSpots(for: s)
    }
    static func clerkSpot(for s: Store) -> Spot?? {
        if let c = MapSupermarket.clerkSpot(for: s) { return c }
        return MapAirport.clerkSpot(for: s)
    }
}
