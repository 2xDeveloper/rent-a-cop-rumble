import Foundation
import simd

// Shared enums and ids. Raw values are sent over the network: only ever ADD cases at the end.

typealias CharID = UInt16   // 0 = none
typealias VehID = UInt8     // 0 = none (ids start at 1)
typealias IncID = UInt16    // 0 = none
typealias PropID = UInt16   // 0 = none

enum Archetype: UInt8, CaseIterable {
    case officer = 0        // security guard (players + bot guards)
    case shopper, teen, kid, elder, mallWalker, parent
    case clerk, foodWorker
    case thief, pickpocket, brawler, tagger, smasher, angryGuest, drunk, mascot, skater, influencer, lotionGuy
    case cop
    case raccoon
    // append only
    case monster            // 2.6 m parking-lot monster (LOCKUP). Uncuffable, taser stuns ~2 s, pistol staggers.
    case santa              // mall Santa (Santa brawl callout)
    case mannequin          // the mannequin that moved (night callout). Not a person: never complains, never cuffed.
    case figure             // hooded figure in the dark (lights-out callout); turns out to be a prankster teen

    var isGuard: Bool { self == .officer }
    var isChild: Bool { self == .kid }
    var isMonster: Bool { self == .monster }
    /// Can be handcuffed (people only: no raccoon, no monster, no mannequin).
    var isCuffable: Bool { !(self == .raccoon || self == .monster || self == .mannequin) }
    /// Types that are only ever spawned as incident troublemakers.
    var isTroublemaker: Bool {
        switch self {
        case .thief, .pickpocket, .brawler, .tagger, .smasher, .angryGuest, .drunk, .mascot, .skater, .influencer, .lotionGuy, .raccoon: return true
        case .monster, .santa, .mannequin, .figure: return true
        default: return false
        }
    }
    /// Hurting these costs a complaint (unless they're flagged as a suspect).
    var isInnocent: Bool {
        switch self {
        case .shopper, .teen, .kid, .elder, .mallWalker, .parent, .clerk, .foodWorker, .cop: return true
        default: return false
        }
    }
}

/// What the whole body is doing. Drives animation, ragdoll and who may act.
enum Pose: UInt8 {
    case stand = 0   // on feet; locomotion (speed drives walk/run cycle)
    case stagger     // short hit reaction on feet (act == .spin after a slap)
    case down        // ragdoll: flying or lying on the floor
    case getUp       // getting back up (Tune.getUpTime)
    case tased       // stiff and shaking on feet, then .down
    case held        // dangling in someone's grip (heldBy)
    case cuffed      // hands behind back, bunny hops
    case sit         // seated (bench / food court chair)
    case ride        // on a vehicle (veh)
    case dive        // tackle lunge (horizontal)
    case pinned      // being armbarred (on the floor)
    case pinning     // doing the armbar (on the floor)
    case swim        // splashing in the fountain
    case gone        // being removed (renderer hides it)
    // grappling (append only). The partner is CharSnap.partner. The host owns BOTH grapplers' positions.
    case clinch      // standing clinch, controlling side (options: KNEE / TAKEDOWN / RELEASE)
    case clinched    // standing clinch, controlled side (WIGGLE)
    case takedown    // driving a double-leg (~Tune.takedownTime), ends in .sideTop
    case takenDown   // being taken down, ends in .sideBottom
    case sideTop     // side control, top (MOUNT / TAKE BACK / CUFF)
    case sideBottom
    case mountTop    // mount, top (GROUND & POUND / ARMBAR / CUFF)
    case mountBottom
    case backTop     // back control, top (CHOKE / CUFF); act .choke while choking
    case backBottom  // act .choked while being choked
    case crouch      // crouched: hiding straggler, sneaking (crouch_walk / sneak clips)

    /// Any grapple position (both grapplers leave .stand; the host owns their positions).
    /// Explicit lists (not raw-value ranges): poses are append-only, so a later grapple pose lands after .crouch.
    var isGrapple: Bool {
        switch self {
        case .clinch, .clinched, .takedown, .takenDown, .sideTop, .sideBottom, .mountTop, .mountBottom, .backTop, .backBottom: return true
        default: return false
        }
    }
    /// Bottom / controlled side of a grapple (WIGGLE to escape).
    var isGrappleBottom: Bool { self == .clinched || self == .takenDown || self == .sideBottom || self == .mountBottom || self == .backBottom }
    /// On the floor in a grapple.
    var isGround: Bool {
        switch self {
        case .sideTop, .sideBottom, .mountTop, .mountBottom, .backTop, .backBottom: return true
        default: return false
        }
    }
}

