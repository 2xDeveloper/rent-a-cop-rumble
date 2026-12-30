import Foundation
import simd

// Option provider: the plain context button (ContextFinder) as the fallback PRIMARY option. Other providers add
// higher-priority primaries (CUFF in a grapple, ENTER the patrol car, INTERVIEW, LOCK...).

extension ActionOptions {
    static func taskOptions(_ x: OptionInput, _ out: inout [ActionOption]) {
        guard let c = x.context, c.kind != .none else { return }
        var o = ActionOption(kind: .context, ctx: c.kind, target: c.target, label: c.label, icon: icon(c.kind), slot: .primary)
        o.pos = c.pos
        switch c.kind {
        case .getOff: o.prio = Prio.exit
        case .cuff: o.prio = Prio.cuff
        case .help: o.prio = Prio.help
        case .armbar: o.prio = Prio.armbar
        case .ride: o.prio = Prio.ride
        case .pickUp: o.prio = Prio.pickUp
        case .drop: o.prio = Prio.drop
        default: o.prio = Prio.task
        }
        out.append(o)
    }

    static func icon(_ k: ContextKind) -> String {
        switch k {
        case .cuff: return "lock.fill"
        case .armbar: return "figure.martial.arts"
        case .ride: return "scooter"
        case .getOff: return "arrow.down.circle.fill"
        case .fix: return "wrench.fill"
        case .scrub: return "paintbrush.fill"
        case .mop: return "drop.fill"
        case .help: return "hand.wave.fill"
        case .pickUp: return "hand.point.up.left.fill"
        case .trash: return "trash.fill"
        case .drop: return "arrow.down.to.line"
        case .interview: return "bubble.left.and.bubble.right.fill"
        case .lock: return "lock.shield.fill"
        case .cctv: return "video.fill"
        case .search: return "flashlight.on.fill"
        case .none: return "questionmark"
        }
    }
}
