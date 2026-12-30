import Foundation
import simd

// Per-character and per-world combat state.

struct CombatState {
    var punchCD: Float = 0
    var slapCD: Float = 0
    var tackleCD: Float = 0
    var taserCD: Float = 0
    var taserAmmo: Int = Tune.taserAmmo
    var taserReload: Float = 0
    var daze: Int = 0
    var dazeT: Float = 0
    var downTime: Float = 0         // how long this knockdown lasts
    var nextFist: Int = 0
    // pose timers
    var prevPose: Pose = .stand
    var resyncT: Float = 0          // human guards: ignore client position right after they get back on their feet
    var heldT: Float = 0            // seconds I've been held
    var wiggle: Float = 0           // mash progress while held (players)
    var wiggleEvT: Float = 0
    var lockedBy: CharID = 0        // a guard is cuffing / pinning me: stay down
    var swimT: Float = 0            // short swim after a splash (set by physics)
    var wetT: Float = 0
    var slipCD: Float = 0
    var runOverCD: Float = 0
    var complaintAt: Double = -100  // last time a complaint was filed about me
    var hitReact: Float = 0
    // diving
    var tackleT: Float = 0
    var tackleDir: V2 = .zero
    var tackleHit: Bool = false
    // cuffing / armbar (guard side)
    var cuffT: Float = 0
    var cuffTarget: CharID = 0
    var armT: Float = 0
    var armTarget: CharID = 0
    var pinnedBy: CharID = 0
    // ballistic body
    var air: Bool = false           // body is flying / needs a ground check
    var airMaxY: Float = 0          // highest point of the current flight (fall height)
    var thrownBy: CharID = 0        // set by a yeet, cleared when the body settles
    var thrownFromLevel: Int = 0
    var thrownSuspect: Bool = false
    // misc
    var carry: PropID = 0           // prop in my hands
    var emoteCD: Float = 0
    var hornCD: Float = 0
    var grabGrace: Float = 0        // can't be re-grabbed right after a release
    var lastSpeed: Float = 0
    var cuffed: Bool = false        // hands cuffed: stays cuffed through stagger / knockdowns

    // ---- strikes, grapples, weapons ----
    // timed poses
    var staggerFor: Float = 0       // this stagger's length (0 = Tune.staggerTime)
    var tasedFor: Float = 0         // this lockup's length (0 = Tune.tasedStiff)
    var tasedDown: Float = 0        // down time after the lockup (0 = Tune.tasedDown), < 0 = stand back up (monster)
    // strikes
    var move: MoveKind = .none      // strike in progress (startup -> active)
    var moveT: Float = 0
    var moveTarget: CharID = 0      // the client's pick (validated at the hit)
    var moveHit = false             // resolved already
    var moveNext = false            // it was the NEXT combo move (+daze)
    var moveCD: Float = 0           // recovery left before the next move
    var queued: MoveKind = .none    // pressed during the end of the recovery
    var queuedTarget: CharID = 0
    var comboMove: MoveKind = .none // last move started (combo chain)
    var comboT: Float = 99          // seconds since it
    var dazeChip: Float = 0         // fractional daze from blocked strikes
    var blockWas = false            // was blocking last tick (raise edge = parry window start)
    var blockAt: Double = -100      // when the block was raised
    var npcBlockT: Float = 0        // NPC: guard up (auto block) for this long
    var counterT: Float = 0         // NPC: counter-punch after this
    var counterTarget: CharID = 0
    // grappling
    var grapT: Float = 0            // time in the current grapple position
    var grapNext: Pose = .stand     // pending transition (mountTop / backTop) after Tune.positionTime
    var grapNextT: Float = 0
    var escT: Float = 0             // NPC bottom: time since the last escape attempt
    var escAt: Float = 0            // NPC bottom / clinched: escapes at this grapT
    var chokeT: Float = 0           // > 0 while choking (attacker side)
    var cuffCtl: Float = 0          // > 0 while cuffing from control (attacker side)
    var poundT: Float = 0           // NPC on top: time to the next ground & pound
    var tackleTarget: CharID = 0    // sprint tackle: homing target (0 = a plain dive)
    var sprintDive = false              // the current dive is a sprint tackle (side control on hit)
    // weapons (GuardGear)
    var rounds: Int = Tune.pistolRounds
    var reloadT: Float = 0          // > 0 while reloading
    var reloadFor: Float = 0        // this reload's length
    var reloadKind: WeaponKind = .hands
    var gunCD: Float = 0
    var wired: CharID = 0           // taser wires attached to this character
    var wiredT: Float = 0
    var cycles: Int = 0             // lockup cycles on the wired victim
    var noTaser = false             // fumbled: the taser is on the floor (PICK UP re-arms)
    var shooter: CharID = 0         // victim side: who has wires in me
    // bots (CombatBots)
    var botT: Float = 0             // bot grapple / combo pacing
    var botStep: Int = 0            // combo / plan step
    var botPlan: Int = -1           // chosen plan for this fight (-1 = not chosen)
    var botBlockT: Float = 0        // bot holds BLOCK this long
    var botWeaponT: Float = 0
    var botTarget: CharID = 0       // the suspect the current plan is for
    var botCombos: Int = 0          // combos thrown at him so far
    var botFireT: Float = 0         // trigger pacing (taser / pistol)
    var botGuardAt: Float = 0       // guard up after the current combo ends (in s)
    var botGuardFor: Float = 0
}

/// A taser shot in flight (both probes resolve together after the slower probe's flight time).
struct ProbeShot {
    var shooter: CharID = 0
    var hit0: CharID = 0
    var hit1: CharID = 0
    var t: Float = 0                // seconds until both probes have landed
    var end0: V3 = .zero
    var end1: V3 = .zero
}

struct CombatWorld {
    var complaintsFiled = 0         // every complaint Combat asked Shift to file (tests read this)
    var vehLastSpeed = [Float](repeating: 0, count: 32)
    // crowd separation grid (flat arrays, no per-tick allocation)
    var gridHead: [Int32] = []
    var gridNext: [Int32] = []
    var gridUsed: [Int32] = []
    var gridW = 0
    var gridH = 0
    var probes: [ProbeShot] = []    // taser shots in flight (Weapons)
    var shotsFired = 0              // pistol shots (tests)
}