/// What the upper body / face is doing (layered on top of the pose).
enum Act: UInt8 {
    case none = 0
    case punchL, punchR, slap, grab, throwing, taser, cuff, fix, scrub, mop
    case phone, cheer, laugh, point, cry, scream, spray, smash, eat, carry, brawl, yell, dance, wave, handsUp
    case drive, skate, flex, suplex, spin, talk, browse, sleep, wiggle
    // append only
    case jab, cross, hook, uppercut, bodyShot, block, knee      // boxing (a strike act lasts MoveInfo.total)
    case hitHead, hitBody, hitBig                               // hit reactions (with pose .stagger)
    case groundPound, choke, choked, sprawl                     // grappling
    case draw, holster, shoot, reload, fumble, driveStun        // weapons (the drawn weapon is CharSnap.weapon)
    case enterCar, exitCar, honk                                // patrol car
    case interview, accuse, shrug, inspect, witness             // detective + statements (.talk = giving a statement)
    case terrified, crawlBack, roar, swipe, pounce, lockDoor, radioCall
}

struct CharFlags: OptionSet {
    let rawValue: UInt16
    static let suspect  = CharFlags(rawValue: 1 << 0)   // target of an active incident (red marker)
    static let loot     = CharFlags(rawValue: 1 << 1)   // carrying stolen goods (shopping bag)
    static let wet      = CharFlags(rawValue: 1 << 2)   // fell in the fountain
    static let dazed    = CharFlags(rawValue: 1 << 3)   // stars over head
    static let bot      = CharFlags(rawValue: 1 << 4)   // guard driven by a bot
    static let subdued  = CharFlags(rawValue: 1 << 5)   // armbarred: stays down longer, cuffable
    static let following = CharFlags(rawValue: 1 << 6)  // lost kid following a guard (hold = guard id)
    static let fleeing  = CharFlags(rawValue: 1 << 7)   // running away (thief spotted, scared shopper)
    static let filming  = CharFlags(rawValue: 1 << 8)   // phone out filming the chaos
    static let onBoard  = CharFlags(rawValue: 1 << 9)   // skater on a skateboard
    static let costume  = CharFlags(rawValue: 1 << 10)  // mascot still has the hot-dog head on
    static let shocked  = CharFlags(rawValue: 1 << 11)  // taser wires attached (visual)
    // investigations + LOCKUP
    static let hiding   = CharFlags(rawValue: 1 << 12)  // straggler hiding in a store at LOCKUP (no marker until found)
    static let witness  = CharFlags(rawValue: 1 << 13)  // witness of an investigation (INTERVIEW marker)
    static let involved = CharFlags(rawValue: 1 << 14)  // involved person of an investigation (statement / ACCUSE target)
}

enum VehKind: UInt8 {
    case scooter = 0, cart
    case patrolCar      // mall-security patrol car (parking lot only), driver + 3 passengers, siren + light bar
}

enum IncKind: UInt8, CaseIterable {
    case shoplifter = 0, pickpocket, fight, tagger, smasher, angryGuest, fountainGuy, lostKid, raccoon, mascot, skaters
    case influencer, lotionGuy, spill, broken
    // append only. Logic: Sim/IncidentsSpecial.swift.
    case clawKid        // kid stuck inside a claw machine
    case massageHog     // massage-chair hog who won't leave
    case proposal       // escalator proposal blocking traffic
    case sampleBandit   // free-sample bandit at the food court
    case santaBrawl     // mall Santa brawl
    case kiddieRider    // grown man riding a ride-on kiddie car through the food court
    case dispute        // dispute / assault report: straight into INVESTIGATE (detective side)
    case lightsOut      // night: lights out on a floor, a figure in the dark
    case mannequin      // night: a mannequin that moved
    case restroomCry    // night: crying in the restroom
    case lockup         // LOCKUP checklist: lock every exit + sweep the stores (progress = done fraction)
    case monster        // "SOMETHING IS IN THE PARKING LOT": survive (timeLeft) / get to safety

