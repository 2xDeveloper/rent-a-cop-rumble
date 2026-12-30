import Foundation
import simd

// What the SwiftUI HUD shows, built from the snapshot ~15x/s on the render thread (then published on main).
// GameSession only calls HUDBuilder.build and reads guide / guideTarget. Button OPTIONS come from ActionOptions.find
// (primary + fan + weapon + fire + wiggle + drive pad). Also here: the role-filtered radio stack (ASSIGN / CALL
// BACKUP), the interview panel, fear, the backup ping. More builder parts: HUDBuilderParts.swift.

struct RadioItem: Equatable {
    var id: IncID
    var kind: IncKind
    var title: String
    var place: String       // "GAMESTONK · L2"
    var dist: Int           // meters
    var floor: Int          // target level - my level
    var level: Int          // target level 0...2
    var line: String        // latest dispatcher callout for it
    var timeLeft: Float
    // assignments, investigations, LOCKUP
    var flags: IncFlags = []
    var assigned: Int = -1          // guard slot the supervisor assigned (-1 = nobody)
    var assignedName: String = ""
    var mine: Bool = false          // assigned to me
    var age: Float = 0              // seconds since it started
    var clues: Int = 0              // investigation clues the team has
    var progress: Float = 0         // LOCKUP checklist / fix progress
    var hint: String = ""           // newbie extra radio hint
}

struct ObjectiveInfo: Equatable {
    var icon: String
    var title: String
    var place: String
    var dist: Int
    var rel: Float          // radians relative to where I look; > 0 = to my left
    var floor: Int          // target level - my level
    var hint: String        // "TAKE ESCALATOR ↑ L3"
    var isTask: Bool
    var color: UInt32
    // roles
    var assigned: Bool = false      // the supervisor gave it to me
    var extra: String = ""          // newbie extra hint ("Sprint at him. TACKLE. CUFF.")
}

struct TaskInfo: Equatable {
    var text: String
    var progress: Float
}

struct TeamRow: Equatable {
    var slot: Int
    var name: String
    var points: Int
    var me: Bool
    var down: Bool
    // lobby picks
    var character: GuardCharacter = .terry
    var role: GuardRole = .newbie
}

struct PopupItem: Identifiable, Equatable {
    var id: Int
    var text: String
    var style: Int          // 0 good, 1 bad, 2 big gold, 3 info
    var age: Float
}

struct BannerItem: Equatable {
    var id: Int
    var title: String
    var sub: String
    var age: Float
    var red: Bool
    var icon: String = ""   // SF symbol in front of the title
}

struct AimInfo: Equatable {
    var text: String
    var color: UInt32       // 0xRRGGBB
    var dist: Float = 0     // meters (taser range color)
}

/// A teammate's CALL BACKUP ping (HUD marker + compass), ~25 s.
struct BackupPing: Equatable {
    var pos: V3
    var level: Int
    var by: String
    var slot: Int
    var age: Float
    var inc: IncID = 0
    var dist: Int = 0
    var rel: Float = 0
    var floor: Int = 0
}

/// The interview panel (statement being taken / taken, questions, case notes, ACCUSE).
struct AccuseTarget: Equatable {
    var id: CharID
    var who: String
}

struct InterviewInfo: Equatable {
    var inc: IncID
    var speaker: CharID         // 0 = case notes only (opened from the radio stack)
    var who: String             // "THE GUY IN THE RED TANK TOP"
    var tag: String             // "WITNESS" / "INVOLVED" / "CCTV" / "CASE"
    var progress: Float         // 0...1 while the statement is being taken, 1 = done
    var statement: String
    var lie: Bool               // detectives: "doesn't add up"
    var accuse: [AccuseTarget]
    var notes: [String]         // team case notes (newest last)
    var clueCount: Int
    var solved: Bool
    var title: String = "ASSAULT REPORT"
}

struct HUDState {
    // top bar
    var clockText: String = "4:00 PM"
    var shift: Int = 1
    var phase: ShiftPhase = .briefing
    var rating: Float = Tune.ratingStart
    var stolen: Int = 0
    var damage: Int = 0
    var yaw: Float = 0
    var guide: [V3] = []            // GPS path for the renderer (LocalView.guide)
    var guideTarget: V3? = nil

    // my guard
    var myName: String = ""
    var held = false
    var downText: String? = nil     // knocked down / getting up / tased / pinned / mounted...
    var riding = false
    var holding = false
    var tased = false
    var reload: Float = 0           // 0...1 while the taser reloads
    var tackleCD: Float = 0         // 0...1 remaining
    var context: ContextChoice? = nil
    var hitFlash: Float = 0
    var myPoints: Int = 0

