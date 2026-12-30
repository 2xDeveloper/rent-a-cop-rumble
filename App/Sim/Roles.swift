import Foundation
import simd

// Role actions on the host: SUPERVISOR assigns callouts (Incident.assigned -> the assignee's GPS + Tune.assignBonus
// when they resolve it) and calls BACKUP (a ping every guard sees). Perk numbers: Core/RolePerks.swift.
// Rules: only a SUPERVISOR guard assigns, only ACTIVE incidents, only to a real guard slot (or -1 = unassign);
// re-assigning the same slot is a no-op (no radio spam). CALL BACKUP: supervisor only, once per Tune.backupCooldown.
// GuardBots can ask `canAssign` / `backupReady` before pressing.

/// Host-side role state (World.roles), like CombatWorld / AIWorld.
struct RoleWorld {
    var backupAt: [Double] = Array(repeating: -999, count: maxPlayers)   // w.time of each slot's last CALL BACKUP
}

enum Roles {
    /// May guard `c` assign incident `inc` to `slot` (-1 = unassign)?
    static func canAssign(_ w: World, by c: Char, inc: Incident, slot: Int) -> Bool {
        guard c.isGuard, RolePerks.canAssign(c.role), inc.state == .active else { return false }
        if slot == -1 { return inc.assigned != -1 }
        guard slot >= 0, slot < maxPlayers, let gid = w.guards[slot], w.char(gid) != nil else { return false }
        return inc.assigned != slot
    }

    /// Can guard `c` CALL BACKUP right now (supervisor, cooldown over)?
    static func backupReady(_ w: World, _ c: Char) -> Bool {
        guard c.isGuard, RolePerks.canCallBackup(c.role), c.slot >= 0, c.slot < maxPlayers else { return false }
        return w.time - w.roles.backupAt[c.slot] >= Double(Tune.backupCooldown)
    }

    static func perform(_ w: World, _ c: Char, _ a: PlayerAction) {
        switch a.kind {
        case .assign:
            guard let inc = w.incident(IncID(truncatingIfNeeded: a.target)) else { return }
            let slot = Int(a.arg)
            guard canAssign(w, by: c, inc: inc, slot: slot) else { return }
            inc.assigned = slot
            w.emit(.assigned, a: slot >= 0 ? (w.guards[slot] ?? 0) : 0, b: c.id, pos: inc.pos, value: Int32(inc.id),
                   text: slot >= 0 ? Lines.id("disp.assigned") : 0)
        case .backup:
            guard backupReady(w, c) else { return }
            w.roles.backupAt[c.slot] = w.time
            let inc = w.incident(IncID(truncatingIfNeeded: a.target))
            if let i = inc, i.state == .active { i.flags.insert(.backup) }
            w.emit(.backupCall, a: c.id, pos: inc?.pos ?? c.pos, value: Int32(inc?.id ?? 0), text: Lines.id("disp.backup"))
        default:
            break
        }
    }

    /// IK.resolve calls this for every resolved incident (slot = the credited guard): the assignee's bonus.
    static func resolved(_ w: World, _ i: Incident, by slot: Int, at p: V3) {
        guard i.assigned >= 0, i.assigned == slot else { return }
        Shift.addPoints(w, slot: slot, Tune.assignBonus, "pop.assigned", at: p + V3(0, 0.4, 0))
    }
}
