import Foundation

// Lines for the vehicles: pop.* / bark.* for run-overs, siren, the patrol car. Merged into Lines.table (see
// Lines.swift). Keys must be unique across all Lines tables.

extension Lines {
    static let vehicleTable: [String: [String]] = [
        "pop.carHit": ["HOOD ORNAMENT", "INSURANCE CLAIM", "THAT'S A DENT", "YIELD MEANS YIELD"],
        "pop.carCoworker": ["HR WILL HEAR ABOUT THIS", "COWORKER SPEEDBUMP", "THAT'S YOUR PARTNER"],
        "pop.carMonster": ["RAMMED IT", "IT FELT THAT", "BUMPER VS MONSTER"],
        "bark.carHit": ["MY HIP", "I HAD THE RIGHT OF WAY", "IT'S A PARKING LOT", "WHO GAVE YOU KEYS"],
        "bark.carHonk": ["I'M WALKING HERE", "OKAY OKAY", "IT'S A CROSSWALK"],
    ]
}