    // lists
    var radio: [RadioItem] = []
    var objInc: IncID = 0           // the incident the guide points at (0 = a task or nothing)
    var objective: ObjectiveInfo? = nil
    var task: TaskInfo? = nil
    var team: [TeamRow] = []
    var popups: [PopupItem] = []
    var banner: BannerItem? = nil
    var aim: AimInfo? = nil
    var tip: String? = nil
    var radioFlash: Float = 0       // > 0 right after a new callout (card pops)

    // who I am
    var mySlot: Int = 0
    var role: GuardRole = .newbie
    var character: GuardCharacter = .terry
    var eye: V3 = .zero
    var pitch: Float = 0
    // buttons (ActionOptions.find, grouped)
    var primary: ActionOption? = nil
    var fan: [ActionOption] = []        // stable order (muscle memory), max 4
    var weaponOpt: ActionOption? = nil
    var fireOpt: ActionOption? = nil
    var reloadOpt: ActionOption? = nil
    var wiggleOpt: ActionOption? = nil
    var drive: [ActionOption] = []
    var weapon: WeaponKind = .hands
    var gear = GuardGear()
    var flashMove: MoveKind = .none     // my last strike (bots too): the fan button "presses" itself
    var flashT: Float = 9
    var fireFlash: Float = 0
    var modeKey: Int = 0                // changes when the button layout changes: held keys are released
    // vehicles
    var seat: Int = -1                  // -1 none, 0 driver, 1...3 passenger
    var vehKind: VehKind? = nil
    var vehSpeed: Float = 0             // m/s
    var siren = false
    var chaseCam = false
    // radio stack
    var radioCount: Int = 0             // active callouts I can see
    var surgeOn = false                 // a surge is running (red badge)
    var backupCD: Float = 0             // my CALL BACKUP cooldown (s)
    var backup: BackupPing? = nil
    var interview: InterviewInfo? = nil
    // mood
    var fear: Float = 0
    var scare: Float = 0                // jump-scare flash 0...1

    // builder internals
    var guideT: Float = 9
    var guideKey: Int = -1
    var pathLen: Float = 0
    var lines: [IncID: String] = [:]
    var places: [IncID: String] = [:]
    var lastPos: V3 = .zero
    var lastYaw: Float = 0
    var haveLast = false
    var walked: Float = 0
    var turned: Float = 0
    var punchCount = 0
    var reloadT: Float = 0
    var tipsDone: UInt32 = 0
    var tipCur = -1
    var tipT: Float = 0
    var bannerKeys: Set<String> = []
    var nextId = 1
    // builder internals
    var evMove: MoveKind = .none        // last strike from my own events (bots / lag)
    var evMoveAge: Float = 99
    var assignInc: IncID = 0            // last callout assigned to me...
    var assignSel: IncID = 0            // ...and what was selected when it came in (a new pick overrides it)
    var notes: [IncID: [String]] = [:]  // case notes heard (statements + clues), per incident
    var prevAct: Act = .none
    var interviewAge: Float = 99        // s since my act was .interview / .inspect
    var drewWeapon = false
    var prevCtx: ContextKind = .none     // last build's primary context (CCTV desk detection)
    var prevCtxTarget: UInt16 = 0
}

