import Foundation

// Combat numbers (strikes, grappling, X2-style taser, training-round pistol).
// The numbers in Tune.swift still apply where this file doesn't override them.

extension Tune {
    // move options
    static let strikeRange: Float = 2.0           // standing hostile within this in front -> strike fan
    static let tackleOptionRange: Float = 6.0     // sprinting toward a target within this -> TACKLE
    static let comboWindow: Float = 0.8           // the NEXT move glows this long after a move
    static let targetSlack: Float = 0.8           // host accepts the client's target within range + this (lag)
    static let blockDazeMul: Float = 0.35         // blocked strikes deal this fraction of daze
    static let parryWindow: Float = 0.18          // block raised this recently before the hit = parry (attacker staggers)
    static let comboDazeBonus: Int = 1            // NEXT-move hits add this much daze
    static let koDazeAt: Int = 4                  // daze points -> knockout (ragdoll)
    static let blockArc: Float = 1.745            // +-100 deg: a block only stops strikes from the front
    static let strikeBuffer: Float = 0.14         // a press this close to the end of the recovery is queued
    static let koDownTime: Float = 3.4            // knockout from strikes (ragdoll)
    static let humanShoveMin: Float = 1.2         // human guards only get knocked back through a stagger (pose change)
    static let flinchTime: Float = 0.3            // short stagger for clean strikes / probe flinches
    static let npcBlockChance: Float = 0.30       // NPC brawlers block when facing the attacker
    static let npcParryChance: Float = 0.2        // ...and some of those blocks are parries (the guard staggers)
    static let npcCounterChance: Float = 0.45     // counter-punch after a block
    static let npcBlockTime: Float = 0.5

    // grappling
    static let clinchRange: Float = 1.3
    static let takedownTime: Float = 1.1          // double-leg, ends in side control
    static let sprawlChance: Float = 0.25         // NPC brawlers stuff a takedown (sprawl)
    static let sprawlDown: Float = 1.0            // the stuffed attacker is down this long
    static let reverseChance: Float = 0.12        // NPC brawlers sometimes reverse from the bottom (per attempt)
    static let npcEscapeGrapple: Float = 6.0      // s before an NPC bottom escapes by itself (timer + sweeps)
    static let npcEscapeTry: Float = 1.4          // s between NPC escape attempts (reversal rolls)
    static let npcClinchEscape: Float = 3.2       // NPCs break a clinch after about this long
    static let wiggleEscape: Int = 10             // player mash count to escape from the bottom
    static let wiggleDecay: Float = 2.5           // taps per second the escape progress loses
    static let positionTime: Float = 0.6          // side -> mount / back transition
    static let chokeTime: Float = 3.0             // rear naked choke -> asleep (subdued, never fatal)
    static let asleepTime: Float = 9.0            // how long a choked-out suspect stays down
    static let gnpKoTime: Float = 6.0             // ground & pound KO = subdued this long
    static let cuffFromControl: Float = 0.6       // cuff from back / mount / side
    static let tackleMissDown: Float = 1.4        // faceplant time after a missed tackle
    static let tackleDiveSpeed: Float = 9.5       // sprint tackle (homing a little toward the target)
    static let tackleDiveTime: Float = 0.6
    static let npcTopPound: Float = 0.8           // s between an NPC's ground & pound hits after a reversal

    // taser (X2-like)
    static let taserCartridges: Int = 2
    static let taserSpread: Float = 0.14          // rad (~8 deg) between the two probes (newbie x RolePerks.taserSpreadMul)
    static let probeJitter: Float = 0.022         // rad random error per probe (grows the miss chance with distance)
    static let probeSpeed: Float = 55             // m/s
    static let taserEffective: Float = 7.6        // both probes land reliably within this
    static let taserMaxRange: Float = 10.5        // wires end here
    static let taserCycleTime: Float = 5.0        // one lockup cycle; FIRE again while wired = another cycle
    static let taserAfterDown: Float = 2.0        // down this long after a cycle
    static let taserWireMax: Float = 11.5         // wires break beyond this
    static let taserWireLife: Float = 30          // wires come off after this long anyway
    static let driveStunRange: Float = 1.0        // closer than this: drive-stun (pain, stagger, no lockup)
    static let taserReloadTime: Float = 3.0       // manual RELOAD of both cartridges
    static let taserFireCD: Float = 0.45

    // pistol (training rounds: non-lethal comedy knockdowns, no blood)
    static let pistolRounds: Int = 15
    static let pistolReloadTime: Float = 2.0
    static let pistolRange: Float = 40
    static let pistolCooldown: Float = 0.22
    static let pistolSpread: Float = 0.012        // rad
    static let pistolDown: Float = 8.0            // knockdown time
    static let panicRadius: Float = 30            // gunshots make crowds flee
    static let monsterStagger: Float = 0.8        // pistol hit on the monster
    static let monsterTaserStun: Float = 2.0      // taser lockup on the monster
    static let pointsExcessive = -75              // shooting an unarmed suspect (on top of the complaint)
}
