import SwiftUI
import simd

// Every HUD state over the live game, for screenshots: `-hudsample <name>` (with -autoplay); `-hudsample tour` cycles
// through all of them, 6 s each.
// Names: patrol (newbie, almost empty), fan (move fan + NEXT glow), ground (mount: CUFF + G&P / ARMBAR), wiggle,
// taser, pistol, drive (patrol car pad), interview (detective panel), radio (supervisor: surge + ASSIGN chips),
// fear (night + lights out), monster, backup (a teammate's ping).
// Menus (RootView `-screen`): lobbyhost (host lobby: 4 guard cards + roles, taken ones greyed), lobby (client view),
// select (customize: guard cards + role + gamer tag), pause, report.

enum HUDSamples {
    static let name: String? = DevArgs.value("-hudsample")
    static let start = Date()
    static let tour = ["patrol", "fan", "ground", "wiggle", "taser", "pistol", "drive", "interview", "radio", "fear", "monster", "backup"]
    static let period: Double = 6

    static func tourName(at d: Date) -> String {
        tour[Int(max(0, d.timeIntervalSince(start)) / period) % tour.count]
    }

    private static func move(_ m: MoveKind, next: Bool = false, prio: Int = 20) -> ActionOption {
        let inf = Moves.info(m)
        var o = ActionOption(kind: .move, move: m, target: 7, label: inf.label, icon: inf.icon, slot: .fan, prio: next ? 50 : prio)
        o.next = next
        if m == .block { o.hold = true; o.holdKey = .block }
        return o
    }

    private static func weaponOpt(_ w: WeaponKind) -> ActionOption {
        ActionOption(kind: .weapon, arg: -1, label: WeaponToggle.name(w), icon: WeaponToggle.icon(w), slot: .weapon)
    }

    private static func radioItem(_ id: IncID, _ k: IncKind, place: String, dist: Int, floor: Int, level: Int, line: String,
                                  flags: IncFlags = [], assigned: Int = -1, name: String = "", mine: Bool = false, age: Float = 30) -> RadioItem {
        var it = RadioItem(id: id, kind: k, title: IncMeta.title(k), place: place, dist: dist, floor: floor, level: level, line: line, timeLeft: 60)
        it.flags = flags; it.assigned = assigned; it.assignedName = name; it.mine = mine; it.age = age
        return it
    }

    /// The common part: a normal shift-2 evening on the mall map.
    private static func base() -> HUDState {
        var h = HUDState()
        h.clockText = "7:42 PM"; h.shift = 2; h.phase = .open; h.rating = 63; h.yaw = 0.25; h.pitch = -0.05
        h.eye = V3(0, Tune.eyeHeight, 0)
        h.role = .supervisor; h.character = .terry; h.mySlot = 0; h.myName = "ACE"
        h.team = [TeamRow(slot: 0, name: "ACE", points: 640, me: true, down: false, character: .terry, role: .supervisor),
                  TeamRow(slot: 1, name: "SCOUT", points: 410, me: false, down: false, character: .luke, role: .newbie),
                  TeamRow(slot: 2, name: "RANGER", points: 380, me: false, down: true, character: .nacho, role: .detective),
                  TeamRow(slot: 3, name: "BIG MIKE", points: 120, me: false, down: false, character: .deb, role: .newbie)]
        h.radio = [radioItem(1, .shoplifter, place: "GAMESTONK · L2", dist: 48, floor: 1, level: 1,
                             line: "Possible shoplifter at GAMESTONK, L2. Big pockets, acting casual.", assigned: 0, name: "ACE", mine: true),
                   radioItem(2, .fight, place: "PEAR STORE · L1", dist: 70, floor: 0, level: 0, line: "Fight near PEAR STORE. Two adults. Allegedly."),
                   radioItem(3, .raccoon, place: "FOOD COURT · L2", dist: 90, floor: 1, level: 1, line: "Raccoon in the food court. It has fries.",
                             assigned: 1, name: "SCOUT")]
        h.radioCount = 3
        h.objInc = 1
        h.objective = ObjectiveInfo(icon: IncMeta.icon(.shoplifter), title: "SHOPLIFTER", place: "GAMESTONK · L2", dist: 48, rel: 0.45, floor: 1,
                                    hint: "TAKE ESCALATOR ↑ L2", isTask: false, color: IncMeta.color(.shoplifter), assigned: true)
        h.task = TaskInfo(text: "Fix the flickering sign at GAMESTONK.", progress: 0)
        h.weaponOpt = weaponOpt(.hands)
        h.weapon = .hands
        h.gear = GuardGear()
        return h
    }

