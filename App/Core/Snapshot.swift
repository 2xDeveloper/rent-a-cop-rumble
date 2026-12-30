import Foundation
import simd

// What the host sends to every phone ~20x/s (and what its own renderer/HUD reads every frame).
// The view, UI and audio must only ever read these + GameEvent + LocalView, never the host World.

struct CharSnap {
    var id: CharID = 0
    var arch: Archetype = .shopper
    var slot: Int8 = -1             // guard slot 0...3 (players and bot guards), -1 for NPCs
    var seed: UInt32 = 0            // NPC look seed → Look.npc(seed:arch:)
    var pos: V3 = .zero             // feet (ragdolls: pelvis projected to the floor + height above it)
    var vel: V3 = .zero
    var yaw: Float = 0
    var pitch: Float = 0            // guards: look pitch (head/arm aim)
    var level: UInt8 = 0
    var pose: Pose = .stand
    var act: Act = .none
    var poseT: Float = 0            // seconds in the current pose
    var actT: Float = 0             // seconds in the current act
    var speed: Float = 0            // horizontal speed (walk/run cycle)
    var hold: CharID = 0            // who I'm holding
    var heldBy: CharID = 0
    var veh: VehID = 0
    var esc: Int8 = -1              // riding escalator lane
    var flags: CharFlags = []
    var inc: IncID = 0              // incident I'm part of
    // (behind the extended presence mask: zero bytes on the wire when unused)
    var partner: CharID = 0         // grapple partner (both grapplers point at each other; pose says top/bottom)
    var weapon: WeaponKind = .hands // drawn weapon (guards; hand prop + upper-body aim clip)
}

struct VehSnap {
    var id: VehID = 0
    var kind: VehKind = .scooter
    var pos: V3 = .zero
    var yaw: Float = 0
    var speed: Float = 0            // signed forward speed
    var steer: Float = 0            // -1...1 (cart wheels)
    var level: UInt8 = 0
    var driver: CharID = 0
    var riders: [CharID] = []       // passengers (max 3): cart back bench / patrol car front passenger + 2 back seats
    var flags: VehFlags = []        // siren, light bar, brake, reverse, skid, horn, headlights
}

struct IncSnap {
    var id: IncID = 0
    var kind: IncKind = .shoplifter
    var state: IncState = .active
    var pos: V3 = .zero             // where to go (follows the main suspect when known)
    var level: UInt8 = 0
    var t: Float = 0                // seconds since it started
    var timeLeft: Float = 0         // until it fails (0 = no timer)
    var store: Int16 = -1           // store index, if any
    var variant: UInt8 = 0          // kind-specific (broken: 0 panel, 1 escalator, 2 sign)
    var progress: Float = 0         // 0...1 (graffiti size, fix progress...)
    var suspects: [CharID] = []     // max 4 (investigations: suspects[0] / [1] = the two involved people)
    var spotted: Bool = false       // pickpocket/shoplifter have been seen (show their live position)
    // investigations, night callouts, assignments
    var flags: IncFlags = []        // scary / investigate / surge / backup / solved
    var clues: IncClues = []        // investigation clues found by the team
    var assigned: Int8 = -1         // guard slot the supervisor assigned (-1 = nobody): GPS + bonus for them
    var witnesses: [CharID] = []    // max 3 (investigation witnesses, INTERVIEW targets)
}

struct DecalSnap {
    var id: UInt16 = 0
    var kind: DecalKind = .spill
    var pos: V3 = .zero
    var normal: V3 = V3(0, 1, 0)    // floor decals point up; wall decals point out of the wall
    var size: Float = 1
    var amount: Float = 1           // 0...1 (fades while being cleaned, grows while being sprayed)
    var level: UInt8 = 0
    var seed: UInt8 = 0
}

struct PropSnap {
    var id: PropID = 0
    var kind: PropKind = .lootBag
    var pos: V3 = .zero
    var yaw: Float = 0
    var level: UInt8 = 0
    var heldBy: CharID = 0
}

/// One personal patrol task per guard slot.
struct TaskSnap {
    var slot: Int8 = -1
    var kind: TaskKind = .none
    var target: V3 = .zero
    var level: UInt8 = 0
    var progress: Float = 0
    var text: UInt16 = 0            // Lines id (may contain {store} {level})
    var store: Int16 = -1
}

struct GuardStats {
    var points: Int32 = 0
    var arrests: UInt16 = 0
    var resolved: UInt16 = 0
    var tasks: UInt16 = 0
    var punches: UInt16 = 0
    var slaps: UInt16 = 0
    var tackles: UInt16 = 0
    var suplexes: UInt16 = 0
    var armbars: UInt16 = 0
    var tases: UInt16 = 0
    var friendlyTases: UInt16 = 0
    var tasedTaken: UInt16 = 0
    var knockedDown: UInt16 = 0
    var yeets: UInt16 = 0
    var railingYeets: UInt16 = 0
    var complaints: UInt16 = 0
    var runOvers: UInt16 = 0
    var falls: UInt16 = 0
    // (awards: KO ARTIST, SUBMISSION SPECIALIST, TRIGGER HAPPY, SHERLOCK, WRONG GUY, MONSTER CHOW, BUTTERFINGERS)
    var strikes: UInt16 = 0         // landed strikes (jab...body, knee, ground & pound)
    var kos: UInt16 = 0             // knockouts by strikes
    var takedowns: UInt16 = 0       // takedowns + tackles that ended in side control
    var subs: UInt16 = 0            // chokes + armbars finished
    var shots: UInt16 = 0           // pistol shots fired
    var interviews: UInt16 = 0      // statements taken
    var solved: UInt16 = 0          // right person accused
    var wrongAccuse: UInt16 = 0     // wrong person accused
    var monsterGrabs: UInt16 = 0    // times grabbed / thrown by the monster
    var fumbles: UInt16 = 0         // newbie taser fumbles
}

