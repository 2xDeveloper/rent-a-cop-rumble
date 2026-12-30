import Foundation
import simd

// Role perks (same answer on every phone: the HUD, the options, the host and the bots all ask here) and the analog
// guard movement speed. Host-side role actions (ASSIGN / BACKUP) live in Sim/Roles.swift.
//
// SUPERVISOR: ASSIGN callouts to teammates from the radio stack (assignee gets the GPS + Tune.assignBonus), sees every
//             callout, carries taser + pistol, CALL BACKUP ping.
// DETECTIVE:  interviews 2x faster, sees lie hints, faster CCTV review, taser + pistol.
// NEWBIE:     taser only (no pistol), wider taser spread (x1.6), 8% fumble chance, +12% sprint, extra radio hints.

enum RolePerks {
    /// Max per lobby (newbie: any number).
    static func maxCount(_ r: GuardRole) -> Int { r == .newbie ? maxPlayers : 1 }

    static func weapons(_ r: GuardRole) -> [WeaponKind] { r == .newbie ? [.hands, .taser] : [.hands, .taser, .pistol] }
    static func canUse(_ r: GuardRole, _ w: WeaponKind) -> Bool { weapons(r).contains(w) }
    /// WEAPON toggle: HANDS -> TASER -> PISTOL -> HANDS (skipping what this role can't carry).
    static func nextWeapon(_ cur: WeaponKind, role r: GuardRole) -> WeaponKind {
        let list = weapons(r)
        guard let i = list.firstIndex(of: cur) else { return .hands }
        return list[(i + 1) % list.count]
    }

    static func taserSpreadMul(_ r: GuardRole) -> Float { r == .newbie ? Tune.newbieSpreadMul : 1 }
    static func fumbleChance(_ r: GuardRole) -> Float { r == .newbie ? Tune.newbieFumble : 0 }
    static func sprintMul(_ r: GuardRole) -> Float { r == .newbie ? Tune.newbieSprintMul : 1 }
    static func interviewTime(_ r: GuardRole) -> Float { r == .detective ? Tune.interviewTime / Tune.detectiveInterviewMul : Tune.interviewTime }
    static func cctvTime(_ r: GuardRole) -> Float { r == .detective ? Tune.cctvTime / 2 : Tune.cctvTime }
    static func seesLies(_ r: GuardRole) -> Bool { r == .detective }
    static func canAssign(_ r: GuardRole) -> Bool { r == .supervisor }
    static func canCallBackup(_ r: GuardRole) -> Bool { r == .supervisor }
    static func seesAllCallouts(_ r: GuardRole) -> Bool { r == .supervisor }
    static func extraHints(_ r: GuardRole) -> Bool { r == .newbie }

    static func blurb(_ r: GuardRole) -> String {
        switch r {
        case .newbie: return "Taser only. Runs fast. Drops things."
        case .supervisor: return "Assigns callouts. Pistol. Calls backup."
        case .detective: return "Interviews fast. Spots lies. CCTV."
        }
    }
}

enum MoveSpeed {
    /// Target ground speed for a guard from the joystick: walk 1.6 -> jog 3.6 -> sprint 6.4 (newbie +12%).
    static func speed(stick: V2, sprint: Bool, role: GuardRole) -> Float {
        let m = min(1, simd_length(stick))
        if m < Tune.moveDead { return 0 }
        if sprint || m >= Tune.moveSprintAt { return Tune.moveSprint * RolePerks.sprintMul(role) }
        if m <= Tune.moveWalkTo {
            let t = (m - Tune.moveDead) / max(0.01, Tune.moveWalkTo - Tune.moveDead)
            return lerpf(Tune.moveWalk * 0.6, Tune.moveWalk, saturate(t))
        }
        let t = (m - Tune.moveWalkTo) / max(0.01, Tune.moveSprintAt - Tune.moveWalkTo)
        return lerpf(Tune.moveWalk, Tune.moveJog, saturate(t))
    }

    /// Desired horizontal velocity (world x/z) for a stick + look yaw.
    static func wish(stick: V2, sprint: Bool, role: GuardRole, yaw: Float) -> V2 {
        let m = simd_length(stick)
        if m < 0.0001 { return .zero }
        let dir = stick / m
        return (fwd2(yaw) * dir.y + right2(yaw) * dir.x) * speed(stick: stick, sprint: sprint, role: role)
    }
}
