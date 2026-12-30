import Foundation

// Movement + role perk numbers.

extension Tune {
    // analog movement from stick magnitude (Core/RolePerks.swift MoveSpeed)
    static let moveDead: Float = 0.12             // stick below this = stand still
    static let moveWalk: Float = 1.6              // m/s (small push)
    static let moveWalkTo: Float = 0.55           // stick magnitude where walking turns into jogging
    static let moveJog: Float = 3.6               // m/s (push to ~0.95)
    static let moveSprintAt: Float = 0.95         // stick past this (or the sprint edge) = sprint
    static let moveSprint: Float = 6.4            // m/s
    // roles
    static let newbieSprintMul: Float = 1.12
    static let newbieSpreadMul: Float = 1.6       // taser probe spread
    static let newbieFumble: Float = 0.08         // chance to drop the taser when firing / drawing
    static let detectiveInterviewMul: Float = 2.0
    static let interviewTime: Float = 4.0         // s to take a statement (detective: / 2)
    static let cctvTime: Float = 16.0             // s at the CCTV desk (detective: 8)
    static let assignBonus: Int = 75              // points for resolving a callout the supervisor assigned to you
    static let backupCooldown: Float = 20
}
