import Foundation
import simd

// Which mocap clip a character plays for its snapshot state: maps the sim's Pose / Act values (combat, incidents,
// vehicles) to the clip library.
// Locomotion is speed-matched (LocoSet: idle / walk / jog / run / sprint + back / strafe, blended by CharSnap.speed and
// the velocity direction); the upper-body layer (Spine and up) plays `upper` over it; one-shots are time-scaled to the
// sim's durations (MoveInfo startup/active for strikes, Tune times for poses) and run on the snapshot's poseT / actT
// clock so every phone shows the same frame; grapple pairs align from CharSnap.partner (top drives, bottom follows).
// Every Pose and Act is mapped; unknown future cases fall back to locomotion.

enum PairRole: Equatable { case none, top, bottom }

/// Which clock drives a clip: `.pose` = snapshot poseT, `.act` = snapshot actT (deterministic on every phone),
/// `.own` = the animator's accumulated time (loops).
enum ClipClock: Equatable { case own, pose, act }

struct ClipChoice: Equatable {
    var base: String            // full-body clip (loop or one-shot); ignored while `loco` is set (locomotion blend)
    var upper: String? = nil    // upper-body layer (Spine and up), nil = none
    var loop: Bool = true
    // runtime timing
    var loco: LocoSet? = nil    // speed-matched locomotion family
    var from: Float = 0         // base: start time (s) inside the clip
    var to: Float = 0           // base: end time (s), 0 = clip end (one-shots clamp, ping-pong turns here)
    var rate: Float = 1         // base playback rate
    var clock: ClipClock = .own
    var pingPong = false        // base loops back and forth between from and to
    var upperFrom: Float = 0
    var upperRate: Float = 1
    var upperClock: ClipClock = .own
    var upperLoop: Bool = true
    var fade: Float = 0.22      // crossfade into this choice (s)
    var pair: PairRole = .none  // grapple / carry pair role (bottom aligns to the partner's clip)
    var stripYaw = false        // remove the clip's root heading change from the hips (falls, get-ups, tackles)
    var key: Int = 0            // restart token for one-shots (changes -> restart + crossfade)
}

enum CharClipMap {
    private static let fps: Float = 30