enum IncMeta {
    static func title(_ k: IncKind, variant: UInt8 = 0) -> String {
        switch k {
        case .shoplifter: return "SHOPLIFTER"
        case .pickpocket: return "PICKPOCKET"
        case .fight: return "FIGHT"
        case .tagger: return "TAGGER"
        case .smasher: return "SMASHER"
        case .angryGuest: return "ANGRY GUEST"
        case .fountainGuy: return "FOUNTAIN GUY"
        case .lostKid: return "LOST KID"
        case .raccoon: return "RACCOON"
        case .mascot: return "ROGUE MASCOT"
        case .skaters: return "SKATERS"
        case .influencer: return "INFLUENCER"
        case .lotionGuy: return "LOTION GUY"
        case .spill: return "SPILL"
        case .broken: return variant == 1 ? "DEAD ESCALATOR" : (variant == 2 ? "FLICKERING SIGN" : "SPARKING PANEL")
        // short (big text, few words)
        case .clawKid: return "CLAW MACHINE KID"
        case .massageHog: return "MASSAGE CHAIR HOG"
        case .proposal: return "ESCALATOR PROPOSAL"
        case .sampleBandit: return "SAMPLE BANDIT"
        case .santaBrawl: return "SANTA BRAWL"
        case .kiddieRider: return "KIDDIE CAR JOYRIDE"
        case .dispute: return "ASSAULT REPORT"
        case .lightsOut: return "LIGHTS OUT"
        case .mannequin: return "MOVING MANNEQUIN"
        case .restroomCry: return "CRYING IN THE RESTROOM"
        case .lockup: return "LOCK UP"
        case .monster: return "SOMETHING OUTSIDE"
        }
    }
    static func icon(_ k: IncKind) -> String {
        switch k {
        case .shoplifter: return "bag.fill"
        case .pickpocket: return "hand.raised.fill"
        case .fight: return "figure.boxing"
        case .tagger: return "paintbrush.pointed.fill"
        case .smasher: return "hammer.fill"
        case .angryGuest: return "megaphone.fill"
        case .fountainGuy: return "drop.fill"
        case .lostKid: return "figure.and.child.holdinghands"
        case .raccoon: return "pawprint.fill"
        case .mascot: return "fork.knife"
        case .skaters: return "figure.skating"
        case .influencer: return "camera.fill"
        case .lotionGuy: return "hands.sparkles.fill"
        case .spill: return "exclamationmark.triangle.fill"
        case .broken: return "wrench.and.screwdriver.fill"
        case .clawKid: return "gamecontroller.fill"
        case .massageHog: return "chair.lounge.fill"
        case .proposal: return "heart.fill"
        case .sampleBandit: return "takeoutbag.and.cup.and.straw.fill"
        case .santaBrawl: return "gift.fill"
        case .kiddieRider: return "car.fill"
        case .dispute: return "questionmark.bubble.fill"
        case .lightsOut: return "lightbulb.slash.fill"
        case .mannequin: return "figure.stand"
        case .restroomCry: return "drop.triangle.fill"
        case .lockup: return "lock.shield.fill"
        case .monster: return "exclamationmark.octagon.fill"
        }
    }
    static func color(_ k: IncKind) -> UInt32 {
        switch k {
        case .shoplifter, .pickpocket, .smasher, .fight: return 0xFF5C5F
        case .tagger, .angryGuest, .mascot, .influencer, .lotionGuy: return 0xFFC53D
        case .fountainGuy, .skaters: return 0x3DD8FF
        case .lostKid, .raccoon: return 0x7DFF4F
        case .spill, .broken: return 0xFF9F43
        case .clawKid, .massageHog, .proposal, .sampleBandit, .kiddieRider: return 0xFFC53D
        case .santaBrawl, .dispute: return 0xFF5C5F
        case .lightsOut, .mannequin, .restroomCry, .monster: return 0xB07CFF
        case .lockup: return 0x7DFF4F
        }
    }
    /// Used when Lines has no "disp.<kind>" entry (yet).
    static func fallbackLine(_ k: IncKind) -> String {
        switch k {
        case .shoplifter: return "Possible shoplifter at {store}, {level}. Big pockets, acting casual."
        case .pickpocket: return "Wallets going missing near {store}, {level}. Keep your eyes open."
        case .fight: return "Fight near {store}, {level}. Two adults. Allegedly."
        case .tagger: return "Somebody is spray painting {store}, {level}. It's not even good."
        case .smasher: return "A guest is destroying something at {store}, {level}."
        case .angryGuest: return "A guest at {store}, {level} wants a manager. You're the manager."
        case .fountainGuy: return "There's a man in the fountain. Again. Same man."
        case .lostKid: return "Lost child near {store}, {level}. Bring them to the Info Desk."
        case .raccoon: return "Raccoon in the food court. It has fries. It will not share."
        case .mascot: return "The hot dog is loose near {store}, {level}. Do not engage with mustard."
        case .skaters: return "Teens skating the concourse near {store}, {level}."
        case .influencer: return "Influencer blocking the way near {store}, {level}. Ring light and all."
        case .lotionGuy: return "Lotion guy is chasing shoppers near {store}, {level}."
        case .spill: return "Spill near {store}, {level}. Somebody is about to fall."
        case .broken: return "Something is broken near {store}, {level}."
        case .clawKid: return "There is a child inside the claw machine near {store}, {level}. He is not a prize."
        case .massageHog: return "A man has been in the massage chair near {store} for four hours. He is now part of it."
        case .proposal: return "Someone is proposing on the escalator, {level}. Traffic has stopped for love."
        case .sampleBandit: return "Free-sample bandit at the food court. Free means one, sir."
        case .santaBrawl: return "Mall Santa is fighting near {store}, {level}. Do not tell the kids."
        case .kiddieRider: return "Adult male on a kiddie car near {store}, {level}. It is going faster than it should."
        case .dispute: return "Assault report near {store}, {level}. Two people, two stories."
        case .lightsOut: return "Lights are out on {level}. Somebody is standing in the dark."
        case .mannequin: return "Camera says a mannequin moved near {store}, {level}. Mannequins don't move."
        case .restroomCry: return "Somebody is crying in the restroom on {level}. The mall closed an hour ago."
        case .lockup: return "Lock every exit and sweep the stores. Then we go home."
        case .monster: return "Something is in the parking lot. It is big. Do not go outside."
        }
    }
    static func archName(_ a: Archetype) -> String {
        switch a {
        case .officer: return "GUARD"
        case .shopper: return "SHOPPER"
        case .teen: return "TEEN"
        case .kid: return "KID"
        case .elder: return "ELDER"
        case .mallWalker: return "MALL WALKER"
        case .parent: return "PARENT"
        case .clerk: return "CLERK"
        case .foodWorker: return "FOOD WORKER"
        case .thief: return "SHOPLIFTER"
        case .pickpocket: return "PICKPOCKET"
        case .brawler: return "BRAWLER"
        case .tagger: return "TAGGER"
        case .smasher: return "SMASHER"
        case .angryGuest: return "ANGRY GUEST"
        case .drunk: return "FOUNTAIN GUY"
        case .mascot: return "MASCOT"
        case .skater: return "SKATER"
        case .influencer: return "INFLUENCER"
        case .lotionGuy: return "LOTION GUY"
        case .cop: return "COP"
        case .raccoon: return "RACCOON"
        case .monster: return "???"
        case .santa: return "SANTA"
        case .mannequin: return "MANNEQUIN"
        case .figure: return "FIGURE"
        }
    }
    static let dayNames = ["MONDAY", "TUESDAY", "FRIDAY NIGHT", "SATURDAY", "BLACK FRIDAY", "OVERTIME"]
    static func dayName(_ shift: Int) -> String { dayNames[max(0, min(shift - 1, dayNames.count - 1))] }
    static let dayLines = ["Nothing ever happens on Mondays.", "Somebody called in sick. Everybody called in sick.",
                           "The teens have found the mall.", "Packed. Nobody touches the last pretzel.",
                           "People will fight over a toaster. Be ready.", "Overtime. Nobody asked. Nobody is paid."]
    static func dayLine(_ shift: Int) -> String { dayLines[max(0, min(shift - 1, dayLines.count - 1))] }
}

