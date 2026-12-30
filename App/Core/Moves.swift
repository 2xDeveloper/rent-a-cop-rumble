import Foundation

// MMA-style move table: what each MoveKind looks like on the HUD and how it resolves on the host.
// Shared by the HUD (labels, icons, NEXT combo glow), the host (Sim/CombatMoves.swift) and the bots.

struct MoveInfo {
    var label: String
    var icon: String            // SF Symbol
    var range: Float = 0        // reach (m) from the attacker's feet, 0 = n/a
    var cone: Float = 0.6       // half-angle (rad) in front of the eyes
    var startup: Float = 0      // s before the hit is live
    var active: Float = 0       // s the hit can connect
    var recovery: Float = 0     // s after the active window before the next move
    var daze: Int = 0           // daze points on a clean hit (Tune.dazeToKnock = knockdown)
    var stagger: Bool = false   // clean hit staggers
    var push: Float = 0         // knockback (m/s)
    var blockable = true
    var act: Act = .none        // upper-body act the attacker plays
    var total: Float { startup + active + recovery }
}

enum Moves {
    static func info(_ m: MoveKind) -> MoveInfo {
        switch m {
        case .none: return MoveInfo(label: "", icon: "circle")
        case .jab: return MoveInfo(label: "JAB", icon: "hand.point.up.fill", range: 1.9, cone: 0.55, startup: 0.08, active: 0.08, recovery: 0.16, daze: 1, stagger: false, push: 0.8, act: .jab)
        case .cross: return MoveInfo(label: "CROSS", icon: "hand.raised.fill", range: 2.0, cone: 0.55, startup: 0.14, active: 0.08, recovery: 0.24, daze: 1, stagger: true, push: 1.6, act: .cross)
        case .hook: return MoveInfo(label: "HOOK", icon: "arrow.uturn.left", range: 1.7, cone: 0.9, startup: 0.18, active: 0.10, recovery: 0.30, daze: 2, stagger: true, push: 2.0, act: .hook)
        case .uppercut: return MoveInfo(label: "UPPERCUT", icon: "arrow.up", range: 1.5, cone: 0.6, startup: 0.22, active: 0.10, recovery: 0.36, daze: 2, stagger: true, push: 2.6, act: .uppercut)
        case .body: return MoveInfo(label: "BODY", icon: "figure.core.training", range: 1.6, cone: 0.7, startup: 0.16, active: 0.10, recovery: 0.28, daze: 1, stagger: true, push: 1.2, act: .bodyShot)
        case .block: return MoveInfo(label: "BLOCK", icon: "shield.fill", blockable: false, act: .block)
        case .clinch: return MoveInfo(label: "CLINCH", icon: "figure.wrestling", range: 1.3, cone: 0.7, startup: 0.2, blockable: false)
        case .knee: return MoveInfo(label: "KNEE", icon: "figure.kickboxing", range: 1.3, cone: 0.8, startup: 0.14, active: 0.1, recovery: 0.3, daze: 2, stagger: true, push: 1.0, blockable: false, act: .knee)
        case .takedown: return MoveInfo(label: "TAKEDOWN", icon: "arrow.down.to.line", range: 1.8, cone: 0.6, startup: 0.25, blockable: false)
        case .release: return MoveInfo(label: "RELEASE", icon: "hand.wave.fill", blockable: false)
        case .mount: return MoveInfo(label: "MOUNT", icon: "figure.cross.training", blockable: false)
        case .takeBack: return MoveInfo(label: "TAKE BACK", icon: "arrow.triangle.2.circlepath", blockable: false)
        case .groundPound: return MoveInfo(label: "GROUND & POUND", icon: "hammer.fill", startup: 0.12, active: 0.08, recovery: 0.25, daze: 1, blockable: false, act: .groundPound)
        case .armbar: return MoveInfo(label: "ARMBAR", icon: "figure.martial.arts", blockable: false)
        case .choke: return MoveInfo(label: "CHOKE", icon: "zzz", blockable: false, act: .choke)
        case .cuff: return MoveInfo(label: "CUFF", icon: "lock.fill", blockable: false, act: .cuff)
        case .tackle: return MoveInfo(label: "TACKLE", icon: "figure.run", range: 6, cone: 0.5, blockable: false)
        case .slap: return MoveInfo(label: "SLAP", icon: "hand.raised.fingers.spread.fill", range: 1.75, cone: 0.62, startup: 0.1, active: 0.08, recovery: 0.3, daze: 1, stagger: true, push: 1.5, act: .slap)
        case .sprawl: return MoveInfo(label: "SPRAWL", icon: "arrow.down", blockable: false, act: .sprawl)
        }
    }

    /// Combo chain: after `m` lands (or whiffs), this move glows as NEXT for Tune.comboWindow seconds.
    static func next(after m: MoveKind) -> MoveKind? {
        switch m {
        case .jab: return .cross
        case .cross: return .hook
        case .hook: return .uppercut
        case .uppercut: return .body
        case .body: return .hook
        case .clinch: return .knee
        case .knee: return .takedown
        case .takedown: return .mount
        case .mount: return .groundPound
        case .takeBack: return .choke
        default: return nil
        }
    }
}