    static func choose(_ s: CharSnap) -> ClipChoice {
        // full-body poses first
        switch s.pose {
        case .down: return ClipChoice(base: "laying_moan")                         // ragdoll covers it on screen
        case .getUp: return ClipChoice(base: "getup_back", loop: false, from: 88 / fps, to: 182 / fps, rate: 2.3, clock: .pose, fade: 0.3, stripYaw: true)
        case .tased: return ClipChoice(base: "electrocuted", fade: 0.1)
        case .held: return ClipChoice(base: "being_carried", fade: 0.15, pair: .bottom)
        case .cuffed:
            return ClipChoice(base: "idle", loco: s.speed > 0.3 ? .injured : nil, fade: 0.3)
        case .sit: return ClipChoice(base: "sit", fade: 0.35)
        case .ride:
            if s.act == .honk { return ClipChoice(base: "honk", loop: false, rate: 1.4, clock: .act) }
            return ClipChoice(base: s.act == .drive ? "drive" : "passenger", fade: 0.3)
        case .dive: return ClipChoice(base: "tackle_run", loop: false, from: 28 / fps, to: 62 / fps, rate: 2.2, clock: .pose, fade: 0.1, stripYaw: true)
        case .pinned: return ClipChoice(base: "mount_bottom", fade: 0.25)
        case .pinning: return ClipChoice(base: "armbar_top", fade: 0.25)
        case .swim: return ClipChoice(base: "drunk_walk", rate: 0.6)
        case .clinch:
            switch s.act {
            case .knee: return strikeFull("knee", move: .knee, key: 1)
            case .suplex, .throwing: return ClipChoice(base: "grab_slam", loop: false, from: 60 / fps, rate: 2.0, clock: .act, fade: 0.15, key: 2)
            default: return ClipChoice(base: "strangle", fade: 0.2, pair: .top)
            }
        case .clinched: return ClipChoice(base: "strangled", fade: 0.2, pair: .bottom)
        case .takedown: return ClipChoice(base: "dl_attacker", loop: false, from: 16 / fps, to: 64 / fps, rate: 1.45, clock: .pose, fade: 0.12, pair: .top)
        case .takenDown: return ClipChoice(base: "dl_victim", loop: false, from: 16 / fps, to: 64 / fps, rate: 1.45, clock: .pose, fade: 0.12, pair: .bottom)
        case .sideTop:
            if s.act == .cuff { return cuffPair(top: true) }
            return ClipChoice(base: "dl_attacker", from: 118 / fps, to: 217 / fps, rate: 0.8, pingPong: true, fade: 0.3, pair: .top)
        case .sideBottom:
            if s.act == .cuff { return cuffPair(top: false) }
            return ClipChoice(base: "dl_victim", from: 118 / fps, to: 217 / fps, rate: 0.8, pingPong: true, fade: 0.3, pair: .bottom)
        case .mountTop:
            if s.act == .cuff { return cuffPair(top: true) }
            if s.act == .groundPound { return ClipChoice(base: "ground_pound", rate: 1.7, fade: 0.12, pair: .top) }
            return ClipChoice(base: "mount_top", fade: 0.25, pair: .top)
        case .mountBottom:
            if s.act == .cuff { return cuffPair(top: false) }
            return ClipChoice(base: "mount_bottom", fade: 0.25, pair: .bottom)
        case .backTop:
            if s.act == .cuff { return cuffPair(top: true) }
            return ClipChoice(base: "back_top", rate: s.act == .choke ? 1.4 : 1, fade: 0.25, pair: .top)
        case .backBottom:
            if s.act == .cuff { return cuffPair(top: false) }
            return ClipChoice(base: "back_bottom", rate: s.act == .choked ? 1.6 : 1, fade: 0.25, pair: .bottom)
        case .crouch: return ClipChoice(base: "crouch_walk", loco: .crouch, fade: 0.3)
        case .gone: return ClipChoice(base: "idle", loco: .normal)
        case .stagger:
            switch s.act {
            case .hitBody: return ClipChoice(base: "hit_body", loop: false, rate: 1.3, clock: .pose, fade: 0.08, key: 3)
            case .hitBig, .spin: return ClipChoice(base: "hit_head_big", loop: false, rate: 1.25, clock: .pose, fade: 0.08, key: 4)
            default: return ClipChoice(base: "hit_head", loop: false, rate: 1.3, clock: .pose, fade: 0.08, key: 5)
            }
        case .stand: break
        default: return ClipChoice(base: "idle", loco: .normal)
        }
        // monster
        if s.arch == .monster {
            // crouched / creeping between the parked cars (CharFlags.hiding): the crawl, frozen while it waits
            if s.flags.contains(.hiding) && s.act == .none {
                return ClipChoice(base: "mon_crawl_run", rate: s.speed > 0.3 ? clampf(s.speed / 1.6, 0.4, 2.2) : 0, fade: 0.45)
            }
            switch s.act {
            case .roar, .yell, .scream: return ClipChoice(base: "mon_roar", loop: false, rate: 1.2, clock: .act, fade: 0.2, key: 10)
            case .swipe, .punchL, .punchR, .slap: return ClipChoice(base: "mon_swipe", loop: false, from: 20 / fps, rate: 1.5, clock: .act, fade: 0.12, key: 11)
            case .pounce, .grab: return ClipChoice(base: "mon_jump_attack", loop: false, from: 20 / fps, rate: 1.3, clock: .act, fade: 0.12, key: 12)
            case .carry: return ClipChoice(base: "carry", fade: 0.2, pair: .top)
            default: return ClipChoice(base: "mon_walk", loco: .monster, fade: 0.55)      // it rises slowly
            }
        }
        // standing: locomotion base + upper-body act
        let loco = locoSet(s)
        let base = locomotion(s)
        func up(_ u: String, loop: Bool = true, from: Float = 0, rate: Float = 1, clock: ClipClock = .own, fade: Float = 0.2) -> ClipChoice {
            ClipChoice(base: base, upper: u, loco: loco, upperFrom: from, upperRate: rate, upperClock: clock, upperLoop: loop, fade: fade)
        }
        func full(_ b: String, loop: Bool = true, from: Float = 0, rate: Float = 1, clock: ClipClock = .own, fade: Float = 0.25, key: Int = 0) -> ClipChoice {
            ClipChoice(base: b, loop: loop, from: from, rate: rate, clock: clock, fade: fade, key: key)
        }
        switch s.act {
        case .jab: return strikeUpper("jab", move: .jab, loco: loco, base: base)
        case .cross: return strikeUpper("cross", move: .cross, loco: loco, base: base)
        case .hook: return strikeUpper("hook_l", move: .hook, loco: loco, base: base)
        case .uppercut: return strikeUpper("uppercut", move: .uppercut, loco: loco, base: base)
        case .bodyShot: return strikeUpper("body_shot", move: .body, loco: loco, base: base)
        case .slap: return strikeUpper("slap", move: .slap, loco: loco, base: base)
        case .punchL: return strikeUpper("hook_l", move: .none, loco: loco, base: base)
        case .punchR: return strikeUpper("cross", move: .none, loco: loco, base: base)
        case .driveStun: return strikeUpper("cross", move: .none, loco: loco, base: base)
        case .block: return up("block", fade: 0.1)
        case .knee: return strikeFull("knee", move: .knee, key: 1)
        case .sprawl: return full("sprawl", loop: false, from: 10 / fps, rate: 1.5, clock: .act, fade: 0.12, key: 13)
        case .draw: return up(s.weapon == .hands ? "fight_idle" : "pistol_idle", fade: 0.25)
        case .holster: return ClipChoice(base: base, loco: loco, fade: 0.3)
        case .shoot, .reload: return up("pistol_idle", fade: 0.12)
        case .taser: return up("taser_aim", fade: 0.12)
        case .fumble: return full("disarmed", loop: false, rate: 1.5, clock: .act, fade: 0.15, key: 14)
        case .talk: return full(idleVariant(s, ["talk", "argue"]), fade: 0.35)
        case .interview: return full("talk_ask", fade: 0.35)
        case .accuse: return full("angry_point", loop: false, rate: 1.2, clock: .act, fade: 0.2, key: 15)
        case .shrug: return full("shrug", loop: false, rate: 1.2, clock: .act, fade: 0.2, key: 16)
        case .inspect, .fix, .scrub, .browse, .lockDoor: return full("inspect", rate: 1.0, fade: 0.35)
        case .witness, .point: return full("point_fwd", loop: false, rate: 1.1, clock: .act, fade: 0.25, key: 17)
        case .yell: return full("yell", fade: 0.3)
        case .scream, .terrified, .handsUp: return full("terrified", fade: 0.25)
        case .brawl: return ClipChoice(base: "fight_idle", loco: .fight, fade: 0.25)
        case .cry: return full("cry", fade: 0.35)
        case .crawlBack: return full("crawl_back", fade: 0.25)
        case .phone, .eat: return s.speed > 0.4 ? ClipChoice(base: "text_walk", loco: .text) : full("phone_talk", fade: 0.35)
        case .radioCall: return up("phone_talk", fade: 0.25)
        case .dance: return full("dance", fade: 0.35)
        case .laugh: return full("laugh", fade: 0.35)
        case .cheer, .flex: return full("victory", loop: false, rate: 1.0, clock: .act, fade: 0.3, key: 18)
        case .wave: return up("talk_ask", fade: 0.3)
        case .spray: return up("pistol_idle", fade: 0.25)
        case .smash: return full("rk_boxing", rate: 1.2, fade: 0.25)
        case .cuff: return full("cuff_top", loop: false, from: 24 / fps, rate: 1.6, clock: .act, fade: 0.2, key: 19)
        case .enterCar: return full("enter_car", loop: false, rate: 2.2, clock: .act, fade: 0.15, key: 20)
        case .exitCar: return full("exit_car", loop: false, rate: 2.2, clock: .act, fade: 0.15, key: 21)
        case .carry:
            // carrying someone (GRAB): the carry arms over the walk, the full carry clip standing still
            if s.speed > 0.4 { return ClipChoice(base: base, upper: "carry", loco: loco, fade: 0.25, pair: .top) }
            return ClipChoice(base: "carry", fade: 0.25, pair: .top)
        case .grab: return up("block", fade: 0.12)
        case .throwing: return strikeUpper("cross", move: .none, loco: loco, base: base)
        case .suplex: return full("grab_slam", loop: false, from: 60 / fps, rate: 2.0, clock: .act, fade: 0.15, key: 2)
        case .sleep: return full("laying_moan", fade: 0.4)
        case .roar: return full("yell", fade: 0.25)
        case .swipe, .pounce: return strikeUpper("hook_r", move: .none, loco: loco, base: base)
        case .honk, .drive, .skate, .wiggle, .choke, .choked, .groundPound, .hitHead, .hitBody, .hitBig, .mop, .none: break
        default: break
        }
        if s.flags.contains(.filming) && s.speed < 0.4 { return full("texting", fade: 0.35) }
        if s.weapon == .pistol { return ClipChoice(base: s.speed > 0.4 ? "pistol_walk" : base, upper: "pistol_idle", loco: .pistol, fade: 0.25) }
        if s.weapon == .taser { return ClipChoice(base: base, upper: "taser_aim", loco: loco, fade: 0.25) }
        return ClipChoice(base: base, loco: loco)
    }

