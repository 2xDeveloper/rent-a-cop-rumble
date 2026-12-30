import Foundation

// Every sound group AudioManager can play. A group = all files App/Resources/Sounds/sfx_<group><n>.caf (variants
// 1...n, or a single sfx_<group>.caf). A group without a file plays its `fallback` group, or nothing.
// Tests/HeadlessAudio reads THIS file (the `case` lines of `enum Snd` and `enum MusicFile`) and checks every name
// against the file list in its manifest, so keep one name per identifier and no other enums in this file.

enum Snd: String, CaseIterable {
    // general
    case alarm, armbar, back, bell, buzzer, cheer, coin, cry, cuff, error, escFix, escStop, glass, grab, grunt
    case horn, hornB, landSoft, laugh, mop, ohh, ooh, pickup, pop, punch, ready, runover, scream, scrub
    case slap, slip, smash, splash, splat, spray, squelch, start, staticBurst, step, stingEnd, stingFired
    case stingGood, stingStart, tackle, tap, taserScream, taserZap, thud, whoosh
    // combat
    case punchLight, punchHeavy, punchBody, koHit, block, parry, bodyfall, bodyfallOut
    case scuffle, squeak, grapple, chokeStruggle, snore, pain, effort, screamMale
    // weapons
    case taserPop, probeHit, taserClick, taserReload, taserArm
    case gunIn, gunOut, casing, gunReload, dryFire, gunDraw, holster
    // vehicles
    case carDoorOpen, carDoorClose, carHorn, skid, handbrake, engineStart, sirenChirp
    // radio + ui
    case radioBeep, radioAlert, cctvBeep
    // night + horror
    case stinger, stingerLow, stingBreath, heartbeat, creak, lightsOff, lightsOn, flicker, shutter, doorSlam
    // monster
    case roar, growl, monsterSniff, monsterYelp, monsterStep
    // crowd
    case applause, crowdLaugh, gasp
    // footsteps by surface
    case stepTile, stepCarpet, stepConcrete, stepAsphalt, stepMetal
    // loops (seamless; one file each)
    case loopCrowd, loopEsc, loopFountain, loopScooter, loopCart, loopTaser
    case loopEngineIdle, loopEngineDrive, loopSiren, loopSkid, loopHorn, loopMonsterBreath

    /// Played instead when this group has no file (nil = silent).
    var fallback: Snd? {
        switch self {
        case .punchLight, .punchHeavy, .punchBody, .koHit: return .punch
        case .block, .grapple, .scuffle: return .grab
        case .parry: return .slap
        case .bodyfall, .bodyfallOut: return .thud
        case .pain, .effort: return .grunt
        case .screamMale: return .scream
        case .taserPop, .probeHit: return .taserZap
        case .carHorn: return .hornB
        case .skid: return .slip
        case .carDoorOpen, .carDoorClose, .holster, .gunDraw, .taserArm, .taserReload: return .pickup
        case .gasp: return .ooh
        case .crowdLaugh: return .laugh
        case .applause: return .cheer
        case .radioBeep, .radioAlert, .cctvBeep: return .squelch
        case .stepTile, .stepCarpet, .stepConcrete, .stepAsphalt, .stepMetal: return .step
        case .monsterStep: return .thud
        case .stingerLow, .stingBreath: return .stinger
        default: return nil
        }
    }

    /// 2D-only UI / sting sounds: never pitch-varied.
    var noPitch: Bool {
        switch self {
        case .stingGood, .stingStart, .stingEnd, .stingFired, .bell, .coin, .tap, .back, .ready, .start, .error,
             .squelch, .staticBurst, .alarm, .buzzer, .horn, .hornB, .carHorn, .radioBeep, .radioAlert, .cctvBeep,
             .stinger, .stingerLow, .stingBreath, .sirenChirp:
            return true
        default: return false
        }
    }

    /// Minimum seconds between two plays of this group (anti-spam). 0 = no limit.
    var cooldown: Float {
        switch self {
        case .punch, .slap, .punchLight, .punchHeavy, .punchBody: return 0.05
        case .grunt, .pain: return 0.14
        case .effort: return 0.3
        case .thud, .bodyfall, .bodyfallOut: return 0.07
        case .scream, .screamMale, .taserScream: return 0.3
        case .laugh, .crowdLaugh: return 0.4
        case .spray, .alarm: return 0.9
        case .glass: return 0.25
        case .smash: return 0.15
        case .step, .stepTile, .stepCarpet, .stepConcrete, .stepAsphalt, .stepMetal, .monsterStep: return 0
        case .whoosh: return 0.12
        case .cheer, .ooh, .gasp, .applause: return 0.8
        case .cry: return 1.0
        case .horn, .carHorn: return 0.3
        case .hornB: return 0.2
        case .coin: return 0.1
        case .splash, .slip, .grab: return 0.1
        case .cuff: return 0.15
        case .pop: return 0.08
        case .scrub, .mop: return 0.5
        case .taserZap, .taserPop: return 0.08
        case .armbar: return 0.4
        case .scuffle, .squeak, .grapple: return 0.25
        case .gunIn, .gunOut: return 0.06
        case .casing: return 0.05
        case .roar: return 1.2
        case .growl, .monsterSniff: return 1.5
        case .stinger, .stingerLow, .stingBreath: return 2.5
        case .creak, .flicker: return 1.0
        case .heartbeat: return 0.2
        case .shutter: return 0.5
        default: return 0.04
        }
    }
}

/// Streamed stereo files in App/Resources/Music (mus_<name>.m4a music, amb_<name>.m4a ambience beds).
enum MusicFile: String, CaseIterable {
    case mus_menu, mus_shift, mus_action, mus_blackFriday, mus_report, mus_fired
    case mus_night, mus_lockup, mus_monster, mus_investigate
    case amb_mallDay, amb_mallNight, amb_lotDay, amb_lotNight
}
