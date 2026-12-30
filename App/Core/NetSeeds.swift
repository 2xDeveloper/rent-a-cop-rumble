import Foundation

// Snapshot budget: NPC look seeds (4 bytes each; ~110 NPCs on Black Friday = 440 bytes per snapshot) never change,
// so the host sends a character's seed in its first snapshot, every 4th snapshot during its first second, and then
// every `SeedPlan.every`-th snapshot (round robin by id). Clients keep the last seed per id (SeedCache) and fill the
// omitted ones in (Codec.decode(_:seeds:)); a character whose seed this client never got is left out of that snapshot
// (it shows up a moment later) instead of being drawn with the wrong look. Guards always carry theirs.
// Char ids only grow during a match (World.spawn), so a cached seed can't belong to someone else.

/// Host side: which characters of the next snapshot carry their seed (render thread, GameSession.sendWorld).
struct SeedPlan {
    static let newFor: UInt16 = 20          // snapshots a character counts as new (~1 s at 20 Hz)
    static let newEvery: UInt16 = 4         // a new character's seed: first snapshot + every 4th while new
    static let every: UInt32 = 10           // afterwards every 10th snapshot (0.5 s): repairs any loss

    private struct Seen { var seed: UInt32; var age: UInt16 }
    private var seen: [CharID: Seen] = [:]
    private var round: UInt32 = 0
    /// After `plan`: index = WorldSnapshot.chars index, true = send this character's seed.
    private(set) var mask: [Bool] = []

    mutating func reset() { seen.removeAll(); round = 0; mask.removeAll() }

    mutating func plan(_ s: WorldSnapshot) {
        round &+= 1
        mask.removeAll(keepingCapacity: true)
        for c in s.chars {
            var e = seen[c.id] ?? Seen(seed: c.seed, age: 0)
            if e.seed != c.seed { e = Seen(seed: c.seed, age: 0) }     // never expected (ids only grow), but safe
            let fresh = e.age < SeedPlan.newFor
            let send = c.slot >= 0 || e.age == 0 || (fresh && (e.age &+ UInt16(truncatingIfNeeded: c.id)) % SeedPlan.newEvery == 0)
                || (UInt32(c.id) &+ round) % SeedPlan.every == 0
            mask.append(send)
            if e.age < UInt16.max { e.age += 1 }
            seen[c.id] = e
        }
        // forget characters that are gone (every ~13 s)
        if round % 256 == 0 && seen.count > s.chars.count {
            let alive = Set(s.chars.map { $0.id })
            seen = seen.filter { alive.contains($0.key) }
        }
    }
}

/// Client side: the last seed the host sent for every character id (MPC receive queue; reset from main).
final class SeedCache {
    private let lock = NSLock()
    private var seeds: [CharID: UInt32] = [:]

    func reset() { lock.lock(); seeds.removeAll(); lock.unlock() }
    func store(_ id: CharID, _ seed: UInt32) { lock.lock(); seeds[id] = seed; lock.unlock() }
    func seed(_ id: CharID) -> UInt32? { lock.lock(); defer { lock.unlock() }; return seeds[id] }
    var count: Int { lock.lock(); defer { lock.unlock() }; return seeds.count }
}