    /// Speed-matched locomotion loop name (the animator blends the whole LocoSet; this is the dominant clip).
    static func locomotion(_ s: CharSnap) -> String {
        let set = locoSet(s)
        let v = s.speed
        if v < 0.3 { return set.idle }
        var best = set.chain.first?.id ?? "walk"
        var bd: Float = 1e9
        for c in set.chain where abs(c.anchor - v) < bd { bd = abs(c.anchor - v); best = c.id }
        return best
    }

    static func locoSet(_ s: CharSnap) -> LocoSet {
        if s.arch == .monster { return .monster }
        if s.flags.contains(.fleeing) {
            if s.arch == .thief || s.arch == .pickpocket || s.arch == .tagger || s.arch == .skater { return .thiefRun }
            if s.arch.isInnocent || s.arch == .angryGuest || s.arch == .influencer { return .flee }
        }
        switch s.arch {
        case .officer: return s.weapon == .pistol ? .pistol : .guardIdle
        case .thief, .pickpocket: return .sneak
        case .drunk: return .drunk
        case .elder: return .injured
        case .brawler: return s.flags.contains(.suspect) ? .fight : .normal
        default: break
        }
        if s.flags.contains(.hiding) { return .crouch }
        return idleVariantSet(s)
    }

    /// NPC idle variety (deterministic per seed): most stand, some text, some look around.
    private static func idleVariantSet(_ s: CharSnap) -> LocoSet {
        switch s.arch {
        case .shopper, .teen, .parent, .mallWalker, .influencer:
            let r = hash32(s.seed &+ 0xA11CE) % 10
            if r < 3 { var l = LocoSet.normal; l.idle = "texting"; return l }
            if r < 4 { var l = LocoSet.normal; l.idle = "idle_alert"; return l }
            return .normal
        default: return .normal
        }
    }