struct TeamSnap {
    var shift: UInt8 = 1
    var phase: ShiftPhase = .briefing
    var phaseT: Float = 0
    var clock: Float = 0            // minutes since 4:00 PM (0...360)
    var rating: Float = Tune.ratingStart
    var stolen: Int32 = 0
    var damage: Int32 = 0
    var resolved: UInt16 = 0
    var failed: UInt16 = 0
    var complaints: UInt16 = 0
    var grade: UInt8 = 0            // 0 A ... 4 F (valid in .report / .fired)
    // night + LOCKUP
    var exitsLocked: UInt8 = 0      // bit i = mall.exits[i] locked (LOCKUP; shutters down)
    var lights: UInt8 = 0           // bit l = level l blacked out (lights-out callout); bit 7 = after-hours night lighting
}

/// Per guard slot weapon state (HUD ammo, hand props, taser wire FX). Kept by Combat (Sim/Weapons.swift).
struct GuardGear: Equatable {
    var weapon: WeaponKind = .hands
    var cartridges: UInt8 = 2       // taser cartridges loaded (0...Tune.taserCartridges)
    var rounds: UInt8 = 15          // pistol rounds in the magazine (0...Tune.pistolRounds)
    var reload: Float = 0           // 0...1 while reloading (taser or pistol), 0 = not reloading
    var wired: CharID = 0           // taser wires attached to this character (FIRE again = re-cycle)
}

struct WorldSnapshot {
    var tick: UInt32 = 0
    var time: Double = 0            // host sim time (seconds)
    var team = TeamSnap()
    var chars: [CharSnap] = []
    var vehs: [VehSnap] = []
    var incs: [IncSnap] = []
    var decals: [DecalSnap] = []
    var props: [PropSnap] = []
    var tasks: [TaskSnap] = []
    var stats: [GuardStats] = Array(repeating: GuardStats(), count: maxPlayers)
    var escStopped: UInt8 = 0       // bit i = escalator lane i is stopped (broken)
    var gear: [GuardGear] = Array(repeating: GuardGear(), count: maxPlayers)   // per guard slot

    func char(_ id: CharID) -> CharSnap? {
        if id == 0 { return nil }
        for c in chars where c.id == id { return c }
        return nil
    }
    func guardChar(slot: Int) -> CharSnap? {
        for c in chars where c.arch == .officer && Int(c.slot) == slot { return c }
        return nil
    }
    func veh(_ id: VehID) -> VehSnap? {
        if id == 0 { return nil }
        for v in vehs where v.id == id { return v }
        return nil
    }
    func inc(_ id: IncID) -> IncSnap? {
        if id == 0 { return nil }
        for i in incs where i.id == id { return i }
        return nil
    }
}

/// End-of-shift data for the report card / fired screen (UI computes the awards from stats).
struct ShiftReport {
    var team: TeamSnap
    var stats: [GuardStats]
    var players: [PlayerInfo]
}

/// Everything the renderer needs about THIS phone's own guard each frame (predicted locally, not from snapshots).
struct LocalView {
    var slot: Int = 0
    var charId: CharID = 0
    var pos: V3 = .zero             // feet
    var yaw: Float = 0
    var pitch: Float = 0
    var level: Int = 0
    var pose: Pose = .stand         // from the snapshot (stand/ride = local control)
    var poseT: Float = 0
    var act: Act = .none
    var veh: VehID = 0
    var speed: Float = 0
    var grounded: Bool = true
    var holding: CharID = 0
    var taserAmmo: Int = Tune.taserAmmo
    var armsCue: ActionKind = .cancel   // last button pressed (plays the first-person arm animation at once)
    var armsCueSeq: UInt32 = 0          // increments on every press
    var shake: Float = 0
    var guide: [V3] = []                // GPS path on the floor to the objective (world points)
    var guideTarget: V3? = nil          // objective position (beacon)
    var firstPerson: Bool = true        // false while knocked down (camera follows the ragdoll)
    // character, role, weapon, seat, fear, move combos
    var character: GuardCharacter = .terry
    var role: GuardRole = .newbie
    var weapon: WeaponKind = .hands     // from the snapshot gear (authoritative)
    var gear = GuardGear()
    var partner: CharID = 0             // grapple partner (pose says top/bottom)
    var seat: Int = -1                  // -1 not in a vehicle, 0 driver, 1...3 passenger (index in riders + 1)
    var chaseCam: Bool = false          // vehicle chase cam toggle (driving / riding)
    var fear: Float = 0                 // 0...1 (night, scary callouts, monster nearby): FearOverlay, heartbeat, music
    var moveCue: MoveKind = .none       // last combat move pressed (first-person arms play it at once; armsCueSeq bumps)
    var lastMove: MoveKind = .none      // same, kept for the HUD combo NEXT glow
    var moveAge: Float = 99             // seconds since lastMove
    var sprinting: Bool = false         // stick at the sprint edge (TACKLE option)
    var stick: V2 = .zero               // left joystick
    var blocking: Bool = false          // BLOCK held
    var steer: Float = 0                // driving: steering input -1...1 (wheel + hand IK)
    var pedals: HoldKeys = []           // driving: gas / brake / handbrake held
}