    static func hud(_ name: String) -> HUDState {
        var h = base()
        switch name {
        case "fan":
            h.aim = AimInfo(text: "SUSPECT · BRAWLER", color: 0xFF5C5F, dist: 1.6)
            h.fan = [move(.jab, prio: 30), move(.cross, next: true), move(.block, prio: 10), move(.clinch, prio: 25)]
            h.fan.sort { HUDBuilder.stableKey($0) < HUDBuilder.stableKey($1) }
            h.popups = [PopupItem(id: 1, text: "JAB · CROSS NEXT", style: 3, age: 0.4)]
        case "ground":
            var cuff = ActionOption(kind: .move, move: .cuff, target: 7, label: "CUFF", icon: Moves.info(.cuff).icon, slot: .primary, prio: ActionOptions.Prio.cuff)
            cuff.cooldown = 0
            h.primary = cuff
            h.fan = [move(.groundPound, next: true), move(.armbar, prio: 20), move(.takeBack, prio: 15)]
            h.fan.sort { HUDBuilder.stableKey($0) < HUDBuilder.stableKey($1) }
            h.popups = [PopupItem(id: 1, text: "MOUNT", style: 0, age: 0.5)]
            h.objective = nil
        case "wiggle":
            h.wiggleOpt = ActionOption(kind: .wiggle, label: "WIGGLE", icon: "arrow.left.and.right", slot: .wiggle, prio: 100)
            h.downText = "MOUNTED"
            h.hitFlash = 0.5
            h.weaponOpt = nil
        case "taser":
            h.role = .newbie
            h.weapon = .taser
            h.gear.weapon = .taser; h.gear.cartridges = 1
            h.weaponOpt = weaponOpt(.taser)
            var f = ActionOption(kind: .fire, label: "FIRE", icon: "bolt.fill", slot: .fire, prio: 100)
            f.count = 1; f.countMax = Tune.taserCartridges
            h.fireOpt = f
            h.reloadOpt = ActionOption(kind: .reload, label: "RELOAD", icon: "arrow.clockwise", slot: .fire)
            h.aim = AimInfo(text: "SUSPECT · SHOPLIFTER", color: 0xFF5C5F, dist: 6.2)
        case "pistol":
            h.weapon = .pistol
            h.gear.weapon = .pistol; h.gear.rounds = 9
            h.weaponOpt = weaponOpt(.pistol)
            var f = ActionOption(kind: .fire, label: "FIRE", icon: "scope", slot: .fire, prio: 100)
            f.count = 9; f.countMax = Tune.pistolRounds
            h.fireOpt = f
            h.reloadOpt = ActionOption(kind: .reload, label: "RELOAD", icon: "arrow.clockwise", slot: .fire)
            h.aim = AimInfo(text: "SUSPECT · SMASHER", color: 0xFF5C5F, dist: 18)
            h.popups = [PopupItem(id: 1, text: "TRAINING ROUND", style: 3, age: 0.6)]
        case "drive":
            h.seat = 0; h.vehKind = .patrolCar; h.vehSpeed = 13.4; h.siren = true; h.riding = true
            h.drive = HUDBuilder.fallbackDrive()
            h.primary = ActionOption(kind: .context, ctx: .getOff, label: "EXIT", icon: "door.left.hand.open", slot: .primary, prio: ActionOptions.Prio.exit)
            h.weaponOpt = nil
            h.objective = ObjectiveInfo(icon: IncMeta.icon(.monster), title: "SOMETHING OUTSIDE", place: "THE PARKING LOT · L1", dist: 64, rel: -0.3,
                                        floor: 0, hint: "", isTask: false, color: IncMeta.color(.monster))
        case "interview":
            h.role = .detective
            h.radio = [radioItem(5, .fight, place: "PEAR STORE · L1", dist: 4, floor: 0, level: 0, line: "", flags: [.investigate])]
            h.radio[0].title = "CASE: FIGHT"; h.radio[0].clues = 2
            h.objInc = 5
            h.interview = InterviewInfo(inc: 5, speaker: 12, who: "THE GUY IN THE RED TANK TOP", tag: "INVOLVED", progress: 1,
                                        statement: "I didn't start anything. I finished something the teenager was about to start.",
                                        lie: true,
                                        accuse: [AccuseTarget(id: 12, who: "RED TANK TOP"), AccuseTarget(id: 13, who: "GRAY HOODIE")],
                                        notes: ["WITNESS: The one in the red tank top swung first. I think. I was eating.",
                                                "INVOLVED: He looked at me funny. Under the hood. I could tell."],
                                        clueCount: 2, solved: false, title: "FIGHT")
            h.objective = nil
        case "radio":
            h.role = .supervisor
            h.surgeOn = true
            h.radio = [radioItem(9, .santaBrawl, place: "SANTA'S VILLAGE · L1", dist: 35, floor: 0, level: 0, line: "Mall Santa is fighting.", flags: [.surge], age: 3),
                       radioItem(8, .kiddieRider, place: "FOOD COURT · L2", dist: 60, floor: 1, level: 1, line: "Adult male on a kiddie car.", flags: [.surge], age: 6),
                       radioItem(7, .sampleBandit, place: "FOOD COURT · L2", dist: 66, floor: 1, level: 1, line: "Free means one, sir.", flags: [.surge],
                                 assigned: 1, name: "SCOUT", age: 9),
                       radioItem(1, .shoplifter, place: "GAMESTONK · L2", dist: 48, floor: 1, level: 1, line: "Possible shoplifter.", assigned: 0, name: "ACE", mine: true),
                       radioItem(2, .fight, place: "PEAR STORE · L1", dist: 70, floor: 0, level: 0, line: "Fight.", flags: [.backup]),
                       radioItem(3, .raccoon, place: "FOOD COURT · L2", dist: 90, floor: 1, level: 1, line: "Raccoon.")]
            HUDBuilder.sortRadio(&h.radio)
            h.radioCount = 6
            h.banner = BannerItem(id: 1, title: "ALL UNITS", sub: "WE'RE SLAMMED · 4 CALLS", age: 1.0, red: true, icon: "light.beacon.max.fill")
        case "fear":
            h.clockText = "9:04 PM"; h.role = .newbie
            h.fear = 0.8
            h.radio = [radioItem(11, .lightsOut, place: "L2", dist: 22, floor: 0, level: 1, line: "Lights are out on L2.", flags: [.scary])]
            h.radioCount = 1
            h.objInc = 11
            h.objective = ObjectiveInfo(icon: IncMeta.icon(.lightsOut), title: "LIGHTS OUT", place: "BREAKER PANEL · L2", dist: 22, rel: 0.2, floor: 0,
                                        hint: "", isTask: false, color: IncMeta.color(.lightsOut), assigned: false, extra: HUDBuilder.newbieHint(.lightsOut))
            h.banner = BannerItem(id: 1, title: "LIGHTS OUT", sub: "Find the breaker panel.", age: 1.2, red: true, icon: "lightbulb.slash.fill")
            h.aim = AimInfo(text: "FIGURE", color: 0xB07CFF, dist: 14)
        case "monster":
            h.clockText = "10:06 PM"; h.phase = .lockup
            h.fear = 1
            var m = radioItem(12, .monster, place: "THE PARKING LOT · L1", dist: 30, floor: 0, level: 0, line: "Something is in the parking lot.", flags: [.scary])
            m.timeLeft = 74
            h.radio = [m, radioItem(10, .lockup, place: "THE MALL", dist: 0, floor: 0, level: 0, line: "Lock every exit.")]
            h.radio[1].progress = 0.75
            h.radioCount = 2
            h.objInc = 12
            h.objective = ObjectiveInfo(icon: IncMeta.icon(.monster), title: "SOMETHING OUTSIDE", place: "THE PARKING LOT · L1", dist: 30, rel: 2.4,
                                        floor: 0, hint: "", isTask: false, color: IncMeta.color(.monster))
            h.banner = BannerItem(id: 1, title: "SOMETHING IS OUTSIDE", sub: "Get to the office. Or the car. Run.", age: 1.0, red: true,
                                  icon: "exclamationmark.octagon.fill")
            h.scare = 0.3
        case "backup":
            h.role = .newbie
            h.backup = BackupPing(pos: V3(-6, 0, -22), level: 0, by: "ACE", slot: 0, age: 2, inc: 2, dist: 23, rel: 0.02, floor: 0)
            h.popups = [PopupItem(id: 1, text: "BACKUP CALLED", style: 3, age: 0.5)]
            h.banner = BannerItem(id: 1, title: "BACKUP REQUESTED", sub: "ACE needs help", age: 1.0, red: true, icon: "light.beacon.max.fill")
            h.objective = ObjectiveInfo(icon: IncMeta.icon(.fight), title: "FIGHT", place: "PEAR STORE · L1", dist: 23, rel: 0.02, floor: 0,
                                        hint: "", isTask: false, color: IncMeta.color(.fight))
        default:   // "patrol": a newbie walking around, almost nothing on screen
            h.role = .newbie
            h.radio[0].hint = HUDBuilder.newbieHint(.shoplifter)
            h.objective?.extra = HUDBuilder.newbieHint(.shoplifter)
            h.tip = HUDBuilder.tipTexts[2]
        }
        return h
    }
}