    private static func idleVariant(_ s: CharSnap, _ list: [String]) -> String {
        list[Int(hash32(s.seed &+ 77) % UInt32(list.count))]
    }

    /// Upper-body strike: the clip starts a few frames before its impact event and is time-scaled so the impact lands
    /// at the move's active window (MoveInfo startup + active / 2); runs on actT so all phones agree.
    private static func strikeUpper(_ clip: String, move: MoveKind, loco: LocoSet, base: String) -> ClipChoice {
        let (from, rate) = strikeTiming(clip, move: move)
        return ClipChoice(base: base, upper: clip, loco: loco, upperFrom: from, upperRate: rate, upperClock: .act, upperLoop: false, fade: 0.08)
    }

    private static func strikeFull(_ clip: String, move: MoveKind, key: Int) -> ClipChoice {
        let (from, rate) = strikeTiming(clip, move: move)
        return ClipChoice(base: clip, loop: false, from: from, rate: rate, clock: .act, fade: 0.1, key: key)
    }

    static func strikeTiming(_ clip: String, move: MoveKind) -> (from: Float, rate: Float) {
        var impact: Float = 13
        if let c = CharClipLib.clip(clip), let f = CharClipLib.impactFrame(c) { impact = Float(f) }
        let start = max(0, impact - 8)
        var hit: Float = 0.1
        if move != .none { let i = Moves.info(move); hit = max(0.06, i.startup + i.active * 0.5) }
        let rate = clampf(((impact - start) / fps) / hit, 0.8, 2.6)
        return (start / fps, rate)
    }

    private static func cuffPair(top: Bool) -> ClipChoice {
        ClipChoice(base: top ? "cuff_top" : "cuff_bottom", loop: false, from: 30 / fps, rate: 1.6, clock: .act, fade: 0.2,
                   pair: top ? .top : .bottom, key: 30)
    }
}
