import Foundation
import simd

// Things that happened (host → everyone, reliable). The view (particles/popups), audio (sounds/voices) and HUD
// (radio, popups) react to these. Emit generously; it's what makes the game feel alive.
// Convention: a = main character, b = the other one, pos = where, vec = direction/impulse/end point,
// value = number (see each kind), text = Lines id (0 = none).

enum EventKind: UInt8 {
    // combat
    case punch = 0      // a attacker, b victim (0 = whiff), value 0 left / 1 right, pos = hit point
    case slap           // a attacker, b victim (0 = whiff), pos = hit point
    case stagger        // a victim, b by
    case knockdown      // a victim, b by (0 = env), vec = impulse velocity (m/s) for the ragdoll
    case getUp          // a
    case grab           // a holder, b held
    case yeet           // a thrower, b thrown, vec = throw velocity
    case drop           // a holder lets go of b gently
    case escape         // a escaped from b's grip
    case suplex         // a guard, b victim
    case tackle         // a diver, vec = direction
    case tackleHit      // a diver, b victim, pos
    case taserFire      // a shooter, b hit (0 = miss), pos = from (eye), vec = wire end point
    case tased          // a victim, b by
    case cuffStart      // a guard, b suspect
    case cuff           // a guard, b suspect (arrest!)
    case armbar         // a guard, b victim
    case tapOut         // a victim taps, b guard
    case land           // a, value = fall height in cm (big falls = SPLAT), pos
    case splash         // a (0 = something), pos (fountain)
    case slip           // a, pos (spill)
    case runOver        // a victim, b driver, vec = impulse
    case vehEnter       // a char, value = veh id
    case vehExit        // a char, value = veh id
    case horn           // a driver, value = veh id
    case crash          // value = veh id, pos, vec.x = speed
    // world
    case glassBreak     // pos, value = store (-1 none)
    case smash          // a smasher, pos, value = $ damage
    case spray          // a tagger, pos (start of a spray burst)
    case alarm          // pos, value = store (anti-theft gate beeping)
    case scream         // a
    case laugh          // a
    case cheer          // pos (crowd)
    case cry            // a
    case bark           // a speaker, text = line (speech bubble + voice)
    case radio          // text = line, value = incident id (dispatcher; format with that incident)
    // incidents + scoring
    case incidentNew    // value = incident id, text = dispatcher line
    case incidentUpdate // value = incident id, text = line ("suspect fleeing toward West Entrance")
    case incidentResolved // value = incident id, a = guard who finished it
    case incidentFailed // value = incident id
    case points         // a = guard, value = points (+/-), text = reason line, pos = popup position
    case complaint      // a = guard, b = victim, text = reason line
    case friendlyFire   // a = guard, b = coworker
    case taskNew        // value = slot
    case taskDone       // a = guard, value = slot
    // shift
    case shiftStart     // value = shift number
    case closing        // 9:30 PM
    case shiftEnd       // value = grade
    case fired          // game over
    // misc fx
    case popup          // pos, text = line, value = style (0 good, 1 bad, 2 big gold, 3 info)
    case fix            // a = guard, pos (sparks stop)
    case scrub          // a = guard, pos
    case mop            // a = guard, pos
    case pickup         // a, value = prop id
    case kidReturned    // a = guard, b = kid
    case trashPanda     // a = guard, pos (raccoon into the trash)
    case despawn        // a (puff)
    case escStop        // value = lane
    case escFix         // value = lane
    case emote          // a, value = emote index
    case wiggle         // a (struggling in a grip)
    case jump           // a