    /// Special callouts: not in the basic dispatcher table, started by IncidentsSpecial / Lockup.
    var isSpecial: Bool { rawValue >= IncKind.clawKid.rawValue }
    /// Night-only / scary kinds (fear overlay, night music).
    var isScary: Bool { self == .lightsOut || self == .mannequin || self == .restroomCry || self == .monster }
}
enum IncState: UInt8 { case active = 0, resolved, failed }

enum DecalKind: UInt8 { case graffiti = 0, spill, glass, trash, scorch, tireMark, muddyPrint }   // tire marks (car slides), monster footprints

enum PropKind: UInt8 {
    case lootBag = 0, skateboard, ringLight, wetSign, pretzel, mascotHead, phone, fries
    // spent taser cartridge + training-round casing (floor litter), proposal ring, sample tray, ride-on kiddie car,
    // a dropped taser (newbie fumble: PICK UP to get it back)
    case cartridge, casing, ring, sampleTray, kiddieCar, taser
}

enum TaskKind: UInt8 {
    case none = 0
    case checkIn    // walk to a spot
    case fix        // tap FIX at a spot, stand still till done
    case mop        // mop a spill
    case scrub      // scrub graffiti
    case trash      // empty a trash can
    case fetch      // pick something up at A, bring it to B
    case escort     // walk someone somewhere (they follow you)
}

enum ShiftPhase: UInt8 {
    case briefing = 0, open, closing, report, fired
    case lockup         // after 10 PM: lock exits, sweep stores, then something in the parking lot; then .report
}

/// Player button actions (client → host, reliable).
enum ActionKind: UInt8 {
    case punch = 0, slap, grab, tackle, taser, suplex, context, wiggle, emote, horn, cancel, jump
    // append only. target / arg per kind:
    case move       // combat move: arg = MoveKind raw, target = char id the client chose (host accepts within range + slack)
    case weapon     // weapon toggle: arg = WeaponKind raw wanted, or -1 = cycle HANDS -> TASER -> PISTOL (role-limited)
    case fire       // fire the drawn weapon (taser: probes / re-cycle while wired / drive-stun < 1 m; pistol), target = aimed char (0 = none)
    case reload     // reload the drawn weapon (taser cartridges / pistol magazine)
    case siren      // driver: toggle siren + light bar
    case assign     // supervisor: target = incident id, arg = guard slot (-1 = unassign)
    case backup     // supervisor: CALL BACKUP ping, target = incident id (0 = at my position)
    case ask        // interview question: target = person char id, arg = question index (0...2)
    case accuse     // ACCUSE: target = accused char id, arg = incident id
}

/// What the context button does right now.
enum ContextKind: UInt8 {
    case none = 0, cuff, armbar, ride, getOff, fix, scrub, mop, help, pickUp, trash, drop
    // append only
    case interview  // target = person char id (involved person / witness)
    case lock       // target = exit index (LOCKUP)
    case cctv       // target = incident id being investigated (0 = newest), at the security office CCTV desk
    case search     // target = store index: sweep a store for stragglers (LOCKUP)
}

enum GraphicsQuality: UInt8 { case low = 0, medium, high }

/// The playable maps. Mall.use(kind) switches Mall.shared before a game starts.
enum MapKind: UInt8, CaseIterable, Codable {
    case mall = 0, supermarket, airport
    var title: String {
        switch self {
        case .mall: return "MEGA MALL"
        case .supermarket: return "MALWART SUPERCENTER"
        case .airport: return "DELAYED INTERNATIONAL"
        }
    }
    var blurb: String {
        switch self {
        case .mall: return "3 floors. 60 stores. One fountain guy."
        case .supermarket: return "Aisles, carts, free samples, chaos at checkout."
        case .airport: return "Security lines, gates, baggage claim. Everything is delayed."
        }
    }
}

// MARK: - enums (raw values go over the network: append only)

/// MMA-style moves (ActionKind.move, arg = rawValue). Metadata + combos: Core/Moves.swift.
enum MoveKind: UInt8, CaseIterable {
    case none = 0
    case jab, cross, hook, uppercut, body, block            // standing strikes (+ BLOCK hold)
    case clinch, knee, takedown, release                    // clinch game (TAKEDOWN also from range: double-leg shot)
    case mount, takeBack, groundPound, armbar, choke, cuff  // ground control (side control / mount / back)
    case tackle, slap, sprawl                               // sprint tackle, the slap, NPC takedown defense
}

