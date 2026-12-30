import Foundation
import simd

// The HUD's buttons are OPTIONS computed from the snapshot (same on every phone, like ContextFinder), so the screen
// stays almost empty until there is something to do. Each kind of option has its own provider file:
//   Core/OptionsTasks.swift      taskOptions      ContextFinder fallback: FIX/MOP/SCRUB/HELP/PICK UP/RIDE...
//   Core/OptionsCombat.swift     combatOptions    move fan (JAB.. TAKEDOWN, grapple moves), TACKLE,
//                                                 WEAPON toggle, FIRE, WIGGLE, CUFF/ARMBAR primary
//   Core/OptionsVehicles.swift   vehicleOptions   ENTER/EXIT primary, GAS/BRAKE/SIREN/HORN/CAM drive pad
//   Core/OptionsIncidents.swift  incidentOptions  INTERVIEW / LOCK / SEARCH / CCTV primary
// The HUD shows: ONE primary button (highest prio of slot .primary), the .fan (max 4, prio order, NEXT
// glow), the small .weapon toggle, .fire only when a weapon is drawn, .wiggle when held / grappled underneath, and the
// .drive pad while driving. Pressing sends option.press (kind / ctx / target / arg) through GameSession.press(option);
// options with `hold` call GameSession.hold(option, down:) instead (BLOCK, pedals). The host re-validates everything.
//
// Primary priorities (higher wins): GET OFF / EXIT 100, CUFF 90, HELP 80, ARMBAR 70, INTERVIEW 65, LOCK 60,
// SEARCH 58, CCTV 55, ENTER / RIDE 50, PICK UP 40, task buttons 30, DROP 10.

/// Where a button lives on the HUD.
enum OptionSlot: UInt8 {
    case primary = 0    // the ONE big context button
    case fan            // 2-4 move buttons around it (only near a target / in a grapple)
    case weapon         // small WEAPON toggle (HANDS / TASER / PISTOL)
    case fire           // FIRE (only with a weapon drawn) + crosshair
    case wiggle         // WIGGLE (held / grappled underneath / being choked)
    case drive          // driving pad: GAS, BRAKE, SIREN, HORN, CAM (EXIT is primary)
}

/// One button press as the game loop sends it (InputBox → GameSession → PlayerAction).
struct InputPress: Equatable {
    var kind: ActionKind
    var ctx: ContextKind = .none
    var target: UInt16 = 0
    var arg: Int16 = 0
    /// false = plain press: GameSession resolves ctx/target itself (ContextFinder for .context).
    var explicit: Bool = false
}

struct ActionOption: Equatable {
    var kind: ActionKind
    var ctx: ContextKind = .none
    var move: MoveKind = .none      // .move options: which move (sent as arg)
    var target: UInt16 = 0
    var arg: Int16 = 0
    var label: String
    var icon: String = "circle.fill"
    var slot: OptionSlot = .primary
    var prio: Int = 0
    var next: Bool = false          // combo: this move is the NEXT one (glow for Tune.comboWindow)
    var hold: Bool = false          // press-and-hold button (GameSession.hold(option, down:))
    var holdKey: HoldKeys = []      // the key held while pressed (BLOCK, GAS, BRAKE, HANDBRAKE, HORN)
    var cooldown: Float = 0         // 0...1 ring (tackle cooldown, reload)
    var count: Int = -1             // ammo pips (-1 = none)
    var countMax: Int = 0
    var pos: V3 = .zero             // where the target is (aim marker)
    var color: UInt32 = 0           // 0 = HUD default for the slot

    /// Stable identity for SwiftUI lists.
    var key: String { "\(slot.rawValue).\(kind.rawValue).\(ctx.rawValue).\(move.rawValue).\(arg)" }
    /// What pressing it sends.
    var press: InputPress {
        InputPress(kind: kind, ctx: ctx, target: target, arg: kind == .move ? Int16(move.rawValue) : arg, explicit: true)
    }
}

/// Everything a provider may look at (built once per HUD update on the render thread).
struct OptionInput {
    var snap: WorldSnapshot
    var mall: Mall
    var me: CharSnap
    var eye: V3
    var yaw: Float
    var pitch: Float
    var role: GuardRole = .newbie
    var gear = GuardGear()
    var stick: V2 = .zero           // left joystick (-1...1, y = forward)
    var sprinting = false
    var speed: Float = 0
    var lastMove: MoveKind = .none  // my last combat move press
    var lastMoveAge: Float = 99     // seconds since it
    var context: ContextChoice? = nil   // ContextFinder result (computed once by ActionOptions.find)
}

enum ActionOptions {
    /// All options for this guard right now (unsorted; use primary / group).
    static func find(_ input: OptionInput) -> [ActionOption] {
        var x = input
        if x.context == nil, x.me.pose == .stand || x.me.pose == .ride {
            x.context = ContextFinder.find(snap: x.snap, mall: x.mall, me: x.me, eye: x.eye, yaw: x.yaw, pitch: x.pitch)
        }
        var out: [ActionOption] = []
        out.reserveCapacity(12)
        taskOptions(x, &out)
        combatOptions(x, &out)
        vehicleOptions(x, &out)
        incidentOptions(x, &out)
        return out
    }

    /// The one primary button (highest prio).
    static func primary(_ list: [ActionOption]) -> ActionOption? {
        var best: ActionOption? = nil
        for o in list where o.slot == .primary { if best == nil || o.prio > best!.prio { best = o } }
        return best
    }

    /// Options of one slot, highest prio first (fan: at most 4).
    static func group(_ list: [ActionOption], _ slot: OptionSlot) -> [ActionOption] {
        let g = list.filter { $0.slot == slot }.sorted { $0.prio > $1.prio }
        return slot == .fan ? Array(g.prefix(4)) : g
    }

    /// Primary priority constants (see the header).
    enum Prio {
        static let exit = 100, cuff = 90, help = 80, armbar = 70, interview = 65, lock = 60, search = 58, cctv = 55
        static let ride = 50, pickUp = 40, task = 30, drop = 10
    }
}