    // ---- append only ----
    // MMA-style combat
    case strike         // a attacker, b victim (0 = whiff), value = MoveKind raw | StrikeResult raw << 8, pos = hit point
    case clinch         // a initiator, b other
    case takedown       // a attacker, b victim, value = 1 landed (-> side control) / 0 stuffed (sprawl), pos
    case position       // a top, b bottom, value = Pose raw of the top's NEW position (sideTop / mountTop / backTop / pinning)
    case groundPound    // a top, b bottom, pos = hit point
    case choke          // a attacker, b victim: rear naked choke started (Tune.chokeTime to sleep)
    case chokeOut       // a victim (asleep: subdued, never fatal), b attacker
    case reversal       // a escaper, b other, value = 0 escaped to the feet / 1 reversed (now on top)
    case faceplant      // a tackler missed and ate the floor, pos
    case fumble         // a newbie dropped the taser (funny), pos
    // taser (X2: two probes, wires, 5 s cycles, 2 cartridges)
    case taserProbe     // a shooter, b hit (0 = miss), pos = muzzle, vec = probe end point, value = probe index 0 / 1
    case taserCycle     // a shooter, b victim, value = cycle number (1 = first 5 s cycle)
    case taserWires     // a shooter, b victim, value = 1 both probes in (wires attached) / 0 wires off
    case driveStun      // a shooter, b victim, pos (< 1 m: pain, stagger, no lockup)
    case taserReload    // a guard, value = cartridges after the reload
    case taserEmpty     // a guard pulled the trigger with no cartridge
    // pistol (non-lethal comedy training rounds)
    case draw           // a, value = WeaponKind raw now in hand (hands = holstered)
    case gunshot        // a shooter, b hit (0 = miss), pos = muzzle, vec = impact point
    case gunReload      // a
    case dryFire        // a (empty magazine)
    case panic          // pos = center, value = radius in m (crowd flees: gunshots, monster roar)
    // patrol car
    case siren          // a driver, value = veh id, vec.x = 1 on / 0 off
    case carDoor        // a char, value = veh id, vec.x = seat index (0 driver), vec.y = 1 open / 0 close
    case skid           // value = veh id, pos (tire screech starts; VehFlags.skid while it lasts)
    // roles + incidents + detective
    case surge          // value = incidents in the surge, text = dispatcher line ("ALL UNITS, WE'RE SLAMMED")
    case assigned       // a = assignee guard char, b = supervisor char, value = incident id (0 = unassigned)
    case backupCall     // a = caller, pos, value = incident id (0 = none)
    case investigate    // value = incident id: the fight is over, INVESTIGATE stage starts, text = radio line
    case statement      // a speaker, b blamed (0 = none), value = incident id, text = statement line, vec.x = 1 if a lie (detective HUD only)
    case clue           // a witness (0 = CCTV), value = incident id, text = clue line, vec.x = IncClues bit index
    case accuse         // a guard, b accused, value = incident id, vec.x = 1 right / 0 wrong
    // night + LOCKUP + monster
    case lightsOut      // value = level mask that went dark, pos
    case lightsOn       // value = level mask back on
    case jumpScare      // a the scary thing (0 = none), pos
    case mannequinMove  // a mannequin, pos
    case lockupStart    // 10 PM: LOCKUP phase begins
    case exitLocked     // a guard, value = exit index
    case allLocked      // every exit locked
    case straggler      // a straggler found, b guard
    case monsterSpawn   // a monster, pos
    case roar           // a monster, pos
    case monsterGrab    // a monster, b victim
    case monsterThrow   // a monster, b victim, vec = throw velocity
    case monsterHit     // a monster, b by, value = 0 tased (stun) / 1 shot (stagger)
    case safe           // a guard reached safety, value = 0 security office / 1 patrol car
    case survived       // the team survived the night, value = guards safe
}

/// GameEvent.strike value >> 8.
enum StrikeResult: UInt8 { case hit = 0, blocked, parried, knockout }

struct GameEvent {
    var kind: EventKind
    var a: CharID = 0
    var b: CharID = 0
    var pos: V3 = .zero
    var vec: V3 = .zero
    var value: Int32 = 0
    var text: UInt16 = 0
}
