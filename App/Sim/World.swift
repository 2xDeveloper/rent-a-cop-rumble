import Foundation
import simd

// All host-side state. Systems (enums in Sim/) mutate it inside Simulation.tick. The per-character state of a system is
// in CombatState / AIState, its per-world state in CombatWorld / AIWorld / RoleWorld.

final class Char {
    let id: CharID
    var arch: Archetype
    var slot: Int = -1                  // guard slot (players + bot guards)
    var seed: UInt32
    var pos: V3
    var vel: V3 = .zero
    var yaw: Float = 0
    var pitch: Float = 0
    var level: Int = 0
    var esc: Int = -1
    var grounded: Bool = true
    var pose: Pose = .stand
    var poseT: Float = 0
    var act: Act = .none
    var actT: Float = 0
    var speed: Float = 0
    var hold: CharID = 0
    var heldBy: CharID = 0
    var veh: VehID = 0
    var flags: CharFlags = []
    var inc: IncID = 0
    var wish: V2 = .zero                // AI/bots: desired horizontal velocity (Physics moves NPCs with Locomotion)
    var wantJump = false
    var remove = false                  // set to despawn at the end of the tick
    var cb = CombatState()              // Sim/CombatState.swift
    var ai = AIState()                  // Sim/AIState.swift
    // (set by the owning systems; SnapshotBuilder copies them)
    var role: GuardRole = .newbie       // guards: from PlayerInfo (Players.setup)
    var character: GuardCharacter = .terry
    var partner: CharID = 0             // grapple partner
    var weapon: WeaponKind = .hands     // drawn weapon (combat: Sim/Weapons.swift)
    var held: HoldKeys = []             // buttons held (humans: PlayerInput.held every tick; bots: GuardBots)

    init(id: CharID, arch: Archetype, seed: UInt32, pos: V3, level: Int) {
        self.id = id; self.arch = arch; self.seed = seed; self.pos = pos; self.level = level
    }
    var isGuard: Bool { arch == .officer }
    var onFeet: Bool { pose == .stand || pose == .stagger || pose == .cuffed }
    var eye: V3 { pos + V3(0, (arch == .kid ? Tune.kidScale : 1) * Tune.eyeHeight, 0) }

    func setPose(_ p: Pose) { if pose != p { pose = p; poseT = 0 } }
    func setAct(_ a: Act) { if act != a { act = a; actT = 0 } }
}

final class Vehicle {
    let id: VehID
    let kind: VehKind
    var pos: V3
    var yaw: Float
    var speed: Float = 0
    var steer: Float = 0
    var level: Int
    var driver: CharID = 0
    var riders: [CharID] = []
    var flags: VehFlags = []            // siren / lights / brake / skid...
    var car = CarHost()                 // patrol car host state (Sim/VehiclesCar.swift)
    var home: Spot
    init(id: VehID, kind: VehKind, spot: Spot) {
        self.id = id; self.kind = kind; pos = spot.pos; yaw = spot.yaw; level = spot.level; home = spot
    }
}

final class Incident {
    let id: IncID
    let kind: IncKind
    var state: IncState = .active
    var pos: V3
    var level: Int
    var t: Float = 0
    var timeLeft: Float
    var store: Int = -1
    var variant: UInt8 = 0
    var progress: Float = 0
    var suspects: [CharID] = []
    var spotted = false
    var doneT: Float = 0                // time since resolved/failed (removed after a few seconds)
    var vars: [String: Float] = [:]     // incident-specific scratch
    var flags: IncFlags = []            // scary / investigate / surge / backup / solved
    var clues: IncClues = []            // investigation clues found
    var assigned: Int = -1              // guard slot assigned by the supervisor (-1 = nobody)
    var witnesses: [CharID] = []        // investigation witnesses (max 3)
    var truth: CharID = 0               // investigation: who really started it (hidden, host only)
    init(id: IncID, kind: IncKind, pos: V3, level: Int, timeLeft: Float) {
        self.id = id; self.kind = kind; self.pos = pos; self.level = level; self.timeLeft = timeLeft
    }
}

final class Decal {
    let id: UInt16
    let kind: DecalKind
    var pos: V3
    var normal: V3
    var size: Float
    var amount: Float
    var level: Int
    var seed: UInt8
    var inc: IncID = 0
    init(id: UInt16, kind: DecalKind, pos: V3, normal: V3, size: Float, amount: Float, level: Int, seed: UInt8) {
        self.id = id; self.kind = kind; self.pos = pos; self.normal = normal; self.size = size
        self.amount = amount; self.level = level; self.seed = seed
    }
}

final class Prop {
    let id: PropID
    let kind: PropKind
    var pos: V3
    var vel: V3 = .zero
    var yaw: Float = 0
    var level: Int
    var heldBy: CharID = 0
    var life: Float = 60
    init(id: PropID, kind: PropKind, pos: V3, level: Int) { self.id = id; self.kind = kind; self.pos = pos; self.level = level }
}

struct GuardTask {
    var kind: TaskKind = .none
    var target: V3 = .zero
    var level: Int = 0
    var progress: Float = 0
    var text: UInt16 = 0
    var store: Int = -1
    var step: Int = 0                   // multi-step tasks (fetch: 0 pick up, 1 deliver)
    var aux: V3 = .zero
}

