import Foundation

// Short descriptions of people for statements, witness clues and the interview panel ("the guy in the red
// tank top"). Deterministic from the snapshot (Look.npc(seed:arch:)), so every phone fills {name} the same way.

enum PersonDesc {
    static let colorNames = ["navy", "dark blue", "gray", "white", "red", "blue", "green", "yellow",
                             "orange", "purple", "pink", "brown", "tan", "black", "teal", "lime"]

    static func topName(_ t: UInt8) -> String {
        switch TopStyle(rawValue: t) ?? .tee {
        case .tee: return "t-shirt"
        case .hoodie: return "hoodie"
        case .polo: return "polo"
        case .buttonUp: return "button-up"
        case .tank: return "tank top"
        case .dress: return "dress"
        case .suit: return "suit"
        case .tracksuit: return "tracksuit"
        case .jersey: return "jersey"
        case .cardigan: return "cardigan"
        case .uniform: return "uniform"
        case .mascotSuit: return "hot dog suit"
        case .apron: return "apron"
        }
    }

    /// "the guy in the red tank top" (lowercase; HUD uppercases if it wants).
    static func describe(_ c: CharSnap) -> String {
        switch c.arch {
        case .officer: return "the guard"
        case .santa: return "Santa"
        case .monster: return "the thing"
        case .mannequin: return "the mannequin"
        case .figure: return "the hooded guy"
        case .raccoon: return "the raccoon"
        case .mascot: return "the hot dog"
        default: break
        }
        let l = Look.npc(seed: c.seed, arch: c.arch)
        let col = colorNames[Int(l.topColor) % colorNames.count]
        let who: String
        switch c.arch {
        case .kid: who = "the kid"
        case .elder: who = "the old guy"
        case .teen: who = "the teenager"
        case .angryGuest: who = "the lady"
        default: who = l.top == TopStyle.dress.rawValue ? "the woman" : "the guy"
        }
        return "\(who) in the \(col) \(topName(l.top))"
    }
}