enum HUDBuilder {
    /// Shift 1 tutorial tips (controls: the buttons pop up only when they make sense).
    static let tipTexts: [String] = [
        "LEFT thumb walks. Push to the edge to sprint.",
        "RIGHT thumb looks around.",
        "Walk up to someone. Your moves pop up. Hit the GLOWING one next.",
        "Follow the glowing arrows on the floor to the callout.",
        "Suspect is down. Tap CUFF.",
        "Tap RIDE. Yes, scooters can take the escalator.",
        "Tap the button, then stand still till it's done.",
        "WEAPON switches hands, taser, pistol. Then FIRE.",
        "Grabbed? Mash WIGGLE.",
    ]

    static func build(snap: WorldSnapshot, local: LocalView, players: [PlayerInfo], recent: [GameEvent],
                      selected: IncID, prev: HUDState, mall: Mall, dt: Float) -> HUDState {
        var h = prev
        let mins = Int(snap.team.clock)
        let hour = 4 + mins / 60
        h.clockText = String(format: "%d:%02d PM", hour > 12 ? hour - 12 : hour, mins % 60)
        h.shift = Int(snap.team.shift)
        h.phase = snap.team.phase
        h.rating = snap.team.rating
        h.stolen = Int(snap.team.stolen)
        h.damage = Int(snap.team.damage)
        h.yaw = local.yaw

        let slot = local.slot
        let mine = snap.guardChar(slot: slot)
        let myId = local.charId
        let myPos = local.pos
        let myLevel = local.level
        let eye = myPos + V3(0, Tune.eyeHeight, 0)
        func nameOfSlot(_ s: Int) -> String { players.first { $0.slot == s }?.name ?? "GUARD \(s + 1)" }
        func nameOfChar(_ id: CharID) -> String {
            if let c = snap.char(id), c.slot >= 0 { return nameOfSlot(Int(c.slot)) }
            return IncMeta.archName(snap.char(id)?.arch ?? .shopper)
        }
        h.myName = nameOfSlot(slot)
        h.mySlot = slot
        h.role = local.role
        h.character = local.character
        h.eye = eye
        h.pitch = local.pitch

        // ---- my guard state
        h.held = mine?.pose == .held
        h.riding = mine?.pose == .ride
        h.holding = (mine?.hold ?? 0) != 0 || local.holding != 0
        h.tased = mine?.pose == .tased
        h.downText = downText(mine)
        h.myPoints = Int(snap.stats[min(max(slot, 0), maxPlayers - 1)].points)

        // hit flash, combo + fire flashes, my own events
        let hitNow = scanHits(&h, recent: recent, myId: myId, myPos: myPos)
        h.hitFlash = max(hitNow, max(0, prev.hitFlash - dt * 2.4))
        h.evMoveAge += dt
        h.flashT += dt
        h.fireFlash = max(0, h.fireFlash - dt * 4)
        h.scare = max(0, h.scare - dt * 2.2)
        h.backupCD = max(0, h.backupCD - dt)

        // ---- buttons (options) + vehicle seat
        buildOptions(&h, snap: snap, local: local, mine: mine, eye: eye, mall: mall)
        h.fear = local.fear

        // ---- movement trackers for the tutorial
        if h.haveLast {
            let step = dist2(myPos, h.lastPos)
            if step < 2 { h.walked += step }
            h.turned += abs(wrapAngle(local.yaw - h.lastYaw))
        }
        h.lastPos = myPos; h.lastYaw = local.yaw; h.haveLast = true

        // ---- incidents: radio list + objective
        func storeFor(_ inc: IncSnap) -> String {
            if inc.store >= 0 && Int(inc.store) < mall.stores.count { return mall.stores[Int(inc.store)].name }
            if inc.kind == .fountainGuy { return "THE FOUNTAIN" }
            if inc.kind == .monster || MallLot.isOutside(mall, xz(inc.pos)) { return "THE PARKING LOT" }
            var best: Float = .greatestFiniteMagnitude
            var name = "THE CONCOURSE"
            let lv = min(2, max(0, Int(inc.level)))
            let p = xz(inc.pos)
            for s in mall.stores where s.level == lv && s.kind != .security && s.kind != .restroom {
                let d = simd_length_squared(s.doorOut - p)
                if d < best { best = d; name = s.name }
            }
            return name
        }
        func levelName(_ l: Int) -> String { Mall.levelNames[min(2, max(0, l))] }
        func fillLine(_ s: String, _ inc: IncSnap) -> String {
            Lines.fill(s, store: storeFor(inc), level: levelName(Int(inc.level)), exit: "", name: "", n: 0)
        }

        // new callout lines from events
        for e in recent {
            switch e.kind {
            case .incidentNew, .incidentUpdate, .radio:
                let id = IncID(truncatingIfNeeded: e.value)
                guard let inc = snap.inc(id) else { continue }
                let raw = Lines.text(e.text, variant: Int(id))
                if !raw.isEmpty { h.lines[id] = fillLine(raw, inc) }
                if e.kind == .incidentNew && radioVisible(inc, h: h, myPos: myPos, myLevel: myLevel) { h.radioFlash = 4 }
            default: break
            }
        }
        h.radioFlash = max(0, h.radioFlash - dt)

        var items: [RadioItem] = []
        items.reserveCapacity(10)
        var surge = false
        for inc in snap.incs where inc.state == .active {
            if !radioVisible(inc, h: h, myPos: myPos, myLevel: myLevel) { continue }
            let lv = min(2, max(0, Int(inc.level)))
            let d = dist2(inc.pos, myPos)
            var line = h.lines[inc.id] ?? ""
            if line.isEmpty {
                var raw = Lines.text("disp.\(inc.kind)", variant: Int(inc.id))
                if raw.isEmpty { raw = IncMeta.fallbackLine(inc.kind) }
                line = fillLine(raw, inc)
                h.lines[inc.id] = line
            }
            var place = h.places[inc.id] ?? ""
            if place.isEmpty { place = storeFor(inc); h.places[inc.id] = place }
            var it = RadioItem(id: inc.id, kind: inc.kind, title: IncMeta.title(inc.kind, variant: inc.variant),
                               place: "\(place) · \(levelName(lv))", dist: Int(d), floor: lv - myLevel, level: lv, line: line, timeLeft: inc.timeLeft)
            it.flags = inc.flags
            if inc.flags.contains(.investigate) && !it.title.hasPrefix("CASE") { it.title = "CASE: " + it.title }
            it.assigned = Int(inc.assigned)
            it.assignedName = inc.assigned >= 0 ? nameOfSlot(Int(inc.assigned)) : ""
            it.mine = Int(inc.assigned) == slot
            it.age = inc.t
            it.clues = clueCount(inc.clues)
            it.progress = inc.progress
            if RolePerks.extraHints(local.role) { it.hint = newbieHint(inc.kind) }
            if inc.flags.contains(.surge) { surge = true }
            items.append(it)
        }
        sortRadio(&items)
        h.radioCount = items.count
        h.surgeOn = surge
        if items.count > 10 { items.removeLast(items.count - 10) }
        h.radio = items
        if h.lines.count > 40 {   // forget old incidents
            let alive = Set(snap.incs.map { $0.id })
            h.lines = h.lines.filter { alive.contains($0.key) }
            h.places = h.places.filter { alive.contains($0.key) }
            h.notes = h.notes.filter { alive.contains($0.key) }
        }

        // personal task for my slot
        var myTask: TaskSnap? = nil
        for t in snap.tasks where Int(t.slot) == slot && t.kind != .none { myTask = t; break }
        if let t = myTask {
            var raw = Lines.text(t.text, variant: slot)
            if raw.isEmpty { raw = "Patrol task." }
            var storeName = ""
            if t.store >= 0 && Int(t.store) < mall.stores.count { storeName = mall.stores[Int(t.store)].name }
            var exitName = "doors"
            var bestE: Float = .greatestFiniteMagnitude
            for ex in mall.exits {
                let d = simd_length_squared(ex.inside - xz(t.target))
                if d < bestE { bestE = d; exitName = ex.name.capitalized }
            }
            h.task = TaskInfo(text: Lines.fill(raw, store: storeName, level: levelName(Int(t.level)), exit: exitName), progress: t.progress)
        } else {
            h.task = nil
        }

        // objective: assigned to me (until I pick another), the one I picked, LOCKUP / monster, nearest; else my task
        var objPos: V3? = nil
        var objLevel = myLevel
        var key = -1
        var info: ObjectiveInfo? = nil
        let objItem = pickObjective(&h, items: items, selected: selected, recent: recent, myId: myId)
        if let it = objItem, let inc = snap.inc(it.id) {
            objPos = inc.pos
            objLevel = min(2, max(0, Int(inc.level)))
            key = Int(it.id)
            h.objInc = it.id
            info = ObjectiveInfo(icon: IncMeta.icon(it.kind), title: it.title, place: it.place, dist: it.dist, rel: 0, floor: it.floor,
                                 hint: "", isTask: false, color: IncMeta.color(it.kind), assigned: it.mine, extra: it.hint)
        } else if let t = myTask {
            objPos = t.target
            objLevel = min(2, max(0, Int(t.level)))
            key = 100_000 + Int(t.kind.rawValue) * 10 + Int(t.text)
            h.objInc = 0
            var place = ""
            if t.store >= 0 && Int(t.store) < mall.stores.count { place = mall.stores[Int(t.store)].name + " · " }
            info = ObjectiveInfo(icon: "checklist", title: "PATROL TASK", place: place + levelName(objLevel), dist: Int(dist2(t.target, myPos)), rel: 0,
                                 floor: objLevel - myLevel, hint: "", isTask: true, color: 0x7DFF4F)
        } else {
            h.objInc = 0
        }

        // ---- GPS guide (recomputed ~2x a second)
        h.guideT += dt
        if let tp = objPos, var inf = info {
            let moved = key != h.guideKey
            if moved || h.guideT >= 0.5 {
                h.guideT = 0
                h.guideKey = key
                let path = Nav.path(mall, from: myPos, level: myLevel, to: tp, level: objLevel)
                var g: [V3] = []
                g.reserveCapacity(path.count + 1)
                g.append(myPos)
                var len: Float = 0
                var prevP = myPos
                for np in path { g.append(np.pos); len += simd_length(np.pos - prevP); prevP = np.pos }
                h.guide = path.isEmpty ? [] : g
                h.pathLen = path.isEmpty ? dist2(tp, myPos) : len
                h.guideTarget = tp
                // escalator hint
                var hint = ""
                if objLevel != myLevel {
                    let up = objLevel > myLevel
                    let hasEsc = path.contains { $0.esc >= 0 }
                    hint = (hasEsc ? "TAKE ESCALATOR " : "GO ") + (up ? "↑ " : "↓ ") + levelName(objLevel)
                }
                h.objective = ObjectiveInfo(icon: inf.icon, title: inf.title, place: inf.place, dist: inf.dist, rel: 0, floor: inf.floor,
                                            hint: hint, isTask: inf.isTask, color: inf.color, assigned: inf.assigned, extra: inf.extra)
            }
            // cheap per-frame parts: distance, bearing toward the next waypoint
            if var o = h.objective {
                o.title = inf.title; o.place = inf.place; o.floor = inf.floor; o.icon = inf.icon; o.isTask = inf.isTask; o.color = inf.color
                o.assigned = inf.assigned; o.extra = inf.extra
                o.dist = Int(h.guide.isEmpty ? dist2(tp, myPos) : max(0, h.pathLen - 1))
                if mine?.esc ?? -1 >= 0 { o.hint = objLevel > myLevel ? "RIDING ↑ \(levelName(objLevel))" : "RIDING ↓ \(levelName(objLevel))" }
                if objLevel == myLevel { o.hint = "" }
                var aimAt = tp
                for k in 1..<max(1, h.guide.count) where dist2(h.guide[k], myPos) > 3 { aimAt = h.guide[k]; break }
                let d = V2(aimAt.x - myPos.x, aimAt.z - myPos.z)
                o.rel = simd_length(d) < 0.5 ? 0 : wrapAngle(yawOf(d) - local.yaw)
                h.objective = o
                inf = o
            }
            // arrived: hide the path
            if dist2(tp, myPos) < 2.5 && objLevel == myLevel { h.guide = [] }
        } else {
            h.objective = nil
            h.guide = []
            h.guideTarget = nil
            h.guideKey = -1
        }

        // ---- team list
        var rows: [TeamRow] = []
        for p in players.sorted(by: { $0.slot < $1.slot }) {
            let s = min(max(p.slot, 0), maxPlayers - 1)
            let c = snap.guardChar(slot: p.slot)
            let down = c.map { $0.pose == .down || $0.pose == .tased || $0.pose == .getUp || $0.pose.isGrappleBottom } ?? false
            rows.append(TeamRow(slot: p.slot, name: p.name, points: Int(snap.stats[s].points), me: p.slot == slot, down: down,
                                character: p.character, role: p.role))
        }
        h.team = rows

        // ---- aim target under the crosshair
        h.aim = nil
        if local.firstPerson, local.pose == .stand || local.pose == .ride {
            let dir = lookDir(yaw: local.yaw, pitch: local.pitch)
            var bestT: Float = h.weapon == .pistol ? 40 : (h.weapon == .taser ? 12 : 9)
            var best: CharSnap? = nil
            for c in snap.chars where c.id != myId && c.pose != .gone {
                if abs(c.pos.y - myPos.y) > 3.5 { continue }
                let cy: Float = c.arch == .raccoon ? 0.25 : (c.arch == .kid ? 0.6 : (c.arch == .monster ? 1.5 : 0.95))
                let v = c.pos + V3(0, cy, 0) - eye
                let t = simd_dot(v, dir)
                if t < 0.3 || t > bestT { continue }
                let perp = simd_length(v - dir * t)
                let tol: Float = (c.arch == .raccoon ? 0.3 : (c.arch == .monster ? 1.0 : 0.5)) + t * 0.035
                if perp < tol { bestT = t; best = c }
            }
            if let c = best {
                let d = dist2(c.pos, myPos)
                if c.arch == .officer {
                    h.aim = AimInfo(text: "COWORKER · \(nameOfSlot(Int(c.slot)))", color: slotColors[min(max(Int(c.slot), 0), 3)], dist: d)
                } else if c.arch == .monster {
                    h.aim = AimInfo(text: "???", color: 0xB07CFF, dist: d)
                } else if c.flags.contains(.following) {
                    h.aim = AimInfo(text: "LOST KID", color: 0x7DFF4F, dist: d)
                } else if c.flags.contains(.suspect) {
                    h.aim = AimInfo(text: "SUSPECT · \(IncMeta.archName(c.arch))", color: 0xFF5C5F, dist: d)
                } else if c.flags.contains(.witness) {
                    h.aim = AimInfo(text: "WITNESS", color: 0x7FD4FF, dist: d)
                } else if c.flags.contains(.involved) {
                    h.aim = AimInfo(text: "INVOLVED · \(IncMeta.archName(c.arch))", color: 0xFFC53D, dist: d)
                } else {
                    h.aim = AimInfo(text: "CIVILIAN · \(IncMeta.archName(c.arch))", color: 0xDDE4F5, dist: d)
                }
            }
        }

        // ---- popups
        var popups = h.popups
        for i in popups.indices { popups[i].age += dt }
        popups.removeAll { $0.age > 2.4 }
        func addPopup(_ text: String, _ style: Int) {
            if text.isEmpty { return }
            popups.append(PopupItem(id: h.nextId, text: text, style: style, age: 0)); h.nextId += 1
            if popups.count > 5 { popups.removeFirst() }
        }
        for e in recent {
            switch e.kind {
            case .points where e.a == myId && myId != 0 && e.value != 0:
                let why = Lines.text(e.text).uppercased()
                let v = Int(e.value)
                addPopup("\(v > 0 ? "+" : "−")\(abs(v)) \(why)".trimmingCharacters(in: .whitespaces), v < 0 ? 1 : (v >= 100 ? 2 : 0))
            case .friendlyFire:
                if e.a == myId && myId != 0 { addPopup("FRIENDLY FIRE · \(nameOfChar(e.b))", 1) }
                else { addPopup("\(nameOfChar(e.a)) HIT \(nameOfChar(e.b))", 3) }
            case .popup:
                if dist2(e.pos, myPos) < 30 { addPopup(Lines.text(e.text).uppercased(), Int(e.value)) }
            // control feedback (the host pops the KOs / subs itself)
            case .taserEmpty where e.a == myId && myId != 0: addPopup("EMPTY · RELOAD", 3)
            case .dryFire where e.a == myId && myId != 0: addPopup("CLICK · RELOAD", 3)
            case .fumble where e.a == myId && myId != 0: addPopup("BUTTERFINGERS · PICK IT UP", 1)
            case .backupCall where e.a == myId && myId != 0: addPopup("BACKUP CALLED", 3)
            case .assigned where e.b == myId && myId != 0 && e.value != 0 && e.a != 0 && e.a != myId:
                addPopup("ASSIGNED · \(nameOfChar(e.a))", 3)
            case .straggler where e.b == myId && myId != 0: addPopup("FOUND ONE", 0)
            default: break
            }
        }
        h.popups = popups

        // ---- banners (shift, surge, lockup, monster, assigned, backup, case results)
        scanBanners(&h, snap: snap, recent: recent, myId: myId, myPos: myPos, myLevel: myLevel, dt: dt, name: nameOfChar)

        // ---- backup ping + interview panel
        updateBackup(&h, snap: snap, recent: recent, myId: myId, myPos: myPos, myLevel: myLevel, yaw: local.yaw, dt: dt, name: nameOfChar)
        updateInterview(&h, snap: snap, recent: recent, local: local, mine: mine, mall: mall, dt: dt, storeFor: storeFor, levelName: levelName)

        // ---- tutorial tips (shift 1)
        h.tip = nil
        if h.weapon != .hands { h.drewWeapon = true }
        let sh = Int(snap.team.shift)
        if sh == 1 && snap.team.phase == .open && h.interview == nil {
            h.tipT += dt
            let ctxKind = h.context?.kind ?? ContextKind.none
            let st = snap.stats[min(max(slot, 0), maxPlayers - 1)]
            let punches = max(h.punchCount, Int(st.punches) + Int(st.strikes))
            let wiggle = h.wiggleOpt != nil
            func done(_ i: Int) -> Bool {
                switch i {
                case 0: return h.walked >= 6
                case 1: return h.turned >= 2
                case 2: return punches >= 3 || (h.fan.isEmpty && h.tipT > 6)
                case 3: return (h.objective?.dist ?? 99) < 14 || h.tipT > 16
                case 4: return ctxKind != .cuff && h.tipT > 1.5
                case 5: return h.riding || (ctxKind != .ride && h.tipT > 1.5)
                case 7: return h.drewWeapon && h.tipT > 1.5 || h.tipT > 10
                case 8: return !wiggle && h.tipT > 1
                default: return !(ctxKind == .fix || ctxKind == .scrub || ctxKind == .mop) && h.tipT > 1.5
                }
            }
            if h.tipCur >= 0, h.tipT > 2.2, done(h.tipCur) { h.tipsDone |= 1 << UInt32(h.tipCur); h.tipCur = -1 }
            if h.tipCur < 0 {
                func trig(_ i: Int) -> Bool {
                    switch i {
                    case 0: return true
                    case 1: return h.tipsDone & 1 != 0
                    case 2: return h.tipsDone & 2 != 0 && !h.fan.isEmpty
                    case 3: return h.tipsDone & 2 != 0 && h.objective != nil
                    case 4: return ctxKind == .cuff
                    case 5: return ctxKind == .ride
                    case 7: return h.tipsDone & 8 != 0 && h.tipT > 20
                    case 8: return wiggle
                    default: return ctxKind == .fix || ctxKind == .scrub || ctxKind == .mop
                    }
                }
                for i in [8, 4, 5, 6, 0, 1, 2, 3, 7] where h.tipsDone & (1 << UInt32(i)) == 0 && trig(i) { h.tipCur = i; h.tipT = 0; break }
            }
            if h.tipCur >= 0 && h.tipCur < tipTexts.count { h.tip = tipTexts[h.tipCur] }
        }

        return h
    }

    /// Big badge text for my guard (knocked down, tased, under someone in a grapple...).
    static func downText(_ mine: CharSnap?) -> String? {
        guard let m = mine else { return nil }
        switch m.pose {
        case .down: return m.act == .sleep ? "ASLEEP" : "KNOCKED DOWN"
        case .getUp: return "GETTING UP"
        case .tased: return "TASED"
        case .pinned: return "ARMBAR"
        case .cuffed: return "CUFFED"
        case .clinched: return "CLINCHED"
        case .takenDown: return "TAKEN DOWN"
        case .sideBottom: return "PINNED"
        case .mountBottom: return "MOUNTED"
        case .backBottom: return m.act == .choked ? "CHOKED" : "BACK TAKEN"
        default: return nil
        }
    }
}