struct TeamState {
    var shift: Int = 1
    var phase: ShiftPhase = .briefing
    var phaseT: Float = 0
    var clock: Float = 0
    var rating: Float = Tune.ratingStart
    var stolen: Int = 0
    var damage: Int = 0
    var resolved: Int = 0
    var failed: Int = 0
    var complaints: Int = 0
    var grade: Int = 0
}

final class World {
    let mall: Mall
    var time: Double = 0
    var tick: UInt32 = 0
    var rng: RNG
    var players: [PlayerInfo]
    var chars: [Char] = []
    private(set) var byId: [CharID: Char] = [:]
    var guards: [Int: CharID] = [:]     // slot → guard char id
    var vehicles: [Vehicle] = []
    var incidents: [Incident] = []
    var decals: [Decal] = []
    var props: [Prop] = []
    var tasks: [Int: GuardTask] = [:]   // slot → task
    var team = TeamState()
    var stats: [GuardStats] = Array(repeating: GuardStats(), count: maxPlayers)
    var escStopped: UInt8 = 0
    var exitsLocked: UInt8 = 0          // bit i = mall.exits[i] locked (LOCKUP)
    var lights: UInt8 = 0               // bit l = level l blacked out; bit 7 = after-hours lighting
    var events: [GameEvent] = []
    var combat = CombatWorld()          // Sim/CombatState.swift
    var aiw = AIWorld()                 // Sim/AIState.swift
    var roles = RoleWorld()             // Sim/Roles.swift (backup cooldowns...)
    private var nextChar: CharID = 1
    private var nextInc: IncID = 1
    private var nextDecal: UInt16 = 1
    private var nextProp: PropID = 1

    init(mall: Mall, players: [PlayerInfo], seed: UInt64, shift: Int) {
        self.mall = mall
        self.players = players
        rng = RNG(seed: seed)
        team.shift = shift
    }

    // MARK: lookup
    func char(_ id: CharID) -> Char? { id == 0 ? nil : byId[id] }
    func guardChar(slot: Int) -> Char? { guards[slot].flatMap { byId[$0] } }
    func vehicle(_ id: VehID) -> Vehicle? { id == 0 ? nil : vehicles.first { $0.id == id } }
    func incident(_ id: IncID) -> Incident? { id == 0 ? nil : incidents.first { $0.id == id } }
    func isHuman(slot: Int) -> Bool { players.contains { $0.slot == slot && !$0.bot } }

    // MARK: spawning
    @discardableResult
    func spawn(_ arch: Archetype, at pos: V3, level: Int, yaw: Float = 0, seed: UInt32? = nil) -> Char {
        let c = Char(id: nextChar, arch: arch, seed: seed ?? rng.u32(), pos: pos, level: level)
        nextChar = nextChar &+ 1
        if nextChar == 0 { nextChar = 1 }
        c.yaw = yaw
        chars.append(c)
        byId[c.id] = c
        return c
    }

    func newIncident(_ kind: IncKind, at pos: V3, level: Int, timeLeft: Float) -> Incident {
        let i = Incident(id: nextInc, kind: kind, pos: pos, level: level, timeLeft: timeLeft)
        nextInc = nextInc &+ 1
        if nextInc == 0 { nextInc = 1 }
        incidents.append(i)
        return i
    }

    func newDecal(_ kind: DecalKind, at pos: V3, normal: V3, size: Float, amount: Float, level: Int) -> Decal {
        let d = Decal(id: nextDecal, kind: kind, pos: pos, normal: normal, size: size, amount: amount, level: level,
                      seed: UInt8(truncatingIfNeeded: rng.u32()))
        nextDecal = nextDecal &+ 1
        decals.append(d)
        return d
    }

    func newProp(_ kind: PropKind, at pos: V3, level: Int) -> Prop {
        let p = Prop(id: nextProp, kind: kind, pos: pos, level: level)
        nextProp = nextProp &+ 1
        props.append(p)
        return p
    }

    /// Removes characters flagged `remove` (and cleans up grips/vehicles that point at them).
    func sweep() {
        guard chars.contains(where: { $0.remove }) else { return }
        let gone = Set(chars.filter { $0.remove }.map { $0.id })
        chars.removeAll { $0.remove }
        for id in gone { byId[id] = nil }
        for c in chars {
            if gone.contains(c.hold) { c.hold = 0 }
            if gone.contains(c.heldBy) { c.heldBy = 0; if c.pose == .held { c.setPose(.down) } }
        }
        for v in vehicles {
            if gone.contains(v.driver) { v.driver = 0 }
            v.riders.removeAll { gone.contains($0) }
        }
    }

    // MARK: events
    func emit(_ kind: EventKind, a: CharID = 0, b: CharID = 0, pos: V3 = .zero, vec: V3 = .zero, value: Int32 = 0, text: UInt16 = 0) {
        events.append(GameEvent(kind: kind, a: a, b: b, pos: pos, vec: vec, value: value, text: text))
    }
    func popup(_ key: String, at pos: V3, style: Int32 = 0) {
        emit(.popup, pos: pos + V3(0, 2.1, 0), value: style, text: Lines.id(key))
    }
    func bark(_ c: Char, _ key: String) { emit(.bark, a: c.id, pos: c.eye, text: Lines.id(key)) }
}