/// What a guard has in hand. WEAPON toggle cycles HANDS -> TASER -> PISTOL (newbies: no pistol).
enum WeaponKind: UInt8, CaseIterable, Codable {
    case hands = 0, taser, pistol
}

/// Lobby roles: SUPERVISOR (max 1), DETECTIVE (max 1), NEWBIE (any). Perks: Core/RolePerks.swift + Sim/Roles.swift.
enum GuardRole: UInt8, CaseIterable, Codable {
    case newbie = 0, supervisor, detective
    var title: String {
        switch self {
        case .newbie: return "NEWBIE"
        case .supervisor: return "SUPERVISOR"
        case .detective: return "DETECTIVE"
        }
    }
}

/// The 4 playable guards (unique per lobby). `model` = file name of the guard's skinned model (<model>.rcmesh).
enum GuardCharacter: UInt8, CaseIterable, Codable {
    case terry = 0, luke, deb, nacho
    var title: String {
        switch self {
        case .terry: return "TINY TERRY"
        case .luke: return "LUKE WARM"
        case .deb: return "DEPUTY DEB"
        case .nacho: return "SGT. NACHO"
        }
    }
    var model: String {
        switch self {
        case .terry: return "chr_terry"
        case .luke: return "chr_luke"
        case .deb: return "chr_deb"
        case .nacho: return "chr_nacho"
        }
    }
}

/// Buttons that are HELD (PlayerInput.held, sent ~30x/s): the host reads them every tick (bots set Char.held).
struct HoldKeys: OptionSet, Equatable {
    let rawValue: UInt8
    static let block     = HoldKeys(rawValue: 1 << 0)   // BLOCK (guard up while held)
    static let gas       = HoldKeys(rawValue: 1 << 1)   // GAS pedal
    static let brake     = HoldKeys(rawValue: 1 << 2)   // BRAKE / reverse pedal (brake lights)
    static let handbrake = HoldKeys(rawValue: 1 << 3)   // handbrake slide (tire screech)
    static let horn      = HoldKeys(rawValue: 1 << 4)   // horn held (VehFlags.horn)
}

/// Incident flags (IncSnap.flags).
struct IncFlags: OptionSet, Equatable {
    let rawValue: UInt8
    static let scary       = IncFlags(rawValue: 1 << 0)  // scary night callout (fear overlay, night music)
    static let investigate = IncFlags(rawValue: 1 << 1)  // INVESTIGATE stage: interviews, witnesses, CCTV, ACCUSE
    static let surge       = IncFlags(rawValue: 1 << 2)  // part of an overload surge ("ALL UNITS, WE'RE SLAMMED")
    static let backup      = IncFlags(rawValue: 1 << 3)  // supervisor called backup here
    static let solved      = IncFlags(rawValue: 1 << 4)  // the right person was accused (investigation over)
}

/// Investigation clues found so far (IncSnap.clues), shared by the whole team.
struct IncClues: OptionSet, Equatable {
    let rawValue: UInt8
    static let statementA = IncClues(rawValue: 1 << 0)  // statement of suspects[0]
    static let statementB = IncClues(rawValue: 1 << 1)  // statement of suspects[1]
    static let witness1   = IncClues(rawValue: 1 << 2)  // witnesses[0] interviewed
    static let witness2   = IncClues(rawValue: 1 << 3)
    static let witness3   = IncClues(rawValue: 1 << 4)
    static let cctv       = IncClues(rawValue: 1 << 5)  // CCTV reviewed (decisive)
}

/// Vehicle flags (VehSnap.flags).
struct VehFlags: OptionSet, Equatable {
    let rawValue: UInt8
    static let siren      = VehFlags(rawValue: 1 << 0)  // siren wailing
    static let lights     = VehFlags(rawValue: 1 << 1)  // light bar flashing
    static let brake      = VehFlags(rawValue: 1 << 2)  // brake lights
    static let reverse    = VehFlags(rawValue: 1 << 3)  // reverse lights
    static let skid       = VehFlags(rawValue: 1 << 4)  // sliding (tire screech, tire marks)
    static let horn       = VehFlags(rawValue: 1 << 5)  // horn held
    static let headlights = VehFlags(rawValue: 1 << 6)  // headlights on (night)
}

/// Player slot accent colors (name tags, arm bands, HUD). 0xRRGGBB.
let slotColors: [UInt32] = [0xFFC53D, 0x3DD8FF, 0xFF4FA3, 0x7DFF4F]
let maxPlayers = 4
